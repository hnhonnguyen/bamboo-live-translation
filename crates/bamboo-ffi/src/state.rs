//! Shared application state for the FFI core: settings, jobs, event sink.

use crate::live::LiveMsg;
use crate::pipeline::PreviewHub;
use bamboo_core::asr::AsrService;
use bamboo_core::mt::MtEngine;
use bamboo_core::paths::{data_dir, model_status, ModelPaths, ModelStatus, SayVoiceInfo};
use bamboo_core::tts::TtsService;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::ffi::{c_char, c_void, CString};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::mpsc::{Sender, SyncSender};
use std::sync::{Arc, Condvar, Mutex};

/// Bridge back to the host (Swift) for asynchronous events.
#[derive(Clone, Copy)]
pub struct EventSink {
    cb: Option<extern "C" fn(*const c_char, *mut c_void)>,
    userdata: usize,
}

// The host promises its callback + userdata are safe to call from any thread.
unsafe impl Send for EventSink {}
unsafe impl Sync for EventSink {}

impl EventSink {
    pub fn new(cb: Option<extern "C" fn(*const c_char, *mut c_void)>, userdata: *mut c_void) -> Self {
        Self { cb, userdata: userdata as usize }
    }

    pub fn emit<T: Serialize>(&self, event: &str, payload: &T) {
        let Some(cb) = self.cb else { return };
        let envelope = serde_json::json!({ "event": event, "payload": payload });
        let Ok(text) = serde_json::to_string(&envelope) else { return };
        if let Ok(cstr) = CString::new(text) {
            cb(cstr.as_ptr(), self.userdata as *mut c_void);
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    pub source_lang: String,
    pub target_lang: String,
    pub voice: String,
    /// File name of the GGUF under `models/mt` (None → default Q4_K_M).
    pub mt_model: Option<String>,
    pub auto_speak: bool,
    pub tts_enabled: bool,
    pub live_beam: u32,
    pub mt_temperature: f32,
    pub max_new_tokens: usize,
    /// Playback speed of the synthesized speech (0.25 – 3.0, 0.25 steps, 1.0 = normal).
    pub tts_speed: f32,
    /// UI theme: "light", "dark", or "glass" (transparent Liquid Glass window).
    pub theme: String,
    /// UI language: "vi" (default) or "en".
    pub ui_language: String,
    /// Use a different TTS voice per speaker in finalized multi-speaker sessions.
    pub tts_multi_voice: bool,
    /// Explicit VietTiny voice id for Speaker 2 in finalized sessions ("" → auto alternative).
    pub speaker_2_voice: String,
    /// Whether the in-app MCP (Streamable HTTP) server is enabled.
    pub mcp_enabled: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            source_lang: "vi".into(),
            target_lang: "en".into(),
            voice: "hai_dang".into(),
            mt_model: None,
            auto_speak: true,
            tts_enabled: true,
            live_beam: 4,
            mt_temperature: 0.7,
            max_new_tokens: 2048,
            tts_speed: 1.0,
            theme: "light".into(),
            ui_language: "vi".into(),
            tts_multi_voice: true,
            speaker_2_voice: String::new(),
            mcp_enabled: true,
        }
    }
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum StepStatus {
    Skipped,
    Input,
    Pending,
    Running,
    Done,
    Error,
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct StepView {
    pub status: StepStatus,
    pub text: String,
    #[serde(default)]
    pub error: Option<String>,
}

impl StepView {
    pub fn skipped() -> Self {
        Self { status: StepStatus::Skipped, text: String::new(), error: None }
    }
    pub fn input(text: impl Into<String>) -> Self {
        Self { status: StepStatus::Input, text: text.into(), error: None }
    }
    pub fn pending() -> Self {
        Self { status: StepStatus::Pending, text: String::new(), error: None }
    }
    pub fn running() -> Self {
        Self { status: StepStatus::Running, text: String::new(), error: None }
    }
    pub fn done(text: impl Into<String>) -> Self {
        Self { status: StepStatus::Done, text: text.into(), error: None }
    }
    pub fn is_running(&self) -> bool {
        matches!(self.status, StepStatus::Running | StepStatus::Pending)
    }
}

#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct TtsView {
    pub status: StepStatus,
    #[serde(default)]
    pub engine: Option<String>,
    #[serde(default)]
    pub voice: Option<String>,
    #[serde(default)]
    pub duration_ms: u64,
    #[serde(default)]
    pub error: Option<String>,
}

impl Default for TtsView {
    fn default() -> Self {
        Self { status: StepStatus::Skipped, engine: None, voice: None, duration_ms: 0, error: None }
    }
}

impl TtsView {
    pub fn pending() -> Self {
        Self { status: StepStatus::Pending, ..Default::default() }
    }
    pub fn running() -> Self {
        Self { status: StepStatus::Running, ..Default::default() }
    }
    pub fn error(msg: impl Into<String>) -> Self {
        Self { status: StepStatus::Error, error: Some(msg.into()), ..Default::default() }
    }
    pub fn skipped() -> Self {
        Self::default()
    }
}

/// Timed text cue (used for SRT export).
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
pub struct Cue {
    pub start_ms: u64,
    pub end_ms: u64,
    pub text: String,
    /// 1-based speaker id for finalized live sessions (None for other jobs / not diarized).
    #[serde(default)]
    pub speaker: Option<u32>,
}

/// One item of the pipeline: three outputs, filled from whichever step the user fed.
#[derive(Clone, Debug, Serialize, Deserialize)]
pub struct Job {
    pub id: String,
    /// Unix milliseconds.
    pub created_at: u64,
    /// Step the input entered the pipeline: 1 = audio, 2 = source text, 3 = target text.
    pub input_step: u8,
    /// "mic" | "file" | "text"
    pub source: String,
    pub source_label: String,
    pub src_lang: String,
    /// Language detected for this job when the input language is automatic (`src_lang == "auto"`).
    /// Live auto sessions set it per sentence; file auto sets it when the whole file is one language.
    #[serde(default)]
    pub detected_lang: Option<String>,
    pub tgt_lang: String,
    pub voice: String,
    pub asr: StepView,
    pub mt: StepView,
    pub tts: TtsView,
    /// True when the job was produced by a live microphone session.
    #[serde(default)]
    pub live: bool,
    /// Path of the synthesized WAV file once the TTS step is done.
    #[serde(default)]
    pub audio_path: Option<String>,
    /// Live listening session this sentence belongs to (None for file / typed-text jobs).
    #[serde(default)]
    pub session_id: Option<String>,
    /// Source-language cues with timestamps: file → ASR blocks; live → one cue per sentence (session timeline).
    #[serde(default)]
    pub source_cues: Vec<Cue>,
    /// Translated cues aligned with the TTS audio of this job (standalone) or of its session (live jobs).
    #[serde(default)]
    pub tts_cues: Vec<Cue>,
    /// Original audio: the input file path for file jobs; the 16 kHz session recording for live jobs.
    #[serde(default)]
    pub original_audio_path: Option<String>,
    /// Live sessions produce ONE stitched TTS file shared by all their sentences (same path on every job).
    #[serde(default)]
    pub session_audio_path: Option<String>,
    /// Total duration (ms) of the session TTS file at the time of the job's last update.
    #[serde(default)]
    pub session_audio_ms: Option<u64>,
    /// True on the single job produced by the full-session finalize pass after a live session stops.
    #[serde(default)]
    pub finalized: bool,
    /// 1-based speaker id assigned by the finalize pass (None for single-speaker/un-diarized jobs).
    #[serde(default)]
    pub speaker: Option<u32>,
}

pub fn now_ms() -> u64 {
    std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map(|d| d.as_millis() as u64).unwrap_or(0)
}

/// Host-provided speaker diarizer callback (implemented in Swift with CoreML).
#[derive(Clone, Copy)]
pub struct DiarizeHook {
    pub callback: extern "C" fn(*const c_char, *const c_char, *mut c_void) -> *mut c_char,
    pub userdata: usize,
}

unsafe impl Send for DiarizeHook {}
unsafe impl Sync for DiarizeHook {}

/// Host-provided online speaker assignment callback for live sentences (raw 16 kHz PCM).
#[derive(Clone, Copy)]
pub struct LiveDiarizerHook {
    pub callback: extern "C" fn(*const c_char, *const f32, usize, *mut c_void) -> i32,
    pub userdata: usize,
}

unsafe impl Send for LiveDiarizerHook {}
unsafe impl Sync for LiveDiarizerHook {}

/// Completion state of the asynchronous live speaker assignment for one committed sentence.
pub struct SpeakerSlotState {
    pub done: bool,
    pub speaker: Option<u32>,
}

/// Per-job slot signalled by the live diarization worker once the sentence's speaker is known.
pub struct SpeakerSlot {
    pub state: Mutex<SpeakerSlotState>,
    pub cv: Condvar,
}

impl SpeakerSlot {
    pub fn new() -> Self {
        Self { state: Mutex::new(SpeakerSlotState { done: false, speaker: None }), cv: Condvar::new() }
    }
}

/// Request for the ordered live-diarization worker: (job id, session id, sentence PCM).
pub type LiveDiarizeRequest = (String, String, Vec<f32>);

pub struct MtSlot {
    pub path: Option<PathBuf>,
    pub engine: Option<Arc<MtEngine>>,
}

pub struct AppState {
    pub paths: ModelPaths,
    pub asr: Arc<AsrService>,
    pub tts: Arc<TtsService>,
    /// Serialises translation calls and owns the loaded model.
    pub mt: Mutex<MtSlot>,
    pub jobs: Mutex<HashMap<String, Job>>,
    /// Newest first.
    pub order: Mutex<Vec<String>>,
    pub settings: Mutex<Settings>,
    pub cancels: Mutex<HashMap<String, Arc<AtomicBool>>>,
    pub live_active: AtomicBool,
    pub live_tx: Mutex<Option<SyncSender<LiveMsg>>>,
    /// (kind, label) of the audio source feeding the current live session ("mic" | "system").
    pub live_source: Mutex<(String, String)>,
    /// Id of the live listening session currently running (if any).
    pub live_session_id: Mutex<Option<String>>,
    /// In-memory 24 kHz TTS samples of each live session while its single WAV keeps growing.
    pub session_pcm: Mutex<HashMap<String, Vec<f32>>>,
    /// Draft translation of the live utterance being spoken (so translation runs while listening).
    pub preview: Arc<PreviewHub>,
    /// Number of final (non-draft) translations waiting for or using the MT context; draft translation yields to them.
    pub mt_final_waiters: AtomicUsize,
    /// Monotonic sequence assigned to live sentences at commit time; live jobs translate + synthesize
    /// strictly in this order so TTS cues and playback preserve sentence order.
    pub live_seq: AtomicU64,
    pub live_turn: Mutex<u64>,
    pub live_turn_cv: Condvar,
    pub downloads: Mutex<HashMap<String, Arc<AtomicBool>>>,
    pub counter: AtomicU64,
    pub say_voices: Mutex<Vec<SayVoiceInfo>>,
    /// Optional host callback used by the finalize pass to label speakers (CoreML in Swift).
    pub diarizer: Mutex<Option<DiarizeHook>>,
    /// Optional host callback used live to assign a speaker to each committed sentence.
    pub live_diarizer: Mutex<Option<LiveDiarizerHook>>,
    /// Ordered queue feeding the live-diarization worker (off the audio/ASR thread).
    pub live_diarize_tx: Mutex<Option<Sender<LiveDiarizeRequest>>>,
    /// Per-job completion slots awaited before speaking a live sentence with its speaker voice.
    pub live_speaker_slots: Mutex<HashMap<String, Arc<SpeakerSlot>>>,
    save_lock: Mutex<()>,
    pub sink: EventSink,
}

const MAX_HISTORY: usize = 300;

impl AppState {
    pub fn new(sink: EventSink) -> Arc<Self> {
        let paths = ModelPaths::new();
        let _ = std::fs::create_dir_all(paths.audio_dir());
        let settings = load_settings(&paths);
        let history = load_history(&paths);
        let mut jobs = HashMap::new();
        let mut order = Vec::new();
        for mut job in history {
            // Anything that was mid-flight when the previous session ended can never finish.
            for step in [&mut job.asr, &mut job.mt] {
                if step.is_running() {
                    step.status = StepStatus::Error;
                    step.error = Some("Phiên trước đã dừng giữa chừng".into());
                }
            }
            if matches!(job.tts.status, StepStatus::Running | StepStatus::Pending) {
                job.tts.status = StepStatus::Error;
                job.tts.error = Some("Phiên trước đã dừng giữa chừng".into());
            }
            // Drop dangling audio paths.
            if let Some(p) = &job.audio_path {
                if !std::path::Path::new(p).is_file() {
                    job.audio_path = None;
                }
            }
            order.push(job.id.clone());
            jobs.insert(job.id.clone(), job);
        }
        let state = Arc::new(Self {
            asr: Arc::new(AsrService::new(paths.clone())),
            tts: Arc::new(TtsService::new(paths.tts_repo())),
            mt: Mutex::new(MtSlot { path: None, engine: None }),
            paths,
            jobs: Mutex::new(jobs),
            order: Mutex::new(order),
            settings: Mutex::new(settings),
            cancels: Mutex::new(HashMap::new()),
            live_active: AtomicBool::new(false),
            live_tx: Mutex::new(None),
            live_source: Mutex::new(("mic".to_string(), "Mic trực tiếp".to_string())),
            live_session_id: Mutex::new(None),
            session_pcm: Mutex::new(HashMap::new()),
            preview: Arc::new(PreviewHub::new()),
            mt_final_waiters: AtomicUsize::new(0),
            live_seq: AtomicU64::new(0),
            live_turn: Mutex::new(0),
            live_turn_cv: Condvar::new(),
            downloads: Mutex::new(HashMap::new()),
            counter: AtomicU64::new(1),
            say_voices: Mutex::new(Vec::new()),
            diarizer: Mutex::new(None),
            live_diarizer: Mutex::new(None),
            live_diarize_tx: Mutex::new(None),
            live_speaker_slots: Mutex::new(HashMap::new()),
            save_lock: Mutex::new(()),
            sink,
        });
        // Warm up Hy-MT2 and VietTiny-TTS in the background so the first live translation is fast.
        // Only start the TTS worker when its files are present: a worker started without models would
        // keep its initial load error even after the user downloads them in the Models drawer.
        if state.paths.tts_ready() {
            state.tts.warmup();
        }
        crate::pipeline::warmup_mt(state.clone());
        state
    }

    pub fn next_id(&self) -> String {
        let n = self.counter.fetch_add(1, Ordering::Relaxed);
        format!("{:x}-{:x}", now_ms(), n)
    }

    pub fn settings_snapshot(&self) -> Settings {
        self.settings.lock().unwrap().clone()
    }

    pub fn save_settings(&self) {
        let s = self.settings_snapshot();
        let _guard = self.save_lock.lock().unwrap();
        write_json_atomic(&data_dir().join("settings.json"), &s);
    }

    pub fn job(&self, id: &str) -> Option<Job> {
        self.jobs.lock().unwrap().get(id).cloned()
    }

    pub fn insert_job(&self, job: Job) -> Job {
        {
            let mut jobs = self.jobs.lock().unwrap();
            jobs.insert(job.id.clone(), job.clone());
            let mut order = self.order.lock().unwrap();
            order.insert(0, job.id.clone());
            while order.len() > MAX_HISTORY {
                if let Some(old) = order.pop() {
                    jobs.remove(&old);
                }
            }
        }
        self.sink.emit("job-update", &job);
        job
    }

    /// Mutate a job, emit `job-update`, and persist history when it settles. Returns the updated job.
    pub fn modify_job<F: FnOnce(&mut Job)>(&self, id: &str, f: F) -> Option<Job> {
        let updated = {
            let mut jobs = self.jobs.lock().unwrap();
            let job = jobs.get_mut(id)?;
            f(job);
            job.clone()
        };
        self.sink.emit("job-update", &updated);
        let settled = !updated.asr.is_running() && !updated.mt.is_running() && !matches!(updated.tts.status, StepStatus::Running | StepStatus::Pending);
        if settled {
            self.persist_history();
        }
        Some(updated)
    }

    /// True while at least one job belongs to this live listening session.
    pub fn has_session(&self, session_id: &str) -> bool {
        self.jobs
            .lock()
            .unwrap()
            .values()
            .any(|j| j.session_id.as_deref() == Some(session_id))
    }

    /// Replace every interim sentence job of a live session with the finalized full-session jobs
    /// (chronological order, oldest first). Keeps the session's history position and source recording.
    pub fn replace_session_jobs(&self, session_id: &str, final_jobs: Vec<Job>) -> bool {
        if final_jobs.is_empty() {
            return false;
        }
        let mut removed: Vec<String> = Vec::new();
        {
            let mut jobs = self.jobs.lock().unwrap();
            let mut order = self.order.lock().unwrap();
            let old_ids: Vec<String> = order
                .iter()
                .filter(|id| jobs.get(*id).map(|j| j.session_id.as_deref() == Some(session_id)).unwrap_or(false))
                .cloned()
                .collect();
            if old_ids.is_empty() {
                return false;
            }
            let insert_at = order
                .iter()
                .position(|id| old_ids.contains(id))
                .unwrap_or(0)
                .min(order.len());
            for id in &old_ids {
                jobs.remove(id);
                removed.push(id.clone());
            }
            order.retain(|id| !old_ids.contains(id));
            let pos = insert_at.min(order.len());
            // `order` is newest-first; finalized jobs arrive oldest-first.
            for (i, job) in final_jobs.iter().rev().enumerate() {
                jobs.insert(job.id.clone(), job.clone());
                let at = (pos + i).min(order.len());
                order.insert(at, job.id.clone());
            }
        }
        for id in removed {
            self.sink.emit("job-remove", &id);
        }
        self.session_pcm.lock().unwrap().remove(session_id);
        // Emit oldest-first so the host's newest-first insert-at-0 ends up chronological per session.
        for job in &final_jobs {
            self.sink.emit("job-update", job);
        }
        self.persist_history();
        true
    }

    /// Remove every sentence job that belongs to a live listening session.
    pub fn remove_session(&self, session_id: &str) {
        if let Some(flag) = self.cancels.lock().unwrap().get(&format!("finalize:{session_id}")) {
            flag.store(true, Ordering::Relaxed);
        }
        let ids: Vec<String> = {
            let jobs = self.jobs.lock().unwrap();
            jobs.values()
                .filter(|j| j.session_id.as_deref() == Some(session_id))
                .map(|j| j.id.clone())
                .collect()
        };
        for id in ids {
            self.remove_job(&id);
        }
        self.session_pcm.lock().unwrap().remove(session_id);
        let dir = self.paths.audio_dir();
        let _ = std::fs::remove_file(dir.join(format!("session-{session_id}-src.wav")));
        let _ = std::fs::remove_file(dir.join(format!("session-{session_id}-tts.wav")));
        self.persist_history();
    }

    /// Mutate a job without emitting `job-update` (for high-frequency token streaming; the caller emits a
    /// coalesced snapshot every few dozen milliseconds instead of one event per token).
    pub fn mutate_job_silent<F: FnOnce(&mut Job)>(&self, id: &str, f: F) {
        if let Some(job) = self.jobs.lock().unwrap().get_mut(id) {
            f(job);
        }
    }

    /// Emit the current snapshot of a job.
    pub fn emit_job(&self, id: &str) {
        if let Some(job) = self.job(id) {
            self.sink.emit("job-update", &job);
        }
    }

    pub fn remove_job(&self, id: &str) {
        self.jobs.lock().unwrap().remove(id);
        self.order.lock().unwrap().retain(|x| x != id);
        let wav = self.paths.audio_dir().join(format!("{id}.wav"));
        let _ = std::fs::remove_file(wav);
        self.sink.emit("job-remove", &id);
        self.persist_history();
    }

    pub fn clear_history(&self) {
        for flag in self.cancels.lock().unwrap().values() {
            flag.store(true, Ordering::Relaxed);
        }
        self.jobs.lock().unwrap().clear();
        self.order.lock().unwrap().clear();
        self.session_pcm.lock().unwrap().clear();
        let _ = std::fs::remove_dir_all(self.paths.audio_dir());
        let _ = std::fs::create_dir_all(self.paths.audio_dir());
        self.sink.emit("history-cleared", &serde_json::json!({}));
        self.persist_history();
    }

    pub fn history_snapshot(&self) -> Vec<Job> {
        let jobs = self.jobs.lock().unwrap();
        let order = self.order.lock().unwrap();
        order.iter().filter_map(|id| jobs.get(id).cloned()).collect()
    }

    pub fn persist_history(&self) {
        let snapshot = self.history_snapshot();
        let _guard = self.save_lock.lock().unwrap();
        write_json_atomic(&data_dir().join("history.json"), &snapshot);
    }

    pub fn status(&self) -> ModelStatus {
        let mut st = model_status(&self.paths);
        let cached = self.say_voices.lock().unwrap().clone();
        if !cached.is_empty() {
            st.say_voices = cached;
        } else {
            *self.say_voices.lock().unwrap() = st.say_voices.clone();
        }
        st
    }

    pub fn say_voices(&self) -> Vec<SayVoiceInfo> {
        let cached = self.say_voices.lock().unwrap().clone();
        if !cached.is_empty() {
            return cached;
        }
        let fresh = bamboo_core::paths::say_voices();
        *self.say_voices.lock().unwrap() = fresh.clone();
        fresh
    }
}

fn write_json_atomic<T: Serialize>(path: &std::path::Path, value: &T) {
    if let Some(parent) = path.parent() {
        let _ = std::fs::create_dir_all(parent);
    }
    let tmp = path.with_extension("json.part");
    if let Ok(text) = serde_json::to_string_pretty(value) {
        if std::fs::write(&tmp, text).is_ok() {
            let _ = std::fs::rename(&tmp, path);
        }
    }
}

fn load_settings(_paths: &ModelPaths) -> Settings {
    let path = data_dir().join("settings.json");
    std::fs::read_to_string(&path)
        .ok()
        .and_then(|s| serde_json::from_str::<Settings>(&s).ok())
        .map(sane_settings)
        .unwrap_or_default()
}

pub fn sane_settings(mut s: Settings) -> Settings {
    if s.source_lang != "auto" && bamboo_core::langs::lang(&s.source_lang).is_none() {
        s.source_lang = "vi".into();
    }
    if bamboo_core::langs::lang(&s.target_lang).is_none() {
        s.target_lang = "en".into();
    }
    if s.source_lang == s.target_lang {
        s.target_lang = if s.source_lang == "en" { "vi".into() } else { "en".into() };
    }
    if bamboo_core::langs::viet_voice(&s.voice).is_none() {
        s.voice = "hai_dang".into();
    }
    if !s.speaker_2_voice.is_empty() && bamboo_core::langs::viet_voice(&s.speaker_2_voice).is_none() {
        s.speaker_2_voice.clear();
    }
    s.live_beam = s.live_beam.clamp(1, 8);
    s.mt_temperature = s.mt_temperature.clamp(0.0, 1.5);
    s.max_new_tokens = s.max_new_tokens.clamp(64, 4096);
    s.tts_speed = ((s.tts_speed.clamp(0.25, 3.0) / 0.25).round() * 0.25).clamp(0.25, 3.0);
    if !matches!(s.theme.as_str(), "light" | "dark" | "glass") {
        s.theme = "light".into();
    }
    if !matches!(s.ui_language.as_str(), "vi" | "en") {
        s.ui_language = "vi".into();
    }
    s
}

fn load_history(_paths: &ModelPaths) -> Vec<Job> {
    let path = data_dir().join("history.json");
    std::fs::read_to_string(&path)
        .ok()
        .and_then(|s| serde_json::from_str::<Vec<Job>>(&s).ok())
        .unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn auto_source_language_is_preserved() {
        let s = sane_settings(Settings { source_lang: "auto".into(), target_lang: "en".into(), ..Default::default() });
        assert_eq!(s.source_lang, "auto");
        assert_eq!(s.target_lang, "en");
        let s = sane_settings(Settings { source_lang: "auto".into(), target_lang: "auto".into(), ..Default::default() });
        assert_eq!(s.source_lang, "auto");
        assert_eq!(s.target_lang, "en");
    }

    #[test]
    fn tts_speed_is_clamped_and_snapped() {
        let s = sane_settings(Settings { tts_speed: 0.1, ..Default::default() });
        assert!((s.tts_speed - 0.25).abs() < 1e-6);
        let s = sane_settings(Settings { tts_speed: 5.0, ..Default::default() });
        assert!((s.tts_speed - 3.0).abs() < 1e-6);
        let s = sane_settings(Settings { tts_speed: 1.37, ..Default::default() });
        assert!((s.tts_speed - 1.25).abs() < 1e-6);
        let s = sane_settings(Settings { tts_speed: 1.38, ..Default::default() });
        assert!((s.tts_speed - 1.5).abs() < 1e-6);
    }

    #[test]
    fn ui_language_defaults_to_vi_and_rejects_unknown() {
        assert_eq!(sane_settings(Settings::default()).ui_language, "vi");
        assert_eq!(sane_settings(Settings { ui_language: "en".into(), ..Default::default() }).ui_language, "en");
        assert_eq!(sane_settings(Settings { ui_language: "fr".into(), ..Default::default() }).ui_language, "vi");
    }

    #[test]
    fn theme_defaults_to_light_and_rejects_unknown() {
        let s = sane_settings(Settings::default());
        assert_eq!(s.theme, "light");
        let s = sane_settings(Settings { theme: "dark".into(), ..Default::default() });
        assert_eq!(s.theme, "dark");
        let s = sane_settings(Settings { theme: "neon".into(), ..Default::default() });
        assert_eq!(s.theme, "light");
    }
}
