//! Live translation session: the host (AVAudioEngine) pushes 16 kHz mono f32 chunks through
//! `bamboo_live_push`; a dedicated thread owns the audio processing.
//!
//! Fixed source language: one TinyASR streaming session for the whole listening session.
//! Automatic source language (`source_lang == "auto"`): Silero VAD cuts the stream into utterances,
//! TinyLID picks the language of each utterance (so a conversation can switch between languages),
//! and a per-utterance streaming TinyASR session shows partials before the final transcript is committed.

use crate::pipeline;
use crate::state::AppState;
use bamboo_core::asr::{new_live_session, words_times, words_to_text, Event};
use bamboo_core::audio::ASR_RATE;
use bamboo_core::langs::lang as find_lang;
use serde::Serialize;
use std::sync::atomic::Ordering;
use std::sync::mpsc::{self, Receiver, Sender, SyncSender, TrySendError};
use std::sync::Arc;
use std::time::{Duration, Instant};
use tinyasr::{Models, Vad, VadState, Word};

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
    /// Language detected for the in-progress utterance in auto mode (None otherwise).
    #[serde(default)]
    lang: Option<String>,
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
        let auto = settings.source_lang == "auto";
        let (pack, src_code) = if auto {
            if !state.paths.vad_gz().is_file() {
                return Err("Chưa có Silero VAD (silero_vad.onnx.gz). Hãy tải trong mục Models.".into());
            }
            if !state.paths.lid_gz().is_file() {
                return Err("Chưa có TinyLID (nhận diện ngôn ngữ nói). Hãy tải trong mục Models.".into());
            }
            if state.asr.candidates().is_empty() {
                return Err("Chưa có gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch. Hãy tải trong mục Models.".into());
            }
            (String::new(), "auto".to_string())
        } else {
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
            (pack.to_string(), src.code.to_string())
        };
        let (tx, rx) = mpsc::sync_channel::<LiveMsg>(1024);
        *state.live_tx.lock().unwrap() = Some(tx);
        // One listening session per start/stop cycle; sentences committed while it runs share the id.
        let session_id = state.next_id();
        *state.live_session_id.lock().unwrap() = Some(session_id.clone());
        // Draft translation runs while the speaker is still talking; it shares the MT context with final jobs.
        let preview_gen = state.preview.begin_session();
        pipeline::spawn_preview_worker(state.clone(), preview_gen);
        state.sink.emit("live-state", &LiveState { active: true, error: None, session_id: Some(session_id.clone()) });
        let state2 = state.clone();
        let tgt_code = settings.target_lang.clone();
        let voice = settings.voice.clone();
        let beam = settings.live_beam as usize;
        crate::latency::log(
            "live.start",
            &format!(
                "sid={} src={} tgt={} beam={} auto={} tts={} multi_voice={} voice={}",
                session_id, settings.source_lang, tgt_code, beam, auto, settings.tts_enabled, settings.tts_multi_voice, voice
            ),
        );
        let thread_sid = session_id.clone();
        let spawned = std::thread::Builder::new()
            .name("bamboo-live".into())
            .spawn(move || {
                let result = run_live_session(&state2, &thread_sid, auto, &pack, &src_code, &tgt_code, &voice, beam, rx);
                let session_done_turn = state2.live_seq.load(Ordering::SeqCst);
                let should_finalize = result.is_ok();
                state2.preview.end_session(preview_gen);
                *state2.live_tx.lock().unwrap() = None;
                *state2.live_session_id.lock().unwrap() = None;
                state2.sink.emit("live-update", &LiveUpdate { partial: String::new(), lang: None });
                pipeline::emit_preview_idle(&state2);
                match result {
                    Ok(()) => state2.sink.emit("live-state", &LiveState { active: false, error: None, session_id: Some(session_id.clone()) }),
                    Err(e) => state2.sink.emit("live-state", &LiveState { active: false, error: Some(e), session_id: Some(session_id.clone()) }),
                }
                state2.live_active.store(false, Ordering::SeqCst);
                if should_finalize {
                    pipeline::spawn_finalize_session(state2.clone(), session_id, session_done_turn);
                }
            });
        if let Err(e) = spawned {
            state.preview.end_session(preview_gen);
            return Err(format!("không tạo được luồng mic: {e}"));
        }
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
/// Blocks briefly if the audio queue is full so Stop is never dropped; the caller stops
/// capture before calling this, so the live thread drains the queue and processes Stop.
pub fn stop(state: &AppState) {
    let tx = state.live_tx.lock().unwrap().clone();
    if let Some(tx) = tx {
        let _ = tx.send(LiveMsg::Stop);
    }
}

fn write_session_writer(state: &AppState, session_id: &str) -> Option<hound::WavWriter<std::io::BufWriter<std::fs::File>>> {
    // Record the original (source) audio of the session so it can be exported later:
    // audio/session-<id>-src.wav, 16 kHz mono 16-bit — the same audio TinyASR hears.
    let src_path = state.paths.audio_dir().join(format!("session-{session_id}-src.wav"));
    hound::WavWriter::create(
        &src_path,
        hound::WavSpec { channels: 1, sample_rate: 16_000, bits_per_sample: 16, sample_format: hound::SampleFormat::Int },
    )
    .ok()
}

fn write_pcm(writer: &mut Option<hound::WavWriter<std::io::BufWriter<std::fs::File>>>, pcm: &[f32]) {
    if let Some(w) = writer.as_mut() {
        for &x in pcm {
            let _ = w.write_sample((x.clamp(-1.0, 1.0) * 32767.0) as i16);
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Live session: VAD-segmented utterances; language fixed or detected per utterance (TinyLID)
// ---------------------------------------------------------------------------------------------


/// Silero VAD chunk size (32 ms at 16 kHz).
const VAD_CHUNK: usize = 512;
/// Silence kept before speech onset so the first consonant is not clipped (200 ms).
const PRE_ROLL: usize = 3_200;
/// Utterances shorter than this are treated as noise (200 ms).
const MIN_SPEECH: usize = 3_200;
/// A pause this long ends the current utterance (450 ms).
const END_SILENCE: usize = 7_200;
/// Hard cap on one utterance so latency and memory stay bounded (20 s).
const MAX_SEG: usize = 20 * 16_000;
const VAD_ON: f32 = 0.5;
const VAD_OFF: f32 = 0.35;
/// Voiced speech before the first language guess (0.8 s).
const STREAM_LID_AT: usize = 12_800;
/// Retry language detection every 0.4 s while the guess is uncertain.
const LID_RETRY: usize = 6_400;
/// After this much speech accept the best guess even with a low probability (2 s).
const LID_FORCE_AT: usize = 32_000;

enum StreamCmd {
    Audio(Vec<f32>),
    Finish,
}

struct StreamResult {
    commits: Vec<Vec<Word>>,
    error: Option<String>,
    /// True when commits were already emitted to the pipeline as TinyASR froze them.
    emitted_live: bool,
}

/// Context for emitting TinyASR streaming commits immediately in auto-language segments.
struct StreamCommitCtx {
    session_id: Option<String>,
    offset_ms: u64,
    job_src: String,
    detected: Option<String>,
    tgt_code: String,
    voice: String,
}

struct StreamHandle {
    tx: Sender<StreamCmd>,
    rx: Receiver<StreamResult>,
    lang: String,
    prob: f32,
}

struct AutoSeg {
    buf: Vec<f32>,
    /// Sample offset of `buf[0]` in the listening session (including the pre-roll).
    start_sample: u64,
    voiced: usize,
    quiet: usize,
    next_lid_at: usize,
    stream: Option<StreamHandle>,
}

fn emit_partial(state: &AppState, text: String, lang: Option<&str>) {
    state.sink.emit("live-update", &LiveUpdate { partial: text, lang: lang.map(|s| s.to_string()) });
}

/// Process TinyASR session events: collect/emit commits and update the live partial + draft preview.
/// `on_commit` is called in sentence order for every non-empty committed sentence.
fn dispatch_worker_events(
    state: &AppState,
    update_lang: Option<&str>,
    events: Vec<Event>,
    last_partial: &mut String,
    emit: bool,
    on_commit: &mut dyn FnMut(Vec<Word>),
) {
    for ev in events {
        match ev {
            Event::Commit(words) => {
                if !words.is_empty() {
                    on_commit(words);
                }
                if !last_partial.is_empty() {
                    last_partial.clear();
                    if emit {
                        state.preview.set_partial("");
                        emit_partial(state, String::new(), update_lang);
                    }
                }
            }
            Event::Partial { open, tail } => {
                if !emit {
                    continue;
                }
                let mut all = open;
                all.extend(tail);
                let now = words_to_text(&all).trim().to_string();
                if now != *last_partial {
                    let draft = pipeline::preview_draft_source(&now);
                    state.preview.set_partial(&draft);
                    *last_partial = now.clone();
                    emit_partial(state, now, update_lang);
                }
            }
            Event::Replace(_) | Event::Eou { .. } => {}
        }
    }
}

/// Emit newly committed sentences from an auto-language segment immediately (language is fixed
/// once TinyLID chose it for the utterance; the post-stop finalize pass refines the full session).
fn emit_new_commits(
    state: &Arc<AppState>,
    ctx: &StreamCommitCtx,
    commits: &[Vec<Word>],
    emitted_count: &mut usize,
    utterance: &[f32],
) -> bool {
    if *emitted_count >= commits.len() {
        return false;
    }
    let offset_s = ctx.offset_ms as f64 / 1000.0;
    let mut any = false;
    for words in &commits[*emitted_count..] {
        let text = words_to_text(words).trim().to_string();
        if text.is_empty() {
            continue;
        }
        let (s, e) = words_times(words);
        let s = s.max(0.0) as f64;
        let e = (e.max(s as f32)) as f64;
        let start_ms = ((offset_s + s) * 1000.0).round() as u64;
        let mut end_ms = ((offset_s + e) * 1000.0).round() as u64;
        if end_ms <= start_ms {
            end_ms = start_ms + 400;
        }
        let diarize_pcm = ctx.session_id.as_deref().and_then(|sid| {
            pipeline::live_speaker_slice(state, sid, utterance, ctx.offset_ms, start_ms, end_ms)
        });
        pipeline::on_live_commit(
            state,
            text,
            start_ms,
            end_ms,
            &ctx.job_src,
            ctx.detected.as_deref(),
            &ctx.tgt_code,
            &ctx.voice,
            diarize_pcm,
        );
        any = true;
    }
    *emitted_count = commits.len();
    any
}

fn spawn_stream_worker(
    state: Arc<AppState>,
    models: Arc<Models>,
    lang: String,
    beam: usize,
    initial: Vec<f32>,
    update_lang: Option<String>,
    immediate: Option<StreamCommitCtx>,
) -> Option<(Sender<StreamCmd>, Receiver<StreamResult>)> {
    let (cmd_tx, cmd_rx) = mpsc::channel::<StreamCmd>();
    let (res_tx, res_rx) = mpsc::sync_channel::<StreamResult>(1);
    let worker_lang = lang.clone();
    let spawned = std::thread::Builder::new().name("bamboo-live-stream".into()).spawn(move || {
        let mut result = StreamResult { commits: Vec::new(), error: None, emitted_live: false };
        let mut session = match new_live_session(&models, &worker_lang, beam) {
            Ok(s) => s,
            Err(e) => {
                result.error = Some(format!("{e:#}"));
                let _ = res_tx.send(result);
                return;
            }
        };
        let mut immediate = immediate;
        if let Some(ctx) = &mut immediate {
            if ctx.session_id.is_none() {
                ctx.session_id = state.live_session_id.lock().unwrap().clone();
            }
        }
        let mut utterance = initial.clone();
        let mut emitted_count = 0usize;
        let mut last_partial = String::new();
        let evs = session.push(&initial);
        dispatch_worker_events(state.as_ref(), update_lang.as_deref(), evs, &mut last_partial, true, &mut |w| {
            result.commits.push(w)
        });
        if let Some(ctx) = &immediate {
            if emit_new_commits(&state, ctx, &result.commits, &mut emitted_count, &utterance) {
                result.emitted_live = true;
            }
        }
        loop {
            match cmd_rx.recv() {
                Ok(StreamCmd::Audio(chunk)) => {
                    utterance.extend_from_slice(&chunk);
                    let evs = session.push(&chunk);
                    dispatch_worker_events(state.as_ref(), update_lang.as_deref(), evs, &mut last_partial, true, &mut |w| {
                        result.commits.push(w)
                    });
                    if let Some(ctx) = &immediate {
                        if emit_new_commits(&state, ctx, &result.commits, &mut emitted_count, &utterance) {
                            result.emitted_live = true;
                        }
                    }
                }
                Ok(StreamCmd::Finish) | Err(_) => break,
            }
        }
        let evs = session.finish();
        dispatch_worker_events(state.as_ref(), update_lang.as_deref(), evs, &mut last_partial, false, &mut |w| {
            result.commits.push(w)
        });
        if let Some(ctx) = &immediate {
            if emit_new_commits(&state, ctx, &result.commits, &mut emitted_count, &utterance) {
                result.emitted_live = true;
            }
        }
        let _ = res_tx.send(result);
    });
    match spawned {
        Ok(_) => Some((cmd_tx, res_rx)),
        Err(_) => None,
    }
}

struct AutoLive {
    state: Arc<AppState>,
    candidates: Vec<(String, &'static str)>,
    tgt_code: String,
    voice: String,
    beam: usize,
    vad: Vad,
    vad_state: VadState,
    pending: Vec<f32>,
    pre_roll: Vec<f32>,
    /// Samples fed to the VAD so far (session timeline).
    vad_pos: u64,
    seg: Option<AutoSeg>,
}

impl AutoLive {
    fn detect(&self, audio: &[f32]) -> Option<(String, f32)> {
        let names: Vec<&str> = self.candidates.iter().map(|(l, _)| l.as_str()).collect();
        match self.state.asr.detect_language(audio, &names) {
            Ok(v) => v,
            Err(e) => {
                eprintln!("bamboo auto-lid: {e:#}");
                None
            }
        }
    }

    fn pack_for(&self, lang: &str) -> Option<String> {
        self.candidates
            .iter()
            .find(|(l, _)| l == lang)
            .map(|(_, p)| p.to_string())
    }

    fn start_stream(&self, seg: &mut AutoSeg, lang: String, pack: &str, prob: f32) {
        let models = match self.state.asr.load_pack(pack) {
            Ok(m) => m,
            Err(e) => {
                eprintln!("bamboo auto-pack: {e:#}");
                return;
            }
        };
        let initial = seg.buf.clone();
        let update_lang = Some(lang.clone());
        let immediate = StreamCommitCtx {
            session_id: None,
            offset_ms: (seg.start_sample as u64 * 1000) / ASR_RATE as u64,
            job_src: "auto".to_string(),
            detected: Some(lang.clone()),
            tgt_code: self.tgt_code.clone(),
            voice: self.voice.clone(),
        };
        if let Some((tx, rx)) = spawn_stream_worker(
            self.state.clone(),
            models,
            lang.clone(),
            self.beam,
            initial,
            update_lang,
            Some(immediate),
        ) {
            seg.stream = Some(StreamHandle { tx, rx, lang, prob });
        }
    }

    fn push(&mut self, audio: &[f32]) {
        self.pending.extend_from_slice(audio);
        let n = self.pending.len() / VAD_CHUNK * VAD_CHUNK;
        if n == 0 {
            return;
        }
        let data: Vec<f32> = self.pending.drain(..n).collect();
        for chunk in data.chunks_exact(VAD_CHUNK) {
            let p = self.vad.chunk(&mut self.vad_state, chunk);
            let chunk_start = self.vad_pos;
            self.vad_pos += VAD_CHUNK as u64;
            self.process_chunk(chunk, p, chunk_start);
        }
    }

    fn process_chunk(&mut self, chunk: &[f32], p: f32, chunk_start: u64) {
        if let Some(mut seg) = self.seg.take() {
            seg.buf.extend_from_slice(chunk);
            if p > VAD_OFF {
                seg.quiet = 0;
                seg.voiced += chunk.len();
            } else {
                seg.quiet += chunk.len();
            }
            if let Some(st) = &seg.stream {
                let _ = st.tx.send(StreamCmd::Audio(chunk.to_vec()));
            } else if seg.voiced >= STREAM_LID_AT && seg.voiced >= seg.next_lid_at {
                seg.next_lid_at = seg.voiced + LID_RETRY;
                if let Some((lang, prob)) = self.detect(&seg.buf) {
                    if prob >= 0.45 || seg.voiced >= LID_FORCE_AT {
                        if let Some(pack) = self.pack_for(&lang) {
                            self.start_stream(&mut seg, lang.clone(), &pack, prob);
                        }
                    }
                }
            }
            if seg.quiet >= END_SILENCE || seg.buf.len() >= MAX_SEG {
                self.finish_segment(seg);
            } else {
                self.seg = Some(seg);
            }
            return;
        }
        if p > VAD_ON {
            let pre = std::mem::take(&mut self.pre_roll);
            let start_sample = chunk_start.saturating_sub(pre.len() as u64);
            let sid = self.state.live_session_id.lock().unwrap().clone().unwrap_or_default();
            crate::latency::log(
                "live.segment_start",
                &format!(
                    "sid={sid} at_ms={} pre_roll_ms={}",
                    chunk_start * 1000 / ASR_RATE as u64,
                    pre.len() as u64 * 1000 / ASR_RATE as u64
                ),
            );
            let mut buf = Vec::with_capacity(pre.len() + chunk.len());
            buf.extend_from_slice(&pre);
            buf.extend_from_slice(chunk);
            let seg = AutoSeg {
                buf,
                start_sample,
                voiced: chunk.len(),
                quiet: 0,
                next_lid_at: STREAM_LID_AT,
                stream: None,
            };
            self.seg = Some(seg);
        } else {
            self.pre_roll.extend_from_slice(chunk);
            if self.pre_roll.len() > PRE_ROLL {
                let cut = self.pre_roll.len() - PRE_ROLL;
                self.pre_roll.drain(..cut);
            }
        }
    }

    fn emit_commits(
        &self,
        commits: &[Vec<Word>],
        job_src: &str,
        detected: Option<&str>,
        offset_s: f64,
        utterance: &[f32],
        offset_ms: u64,
        session_id: Option<&str>,
    ) -> bool {
        let mut any = false;
        for words in commits {
            let text = words_to_text(words).trim().to_string();
            if text.is_empty() {
                continue;
            }
            let (s, e) = words_times(words);
            let s = s.max(0.0) as f64;
            let e = (e.max(s as f32)) as f64;
            let start_ms = ((offset_s + s) * 1000.0).round() as u64;
            let mut end_ms = ((offset_s + e) * 1000.0).round() as u64;
            if end_ms <= start_ms {
                end_ms = start_ms + 400;
            }
            let diarize_pcm = session_id
                .and_then(|sid| pipeline::live_speaker_slice(&self.state, sid, utterance, offset_ms, start_ms, end_ms));
            any = true;
            pipeline::on_live_commit(
                &self.state,
                text,
                start_ms,
                end_ms,
                job_src,
                detected,
                &self.tgt_code,
                &self.voice,
                diarize_pcm,
            );
        }
        any
    }

    fn finish_segment(&mut self, seg: AutoSeg) {
        let finish_sid = self.state.live_session_id.lock().unwrap().clone().unwrap_or_default();
        crate::latency::log(
            "live.segment_finish",
            &format!(
                "sid={finish_sid} voiced_ms={} buf_ms={} quiet_ms={} voiced_samples={}",
                seg.voiced as u64 * 1000 / ASR_RATE as u64,
                seg.buf.len() as u64 * 1000 / ASR_RATE as u64,
                seg.quiet as u64 * 1000 / ASR_RATE as u64,
                seg.voiced
            ),
        );
        if seg.voiced < MIN_SPEECH {
            if let Some(st) = seg.stream {
                let _ = st.tx.send(StreamCmd::Finish);
                let _ = st.rx.recv_timeout(Duration::from_secs(2));
            }
            self.state.preview.on_commit("");
            pipeline::emit_preview_idle(&self.state);
            emit_partial(&self.state, String::new(), None);
            return;
        }
        let t_stream = Instant::now();
        let stream_result = seg.stream.map(|st| {
            let _ = st.tx.send(StreamCmd::Finish);
            let res = st.rx.recv_timeout(Duration::from_secs(8)).ok();
            (st.lang, st.prob, res)
        });
        let stream_commits = stream_result
            .as_ref()
            .and_then(|(_, _, res)| res.as_ref())
            .map(|r| (r.commits.len(), r.error.is_some()))
            .unwrap_or((0, true));
        crate::latency::log(
            "live.stream_done",
            &format!(
                "sid={finish_sid} wait_ms={} commits={} err={}",
                t_stream.elapsed().as_millis(),
                stream_commits.0,
                stream_commits.1
            ),
        );
        let final_det = self.detect(&seg.buf);
        let chosen = match (&final_det, &stream_result) {
            (Some((lang, prob)), _) => Some((lang.clone(), *prob)),
            (None, Some((lang, prob, _))) => Some((lang.clone(), *prob)),
            _ => None,
        };
        let Some((chosen_lang, _)) = chosen else {
            self.state.preview.on_commit("");
            pipeline::emit_preview_idle(&self.state);
            emit_partial(&self.state, String::new(), None);
            return;
        };
        let job_src = "auto".to_string();
        let detected = Some(chosen_lang.clone());
        let offset_s = seg.start_sample as f64 / ASR_RATE as f64;
        let offset_ms = (offset_s * 1000.0).round() as u64;
        let session_id = self.state.live_session_id.lock().unwrap().clone();
        let mut emitted = false;
        if let Some((stream_lang, _, Some(res))) = &stream_result {
            if res.emitted_live {
                // Streaming commits were already emitted as TinyASR froze them.
                emitted = true;
            } else if res.error.is_none() && stream_lang == &chosen_lang {
                emitted = self.emit_commits(
                    &res.commits,
                    &job_src,
                    detected.as_deref(),
                    offset_s,
                    &seg.buf,
                    offset_ms,
                    session_id.as_deref(),
                );
            }
        }
        if !emitted {
            // Offline full-context pass on the utterance with the final language (also used when the
            // language guessed during streaming turned out different at the end of the utterance).
            if let Some(pack) = self.pack_for(&chosen_lang) {
                match self.state.asr.transcribe(&pack, &chosen_lang, &seg.buf, |_| {}) {
                    Ok(blocks) => {
                        for b in blocks {
                            let text = b.text.trim().to_string();
                            if text.is_empty() {
                                continue;
                            }
                            let s = offset_s + b.start.max(0.0) as f64;
                            let e = offset_s + b.end.max(b.start) as f64;
                            let start_ms = (s * 1000.0).round() as u64;
                            let mut end_ms = (e * 1000.0).round() as u64;
                            if end_ms <= start_ms {
                                end_ms = start_ms + 400;
                            }
                            let diarize_pcm = session_id.as_deref().and_then(|sid| {
                                pipeline::live_speaker_slice(&self.state, sid, &seg.buf, offset_ms, start_ms, end_ms)
                            });
                            pipeline::on_live_commit(
                                &self.state,
                                text,
                                start_ms,
                                end_ms,
                                &job_src,
                                detected.as_deref(),
                                &self.tgt_code,
                                &self.voice,
                                diarize_pcm,
                            );
                        }
                    }
                    Err(e) => eprintln!("bamboo live-transcribe: {e:#}"),
                }
            }
        }
        emit_partial(&self.state, String::new(), None);
        self.state.preview.set_partial("");
    }

    fn finish(&mut self) {
        self.pending.clear();
        if let Some(seg) = self.seg.take() {
            self.finish_segment(seg);
        } else {
            self.state.preview.set_partial("");
            emit_partial(&self.state, String::new(), None);
        }
    }
}

/// Rolling 16 kHz PCM window for online speaker diarization of fixed-language live sessions.
/// Keeps up to 3 minutes of audio and drops the oldest minute at a time; `base_ms` tracks the
/// absolute session time of `buf[0]`.
struct RollingPcm {
    buf: Vec<f32>,
    base_ms: u64,
}

impl RollingPcm {
    const KEEP_SAMPLES: usize = 180 * 16_000;
    const DROP_SAMPLES: usize = 60 * 16_000;

    fn new() -> Self {
        Self { buf: Vec::new(), base_ms: 0 }
    }

    fn push(&mut self, pcm: &[f32]) {
        self.buf.extend_from_slice(pcm);
        while self.buf.len() > Self::KEEP_SAMPLES {
            let n = Self::DROP_SAMPLES.min(self.buf.len());
            self.buf.drain(..n);
            self.base_ms += (n as u64 * 1000) / ASR_RATE as u64;
        }
    }

    fn audio_ms(&self) -> u64 {
        self.base_ms + (self.buf.len() as u64 * 1000) / ASR_RATE as u64
    }
}

/// Emit one sentence committed by a fixed-language persistent TinyASR streaming session.
fn emit_fixed_commit(
    state: &Arc<AppState>,
    session_id: &str,
    src_code: &str,
    tgt_code: &str,
    voice: &str,
    rolling: &RollingPcm,
    words: &[Word],
) {
    let text = words_to_text(words).trim().to_string();
    if text.is_empty() {
        return;
    }
    let (s, e) = words_times(words);
    let s = s.max(0.0) as f64;
    let e = (e.max(s as f32)) as f64;
    let start_ms = (s * 1000.0).round() as u64;
    let mut end_ms = (e * 1000.0).round() as u64;
    if end_ms <= start_ms {
        end_ms = start_ms + 400;
    }
    let diarize_pcm = pipeline::live_speaker_slice(state, session_id, &rolling.buf, rolling.base_ms, start_ms, end_ms);
    pipeline::on_live_commit(
        state,
        text,
        start_ms,
        end_ms,
        src_code,
        None,
        tgt_code,
        voice,
        diarize_pcm,
    );
}

/// Fixed source language: one persistent TinyASR streaming session for the whole listening session.
/// TinyASR itself handles VAD, end-of-turn, sentence commits and open-text re-decodes with full
/// left context; committed sentences are emitted as soon as TinyASR freezes them (no VAD segment
/// wait, no artificial 20 s session restarts).
fn run_fixed_live(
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
    crate::latency::log(
        "live.stream_ready",
        &format!("sid={session_id} src={src_code} beam={beam}"),
    );
    let mut writer = write_session_writer(state, session_id);
    let mut first_audio = true;
    let mut rolling = RollingPcm::new();
    let mut last_partial = String::new();
    loop {
        match rx.recv() {
            Ok(LiveMsg::Audio(pcm)) => {
                if first_audio {
                    first_audio = false;
                    crate::latency::log("live.audio_first", &format!("sid={session_id} samples={}", pcm.len()));
                }
                write_pcm(&mut writer, &pcm);
                rolling.push(&pcm);
                let evs = session.push(&pcm);
                dispatch_worker_events(
                    state.as_ref(),
                    None,
                    evs,
                    &mut last_partial,
                    true,
                    &mut |words| {
                        emit_fixed_commit(state, session_id, src_code, tgt_code, voice, &rolling, &words);
                    },
                );
            }
            Ok(LiveMsg::Stop) => {
                crate::latency::log("live.audio_stop", &format!("sid={session_id} audio_ms={}", rolling.audio_ms()));
                break;
            }
            Err(_) => break,
        }
    }
    let evs = session.finish();
    dispatch_worker_events(
        state.as_ref(),
        None,
        evs,
        &mut last_partial,
        false,
        &mut |words| {
            emit_fixed_commit(state, session_id, src_code, tgt_code, voice, &rolling, &words);
        },
    );
    state.preview.set_partial("");
    pipeline::emit_preview_idle(state);
    emit_partial(state, String::new(), None);
    if let Some(w) = writer.take() {
        let _ = w.finalize();
    }
    Ok(())
}

fn run_live_session(
    state: &Arc<AppState>,
    session_id: &str,
    auto: bool,
    pack: &str,
    src_code: &str,
    tgt_code: &str,
    voice: &str,
    beam: usize,
    rx: mpsc::Receiver<LiveMsg>,
) -> Result<(), String> {
    if !auto {
        return run_fixed_live(state, session_id, pack, src_code, tgt_code, voice, beam, rx);
    }
    let candidates = state.asr.candidates();
    if candidates.is_empty() {
        return Err("Chưa có gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch. Hãy tải trong mục Models.".into());
    }
    let vad_bytes = state.asr.vad_bytes().map_err(|e| format!("{e:#}"))?;
    let vad = Vad::from_onnx(&vad_bytes).map_err(|e| format!("Silero VAD: {e}"))?;
    let mut live = AutoLive {
        state: state.clone(),
        candidates,
        tgt_code: tgt_code.to_string(),
        voice: voice.to_string(),
        beam,
        vad,
        vad_state: VadState::new(),
        pending: Vec::new(),
        pre_roll: Vec::new(),
        vad_pos: 0,
        seg: None,
    };
    let mut writer = write_session_writer(state, session_id);
    let mut first_audio = true;
    loop {
        match rx.recv() {
            Ok(LiveMsg::Audio(pcm)) => {
                if first_audio {
                    first_audio = false;
                    crate::latency::log("live.audio_first", &format!("sid={session_id} samples={}", pcm.len()));
                }
                write_pcm(&mut writer, &pcm);
                live.push(&pcm);
            }
            Ok(LiveMsg::Stop) => {
                crate::latency::log("live.audio_stop", &format!("sid={session_id}"));
                break;
            }
            Err(_) => break,
        }
    }
    live.finish();
    if let Some(w) = writer.take() {
        let _ = w.finalize();
    }
    Ok(())
}
