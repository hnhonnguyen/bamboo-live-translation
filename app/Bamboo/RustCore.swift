import Darwin
import Foundation

/// Thin Swift wrapper around the C ABI exported by crates/bamboo-ffi.
final class RustCore {
    private var handle: OpaquePointer?

    /// Called on an arbitrary background thread for every event emitted by the core.
    var onEvent: ((_ name: String, _ payload: Data) -> Void)?

    init() {
        let userdata = Unmanaged.passUnretained(self).toOpaque()
        handle = bamboo_new({ eventPtr, userdata in
            guard let eventPtr, let userdata else { return }
            let text = String(cString: eventPtr)
            let core = Unmanaged<RustCore>.fromOpaque(userdata).takeUnretainedValue()
            core.dispatch(text)
        }, userdata)
        if let handle {
            bamboo_set_diarizer(handle, { wavPtr, cuesPtr, userdata in
                guard let wavPtr, let cuesPtr, let userdata else { return nil }
                let core = Unmanaged<RustCore>.fromOpaque(userdata).takeUnretainedValue()
                let wav = String(cString: wavPtr)
                let cues = String(cString: cuesPtr)
                return core.diarize(wavPath: wav, cuesJson: cues)
            }, userdata)
            bamboo_set_live_diarizer(handle, { sidPtr, pcmPtr, count, userdata in
                guard let sidPtr, let pcmPtr, let userdata, count > 0 else { return 0 }
                let core = Unmanaged<RustCore>.fromOpaque(userdata).takeUnretainedValue()
                let sid = String(cString: sidPtr)
                return core.assignLiveSpeaker(sessionId: sid, pcm: pcmPtr, count: count)
            }, userdata)
        }
    }

    /// Called by the Rust finalize thread; returns a strdup'd JSON string (freed by Rust with free()).
    private func diarize(wavPath: String, cuesJson: String) -> UnsafeMutablePointer<CChar>? {
        guard let json = SpeakerDiarizer.shared.diarize(wavPath: wavPath, cuesJson: cuesJson) else { return nil }
        return strdup(json)
    }

    /// Called by the Rust live thread for each committed sentence (raw 16 kHz mono PCM).
    private func assignLiveSpeaker(sessionId: String, pcm: UnsafePointer<Float>, count: Int) -> Int32 {
        let buf = UnsafeBufferPointer(start: pcm, count: count)
        return Int32(SpeakerDiarizer.shared.assignSpeaker(sessionId: sessionId, samples: buf))
    }

    deinit {
        if let handle {
            bamboo_free(handle)
        }
    }

    private func dispatch(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let name = obj["event"] as? String
        else { return }
        let payload: Data
        if let payloadObj = obj["payload"] {
            // `.fragmentsAllowed` is required for scalar payloads such as the job id string
            // emitted by "job-remove"; plain isValidJSONObject rejects top-level strings.
            if (JSONSerialization.isValidJSONObject(payloadObj) || payloadObj is String || payloadObj is NSNumber || payloadObj is NSNull),
               let d = try? JSONSerialization.data(withJSONObject: payloadObj, options: [.fragmentsAllowed]) {
                payload = d
            } else {
                payload = Data("{}".utf8)
            }
        } else {
            payload = Data("{}".utf8)
        }
        onEvent?(name, payload)
    }

    private func call<T: Decodable>(_ type: T.Type, _ body: (OpaquePointer?) -> UnsafeMutablePointer<CChar>?) throws -> T {
        let ptr = body(handle)
        guard let ptr else { throw RustError.message(L("Lỗi Rust không trả về dữ liệu")) }
        let text = String(cString: ptr)
        bamboo_string_free(ptr)
        let env = try JSONDecoder().decode(APIResult<T>.self, from: Data(text.utf8))
        if env.ok, let data = env.data {
            return data
        }
        throw RustError.message(L(env.error ?? "Lỗi không xác định từ lõi Rust"))
    }

    private func callEmpty(_ body: (OpaquePointer?) -> UnsafeMutablePointer<CChar>?) throws {
        _ = try call(EmptyData.self, body)
    }

    // MARK: - Queries & commands

    func bootstrap() throws -> Bootstrap {
        try call(Bootstrap.self) { bamboo_bootstrap($0) }
    }

    func updateSettings(_ settings: Settings) throws -> Settings {
        let json = String(data: try JSONEncoder().encode(settings), encoding: .utf8) ?? "{}"
        return try call(Settings.self) { bamboo_update_settings($0, json) }
    }

    func refreshSayVoices() throws -> [SayVoice] {
        try call([SayVoice].self) { bamboo_refresh_say_voices($0) }
    }

    func downloadSpecs() throws -> [DownloadSpec] {
        try call([DownloadSpec].self) { bamboo_download_specs($0) }
    }

    func missingModels(prefix: String) throws -> [String] {
        try call([String].self) { bamboo_missing_models($0, prefix) }
    }

    func missingEssentials() throws -> [String] {
        try call([String].self) { bamboo_missing_essentials($0) }
    }

    func downloadModel(_ id: String) throws {
        try callEmpty { bamboo_download_model($0, id) }
    }

    func cancelDownload(_ id: String) throws {
        try callEmpty { bamboo_cancel_download($0, id) }
    }

    func transcribeFile(_ path: String) throws -> String {
        try call(String.self) { bamboo_transcribe_file($0, path) }
    }

    func runTextSource(_ text: String) throws -> String {
        try call(String.self) { bamboo_run_text_source($0, text) }
    }

    func runTextTarget(_ text: String) throws -> String {
        try call(String.self) { bamboo_run_text_target($0, text) }
    }

    func deleteJob(_ id: String) throws {
        try callEmpty { bamboo_delete_job($0, id) }
    }

    func deleteSession(_ id: String) throws {
        try callEmpty { bamboo_delete_session($0, id) }
    }

    func clearHistory() throws {
        try callEmpty { bamboo_clear_history($0) }
    }

    func cancelPending() throws {
        try callEmpty { bamboo_cancel_pending($0) }
    }

    func liveStart(kind: String, label: String) throws {
        try callEmpty { bamboo_live_start($0, kind, label) }
    }

    func liveStop() throws {
        try callEmpty { bamboo_live_stop($0) }
    }

    /// Hot path from the audio thread: 16 kHz mono f32 samples.
    func livePush(_ samples: UnsafeBufferPointer<Float>) {
        guard let handle, let base = samples.baseAddress, samples.count > 0 else { return }
        bamboo_live_push(handle, base, samples.count)
    }
}
