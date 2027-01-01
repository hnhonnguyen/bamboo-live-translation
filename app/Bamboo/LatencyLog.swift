import Foundation

/// Shared latency diagnostics log (same file as the Rust core): `<data_dir>/logs/latency.log`.
/// Writes asynchronously on a serial queue so audio/main threads are never blocked.
enum LatencyLog {
    private static let queue = DispatchQueue(label: "com.bamboo.latency-log", qos: .utility)
    private static let formatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        f.timeZone = TimeZone(secondsFromGMT: 0)
        return f
    }()

    static var directoryURL: URL {
        if let env = ProcessInfo.processInfo.environment["BAMBOO_DATA_DIR"], !env.isEmpty {
            return URL(fileURLWithPath: env).appendingPathComponent("logs", isDirectory: true)
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("com.bamboo.livetranslation", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
    }

    static var fileURL: URL { directoryURL.appendingPathComponent("latency.log") }

    /// Creates the logs directory and an empty log file synchronously (used by the Settings button).
    static func ensureFile() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: fileURL.path) {
            fm.createFile(atPath: fileURL.path, contents: nil)
        }
    }

    static func log(_ event: String, _ fields: [String: Any] = [:]) {
        let pairs = fields.keys.sorted().map { key -> String in
            let value = "\(fields[key] ?? "")".replacingOccurrences(of: " ", with: "_")
            return "\(key)=\(value)"
        }.joined(separator: " ")
        queue.async {
            let timestamp = formatter.string(from: Date())
            let line = pairs.isEmpty
                ? "\(timestamp) [swift] \(event)\n"
                : "\(timestamp) [swift] \(event) \(pairs)\n"
            let fm = FileManager.default
            try? fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            if let attrs = try? fm.attributesOfItem(atPath: fileURL.path),
               let size = attrs[.size] as? NSNumber,
               size.intValue > 5 * 1024 * 1024 {
                let old = directoryURL.appendingPathComponent("latency.log.1")
                try? fm.removeItem(at: old)
                try? fm.moveItem(at: fileURL, to: old)
            }
            if !fm.fileExists(atPath: fileURL.path) {
                fm.createFile(atPath: fileURL.path, contents: nil)
            }
            if let handle = try? FileHandle(forWritingTo: fileURL) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: Data(line.utf8))
            }
        }
    }
}
