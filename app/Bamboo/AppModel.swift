import AppKit
import Combine
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Live input level, published separately so the ~15 Hz meter updates only re-render the meter itself
/// (and not the entire board / history tree).
final class LiveMeter: ObservableObject {
    @Published var level: Float = 0
}

/// Where step 1 listens from: the microphone or audio played by the computer.
enum LiveInputSource: Equatable {
    case mic
    /// Everything the Mac plays, except Bamboo's own output.
    case systemAll
    /// Only the audio produced by one application.
    case systemApp(AudioApp)
}

/// Observable application state. All mutations happen on the main thread.
final class AppModel: ObservableObject {
    let core = RustCore()
    let mic = MicCapture()
    let systemCapture = SystemAudioCapture()
    let player = AudioPlayer()
    let meter = LiveMeter()
    let mcp = AppMCPServer()

    // Static registry (from bootstrap)
    @Published var langs: [Lang] = []
    @Published var packs: [AsrPack] = []
    @Published var voices: [VietVoice] = []
    @Published var dataDir = ""
    @Published var version = "0.1.0"
    @Published var booted = false

    // Dynamic state
    @Published var settings = Settings.default
    @Published var status: ModelStatus?
    /// Newest first.
    @Published var jobs: [Job] = []
    /// When nil the newest job is shown in the pipeline board.
    @Published var pinnedId: String?
    /// True after tapping "+" (new session): the stage shows a fresh empty session until the user starts listening or submits input.
    @Published var newSessionDraft = false
    @Published var liveActive = false
    @Published var liveStarting = false
    /// Id of the listening session currently running (all its sentences share this session id).
    @Published var liveSessionId: String?
    /// Sessions whose post-stop full-audio finalize pass is still running.
    @Published var finalizingSessions: Set<String> = []
    @Published var livePartial = ""
    /// Language detected for the in-progress auto-language utterance (nil in fixed-language mode).
    @Published var livePartialLang: String?
    /// Draft translation of the utterance currently being spoken (translated while still listening).
    @Published var livePartialTranslation = ""
    /// Selected step-1 capture source (microphone by default).
    @Published var inputSource: LiveInputSource = .mic
    /// Shown in the live panel when system capture started but no sound was received (e.g. TCC denied).
    @Published var systemAudioHint: String?

    /// History pane is hidden by default; the top-bar "Lịch sử" button toggles it.
    @Published var showHistory = false
    @Published var drawer: Drawer?
    @Published var specs: [DownloadSpec] = []
    @Published var downloads: [String: DownloadProgress] = [:]
    @Published var missingTts: [String] = []
    @Published var missingEssential: [String] = []
    @Published var bulk = BulkState()
    @Published var toasts: [Toast] = []

    private var waiters: [String: (DownloadProgress) -> Void] = [:]
    private var bulkCancel = false
    private var bootstrapped = false
    private var systemAudioHeard = false
    private let decoder = JSONDecoder()
    // Level meter throttling (touched from the audio threads under `levelLock`; `smoothedLevel` only on main).
    private let levelLock = NSLock()
    private var lastLevelAt: CFTimeInterval = 0
    private var smoothedLevel: Float = 0

    private static let audioExtensions: Set<String> = [
        "wav", "mp3", "m4a", "aac", "flac", "ogg", "oga", "aiff", "aif", "caf", "mp4", "mov", "opus", "webm",
    ]

    init() {
        core.onEvent = { [weak self] name, payload in
            DispatchQueue.main.async {
                self?.handleEvent(name, payload)
            }
        }
        mic.onChunk = { [weak self] buffer in
            self?.core.livePush(buffer)
        }
        mic.onLevel = { [weak self] rms in
            self?.pushLevel(rms, fromSystem: false)
        }
        systemCapture.onChunk = { [weak self] buffer in
            self?.core.livePush(buffer)
        }
        systemCapture.onLevel = { [weak self] rms in
            self?.pushLevel(rms, fromSystem: true)
        }
        // Preload/compile the speaker-embedding model in the background so live diarization is fast.
        DispatchQueue.global(qos: .utility).async {
            SpeakerDiarizer.shared.warmup()
        }
    }

    /// Called on the capture IO thread. Throttles to ~15 Hz and publishes through `meter` only, so the
    /// rest of the UI does not re-render with every audio buffer (~90 Hz for the system tap).
    private func pushLevel(_ rms: Float, fromSystem: Bool) {
        let now = CACurrentMediaTime()
        levelLock.lock()
        let emit = now - lastLevelAt >= 0.066
        if emit { lastLevelAt = now }
        levelLock.unlock()
        guard emit else { return }
        let raw = min(1.0, rms * 4.2)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.smoothedLevel = self.smoothedLevel * 0.55 + raw * 0.45
            self.meter.level = self.smoothedLevel
            if fromSystem, self.liveActive, self.inputSourceKind == "system", rms > 0.0006 {
                self.systemAudioHeard = true
                if self.systemAudioHint != nil {
                    self.systemAudioHint = nil
                }
            }
        }
    }

    private func resetLevel() {
        smoothedLevel = 0
        meter.level = 0
    }

    // MARK: - Derived state

    /// History entries, newest first: sentences committed by one live session are grouped into a single
    /// `.session` entry (shown with line breaks), while file / typed-text jobs stay individual `.job` entries.
    var historyEntries: [HistoryEntry] {
        var bySession: [String: [Job]] = [:]
        for job in jobs {
            if let sid = job.session_id {
                bySession[sid, default: []].append(job) // newest first
            }
        }
        var seen = Set<String>()
        var out: [HistoryEntry] = []
        out.reserveCapacity(jobs.count)
        for job in jobs {
            if let sid = job.session_id {
                if seen.contains(sid) { continue }
                seen.insert(sid)
                let chronological = Array((bySession[sid] ?? []).reversed())
                let first = chronological.first ?? job
                out.append(.session(SessionGroup(
                    id: sid,
                    startedAt: first.created_at,
                    source: first.source,
                    sourceLabel: first.source_label,
                    srcLang: first.src_lang,
                    tgtLang: first.tgt_lang,
                    voice: first.voice,
                    jobs: chronological,
                    active: liveActive && sid == liveSessionId,
                    finalizing: finalizingSessions.contains(sid)
                )))
            } else {
                out.append(.job(job))
            }
        }
        return out
    }

    /// Active UI theme (falls back to light for unknown values).
    var theme: AppTheme { AppTheme(rawValue: settings.theme) ?? .light }

    /// Currently displayed entry: the pinned one, otherwise the newest.
    var activeEntry: HistoryEntry? {
        if newSessionDraft { return nil }
        let entries = historyEntries
        if let pinnedId, let pinned = entries.first(where: { $0.id == pinnedId }) {
            return pinned
        }
        return entries.first
    }

    var activeEntryId: String? { activeEntry?.id }

    /// True when the running live session already has at least one committed sentence (so it appears as a group).
    var currentLiveSessionHasJobs: Bool {
        guard liveActive, let sid = liveSessionId else { return false }
        return jobs.contains(where: { $0.session_id == sid })
    }

    /// Distinct speakers known for a live session (after finalize diarization).
    func speakerCount(_ sessionId: String) -> Int {
        Set(jobs.filter { $0.session_id == sessionId }.compactMap { $0.speaker }).count
    }

    /// Speaker id to show on a row; single-speaker sessions do not show a speaker badge.
    func visibleSpeaker(for job: Job) -> Int? {
        guard let speaker = job.speaker else { return nil }
        if let sid = job.session_id, speakerCount(sid) <= 1 { return nil }
        return speaker
    }

    func lang(_ code: String) -> Lang? {
        if code == "auto" { return .auto }
        return langs.first(where: { $0.code == code })
    }

    /// Compact label for history rows: localized "auto", otherwise the raw code.
    func langCodeLabel(_ code: String) -> String {
        code == "auto" ? L("Tự động") : code
    }

    /// Display name of a language in the current UI language.
    func langName(_ code: String) -> String {
        if code == "auto" { return L("Tự động") }
        guard let l = lang(code) else { return code }
        return L10n.isEnglish ? l.en : l.native
    }

    func voiceGenderLabel(_ g: String) -> String {
        guard L10n.isEnglish else { return g }
        return g == "Nữ" ? "Female" : "Male"
    }

    func voiceRegionLabel(_ r: String) -> String {
        guard L10n.isEnglish else { return r }
        switch r {
        case "Bắc": return "Northern"
        case "Trung": return "Central"
        case "Nam": return "Southern"
        default: return r
        }
    }

    /// "Hải Đăng · Nam · Bắc" style caption for a VietTiny voice.
    func voiceCaption(_ v: VietVoice) -> String {
        "\(v.name) · \(voiceGenderLabel(v.gender)) · \(voiceRegionLabel(v.region))"
    }

    func voiceMeta(_ v: VietVoice) -> String {
        "\(voiceGenderLabel(v.gender)) · \(voiceRegionLabel(v.region))"
    }

    func voice(_ id: String) -> VietVoice? {
        voices.first(where: { $0.id == id })
    }

    func packInstalled(_ pack: String) -> Bool {
        status?.asr_packs.first(where: { $0.id == "asr-pack-\(pack)" })?.installed ?? false
    }

    func commonInstalled(_ id: String) -> Bool {
        status?.asr_common.first(where: { $0.id == id })?.installed ?? false
    }

    /// Languages the installed TinyASR packs can recognise and the app can translate (mirrors Rust candidates).
    func supportsAuto(_ pack: AsrPack) -> Bool {
        pack.langs.contains { code in
            !code.contains("-") && langs.contains(where: { $0.code == code })
        }
    }

    var autoInstalledPacks: [AsrPack] {
        packs.filter { packInstalled($0.id) && supportsAuto($0) }
    }

    var autoSourceAvailable: Bool { !autoInstalledPacks.isEmpty }

    /// Why live mic is unavailable (nil = available).
    var liveDisabledReason: String? {
        if liveActive { return nil }
        if settings.source_lang == "auto" {
            if !commonInstalled("asr-vad") {
                return L("Chưa tải Silero VAD (mở Models để tải)")
            }
            if !commonInstalled("asr-lid") {
                return L("Chưa tải TinyLID (nhận diện ngôn ngữ nói) (mở Models để tải)")
            }
            if !autoSourceAvailable {
                return L("Chưa tải gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch (mở Models để tải)")
            }
            return nil
        }
        guard let src = lang(settings.source_lang) else { return L("Chọn ngôn ngữ nguồn") }
        guard let pack = src.asr_pack else {
            return L("TinyASR chưa có gói cho {0} — hãy nhập văn bản hoặc chọn ngôn ngữ khác", langName(src.code))
        }
        if !packInstalled(pack) {
            return L("Chưa tải gói nhận dạng {0} cho {1} (mở Models để tải)", pack, langName(src.code))
        }
        if !commonInstalled("asr-vad") {
            return L("Chưa tải Silero VAD (mở Models để tải)")
        }
        return nil
    }

    var canLive: Bool { liveDisabledReason == nil }

    func sayVoiceFor(_ lang: Lang?) -> String? {
        guard let lang, let voices = status?.say_voices else { return nil }
        for locale in lang.say_locales {
            if let v = voices.first(where: { $0.locale.lowercased() == locale.lowercased() }) {
                return v.name
            }
        }
        return nil
    }

    var mtInstalled: Bool { status?.mt.contains(where: { $0.installed }) ?? false }
    var ttsInstalled: Bool { status?.tts_ready ?? false }

    var srcPackInstalledForCurrent: Bool {
        if settings.source_lang == "auto" {
            return autoSourceAvailable && commonInstalled("asr-vad") && commonInstalled("asr-lid")
        }
        guard let src = lang(settings.source_lang), let pack = src.asr_pack else { return false }
        return packInstalled(pack)
    }

    var coreReady: Bool { mtInstalled && ttsInstalled && srcPackInstalledForCurrent }

    // MARK: - Input source (step 1)

    var inputSourceKind: String {
        if case .mic = inputSource { return "mic" }
        return "system"
    }

    /// Short label shown in the live panel ("Micro", "Âm thanh máy", app name).
    var inputSourceCaption: String {
        switch inputSource {
        case .mic: return L("Micro")
        case .systemAll: return L("Âm thanh máy")
        case .systemApp(let app): return app.name
        }
    }

    /// Label stored on jobs produced by the live session.
    var inputSourceJobLabel: String {
        switch inputSource {
        case .mic: return "Mic trực tiếp"
        case .systemAll: return "Âm thanh máy"
        case .systemApp(let app): return app.name
        }
    }

    func selectInputSource(_ source: LiveInputSource) {
        guard !liveActive, !liveStarting else { return }
        if inputSource != source {
            inputSource = source
        }
    }

    // MARK: - Bootstrap

    func bootstrapIfNeeded() {
        guard !bootstrapped else { return }
        bootstrapped = true
        do {
            let b = try core.bootstrap()
            L10n.lang = b.settings.ui_language
            settings = b.settings
            player.setRate(Float(b.settings.tts_speed))
            status = b.status
            langs = b.langs
            packs = b.asr_packs
            voices = b.voices
            dataDir = b.data_dir
            version = b.version
            jobs = b.history
            booted = true
            LatencyLog.log("app.ready", ["version": b.version, "data": b.data_dir])
            refreshMissing()
        } catch {
            booted = true
            toast(.error, L("Không khởi động được: {0}", error.localizedDescription))
        }
        // Local MCP server (Streamable HTTP on 127.0.0.1) exposing app UI/live controls to agents.
        mcp.apply(enabled: settings.mcp_enabled, model: self)
    }

    func refreshMissing() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let tts = (try? self.core.missingModels(prefix: "tts")) ?? []
            let essential = (try? self.core.missingEssentials()) ?? []
            let specs = (try? self.core.downloadSpecs()) ?? []
            DispatchQueue.main.async {
                self.missingTts = tts
                self.missingEssential = essential
                self.specs = specs
            }
        }
    }

    func refreshStatus() {
        refreshMissing()
        if let voices = try? core.refreshSayVoices() {
            status?.say_voices = voices
        }
    }

    // MARK: - Event handling

    private func handleEvent(_ name: String, _ payload: Data) {
        // Record the raw core event for MCP `bamboo_events` subscribers before any heavy UI work.
        mcp.recordEvent(name: name, payloadData: payload)
        switch name {
        case "job-update":
            guard let job = try? decoder.decode(Job.self, from: payload) else { return }
            let previousJob = jobs.first(where: { $0.id == job.id })
            if job.mt.status == .done && previousJob?.mt.status != .done {
                LatencyLog.log("event.mt_done", [
                    "job": job.id, "sid": job.session_id ?? "", "speaker": job.speaker ?? 0, "finalized": job.finalized == true,
                ])
            }
            if job.tts.status == .done && previousJob?.tts.status != .done {
                LatencyLog.log("event.tts_ready", [
                    "job": job.id, "sid": job.session_id ?? "", "speaker": job.speaker ?? 0,
                    "finalized": job.finalized == true, "voice": job.tts.voice ?? "",
                    "cues": (job.tts_cues ?? []).count,
                ])
            }
            // A finalized full-session job replaces every interim live sentence of that session.
            if job.finalized == true, let sid = job.session_id {
                // Remove only the interim (non-finalized) live sentences; keep sibling finalized rows.
                jobs.removeAll { $0.session_id == sid && $0.id != job.id && $0.finalized != true }
            }
            if let idx = jobs.firstIndex(where: { $0.id == job.id }) {
                let old = jobs[idx]
                jobs[idx] = job
                maybeAutoPlay(job, old: old)
            } else {
                jobs.insert(job, at: 0)
                if jobs.count > 300 {
                    jobs.removeLast(jobs.count - 300)
                }
                maybeAutoPlay(job, old: nil)
            }

        case "job-remove":
            if let id = try? decoder.decode(String.self, from: payload) {
                jobs.removeAll { $0.id == id }
                if pinnedId == id { pinnedId = nil }
            }

        case "history-cleared":
            jobs = []
            pinnedId = nil
            finalizingSessions.removeAll()
            player.stop()

        case "settings":
            if let s = try? decoder.decode(Settings.self, from: payload) {
                L10n.lang = s.ui_language
                settings = s
                player.setRate(Float(s.tts_speed))
                mcp.apply(enabled: s.mcp_enabled, model: self)
            }

        case "models-changed":
            if let st = try? decoder.decode(ModelStatus.self, from: payload) {
                let cached = status?.say_voices ?? []
                var merged = st
                if !cached.isEmpty { merged.say_voices = cached }
                status = merged
            }
            refreshMissing()

        case "download-progress":
            guard let p = try? decoder.decode(DownloadProgress.self, from: payload) else { return }
            downloads[p.id] = p
            if p.state != "downloading" {
                if let waiter = waiters.removeValue(forKey: p.id) {
                    waiter(p)
                }
                if p.state == "error" {
                    toast(.error, L("Tải {0} lỗi: {1}", p.id, L(p.error ?? "không rõ")))
                }
            }

        case "live-state":
            guard let s = try? decoder.decode(LiveStateEvent.self, from: payload) else { return }
            LatencyLog.log("live.state", ["active": s.active, "sid": s.session_id ?? "", "error": s.error ?? ""])
            liveStarting = false
            if s.active {
                liveActive = true
                liveSessionId = s.session_id
                livePartial = ""
                livePartialLang = nil
                livePartialTranslation = ""
                if let err = startCapture(for: inputSource) {
                    liveActive = false
                    livePartial = ""
                    livePartialLang = nil
                    livePartialTranslation = ""
                    systemAudioHint = nil
                    resetLevel()
                    mic.stop()
                    systemCapture.stop()
                    toast(.error, L(err))
                    try? core.liveStop()
                }
            } else {
                liveActive = false
                liveSessionId = nil
                livePartial = ""
                livePartialLang = nil
                livePartialTranslation = ""
                systemAudioHint = nil
                resetLevel()
                mic.stop()
                systemCapture.stop()
                if let err = s.error, !err.isEmpty {
                    toast(.error, L(err))
                }
            }

        case "live-update":
            if let u = try? decoder.decode(LiveUpdateEvent.self, from: payload) {
                livePartial = u.partial
                livePartialLang = u.partial.isEmpty ? nil : u.lang
                if u.partial.isEmpty { livePartialTranslation = "" }
            }

        case "live-preview":
            if let p = try? decoder.decode(PreviewEvent.self, from: payload) {
                if p.status == "idle" || p.status == "error" {
                    livePartialTranslation = ""
                } else {
                    livePartialTranslation = p.translation ?? ""
                }
            }

        case "session-finalize":
            if let f = try? decoder.decode(FinalizeStateEvent.self, from: payload) {
                LatencyLog.log("session_finalize", ["sid": f.session_id, "state": f.state, "error": f.error ?? ""])
                switch f.state {
                case "started":
                    finalizingSessions.insert(f.session_id)
                case "done":
                    finalizingSessions.remove(f.session_id)
                    if player.playingJobId == "session:\(f.session_id)" {
                        player.stop()
                    }
                    toast(.success, L("Đã hoàn thiện bản dịch phiên"))
                case "error":
                    finalizingSessions.remove(f.session_id)
                    toast(.error, L("Hoàn thiện phiên thất bại: {0}", L(f.error ?? "")))
                default:
                    finalizingSessions.remove(f.session_id)
                }
            }

        default:
            break
        }
    }

    private func maybeAutoPlay(_ job: Job, old: Job?) {
        // Live session TTS is streamed sentence by sentence into ONE growing WAV: enqueue each new cue as
        // soon as it is synthesized (the first sentence starts playing while later ones are still generated).
        if let sid = job.session_id {
            guard settings.auto_speak, job.finalized != true, let path = job.session_audio_path,
                  FileManager.default.fileExists(atPath: path) else { return }
            let oldCount = old?.tts_cues?.count ?? 0
            let cues = job.tts_cues ?? []
            guard cues.count > oldCount else { return }
            let totalCues = jobs.filter { $0.session_id == sid }.reduce(0) { $0 + (($1.tts_cues ?? []).count) }
            let base = totalCues - cues.count
            // Queue the new sentence after the ones still being spoken — every sentence is read completely.
            for i in oldCount..<cues.count {
                let cue = cues[i]
                LatencyLog.log("autoplay.enqueue", [
                    "sid": sid, "job": job.id, "speaker": job.speaker ?? 0,
                    "voice": job.tts.voice ?? "", "cue_start_ms": cue.start_ms, "cue_end_ms": cue.end_ms,
                ])
                player.enqueue(
                    id: "session:\(sid)",
                    url: URL(fileURLWithPath: path),
                    startMs: Double(cue.start_ms),
                    endMs: Double(cue.end_ms),
                    label: L("Câu {0}", max(1, base + i + 1))
                )
            }
            return
        }
        guard job.tts.status == .done, let path = job.audio_path else { return }
        let becameDone = old?.tts.status != .done || old?.audio_path != path
        guard becameDone else { return }
        if settings.auto_speak || job.input_step == 3 {
            player.play(url: URL(fileURLWithPath: path), jobId: job.id)
        }
    }

    private func startCapture(for source: LiveInputSource) -> String? {
        do {
            switch source {
            case .mic:
                try mic.start()
            case .systemAll:
                systemAudioHeard = false
                try systemCapture.start(includePids: [])
                scheduleSystemSilenceHint()
            case .systemApp(let app):
                systemAudioHeard = false
                try systemCapture.start(includePids: app.pids)
            }
            LatencyLog.log("capture.start", ["kind": inputSourceKind, "label": inputSourceCaption])
            return nil
        } catch {
            switch source {
            case .mic: return L("Không mở được micro: {0}", error.localizedDescription)
            default: return error.localizedDescription
            }
        }
    }

    /// If system capture runs for a few seconds without a single non-zero sample, the user probably
    /// has not granted "System Audio Recording Only" (a denied tap silently delivers zeros).
    private func scheduleSystemSilenceHint() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            guard let self, self.liveActive, self.inputSourceKind == "system", !self.systemAudioHeard, self.systemAudioHint == nil else { return }
            self.systemAudioHint = L("Chưa nhận được âm thanh nào từ máy. Nếu video/cuộc họp đang phát mà vẫn im lặng: mở System Settings → Privacy & Security → Screen & System Audio Recording, bật quyền cho Bamboo (mục System Audio Recording Only) rồi dừng và bắt đầu lại.")
        }
    }

    // MARK: - Settings

    func update(_ mutate: (inout Settings) -> Void) {
        var next = settings
        mutate(&next)
        L10n.lang = next.ui_language
        settings = next
        player.setRate(Float(next.tts_speed))
        do {
            let saved = try core.updateSettings(next)
            L10n.lang = saved.ui_language
            settings = saved
            player.setRate(Float(saved.tts_speed))
        } catch {
            toast(.error, L("Không lưu được cài đặt: {0}", error.localizedDescription))
        }
        mcp.apply(enabled: settings.mcp_enabled, model: self)
    }

    func setSourceLang(_ code: String) {
        update { s in
            if code != "auto" && code == s.target_lang {
                let prev = s.source_lang
                s.target_lang = (prev != "auto" && prev != code) ? prev : (code == "en" ? "vi" : "en")
            }
            s.source_lang = code
        }
    }

    func setTargetLang(_ code: String) {
        update { s in
            if code == s.source_lang { s.source_lang = s.target_lang }
            s.target_lang = code
        }
    }

    func swapLangs() {
        guard settings.source_lang != "auto" else { return }
        update { s in
            let a = s.source_lang
            s.source_lang = s.target_lang
            s.target_lang = a
        }
    }

    func setVoice(_ voice: String) {
        update { $0.voice = voice }
    }

    /// Effective VietTiny voice for speaker 1/2: speaker 1 uses the main voice, speaker 2 uses the
    /// chosen voice or a sensible opposite-gender alternative.
    func effectiveSpeakerVoice(_ speaker: Int) -> String {
        let base = settings.voice
        if speaker == 1 { return base }
        if speaker == 2 {
            let chosen = settings.speaker_2_voice
            if voices.contains(where: { $0.id == chosen }) { return chosen }
            guard let baseVoice = voice(base) else { return base }
            let targetGender = baseVoice.gender == "Nữ" ? "Nam" : "Nữ"
            if let alt = voices.first(where: { $0.id != baseVoice.id && $0.gender == targetGender && $0.id != "adam_bua" }) {
                return alt.id
            }
            if let alt = voices.first(where: { $0.id != baseVoice.id && $0.gender == targetGender }) {
                return alt.id
            }
            return base
        }
        return base
    }

    func setSpeakerVoice(_ speaker: Int, _ voiceId: String) {
        update { s in
            if speaker == 1 {
                s.voice = voiceId
            } else if speaker == 2 {
                s.speaker_2_voice = voiceId
            }
        }
    }

    func selectMtModel(_ filename: String) {
        update { $0.mt_model = filename }
    }

    // MARK: - Live mic

    /// Start a fresh empty session on the stage without touching history.
    func newSession() {
        guard !liveActive, !liveStarting else { return }
        player.stop()
        pinnedId = nil
        newSessionDraft = true
        livePartial = ""
        livePartialLang = nil
        livePartialTranslation = ""
        systemAudioHint = nil
        resetLevel()
    }

    func startLive() {
        guard !liveActive, !liveStarting else { return }
        pinnedId = nil
        newSessionDraft = false
        liveStarting = true
        let source = inputSource
        systemAudioHint = nil
        if case .mic = source {
            MicCapture.requestAccess { [weak self] granted in
                guard let self else { return }
                guard granted else {
                    self.liveStarting = false
                    self.toast(.error, L("Chưa được cấp quyền dùng micro. Mở System Settings → Privacy & Security → Microphone và bật cho Bamboo Live Translation."))
                    return
                }
                self.beginLiveSession(kind: "mic", label: self.inputSourceJobLabel)
            }
        } else {
            // Core Audio process taps trigger the "System Audio Recording Only" prompt on first start.
            beginLiveSession(kind: "system", label: inputSourceJobLabel)
        }
    }

    private func beginLiveSession(kind: String, label: String) {
        systemAudioHeard = false
        do {
            try core.liveStart(kind: kind, label: label)
        } catch {
            liveStarting = false
            toast(.error, error.localizedDescription)
        }
    }

    /// Start a live session from the MCP server: validates prerequisites/permissions and
    /// throws a readable error instead of only showing a toast.
    func mcpStartLive() throws {
        guard booted else { throw RustError.message("app is not ready yet") }
        guard !liveActive, !liveStarting else { throw RustError.message("a live session is already active") }
        if let reason = liveDisabledReason { throw RustError.message(reason) }
        if case .mic = inputSource {
            if MicCapture.permissionDenied {
                throw RustError.message("microphone permission denied; enable Microphone access for Bamboo in System Settings")
            }
            if MicCapture.permissionNotDetermined {
                throw RustError.message("microphone permission not granted yet; open Bamboo and allow Microphone access once")
            }
        }
        pinnedId = nil
        newSessionDraft = false
        liveStarting = true
        systemAudioHint = nil
        systemAudioHeard = false
        do {
            try core.liveStart(kind: inputSourceKind, label: inputSourceJobLabel)
        } catch {
            liveStarting = false
            throw error
        }
    }

    func stopLive() {
        mic.stop()
        systemCapture.stop()
        liveActive = false
        livePartialTranslation = ""
        resetLevel()
        systemAudioHint = nil
        do {
            try core.liveStop()
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    func toggleLive() {
        if liveActive || liveStarting {
            stopLive()
        } else {
            startLive()
        }
    }

    // MARK: - Pipeline inputs

    func submitFile(_ path: String) {
        pinnedId = nil
        newSessionDraft = false
        do {
            _ = try core.transcribeFile(path)
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    /// Submit an audio file through MCP; returns the new job id and throws readable errors.
    func mcpSubmitFile(_ path: String) throws -> String {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            throw RustError.message("file not found: \(path)")
        }
        pinnedId = nil
        newSessionDraft = false
        do {
            return try core.transcribeFile(path)
        } catch {
            toast(.error, error.localizedDescription)
            throw error
        }
    }

    /// Submit source/target text through MCP; returns the new job id and throws readable errors.
    func mcpSubmitText(_ text: String, target: Bool) throws -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw RustError.message("text is empty") }
        pinnedId = nil
        newSessionDraft = false
        do {
            return target ? try core.runTextTarget(trimmed) : try core.runTextSource(trimmed)
        } catch {
            toast(.error, error.localizedDescription)
            throw error
        }
    }

    func pickFile() {
        let panel = NSOpenPanel()
        panel.title = L("Chọn tệp âm thanh")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.audio, .mpeg4Audio, .mpeg4Movie, .quickTimeMovie]
        // Present asynchronously (sheet when possible) so clicking the button never blocks the
        // SwiftUI main thread while macOS builds the file picker.
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            DispatchQueue.main.async { self?.submitFile(url.path) }
        }
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            panel.begin(completionHandler: finish)
        }
    }

    func submitSource(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pinnedId = nil
        newSessionDraft = false
        do {
            _ = try core.runTextSource(trimmed)
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    func submitTarget(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        pinnedId = nil
        newSessionDraft = false
        do {
            _ = try core.runTextTarget(trimmed)
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    func deleteJob(_ id: String) {
        if pinnedId == id { pinnedId = nil }
        if player.playingJobId == id { player.stop() }
        do {
            try core.deleteJob(id)
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    func deleteSession(_ sessionId: String) {
        if pinnedId == "session:\(sessionId)" { pinnedId = nil }
        if player.playingJobId == "session:\(sessionId)" {
            player.stop()
        } else if let playing = player.playingJobId, jobs.first(where: { $0.id == playing })?.session_id == sessionId {
            player.stop()
        }
        do {
            try core.deleteSession(sessionId)
            finalizingSessions.remove(sessionId)
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    func clearHistory() {
        player.stop()
        finalizingSessions.removeAll()
        do {
            try core.clearHistory()
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    /// Reveal the latency diagnostics log file in Finder (creating it if needed).
    func openLatencyLog() {
        LatencyLog.ensureFile()
        NSWorkspace.shared.activateFileViewerSelecting([LatencyLog.fileURL])
    }

    // MARK: - Export (audio gốc / audio lồng tiếng / SRT)

    /// Export one of the four artefacts of the displayed entry.
    func exportEntry(_ entry: HistoryEntry, kind: ExportKind, sync: Bool = false) {
        switch kind {
        case .sourceAudio:
            guard entry.canExportSourceAudio, let path = entry.sourceAudioPath else {
                toast(.info, L("Chưa có audio gốc để xuất (hoặc phiên đang nghe chưa kết thúc)."))
                return
            }
            let srcExt = (path as NSString).pathExtension.lowercased()
            let ext = srcExt.isEmpty ? "wav" : srcExt
            copyToChosenFile(from: path, suggestedName: exportName(entry, suffix: "goc", ext: ext), title: L("Xuất audio gốc"))
        case .translatedAudio:
            guard let path = entry.ttsAudioPath, FileManager.default.fileExists(atPath: path) else {
                toast(.info, L("Chưa có audio lồng tiếng để xuất."))
                return
            }
            // Finalized full-session TTS is always exported aligned to the original audio timeline.
            let useSync = sync || (entry.session?.finalized == true)
            if useSync {
                // Synced variant: dubbed sentences placed on the ORIGINAL timeline (matches the source video/SRT).
                guard let session = entry.session else {
                    toast(.info, L("Chỉ phiên nghe trực tiếp mới có bản sync theo mốc thời gian gốc."))
                    return
                }
                guard let dub = buildSyncedDub(session: session) else {
                    toast(.error, L("Chưa đủ dữ liệu để tạo bản sync (cần bản dịch đã đọc xong)."))
                    return
                }
                let panel = NSSavePanel()
                panel.title = L("Xuất audio lồng tiếng (sync SRT)")
                panel.nameFieldStringValue = exportName(entry, suffix: "longtieng-sync", ext: "wav")
                panel.allowedContentTypes = [UTType(filenameExtension: "wav") ?? .audio]
                guard panel.runModal() == .OK, let dest = panel.url else { return }
                do {
                    try writeWav16(dub.samples, sampleRate: dub.sampleRate, to: dest)
                    toast(.success, L("Đã lưu {0}", dest.lastPathComponent))
                } catch {
                    toast(.error, L("Không lưu được tệp: {0}", error.localizedDescription))
                }
            } else {
                copyToChosenFile(from: path, suggestedName: exportName(entry, suffix: "longtieng", ext: "wav"), title: L("Xuất audio lồng tiếng"))
            }
        case .sourceSrt:
            let cues = entry.sourceCues
            guard !cues.isEmpty else {
                toast(.info, L("Không có mốc thời gian cho bản gốc (chỉ có với audio hoặc phiên nghe)."))
                return
            }
            saveText(srtString(cues), suggestedName: exportName(entry, suffix: "goc", ext: "srt"), title: L("Xuất SRT audio gốc"))
        case .translatedSrt:
            // Both export versions use timestamps aligned to the ORIGINAL audio timeline.
            let cues = alignedTranslatedCues(for: entry)
            guard !cues.isEmpty else {
                toast(.info, L("Chưa có phụ đề bản dịch cho mục này."))
                return
            }
            if sync {
                saveText(srtString(cues), suggestedName: exportName(entry, suffix: "dich-sync", ext: "srt"), title: L("Xuất SRT audio lồng tiếng (sync)"))
            } else {
                saveText(srtString(cues), suggestedName: exportName(entry, suffix: "dich", ext: "srt"), title: L("Xuất SRT audio lồng tiếng"))
            }
        }
    }

    private func copyToChosenFile(from srcPath: String, suggestedName: String, title: String) {
        guard FileManager.default.fileExists(atPath: srcPath) else {
            toast(.error, L("Không tìm thấy tệp nguồn: {0}", srcPath))
            return
        }
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = suggestedName
        let ext = (suggestedName as NSString).pathExtension
        if let type = UTType(filenameExtension: ext) {
            panel.allowedContentTypes = [type]
        }
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            if FileManager.default.fileExists(atPath: dest.path) {
                try FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: URL(fileURLWithPath: srcPath), to: dest)
            toast(.success, L("Đã lưu {0}", dest.lastPathComponent))
        } catch {
            toast(.error, L("Không lưu được tệp: {0}", error.localizedDescription))
        }
    }

    private func saveText(_ text: String, suggestedName: String, title: String) {
        let panel = NSSavePanel()
        panel.title = title
        panel.nameFieldStringValue = suggestedName
        panel.allowedContentTypes = [UTType(filenameExtension: "srt") ?? .plainText]
        guard panel.runModal() == .OK, let dest = panel.url else { return }
        do {
            try text.write(to: dest, atomically: true, encoding: .utf8)
            toast(.success, L("Đã lưu {0}", dest.lastPathComponent))
        } catch {
            toast(.error, L("Không lưu được tệp: {0}", error.localizedDescription))
        }
    }

    func copyText(_ text: String, label: String) {
        guard !text.isEmpty else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        toast(.success, L("Đã sao chép {0}", L(label).lowercased()))
    }

    // MARK: - Drag & drop

    func handleDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            handled = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { [weak self] item, _ in
                var url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else if let u = item as? URL {
                    url = u
                }
                if let url {
                    DispatchQueue.main.async {
                        self?.processDropped(urls: [url])
                    }
                }
            }
        }
        return handled
    }

    func processDropped(urls: [URL]) {
        guard !urls.isEmpty else { return }
        if liveActive {
            toast(.info, L("Hãy dừng mic trước khi thả tệp âm thanh"))
            return
        }
        if let audio = urls.first(where: { Self.audioExtensions.contains($0.pathExtension.lowercased()) }) {
            submitFile(audio.path)
        } else {
            toast(.error, L("Chỉ hỗ trợ tệp âm thanh (wav, mp3, m4a, flac, ogg…)"))
        }
    }

    // MARK: - Models & downloads

    func toggleHistory() {
        withAnimation(.easeOut(duration: 0.22)) {
            showHistory.toggle()
        }
    }

    func toggleDrawer(_ which: Drawer) {
        if drawer == which {
            drawer = nil
            return
        }
        drawer = which
        if which == .models {
            refreshStatus()
        }
    }

    func cancelDownload(_ id: String) {
        do {
            try core.cancelDownload(id)
        } catch {
            toast(.error, error.localizedDescription)
        }
    }

    private func downloadAndWait(_ id: String, completion: @escaping (DownloadProgress) -> Void) {
        waiters[id] = completion
        do {
            try core.downloadModel(id)
        } catch {
            if let waiter = waiters.removeValue(forKey: id) {
                waiter(DownloadProgress(id: id, received_mb: 0, total_mb: 0, state: "error", error: error.localizedDescription))
            }
        }
    }

    func startDownload(_ id: String) {
        downloadAndWait(id) { _ in }
    }

    func downloadMany(_ ids: [String]) {
        guard !ids.isEmpty, !bulk.active else { return }
        bulkCancel = false
        bulk = BulkState(active: true, total: ids.count, done: 0, currentId: ids.first, failed: 0)
        runBulkStep(ids, index: 0, failed: 0)
    }

    private func runBulkStep(_ ids: [String], index: Int, failed: Int) {
        if bulkCancel || index >= ids.count {
            bulk.active = false
            bulk.currentId = nil
            refreshMissing()
            return
        }
        bulk.currentId = ids[index]
        downloadAndWait(ids[index]) { [weak self] p in
            guard let self else { return }
            let f = failed + (p.state == "error" ? 1 : 0)
            self.bulk.done = index + 1
            self.bulk.failed = f
            self.runBulkStep(ids, index: index + 1, failed: f)
        }
    }

    func cancelBulk() {
        bulkCancel = true
    }

    // MARK: - Toasts

    func toast(_ kind: Toast.Kind, _ text: String) {
        let kindName: String
        switch kind {
        case .info: kindName = "info"
        case .error: kindName = "error"
        case .success: kindName = "success"
        }
        mcp.recordLocal(event: "toast", payload: ["kind": kindName, "text": text])
        let t = Toast(kind: kind, text: text)
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            toasts.append(t)
            if toasts.count > 4 {
                toasts.removeFirst(toasts.count - 4)
            }
        }
        let delay: TimeInterval = kind == .error ? 8.0 : 4.2
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self.toasts.removeAll { $0.id == t.id }
            }
        }
    }

    func dismissToast(_ id: UUID) {
        withAnimation(.easeOut(duration: 0.18)) {
            toasts.removeAll { $0.id == id }
        }
    }
}

// MARK: - Formatting helpers

func formatTimeOfDay(_ ms: UInt64) -> String {
    let date = Date(timeIntervalSince1970: Double(ms) / 1000.0)
    let f = DateFormatter()
    let cal = Calendar.current
    if cal.isDateInToday(date) {
        f.dateFormat = "HH:mm"
    } else {
        f.dateFormat = L10n.isEnglish ? "M/d HH:mm" : "d/M HH:mm"
    }
    f.locale = Locale(identifier: L10n.isEnglish ? "en_US" : "vi_VN")
    return f.string(from: date)
}

func formatDuration(_ ms: Double) -> String {
    let total = max(0, Int((ms / 1000.0).rounded()))
    return String(format: "%d:%02d", total / 60, total % 60)
}

func formatMB(_ mb: Double) -> String {
    if mb >= 1024 {
        return String(format: "%.2f GB", mb / 1024.0)
    }
    if mb >= 100 {
        return String(format: "%.0f MB", mb)
    }
    return String(format: "%.1f MB", mb)
}
