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

    func start() throws {
        guard !running else { return }
        let input = engine.inputNode
        let inFormat = input.outputFormat(forBus: 0)
        guard inFormat.sampleRate > 0, inFormat.channelCount > 0 else {
            throw RustError.message("Không tìm thấy micro khả dụng")
        }
        guard let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false) else {
            throw RustError.message("Không tạo được định dạng 16 kHz")
        }
        guard let conv = AVAudioConverter(from: inFormat, to: out) else {
            throw RustError.message("Không tạo được bộ chuyển đổi âm thanh")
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

/// Plays synthesized WAV files (24 kHz mono, or anything AVAudioPlayer supports) with progress reporting.
final class AudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var playingJobId: String?
    @Published var positionMs: Double = 0
    @Published var durationMs: Double = 0
    @Published var lastError: String?

    private var player: AVAudioPlayer?
    private var timer: Timer?

    /// Plays `url`; `startMs` lets a growing session file resume at the newly appended sentence.
    func play(url: URL, jobId: String, startMs: Double = 0) {
        stop()
        do {
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.prepareToPlay()
            let total = p.duration * 1000
            let start = min(max(0, startMs), max(0, total - 50))
            p.currentTime = start / 1000
            player = p
            lastError = nil
            playingJobId = jobId
            durationMs = total
            positionMs = start
            p.play()
            let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self, let p = self.player else { return }
                self.positionMs = p.currentTime * 1000
                if !p.isPlaying {
                    self.finish()
                }
            }
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } catch {
            lastError = error.localizedDescription
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        player?.delegate = nil
        player?.stop()
        player = nil
        playingJobId = nil
        positionMs = 0
        durationMs = 0
    }

    func toggle(job: Job) {
        if playingJobId == job.id {
            stop()
        } else if let path = job.audio_path {
            play(url: URL(fileURLWithPath: path), jobId: job.id)
        }
    }

    private func finish() {
        stop()
    }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async { [weak self] in
            self?.finish()
        }
    }
}
