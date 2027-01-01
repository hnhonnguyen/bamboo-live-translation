import AVFoundation
import Foundation

/// Captures the default microphone with AVAudioEngine and delivers 16 kHz mono float32 chunks.
final class MicCapture {
    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var outFormat: AVAudioFormat?
    private var running = false

    /// Called from the audio thread with 16 kHz mono float32 samples.
    var onChunk: ((UnsafeBufferPointer<Float>) -> Void)?
    /// Called from the audio thread with a smoothed RMS level (roughly 0…0.5).
    var onLevel: ((Float) -> Void)?

    static func requestAccess(_ completion: @escaping (Bool) -> Void) {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            completion(true)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { granted in
                DispatchQueue.main.async { completion(granted) }
            }
        default:
            completion(false)
        }
    }

    static var permissionDenied: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .denied || AVCaptureDevice.authorizationStatus(for: .audio) == .restricted
    }

    static var permissionNotDetermined: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined
    }

    static var permissionStatusLabel: String {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        case .notDetermined: return "not_determined"
        @unknown default: return "unknown"
        }
    }

    func start() throws {
        guard !running else { return }
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw RustError.message(L("Không tìm thấy micro khả dụng"))
        }
        guard let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false) else {
            throw RustError.message(L("Không tạo được định dạng 16 kHz"))
        }
        guard let conv = AVAudioConverter(from: inFormat, to: out) else {
            throw RustError.message(L("Không tạo được bộ chuyển đổi âm thanh"))
        }
        conv.sampleRateConverterQuality = AVAudioQuality.high.rawValue
        converter = conv
        outFormat = out
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: inFormat) { [weak self] buffer, _ in
            self?.process(buffer: buffer)
        }
        engine.prepare()
        try engine.start()
        running = true
    }

    private func process(buffer: AVAudioPCMBuffer) {
        guard let converter, let outFormat, let inData = buffer.floatChannelData?[0] else { return }
        let inFrames = Int(buffer.frameLength)
        guard inFrames > 0, buffer.format.sampleRate > 0 else { return }

        // Level meter (RMS of the first channel, gain-compensated).
        var sum: Float = 0
        for i in 0..<inFrames {
            let v = inData[i]
            sum += v * v
        }
        let rms = (sum / Float(inFrames)).squareRoot()
        onLevel?(rms)

        let ratio = outFormat.sampleRate / buffer.format.sampleRate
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
        if n > 0, let ptr = outBuffer.floatChannelData?[0] {
            onChunk?(UnsafeBufferPointer(start: ptr, count: n))
        }
    }

    func stop() {
        guard running else { return }
        running = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        converter = nil
        outFormat = nil
    }
}

/// One item of the playback queue.
struct PlaybackItem: Equatable {
    let id: String
    let url: URL
    let startMs: Double
    /// End of this item inside the file (0 = until the end of the file).
    let endMs: Double
    let label: String?
}

/// Plays WAV files with a FIFO queue. Live TTS sentences are enqueued as they are synthesized, so every
/// sentence is read aloud completely and in order — a new sentence never cuts off the one being spoken.
final class AudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingJobId: String?
    @Published var playingLabel: String?
    /// Position inside the current queue item (ms) and that item's length.
    @Published var positionMs: Double = 0
    @Published var durationMs: Double = 0
    /// Absolute position inside the file of the current item (session progress bar).
    @Published var filePositionMs: Double = 0
    /// Items still waiting behind the current one.
    @Published var queuedCount: Int = 0
    @Published var lastError: String?

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var queue: [PlaybackItem] = []
    private var current: PlaybackItem?
    private var activeEndMs: Double = 0
    /// Playback speed (0.25 – 3.0). Changing it takes effect immediately, even mid-sentence.
    private(set) var rate: Float = 1.0

    func setRate(_ newRate: Float) {
        let clamped = min(3.0, max(0.25, newRate))
        rate = clamped
        player?.rate = clamped
    }

    /// Manual playback (play button / auto-play of a standalone job): clears any queued sentences.
    func play(url: URL, jobId: String, startMs: Double = 0) {
        clearQueueAndStopPlayer()
        current = PlaybackItem(id: jobId, url: url, startMs: startMs, endMs: 0, label: nil)
        startCurrent()
    }

    /// Queue a file segment for ordered playback (live session sentences). Duplicate (id, startMs) are ignored,
    /// so re-emitted job updates never enqueue the same sentence twice.
    func enqueue(id: String, url: URL, startMs: Double, endMs: Double, label: String? = nil) {
        if let cur = current, cur.id == id, abs(cur.startMs - startMs) < 1 { return }
        if queue.contains(where: { $0.id == id && abs($0.startMs - startMs) < 1 }) { return }
        let item = PlaybackItem(id: id, url: url, startMs: startMs, endMs: endMs, label: label)
        let willQueue = !(current == nil || player == nil)
        LatencyLog.log("play.enqueue", [
            "id": id, "start_ms": Int(startMs), "end_ms": Int(endMs), "queued": willQueue,
        ])
        if current == nil || player == nil {
            current = item
            startCurrent()
        } else {
            queue.append(item)
            queuedCount = queue.count
        }
    }

    /// Stop everything (also clears the queue).
    func stop() {
        clearQueueAndStopPlayer()
        playingJobId = nil
        playingLabel = nil
        positionMs = 0
        durationMs = 0
        filePositionMs = 0
        queuedCount = 0
    }

    /// Toggle a standalone job's own WAV (stops everything if it is the one currently playing).
    func toggle(job: Job) {
        if playingJobId == job.id {
            stop()
            return
        }
        if let path = job.audio_path {
            play(url: URL(fileURLWithPath: path), jobId: job.id)
        }
    }

    private func clearQueueAndStopPlayer() {
        timer?.invalidate()
        timer = nil
        let p = player
        player = nil
        p?.delegate = nil
        p?.stop()
        queue.removeAll()
        current = nil
        queuedCount = 0
    }

    private func startCurrent() {
        timer?.invalidate()
        timer = nil
        let old = player
        player = nil
        old?.delegate = nil
        old?.stop()
        guard let item = current else {
            clearFields()
            return
        }
        do {
            let p = try AVAudioPlayer(contentsOf: item.url)
            p.delegate = self
            p.enableRate = true
            p.prepareToPlay()
            p.rate = rate
            let fileMs = p.duration * 1000
            let start = min(max(0, item.startMs), max(0, fileMs - 20))
            let end = item.endMs > start + 10 ? min(item.endMs, fileMs) : fileMs
            p.currentTime = start / 1000
            player = p
            lastError = nil
            playingJobId = item.id
            playingLabel = item.label
            activeEndMs = end
            durationMs = max(0, end - start)
            positionMs = 0
            filePositionMs = start
            p.play()
            LatencyLog.log("play.start", [
                "id": item.id, "start_ms": Int(start), "end_ms": Int(end),
                "duration_ms": Int(max(0, end - start)), "rate": Double(rate),
            ])
            let t = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
                self?.tick()
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } catch {
            lastError = error.localizedDescription
            current = nil
            finishOrAdvance()
        }
    }

    private func tick() {
        guard let p = player else { return }
        let nowMs = p.currentTime * 1000
        filePositionMs = nowMs
        if let item = current {
            positionMs = max(0, min(durationMs, nowMs - item.startMs))
        }
        if !p.isPlaying || nowMs >= activeEndMs - 5 {
            finishCurrentItem()
        }
    }

    private func finishCurrentItem() {
        guard player != nil else { return }
        timer?.invalidate()
        timer = nil
        let p = player
        player = nil
        p?.delegate = nil
        p?.stop()
        current = nil
        finishOrAdvance()
    }

    private func finishOrAdvance() {
        if !queue.isEmpty {
            current = queue.removeFirst()
            queuedCount = queue.count
            startCurrent()
        } else {
            current = nil
            clearFields()
            queuedCount = 0
        }
    }

    private func clearFields() {
        playingJobId = nil
        playingLabel = nil
        positionMs = 0
        durationMs = 0
        filePositionMs = 0
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.player === player else { return }
            self.finishCurrentItem()
        }
    }
}
