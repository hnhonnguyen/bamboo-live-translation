import AVFoundation
import CoreML
import Foundation

/// On-device speaker diarization for finalized live sessions.
///
/// Uses the bundled WeSpeaker V2 CoreML model (pyannote / WeSpeaker, CC-BY-4.0, converted by
/// Fluid Inference) to compute one 256-d speaker embedding per ASR sentence, then clusters the
/// sentences with average-linkage agglomerative clustering into at most 2 speakers. No network access is used.
final class SpeakerDiarizer {
    static let shared = SpeakerDiarizer()

    private let lock = NSLock()
    private var model: MLModel?
    private var modelLoadFailed = false

    private let sampleRate = 16_000
    private let windowSamples = 160_000
    private let maskFrames = 589
    private let embeddingDim = 256
    /// Cosine-similarity threshold for merging two sentences into the same speaker cluster.
    private let mergeThreshold: Float = 0.55
    private let maxSpeakers = 2

    private struct CueReq: Decodable {
        let start_ms: Int
        let end_ms: Int
    }

    /// Labels each cue with a 1-based speaker id. `cuesJson` is `[{"start_ms":..,"end_ms":..}, ...]`.
    /// Returns `{"speakers":[...]}` or nil when the model / audio is unavailable.
    func diarize(wavPath: String, cuesJson: String) -> String? {
        guard let data = cuesJson.data(using: .utf8),
              let cues = try? JSONDecoder().decode([CueReq].self, from: data),
              !cues.isEmpty
        else { return nil }

        lock.lock()
        defer { lock.unlock() }

        guard let model = ensureModel() else { return nil }
        guard let (samples, rate) = Self.readSamples(wavPath: wavPath), rate == sampleRate else { return nil }

        var validCueIndices: [Int] = []
        var embeddings: [[Float]] = []
        for (i, cue) in cues.enumerated() {
            let s = max(0, min(samples.count, cue.start_ms * sampleRate / 1000))
            let e = max(s, min(samples.count, cue.end_ms * sampleRate / 1000))
            // Ignore sub-100 ms fragments; they inherit a neighbour's label afterwards.
            guard e - s >= sampleRate / 10 else { continue }
            if let emb = embedding(samples: samples, start: s, end: e, model: model) {
                validCueIndices.append(i)
                embeddings.append(emb)
            }
        }
        guard !embeddings.isEmpty else { return nil }

        let labels = cluster(embeddings)
        var result = [Int?](repeating: nil, count: cues.count)
        for (k, cueIndex) in validCueIndices.enumerated() where k < labels.count {
            result[cueIndex] = labels[k]
        }
        // Short/unembedded cues inherit the previous speaker (or the next one at the very start).
        var last: Int?
        for i in 0..<result.count {
            if let v = result[i] { last = v } else if let last { result[i] = last }
        }
        var next: Int?
        for i in stride(from: result.count - 1, through: 0, by: -1) {
            if let v = result[i] { next = v } else if let next { result[i] = next }
        }
        let speakers = result.map { $0 ?? 1 }
        guard let out = try? JSONSerialization.data(withJSONObject: ["speakers": speakers]),
              let text = String(data: out, encoding: .utf8)
        else { return nil }
        return text
    }

    // MARK: - Model

    private func ensureModel() -> MLModel? {
        if let model { return model }
        if modelLoadFailed { return nil }
        var candidates: [String] = []
        if let env = ProcessInfo.processInfo.environment["BAMBOO_DIARIZER_MODEL"], !env.isEmpty {
            candidates.append(env)
        }
        if let res = Bundle.main.resourceURL {
            candidates.append(res.appendingPathComponent("models/wespeaker_v2.mlmodelc").path)
        }
        for path in candidates where FileManager.default.fileExists(atPath: path) {
            let config = MLModelConfiguration()
            config.computeUnits = .all
            if let loaded = try? MLModel(contentsOf: URL(fileURLWithPath: path), configuration: config) {
                model = loaded
                return loaded
            }
        }
        modelLoadFailed = true
        return nil
    }

    private static func readSamples(wavPath: String) -> (samples: [Float], rate: Int)? {
        let url = URL(fileURLWithPath: wavPath)
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        let format = file.processingFormat
        let rate = Int(format.sampleRate.rounded())
        guard rate > 0, format.channelCount >= 1 else { return nil }
        let frames = AVAudioFrameCount(file.length)
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        do {
            try file.read(into: buffer)
        } catch {
            return nil
        }
        guard let ptr = buffer.floatChannelData?[0] else { return nil }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return nil }
        let samples = Array(UnsafeBufferPointer(start: ptr, count: n))
        return (samples, rate)
    }

    // MARK: - Embeddings

    private func embedding(samples: [Float], start: Int, end: Int, model: MLModel) -> [Float]? {
        let len = end - start
        guard len > 0 else { return nil }
        if len <= windowSamples {
            return embedWindow(Array(samples[start..<end]), model: model)
        }
        // Long sentence (>10 s): average normalized embeddings of up to three 10 s windows.
        let offsets = [0, (len - windowSamples) / 2, len - windowSamples]
        var sum = [Float](repeating: 0, count: embeddingDim)
        var count = 0
        for off in offsets {
            let s = start + off
            if let v = embedWindow(Array(samples[s..<(s + windowSamples)]), model: model) {
                for i in 0..<embeddingDim { sum[i] += v[i] }
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return normalize(sum)
    }

    private func embedWindow(_ slice: [Float], model: MLModel) -> [Float]? {
        guard let waveform = try? MLMultiArray(shape: [3, NSNumber(value: windowSamples)], dataType: .float32),
              let mask = try? MLMultiArray(shape: [3, NSNumber(value: maskFrames)], dataType: .float32)
        else { return nil }
        let wp = waveform.dataPointer.assumingMemoryBound(to: Float.self)
        let mp = mask.dataPointer.assumingMemoryBound(to: Float.self)
        memset(wp, 0, 3 * windowSamples * MemoryLayout<Float>.size)
        memset(mp, 0, 3 * maskFrames * MemoryLayout<Float>.size)

        // Slot 0 only (the model is a batch of 3); repeat-pad the sentence to the 10 s window.
        let n = min(slice.count, windowSamples)
        slice.withUnsafeBufferPointer { src in
            guard let base = src.baseAddress, n > 0 else { return }
            wp.update(from: base, count: n)
            var pos = n
            while pos < windowSamples {
                let copy = min(n, windowSamples - pos)
                (wp + pos).update(from: base, count: copy)
                pos += copy
            }
        }
        for i in 0..<maskFrames { mp[i] = 1.0 }

        guard let provider = try? MLDictionaryFeatureProvider(dictionary: [
            "waveform": MLFeatureValue(multiArray: waveform),
            "mask": MLFeatureValue(multiArray: mask),
        ]) else { return nil }
        guard let out = try? model.prediction(from: provider),
              let emb = out.featureValue(for: "embedding")?.multiArrayValue
        else { return nil }
        let p = emb.dataPointer.assumingMemoryBound(to: Float.self)
        var v = [Float](repeating: 0, count: embeddingDim)
        for i in 0..<embeddingDim { v[i] = p[i] }
        return normalize(v)
    }

    private func normalize(_ v: [Float]) -> [Float]? {
        var norm: Float = 0
        for x in v { norm += x * x }
        norm = sqrt(norm)
        guard norm > 1e-8 else { return nil }
        let inv = 1 / norm
        return v.map { $0 * inv }
    }

    // MARK: - Clustering

    private func cluster(_ embeddings: [[Float]]) -> [Int] {
        let n = embeddings.count
        if n == 0 { return [] }
        if n == 1 { return [1] }
        var sim = [Float](repeating: 0, count: n * n)
        for i in 0..<n {
            for j in (i + 1)..<n {
                var dot: Float = 0
                let a = embeddings[i]
                let b = embeddings[j]
                for k in 0..<embeddingDim where k < a.count && k < b.count {
                    dot += a[k] * b[k]
                }
                sim[i * n + j] = dot
                sim[j * n + i] = dot
            }
        }
        func averageSimilarity(_ a: [Int], _ b: [Int]) -> Float {
            var sum: Float = 0
            var pairs = 0
            for i in a {
                for j in b {
                    sum += sim[i * n + j]
                    pairs += 1
                }
            }
            return pairs > 0 ? sum / Float(pairs) : -1
        }

        var clusters: [[Int]] = (0..<n).map { [$0] }
        while clusters.count > 1 {
            var bestI = 0
            var bestJ = 1
            var bestSim: Float = -2
            for i in 0..<clusters.count {
                for j in (i + 1)..<clusters.count {
                    let s = averageSimilarity(clusters[i], clusters[j])
                    if s > bestSim {
                        bestSim = s
                        bestI = i
                        bestJ = j
                    }
                }
            }
            if clusters.count <= maxSpeakers && bestSim < mergeThreshold { break }
            clusters[bestI].append(contentsOf: clusters[bestJ])
            clusters.remove(at: bestJ)
        }

        let ordered = clusters.sorted { ($0.min() ?? 0) < ($1.min() ?? 0) }
        var labels = [Int](repeating: 1, count: n)
        for (newIndex, members) in ordered.enumerated() {
            for idx in members { labels[idx] = newIndex + 1 }
        }
        return labels
    }
}
