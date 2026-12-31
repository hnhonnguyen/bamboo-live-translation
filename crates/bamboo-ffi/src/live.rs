//! Live translation session: the host (AVAudioEngine) pushes 16 kHz mono f32 chunks through
//! `bamboo_live_push`; a dedicated thread owns the TinyASR streaming session.

use crate::pipeline;
use crate::state::AppState;
use bamboo_core::asr::{new_live_session, words_to_text, Event};
use bamboo_core::langs::lang as find_lang;
use serde::Serialize;
use std::sync::atomic::Ordering;
use std::sync::mpsc::{self, SyncSender, TrySendError};
use std::sync::Arc;

pub enum LiveMsg {
    Audio(Vec<f32>),
    Stop,
}

#[derive(Clone, Serialize)]
struct LiveState {
    active: bool,
    error: Option<String>,
    /// Id of the listening session (all sentences committed while active share it).
    session_id: Option<String>,
}

#[derive(Clone, Serialize)]
struct LiveUpdate {
    partial: String,
}

/// Start a live translation session with the current settings. Non-blocking.
/// `kind`: "mic" | "system"; `label`: display label stored on the jobs of this session.
pub fn start(state: &Arc<AppState>, kind: &str, label: &str) -> Result<(), String> {
    if state.live_active.swap(true, Ordering::SeqCst) {
        return Err("Đang có phiên nghe hoạt động".into());
    }
    let kind = if kind == "system" { "system" } else { "mic" }.to_string();
    let label = if label.trim().is_empty() {
        if kind == "system" { "Âm thanh máy".to_string() } else { "Mic trực tiếp".to_string() }
    } else {
        label.trim().to_string()
    };
    *state.live_source.lock().unwrap() = (kind, label);
    let res = (|| -> Result<(), String> {
        let settings = state.settings_snapshot();
        let src = find_lang(&settings.source_lang).ok_or_else(|| "ngôn ngữ nguồn không hợp lệ".to_string())?;
        let pack = src
            .asr_pack
            .ok_or_else(|| format!("TinyASR không có gói nhận dạng cho {} — hãy chọn ngôn ngữ khác hoặc nhập bằng văn bản.", src.native))?;
        if !state.paths.asr_pack_installed(pack) {
            return Err(format!("Chưa có gói nhận dạng TinyASR cho {} (pack {pack}). Hãy tải trong mục Models.", src.native));
        }
        if !state.paths.vad_gz().is_file() {
            return Err("Chưa có Silero VAD (silero_vad.onnx.gz). Hãy tải trong mục Models.".into());
        }
        let (tx, rx) = mpsc::sync_channel::<LiveMsg>(1024);
        *state.live_tx.lock().unwrap() = Some(tx);
        // One listening session per start/stop cycle; sentences committed while it runs share the id.
        let session_id = state.next_id();
        *state.live_session_id.lock().unwrap() = Some(session_id.clone());
        state.sink.emit("live-state", &LiveState { active: true, error: None, session_id: Some(session_id.clone()) });
        let state2 = state.clone();
        let src_code = src.code.to_string();
        let tgt_code = settings.target_lang.clone();
        let voice = settings.voice.clone();
        let beam = settings.live_beam as usize;
        let pack = pack.to_string();
        let thread_sid = session_id.clone();
        std::thread::Builder::new()
            .name("bamboo-live".into())
            .spawn(move || {
                let result = run_session(&state2, &thread_sid, &pack, &src_code, &tgt_code, &voice, beam, rx);
                *state2.live_tx.lock().unwrap() = None;
                *state2.live_session_id.lock().unwrap() = None;
                state2.sink.emit("live-update", &LiveUpdate { partial: String::new() });
                match result {
                    Ok(()) => state2.sink.emit("live-state", &LiveState { active: false, error: None, session_id: Some(session_id) }),
                    Err(e) => state2.sink.emit("live-state", &LiveState { active: false, error: Some(e), session_id: Some(session_id) }),
                }
                state2.live_active.store(false, Ordering::SeqCst);
            })
            .map_err(|e| format!("không tạo được luồng mic: {e}"))?;
        Ok(())
    })();
    if res.is_err() {
        state.live_active.store(false, Ordering::SeqCst);
        *state.live_tx.lock().unwrap() = None;
        *state.live_session_id.lock().unwrap() = None;
    }
    res
}

/// Feed one chunk of 16 kHz mono f32 audio (never blocks the audio thread).
pub fn push(state: &AppState, pcm: Vec<f32>) {
    if pcm.is_empty() {
        return;
    }
    let tx: Option<SyncSender<LiveMsg>> = state.live_tx.lock().unwrap().clone();
    if let Some(tx) = tx {
        match tx.try_send(LiveMsg::Audio(pcm)) {
            Ok(()) => {}
            Err(TrySendError::Full(_)) => { /* consumer behind: drop audio to stay real-time */ }
            Err(TrySendError::Disconnected(_)) => {}
        }
    }
}

/// Ask the live thread to finish the open sentence and stop.
pub fn stop(state: &AppState) {
    let tx = state.live_tx.lock().unwrap().clone();
    if let Some(tx) = tx {
        let _ = tx.try_send(LiveMsg::Stop);
    }
}

fn run_session(
    state: &Arc<AppState>,
    session_id: &str,
    pack: &str,
    src_code: &str,
    tgt_code: &str,
    voice: &str,
    beam: usize,
    rx: mpsc::Receiver<LiveMsg>,
) -> Result<(), String> {
    let models = state.asr.load_pack(pack).map_err(|e| format!("{e:#}"))?;
    let mut session = new_live_session(&models, src_code, beam).map_err(|e| format!("{e:#}"))?;

    // Record the original (source) audio of the session so it can be exported later:
    // audio/session-<id>-src.wav, 16 kHz mono 16-bit — the same audio TinyASR hears.
    let src_path = state.paths.audio_dir().join(format!("session-{session_id}-src.wav"));
    let mut writer = hound::WavWriter::create(
        &src_path,
        hound::WavSpec { channels: 1, sample_rate: 16_000, bits_per_sample: 16, sample_format: hound::SampleFormat::Int },
    )
    .ok();

    let mut partial = String::new();
    let mut last_emitted = String::new();
    loop {
        match rx.recv() {
            Ok(LiveMsg::Audio(pcm)) => {
                if let Some(w) = writer.as_mut() {
                    for &x in &pcm {
                        let _ = w.write_sample((x.clamp(-1.0, 1.0) * 32767.0) as i16);
                    }
                }
                for ev in session.push(&pcm) {
                    handle_event(state, ev, &mut partial, &mut last_emitted, src_code, tgt_code, voice);
                }
            }
            Ok(LiveMsg::Stop) => break,
            Err(_) => break,
        }
    }
    for ev in session.finish() {
        handle_event(state, ev, &mut partial, &mut last_emitted, src_code, tgt_code, voice);
    }
    if let Some(w) = writer.take() {
        let _ = w.finalize();
    }
    Ok(())
}

fn handle_event(
    state: &Arc<AppState>,
    ev: Event,
    partial: &mut String,
    last_emitted: &mut String,
    src_code: &str,
    tgt_code: &str,
    voice: &str,
) {
    match ev {
        Event::Commit(words) => {
            let text = words_to_text(&words);
            if !text.trim().is_empty() {
                // Word times are seconds from the start of the session audio → source SRT timestamps.
                let start_ms = words.first().map(|w| (w.start.max(0.0) as f64 * 1000.0) as u64).unwrap_or(0);
                let mut end_ms = words.last().map(|w| (w.end.max(0.0) as f64 * 1000.0) as u64).unwrap_or(start_ms);
                if end_ms <= start_ms {
                    end_ms = start_ms + 500;
                }
                pipeline::on_live_commit(state, text, start_ms, end_ms, src_code, tgt_code, voice);
            }
            partial.clear();
            if !last_emitted.is_empty() {
                last_emitted.clear();
                state.sink.emit("live-update", &LiveUpdate { partial: String::new() });
            }
        }
        Event::Partial { open, tail } => {
            let mut all = open;
            all.extend(tail);
            let now = words_to_text(&all).trim().to_string();
            if now != *last_emitted {
                *partial = now.clone();
                *last_emitted = now.clone();
                state.sink.emit("live-update", &LiveUpdate { partial: now });
            }
        }
        Event::Replace(_) | Event::Eou { .. } => {}
    }
}
