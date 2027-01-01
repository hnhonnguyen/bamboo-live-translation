//! Pipeline orchestration (blocking workers; callers spawn threads): transcribe → translate → speak.

use crate::state::*;
use bamboo_core::audio::{load_pcm16k, write_wav, TTS_RATE};
use bamboo_core::langs::{lang as find_lang, speaker_voice, viet_voice, TtsBackend};
use bamboo_core::mt::{split_chunks, translate_long, MtEngine, MtParams};
use bamboo_core::tts::{pick_say_voice_nth, say_synthesize, TtsEvent};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

fn err_str(e: anyhow::Error) -> String {
    format!("{e:#}")
}

/// Path of the GGUF to use for translation (chosen in settings, otherwise the default/first one found).
pub fn mt_model_path(state: &AppState) -> Result<PathBuf, String> {
    let s = state.settings_snapshot();
    if let Some(name) = &s.mt_model {
        let p = state.paths.mt_dir().join(name);
        if p.is_file() {
            return Ok(p);
        }
    }
    state
        .paths
        .mt_models()
        .into_iter()
        .next()
        .ok_or_else(|| format!("Chưa có model dịch Hy-MT2 (GGUF). Hãy tải trong mục Models ({}).", state.paths.mt_dir().display()))
}

fn ensure_mt_loaded(slot: &mut MtSlot, path: &Path) -> Result<Arc<MtEngine>, String> {
    if slot.path.as_deref() == Some(path) {
        if let Some(e) = &slot.engine {
            return Ok(e.clone());
        }
    }
    let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(6).saturating_sub(2).clamp(2, 6) as i32;
    let engine = MtEngine::load(path, 999, threads).map_err(err_str)?;
    let arc = Arc::new(engine);
    slot.engine = Some(arc.clone());
    slot.path = Some(path.to_path_buf());
    Ok(arc)
}

fn spawn_named(name: &str, f: impl FnOnce() + Send + 'static) {
    let _ = std::thread::Builder::new().name(name.into()).spawn(f);
}

/// Preload the translation model in the background so the first live sentence does not pay model load time.
pub fn warmup_mt(state: Arc<AppState>) {
    let _ = std::thread::Builder::new()
        .name("bamboo-mt-warmup".into())
        .spawn(move || {
            if let Ok(path) = mt_model_path(&state) {
                let mut slot = state.mt.lock().unwrap();
                let _ = ensure_mt_loaded(&mut slot, &path);
            }
        });
}

// ---------------------------------------------------------------------------------------------
// Translation
// ---------------------------------------------------------------------------------------------

/// Normalize transcript text for comparing a live draft with its committed sentence:
/// keep lowercase alphanumerics only. Punctuation, hyphens and spacing are ignored so e.g.
/// "real-time" and "real time", or TinyASR's changing comma placement, compare equal.
pub fn norm_match_text(s: &str) -> String {
    let mut out = String::new();
    for ch in s.chars() {
        if ch.is_alphanumeric() {
            for lc in ch.to_lowercase() {
                out.push(lc);
            }
        }
    }
    out
}

/// Draft translation should cover only the first complete sentence of TinyASR's open text:
/// that is the sentence it will commit next, so the draft can be reused as the final translation
/// instead of translating a partial that already includes the start of the next sentence.
pub fn preview_draft_source(text: &str) -> String {
    let parts = split_sentences(text);
    if parts.len() > 1 {
        parts[0].clone()
    } else {
        text.trim().to_string()
    }
}

struct PreviewInFlight {
    norm: String,
    target: String,
    text: String,
    cancel: Arc<AtomicBool>,
}

struct PreviewDone {
    norm: String,
    target: String,
    text: String,
}

struct PreviewInner {
    open: bool,
    session_gen: u64,
    partial: String,
    /// When the partial transcript last changed (used to debounce draft translations).
    last_partial_at: Instant,
    in_flight: Option<PreviewInFlight>,
    last_attempt_norm: String,
    last: Option<PreviewDone>,
}

/// Minimum quiet time after a partial update before starting a draft translation.
/// Avoids translating every intermediate ASR partial while the speaker is still talking.
const PREVIEW_SETTLE: Duration = Duration::from_millis(180);
/// Minimum time between two draft translation starts (caps CPU/GPU work during long speech).
const PREVIEW_MIN_INTERVAL: Duration = Duration::from_millis(600);

/// Shared state between the live capture thread (which feeds partial transcripts and commits) and
/// the draft-translation worker (which translates the utterance while the speaker is still talking).
pub struct PreviewHub {
    inner: Mutex<PreviewInner>,
    cv: Condvar,
}

impl PreviewHub {
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(PreviewInner {
                open: false,
                session_gen: 0,
                partial: String::new(),
                last_partial_at: Instant::now(),
                in_flight: None,
                last_attempt_norm: String::new(),
                last: None,
            }),
            cv: Condvar::new(),
        }
    }

    pub fn begin_session(&self) -> u64 {
        let mut inner = self.inner.lock().unwrap();
        inner.session_gen = inner.session_gen.wrapping_add(1);
        let gen = inner.session_gen;
        inner.open = true;
        inner.partial.clear();
        inner.last_partial_at = Instant::now();
        inner.in_flight = None;
        inner.last_attempt_norm.clear();
        inner.last = None;
        self.cv.notify_all();
        gen
    }

    pub fn end_session(&self, gen: u64) {
        let mut inner = self.inner.lock().unwrap();
        if inner.session_gen != gen {
            return;
        }
        // Stop accepting new drafts, but leave an in-flight/completed draft in place: the final
        // sentence committed at Stop may still reuse it (the preview worker exits after finishing
        // because `open` is false; a matching final job cancels a mismatching draft).
        inner.open = false;
        inner.partial.clear();
        inner.last_attempt_norm.clear();
        self.cv.notify_all();
    }

    pub fn wake(&self) {
        self.cv.notify_all();
    }

    /// New partial transcript for the current utterance (empty clears the draft).
    /// Does not cancel an in-flight draft translation: the worker finishes it, then waits for the
    /// debounce/interval threshold before starting another one for the latest partial.
    pub fn set_partial(&self, text: &str) {
        let text = text.trim().to_string();
        let mut inner = self.inner.lock().unwrap();
        if text.is_empty() {
            inner.partial.clear();
            inner.last_attempt_norm.clear();
        } else {
            inner.partial = text;
        }
        inner.last_partial_at = Instant::now();
        self.cv.notify_all();
    }

    /// A final sentence was committed: drop the draft text, cancel a draft translation that will not
    /// match the final sentence, but leave a matching in-flight translation running so it can be reused.
    pub fn on_commit(&self, final_text: &str) {
        let norm = norm_match_text(final_text);
        let mut inner = self.inner.lock().unwrap();
        inner.partial.clear();
        inner.last_attempt_norm.clear();
        if let Some(f) = &inner.in_flight {
            if norm.is_empty() || f.norm != norm {
                f.cancel.store(true, Ordering::Relaxed);
            }
        }
        self.cv.notify_all();
    }

    /// Cancel any draft translation in progress (a real translation job is about to run).
    pub fn cancel_in_flight(&self) {
        let inner = self.inner.lock().unwrap();
        if let Some(f) = &inner.in_flight {
            f.cancel.store(true, Ordering::Relaxed);
            self.cv.notify_all();
        }
    }

    /// Wait up to `timeout` for a draft translation of the committed sentence (same normalized text
    /// and target language) and return its finished translation if available.
    fn take_for_final(&self, final_text: &str, target: &str, timeout: Duration) -> Option<String> {
        let norm = norm_match_text(final_text);
        if norm.is_empty() {
            return None;
        }
        let deadline = Instant::now() + timeout;
        let mut inner = self.inner.lock().unwrap();
        loop {
            let matching = inner
                .in_flight
                .as_ref()
                .map(|f| f.norm == norm && f.target == target)
                .unwrap_or(false);
            if !matching {
                break;
            }
            let now = Instant::now();
            if now >= deadline {
                if let Some(f) = &inner.in_flight {
                    f.cancel.store(true, Ordering::Relaxed);
                }
                self.cv.notify_all();
                return None;
            }
            let (guard, _) = self.cv.wait_timeout(inner, deadline - now).unwrap();
            inner = guard;
        }
        if let Some(f) = &inner.in_flight {
            if !(f.norm == norm && f.target == target) {
                f.cancel.store(true, Ordering::Relaxed);
                self.cv.notify_all();
            }
        }
        if let Some(done) = &inner.last {
            if done.norm == norm && done.target == target && !done.text.trim().is_empty() {
                return Some(done.text.clone());
            }
        }
        None
    }
}

#[derive(Clone, Serialize)]
struct PreviewView {
    source: String,
    translation: String,
    status: &'static str,
    #[serde(default)]
    error: Option<String>,
}

fn emit_preview(state: &AppState, source: &str, translation: &str, status: &'static str, error: Option<String>) {
    state.sink.emit(
        "live-preview",
        &PreviewView {
            source: source.to_string(),
            translation: translation.to_string(),
            status,
            error,
        },
    );
}

pub fn emit_preview_idle(state: &AppState) {
    emit_preview(state, "", "", "idle", None);
}

/// Start the draft-translation worker for one live session.
pub fn spawn_preview_worker(state: Arc<AppState>, gen: u64) {
    let _ = std::thread::Builder::new()
        .name("bamboo-preview".into())
        .spawn(move || preview_worker(state, gen));
}

fn translate_preview_text(state: &Arc<AppState>, source: &str, target_code: &str, cancel: &Arc<AtomicBool>) -> Result<String, String> {
    if cancel.load(Ordering::Relaxed) {
        return Ok(String::new());
    }
    let tgt = find_lang(target_code).ok_or_else(|| format!("Ngôn ngữ đích không hợp lệ: {target_code}"))?;
    let model_path = mt_model_path(state)?;
    let settings = state.settings_snapshot();
    let mut params = MtParams::default();
    params.temperature = settings.mt_temperature;
    params.max_tokens = settings.max_new_tokens;
    // Shares the one llama.cpp context with final translations (guarded by the final-waiter counter).
    let mut slot = state.mt.lock().unwrap();
    if cancel.load(Ordering::Relaxed) {
        return Ok(String::new());
    }
    let engine = ensure_mt_loaded(&mut slot, &model_path)?;
    let mut last_emit = Instant::now() - Duration::from_millis(120);
    let mut on_delta = |d: &str| {
        if cancel.load(Ordering::Relaxed) {
            return;
        }
        let snapshot = {
            let mut inner = state.preview.inner.lock().unwrap();
            match inner.in_flight.as_mut() {
                Some(f) if !f.cancel.load(Ordering::Relaxed) => {
                    f.text.push_str(d);
                    Some(f.text.clone())
                }
                _ => None,
            }
        };
        if let Some(text) = snapshot {
            if last_emit.elapsed() >= Duration::from_millis(70) && !text.trim().is_empty() {
                last_emit = Instant::now();
                emit_preview(state, source, text.trim(), "running", None);
            }
        }
    };
    translate_long(&engine, source, tgt.en, params, cancel, &mut on_delta).map_err(err_str)
}

fn preview_worker(state: Arc<AppState>, gen: u64) {
    // Make sure the model is loaded while the user starts speaking (no-op when the startup warmup finished).
    if let Ok(path) = mt_model_path(&state) {
        let mut slot = state.mt.lock().unwrap();
        let _ = ensure_mt_loaded(&mut slot, &path);
    }
    let mut last_started: Option<Instant> = None;
    loop {
        // Wait until there is an untranslated draft, it has settled, and the cooldown has elapsed.
        let source = {
            let mut inner = state.preview.inner.lock().unwrap();
            loop {
                if !inner.open || inner.session_gen != gen {
                    return;
                }
                if inner.in_flight.is_some() {
                    inner = state.preview.cv.wait(inner).unwrap();
                    continue;
                }
                if state.mt_final_waiters.load(Ordering::SeqCst) > 0 {
                    let (guard, _) = state.preview.cv.wait_timeout(inner, Duration::from_millis(80)).unwrap();
                    inner = guard;
                    continue;
                }
                let src = inner.partial.trim().to_string();
                let norm = norm_match_text(&src);
                if norm.chars().count() < 2 || norm == inner.last_attempt_norm {
                    inner = state.preview.cv.wait(inner).unwrap();
                    continue;
                }
                let now = Instant::now();
                let since_partial = now
                    .checked_duration_since(inner.last_partial_at)
                    .unwrap_or_default();
                let since_start = last_started
                    .and_then(|t| now.checked_duration_since(t))
                    .unwrap_or(Duration::from_secs(3600));
                let mut wait = Duration::ZERO;
                if since_partial < PREVIEW_SETTLE {
                    wait = wait.max(PREVIEW_SETTLE - since_partial);
                }
                if since_start < PREVIEW_MIN_INTERVAL {
                    wait = wait.max(PREVIEW_MIN_INTERVAL - since_start);
                }
                if !wait.is_zero() {
                    let (guard, _) = state
                        .preview
                        .cv
                        .wait_timeout(inner, wait.min(Duration::from_millis(100)))
                        .unwrap();
                    inner = guard;
                    continue;
                }
                let target = state.settings_snapshot().target_lang;
                let cancel = Arc::new(AtomicBool::new(false));
                inner.in_flight = Some(PreviewInFlight {
                    norm,
                    target,
                    text: String::new(),
                    cancel,
                });
                last_started = Some(Instant::now());
                crate::latency::log(
                    "preview.start",
                    &format!(
                        "source_chars={} settle_ms={} since_last_start_ms={}",
                        src.chars().count(),
                        since_partial.as_millis(),
                        if since_start < Duration::from_secs(3600) { since_start.as_millis() } else { 0 }
                    ),
                );
                break src;
            }
        };
        let (norm, target, cancel) = {
            let inner = state.preview.inner.lock().unwrap();
            let f = inner.in_flight.as_ref().unwrap();
            (f.norm.clone(), f.target.clone(), f.cancel.clone())
        };
        let t_prev = Instant::now();
        let result = translate_preview_text(&state, &source, &target, &cancel);
        let mut final_view: Option<(String, String, &'static str, Option<String>)> = None;
        let preview_cancelled = cancel.load(Ordering::Relaxed);
        {
            let mut inner = state.preview.inner.lock().unwrap();
            let was_cancelled = preview_cancelled;
            let same_session = inner.session_gen == gen;
            let inflight_text = if same_session {
                inner.in_flight.take().map(|f| f.text).unwrap_or_default()
            } else {
                String::new()
            };
            if same_session {
                inner.last_attempt_norm = norm.clone();
            }
            if same_session && !was_cancelled {
                match result {
                    Ok(full) => {
                        let text = if full.trim().is_empty() {
                            inflight_text.trim().to_string()
                        } else {
                            full
                        };
                        if !text.trim().is_empty() {
                            // Keep the finished draft even if the session just stopped so the last
                            // committed sentence can reuse it; only emit while the session is open.
                            inner.last = Some(PreviewDone { norm: norm.clone(), target: target.clone(), text: text.clone() });
                            if inner.open {
                                let partial_norm = norm_match_text(&inner.partial);
                                let still_current = partial_norm == norm;
                                let partial_active = !partial_norm.is_empty();
                                if still_current || partial_active {
                                    final_view = Some((source.clone(), text, "done", None));
                                }
                            }
                        } else if inner.open && norm_match_text(&inner.partial) == norm {
                            final_view = Some((source.clone(), String::new(), "idle", None));
                        }
                    }
                    Err(e) => {
                        if inner.open && norm_match_text(&inner.partial) == norm {
                            final_view = Some((source.clone(), String::new(), "error", Some(e)));
                        }
                    }
                }
            }
            state.preview.cv.notify_all();
        }
        crate::latency::log(
            "preview.result",
            &format!(
                "ms={} cancelled={} source_chars={} shown={}",
                t_prev.elapsed().as_millis(),
                preview_cancelled,
                source.chars().count(),
                final_view.is_some()
            ),
        );
        if let Some((src, text, status, error)) = final_view {
            emit_preview(&state, &src, &text, status, error);
        }
    }
}

/// Holds back draft previews while a committed translation needs the MT context (released on drop).
struct FinalWaitGuard<'a>(&'a AppState);

impl<'a> FinalWaitGuard<'a> {
    fn new(state: &'a AppState) -> Self {
        state.mt_final_waiters.fetch_add(1, Ordering::SeqCst);
        state.preview.wake();
        Self(state)
    }
}

impl Drop for FinalWaitGuard<'_> {
    fn drop(&mut self) {
        self.0.mt_final_waiters.fetch_sub(1, Ordering::SeqCst);
        self.0.preview.wake();
    }
}

enum MtOutcome {
    Done,
    Skipped,
}

fn translate_job_mt(state: &Arc<AppState>, job_id: &str) -> MtOutcome {
    let Some(job) = state.job(job_id) else { return MtOutcome::Skipped };
    let text = job.asr.text.trim().to_string();
    if text.is_empty() {
        state.modify_job(job_id, |j| {
            j.mt = StepView::skipped();
            j.tts = TtsView::skipped();
        });
        return MtOutcome::Skipped;
    }
    let Some(tgt) = find_lang(&job.tgt_lang) else {
        let msg = format!("Ngôn ngữ đích không hợp lệ: {}", job.tgt_lang);
        state.modify_job(job_id, |j| {
            j.mt.status = StepStatus::Error;
            j.mt.error = Some(msg);
            j.tts = TtsView::skipped();
        });
        return MtOutcome::Skipped;
    };
    let model_path = match mt_model_path(state) {
        Ok(p) => p,
        Err(e) => {
            state.modify_job(job_id, |j| {
                j.mt.status = StepStatus::Error;
                j.mt.error = Some(e);
                j.tts = TtsView::skipped();
            });
            return MtOutcome::Skipped;
        }
    };
    let settings = state.settings_snapshot();
    let mt_sid = job.session_id.clone().unwrap_or_default();
    let mt_live = job.live;
    let mt_chars = text.chars().count();
    state.modify_job(job_id, |j| {
        j.mt = StepView::running();
        j.tts = TtsView::pending();
        j.audio_path = None;
    });

    let cancel = Arc::new(AtomicBool::new(false));
    state.cancels.lock().unwrap().insert(job_id.to_string(), cancel.clone());

    let mut params = MtParams::default();
    params.temperature = settings.mt_temperature;
    params.max_tokens = settings.max_new_tokens;

    let t_mt = std::time::Instant::now();
    // One llama.cpp context at a time.
    let mut slot = state.mt.lock().unwrap();
    let lock_wait_ms = t_mt.elapsed().as_millis();
    crate::latency::log(
        "mt.start",
        &format!("job={job_id} sid={mt_sid} live={mt_live} lock_wait_ms={lock_wait_ms} chars={mt_chars}"),
    );
    let mut first_delta = true;
    let result: Result<String, String> = match ensure_mt_loaded(&mut slot, &model_path) {
        Ok(engine) => {
            // Coalesce token deltas: append silently and emit a snapshot at most ~12 times/second
            // (one event per token would re-render the whole UI at token rate).
            let mut last_emit = std::time::Instant::now() - std::time::Duration::from_millis(120);
            let mut on_delta = |d: &str| {
                if first_delta {
                    first_delta = false;
                    crate::latency::log(
                        "mt.first_delta",
                        &format!("job={job_id} sid={mt_sid} ms={}", t_mt.elapsed().as_millis()),
                    );
                }
                state.mutate_job_silent(job_id, |j| {
                    j.mt.text.push_str(d);
                });
                if last_emit.elapsed() >= std::time::Duration::from_millis(80) {
                    last_emit = std::time::Instant::now();
                    state.emit_job(job_id);
                }
            };
            translate_long(&engine, &text, tgt.en, params, &cancel, &mut on_delta).map_err(err_str)
        }
        Err(e) => Err(e),
    };
    drop(slot);
    state.cancels.lock().unwrap().remove(job_id);
    crate::latency::log(
        "mt.done",
        &format!(
            "job={job_id} sid={mt_sid} live={mt_live} ms={} ok={}",
            t_mt.elapsed().as_millis(),
            result.is_ok()
        ),
    );

    match result {
        Ok(full) => {
            let full = if full.trim().is_empty() {
                state.job(job_id).map(|j| j.mt.text.trim().to_string()).unwrap_or_default()
            } else {
                full
            };
            if full.is_empty() {
                state.modify_job(job_id, |j| {
                    j.mt.status = StepStatus::Error;
                    j.mt.error = Some("Model không trả về bản dịch".into());
                    j.tts = TtsView::skipped();
                });
                return MtOutcome::Skipped;
            }
            state.modify_job(job_id, |j| {
                j.mt = StepView::done(full);
            });
            MtOutcome::Done
        }
        Err(e) => {
            state.modify_job(job_id, |j| {
                j.mt.status = StepStatus::Error;
                j.mt.error = Some(e);
                j.tts = TtsView::skipped();
            });
            MtOutcome::Skipped
        }
    }
}

/// Translate `job.asr.text` into `job.tgt_lang`, streaming deltas into the job, then synthesize speech.
/// Blocks the calling thread.
pub fn translate_job(state: &Arc<AppState>, job_id: &str) {
    state.preview.cancel_in_flight();
    let outcome = {
        let _guard = FinalWaitGuard::new(state);
        translate_job_mt(state, job_id)
    };
    if matches!(outcome, MtOutcome::Done) {
        speak_job(state, job_id, false);
    }
}

/// Blocks until every earlier-committed live job has finished translating and synthesizing.
struct LiveOrderGuard<'a> {
    state: &'a AppState,
}

impl<'a> LiveOrderGuard<'a> {
    fn wait(state: &'a AppState, seq: u64) -> Self {
        let mut turn = state.live_turn.lock().unwrap();
        while *turn != seq {
            turn = state.live_turn_cv.wait(turn).unwrap();
        }
        Self { state }
    }
}

impl Drop for LiveOrderGuard<'_> {
    fn drop(&mut self) {
        let mut turn = self.state.live_turn.lock().unwrap();
        *turn += 1;
        self.state.live_turn_cv.notify_all();
    }
}

/// Live sentence: reuse the draft translation of the utterance when its text matches, otherwise
/// translate normally. Blocks the calling thread. Jobs are strictly ordered by commit sequence so
/// newer sentences never overtake older ones in TTS synthesis / playback.
pub fn translate_live_job(state: &Arc<AppState>, job_id: &str, seq: u64) {
    let t_wait = Instant::now();
    let _order = LiveOrderGuard::wait(state, seq);
    crate::latency::log(
        "live.order_ready",
        &format!("job={job_id} seq={seq} wait_ms={}", t_wait.elapsed().as_millis()),
    );
    let outcome = {
        let _guard = FinalWaitGuard::new(state);
        let job = state.job(job_id);
        let text = job.as_ref().map(|j| j.asr.text.trim().to_string()).unwrap_or_default();
        let tgt = job.as_ref().map(|j| j.tgt_lang.clone()).unwrap_or_default();
        if !text.is_empty() {
            let t_reuse = Instant::now();
            let reused = state.preview.take_for_final(&text, &tgt, Duration::from_millis(2500));
            crate::latency::log(
                "live.mt_reuse",
                &format!(
                    "job={job_id} wait_ms={} hit={}",
                    t_reuse.elapsed().as_millis(),
                    reused.is_some()
                ),
            );
            if let Some(mt_text) = reused {
                state.modify_job(job_id, |j| {
                    j.mt = StepView::done(mt_text);
                    j.tts = TtsView::pending();
                    j.audio_path = None;
                });
                MtOutcome::Done
            } else {
                translate_job_mt(state, job_id)
            }
        } else {
            translate_job_mt(state, job_id)
        }
    };
    if matches!(outcome, MtOutcome::Done) {
        // Speaker diarization runs off the audio thread in parallel with MT; wait only if it has not
        // finished yet so the sentence is spoken with the right speaker voice.
        wait_live_speaker(state, job_id, Duration::from_millis(1200));
        speak_job(state, job_id, false);
    } else {
        state.live_speaker_slots.lock().unwrap().remove(job_id);
    }
}

// ---------------------------------------------------------------------------------------------
// Speech synthesis
// ---------------------------------------------------------------------------------------------

fn synthesize_blocking(
    state: &AppState,
    text: &str,
    tgt_lang: &str,
    voice: &str,
    say_voice_index: usize,
) -> Result<(Vec<f32>, &'static str, String), String> {
    let l = find_lang(tgt_lang).ok_or_else(|| format!("ngôn ngữ đích không hợp lệ: {tgt_lang}"))?;
    match l.tts {
        TtsBackend::VietTiny => {
            if !state.paths.tts_ready() {
                return Err("Chưa có VietTiny-TTS. Hãy tải trong mục Models.".into());
            }
            let v_id = voice;
            let rx = state.tts.stream(text, v_id).map_err(err_str)?;
            let mut pcm: Vec<f32> = Vec::new();
            loop {
                match rx.recv() {
                    Ok(TtsEvent::Chunk(c)) => pcm.extend_from_slice(&c),
                    Ok(TtsEvent::Done) => break,
                    Ok(TtsEvent::Error(e)) => return Err(e),
                    Err(_) => return Err("TTS worker dừng bất ngờ".into()),
                }
            }
            if pcm.is_empty() {
                return Err("TTS không tạo ra âm thanh (văn bản có thể không đọc được)".into());
            }
            let name = viet_voice(v_id).map(|v| v.name.to_string()).unwrap_or_else(|| v_id.to_string());
            Ok((pcm, "viettiny", name))
        }
        TtsBackend::System => {
            let voices = state.say_voices();
            let name = pick_say_voice_nth(tgt_lang, &voices, say_voice_index)
                .ok_or_else(|| format!("macOS chưa cài giọng đọc cho {}", l.native))?;
            let pcm = say_synthesize(text, &name).map_err(err_str)?;
            if pcm.is_empty() {
                return Err("giọng hệ thống không tạo ra âm thanh".into());
            }
            Ok((pcm, "say", name))
        }
    }
}

/// Split text into sentence-sized pieces for synthesis and SRT cues.
pub fn split_sentences(text: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    for para in text.split('\n') {
        let para = para.trim();
        if para.is_empty() {
            continue;
        }
        let chars: Vec<char> = para.chars().collect();
        let mut cur = String::new();
        let mut i = 0;
        while i < chars.len() {
            let c = chars[i];
            cur.push(c);
            i += 1;
            let is_end = matches!(c, '.' | '!' | '?' | '…' | '。' | '！' | '？' | '；' | ';');
            if is_end {
                // Absorb closing quotes/brackets and following spaces.
                while i < chars.len() && matches!(chars[i], '"' | '\'' | '”' | '’' | ')' | ']' | '»' | ' ') {
                    cur.push(chars[i]);
                    i += 1;
                }
                let t = cur.trim().to_string();
                if !t.is_empty() {
                    out.push(t);
                }
                cur.clear();
            }
        }
        let t = cur.trim().to_string();
        if !t.is_empty() {
            out.push(t);
        }
    }
    let mut bounded: Vec<String> = Vec::new();
    for s in out {
        if s.chars().count() > 500 {
            bounded.extend(split_chunks(&s, 500));
        } else {
            bounded.push(s);
        }
    }
    bounded
}

/// 120 ms of silence at 24 kHz between sentences.
const TTS_GAP_SAMPLES: usize = 2_880;

fn ms_of_samples(n: usize) -> u64 {
    (n as u64 * 1000) / TTS_RATE as u64
}

/// Live-session TTS: synthesize sentence by sentence, append each to the one growing session WAV and
/// emit a job update with the new cue as soon as it is ready (Swift queues playback per cue).
fn speak_live_session(state: &Arc<AppState>, job_id: &str, text: &str, tgt: &str, voice: &str, sid: &str) {
    let speaker = state.job(job_id).and_then(|j| j.speaker);
    let settings = state.settings_snapshot();
    let (live_voice, say_index) = resolve_live_voice(voice, speaker, tgt, &settings);
    let t_tts = Instant::now();
    crate::latency::log(
        "tts.start",
        &format!("job={job_id} sid={sid} speaker={:?} chars={} voice={} say_idx={}", speaker, text.chars().count(), live_voice, say_index),
    );
    let wav_path = state.paths.audio_dir().join(format!("session-{sid}-tts.wav"));
    let wav_path_s = wav_path.display().to_string();
    let sentences = split_sentences(text);
    let mut cues: Vec<Cue> = Vec::new();
    let mut engine: &'static str = "viettiny";
    let mut voice_name = String::new();
    let mut job_samples: usize = 0;
    let mut last_total_ms: u64 = 0;
    for (sent_index, sentence) in sentences.into_iter().enumerate() {
        let t_sent = Instant::now();
        let synth = synthesize_blocking(state, &sentence, tgt, &live_voice, say_index).or_else(|e| {
            if live_voice != voice || say_index > 0 {
                synthesize_blocking(state, &sentence, tgt, voice, 0).map_err(|_| e)
            } else {
                Err(e)
            }
        });
        let (pcm, eng, vn) = match synth {
            Ok(v) => v,
            Err(e) => {
                crate::latency::log("tts.error", &format!("job={job_id} sid={sid} ms={} error={}", t_tts.elapsed().as_millis(), e.replace(' ', "_")));
                state.modify_job(job_id, |j| {
                    j.tts = TtsView::error(e);
                    j.audio_path = None;
                    j.tts_cues.clear();
                });
                return;
            }
        };
        crate::latency::log(
            "tts.sentence",
            &format!(
                "job={job_id} sid={sid} index={sent_index} synth_ms={} audio_ms={} voice={}",
                t_sent.elapsed().as_millis(),
                ms_of_samples(pcm.len()),
                vn.replace(' ', "_")
            ),
        );
        if cues.is_empty() {
            engine = eng;
            voice_name = vn;
        } else {
            job_samples += TTS_GAP_SAMPLES;
        }
        let (offset_ms, total_ms, write_res) = {
            let mut guard = state.session_pcm.lock().unwrap();
            let buf = guard.entry(sid.to_string()).or_default();
            if !buf.is_empty() {
                buf.extend(std::iter::repeat(0.0f32).take(TTS_GAP_SAMPLES));
            }
            let offset_ms = ms_of_samples(buf.len());
            buf.extend_from_slice(&pcm);
            let total_ms = ms_of_samples(buf.len());
            let write_res = write_wav(&wav_path, buf.as_slice(), TTS_RATE);
            (offset_ms, total_ms, write_res)
        };
        if let Err(e) = write_res {
            state.modify_job(job_id, |j| {
                j.tts = TtsView::error(err_str(e));
                j.audio_path = None;
                j.tts_cues.clear();
            });
            return;
        }
        job_samples += pcm.len();
        last_total_ms = total_ms;
        cues.push(Cue {
            speaker: None,
            start_ms: offset_ms,
            end_ms: total_ms.max(offset_ms + 1),
            text: sentence,
        });
        let job_cues = cues.clone();
        let duration_ms = ms_of_samples(job_samples);
        let wav_display = wav_path_s.clone();
        state.modify_job(job_id, |j| {
            j.tts = TtsView {
                status: StepStatus::Running,
                engine: Some(engine.to_string()),
                voice: Some(voice_name.clone()),
                duration_ms,
                error: None,
            };
            j.audio_path = None;
            j.tts_cues = job_cues;
            j.session_audio_path = Some(wav_display);
            j.session_audio_ms = Some(total_ms);
        });
    }
    if cues.is_empty() {
        state.modify_job(job_id, |j| {
            j.tts = TtsView::error("TTS không tạo ra âm thanh (văn bản có thể không đọc được)");
            j.audio_path = None;
            j.tts_cues.clear();
        });
        return;
    }
    let duration_ms = ms_of_samples(job_samples);
    crate::latency::log(
        "tts.ready",
        &format!(
            "job={job_id} sid={sid} speaker={:?} ms={} audio_ms={} cues={} voice={}",
            speaker,
            t_tts.elapsed().as_millis(),
            duration_ms,
            cues.len(),
            voice_name.replace(' ', "_")
        ),
    );
    state.modify_job(job_id, |j| {
        j.tts = TtsView {
            status: StepStatus::Done,
            engine: Some(engine.to_string()),
            voice: Some(voice_name),
            duration_ms,
            error: None,
        };
        j.audio_path = None;
        j.tts_cues = cues;
        j.session_audio_path = Some(wav_path_s);
        j.session_audio_ms = Some(last_total_ms);
    });
}

/// Synthesize `job.mt.text` with the target language's voice and store the WAV. Blocks the calling thread.
/// Text is spoken sentence by sentence so the output has timed cues (for SRT export); a live session
/// appends every sentence to ONE stitched session WAV. `force_play` (step-3 input): synthesize even when
/// TTS or auto-speak is disabled in settings.
pub fn speak_job(state: &Arc<AppState>, job_id: &str, force_play: bool) {
    let Some(job) = state.job(job_id) else { return };
    let text = job.mt.text.trim().to_string();
    let settings = state.settings_snapshot();
    if text.is_empty() || (!settings.tts_enabled && !force_play) {
        state.modify_job(job_id, |j| {
            j.tts = TtsView::skipped();
        });
        return;
    }
    state.modify_job(job_id, |j| {
        j.tts = TtsView::running();
        j.audio_path = None;
        j.tts_cues.clear();
    });
    let tgt = job.tgt_lang.clone();
    let voice = if job.voice.is_empty() { settings.voice.clone() } else { job.voice.clone() };
    let session_id = job.session_id.clone();

    // Live sessions stream each synthesized sentence into the growing session WAV immediately,
    // so Swift can start playing the first sentence while later sentences are still synthesized.
    if let Some(sid) = session_id {
        speak_live_session(state, job_id, &text, &tgt, &voice, &sid);
        return;
    }

    // 1) Synthesize sentence by sentence → one PCM buffer + cues relative to its start.
    let mut combined: Vec<f32> = Vec::new();
    let mut cues: Vec<Cue> = Vec::new();
    let mut engine: &'static str = "viettiny";
    let mut voice_name = String::new();
    for sentence in split_sentences(&text) {
        let (pcm, eng, vn) = match synthesize_blocking(state, &sentence, &tgt, &voice, 0) {
            Ok(v) => v,
            Err(e) => {
                state.modify_job(job_id, |j| {
                    j.tts = TtsView::error(e);
                    j.audio_path = None;
                    j.tts_cues.clear();
                });
                return;
            }
        };
        if combined.is_empty() {
            engine = eng;
            voice_name = vn;
        } else {
            combined.extend(std::iter::repeat(0.0f32).take(TTS_GAP_SAMPLES));
        }
        let start_ms = ms_of_samples(combined.len());
        combined.extend_from_slice(&pcm);
        let end_ms = ms_of_samples(combined.len()).max(start_ms + 1);
        cues.push(Cue { speaker: None, start_ms, end_ms, text: sentence });
    }
    if combined.is_empty() {
        state.modify_job(job_id, |j| {
            j.tts = TtsView::error("TTS không tạo ra âm thanh (văn bản có thể không đọc được)");
            j.audio_path = None;
            j.tts_cues.clear();
        });
        return;
    }
    let duration_ms = ms_of_samples(combined.len());

    // 2b) Standalone job (file / typed text) → its own WAV.
    let wav = state.paths.audio_dir().join(format!("{job_id}.wav"));
    match write_wav(&wav, &combined, TTS_RATE) {
        Ok(()) => {
            state.modify_job(job_id, |j| {
                j.tts = TtsView {
                    status: StepStatus::Done,
                    engine: Some(engine.to_string()),
                    voice: Some(voice_name),
                    duration_ms,
                    error: None,
                };
                j.audio_path = Some(wav.display().to_string());
                j.tts_cues = cues;
            });
        }
        Err(e) => {
            state.modify_job(job_id, |j| {
                j.tts = TtsView::error(err_str(e));
                j.audio_path = None;
                j.tts_cues.clear();
            });
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Entry points (one per input step)
// ---------------------------------------------------------------------------------------------

fn make_job(state: &AppState, settings: &Settings, input_step: u8, source: &str, source_label: &str) -> Job {
    Job {
        id: state.next_id(),
        created_at: now_ms(),
        input_step,
        source: source.to_string(),
        source_label: source_label.to_string(),
        src_lang: settings.source_lang.clone(),
        detected_lang: None,
        tgt_lang: settings.target_lang.clone(),
        voice: settings.voice.clone(),
        asr: StepView::skipped(),
        mt: StepView::skipped(),
        tts: TtsView::skipped(),
        live: false,
        audio_path: None,
        session_id: None,
        source_cues: Vec::new(),
        tts_cues: Vec::new(),
        original_audio_path: None,
        session_audio_path: None,
        session_audio_ms: None,
        finalized: false,
        speaker: None,
    }
}

/// Step 1 input: an audio file on disk. Creates a job, then transcribes → translates → speaks in the background.
pub fn transcribe_file(state: &Arc<AppState>, path: String) -> Result<String, String> {
    let p = PathBuf::from(&path);
    if !p.is_file() {
        return Err(format!("Không tìm thấy tệp: {path}"));
    }
    let settings = state.settings_snapshot();
    if settings.source_lang == "auto" {
        return transcribe_file_auto(state, p, settings);
    }
    let src = find_lang(&settings.source_lang).ok_or_else(|| "ngôn ngữ nguồn không hợp lệ".to_string())?;
    let pack = src
        .asr_pack
        .ok_or_else(|| format!("TinyASR không có gói nhận dạng cho {} — hãy chọn ngôn ngữ khác hoặc nhập bằng văn bản.", src.native))?;
    if !state.paths.asr_pack_installed(pack) {
        return Err(format!("Chưa có gói nhận dạng TinyASR cho {} (pack {pack}). Hãy tải trong mục Models.", src.native));
    }
    let label = p.file_name().and_then(|s| s.to_str()).unwrap_or("audio").to_string();
    let mut job = make_job(state, &settings, 1, "file", &label);
    job.asr = StepView::running();
    job.mt = StepView::pending();
    job.tts = TtsView::pending();
    // The original audio is the file the user picked.
    job.original_audio_path = Some(p.display().to_string());
    let id = job.id.clone();
    state.insert_job(job);

    let state2 = state.clone();
    let id2 = id.clone();
    let src_code = src.code.to_string();
    let pack_owned = pack.to_string();
    spawn_named("bamboo-transcribe", move || {
        let pcm = match load_pcm16k(&p) {
            Ok(v) => v,
            Err(e) => {
                fail_asr(&state2, &id2, err_str(e));
                return;
            }
        };
        if pcm.is_empty() {
            fail_asr(&state2, &id2, "Tệp âm thanh rỗng hoặc không giải mã được".into());
            return;
        }
        let asr = state2.asr.clone();
        let blocks = asr.transcribe(&pack_owned, &src_code, &pcm, |seg| {
            state2.modify_job(&id2, |j| {
                if !j.asr.text.is_empty() {
                    j.asr.text.push(' ');
                }
                j.asr.text.push_str(&seg.text);
            });
        });
        match blocks {
            Ok(blocks) => {
                // ASR blocks carry their time ranges → source-language SRT cues.
                let cues: Vec<Cue> = blocks
                    .iter()
                    .map(|b| {
                        let s = b.start.max(0.0) as f64;
                        let e = (b.end.max(b.start) as f64).max(s + 0.4);
                        Cue { speaker: None, start_ms: (s * 1000.0).round() as u64, end_ms: (e * 1000.0).round() as u64, text: b.text.clone() }
                    })
                    .collect();
                let empty = state2.job(&id2).map(|j| j.asr.text.trim().is_empty()).unwrap_or(true);
                if empty {
                    state2.modify_job(&id2, |j| {
                        j.asr.status = StepStatus::Done;
                        j.asr.error = Some("Không nhận dạng được giọng nói trong tệp".into());
                        j.mt = StepView::skipped();
                        j.tts = TtsView::skipped();
                    });
                    return;
                }
                state2.modify_job(&id2, |j| {
                    j.asr.status = StepStatus::Done;
                    j.asr.error = None;
                    j.mt = StepView::pending();
                    j.source_cues = cues;
                });
                translate_job(&state2, &id2);
            }
            Err(e) => fail_asr(&state2, &id2, err_str(e)),
        }
    });
    Ok(id)
}

/// Audio file with automatic language detection per speech utterance (mixed-language files supported).
fn transcribe_file_auto(state: &Arc<AppState>, p: PathBuf, settings: Settings) -> Result<String, String> {
    if !state.paths.vad_gz().is_file() {
        return Err("Chưa có Silero VAD (silero_vad.onnx.gz). Hãy tải trong mục Models.".into());
    }
    if !state.paths.lid_gz().is_file() {
        return Err("Chưa có TinyLID (nhận diện ngôn ngữ nói). Hãy tải trong mục Models.".into());
    }
    if state.asr.candidates().is_empty() {
        return Err("Chưa có gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch. Hãy tải trong mục Models.".into());
    }
    let label = p.file_name().and_then(|s| s.to_str()).unwrap_or("audio").to_string();
    let mut job = make_job(state, &settings, 1, "file", &label);
    job.asr = StepView::running();
    job.mt = StepView::pending();
    job.tts = TtsView::pending();
    job.original_audio_path = Some(p.display().to_string());
    let id = job.id.clone();
    state.insert_job(job);

    let state2 = state.clone();
    let id2 = id.clone();
    spawn_named("bamboo-transcribe-auto", move || {
        let pcm = match load_pcm16k(&p) {
            Ok(v) => v,
            Err(e) => {
                fail_asr(&state2, &id2, err_str(e));
                return;
            }
        };
        if pcm.is_empty() {
            fail_asr(&state2, &id2, "Tệp âm thanh rỗng hoặc không giải mã được".into());
            return;
        }
        let asr = state2.asr.clone();
        let mut full = String::new();
        let mut prev_lang = String::new();
        let mut cues: Vec<Cue> = Vec::new();
        let mut langs: Vec<String> = Vec::new();
        let res = {
            let mut on_block = |b: &bamboo_core::asr::AutoSegment| {
                let text = b.text.trim();
                if text.is_empty() {
                    return;
                }
                if !full.is_empty() {
                    full.push(if b.lang != prev_lang { '\n' } else { ' ' });
                }
                full.push_str(text);
                prev_lang = b.lang.clone();
                if !langs.contains(&b.lang) {
                    langs.push(b.lang.clone());
                }
                let s = b.start.max(0.0) as f64;
                let e = (b.end.max(b.start) as f64).max(s + 0.4);
                cues.push(Cue { speaker: None, start_ms: (s * 1000.0).round() as u64, end_ms: (e * 1000.0).round() as u64, text: b.text.clone() });
                let text_now = full.clone();
                state2.modify_job(&id2, |j| j.asr.text = text_now);
            };
            asr.transcribe_auto(&pcm, &mut on_block)
        };
        match res {
            Ok(blocks) => {
                if blocks.is_empty() || full.trim().is_empty() {
                    state2.modify_job(&id2, |j| {
                        j.asr.status = StepStatus::Done;
                        j.asr.error = Some("Không nhận dạng được giọng nói trong tệp".into());
                        j.mt = StepView::skipped();
                        j.tts = TtsView::skipped();
                    });
                    return;
                }
                let detected = if langs.len() == 1 { Some(langs[0].clone()) } else { None };
                state2.modify_job(&id2, |j| {
                    j.asr.status = StepStatus::Done;
                    j.asr.error = None;
                    j.asr.text = full.trim().to_string();
                    j.mt = StepView::pending();
                    j.source_cues = cues;
                    j.detected_lang = detected;
                });
                translate_job(&state2, &id2);
            }
            Err(e) => fail_asr(&state2, &id2, err_str(e)),
        }
    });
    Ok(id)
}

fn fail_asr(state: &AppState, id: &str, msg: String) {
    state.modify_job(id, |j| {
        j.asr.status = StepStatus::Error;
        j.asr.error = Some(msg);
        j.mt = StepView::skipped();
        j.tts = TtsView::skipped();
    });
}

/// Step 2 input: source-language text typed by the user. Step 1 output shows the typed text.
pub fn run_text_source(state: &Arc<AppState>, text: String) -> Result<String, String> {
    let text = text.trim().to_string();
    if text.is_empty() {
        return Err("Văn bản trống".into());
    }
    let settings = state.settings_snapshot();
    let mut job = make_job(state, &settings, 2, "text", "Văn bản nguồn");
    job.asr = StepView::input(text);
    job.mt = StepView::pending();
    job.tts = TtsView::pending();
    let id = job.id.clone();
    state.insert_job(job);
    let state2 = state.clone();
    let id2 = id.clone();
    spawn_named("bamboo-translate", move || translate_job(&state2, &id2));
    Ok(id)
}

/// Step 3 input: target-language text typed by the user, spoken directly (skips STT and MT).
pub fn run_text_target(state: &Arc<AppState>, text: String) -> Result<String, String> {
    let text = text.trim().to_string();
    if text.is_empty() {
        return Err("Văn bản trống".into());
    }
    let settings = state.settings_snapshot();
    let mut job = make_job(state, &settings, 3, "text", "Văn bản đích");
    job.mt = StepView::input(text);
    job.tts = TtsView::pending();
    let id = job.id.clone();
    state.insert_job(job);
    let state2 = state.clone();
    let id2 = id.clone();
    spawn_named("bamboo-speak", move || speak_job(&state2, &id2, true));
    Ok(id)
}

// ---------------------------------------------------------------------------------------------
// Full-session finalize pass (runs after a live session stops)
// ---------------------------------------------------------------------------------------------

#[derive(Clone, Serialize)]
struct SessionFinalizeEvent {
    session_id: String,
    /// "started" | "done" | "error" | "skipped"
    state: &'static str,
    error: Option<String>,
}

fn emit_finalize(state: &AppState, session_id: &str, status: &'static str, error: Option<String>) {
    state.sink.emit(
        "session-finalize",
        &SessionFinalizeEvent { session_id: session_id.to_string(), state: status, error },
    );
}

/// Spawn the full-audio finalize pass for a stopped live session. Non-blocking.
pub fn spawn_finalize_session(state: Arc<AppState>, session_id: String, target_turn: u64) {
    spawn_named("bamboo-finalize", move || {
        finalize_live_session(state, &session_id, target_turn);
    });
}

/// Wait until all live sentence jobs committed before `target_turn` have finished translating/speaking.
fn wait_live_turn(state: &AppState, target_turn: u64, cancel: &AtomicBool, deadline: Instant) -> bool {
    let mut turn = state.live_turn.lock().unwrap();
    while *turn < target_turn {
        if cancel.load(Ordering::Relaxed) || Instant::now() >= deadline {
            return false;
        }
        let (guard, _) = state
            .live_turn_cv
            .wait_timeout(turn, Duration::from_millis(100))
            .unwrap();
        turn = guard;
    }
    !cancel.load(Ordering::Relaxed)
}

/// Full-context transcription of the session recording (fixed language or VAD + per-utterance LID).
fn final_transcribe(state: &Arc<AppState>, first: &Job, pcm: &[f32]) -> Result<(String, Vec<Cue>, Option<String>), String> {
    let mut full = String::new();
    let mut cues: Vec<Cue> = Vec::new();
    if first.src_lang == "auto" {
        if !state.paths.vad_gz().is_file() {
            return Err("Chưa có Silero VAD (silero_vad.onnx.gz). Hãy tải trong mục Models.".into());
        }
        if !state.paths.lid_gz().is_file() {
            return Err("Chưa có TinyLID (nhận diện ngôn ngữ nói). Hãy tải trong mục Models.".into());
        }
        if state.asr.candidates().is_empty() {
            return Err("Chưa có gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch. Hãy tải trong mục Models.".into());
        }
        let segments = state.asr.transcribe_auto(pcm, |_| {}).map_err(err_str)?;
        let mut langs: Vec<String> = Vec::new();
        let mut prev_lang = String::new();
        for seg in segments {
            let text = seg.text.trim();
            if text.is_empty() {
                continue;
            }
            if !full.is_empty() {
                full.push(if seg.lang != prev_lang { '\n' } else { ' ' });
            }
            full.push_str(text);
            prev_lang = seg.lang.clone();
            if !langs.contains(&seg.lang) {
                langs.push(seg.lang.clone());
            }
            let s = (seg.start.max(0.0) as f64 * 1000.0).round() as u64;
            let mut e = (seg.end.max(seg.start) as f64 * 1000.0).round() as u64;
            if e <= s {
                e = s + 400;
            }
            cues.push(Cue { speaker: None, start_ms: s, end_ms: e, text: seg.text.clone() });
        }
        let detected = if langs.len() == 1 { Some(langs[0].clone()) } else { None };
        Ok((full.trim().to_string(), cues, detected))
    } else {
        let src = find_lang(&first.src_lang).ok_or_else(|| "ngôn ngữ nguồn không hợp lệ".to_string())?;
        let pack = src.asr_pack.ok_or_else(|| {
            format!("TinyASR không có gói nhận dạng cho {} — hãy chọn ngôn ngữ khác hoặc nhập bằng văn bản.", src.native)
        })?;
        if !state.paths.asr_pack_installed(pack) {
            return Err(format!("Chưa có gói nhận dạng TinyASR cho {} (pack {pack}). Hãy tải trong mục Models.", src.native));
        }
        let blocks = state.asr.transcribe(pack, &first.src_lang, pcm, |_| {}).map_err(err_str)?;
        for b in blocks {
            let text = b.text.trim();
            if text.is_empty() {
                continue;
            }
            if !full.is_empty() {
                full.push(' ');
            }
            full.push_str(text);
            let s = (b.start.max(0.0) as f64 * 1000.0).round() as u64;
            let mut e = (b.end.max(b.start) as f64 * 1000.0).round() as u64;
            if e <= s {
                e = s + 400;
            }
            cues.push(Cue { speaker: None, start_ms: s, end_ms: e, text: b.text.clone() });
        }
        Ok((full.trim().to_string(), cues, None))
    }
}

/// Translate the full final transcript once (chunked ≤900 chars with paragraph/sentence boundaries).
fn final_translate(
    state: &Arc<AppState>,
    text: &str,
    tgt_code: &str,
    cancel: &AtomicBool,
) -> Result<String, String> {
    let tgt = find_lang(tgt_code).ok_or_else(|| format!("Ngôn ngữ đích không hợp lệ: {tgt_code}"))?;
    let model_path = mt_model_path(state)?;
    let settings = state.settings_snapshot();
    let mut params = MtParams::default();
    params.temperature = settings.mt_temperature;
    params.max_tokens = settings.max_new_tokens;
    let _guard = FinalWaitGuard::new(state);
    let mut slot = state.mt.lock().unwrap();
    let engine = ensure_mt_loaded(&mut slot, &model_path)?;
    let out = translate_long(&engine, text, tgt.en, params, cancel, &mut |_| {}).map_err(err_str)?;
    drop(slot);
    Ok(out.trim().to_string())
}

#[derive(Serialize)]
struct DiarizeCueReq {
    start_ms: u64,
    end_ms: u64,
}

#[derive(Deserialize)]
struct DiarizeResp {
    speakers: Vec<u32>,
}

extern "C" {
    fn free(ptr: *mut std::ffi::c_void);
}

/// Ask the Swift/CoreML host to label each final source sentence with a 1-based speaker id.
/// Returns None (no labels, single default voice) when no host model is available or it fails.
fn host_diarize(state: &AppState, wav: &Path, cues: &[Cue]) -> Option<Vec<u32>> {
    let hook = (*state.diarizer.lock().unwrap())?;
    if cues.is_empty() {
        return None;
    }
    let path_c = std::ffi::CString::new(wav.to_string_lossy().as_bytes()).ok()?;
    let req: Vec<DiarizeCueReq> = cues
        .iter()
        .map(|c| DiarizeCueReq { start_ms: c.start_ms, end_ms: c.end_ms })
        .collect();
    let json = serde_json::to_string(&req).ok()?;
    let cues_c = std::ffi::CString::new(json).ok()?;
    let out = (hook.callback)(path_c.as_ptr(), cues_c.as_ptr(), hook.userdata as *mut std::ffi::c_void);
    if out.is_null() {
        return None;
    }
    let text = unsafe { std::ffi::CStr::from_ptr(out) }.to_string_lossy().into_owned();
    unsafe { free(out as *mut std::ffi::c_void) };
    let resp: DiarizeResp = serde_json::from_str(&text).ok()?;
    if resp.speakers.len() != cues.len() || resp.speakers.iter().any(|&s| s == 0) {
        return None;
    }
    Some(resp.speakers)
}

/// Extract the PCM window used to assign a live sentence to Speaker 1/2.
/// `pcm` is 16 kHz mono starting at `pcm_base_ms` on the session timeline.
pub fn live_speaker_slice(
    state: &AppState,
    session_id: &str,
    pcm: &[f32],
    pcm_base_ms: u64,
    start_ms: u64,
    end_ms: u64,
) -> Option<Vec<f32>> {
    if session_id.is_empty() || pcm.is_empty() || state.live_diarizer.lock().unwrap().is_none() {
        return None;
    }
    let len = pcm.len();
    let sr = 16_000i64;
    let base = pcm_base_ms as i64;
    let rel = |ms: u64| -> i64 { ((ms as i64 - base) * sr / 1000).max(0) };
    let pad = 1_280usize; // 80 ms of context on each side
    let mut s = (rel(start_ms) as usize).min(len).saturating_sub(pad);
    let mut e = (rel(end_ms) as usize).saturating_add(pad).min(len);
    if e <= s {
        return None;
    }
    // Very short fragments: widen symmetrically around the sentence instead of using the whole buffer.
    if e - s < 1_600 {
        let center = (s + e) / 2;
        s = center.saturating_sub(1_600).min(len.saturating_sub(1_600));
        e = (s + 3_200).min(len);
        if e <= s {
            return None;
        }
    }
    Some(pcm[s..e].to_vec())
}

/// Ordered worker: runs the host CoreML online diarizer for committed sentences without blocking
/// audio recognition or MT, keeping speaker-cluster order identical to sentence order.
fn live_diarize_worker(state: Arc<AppState>, rx: std::sync::mpsc::Receiver<LiveDiarizeRequest>) {
    while let Ok((job_id, session_id, pcm)) = rx.recv() {
        let hook = *state.live_diarizer.lock().unwrap();
        let t_diar = Instant::now();
        let mut spk = 0i32;
        if let Some(hook) = hook {
            if let Ok(sid) = std::ffi::CString::new(session_id.as_str()) {
                spk = (hook.callback)(sid.as_ptr(), pcm.as_ptr(), pcm.len(), hook.userdata as *mut std::ffi::c_void);
            }
        }
        let speaker = if spk > 0 { Some(spk as u32) } else { None };
        crate::latency::log(
            "live.speaker",
            &format!(
                "sid={session_id} job={job_id} speaker={spk} samples={} ms={}",
                pcm.len(),
                t_diar.elapsed().as_millis()
            ),
        );
        state.modify_job(&job_id, |job| {
            job.speaker = speaker;
            for cue in job.source_cues.iter_mut() {
                cue.speaker = speaker;
            }
        });
        if let Some(slot) = state.live_speaker_slots.lock().unwrap().get(&job_id).cloned() {
            let mut inner = slot.state.lock().unwrap();
            inner.done = true;
            inner.speaker = speaker;
            slot.cv.notify_all();
        }
    }
}

fn ensure_live_diarize_worker(state: &Arc<AppState>) -> Option<std::sync::mpsc::Sender<LiveDiarizeRequest>> {
    let mut guard = state.live_diarize_tx.lock().unwrap();
    if let Some(tx) = guard.as_ref() {
        return Some(tx.clone());
    }
    if state.live_diarizer.lock().unwrap().is_none() {
        return None;
    }
    let (tx, rx) = std::sync::mpsc::channel::<LiveDiarizeRequest>();
    let st = state.clone();
    spawn_named("bamboo-diarize-live", move || live_diarize_worker(st, rx));
    *guard = Some(tx.clone());
    Some(tx)
}

/// Wait for a live sentence's speaker label (or `timeout`) before speaking; drops its completion slot.
fn wait_live_speaker(state: &AppState, job_id: &str, timeout: Duration) {
    let slot = state.live_speaker_slots.lock().unwrap().remove(job_id);
    let Some(slot) = slot else { return };
    let inner = slot.state.lock().unwrap();
    if inner.done {
        return;
    }
    let _ = slot.cv.wait_timeout(inner, timeout).unwrap();
}

/// Voice id and (for macOS say) voice index for a live sentence based on its online speaker id.
fn resolve_live_voice(base_voice: &str, speaker: Option<u32>, tgt_lang: &str, settings: &Settings) -> (String, usize) {
    let is_viettiny = find_lang(tgt_lang).map(|l| l.tts == TtsBackend::VietTiny).unwrap_or(false);
    if is_viettiny {
        if settings.tts_multi_voice && speaker.unwrap_or(1) >= 2 {
            return (resolved_speaker_voice(base_voice, speaker, true, settings), 0);
        }
        return (base_voice.to_string(), 0);
    }
    let idx = if settings.tts_multi_voice {
        speaker.unwrap_or(1).saturating_sub(1) as usize
    } else {
        0
    };
    (base_voice.to_string(), idx)
}

struct FinalGroup {
    source_cues: Vec<Cue>,
    mt_text: String,
    speaker: Option<u32>,
    tts_cue: Option<Cue>,
    tts_duration_ms: u64,
    tts_voice: Option<String>,
}

/// Resolve the explicit VietTiny voice for a speaker in a finalized session.
/// `multi` is false for single-speaker sessions or when per-speaker voices are disabled.
fn resolved_speaker_voice(base: &str, speaker: Option<u32>, multi: bool, settings: &Settings) -> String {
    if !multi {
        return base.to_string();
    }
    match speaker.unwrap_or(1) {
        1 => base.to_string(),
        2 => {
            if viet_voice(&settings.speaker_2_voice).is_some() {
                settings.speaker_2_voice.clone()
            } else {
                speaker_voice(base, 1).to_string()
            }
        }
        n => speaker_voice(base, n.saturating_sub(1) as usize).to_string(),
    }
}

/// Normalize positive weights into contiguous [0,1] windows.
fn normalized_windows(weights: &[u64]) -> Vec<(f64, f64)> {
    let clean: Vec<u64> = weights.iter().map(|&w| w.max(1)).collect();
    let total: u64 = clean.iter().sum::<u64>().max(1) as u64;
    let mut acc: u64 = 0;
    clean
        .iter()
        .map(|&w| {
            let start = acc as f64 / total as f64;
            acc += w;
            let end = acc as f64 / total as f64;
            (start, end)
        })
        .collect()
}

fn group_speaker(cues: &[Cue]) -> Option<u32> {
    cues.iter()
        .filter(|c| c.speaker.is_some())
        .max_by_key(|c| c.end_ms.saturating_sub(c.start_ms))
        .and_then(|c| c.speaker)
}

/// Pair finalized source sentences with translated sentences; if counts differ, align by relative
/// timing (source duration / text length) and merge sentences on the shorter side.
fn build_final_groups(source_cues: Vec<Cue>, translated: Vec<String>) -> Vec<FinalGroup> {
    let src: Vec<Cue> = source_cues.into_iter().filter(|c| !c.text.trim().is_empty()).collect();
    let tr: Vec<String> = translated
        .into_iter()
        .map(|s| s.trim().to_string())
        .filter(|s| !s.is_empty())
        .collect();
    let (m, n) = (src.len(), tr.len());
    if m == 0 || n == 0 {
        return Vec::new();
    }
    let make = |cues: Vec<Cue>, text: String| FinalGroup {
        speaker: group_speaker(&cues),
        source_cues: cues,
        mt_text: text,
        tts_cue: None,
        tts_duration_ms: 0,
        tts_voice: None,
    };
    let mut out: Vec<FinalGroup> = Vec::new();
    if m == n {
        for i in 0..m {
            out.push(make(vec![src[i].clone()], tr[i].clone()));
        }
        return out;
    }

    // Align mismatched sentence counts by relative timing (source duration, translation length).
    let src_w: Vec<u64> = src
        .iter()
        .map(|c| c.end_ms.saturating_sub(c.start_ms).max(c.text.chars().count() as u64))
        .collect();
    let tr_w: Vec<u64> = tr.iter().map(|text| (text.chars().count() as u64).max(1)).collect();
    let sw = normalized_windows(&src_w);
    let tw = normalized_windows(&tr_w);
    let mut assigned: Vec<Vec<usize>> = vec![Vec::new(); m];
    for (j, &(ts, te)) in tw.iter().enumerate() {
        let tc = (ts + te) / 2.0;
        let mut best_i = 0usize;
        let mut best_overlap = -1.0f64;
        let mut best_dist = f64::MAX;
        for (i, &(ss, se)) in sw.iter().enumerate() {
            let overlap = (te.min(se) - ts.max(ss)).max(0.0);
            let sc = (ss + se) / 2.0;
            let dist = (tc - sc).abs();
            if overlap > best_overlap + 1e-9 || ((overlap - best_overlap).abs() <= 1e-9 && dist < best_dist) {
                best_overlap = overlap;
                best_dist = dist;
                best_i = i;
            }
        }
        assigned[best_i].push(j);
    }
    // Merge source cues that got no translated sentence into a neighbour so no text is lost.
    let mut groups: Vec<(Vec<Cue>, Vec<usize>)> = Vec::new();
    let mut orphan: Vec<Cue> = Vec::new();
    for i in 0..m {
        if assigned[i].is_empty() {
            if let Some(last) = groups.last_mut() {
                last.0.push(src[i].clone());
            } else {
                orphan.push(src[i].clone());
            }
        } else {
            let mut sc = std::mem::take(&mut orphan);
            sc.push(src[i].clone());
            groups.push((sc, std::mem::take(&mut assigned[i])));
        }
    }
    if groups.is_empty() {
        groups.push((src.clone(), (0..n).collect()));
    } else if !orphan.is_empty() {
        groups[0].0.splice(0..0, orphan);
    }
    for (sc, mut tr_idx) in groups {
        tr_idx.sort_unstable();
        let text = tr_idx.iter().map(|&j| tr[j].as_str()).collect::<Vec<_>>().join(" ");
        out.push(make(sc, text));
    }
    out
}

fn finalize_live_session(state: Arc<AppState>, session_id: &str, target_turn: u64) {
    if !state.has_session(session_id) {
        return;
    }
    let cancel = Arc::new(AtomicBool::new(false));
    let cancel_key = format!("finalize:{session_id}");
    state.cancels.lock().unwrap().insert(cancel_key.clone(), cancel.clone());
    emit_finalize(&state, session_id, "started", None);
    let t_fin = Instant::now();
    crate::latency::log("finalize.start", &format!("sid={session_id} turn={target_turn}"));

    let outcome: Result<Option<Vec<Job>>, String> = (|| {
        let deadline = Instant::now() + Duration::from_secs(180);
        if !wait_live_turn(&state, target_turn, &cancel, deadline) {
            if cancel.load(Ordering::Relaxed) || !state.has_session(session_id) {
                return Ok(None);
            }
            return Err("Phiên nghe chưa xử lý xong — hãy thử lại sau.".into());
        }
        if cancel.load(Ordering::Relaxed) || !state.has_session(session_id) {
            return Ok(None);
        }
        let first = {
            let jobs = state.jobs.lock().unwrap();
            let mut session_jobs: Vec<Job> = jobs
                .values()
                .filter(|j| j.session_id.as_deref() == Some(session_id))
                .cloned()
                .collect();
            session_jobs.sort_by_key(|j| j.created_at);
            session_jobs.into_iter().next()
        };
        let Some(first) = first else { return Ok(None) };

        let src_path = state.paths.audio_dir().join(format!("session-{session_id}-src.wav"));
        if !src_path.is_file() {
            return Err("Không có bản ghi gốc cho phiên này".into());
        }
        let pcm = load_pcm16k(&src_path).map_err(err_str)?;
        if pcm.is_empty() {
            return Err("Tệp âm thanh rỗng hoặc không giải mã được".into());
        }

        let t_asr = Instant::now();
        let (source_text, mut source_cues, detected) = final_transcribe(&state, &first, &pcm)?;
        crate::latency::log(
            "finalize.asr",
            &format!("sid={session_id} ms={} cues={}", t_asr.elapsed().as_millis(), source_cues.len()),
        );
        if source_text.trim().is_empty() {
            return Err("Không nhận dạng được giọng nói trong tệp".into());
        }
        if cancel.load(Ordering::Relaxed) || !state.has_session(session_id) {
            return Ok(None);
        }

        // Speaker diarization over the full recording (CoreML host callback; optional).
        let t_diar = Instant::now();
        let diarized = host_diarize(&state, &src_path, &source_cues);
        crate::latency::log(
            "finalize.diarize",
            &format!("sid={session_id} ms={} ok={}", t_diar.elapsed().as_millis(), diarized.is_some()),
        );
        if let Some(speakers) = diarized {
            for (i, cue) in source_cues.iter_mut().enumerate() {
                cue.speaker = speakers.get(i).copied();
            }
        }
        if cancel.load(Ordering::Relaxed) || !state.has_session(session_id) {
            return Ok(None);
        }

        let t_mt = Instant::now();
        let translation = final_translate(&state, &source_text, &first.tgt_lang, &cancel)?;
        crate::latency::log(
            "finalize.mt",
            &format!("sid={session_id} ms={} chars={}", t_mt.elapsed().as_millis(), translation.chars().count()),
        );
        if translation.trim().is_empty() {
            return Err("Model không trả về bản dịch".into());
        }
        if cancel.load(Ordering::Relaxed) || !state.has_session(session_id) {
            return Ok(None);
        }

        // Re-split with the full context: translated sentences are the final sentence boundaries.
        let translated_sentences = split_sentences(&translation);
        if translated_sentences.is_empty() {
            return Err("Model không trả về bản dịch".into());
        }

        let mut groups = build_final_groups(source_cues, translated_sentences);
        if groups.is_empty() {
            return Err("Không nhận dạng được giọng nói trong tệp".into());
        }

        let settings = state.settings_snapshot();
        let base_voice = if first.voice.is_empty() { settings.voice.clone() } else { first.voice.clone() };
        let distinct: std::collections::BTreeSet<u32> = groups.iter().filter_map(|g| g.speaker).collect();
        let multi_voice = settings.tts_multi_voice && distinct.len() > 1;
        let wav_path = state.paths.audio_dir().join(format!("session-{session_id}-tts.wav"));
        let mut tts_engine: Option<String> = None;
        let mut session_audio_path: Option<String> = None;
        let mut session_audio_ms: Option<u64> = None;

        let is_viettiny = find_lang(&first.tgt_lang).map(|l| l.tts == TtsBackend::VietTiny).unwrap_or(false);
        let t_tts = Instant::now();
        if settings.tts_enabled {
            let mut combined: Vec<f32> = Vec::new();
            for group in groups.iter_mut() {
                let sidx = if multi_voice {
                    group.speaker.unwrap_or(1).saturating_sub(1) as usize
                } else {
                    0
                };
                let chosen_voice = if is_viettiny {
                    resolved_speaker_voice(&base_voice, group.speaker, multi_voice, &settings)
                } else {
                    base_voice.clone()
                };
                let say_index = if multi_voice && !is_viettiny { sidx } else { 0 };
                let (pcm_out, engine, voice_name) = match synthesize_blocking(
                    &state,
                    &group.mt_text,
                    &first.tgt_lang,
                    &chosen_voice,
                    say_index,
                ) {
                    Ok(v) => v,
                    // Missing alternate voice file → fall back to the base voice rather than failing.
                    Err(e) if chosen_voice != base_voice || say_index > 0 => {
                        synthesize_blocking(&state, &group.mt_text, &first.tgt_lang, &base_voice, 0).map_err(|_| e)?
                    }
                    Err(e) => return Err(e),
                };
                if tts_engine.is_none() {
                    tts_engine = Some(engine.to_string());
                }
                let group_ms = ms_of_samples(pcm_out.len()).max(1);
                if !combined.is_empty() {
                    combined.extend(std::iter::repeat(0.0f32).take(TTS_GAP_SAMPLES));
                }
                let start_ms = ms_of_samples(combined.len());
                combined.extend_from_slice(&pcm_out);
                let end_ms = ms_of_samples(combined.len()).max(start_ms + 1);
                group.tts_duration_ms = group_ms;
                group.tts_voice = Some(voice_name);
                group.tts_cue = Some(Cue {
                    speaker: group.speaker,
                    start_ms,
                    end_ms,
                    text: group.mt_text.clone(),
                });
            }
            if cancel.load(Ordering::Relaxed) || !state.has_session(session_id) {
                let _ = std::fs::remove_file(&wav_path);
                return Ok(None);
            }
            let total_ms = ms_of_samples(combined.len());
            write_wav(&wav_path, &combined, TTS_RATE).map_err(err_str)?;
            crate::latency::log(
                "finalize.tts",
                &format!("sid={session_id} ms={} audio_ms={} groups={}", t_tts.elapsed().as_millis(), total_ms, groups.len()),
            );
            session_audio_path = Some(wav_path.display().to_string());
            session_audio_ms = Some(total_ms);
        } else {
            let _ = std::fs::remove_file(&wav_path);
        }
        if cancel.load(Ordering::Relaxed) || !state.has_session(session_id) {
            return Ok(None);
        }

        let mut jobs: Vec<Job> = Vec::new();
        for group in groups {
            let source_display = group
                .source_cues
                .iter()
                .map(|c| c.text.as_str())
                .collect::<Vec<_>>()
                .join(" ");
            let tts_cue = group.tts_cue.clone();
            let tts_cues: Vec<Cue> = tts_cue.into_iter().collect();
            let tts = if settings.tts_enabled && !tts_cues.is_empty() {
                TtsView {
                    status: StepStatus::Done,
                    engine: tts_engine.clone(),
                    voice: group.tts_voice.clone(),
                    duration_ms: group.tts_duration_ms.max(1),
                    error: None,
                }
            } else {
                TtsView::skipped()
            };
            jobs.push(Job {
                id: state.next_id(),
                created_at: first.created_at,
                input_step: 1,
                source: first.source.clone(),
                source_label: first.source_label.clone(),
                src_lang: first.src_lang.clone(),
                detected_lang: detected.clone(),
                tgt_lang: first.tgt_lang.clone(),
                voice: base_voice.clone(),
                asr: StepView::done(source_display),
                mt: StepView::done(group.mt_text),
                tts,
                live: true,
                audio_path: None,
                session_id: Some(session_id.to_string()),
                source_cues: group.source_cues,
                tts_cues,
                original_audio_path: Some(src_path.display().to_string()),
                session_audio_path: if settings.tts_enabled { session_audio_path.clone() } else { None },
                session_audio_ms: if settings.tts_enabled { session_audio_ms } else { None },
                finalized: true,
                speaker: group.speaker,
            });
        }
        Ok(Some(jobs))
    })();

    state.cancels.lock().unwrap().remove(&cancel_key);
    match outcome {
        Ok(Some(jobs)) => {
            let wrote_tts = jobs.iter().any(|j| j.tts.status == StepStatus::Done);
            let job_count = jobs.len();
            if state.replace_session_jobs(session_id, jobs) {
                crate::latency::log(
                    "finalize.done",
                    &format!("sid={session_id} state=done total_ms={} jobs={job_count}", t_fin.elapsed().as_millis()),
                );
                emit_finalize(&state, session_id, "done", None);
            } else {
                if wrote_tts {
                    let _ = std::fs::remove_file(state.paths.audio_dir().join(format!("session-{session_id}-tts.wav")));
                }
                crate::latency::log(
                    "finalize.done",
                    &format!("sid={session_id} state=skipped total_ms={}", t_fin.elapsed().as_millis()),
                );
                emit_finalize(&state, session_id, "skipped", None);
            }
        }
        Ok(None) => {
            crate::latency::log(
                "finalize.done",
                &format!("sid={session_id} state=skipped total_ms={}", t_fin.elapsed().as_millis()),
            );
            emit_finalize(&state, session_id, "skipped", None);
        }
        Err(e) => {
            crate::latency::log(
                "finalize.done",
                &format!("sid={session_id} state=error total_ms={} error={}", t_fin.elapsed().as_millis(), e.replace(' ', "_")),
            );
            emit_finalize(&state, session_id, "error", Some(e));
        }
    }
}

/// Called by the live capture thread whenever TinyASR commits a final sentence.
/// `detected_lang` is Some when the session's input language is automatic ("auto").
pub fn on_live_commit(
    state: &Arc<AppState>,
    text: String,
    start_ms: u64,
    end_ms: u64,
    src_lang: &str,
    detected_lang: Option<&str>,
    tgt_lang: &str,
    voice: &str,
    diarize_pcm: Option<Vec<f32>>,
) {
    let text = text.trim().to_string();
    state.preview.on_commit(&text);
    emit_preview_idle(state);
    if text.is_empty() {
        return;
    }
    let (source_kind, source_label) = state.live_source.lock().unwrap().clone();
    let session_id = state.live_session_id.lock().unwrap().clone();
    let original_audio_path = session_id
        .as_ref()
        .map(|sid| state.paths.audio_dir().join(format!("session-{sid}-src.wav")).display().to_string());
    let has_diarize = diarize_pcm.is_some();
    let job = Job {
        id: state.next_id(),
        created_at: now_ms(),
        input_step: 1,
        source: source_kind,
        source_label,
        src_lang: src_lang.to_string(),
        detected_lang: detected_lang.map(|s| s.to_string()),
        tgt_lang: tgt_lang.to_string(),
        voice: voice.to_string(),
        asr: StepView::done(text.clone()),
        mt: StepView::pending(),
        tts: TtsView::pending(),
        live: true,
        audio_path: None,
        session_id: session_id.clone(),
        // Word times from TinyASR (seconds since session start) → source-language SRT cue.
        source_cues: vec![Cue { speaker: None, start_ms, end_ms: end_ms.max(start_ms + 1), text }],
        tts_cues: Vec::new(),
        original_audio_path,
        session_audio_path: None,
        session_audio_ms: None,
        finalized: false,
        speaker: None,
    };
    let id = job.id.clone();
    crate::latency::log(
        "live.commit",
        &format!(
            "sid={} job={} start_ms={} end_ms={} chars={} diarize={}",
            job.session_id.clone().unwrap_or_default(),
            id,
            start_ms,
            end_ms,
            job.asr.text.chars().count(),
            has_diarize
        ),
    );
    state.insert_job(job);
    // Queue speaker assignment off the audio thread (ordered, processed in parallel with MT).
    if let (Some(pcm), Some(sid)) = (diarize_pcm, session_id) {
        if let Some(tx) = ensure_live_diarize_worker(state) {
            state.live_speaker_slots.lock().unwrap().insert(id.clone(), Arc::new(SpeakerSlot::new()));
            let _ = tx.send((id.clone(), sid, pcm));
        }
    }
    let state2 = state.clone();
    let id2 = id.clone();
    let seq = state.live_seq.fetch_add(1, Ordering::SeqCst);
    spawn_named("bamboo-translate-live", move || translate_live_job(&state2, &id2, seq));
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn draft_and_commit_normalize_equal() {
        assert_eq!(
            norm_match_text("Xin chào các bạn, hôm nay trời đẹp quá."),
            norm_match_text("Xin chào các bạn hôm nay trời đẹp quá.")
        );
        assert_eq!(norm_match_text("你好，世界！"), norm_match_text("你好世界"));
        assert_eq!(norm_match_text("real-time"), norm_match_text("real time"));
        assert_ne!(norm_match_text("Hello"), norm_match_text("Goodbye"));
    }

    #[test]
    fn speaker_voice_selection_respects_overrides() {
        let s = Settings {
            voice: "truc_ly".into(),
            speaker_2_voice: "minh_duc".into(),
            ..Default::default()
        };
        assert_eq!(resolved_speaker_voice("truc_ly", Some(1), true, &s), "truc_ly");
        assert_eq!(resolved_speaker_voice("truc_ly", Some(2), true, &s), "minh_duc");
        assert_eq!(resolved_speaker_voice("truc_ly", Some(2), false, &s), "truc_ly");
        let empty = Settings { voice: "hai_dang".into(), ..Default::default() };
        assert_eq!(resolved_speaker_voice("hai_dang", Some(1), true, &empty), "hai_dang");
        assert_eq!(resolved_speaker_voice("hai_dang", Some(2), true, &empty), "truc_ly");
        let bad = Settings { speaker_2_voice: "bad".into(), ..Default::default() };
        assert_eq!(resolved_speaker_voice("hai_dang", Some(2), true, &bad), "truc_ly");
    }
}
