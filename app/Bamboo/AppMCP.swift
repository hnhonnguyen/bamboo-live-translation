import AppKit
import CoreFoundation
import Darwin
import Foundation

/// MCP server hosted by the running Bamboo app (Streamable HTTP, localhost only).
///
/// Endpoint: `http://127.0.0.1:8765/mcp` (override with `BAMBOO_MCP_PORT`; enable/disable in
/// Settings → MCP or persist `mcp_enabled` in settings.json; env `BAMBOO_MCP_DISABLE=1` forces it off).
/// Tools control the real app UI/live session (sources, start/stop, settings, history, file/text
/// submission) and `bamboo_events` streams recorded core events.
final class AppMCPServer {
    private weak var model: AppModel?
    private let lock = NSLock()
    private let acceptQueue = DispatchQueue(label: "com.bamboo.mcp.accept", qos: .utility)
    private var listenFD: Int32 = -1
    private var listening = false
    private var terminateObserver: NSObjectProtocol?
    private var port: UInt16 = 0
    private var endpointURL = ""
    private var appVersion = ""
    private var loggedEnvDisabled = false

    /// True while the HTTP listener is actually bound.
    var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listening
    }

    /// Actual endpoint URL while running ("" when disabled/stopped).
    var activeEndpointURL: String {
        lock.lock()
        defer { lock.unlock() }
        return listening ? endpointURL : ""
    }

    // MARK: - Event buffer (raw core events + bridge-local toasts)

    private struct BufferedEvent {
        let seq: UInt64
        let event: String
        let ts: Int
        let payload: Any
    }

    private let eventCondition = NSCondition()
    private var events: [BufferedEvent] = []
    private var nextSeq: UInt64 = 1
    private let maxBufferedEvents = 2000

    // MARK: - Lifecycle

    /// Apply the persisted `mcp_enabled` setting (and env override) on the main thread.
    /// Starts or stops the localhost listener without restarting the app.
    func apply(enabled: Bool, model: AppModel) {
        lock.lock()
        self.model = model
        if appVersion.isEmpty { appVersion = model.version }
        let envDisabled = ProcessInfo.processInfo.environment["BAMBOO_MCP_DISABLE"] == "1"
        let currently = listening
        let logEnv = envDisabled && enabled && !loggedEnvDisabled
        if logEnv { loggedEnvDisabled = true }
        lock.unlock()
        if logEnv {
            LatencyLog.log("mcp.disabled", ["reason": "env"])
        }
        if enabled && !envDisabled {
            if !currently {
                startListener()
            }
        } else if currently {
            stopListener(reason: enabled ? "env" : "setting")
        }
    }

    private func startListener() {
        let envPort = ProcessInfo.processInfo.environment["BAMBOO_MCP_PORT"].flatMap { UInt16($0) }
        let basePort = envPort ?? 8765
        var bound: (Int32, UInt16)?
        if basePort == 0 {
            bound = bindListener(port: 0)
        } else {
            for offset in UInt16(0)..<UInt16(20) {
                if let b = bindListener(port: basePort &+ offset) {
                    bound = b
                    break
                }
            }
        }
        guard let (fd, actualPort) = bound else {
            LatencyLog.log("mcp.error", ["stage": "bind", "port": Int(basePort)])
            return
        }
        lock.lock()
        if listening {
            lock.unlock()
            shutdown(fd, SHUT_RDWR)
            close(fd)
            return
        }
        listenFD = fd
        port = actualPort
        endpointURL = "http://127.0.0.1:\(actualPort)/mcp"
        listening = true
        let url = endpointURL
        lock.unlock()

        writeEndpointFile(url: url, port: actualPort)
        LatencyLog.log("mcp.ready", ["url": url, "transport": "streamable-http"])

        if terminateObserver == nil {
            terminateObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.willTerminateNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.stopListener(reason: "terminate")
            }
        }
        acceptQueue.async { [weak self] in
            self?.acceptLoop(fd)
        }
    }

    private func stopListener(reason: String) {
        lock.lock()
        let fd = listenFD
        listenFD = -1
        let was = listening
        listening = false
        port = 0
        endpointURL = ""
        lock.unlock()
        guard was || fd >= 0 else { return }
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
        let dir = LatencyLog.directoryURL.deletingLastPathComponent()
        let file = dir.appendingPathComponent("mcp-endpoint.json")
        try? FileManager.default.removeItem(at: file)
        LatencyLog.log("mcp.stopped", ["reason": reason])
    }

    private func writeEndpointFile(url: String, port: UInt16) {
        let dir = LatencyLog.directoryURL.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let payload: [String: Any] = [
            "url": url,
            "port": Int(port),
            "transport": "streamable-http",
            "protocol_version": "2025-06-18",
            "pid": Int(getpid()),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("mcp-endpoint.json"), options: .atomic)
        }
    }

    // MARK: - Event recording / queries

    func recordEvent(name: String, payloadData: Data) {
        let payload = (try? JSONSerialization.jsonObject(with: payloadData, options: [.fragmentsAllowed])) ?? NSNull()
        appendEvent(name: name, payload: payload)
    }

    func recordLocal(event: String, payload: [String: Any]) {
        appendEvent(name: event, payload: payload)
    }

    private func appendEvent(name: String, payload: Any) {
        eventCondition.lock()
        let seq = nextSeq
        nextSeq += 1
        events.append(BufferedEvent(seq: seq, event: name, ts: nowMs(), payload: payload))
        if events.count > maxBufferedEvents {
            events.removeFirst(events.count - maxBufferedEvents)
        }
        eventCondition.broadcast()
        eventCondition.unlock()
    }

    private func latestSeq() -> UInt64 {
        eventCondition.lock()
        let value = nextSeq - 1
        eventCondition.unlock()
        return value
    }

    private func waitEvents(afterSeq: UInt64?, filter: Set<String>?, limit: Int, timeoutMs: Int) -> [String: Any] {
        let safeLimit = max(1, min(limit, 1000))
        eventCondition.lock()
        let baseline = afterSeq ?? (nextSeq - 1)
        let deadline = Date().addingTimeInterval(Double(max(0, timeoutMs)) / 1000.0)
        var timedOut = false

        func collect() -> [BufferedEvent] {
            var out: [BufferedEvent] = []
            for e in events where e.seq > baseline {
                if let filter, !filter.contains(e.event) { continue }
                out.append(e)
                if out.count >= safeLimit { break }
            }
            return out
        }

        var picked = collect()
        if picked.isEmpty && timeoutMs > 0 {
            while picked.isEmpty {
                if !eventCondition.wait(until: deadline) {
                    timedOut = true
                    break
                }
                picked = collect()
                if picked.isEmpty && Date() >= deadline {
                    timedOut = true
                    break
                }
            }
        }
        let latest = nextSeq - 1
        eventCondition.unlock()

        let after = picked.last?.seq ?? baseline
        let arr: [[String: Any]] = picked.map { e in
            [
                "seq": e.seq,
                "event": e.event,
                "ts": e.ts,
                "payload": e.payload,
            ]
        }
        return [
            "events": arr,
            "latest_seq": latest,
            "after_seq": after,
            "timed_out": timedOut,
        ]
    }

    private func waitForNextEvent(afterSeq: UInt64, timeoutMs: Int) -> UInt64 {
        eventCondition.lock()
        let deadline = Date().addingTimeInterval(Double(max(0, timeoutMs)) / 1000.0)
        while nextSeq - 1 <= afterSeq {
            if !eventCondition.wait(until: deadline) { break }
            if Date() >= deadline { break }
        }
        let latest = nextSeq - 1
        eventCondition.unlock()
        return latest
    }

    // MARK: - HTTP listener

    private func bindListener(port: UInt16) -> (Int32, UInt16)? {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        _ = "127.0.0.1".withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }
        let bindRC = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRC == 0 else {
            close(fd)
            return nil
        }
        guard listen(fd, 16) == 0 else {
            close(fd)
            return nil
        }
        var bound = sockaddr_in()
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRC = withUnsafeMutablePointer(to: &bound) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(fd, $0, &len)
            }
        }
        let actual = nameRC == 0 ? UInt16(bigEndian: bound.sin_port) : port
        return (fd, actual)
    }

    private func acceptLoop(_ listenFD: Int32) {
        while true {
            var addr = sockaddr_in()
            var len = socklen_t(MemoryLayout<sockaddr_in>.size)
            let cfd = withUnsafeMutablePointer(to: &addr) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(listenFD, $0, &len)
                }
            }
            if cfd < 0 {
                if errno == EINTR { continue }
                if errno == EBADF || errno == EINVAL { break }
                usleep(10_000)
                continue
            }
            let thread = Thread { [weak self] in
                self?.handleConnection(cfd)
            }
            thread.name = "bamboo-mcp-http"
            thread.start()
        }
    }

    // MARK: - Minimal HTTP/1.1 handling (one request per connection)

    private final class HTTPReader {
        let fd: Int32
        var buffer = Data()

        init(fd: Int32) {
            self.fd = fd
        }

        private func readMore() -> Bool {
            var tmp = [UInt8](repeating: 0, count: 16_384)
            while true {
                let n = tmp.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                buffer.append(contentsOf: tmp[0..<n])
                return true
            }
        }

        private func readUntil(_ sep: Data, maxBytes: Int) -> Data? {
            while true {
                if let r = buffer.range(of: sep) {
                    let out = buffer.subdata(in: buffer.startIndex..<r.lowerBound)
                    buffer.removeSubrange(buffer.startIndex..<r.upperBound)
                    return out
                }
                if buffer.count > maxBytes { return nil }
                if !readMore() { return nil }
            }
        }

        private func readExact(_ count: Int) -> Data? {
            while buffer.count < count {
                if !readMore() { return nil }
            }
            let out = buffer.prefix(count)
            buffer.removeFirst(count)
            return Data(out)
        }

        private func readChunkedBody() -> Data? {
            var body = Data()
            let crlf = Data([13, 10])
            while true {
                guard let lineData = readUntil(crlf, maxBytes: 128),
                      let line = String(data: lineData, encoding: .utf8) else { return nil }
                let sizeText = line.split(separator: ";", maxSplits: 1).first.map(String.init)?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                guard let size = Int(sizeText, radix: 16), size >= 0 else { return nil }
                if size == 0 {
                    while let trailer = readUntil(crlf, maxBytes: 64 * 1024) {
                        if trailer.isEmpty { break }
                    }
                    return body
                }
                guard body.count + size <= 16 * 1024 * 1024 else { return nil }
                guard let chunk = readExact(size) else { return nil }
                body.append(chunk)
                _ = readUntil(crlf, maxBytes: 1024) // trailing CRLF after chunk data
            }
        }

        struct Request {
            let method: String
            let path: String
            let headers: [String: String]
            let body: Data
        }

        func readRequest() -> Request? {
            let headerSep = Data([13, 10, 13, 10])
            guard let headerData = readUntil(headerSep, maxBytes: 64 * 1024),
                  let text = String(data: headerData, encoding: .utf8) else { return nil }
            let lines = text.components(separatedBy: "\r\n")
            guard let requestLine = lines.first else { return nil }
            let parts = requestLine.split(separator: " ")
            guard parts.count >= 2 else { return nil }
            let method = String(parts[0]).uppercased()
            var path = String(parts[1])
            if let url = URL(string: path), url.scheme != nil {
                path = url.path
            } else if let q = path.firstIndex(of: "?") {
                path = String(path[..<q])
            }
            var headers: [String: String] = [:]
            for line in lines.dropFirst() {
                guard let idx = line.firstIndex(of: ":") else { continue }
                let key = line[..<idx].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let value = line[line.index(after: idx)...].trimmingCharacters(in: .whitespacesAndNewlines)
                headers[key] = value
            }
            let body: Data
            if headers["transfer-encoding"]?.lowercased().contains("chunked") == true {
                guard let chunked = readChunkedBody() else { return nil }
                body = chunked
            } else {
                let length = Int(headers["content-length"] ?? "0") ?? 0
                guard length >= 0, length <= 16 * 1024 * 1024 else { return nil }
                if length > 0 {
                    guard let exact = readExact(length) else { return nil }
                    body = exact
                } else {
                    body = Data()
                }
            }
            return Request(method: method, path: path, headers: headers, body: body)
        }
    }

    private func sendAll(_ fd: Int32, _ data: Data) {
        let bytes = [UInt8](data)
        var offset = 0
        while offset < bytes.count {
            let n = bytes.withUnsafeBytes { raw in
                send(fd, raw.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
            }
            if n < 0 {
                if errno == EINTR { continue }
                return
            }
            if n == 0 { return }
            offset += n
        }
    }

    private func sendHTTP(
        _ fd: Int32,
        status: Int,
        reason: String,
        contentType: String?,
        body: Data,
        extraHeaders: [String: String] = [:]
    ) {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Connection: close\r\n"
        head += "Cache-Control: no-store\r\n"
        if let contentType {
            head += "Content-Type: \(contentType)\r\n"
        }
        head += "Content-Length: \(body.count)\r\n"
        for (k, v) in extraHeaders {
            head += "\(k): \(v)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        data.append(body)
        sendAll(fd, data)
    }

    private func sendRPC(_ fd: Int32, payload: Any, accept: String) {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: []) else {
            sendHTTP(fd, status: 500, reason: "Internal Server Error", contentType: "application/json", body: Data("{\"error\":\"encoding failed\"}".utf8))
            return
        }
        let preferSSE = accept.contains("text/event-stream") && !accept.contains("application/json")
        if preferSSE {
            var body = Data("event: message\ndata: ".utf8)
            body.append(data)
            body.append(Data("\n\n".utf8))
            sendHTTP(fd, status: 200, reason: "OK", contentType: "text/event-stream", body: body)
        } else {
            sendHTTP(fd, status: 200, reason: "OK", contentType: "application/json", body: data)
        }
    }

    private func handleConnection(_ fd: Int32) {
        defer { close(fd) }
        var noSigPipe: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        let reader = HTTPReader(fd: fd)
        guard let req = reader.readRequest() else { return }

        // DNS-rebinding protection: reject non-localhost browser Origins.
        if let origin = req.headers["origin"], !origin.isEmpty {
            let host = URL(string: origin)?.host?.lowercased() ?? ""
            if host != "127.0.0.1" && host != "localhost" && host != "::1" {
                sendHTTP(fd, status: 403, reason: "Forbidden", contentType: "application/json", body: Data("{\"error\":\"forbidden origin\"}".utf8))
                return
            }
        }
        if req.method == "OPTIONS" {
            sendHTTP(fd, status: 204, reason: "No Content", contentType: nil, body: Data(), extraHeaders: ["Allow": "POST, OPTIONS"])
            return
        }
        guard req.path == "/mcp" else {
            sendHTTP(fd, status: 404, reason: "Not Found", contentType: "application/json", body: Data("{\"error\":\"use POST /mcp\"}".utf8))
            return
        }
        if req.method == "GET" || req.method == "DELETE" || req.method == "HEAD" {
            sendHTTP(
                fd,
                status: 405,
                reason: "Method Not Allowed",
                contentType: "application/json",
                body: Data("{\"error\":\"this MCP server uses stateless Streamable HTTP (POST only)\"}".utf8),
                extraHeaders: ["Allow": "POST, OPTIONS"]
            )
            return
        }
        guard req.method == "POST" else {
            sendHTTP(fd, status: 405, reason: "Method Not Allowed", contentType: nil, body: Data(), extraHeaders: ["Allow": "POST, OPTIONS"])
            return
        }
        guard !req.body.isEmpty else {
            sendRPC(fd, payload: rpcError(id: NSNull(), code: -32700, message: "Parse error: empty body"), accept: req.headers["accept"] ?? "")
            return
        }
        let parsed: Any
        do {
            parsed = try JSONSerialization.jsonObject(with: req.body, options: [.fragmentsAllowed])
        } catch {
            sendRPC(fd, payload: rpcError(id: NSNull(), code: -32700, message: "Parse error"), accept: req.headers["accept"] ?? "")
            return
        }
        let accept = req.headers["accept"] ?? ""
        guard let model = self.model else {
            sendHTTP(fd, status: 503, reason: "Service Unavailable", contentType: "application/json", body: Data("{\"error\":\"app not ready\"}".utf8))
            return
        }

        if let batch = parsed as? [Any] {
            var responses: [Any] = []
            for item in batch {
                guard let msg = item as? [String: Any] else {
                    responses.append(rpcError(id: NSNull(), code: -32600, message: "Invalid Request"))
                    continue
                }
                if let resp = handleMessage(msg, model: model) {
                    responses.append(resp)
                }
            }
            if responses.isEmpty {
                sendHTTP(fd, status: 202, reason: "Accepted", contentType: nil, body: Data())
            } else {
                sendRPC(fd, payload: responses, accept: accept)
            }
            return
        }
        guard let msg = parsed as? [String: Any] else {
            sendRPC(fd, payload: rpcError(id: NSNull(), code: -32600, message: "Invalid Request"), accept: accept)
            return
        }
        if let resp = handleMessage(msg, model: model) {
            sendRPC(fd, payload: resp, accept: accept)
        } else {
            // Notification / client response: Streamable HTTP uses 202 Accepted with no body.
            sendHTTP(fd, status: 202, reason: "Accepted", contentType: nil, body: Data())
        }
    }

    // MARK: - JSON-RPC / MCP

    private func nowMs() -> Int {
        Int((Date().timeIntervalSince1970 * 1000).rounded())
    }

    private func orNull<T>(_ value: T?) -> Any {
        if let value { return value }
        return NSNull()
    }

    private func isJSONBool(_ value: Any) -> Bool {
        guard let num = value as? NSNumber else { return false }
        return CFGetTypeID(num) == CFBooleanGetTypeID()
    }

    private func rpcResult(id: Any, result: Any) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    private func rpcError(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func handleMessage(_ msg: [String: Any], model: AppModel) -> [String: Any]? {
        guard let method = msg["method"] as? String else {
            let hasId = msg.keys.contains("id")
            // A JSON-RPC response from the client (no method, has result/error) is ignored.
            if msg["result"] != nil || msg["error"] != nil {
                return nil
            }
            return hasId ? rpcError(id: msg["id"] ?? NSNull(), code: -32600, message: "Invalid Request") : nil
        }
        guard msg.keys.contains("id") else {
            // Notification (notifications/initialized, cancelled, ...): no response.
            return nil
        }
        let id = msg["id"] ?? NSNull()
        switch method {
        case "initialize":
            let params = msg["params"] as? [String: Any]
            let requested = (params?["protocolVersion"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "2024-11-05"
            return rpcResult(id: id, result: [
                "protocolVersion": requested,
                "capabilities": ["tools": [:]],
                "serverInfo": ["name": "bamboo", "version": appVersion],
                "instructions": "Bamboo Live Translation app UI bridge (running app on this Mac). Use bamboo_status to read live state/settings/model readiness and events_seq; choose audio input with bamboo_set_source, control live listening with bamboo_start / bamboo_stop, read live partials/translations and job/finalize updates with bamboo_events (JSON event list, blocking wait up to timeout_ms), submit files/text with bamboo_submit_file / bamboo_submit_text (then wait with bamboo_wait_job), inspect history with bamboo_history / bamboo_job. All processing is on-device; Microphone and System Audio Recording permissions remain macOS-granted to the app.",
            ])
        case "ping":
            return rpcResult(id: id, result: [String: Any]())
        case "tools/list":
            return rpcResult(id: id, result: ["tools": self.toolDefinitions()])
        case "tools/call":
            guard let params = msg["params"] as? [String: Any],
                  let name = params["name"] as? String else {
                return rpcError(id: id, code: -32602, message: "Invalid params: missing tool name")
            }
            guard Self.knownTools.contains(name) else {
                return rpcError(id: id, code: -32602, message: "Unknown tool: \(name)")
            }
            let rawArgs = params["arguments"]
            if let rawArgs, !(rawArgs is [String: Any]), !(rawArgs is NSNull) {
                return rpcError(id: id, code: -32602, message: "Invalid params: arguments must be an object")
            }
            let args = (rawArgs as? [String: Any]) ?? [:]
            let outcome: Result<[String: Any], Error>
            if name == "bamboo_events" {
                outcome = Result { try toolEvents(args) }
            } else if name == "bamboo_wait_job" {
                outcome = Result { try toolWaitJob(args, model: model) }
            } else {
                var mainResult: Result<[String: Any], Error> = .failure(RustError.message("main queue unavailable"))
                DispatchQueue.main.sync {
                    mainResult = Result { try self.callMainTool(name, args: args, model: model) }
                }
                outcome = mainResult
            }
            switch outcome {
            case .success(let value):
                let text = (try? JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys]))
                    .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
                return rpcResult(id: id, result: [
                    "content": [["type": "text", "text": text]],
                    "isError": false,
                ])
            case .failure(let error):
                return rpcResult(id: id, result: [
                    "content": [["type": "text", "text": error.localizedDescription]],
                    "isError": true,
                ])
            }
        default:
            return rpcError(id: id, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Event tools (run off the main thread)

    private func toolEvents(_ args: [String: Any]) throws -> [String: Any] {
        var after: UInt64?
        if let raw = args["after_seq"], !(raw is NSNull) {
            guard let n = raw as? NSNumber, !isJSONBool(raw) else {
                throw RustError.message("after_seq must be a non-negative integer")
            }
            let i = n.int64Value
            guard i >= 0 else { throw RustError.message("after_seq must be a non-negative integer") }
            after = UInt64(i)
        }
        let limit = (args["limit"] as? NSNumber)?.intValue ?? 100
        let timeout = (args["timeout_ms"] as? NSNumber)?.intValue ?? 0
        var filter: Set<String>?
        if let raw = args["events"] {
            if let list = raw as? [String] {
                filter = Set(list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
            } else if let text = raw as? String {
                let parts = text.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
                filter = parts.isEmpty ? nil : Set(parts)
            } else if !(raw is NSNull) {
                throw RustError.message("events must be an array of event names or a comma-separated string")
            }
        }
        return waitEvents(
            afterSeq: after,
            filter: filter,
            limit: max(1, min(limit, 1000)),
            timeoutMs: max(0, min(timeout, 60_000))
        )
    }

    private func toolWaitJob(_ args: [String: Any], model: AppModel) throws -> [String: Any] {
        guard let jobId = args["job_id"] as? String, !jobId.isEmpty else {
            throw RustError.message("missing required argument 'job_id'")
        }
        let timeout = max(0, min((args["timeout_ms"] as? NSNumber)?.intValue ?? 60_000, 300_000))
        let deadline = Date().addingTimeInterval(Double(timeout) / 1000.0)
        var lastSeq = latestSeq()
        while true {
            var jobInfo: [String: Any] = [:]
            var settled = false
            DispatchQueue.main.sync {
                if let job = model.jobs.first(where: { $0.id == jobId }) {
                    let error = job.asr.status == .error || job.mt.status == .error || job.tts.status == .error
                    let done = job.tts.status == .done || job.tts.status == .skipped
                    settled = done || error
                    jobInfo = [
                        "job": self.jsonObject(job),
                        "settled": settled,
                        "missing": false,
                    ]
                } else {
                    settled = true
                    jobInfo = [
                        "job": NSNull(),
                        "settled": true,
                        "missing": true,
                    ]
                }
            }
            if settled || Date() >= deadline {
                jobInfo["timed_out"] = !settled && Date() >= deadline
                jobInfo["events_seq"] = latestSeq()
                return jobInfo
            }
            let remaining = max(1, min(500, Int(deadline.timeIntervalSinceNow * 1000)))
            lastSeq = waitForNextEvent(afterSeq: lastSeq, timeoutMs: remaining)
        }
    }

    // MARK: - Main-thread tools

    private func callMainTool(_ name: String, args: [String: Any], model: AppModel) throws -> [String: Any] {
        switch name {
        case "bamboo_status":
            return snapshotDict(model)
        case "bamboo_sources":
            return sourcesDict(model)
        case "bamboo_set_source":
            guard !model.liveActive, !model.liveStarting else {
                throw RustError.message("cannot change input source while a live session is active")
            }
            guard let source = try resolveSource(args: args) else {
                throw RustError.message("missing source (mic | system | app | app:<name> | <bundle_id>)")
            }
            model.selectInputSource(source)
            return ["source": sourceInfo(model.inputSource, model: model), "events_seq": latestSeq()]
        case "bamboo_start":
            if args["source"] != nil || args["app"] != nil || args["bundle_id"] != nil {
                guard !model.liveActive, !model.liveStarting else {
                    throw RustError.message("a live session is already active")
                }
                if let source = try resolveSource(args: args) {
                    model.selectInputSource(source)
                }
            }
            try model.mcpStartLive()
            return [
                "accepted": true,
                "live": liveState(model),
                "events_seq": latestSeq(),
            ]
        case "bamboo_stop":
            let wasActive = model.liveActive || model.liveStarting
            if wasActive {
                model.stopLive()
            }
            return [
                "stopped": wasActive,
                "live": liveState(model),
                "events_seq": latestSeq(),
            ]
        case "bamboo_new_session":
            guard !model.liveActive, !model.liveStarting else {
                throw RustError.message("cannot start a new session while a live session is active")
            }
            model.newSession()
            return ["new_session_draft": model.newSessionDraft, "events_seq": latestSeq()]
        case "bamboo_settings":
            return ["settings": jsonObject(model.settings), "events_seq": latestSeq()]
        case "bamboo_update_settings":
            return try updateSettings(model: model, args: args)
        case "bamboo_history":
            return try historyData(model: model, args: args)
        case "bamboo_job":
            guard let id = args["id"] as? String, !id.isEmpty else {
                throw RustError.message("missing job id")
            }
            guard let job = model.jobs.first(where: { $0.id == id }) else {
                throw RustError.message("job not found: \(id)")
            }
            return ["job": jsonObject(job), "events_seq": latestSeq()]
        case "bamboo_submit_file":
            guard let pathArg = args["path"] as? String, !pathArg.isEmpty else {
                throw RustError.message("missing path")
            }
            let expanded = (pathArg as NSString).expandingTildeInPath
            guard (expanded as NSString).isAbsolutePath else {
                throw RustError.message("path must be absolute")
            }
            let jobId = try model.mcpSubmitFile(expanded)
            return ["job_id": jobId, "events_seq": latestSeq()]
        case "bamboo_submit_text":
            guard let text = args["text"] as? String else {
                throw RustError.message("missing text")
            }
            let target = (args["target"] as? Bool) ?? false
            let jobId = try model.mcpSubmitText(text, target: target)
            return ["job_id": jobId, "events_seq": latestSeq()]
        case "bamboo_stop_playback":
            model.player.stop()
            return ["stopped": true]
        case "bamboo_delete_job":
            guard let id = args["id"] as? String, !id.isEmpty else {
                throw RustError.message("missing job id")
            }
            guard model.jobs.contains(where: { $0.id == id }) else {
                throw RustError.message("job not found: \(id)")
            }
            model.deleteJob(id)
            return ["deleted": true, "events_seq": latestSeq()]
        case "bamboo_delete_session":
            guard let sid = (args["session_id"] as? String) ?? (args["session"] as? String), !sid.isEmpty else {
                throw RustError.message("missing session_id")
            }
            guard model.liveSessionId != sid else {
                throw RustError.message("cannot delete the active live session")
            }
            guard model.jobs.contains(where: { $0.session_id == sid }) else {
                throw RustError.message("session not found: \(sid)")
            }
            model.deleteSession(sid)
            return ["deleted": true, "events_seq": latestSeq()]
        case "bamboo_clear_history":
            guard !model.liveActive, !model.liveStarting else {
                throw RustError.message("cannot clear history while a live session is active")
            }
            model.clearHistory()
            return ["cleared": true, "events_seq": latestSeq()]
        default:
            throw RustError.message("unknown tool: \(name)")
        }
    }

    // MARK: - App state helpers (main thread)

    private func jsonObject<T: Encodable>(_ value: T) -> Any {
        guard let data = try? JSONEncoder().encode(value),
              let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return NSNull()
        }
        return obj
    }

    private func sourceInfo(_ source: LiveInputSource, model: AppModel) -> [String: Any] {
        switch source {
        case .mic:
            return [
                "kind": "mic",
                "label": model.inputSourceCaption,
                "job_label": model.inputSourceJobLabel,
            ]
        case .systemAll:
            return [
                "kind": "system",
                "label": model.inputSourceCaption,
                "job_label": model.inputSourceJobLabel,
            ]
        case .systemApp(let app):
            return [
                "kind": "system_app",
                "app": app.name,
                "bundle_id": orNull(app.bundleID),
                "pids": app.pids.map { Int($0) },
                "label": model.inputSourceCaption,
                "job_label": model.inputSourceJobLabel,
            ]
        }
    }

    private func liveState(_ model: AppModel) -> [String: Any] {
        [
            "active": model.liveActive,
            "starting": model.liveStarting,
            "session_id": orNull(model.liveSessionId),
            "source": sourceInfo(model.inputSource, model: model),
            "partial": model.livePartial,
            "partial_lang": orNull(model.livePartialLang),
            "partial_translation": model.livePartialTranslation,
            "finalizing_sessions": Array(model.finalizingSessions),
            "system_hint": orNull(model.systemAudioHint),
            "microphone_permission": MicCapture.permissionStatusLabel,
        ]
    }

    private func snapshotDict(_ model: AppModel) -> [String: Any] {
        lock.lock()
        let mcpRunning = listening
        let mcpURL = endpointURL
        lock.unlock()
        return [
            "app": [
                "version": model.version,
                "booted": model.booted,
                "data_dir": model.dataDir,
                "mcp_url": mcpURL,
                "mcp_running": mcpRunning,
                "mcp_enabled": model.settings.mcp_enabled,
            ],
            "live": liveState(model),
            "settings": jsonObject(model.settings),
            "status": [
                "mt_installed": model.mtInstalled,
                "tts_ready": model.ttsInstalled,
                "source_pack_installed": model.srcPackInstalledForCurrent,
                "core_ready": model.coreReady,
                "live_disabled_reason": orNull(model.liveDisabledReason),
            ],
            "missing_tts": model.missingTts,
            "missing_essential": model.missingEssential,
            "languages": jsonObject(model.langs),
            "viettiny_voices": jsonObject(model.voices),
            "say_voices": jsonObject(model.status?.say_voices ?? []),
            "ui": [
                "show_history": model.showHistory,
                "pinned_job_id": orNull(model.pinnedId),
                "new_session_draft": model.newSessionDraft,
                "drawer": orNull(model.drawer?.rawValue),
            ],
            "jobs_count": model.jobs.count,
            "latest_job_id": orNull(model.jobs.first?.id),
            "events_seq": latestSeq(),
        ]
    }

    private func sourcesDict(_ model: AppModel) -> [String: Any] {
        let apps: [[String: Any]] = SystemAudioCapture.availableApps().map { app in
            [
                "name": app.name,
                "bundle_id": orNull(app.bundleID),
                "pids": app.pids.map { Int($0) },
                "is_playing": app.isPlaying,
            ]
        }
        return [
            "current": sourceInfo(model.inputSource, model: model),
            "mic": ["kind": "mic"],
            "system_all": ["kind": "system"],
            "apps": apps,
            "microphone_permission": MicCapture.permissionStatusLabel,
            "live_active": model.liveActive,
            "live_starting": model.liveStarting,
            "events_seq": latestSeq(),
        ]
    }

    private func findAppSource(name: String?, bundleID: String?) throws -> LiveInputSource {
        guard name != nil || bundleID != nil else {
            throw RustError.message("source app requires app (name) or bundle_id")
        }
        let apps = SystemAudioCapture.availableApps()
        if let bundleID, !bundleID.isEmpty,
           let app = apps.first(where: { $0.bundleID?.caseInsensitiveCompare(bundleID) == .orderedSame }) {
            return .systemApp(app)
        }
        if let name, !name.isEmpty,
           let app = apps.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            return .systemApp(app)
        }
        let names = apps.map { $0.name }
        throw RustError.message("audio app not found; available apps: \(names.isEmpty ? "(none)" : names.joined(separator: ", "))")
    }

    private func resolveSource(args: [String: Any]) throws -> LiveInputSource? {
        if let raw = args["source"] {
            if let s = raw as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                let low = trimmed.lowercased()
                if low == "mic" || low == "microphone" { return .mic }
                if low == "system" || low == "system_all" || low == "system-all" || low == "system_audio" || low == "system audio" {
                    return .systemAll
                }
                if low == "app" || low == "system_app" || low == "system-app" {
                    return try findAppSource(name: args["app"] as? String, bundleID: args["bundle_id"] as? String)
                }
                if low.hasPrefix("app:") {
                    let name = String(trimmed.dropFirst(4)).trimmingCharacters(in: .whitespaces)
                    return try findAppSource(name: name, bundleID: nil)
                }
                if low.hasPrefix("system_app:") {
                    let name = String(trimmed.dropFirst(11)).trimmingCharacters(in: .whitespaces)
                    return try findAppSource(name: name, bundleID: nil)
                }
                return try findAppSource(name: trimmed, bundleID: nil)
            }
            if let dict = raw as? [String: Any] {
                let kind = (dict["kind"] as? String ?? "").lowercased()
                if kind == "mic" || kind == "microphone" { return .mic }
                if kind == "system" || kind == "system_all" || kind == "system-all" { return .systemAll }
                if kind == "system_app" || kind == "app" {
                    return try findAppSource(name: dict["app"] as? String, bundleID: dict["bundle_id"] as? String)
                }
                throw RustError.message("invalid source kind in object")
            }
            throw RustError.message("invalid source value")
        }
        if args["app"] != nil || args["bundle_id"] != nil {
            return try findAppSource(name: args["app"] as? String, bundleID: args["bundle_id"] as? String)
        }
        return nil
    }

    private func updateSettings(model: AppModel, args: [String: Any]) throws -> [String: Any] {
        guard let patch = args["patch"] as? [String: Any] else {
            throw RustError.message("missing required argument 'patch' (JSON object)")
        }
        guard !patch.isEmpty else {
            throw RustError.message("empty settings patch")
        }
        let allowed: Set<String> = [
            "source_lang", "target_lang", "voice", "speaker_2_voice", "tts_multi_voice",
            "tts_enabled", "auto_speak", "live_beam", "mt_temperature", "max_new_tokens",
            "tts_speed", "theme", "ui_language", "mt_model", "mcp_enabled",
        ]
        let unknown = patch.keys.filter { !allowed.contains($0) }.sorted()
        if !unknown.isEmpty {
            throw RustError.message("unknown settings fields: \(unknown.joined(separator: ", "))")
        }
        var next = model.settings
        if let v = patch["source_lang"] {
            guard let s = v as? String else { throw RustError.message("source_lang must be a string") }
            guard s == "auto" || model.langs.contains(where: { $0.code == s }) else {
                throw RustError.message("unknown source_lang: \(s)")
            }
            next.source_lang = s
        }
        if let v = patch["target_lang"] {
            guard let s = v as? String else { throw RustError.message("target_lang must be a string") }
            guard model.langs.contains(where: { $0.code == s }) else {
                throw RustError.message("unknown target_lang: \(s)")
            }
            next.target_lang = s
        }
        if next.source_lang != "auto" && next.source_lang == next.target_lang {
            throw RustError.message("source_lang and target_lang must differ")
        }
        if let v = patch["voice"] {
            guard let s = v as? String else { throw RustError.message("voice must be a string") }
            guard model.voices.contains(where: { $0.id == s }) else {
                throw RustError.message("unknown voice: \(s)")
            }
            next.voice = s
        }
        if let v = patch["speaker_2_voice"] {
            guard let s = v as? String else { throw RustError.message("speaker_2_voice must be a string") }
            guard s.isEmpty || model.voices.contains(where: { $0.id == s }) else {
                throw RustError.message("unknown speaker_2_voice: \(s)")
            }
            next.speaker_2_voice = s
        }
        if let v = patch["tts_multi_voice"] {
            guard let b = v as? Bool else { throw RustError.message("tts_multi_voice must be a boolean") }
            next.tts_multi_voice = b
        }
        if let v = patch["tts_enabled"] {
            guard let b = v as? Bool else { throw RustError.message("tts_enabled must be a boolean") }
            next.tts_enabled = b
        }
        if let v = patch["auto_speak"] {
            guard let b = v as? Bool else { throw RustError.message("auto_speak must be a boolean") }
            next.auto_speak = b
        }
        if let v = patch["live_beam"] {
            guard let n = v as? NSNumber, !isJSONBool(v), n.doubleValue == n.doubleValue.rounded() else {
                throw RustError.message("live_beam must be an integer 1...8")
            }
            let beam = n.intValue
            guard (1...8).contains(beam) else { throw RustError.message("live_beam must be an integer 1...8") }
            next.live_beam = beam
        }
        if let v = patch["mt_temperature"] {
            guard let n = v as? NSNumber, !isJSONBool(v) else { throw RustError.message("mt_temperature must be a number") }
            let t = n.doubleValue
            guard t >= 0.0 && t <= 1.5 else { throw RustError.message("mt_temperature must be between 0 and 1.5") }
            next.mt_temperature = t
        }
        if let v = patch["max_new_tokens"] {
            guard let n = v as? NSNumber, !isJSONBool(v), n.doubleValue == n.doubleValue.rounded() else {
                throw RustError.message("max_new_tokens must be an integer 64...4096")
            }
            let tokens = n.intValue
            guard (64...4096).contains(tokens) else {
                throw RustError.message("max_new_tokens must be an integer 64...4096")
            }
            next.max_new_tokens = tokens
        }
        if let v = patch["tts_speed"] {
            guard let n = v as? NSNumber, !isJSONBool(v) else { throw RustError.message("tts_speed must be a number") }
            let speed = n.doubleValue
            guard speed >= 0.25 && speed <= 3.0 else {
                throw RustError.message("tts_speed must be between 0.25 and 3.0")
            }
            next.tts_speed = (speed * 4.0).rounded() / 4.0
        }
        if let v = patch["theme"] {
            guard let s = v as? String, ["light", "dark", "glass"].contains(s) else {
                throw RustError.message("theme must be light, dark, or glass")
            }
            next.theme = s
        }
        if let v = patch["ui_language"] {
            guard let s = v as? String, ["vi", "en"].contains(s) else {
                throw RustError.message("ui_language must be vi or en")
            }
            next.ui_language = s
        }
        if let v = patch["mt_model"] {
            if v is NSNull {
                next.mt_model = nil
            } else if let s = v as? String {
                next.mt_model = s.isEmpty ? nil : s
            } else {
                throw RustError.message("mt_model must be a string or null")
            }
        }
        if let v = patch["mcp_enabled"] {
            guard let b = v as? Bool else { throw RustError.message("mcp_enabled must be a boolean") }
            next.mcp_enabled = b
        }
        model.update { s in
            s = next
        }
        return ["settings": jsonObject(model.settings), "events_seq": latestSeq()]
    }

    private func historyData(model: AppModel, args: [String: Any]) throws -> [String: Any] {
        let limit = max(0, (args["limit"] as? NSNumber)?.intValue ?? 50)
        let session = (args["session"] as? String) ?? (args["session_id"] as? String)
        let filtered = model.jobs.filter { job in
            guard let session, !session.isEmpty else { return true }
            return job.session_id == session
        }
        let selected = limit > 0 ? Array(filtered.prefix(limit)) : filtered
        return [
            "jobs": selected.map { jsonObject($0) },
            "total": filtered.count,
            "returned": selected.count,
            "events_seq": latestSeq(),
        ]
    }

    // MARK: - Tool definitions

    private static let knownTools: Set<String> = [
        "bamboo_status", "bamboo_sources", "bamboo_set_source", "bamboo_start", "bamboo_stop",
        "bamboo_new_session", "bamboo_events", "bamboo_wait_job", "bamboo_settings",
        "bamboo_update_settings", "bamboo_history", "bamboo_job", "bamboo_submit_file",
        "bamboo_submit_text", "bamboo_stop_playback", "bamboo_delete_job",
        "bamboo_delete_session", "bamboo_clear_history",
    ]

    private func toolDefinitions() -> [[String: Any]] {
        // Kept as a JSON literal so schemas stay easy to audit.
        let raw = #"""
        [
          {
            "name": "bamboo_status",
            "description": "Current state of the running Bamboo app: live session (active/starting, session_id, input source, partial transcript + draft translation, finalizing sessions), settings, languages (code/en/native), VietTiny and macOS say voices, model readiness, microphone permission, jobs count, latest job id, MCP URL and events_seq (use it with bamboo_events).",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false }
          },
          {
            "name": "bamboo_sources",
            "description": "List audio capture sources for live listening: microphone, all system audio, and applications currently visible to Core Audio (name/bundle_id/pids/is_playing). Returns the currently selected source and microphone permission status.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false }
          },
          {
            "name": "bamboo_set_source",
            "description": "Select the audio input source for the next live session (updates the app UI). Use source='mic', source='system' (all system audio except Bamboo), or source='app' with app=<name> / bundle_id (or source='app:<name>'). Must not be changed while a live session is active.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "source": { "type": "string", "description": "'mic', 'system', 'app', or an app name/bundle id" },
                "app": { "type": "string", "description": "Application name when source is 'app'" },
                "bundle_id": { "type": "string", "description": "Application bundle id when source is 'app'" }
              },
              "required": ["source"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_start",
            "description": "Start a live listening/translation session in the running Bamboo app (same as pressing Cmd+Shift+M). Optionally select a source first. Returns accepted, live state and events_seq; then call bamboo_events with after_seq=events_seq (and timeout_ms) to receive live-state, live-update (partial), live-preview (draft translation), job-update (committed sentences with translation/TTS/audio) and session-finalize events. Requires the app to have models downloaded and (for mic) macOS Microphone permission.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "source": { "type": "string", "description": "Optional source: 'mic', 'system', 'app', or an app name/bundle id" },
                "app": { "type": "string", "description": "Application name when source is 'app'" },
                "bundle_id": { "type": "string", "description": "Application bundle id when source is 'app'" }
              },
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_stop",
            "description": "Stop the active live listening session in the app. This triggers the full-session finalize pass (full-context ASR, translation, diarization, TTS), whose progress arrives as session-finalize and finalized job-update events via bamboo_events.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false }
          },
          {
            "name": "bamboo_new_session",
            "description": "Clear the stage board for a fresh empty session without touching history (same as Cmd+Shift+N). Cannot be used while a live session is active.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false }
          },
          {
            "name": "bamboo_events",
            "description": "Read recorded app events (raw core events plus toast). Use after_seq from bamboo_status/bamboo_start/bamboo_stop/submit responses to get events emitted after that point; if after_seq is omitted, only events newer than the current moment are returned. timeout_ms>0 waits (long-poll) until at least one matching event arrives or the timeout expires. Each event has seq, event, ts and payload. Event names: live-state, live-update, live-preview, job-update, job-remove, session-finalize, settings, models-changed, download-progress, history-cleared, toast.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "after_seq": { "type": "integer", "description": "Only return events with seq > after_seq. Omit to wait for new events from now on." },
                "limit": { "type": "integer", "description": "Maximum events to return (default 100, max 1000)." },
                "timeout_ms": { "type": "integer", "description": "Long-poll wait in ms when no event is available yet (default 0, max 60000)." },
                "events": {
                  "type": "array",
                  "items": { "type": "string" },
                  "description": "Optional event-name filter, e.g. ['live-update','job-update','session-finalize']"
                }
              },
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_wait_job",
            "description": "Wait until a job submitted with bamboo_submit_file/bamboo_submit_text reaches a terminal state (TTS done/skipped or an error), or until timeout_ms elapses. Returns the job and events_seq.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "job_id": { "type": "string", "description": "Job id returned by submit_file/submit_text, or from history/live job-update." },
                "timeout_ms": { "type": "integer", "description": "Maximum wait in ms (default 60000, max 300000)." }
              },
              "required": ["job_id"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_settings",
            "description": "Read current Bamboo app settings (languages, voice, speaker voices, TTS enabled/auto-speak, speed, live beam, translation temperature/max tokens, theme, UI language, model).",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false }
          },
          {
            "name": "bamboo_update_settings",
            "description": "Patch app settings (updates the app UI and persists them). Allowed fields: source_lang (code or 'auto'), target_lang, voice (VietTiny voice id), speaker_2_voice, tts_multi_voice, tts_enabled, auto_speak, live_beam (1..8), mt_temperature (0..1.5), max_new_tokens (64..4096), tts_speed (0.25..3, snapped to 0.25), theme (light|dark|glass), ui_language (vi|en), mt_model (string or null), mcp_enabled (boolean; false stops this MCP server immediately — restart/re-enable in the app Settings to use it again). Use bamboo_status.languages for language codes and bamboo_status.viettiny_voices for VietTiny voice ids.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "patch": {
                  "type": "object",
                  "description": "Settings fields to change, e.g. {\"source_lang\":\"en\",\"target_lang\":\"vi\",\"tts_speed\":1.25}"
                }
              },
              "required": ["patch"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_history",
            "description": "List app history entries (newest first), including interim live sentence jobs and finalized full-session jobs. Jobs contain transcript (asr), translation (mt), TTS info/audio paths, source/tts cues with timestamps/speaker ids, session ids and finalized flag.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "limit": { "type": "integer", "description": "Maximum entries (default 50, 0 = all)." },
                "session": { "type": "string", "description": "Only jobs belonging to this live session id." }
              },
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_job",
            "description": "Get one history/job entry by id.",
            "inputSchema": {
              "type": "object",
              "properties": { "id": { "type": "string" } },
              "required": ["id"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_submit_file",
            "description": "Submit an audio file to the running app (same as choosing an audio file in the UI): ASR → translation → TTS in the background, creates a history entry and appears on the stage. Returns job_id and events_seq; use bamboo_events or bamboo_wait_job to follow progress and get the result.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "path": { "type": "string", "description": "Absolute path to an audio file (WAV/MP3/M4A/FLAC/MP4…)." }
              },
              "required": ["path"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_submit_text",
            "description": "Submit text to the running app: source-language text → translation → TTS (default), or target-language text with target=true for back-translation. Creates a history entry and updates the UI. Returns job_id and events_seq.",
            "inputSchema": {
              "type": "object",
              "properties": {
                "text": { "type": "string" },
                "target": { "type": "boolean", "description": "Treat text as target-language text (default false)." }
              },
              "required": ["text"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_stop_playback",
            "description": "Stop audio playback in the app (clears the live sentence playback queue).",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false }
          },
          {
            "name": "bamboo_delete_job",
            "description": "Delete one job/history entry in the app.",
            "inputSchema": {
              "type": "object",
              "properties": { "id": { "type": "string" } },
              "required": ["id"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_delete_session",
            "description": "Delete a live listening session (all its jobs and audio recordings) from the app. Cannot delete the active live session.",
            "inputSchema": {
              "type": "object",
              "properties": { "session_id": { "type": "string" } },
              "required": ["session_id"],
              "additionalProperties": false
            }
          },
          {
            "name": "bamboo_clear_history",
            "description": "Clear all history entries and audio in the app. Cannot be used while a live session is active.",
            "inputSchema": { "type": "object", "properties": {}, "additionalProperties": false }
          }
        ]
        """#
        guard let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return []
        }
        return obj
    }
}
