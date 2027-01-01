import AppKit
import Darwin
import Foundation

/// Local UI bridge for agents/automation.
///
/// Served on a user-only Unix domain socket (default `<data_dir>/bridge.sock`, override with
/// `BAMBOO_BRIDGE_SOCKET`, disable with `BAMBOO_BRIDGE_DISABLE=1`). The protocol is JSON Lines:
/// one request object per line, one response object per line; `subscribe` switches the connection
/// into an NDJSON event stream (raw Rust core events + `snapshot`, `toast`).
final class BridgeServer {
    private weak var model: AppModel?
    private let lock = NSLock()
    private let emitQueue = DispatchQueue(label: "com.bamboo.bridge.emit")
    private let acceptQueue = DispatchQueue(label: "com.bamboo.bridge.accept", qos: .utility)
    private var listenFD: Int32 = -1
    private var clients: [Int32: BridgeClient] = [:]
    private var started = false
    private var terminateObserver: NSObjectProtocol?

    private(set) var socketPath = ""

    private final class BridgeClient {
        let fd: Int32
        let writeQueue = DispatchQueue(label: "com.bamboo.bridge.client-write")
        var subscribed = false
        var eventFilter: Set<String>?
        var closed = false

        init(fd: Int32) {
            self.fd = fd
        }
    }

    static func defaultSocketPath() -> String {
        if let env = ProcessInfo.processInfo.environment["BAMBOO_BRIDGE_SOCKET"], !env.isEmpty {
            return env
        }
        let dataDir = LatencyLog.directoryURL.deletingLastPathComponent()
        return dataDir.appendingPathComponent("bridge.sock").path
    }

    // MARK: - Lifecycle

    func start(model: AppModel) {
        lock.lock()
        if started {
            lock.unlock()
            return
        }
        started = true
        self.model = model
        let path = Self.defaultSocketPath()
        socketPath = path
        lock.unlock()

        if ProcessInfo.processInfo.environment["BAMBOO_BRIDGE_DISABLE"] == "1" {
            LatencyLog.log("bridge.disabled")
            return
        }
        let dir = (path as NSString).deletingLastPathComponent
        if !dir.isEmpty {
            try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            LatencyLog.log("bridge.error", ["stage": "socket", "errno": errno])
            return
        }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        #if os(macOS)
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        #endif
        let maxPath = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < maxPath else {
            LatencyLog.log("bridge.error", ["stage": "path_too_long", "length": path.utf8.count])
            close(fd)
            return
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { dst in
            _ = strlcpy(UnsafeMutableRawPointer(dst).assumingMemoryBound(to: CChar.self), path, maxPath)
        }
        let bindRC = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRC == 0 else {
            LatencyLog.log("bridge.error", ["stage": "bind", "errno": errno])
            close(fd)
            return
        }
        chmod(path, mode_t(0o600))
        guard listen(fd, 16) == 0 else {
            LatencyLog.log("bridge.error", ["stage": "listen", "errno": errno])
            close(fd)
            unlink(path)
            return
        }
        lock.lock()
        listenFD = fd
        lock.unlock()
        LatencyLog.log("bridge.ready", ["socket_path": path])

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stop()
        }
        acceptQueue.async { [weak self] in
            self?.acceptLoop(fd)
        }
    }

    func stop() {
        lock.lock()
        let fd = listenFD
        listenFD = -1
        started = false
        let active = Array(clients.values)
        clients.removeAll()
        lock.unlock()
        if fd >= 0 {
            shutdown(fd, SHUT_RDWR)
            close(fd)
        }
        for client in active {
            shutdownClient(client)
        }
        if !socketPath.isEmpty {
            unlink(socketPath)
        }
        if let observer = terminateObserver {
            NotificationCenter.default.removeObserver(observer)
            terminateObserver = nil
        }
    }

    // MARK: - Server loop

    private func acceptLoop(_ listenFD: Int32) {
        while true {
            var addr = sockaddr_un()
            var len = socklen_t(MemoryLayout<sockaddr_un>.size)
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
            var noSigPipe: Int32 = 1
            setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
            let client = BridgeClient(fd: cfd)
            lock.lock()
            clients[cfd] = client
            lock.unlock()
            let thread = Thread { [weak self] in
                self?.readLoop(client)
            }
            thread.name = "bamboo-bridge-client"
            thread.start()
        }
    }

    private func readLoop(_ client: BridgeClient) {
        var buffer = [UInt8]()
        var chunk = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = chunk.withUnsafeMutableBytes { recv(client.fd, $0.baseAddress, $0.count, 0) }
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                break
            }
            buffer.append(contentsOf: chunk[0..<n])
            if buffer.count > 16 * 1024 * 1024 {
                break
            }
            while let nl = buffer.firstIndex(of: 0x0A) {
                let line = Array(buffer[..<nl])
                buffer.removeFirst(nl + 1)
                if line.isEmpty { continue }
                handleLine(client, Data(line))
            }
        }
        finalizeClient(client)
    }

    private func shutdownClient(_ client: BridgeClient) {
        lock.lock()
        client.closed = true
        lock.unlock()
        shutdown(client.fd, SHUT_RDWR)
    }

    private func finalizeClient(_ client: BridgeClient) {
        lock.lock()
        if clients[client.fd] != nil {
            clients.removeValue(forKey: client.fd)
        }
        client.closed = true
        lock.unlock()
        close(client.fd)
    }

    private func sendLine(_ client: BridgeClient, _ data: Data) {
        var line = data
        line.append(0x0A)
        client.writeQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let closed = client.closed
            self.lock.unlock()
            if closed { return }
            let bytes = [UInt8](line)
            var offset = 0
            while offset < bytes.count {
                let n = bytes.withUnsafeBytes { raw in
                    send(client.fd, raw.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                }
                if n < 0 {
                    if errno == EINTR { continue }
                    self.shutdownClient(client)
                    return
                }
                if n == 0 {
                    self.shutdownClient(client)
                    return
                }
                offset += n
            }
        }
    }

    // MARK: - Request handling

    private func handleLine(_ client: BridgeClient, _ data: Data) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            respond(client, id: nil, data: nil, error: "invalid JSON request")
            return
        }
        let id = obj["id"]
        guard let cmd = obj["cmd"] as? String, !cmd.isEmpty else {
            respond(client, id: id, data: nil, error: "missing cmd")
            return
        }
        DispatchQueue.main.sync { [weak self] in
            guard let self else { return }
            guard let model = self.model else {
                self.respond(client, id: id, data: nil, error: "app not ready")
                return
            }
            let args = (obj["args"] as? [String: Any]) ?? obj
            if cmd == "subscribe" {
                self.handleSubscribe(client, id: id, args: args, model: model)
                return
            }
            if cmd == "unsubscribe" {
                self.lock.lock()
                client.subscribed = false
                client.eventFilter = nil
                self.lock.unlock()
                self.respond(client, id: id, data: ["subscribed": false], error: nil)
                return
            }
            do {
                let result = try self.dispatch(cmd: cmd, args: args, model: model)
                self.respond(client, id: id, data: result, error: nil)
            } catch {
                self.respond(client, id: id, data: nil, error: error.localizedDescription)
            }
        }
    }

    private func handleSubscribe(_ client: BridgeClient, id: Any?, args: [String: Any], model: AppModel) {
        let filter = parseEventFilter(args["events"])
        lock.lock()
        client.eventFilter = filter
        client.subscribed = true
        lock.unlock()
        let eventsValue: Any = filter.map { Array($0).sorted() } ?? "all"
        respond(client, id: id, data: ["subscribed": true, "events": eventsValue], error: nil)
        let envelope: [String: Any] = [
            "event": "snapshot",
            "payload": snapshotDict(model),
            "ts": nowMs(),
        ]
        if let data = try? JSONSerialization.data(withJSONObject: envelope) {
            sendLine(client, data)
        }
    }

    private func parseEventFilter(_ raw: Any?) -> Set<String>? {
        if let list = raw as? [String] {
            return Set(list.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
        }
        if let text = raw as? String {
            let parts = text.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            return parts.isEmpty ? nil : Set(parts)
        }
        return nil
    }

    private func respond(_ client: BridgeClient, id: Any?, data: [String: Any]?, error: String?) {
        var response: [String: Any] = [:]
        if let id, !(id is NSNull) {
            response["id"] = id
        }
        response["ok"] = error == nil
        if let data {
            response["data"] = data
        }
        if let error {
            response["error"] = error
        }
        if let bytes = try? JSONSerialization.data(withJSONObject: response) {
            sendLine(client, bytes)
        } else {
            let fallback: [String: Any] = ["ok": false, "error": error ?? "response encoding failed"]
            if let bytes = try? JSONSerialization.data(withJSONObject: fallback) {
                sendLine(client, bytes)
            }
        }
    }

    // MARK: - Events

    private func jsonString(_ s: String) -> String {
        if let data = try? JSONSerialization.data(withJSONObject: [s]),
           let text = String(data: data, encoding: .utf8),
           text.count >= 2 {
            return String(text.dropFirst().dropLast())
        }
        return "\"\""
    }

    /// Forward a raw Rust core event to all subscribed clients (called on the main thread).
    func emit(name: String, payloadData: Data) {
        let ts = nowMs()
        var line = Data("{\"event\":\(jsonString(name)),\"payload\":".utf8)
        line.append(payloadData)
        line.append(Data(",\"ts\":\(ts)}".utf8))
        broadcast(line: line, eventName: name)
    }

    /// Emit a bridge-local event (toast, snapshot, ...).
    func emitLocal(event: String, payload: [String: Any]) {
        guard JSONSerialization.isValidJSONObject(payload),
              let payloadData = try? JSONSerialization.data(withJSONObject: payload) else { return }
        emit(name: event, payloadData: payloadData)
    }

    private func broadcast(line: Data, eventName: String) {
        emitQueue.async { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let targets = self.clients.values.filter { client in
                guard client.subscribed, !client.closed else { return false }
                if let filter = client.eventFilter {
                    return filter.contains(eventName)
                }
                return true
            }
            self.lock.unlock()
            for client in targets {
                self.sendLine(client, line)
            }
        }
    }

    // MARK: - Commands

    private func dispatch(cmd: String, args: [String: Any], model: AppModel) throws -> [String: Any] {
        switch cmd {
        case "ping":
            return ["pong": true, "protocol": 1, "version": model.version]
        case "status":
            return snapshotDict(model)
        case "sources":
            return sourcesDict(model)
        case "set_source":
            guard !model.liveActive, !model.liveStarting else {
                throw RustError.message("cannot change input source while a live session is active")
            }
            guard let source = try resolveSource(args: args) else {
                throw RustError.message("missing source (mic | system | app | system_app)")
            }
            model.selectInputSource(source)
            return ["source": sourceInfo(model.inputSource, model: model)]
        case "start":
            if args["source"] != nil || args["app"] != nil || args["bundle_id"] != nil {
                guard !model.liveActive, !model.liveStarting else {
                    throw RustError.message("a live session is already active")
                }
                if let source = try resolveSource(args: args) {
                    model.selectInputSource(source)
                }
            }
            try model.bridgeStartLive()
            return ["accepted": true, "live": liveState(model)]
        case "stop":
            let wasActive = model.liveActive || model.liveStarting
            if wasActive {
                model.stopLive()
            }
            return ["stopped": wasActive, "live": liveState(model)]
        case "new_session":
            guard !model.liveActive, !model.liveStarting else {
                throw RustError.message("cannot start a new session while a live session is active")
            }
            model.newSession()
            return ["new_session_draft": model.newSessionDraft]
        case "settings":
            return ["settings": jsonObject(model.settings)]
        case "update_settings":
            return try updateSettings(model: model, args: args)
        case "history":
            return try historyData(model: model, args: args)
        case "job":
            guard let id = args["id"] as? String, !id.isEmpty else {
                throw RustError.message("missing job id")
            }
            guard let job = model.jobs.first(where: { $0.id == id }) else {
                throw RustError.message("job not found: \(id)")
            }
            return ["job": jsonObject(job)]
        case "submit_file":
            guard let path = args["path"] as? String, !path.isEmpty else {
                throw RustError.message("missing path")
            }
            let expanded = (path as NSString).expandingTildeInPath
            guard (expanded as NSString).isAbsolutePath else {
                throw RustError.message("path must be absolute")
            }
            let jobId = try model.bridgeSubmitFile(expanded)
            return ["job_id": jobId]
        case "submit_text":
            guard let text = args["text"] as? String else {
                throw RustError.message("missing text")
            }
            let target = (args["target"] as? Bool) ?? false
            let jobId = try model.bridgeSubmitText(text, target: target)
            return ["job_id": jobId]
        case "stop_playback":
            model.player.stop()
            return ["stopped": true]
        case "delete_job":
            guard let id = args["id"] as? String, !id.isEmpty else {
                throw RustError.message("missing job id")
            }
            guard model.jobs.contains(where: { $0.id == id }) else {
                throw RustError.message("job not found: \(id)")
            }
            model.deleteJob(id)
            return ["deleted": true]
        case "delete_session":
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
            return ["deleted": true]
        case "clear_history":
            guard !model.liveActive, !model.liveStarting else {
                throw RustError.message("cannot clear history while a live session is active")
            }
            model.clearHistory()
            return ["cleared": true]
        default:
            throw RustError.message("unknown command: \(cmd)")
        }
    }

    // MARK: - State helpers

    private func nowMs() -> Int {
        Int((Date().timeIntervalSince1970 * 1000).rounded())
    }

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
                "bundle_id": app.bundleID ?? NSNull(),
                "pids": app.pids.map { Int($0) },
                "label": model.inputSourceCaption,
                "job_label": model.inputSourceJobLabel,
            ]
        }
    }

    private func liveState(_ model: AppModel) -> [String: Any] {
        return [
            "active": model.liveActive,
            "starting": model.liveStarting,
            "session_id": model.liveSessionId ?? NSNull(),
            "source": sourceInfo(model.inputSource, model: model),
            "partial": model.livePartial,
            "partial_lang": model.livePartialLang ?? NSNull(),
            "partial_translation": model.livePartialTranslation,
            "finalizing_sessions": Array(model.finalizingSessions),
            "system_hint": model.systemAudioHint ?? NSNull(),
            "microphone_permission": MicCapture.permissionStatusLabel,
        ]
    }

    private func snapshotDict(_ model: AppModel) -> [String: Any] {
        let status: [String: Any] = [
            "mt_installed": model.mtInstalled,
            "tts_ready": model.ttsInstalled,
            "source_pack_installed": model.srcPackInstalledForCurrent,
            "core_ready": model.coreReady,
            "live_disabled_reason": model.liveDisabledReason ?? NSNull(),
        ]
        let ui: [String: Any] = [
            "show_history": model.showHistory,
            "pinned_job_id": model.pinnedId ?? NSNull(),
            "new_session_draft": model.newSessionDraft,
            "drawer": model.drawer?.rawValue ?? NSNull(),
        ]
        return [
            "app": [
                "version": model.version,
                "booted": model.booted,
                "data_dir": model.dataDir,
                "bridge_protocol": 1,
                "socket_path": socketPath,
            ],
            "live": liveState(model),
            "settings": jsonObject(model.settings),
            "status": status,
            "missing_tts": model.missingTts,
            "missing_essential": model.missingEssential,
            "ui": ui,
            "jobs_count": model.jobs.count,
            "latest_job_id": model.jobs.first?.id ?? NSNull(),
        ]
    }

    private func sourcesDict(_ model: AppModel) -> [String: Any] {
        let apps: [[String: Any]] = SystemAudioCapture.availableApps().map { app in
            [
                "name": app.name,
                "bundle_id": app.bundleID ?? NSNull(),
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
        let patch: [String: Any]
        if let p = args["patch"] as? [String: Any] {
            patch = p
        } else {
            var rest = args
            rest.removeValue(forKey: "cmd")
            rest.removeValue(forKey: "id")
            rest.removeValue(forKey: "args")
            patch = rest
        }
        guard !patch.isEmpty else {
            throw RustError.message("empty settings patch")
        }
        let allowed: Set<String> = [
            "source_lang", "target_lang", "voice", "speaker_2_voice", "tts_multi_voice",
            "tts_enabled", "auto_speak", "live_beam", "mt_temperature", "max_new_tokens",
            "tts_speed", "theme", "ui_language", "mt_model",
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
            guard let n = v as? NSNumber, n.doubleValue == n.doubleValue.rounded() else {
                throw RustError.message("live_beam must be an integer 1...8")
            }
            let beam = n.intValue
            guard (1...8).contains(beam) else { throw RustError.message("live_beam must be an integer 1...8") }
            next.live_beam = beam
        }
        if let v = patch["mt_temperature"] {
            guard let n = v as? NSNumber, !(v is Bool) else { throw RustError.message("mt_temperature must be a number") }
            let t = n.doubleValue
            guard t >= 0.0 && t <= 1.5 else { throw RustError.message("mt_temperature must be between 0 and 1.5") }
            next.mt_temperature = t
        }
        if let v = patch["max_new_tokens"] {
            guard let n = v as? NSNumber, n.doubleValue == n.doubleValue.rounded() else {
                throw RustError.message("max_new_tokens must be an integer 64...4096")
            }
            let tokens = n.intValue
            guard (64...4096).contains(tokens) else {
                throw RustError.message("max_new_tokens must be an integer 64...4096")
            }
            next.max_new_tokens = tokens
        }
        if let v = patch["tts_speed"] {
            guard let n = v as? NSNumber, !(v is Bool) else { throw RustError.message("tts_speed must be a number") }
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
        model.update { s in
            s = next
        }
        return ["settings": jsonObject(model.settings)]
    }

    private func historyData(model: AppModel, args: [String: Any]) throws -> [String: Any] {
        let limit: Int
        if let n = args["limit"] as? NSNumber {
            limit = max(0, n.intValue)
        } else {
            limit = 50
        }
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
        ]
    }
}
