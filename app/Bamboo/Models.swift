import Foundation

// Codable mirrors of the JSON produced by the Rust core (crates/bamboo-ffi).

enum StepStatus: String, Codable {
    case skipped, input, pending, running, done, error
}

struct StepView: Codable, Equatable {
    var status: StepStatus
    var text: String
    var error: String?

    static let skipped = StepView(status: .skipped, text: "", error: nil)
    static let pending = StepView(status: .pending, text: "", error: nil)
    static let running = StepView(status: .running, text: "", error: nil)
    static func input(_ text: String) -> StepView { StepView(status: .input, text: text, error: nil) }
    static func done(_ text: String) -> StepView { StepView(status: .done, text: text, error: nil) }

    var isRunning: Bool { status == .running || status == .pending }
}

struct TtsView: Codable, Equatable {
    var status: StepStatus
    var engine: String?
    var voice: String?
    var duration_ms: UInt64
    var error: String?

    static let skipped = TtsView(status: .skipped, engine: nil, voice: nil, duration_ms: 0, error: nil)
    static let pending = TtsView(status: .pending, engine: nil, voice: nil, duration_ms: 0, error: nil)
    static let running = TtsView(status: .running, engine: nil, voice: nil, duration_ms: 0, error: nil)

    var isRunning: Bool { status == .running || status == .pending }
}

struct Job: Codable, Identifiable, Equatable {
    var id: String
    var created_at: UInt64
    var input_step: Int
    var source: String
    var source_label: String
    var src_lang: String
    var tgt_lang: String
    var voice: String
    var asr: StepView
    var mt: StepView
    var tts: TtsView
    var live: Bool
    var audio_path: String?
}

struct Lang: Codable, Identifiable, Hashable {
    var code: String
    var en: String
    var zh: String
    var native: String
    var asr_pack: String?
    var tts: String
    var say_locales: [String]
    var id: String { code }
}

struct AsrPack: Codable, Hashable, Identifiable {
    var id: String
    var langs: [String]
    var size_mb: Int
}

struct VietVoice: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var gender: String
    var region: String
    var flag: String
}

struct SayVoice: Codable, Hashable {
    var name: String
    var locale: String
    var lang: String
}

struct ModelFile: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var filename: String
    var url: String
    var rel_path: String
    var installed: Bool
    var size_mb: Double
    var expected_mb: Double
}

struct ModelStatus: Codable, Equatable {
    var root: String
    var mt: [ModelFile]
    var asr_packs: [ModelFile]
    var asr_common: [ModelFile]
    var tts: ModelFile
    var tts_ready: Bool
    var say_voices: [SayVoice]
}

struct DownloadSpec: Codable, Identifiable, Hashable {
    var id: String
    var label: String
    var rel_path: String
    var url: String
    var expected_mb: Double
}

struct DownloadProgress: Codable, Equatable {
    var id: String
    var received_mb: Double
    var total_mb: Double
    var state: String
    var error: String?
}

struct Settings: Codable, Equatable {
    var source_lang: String
    var target_lang: String
    var voice: String
    var mt_model: String?
    var auto_speak: Bool
    var tts_enabled: Bool
    var live_beam: Int
    var mt_temperature: Double
    var max_new_tokens: Int

    static let `default` = Settings(
        source_lang: "vi",
        target_lang: "en",
        voice: "hai_dang",
        mt_model: nil,
        auto_speak: true,
        tts_enabled: true,
        live_beam: 4,
        mt_temperature: 0.7,
        max_new_tokens: 2048
    )
}

struct Bootstrap: Codable {
    var settings: Settings
    var status: ModelStatus
    var langs: [Lang]
    var asr_packs: [AsrPack]
    var voices: [VietVoice]
    var history: [Job]
    var data_dir: String
    var version: String
}

struct LiveStateEvent: Codable {
    var active: Bool
    var error: String?
}

struct LiveUpdateEvent: Codable {
    var partial: String
}

struct APIResult<T: Decodable>: Decodable {
    var ok: Bool
    var data: T?
    var error: String?
}

struct EmptyData: Decodable {}

struct BulkState: Equatable {
    var active = false
    var total = 0
    var done = 0
    var currentId: String?
    var failed = 0
}

struct Toast: Identifiable, Equatable {
    enum Kind { case info, error, success }
    let id = UUID()
    let kind: Kind
    let text: String
}

enum Drawer: String {
    case models, settings
}

enum RustError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        }
    }
}
