import AVFoundation
import Foundation

/// SRT subtitle helpers: export the source transcript on the original audio timeline, and the
/// translation on the dubbed (TTS) audio timeline.

func srtTime(_ ms: Int) -> String {
    let v = max(0, ms)
    return String(format: "%02d:%02d:%02d,%03d", v / 3_600_000, (v % 3_600_000) / 60_000, (v % 60_000) / 1_000, v % 1_000)
}

func srtString(_ cues: [Cue]) -> String {
    var out = ""
    var index = 1
    for cue in cues.sorted(by: { $0.start_ms < $1.start_ms }) {
        let text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { continue }
        let start = max(0, cue.start_ms)
        let end = max(start + 1, cue.end_ms)
        out += "\(index)\n\(srtTime(start)) --> \(srtTime(end))\n\(text)\n\n"
        index += 1
    }
    return out
}

/// Timestamp for default export file names, e.g. 20261231-193305.
func fileStamp(_ ms: UInt64) -> String {
    let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyyMMdd-HHmmss"
    return f.string(from: date)
}

/// Suggested file name for an export, e.g. "bamboo-20261231-193305-goc.wav".
func exportName(_ entry: HistoryEntry, suffix: String, ext: String) -> String {
    "bamboo-\(fileStamp(entry.createdMs))-\(suffix).\(ext)"
}


// MARK: - Synced dub (sentences placed on the original timeline)

/// A translated track placed on the ORIGINAL audio timeline: every dubbed sentence starts at its source
/// sentence's timestamp (silence is padded as needed) plus the SRT cues matching those placed times.
struct SyncedDub {
    let samples: [Float]
    let sampleRate: Int
    let cues: [Cue]
}

/// Read a mono float32 WAV (24 kHz session TTS file) into samples.
func readWavFloat(url: URL) -> (samples: [Float], sampleRate: Double)? {
    guard let file = try? AVAudioFile(forReading: url) else { return nil }
    let format = file.processingFormat
    let frames = AVAudioFrameCount(file.length)
    guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
    do {
        try file.read(into: buffer)
    } catch {
        return nil
    }
    guard let ptr = buffer.floatChannelData?[0] else { return nil }
    let n = Int(buffer.frameLength)
    return (Array(UnsafeBufferPointer(start: ptr, count: n)), format.sampleRate)
}

/// Write mono float32 samples as a 16-bit PCM WAV.
func writeWav16(_ samples: [Float], sampleRate: Int, to url: URL) throws {
    let dataSize = samples.count * 2
    var data = Data(capacity: 44 + dataSize)
    func appendU32(_ v: UInt32) {
        var x = v.littleEndian
        withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
    }
    func appendU16(_ v: UInt16) {
        var x = v.littleEndian
        withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
    }
    data.append(contentsOf: Array("RIFF".utf8))
    appendU32(UInt32(36 + dataSize))
    data.append(contentsOf: Array("WAVE".utf8))
    data.append(contentsOf: Array("fmt ".utf8))
    appendU32(16)
    appendU16(1) // PCM
    appendU16(1) // mono
    appendU32(UInt32(sampleRate))
    appendU32(UInt32(sampleRate * 2))
    appendU16(2)
    appendU16(16)
    data.append(contentsOf: Array("data".utf8))
    appendU32(UInt32(dataSize))
    var pcm = [Int16](repeating: 0, count: samples.count)
    for i in 0..<samples.count {
        pcm[i] = Int16(max(-1.0, min(1.0, samples[i])) * 32767.0)
    }
    pcm.withUnsafeBufferPointer { buf in
        guard let base = buf.baseAddress else { return }
        let bytes = UnsafeRawPointer(base).assumingMemoryBound(to: UInt8.self)
        data.append(bytes, count: dataSize)
    }
    try data.write(to: url, options: .atomic)
}

/// Build the "sync with SRT" variant of a live session's dubbed audio: each sentence of a job is taken
/// from the session TTS file (its tts_cues range) and placed at the job's source timestamp. If the dubbed
/// sentence would overlap the previous one, it starts right after it (60 ms gap) instead.
func buildSyncedDub(session: SessionGroup) -> SyncedDub? {
    guard let ttsPath = session.ttsAudioPath else { return nil }
    guard let (pcm, rate) = readWavFloat(url: URL(fileURLWithPath: ttsPath)), rate > 0 else { return nil }
    let sr = Int(rate.rounded())
    let gapMs = 60
    var out: [Float] = []
    var cues: [Cue] = []
    var prevEndMs = 0

    // Finalized sessions are one full-session job: align each translated cue with its source cue.
    if session.jobs.count == 1, let job = session.jobs.first, job.finalized == true {
        let tcues = (job.tts_cues ?? []).sorted { $0.start_ms < $1.start_ms }
        let scues = (job.source_cues ?? []).sorted { $0.start_ms < $1.start_ms }
        guard !tcues.isEmpty, !scues.isEmpty else { return nil }
        let firstSrc = scues.first!.start_ms
        let lastSrc = max(scues.last!.end_ms, firstSrc + 1)
        let totalTts = Double(max(tcues.last!.end_ms, 1))
        for (i, c) in tcues.enumerated() {
            let s = max(0, min(pcm.count, c.start_ms * sr / 1000))
            let e = max(s, min(pcm.count, c.end_ms * sr / 1000))
            guard e > s else { continue }
            let audio = Array(pcm[s..<e])
            let durMs = Int((Double(audio.count) * 1000.0 / Double(sr)).rounded())
            let desired: Int
            if tcues.count == scues.count {
                desired = scues[i].start_ms
            } else {
                desired = firstSrc + Int(Double(c.start_ms) / totalTts * Double(lastSrc - firstSrc))
            }
            let startMs = max(desired, prevEndMs + gapMs)
            let startSample = startMs * sr / 1000
            let endSample = startSample + audio.count
            if out.count < startSample {
                out.append(contentsOf: [Float](repeating: 0, count: startSample - out.count))
            }
            if endSample > out.count {
                out.append(contentsOf: [Float](repeating: 0, count: endSample - out.count))
            }
            for (j, v) in audio.enumerated() {
                out[startSample + j] = v
            }
            cues.append(Cue(start_ms: startMs, end_ms: startMs + durMs, text: c.text))
            prevEndMs = startMs + durMs
        }
        guard !cues.isEmpty else { return nil }
        return SyncedDub(samples: out, sampleRate: sr, cues: cues)
    }

    for job in session.jobs {
        let tcues = (job.tts_cues ?? []).sorted { $0.start_ms < $1.start_ms }
        guard let first = tcues.first, let last = tcues.last else { continue }
        // A job's dubbed audio is contiguous inside the session TTS file: [first.start, last.end].
        let s = max(0, min(pcm.count, first.start_ms * sr / 1000))
        let e = max(s, min(pcm.count, last.end_ms * sr / 1000))
        guard e > s else { continue }
        let audio = Array(pcm[s..<e])
        let durMs = Int((Double(audio.count) * 1000.0 / Double(sr)).rounded())

        let desiredStart = job.source_cues?.first?.start_ms ?? (prevEndMs + gapMs)
        let startMs = max(desiredStart, prevEndMs + gapMs)
        let startSample = startMs * sr / 1000
        let endSample = startSample + audio.count
        if out.count < startSample {
            out.append(contentsOf: [Float](repeating: 0, count: startSample - out.count))
        }
        if endSample > out.count {
            out.append(contentsOf: [Float](repeating: 0, count: endSample - out.count))
        }
        for (i, v) in audio.enumerated() {
            out[startSample + i] = v
        }
        // Cues for the placed sentences (offsets relative to the job's first cue).
        for c in tcues {
            let cs = startMs + (c.start_ms - first.start_ms)
            let ce = max(cs + 1, startMs + (c.end_ms - first.start_ms))
            cues.append(Cue(start_ms: cs, end_ms: ce, text: c.text))
        }
        prevEndMs = startMs + durMs
    }
    guard !cues.isEmpty else { return nil }
    return SyncedDub(samples: out, sampleRate: sr, cues: cues)
}
