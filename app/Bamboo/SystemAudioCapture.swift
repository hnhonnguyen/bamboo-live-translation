import AppKit
import AVFoundation
import CoreAudio
import Foundation

/// An application currently producing audio (grouped from Core Audio process objects).
struct AudioApp: Identifiable, Hashable {
    let name: String
    let pids: [pid_t]
    let bundleID: String?
    let isPlaying: Bool
    var id: String { name }
}

/// Captures audio played by other applications using Core Audio process taps (macOS 14.2+).
///
/// No kernel extension or virtual audio device is involved, the user keeps hearing the audio,
/// and Bamboo's own output is excluded from the global tap so synthesized speech never feeds back
/// into recognition. Uses the narrow "System Audio Recording Only" privacy permission
/// (`NSAudioCaptureUsageDescription`), not Screen Recording.
final class SystemAudioCapture {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProcID: AudioDeviceIOProcID?
    private let ioQueue = DispatchQueue(label: "com.bamboo.system-audio-io", qos: .userInteractive)
    private var converter: AVAudioConverter?
    private var tapFormat: AVAudioFormat?
    private var outFormat: AVAudioFormat?
    private var running = false

    /// Called from the Core Audio IO thread with 16 kHz mono float32 samples.
    var onChunk: ((UnsafeBufferPointer<Float>) -> Void)?
    /// Called from the Core Audio IO thread with an RMS level.
    var onLevel: ((Float) -> Void)?

    var isRunning: Bool { running }

    // MARK: - Core Audio helpers

    private static func address(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func readUInt32(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var value: UInt32 = 0
        let status = AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func readPID(_ obj: AudioObjectID) -> pid_t? {
        var addr = address(kAudioProcessPropertyPID)
        var size = UInt32(MemoryLayout<pid_t>.size)
        var value: pid_t = 0
        let status = AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private static func readString(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var size = UInt32(MemoryLayout<CFString>.stride)
        var value: CFString = "" as CFString
        let status = withUnsafeMutablePointer(to: &value) { ptr in
            AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, ptr)
        }
        guard status == noErr else { return nil }
        let s = value as String
        return s.isEmpty ? nil : s
    }

    /// AudioObjectID of the HAL process object for `pid` (nil if the process has no audio objects yet).
    private static func processObject(forPID pid: pid_t) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pidValue = pid
        var size = UInt32(MemoryLayout<pid_t>.size)
        var objectID = AudioObjectID(kAudioObjectUnknown)
        let status = withUnsafePointer(to: &pidValue) { pidPtr in
            withUnsafeMutablePointer(to: &objectID) { outPtr in
                AudioObjectGetPropertyData(
                    AudioObjectID(kAudioObjectSystemObject), &addr,
                    UInt32(MemoryLayout<pid_t>.size), pidPtr, &size, outPtr
                )
            }
        }
        guard status == noErr, objectID != kAudioObjectUnknown else { return nil }
        return objectID
    }

    private static func defaultOutputDeviceID() throws -> AudioObjectID {
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var device = AudioObjectID(kAudioObjectUnknown)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device)
        guard status == noErr, device != kAudioObjectUnknown else {
            throw RustError.message(L("Không tìm thấy thiết bị âm thanh đầu ra"))
        }
        return device
    }

    private static func deviceUID(_ device: AudioObjectID) throws -> String {
        guard let uid = readString(device, kAudioDevicePropertyDeviceUID) else {
            throw RustError.message(L("Không đọc được UID thiết bị âm thanh đầu ra"))
        }
        return uid
    }

    // MARK: - Discovery

    /// Applications that currently output audio (grouped by display name).
    static func availableApps() -> [AudioApp] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioObjectID>.size)
        else { return [] }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &objects) == noErr else { return [] }

        let ownPID = getpid()
        var byName: [String: (pids: [pid_t], bundleID: String?, playing: Bool)] = [:]
        for obj in objects {
            guard let pid = readPID(obj), pid != ownPID else { continue }
            let playing = (readUInt32(obj, kAudioProcessPropertyIsRunningOutput) ?? 0) != 0
            let bundleID = readString(obj, kAudioProcessPropertyBundleID)
            let runningApp = NSRunningApplication(processIdentifier: pid)
            // Only processes attached to a real app bundle (skips system daemons/agents without names).
            guard runningApp != nil || (bundleID != nil && playing) else { continue }
            // Prefer the regular app's name; helper processes (e.g. "…edgemac.helper") are mapped
            // to their parent app so they group under one entry.
            let isRegular = runningApp?.activationPolicy == .regular
            let name: String
            if isRegular, let localized = runningApp?.localizedName, !localized.isEmpty {
                name = localized
            } else if let bundleID, let parent = Self.appName(forBundleID: bundleID) {
                name = parent
            } else if let localized = runningApp?.localizedName, !localized.isEmpty {
                name = localized
            } else if let bundleID {
                name = bundleID
            } else {
                name = "PID \(pid)"
            }
            // Ignore background-only system agents that are not producing sound.
            if !playing, !isRegular { continue }
            var entry = byName[name] ?? (pids: [], bundleID: bundleID, playing: false)
            if !entry.pids.contains(pid) { entry.pids.append(pid) }
            if entry.bundleID == nil { entry.bundleID = bundleID }
            entry.playing = entry.playing || playing
            byName[name] = entry
        }
        return byName
            .map { AudioApp(name: $0.key, pids: $0.value.pids, bundleID: $0.value.bundleID, isPlaying: $0.value.playing) }
            .sorted { (a: AudioApp, b: AudioApp) -> Bool in
                if a.isPlaying != b.isPlaying { return a.isPlaying }
                return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
            }
    }

    /// Display name of the (parent) application owning `bundleID` — handles helper bundles such as
    /// `com.google.Chrome.helper.renderer` or `com.microsoft.edgemac.helper`.
    private static func appName(forBundleID bundleID: String) -> String? {
        var parts = bundleID.split(separator: ".").map(String.init)
        var candidates: [String] = []
        while parts.count > 2 {
            candidates.append(parts.joined(separator: "."))
            parts.removeLast()
        }
        for id in candidates {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { $0.activationPolicy == .regular }),
               let name = app.localizedName, !name.isEmpty {
                return name
            }
        }
        for id in candidates {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            }
        }
        return nil
    }

    // MARK: - Start / stop

    /// Starts capturing. `includePids` empty = all system audio except Bamboo; otherwise only those processes.
    func start(includePids: [pid_t] = []) throws {
        stop()

        let description: CATapDescription
        if includePids.isEmpty {
            var excluded: [AudioObjectID] = []
            if let own = Self.processObject(forPID: getpid()) {
                excluded.append(own)
            }
            description = CATapDescription(stereoGlobalTapButExcludeProcesses: excluded)
        } else {
            let objects: [AudioObjectID] = includePids.compactMap { Self.processObject(forPID: $0) }
            guard !objects.isEmpty else {
                throw RustError.message(L("Ứng dụng đã chọn không còn phát âm thanh. Hãy chọn “Toàn bộ âm thanh máy” hoặc mở lại danh sách."))
            }
            description = CATapDescription(stereoMixdownOfProcesses: objects)
        }
        description.uuid = UUID()
        description.name = "Bamboo System Audio"
        description.isPrivate = true
        description.muteBehavior = .unmuted

        var newTap = AudioObjectID(kAudioObjectUnknown)
        let tapStatus = AudioHardwareCreateProcessTap(description, &newTap)
        guard tapStatus == noErr, newTap != kAudioObjectUnknown else {
            throw RustError.message(L("Không tạo được bộ thu âm thanh máy (Core Audio {0})", tapStatus))
        }
        tapID = newTap

        do {
            // Format of the tap stream (fixed at creation).
            var asbd = AudioStreamBasicDescription()
            var fmtSize = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            var fmtAddr = Self.address(kAudioTapPropertyFormat)
            let fmtStatus = AudioObjectGetPropertyData(tapID, &fmtAddr, 0, nil, &fmtSize, &asbd)
            guard fmtStatus == noErr, let inFormat = AVAudioFormat(streamDescription: &asbd) else {
                throw RustError.message(L("Không đọc được định dạng luồng âm thanh máy"))
            }
            guard let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false),
                  let conv = AVAudioConverter(from: inFormat, to: out)
            else {
                throw RustError.message(L("Không tạo được bộ chuyển đổi âm thanh máy"))
            }
            conv.sampleRateConverterQuality = AVAudioQuality.high.rawValue
            tapFormat = inFormat
            outFormat = out
            converter = conv

            // Private aggregate device containing only the tap, clocked by the current output device.
            let outputUID = try Self.deviceUID(try Self.defaultOutputDeviceID())
            let aggregate: [String: Any] = [
                kAudioAggregateDeviceNameKey: "Bamboo System Tap",
                kAudioAggregateDeviceUIDKey: "com.bamboo.tap.\(UUID().uuidString)",
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceIsStackedKey: false,
                kAudioAggregateDeviceTapAutoStartKey: true,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[
                    kAudioSubTapDriftCompensationKey: true,
                    kAudioSubTapUIDKey: description.uuid.uuidString,
                ]],
            ]
            var newAggregate = AudioObjectID(kAudioObjectUnknown)
            let aggStatus = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &newAggregate)
            guard aggStatus == noErr, newAggregate != kAudioObjectUnknown else {
                throw RustError.message(L("Không tạo được thiết bị thu âm thanh máy (Core Audio {0})", aggStatus))
            }
            aggregateID = newAggregate

            var procID: AudioDeviceIOProcID?
            let ioStatus = AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, ioQueue) { [weak self] _, inputData, _, _, _ in
                self?.deliver(inputData)
            }
            guard ioStatus == noErr, let procID else {
                throw RustError.message(L("Không đăng ký được luồng đọc âm thanh máy (Core Audio {0})", ioStatus))
            }
            ioProcID = procID

            let startStatus = AudioDeviceStart(aggregateID, procID)
            guard startStatus == noErr else {
                throw RustError.message(L("Không khởi động được bộ thu âm thanh máy (Core Audio {0})", startStatus))
            }
            running = true
        } catch {
            stop()
            throw error
        }
    }

    /// Stop, destroy the IOProc, then the aggregate device, then the tap.
    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID = ioProcID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
                ioProcID = nil
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
        running = false
        converter = nil
        tapFormat = nil
        outFormat = nil
    }

    // MARK: - IO thread

    private func deliver(_ inputData: UnsafePointer<AudioBufferList>) {
        guard let tapFormat, let outFormat, let converter else { return }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: tapFormat, bufferListNoCopy: inputData, deallocator: nil),
              buffer.frameLength > 0
        else { return }
        let inFrames = Int(buffer.frameLength)
        let ratio = outFormat.sampleRate / tapFormat.sampleRate
        let capacity = AVAudioFrameCount(Double(inFrames) * ratio) + 64
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: capacity) else { return }
        var fed = false
        var error: NSError?
        let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
            if fed {
                outStatus.pointee = .noDataNow
                return nil
            }
            fed = true
            outStatus.pointee = .haveData
            return buffer
        }
        if status == .error { return }
        let n = Int(outBuffer.frameLength)
        guard n > 0, let ptr = outBuffer.floatChannelData?[0] else { return }
        var sum: Float = 0
        for i in 0..<n {
            let v = ptr[i]
            sum += v * v
        }
        onLevel?((sum / Float(n)).squareRoot())
        onChunk?(UnsafeBufferPointer(start: ptr, count: n))
    }
}
