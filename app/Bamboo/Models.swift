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

/// Timed text cue (SRT export).
struct Cue: Codable, Hashable {
    var start_ms: Int
    var end_ms: Int
    var text: String
    /// 1-based speaker id on finalized multi-speaker live sessions.
    var speaker: Int? = nil
}

/// What can be exported for a history entry (audio gốc / audio lồng tiếng / SRT).
enum ExportKind {
    case sourceAudio, translatedAudio, sourceSrt, translatedSrt
}

struct Job: Codable, Identifiable, Equatable {
    var id: String
    var created_at: UInt64
    var input_step: Int
    var source: String
    var source_label: String
    var src_lang: String
    /// Language detected per sentence when the source is automatic ("auto"); nil otherwise.
    var detected_lang: String?
    var tgt_lang: String
    var voice: String
    var asr: StepView
    var mt: StepView
    var tts: TtsView
    var live: Bool
    var audio_path: String?
    /// Live listening session this sentence belongs to (nil for file / typed-text jobs).
    var session_id: String?
    /// Source-language cues with timestamps (file → ASR blocks, live → one cue per sentence).
    var source_cues: [Cue]?
    /// Translated cues aligned with the TTS audio (of this job, or of its live session's single WAV).
    var tts_cues: [Cue]?
    /// Original audio: the input file (file jobs) or the 16 kHz session recording (live jobs).
    var original_audio_path: String?
    /// Live session's single stitched TTS file (same path on every sentence of the session).
    var session_audio_path: String?
    /// Total duration of that session TTS file at this job's last update.
    var session_audio_ms: UInt64?
    /// True on the sentence jobs produced by the full-session finalize pass.
    var finalized: Bool?
    /// 1-based speaker id assigned by the finalize pass (nil for single-speaker/un-diarized jobs).
    var speaker: Int? = nil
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

    /// Pseudo-language shown by the source picker when speech language is detected automatically.
    static let auto = Lang(
        code: "auto",
        en: "Auto (detect spoken language)",
        zh: "自动",
        native: "Tự động",
        asr_pack: nil,
        tts: "System",
        say_locales: []
    )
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
    /// Playback speed of the synthesized speech (0.25 – 3.0, 0.25 steps, 1.0 = normal).
    var tts_speed: Double
    /// UI theme: "light", "dark", or "glass" (transparent Liquid Glass window).
    var theme: String
    /// UI language: "vi" or "en".
    var ui_language: String
    /// Use a different TTS voice per speaker in finalized multi-speaker sessions.
    var tts_multi_voice: Bool = true
    /// Explicit VietTiny voice for Speaker 2 ("" → auto alternative; Speaker 1 uses `voice`).
    var speaker_2_voice: String = ""
    /// Whether the in-app MCP (Streamable HTTP) server is enabled.
    var mcp_enabled: Bool = true

    static let `default` = Settings(
        source_lang: "vi",
        target_lang: "en",
        voice: "hai_dang",
        mt_model: nil,
        auto_speak: true,
        tts_enabled: true,
        live_beam: 4,
        mt_temperature: 0.7,
        max_new_tokens: 2048,
        tts_speed: 1.0,
        theme: "light",
        ui_language: "vi",
        tts_multi_voice: true,
        speaker_2_voice: "",
        mcp_enabled: true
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
    var session_id: String?
}

struct LiveUpdateEvent: Codable {
    var partial: String
    var lang: String?
}

struct PreviewEvent: Codable {
    var source: String?
    var translation: String?
    var status: String?
    var error: String?
}

struct FinalizeStateEvent: Codable {
    var session_id: String
    /// "started" | "done" | "error" | "skipped"
    var state: String
    var error: String?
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

/// All sentences committed during one live listening session (start → stop), in chronological order.
struct SessionGroup: Identifiable, Equatable {
    let id: String
    let startedAt: UInt64
    let source: String
    let sourceLabel: String
    let srcLang: String
    let tgtLang: String
    let voice: String
    /// Oldest sentence first.
    let jobs: [Job]
    /// True while this session is the live one still listening.
    let active: Bool
    /// True while the post-session full-audio finalize pass is running.
    let finalizing: Bool

    var count: Int { max(jobs.count, sourceCues.count) }
    var finalized: Bool { jobs.contains { $0.finalized == true } }

    /// Original audio of the whole session (16 kHz WAV recorded while listening).
    var sourceAudioPath: String? { jobs.compactMap { $0.original_audio_path }.last }
    /// ONE translated audio file for the whole session (sentences stitched together).
    var ttsAudioPath: String? { jobs.compactMap { $0.session_audio_path }.last }
    var ttsAudioMs: Double { Double(jobs.compactMap { $0.session_audio_ms }.max() ?? 0) }
    /// Source-language cues on the original timeline (sorted).
    var sourceCues: [Cue] { jobs.flatMap { $0.source_cues ?? [] }.sorted { $0.start_ms < $1.start_ms } }
    /// Translated cues on the session TTS timeline (sorted).
    var ttsCues: [Cue] { jobs.flatMap { $0.tts_cues ?? [] }.sorted { $0.start_ms < $1.start_ms } }
}

/// One row in the history panel: a whole live session, or a standalone job (file / typed text).
enum HistoryEntry: Identifiable, Equatable {
    case job(Job)
    case session(SessionGroup)

    var id: String {
        switch self {
        case .job(let j): return j.id
        case .session(let s): return "session:\(s.id)"
        }
    }

    var job: Job? {
        if case .job(let j) = self { return j }
        return nil
    }

    var session: SessionGroup? {
        if case .session(let s) = self { return s }
        return nil
    }

    /// Original audio: input file (file job) or the session's 16 kHz recording.
    var sourceAudioPath: String? {
        if let job { return job.original_audio_path }
        return session?.sourceAudioPath
    }

    /// Translated audio: the job's WAV, or the live session's single stitched WAV.
    var ttsAudioPath: String? {
        if let job { return job.audio_path }
        return session?.ttsAudioPath
    }

    var ttsAudioMs: Double {
        if let job { return Double(job.tts.duration_ms) }
        return session?.ttsAudioMs ?? 0
    }

    var sourceCues: [Cue] {
        if let job { return job.source_cues ?? [] }
        return session?.sourceCues ?? []
    }

    var ttsCues: [Cue] {
        if let job { return job.tts_cues ?? [] }
        return session?.ttsCues ?? []
    }

    var createdMs: UInt64 {
        job?.created_at ?? session?.startedAt ?? 0
    }

    /// The original recording of a live session is still being written while the session is active.
    var canExportSourceAudio: Bool {
        guard sourceAudioPath != nil else { return false }
        if let session, session.active { return false }
        return true
    }
}
