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
    let showSpeakers = Set(cues.compactMap { $0.speaker }).count > 1
    for cue in cues.sorted(by: { $0.start_ms < $1.start_ms }) {
        var text = cue.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { continue }
        if showSpeakers, let speaker = cue.speaker {
            text = "[\(L("Người nói {0}", speaker))] \(text)"
        }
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

/// Desired starts on the original timeline for translated cues, paired with source cues.
func desiredStartsFor(sourceCues: [Cue], ttsCues: [Cue]) -> [Int] {
    let scues = sourceCues.sorted { $0.start_ms < $1.start_ms }
    let tcues = ttsCues.sorted { $0.start_ms < $1.start_ms }
    guard !tcues.isEmpty else { return [] }
    guard !scues.isEmpty else { return tcues.map { $0.start_ms } }
    if scues.count == tcues.count {
        return scues.map { max(0, $0.start_ms) }
    }
    let firstSrc = scues.first!.start_ms
    let lastSrc = max(scues.last!.end_ms, firstSrc + 1)
    let totalTts = Double(max(tcues.last!.end_ms, 1))
    return tcues.map { c in
        firstSrc + Int(Double(max(0, c.start_ms)) / totalTts * Double(lastSrc - firstSrc))
    }
}

/// Translated SRT cues aligned to the ORIGINAL audio timeline (used for standalone file jobs
/// where only SRT export is needed; live-session exports use `syncedCues(session:)`).
func alignCuesToSource(sourceCues: [Cue], ttsCues: [Cue]) -> [Cue] {
    let scues = sourceCues.sorted { $0.start_ms < $1.start_ms }
    let tcues = ttsCues.sorted { $0.start_ms < $1.start_ms }
    guard !tcues.isEmpty else { return [] }
    guard !scues.isEmpty else { return tcues }
    let desired = desiredStartsFor(sourceCues: scues, ttsCues: tcues)
    var out: [Cue] = []
    for (i, c) in tcues.enumerated() {
        let start = max(0, desired[i])
        let rawEnd = start + max(1, c.end_ms - c.start_ms)
        let end: Int
        if i + 1 < desired.count {
            let nextStart = max(start + 1, desired[i + 1])
            end = min(rawEnd, nextStart)
        } else {
            end = rawEnd
        }
        out.append(Cue(start_ms: start, end_ms: max(start + 1, end), text: c.text, speaker: c.speaker))
    }
    return out
}

private let syncGapMs = 60
private let maxSyncSpeed: Float = 3.0

private struct SyncItem {
    let ttsStartMs: Int
    let ttsEndMs: Int
    let desiredStartMs: Int
    let cues: [Cue]
}

private struct SyncBlock {
    let sourceTtsStartMs: Int
    let sourceTtsEndMs: Int
    let outputStartMs: Int
    let rate: Float
    let outputDurationMs: Int
    let cues: [Cue]
}

private func sourceAudioDurationMs(_ session: SessionGroup) -> Int {
    if let path = session.sourceAudioPath, FileManager.default.fileExists(atPath: path),
       let file = try? AVAudioFile(forReading: URL(fileURLWithPath: path)), file.processingFormat.sampleRate > 0 {
        let ms = Int((Double(file.length) / file.processingFormat.sampleRate * 1000.0).rounded())
        if ms > 0 { return ms }
    }
    return session.sourceCues.map { $0.end_ms }.max() ?? 0
}

private func syncItems(session: SessionGroup) -> [SyncItem] {
    let jobs = session.jobs
    if jobs.count == 1, let job = jobs.first, job.finalized == true {
        let tcues = (job.tts_cues ?? []).sorted { $0.start_ms < $1.start_ms }
        let scues = (job.source_cues ?? []).sorted { $0.start_ms < $1.start_ms }
        guard !tcues.isEmpty, !scues.isEmpty else { return [] }
        let desired = desiredStartsFor(sourceCues: scues, ttsCues: tcues)
        return tcues.enumerated().map { j, c in
            SyncItem(
                ttsStartMs: c.start_ms,
                ttsEndMs: max(c.end_ms, c.start_ms + 1),
                desiredStartMs: max(0, desired[j]),
                cues: [c]
            )
        }
    }
    var items: [SyncItem] = []
    var prevDesired = 0
    var hasPrev = false
    for job in jobs {
        let tcues = (job.tts_cues ?? []).sorted { $0.start_ms < $1.start_ms }
        guard let first = tcues.first, let last = tcues.last else { continue }
        let srcStart = (job.source_cues ?? []).sorted { $0.start_ms < $1.start_ms }.first?.start_ms
        let desired = srcStart.map { max(0, $0) } ?? (hasPrev ? prevDesired + syncGapMs : 0)
        items.append(SyncItem(
            ttsStartMs: first.start_ms,
            ttsEndMs: max(last.end_ms, first.start_ms + 1),
            desiredStartMs: desired,
            cues: tcues
        ))
        prevDesired = desired
        hasPrev = true
    }
    return items
}

/// Place each dubbed block on the original timeline; speed it up (pitch-preserving, up to 3×)
/// whenever it would otherwise be longer than the time left before the next original sentence.
private func syncLayout(session: SessionGroup) -> [SyncBlock] {
    let items = syncItems(session: session)
    guard !items.isEmpty else { return [] }
    let sourceEnd = max(sourceAudioDurationMs(session), items.last!.desiredStartMs + 1)
    var blocks: [SyncBlock] = []
    var prevEnd = 0
    var hasPrev = false
    for (i, item) in items.enumerated() {
        let dur = max(1, item.ttsEndMs - item.ttsStartMs)
        let nextDesired = i + 1 < items.count ? items[i + 1].desiredStartMs : nil
        let slotEnd = nextDesired.map { max($0 - syncGapMs, item.desiredStartMs + 1) } ?? max(sourceEnd, item.desiredStartMs + 1)
        let start = hasPrev ? max(item.desiredStartMs, prevEnd + syncGapMs) : max(0, item.desiredStartMs)
        let available = max(1, slotEnd - start)
        let rate: Float = dur > available ? min(maxSyncSpeed, Float(dur) / Float(available)) : 1.0
        let outDur = max(1, Int((Double(dur) / Double(rate)).rounded()))
        var outCues: [Cue] = []
        for c in item.cues {
            let relStart = max(0, c.start_ms - item.ttsStartMs)
            let relEnd = max(relStart + 1, c.end_ms - item.ttsStartMs)
            let cs = start + Int((Double(relStart) / Double(rate)).rounded())
            let ce = max(cs + 1, start + Int((Double(relEnd) / Double(rate)).rounded()))
            outCues.append(Cue(start_ms: cs, end_ms: ce, text: c.text, speaker: c.speaker))
        }
        blocks.append(SyncBlock(
            sourceTtsStartMs: item.ttsStartMs,
            sourceTtsEndMs: item.ttsEndMs,
            outputStartMs: start,
            rate: rate,
            outputDurationMs: outDur,
            cues: outCues
        ))
        prevEnd = start + outDur
        hasPrev = true
    }
    return blocks
}

/// Translated cues for a live session on the original audio timeline (with speedup-adjusted durations).
func syncedCues(session: SessionGroup) -> [Cue] {
    return syncLayout(session: session).flatMap { $0.cues }
}

/// Translated SRT cues on the original audio timeline for any history entry.
func alignedTranslatedCues(for entry: HistoryEntry) -> [Cue] {
    if let session = entry.session {
        let cues = syncedCues(session: session)
        if !cues.isEmpty { return cues }
    }
    if let job = entry.job {
        let sc = job.source_cues ?? []
        let tc = job.tts_cues ?? []
        if !sc.isEmpty && !tc.isEmpty {
            return alignCuesToSource(sourceCues: sc, ttsCues: tc)
        }
    }
    return entry.ttsCues
}

/// Pitch-preserving offline time compression (rate > 1) using AVAudioUnitTimePitch.
func timeStretch(_ samples: [Float], sampleRate: Double, rate: Float) -> [Float] {
    if rate <= 1.0001 || samples.isEmpty { return samples }
    let target = max(1, Int((Double(samples.count) / Double(rate)).rounded()))
    var stretched: [Float]? = nil
    autoreleasepool {
        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1)!
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        let pitch = AVAudioUnitTimePitch()
        pitch.rate = rate
        pitch.overlap = 8.0
        engine.attach(player)
        engine.attach(pitch)
        engine.connect(player, to: pitch, format: format)
        engine.connect(pitch, to: engine.mainMixerNode, format: format)
        let inFrames = AVAudioFrameCount(samples.count)
        guard let inBuf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: inFrames) else { return }
        inBuf.frameLength = inFrames
        inBuf.floatChannelData![0].update(from: samples, count: samples.count)
        let maxFrames: AVAudioFrameCount = 4096
        do {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: maxFrames)
            try engine.start()
        } catch {
            return
        }
        player.scheduleBuffer(inBuf, at: nil, options: [], completionHandler: nil)
        player.play()
        guard let outBuf = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: maxFrames) else { return }
        var out: [Float] = []
        out.reserveCapacity(target)
        let maxLoops = max(64, target / Int(maxFrames) + 64)
        var loops = 0
        while out.count < target + 4096 && loops < maxLoops {
            do {
                let status = try engine.renderOffline(maxFrames, to: outBuf)
                if status == .success, outBuf.frameLength > 0 {
                    out.append(contentsOf: UnsafeBufferPointer(start: outBuf.floatChannelData![0], count: Int(outBuf.frameLength)))
                } else if status == .insufficientDataFromInputNode {
                    // allow one or two flush renders
                } else if status == .cannotDoInCurrentContext {
                    loops += 1
                    continue
                } else {
                    break
                }
            } catch {
                break
            }
            loops += 1
        }
        if out.count > target {
            out.removeLast(out.count - target)
        } else if out.count < target {
            out.append(contentsOf: [Float](repeating: 0, count: target - out.count))
        }
        if out.isEmpty {
            out = samples
        }
        stretched = out
    }
    return stretched ?? samples
}

/// Build the "sync with SRT" variant of a live session's dubbed audio: each sentence is placed
/// at its original timestamp, sped up if needed to avoid overlapping the next sentence.
func buildSyncedDub(session: SessionGroup) -> SyncedDub? {
    guard let ttsPath = session.ttsAudioPath else { return nil }
    guard let (pcm, rate) = readWavFloat(url: URL(fileURLWithPath: ttsPath)), rate > 0 else { return nil }
    let sr = Int(rate.rounded())
    let layout = syncLayout(session: session)
    guard !layout.isEmpty else { return nil }
    var out: [Float] = []
    var cues: [Cue] = []
    for block in layout {
        let s = max(0, min(pcm.count, block.sourceTtsStartMs * sr / 1000))
        let e = max(s, min(pcm.count, block.sourceTtsEndMs * sr / 1000))
        guard e > s else { continue }
        var audio = Array(pcm[s..<e])
        let targetSamples = max(1, block.outputDurationMs * sr / 1000)
        if block.rate > 1.001 {
            audio = timeStretch(audio, sampleRate: Double(sr), rate: block.rate)
        }
        if audio.count > targetSamples {
            audio.removeLast(audio.count - targetSamples)
        } else if audio.count < targetSamples {
            audio.append(contentsOf: [Float](repeating: 0, count: targetSamples - audio.count))
        }
        let startSample = block.outputStartMs * sr / 1000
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
        cues.append(contentsOf: block.cues)
        _ = block
    }
    guard !cues.isEmpty else { return nil }
    return SyncedDub(samples: out, sampleRate: sr, cues: cues)
}
