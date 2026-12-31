//! Pipeline orchestration (blocking workers; callers spawn threads): transcribe → translate → speak.

use crate::state::*;
use bamboo_core::audio::{load_pcm16k, write_wav, TTS_RATE};
use bamboo_core::langs::{lang as find_lang, viet_voice, TtsBackend};
use bamboo_core::mt::{translate_long, MtEngine, MtParams};
use bamboo_core::tts::{pick_say_voice, say_synthesize, TtsEvent};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::sync::Arc;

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

// ---------------------------------------------------------------------------------------------
// Translation
// ---------------------------------------------------------------------------------------------

/// Translate `job.asr.text` into `job.tgt_lang`, streaming deltas into the job, then synthesize speech.
/// Blocks the calling thread.
pub fn translate_job(state: &Arc<AppState>, job_id: &str) {
    let Some(job) = state.job(job_id) else { return };
    let text = job.asr.text.trim().to_string();
    if text.is_empty() {
        state.modify_job(job_id, |j| {
            j.mt = StepView::skipped();
            j.tts = TtsView::skipped();
        });
        return;
    }
    let Some(tgt) = find_lang(&job.tgt_lang) else {
        let msg = format!("Ngôn ngữ đích không hợp lệ: {}", job.tgt_lang);
        state.modify_job(job_id, |j| {
            j.mt.status = StepStatus::Error;
            j.mt.error = Some(msg);
            j.tts = TtsView::skipped();
        });
        return;
    };
    let model_path = match mt_model_path(state) {
        Ok(p) => p,
        Err(e) => {
            state.modify_job(job_id, |j| {
                j.mt.status = StepStatus::Error;
                j.mt.error = Some(e);
                j.tts = TtsView::skipped();
            });
            return;
        }
    };
    let settings = state.settings_snapshot();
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

    // One llama.cpp context at a time.
    let mut slot = state.mt.lock().unwrap();
    let result: Result<String, String> = match ensure_mt_loaded(&mut slot, &model_path) {
        Ok(engine) => {
            let mut on_delta = |d: &str| {
                state.modify_job(job_id, |j| {
                    j.mt.text.push_str(d);
                });
            };
            translate_long(&engine, &text, tgt.en, params, &cancel, &mut on_delta).map_err(err_str)
        }
        Err(e) => Err(e),
    };
    drop(slot);
    state.cancels.lock().unwrap().remove(job_id);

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
                return;
            }
            state.modify_job(job_id, |j| {
                j.mt = StepView::done(full);
            });
            speak_job(state, job_id, false);
        }
        Err(e) => {
            state.modify_job(job_id, |j| {
                j.mt.status = StepStatus::Error;
                j.mt.error = Some(e);
                j.tts = TtsView::skipped();
            });
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Speech synthesis
// ---------------------------------------------------------------------------------------------

fn synthesize_blocking(state: &AppState, text: &str, tgt_lang: &str, voice: &str) -> Result<(Vec<f32>, &'static str, String), String> {
    let l = find_lang(tgt_lang).ok_or_else(|| format!("ngôn ngữ đích không hợp lệ: {tgt_lang}"))?;
    match l.tts {
        TtsBackend::VietTiny => {
            if !state.paths.tts_ready() {
                return Err("Chưa có VietTiny-TTS. Hãy tải trong mục Models.".into());
            }
            let rx = state.tts.stream(text, voice).map_err(err_str)?;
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
            let name = viet_voice(voice).map(|v| v.name.to_string()).unwrap_or_else(|| voice.to_string());
            Ok((pcm, "viettiny", name))
        }
        TtsBackend::System => {
            let voices = state.say_voices();
            let name = pick_say_voice(tgt_lang, &voices).ok_or_else(|| format!("macOS chưa cài giọng đọc cho {}", l.native))?;
            let pcm = say_synthesize(text, &name).map_err(err_str)?;
            if pcm.is_empty() {
                return Err("giọng hệ thống không tạo ra âm thanh".into());
            }
            Ok((pcm, "say", name))
        }
    }
}

/// Synthesize `job.mt.text` with the target language's voice and store the WAV. Blocks the calling thread.
/// `force_play` (step-3 input): synthesize even when TTS or auto-speak is disabled in settings.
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
    });
    let tgt = job.tgt_lang.clone();
    let voice = if job.voice.is_empty() { settings.voice.clone() } else { job.voice.clone() };
    let result = synthesize_blocking(state, &text, &tgt, &voice).and_then(|(pcm, engine, voice_name)| {
        let wav = state.paths.audio_dir().join(format!("{job_id}.wav"));
        write_wav(&wav, &pcm, TTS_RATE).map_err(err_str)?;
        let duration_ms = (pcm.len() as u64 * 1000) / TTS_RATE as u64;
        Ok((engine, voice_name, duration_ms, wav))
    });
    match result {
        Ok((engine, voice_name, duration_ms, wav)) => {
            state.modify_job(job_id, |j| {
                j.tts = TtsView {
                    status: StepStatus::Done,
                    engine: Some(engine.to_string()),
                    voice: Some(voice_name),
                    duration_ms,
                    error: None,
                };
                j.audio_path = Some(wav.display().to_string());
            });
        }
        Err(e) => {
            state.modify_job(job_id, |j| {
                j.tts = TtsView::error(e);
                j.audio_path = None;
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
        tgt_lang: settings.target_lang.clone(),
        voice: settings.voice.clone(),
        asr: StepView::skipped(),
        mt: StepView::skipped(),
        tts: TtsView::skipped(),
        live: false,
        audio_path: None,
    }
}

/// Step 1 input: an audio file on disk. Creates a job, then transcribes → translates → speaks in the background.
pub fn transcribe_file(state: &Arc<AppState>, path: String) -> Result<String, String> {
    let p = PathBuf::from(&path);
    if !p.is_file() {
        return Err(format!("Không tìm thấy tệp: {path}"));
    }
    let settings = state.settings_snapshot();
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
            Ok(_) => {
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

/// Called by the live capture thread whenever TinyASR commits a final sentence.
pub fn on_live_commit(state: &Arc<AppState>, text: String, src_lang: &str, tgt_lang: &str, voice: &str) {
    let text = text.trim().to_string();
    if text.is_empty() {
        return;
    }
    let (source_kind, source_label) = state.live_source.lock().unwrap().clone();
    let job = Job {
        id: state.next_id(),
        created_at: now_ms(),
        input_step: 1,
        source: source_kind,
        source_label,
        src_lang: src_lang.to_string(),
        tgt_lang: tgt_lang.to_string(),
        voice: voice.to_string(),
        asr: StepView::done(text),
        mt: StepView::pending(),
        tts: TtsView::pending(),
        live: true,
        audio_path: None,
    };
    let id = job.id.clone();
    state.insert_job(job);
    let state2 = state.clone();
    let id2 = id.clone();
    spawn_named("bamboo-translate", move || translate_job(&state2, &id2));
}
