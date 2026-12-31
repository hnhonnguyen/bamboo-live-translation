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
