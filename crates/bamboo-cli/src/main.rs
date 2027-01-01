//! Developer CLI to exercise the Bamboo engines outside the app.

use anyhow::{anyhow, Result};
use bamboo_core::asr::AsrService;
use bamboo_core::audio::{load_pcm16k, resample, write_wav, ASR_RATE, TTS_RATE};
use bamboo_core::langs::lang;
use bamboo_core::mt::{MtEngine, MtParams};
use bamboo_core::paths::{model_status, ModelPaths, SayVoiceInfo};
use bamboo_core::tts::{backend_for, pick_say_voice, say_synthesize, TtsEvent, TtsService};
use bamboo_core::langs::TtsBackend;
use clap::{Parser, Subcommand};
use serde_json::{json, Value};
use std::io::{BufRead, BufReader, Read, Write};
use std::os::unix::net::UnixStream;
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::time::Instant;

#[derive(Parser)]
#[command(name = "bamboo-cli", about = "Bamboo Live Translation engine playground")]
struct Cli {
    /// Bridge socket path for `app` commands (default: <data_dir>/bridge.sock or BAMBOO_BRIDGE_SOCKET)
    #[arg(long, global = true)]
    socket: Option<PathBuf>,
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    /// List model files and whether they are installed.
    Models,
    /// Show languages a TinyASR pack actually recognises.
    PackLangs { pack: String },
    /// List macOS `say` voices.
    SayVoices { #[arg(long)] lang: Option<String> },
    /// Synthesize text with VietTiny-TTS (or macOS say) to a WAV file.
    Tts {
        text: String,
        #[arg(long, default_value = "hai_dang")] voice: String,
        #[arg(long)] out: PathBuf,
        #[arg(long)] lang: Option<String>,
    },
    /// Transcribe a WAV/MP3/M4A file with TinyASR.
    Asr {
        wav: PathBuf,
        #[arg(long)] pack: String,
        #[arg(long)] lang: String,
        #[arg(long)] detect: bool,
    },
    /// Transcribe a file with automatic per-utterance language detection (VAD + TinyLID + TinyASR).
    Auto {
        wav: PathBuf,
    },
    /// Translate text with Hy-MT2 (streaming to stdout).
    Mt {
        text: String,
        #[arg(long)] to: String,
        #[arg(long)] temp: Option<f32>,
        #[arg(long)] max_tokens: Option<usize>,
    },
    /// Simulate a live microphone session: push a WAV in real time through TinyASR streaming.
    LiveSim {
        wav: PathBuf,
        #[arg(long)] pack: String,
        #[arg(long)] lang: String,
        #[arg(long, default_value_t = 4)] beam: usize,
    },
    /// Run the full file pipeline: audio → transcript → translation → speech.
    Pipeline {
        wav: PathBuf,
        #[arg(long)] src: String,
        #[arg(long)] tgt: String,
        #[arg(long, default_value = "hai_dang")] voice: String,
        #[arg(long)] out_dir: PathBuf,
    },
    /// Control the running Bamboo app UI through its local bridge (Unix socket, JSON output).
    App {
        #[command(subcommand)]
        cmd: AppCmd,
    },
}

#[derive(Subcommand)]
enum AppCmd {
    /// Check that the app bridge is reachable.
    Ping,
    /// Print the current app/live/settings snapshot.
    Status,
    /// List available capture sources and the selected one.
    Sources,
    /// Select the capture source for the next live session.
    SetSource {
        /// mic | system | app | app:<name> | <app name> | <bundle id>
        source: String,
        /// Application name when source is app / system_app.
        #[arg(long)]
        app: Option<String>,
        /// Application bundle id when source is app / system_app.
        #[arg(long)]
        bundle_id: Option<String>,
    },
    /// Start a live session, optionally selecting a source first.
    Start {
        /// Optional source: mic | system | app:<name> | <app name> | <bundle id>
        #[arg(long)]
        source: Option<String>,
        /// Application name when --source app.
        #[arg(long)]
        app: Option<String>,
        /// Application bundle id when --source app.
        #[arg(long)]
        bundle_id: Option<String>,
    },
    /// Stop the active live session (starts the finalize pass).
    Stop,
    /// Clear the board for a fresh session without touching history.
    NewSession,
    /// Print current settings.
    Settings,
    /// Patch settings with a JSON object.
    UpdateSettings {
        /// JSON object patch, e.g. '{"source_lang":"en","target_lang":"vi"}'
        #[arg(long)]
        patch: Option<String>,
        /// Read the JSON patch from stdin.
        #[arg(long)]
        patch_stdin: bool,
    },
    /// List history entries, newest first.
    History {
        /// Maximum entries to return (0 = all).
        #[arg(long, default_value_t = 50)]
        limit: usize,
        /// Only entries of this live session id.
        #[arg(long)]
        session: Option<String>,
    },
    /// Print one history entry by job id.
    Job { id: String },
    /// Submit an audio file to the app (ASR → MT → TTS).
    SubmitFile { path: String },
    /// Submit source or target text to the app (MT → TTS).
    SubmitText {
        /// Text to submit; omit or pass `-` to read UTF-8 from stdin.
        #[arg(allow_hyphen_values = true)]
        text: Option<String>,
        /// Treat text as target-language text (back-translation step).
        #[arg(long)]
        target: bool,
    },
    /// Stop app audio playback.
    StopPlayback,
    DeleteJob { id: String },
    DeleteSession { session_id: String },
    ClearHistory,
    /// Subscribe to app events as NDJSON (snapshot first, then core events).
    Watch {
        /// Comma-separated event names to include, e.g. live-state,live-update,job-update
        #[arg(long)]
        events: Option<String>,
    },
}

fn data_models() -> ModelPaths {
    ModelPaths::new()
}

fn main() -> Result<()> {
    let cli = Cli::parse();
    let socket_override = cli.socket.clone();
    match cli.cmd {
        Cmd::Models => {
            let st = model_status(&data_models());
            println!("models root: {}", st.root);
            for m in st.mt.iter().chain(st.asr_common.iter()) {
                println!("{:5} {:9.1} / {:7.1} MB  {}", if m.installed { "OK" } else { "MISS" }, m.size_mb, m.expected_mb, m.rel_path);
            }
            let installed: Vec<_> = st.asr_packs.iter().filter(|p| p.installed).collect();
            println!("ASR packs installed: {}", installed.iter().map(|p| p.id.trim_start_matches("asr-pack-")).collect::<Vec<_>>().join(", "));
            println!("TTS ready: {}  (say voices: {})", st.tts_ready, st.say_voices.len());
        }
        Cmd::PackLangs { pack } => {
            let asr = AsrService::new(data_models());
            println!("{:?}", asr.pack_langs(&pack)?);
        }
        Cmd::SayVoices { lang } => {
            let st = model_status(&data_models());
            for v in st.say_voices {
                if lang.as_ref().is_none_or(|l| &v.lang == l) {
                    println!("{}\t{}", v.name, v.locale);
                }
            }
        }
        Cmd::Tts { text, voice, out, lang } => {
            let paths = data_models();
            let t0 = Instant::now();
            if let Some(l) = &lang {
                if backend_for(l) == TtsBackend::System {
                    let voices: Vec<SayVoiceInfo> = model_status(&paths).say_voices;
                    let name = pick_say_voice(l, &voices).ok_or_else(|| anyhow!("no macOS say voice for {l}"))?;
                    let pcm = say_synthesize(&text, &name)?;
                    write_wav(&out, &pcm, TTS_RATE)?;
                    println!("say ({name}): {:.2}s audio in {:.0} ms → {}", pcm.len() as f32 / TTS_RATE as f32, t0.elapsed().as_secs_f64() * 1000.0, out.display());
                    return Ok(());
                }
            }
            let svc = TtsService::new(paths.tts_repo());
            let rx = svc.stream(&text, &voice)?;
            let mut pcm: Vec<f32> = Vec::new();
            let mut first: Option<f64> = None;
            loop {
                match rx.recv() {
                    Ok(TtsEvent::Chunk(c)) => {
                        if first.is_none() {
                            first = Some(t0.elapsed().as_secs_f64() * 1000.0);
                        }
                        pcm.extend_from_slice(&c);
                    }
                    Ok(TtsEvent::Done) => break,
                    Ok(TtsEvent::Error(e)) => return Err(anyhow!(e)),
                    Err(_) => return Err(anyhow!("TTS worker dropped")),
                }
            }
            write_wav(&out, &pcm, TTS_RATE)?;
            println!(
                "viettiny: {:.2}s audio, first chunk {:.0} ms, total {:.0} ms → {}",
                pcm.len() as f32 / TTS_RATE as f32,
                first.unwrap_or(0.0),
                t0.elapsed().as_secs_f64() * 1000.0,
                out.display()
            );
        }
        Cmd::Asr { wav, pack, lang, detect } => {
            let asr = AsrService::new(data_models());
            let mut pcm = load_pcm16k(&wav)?;
            let dur = pcm.len() as f64 / ASR_RATE as f64;
            if detect {
                let candidates: Vec<&str> = pack.split(',').collect();
                println!("tinylid: {:?}", asr.detect_language(&pcm, &candidates)?);
            }
            let t0 = Instant::now();
            let blocks = asr.transcribe(&pack, &lang, &pcm, |_b| {})?;
            let took = t0.elapsed().as_secs_f64();
            println!("[{pack}/{lang}] {:.2}s audio in {:.2}s ({:.0}x realtime)", dur, took, dur / took.max(1e-6));
            for b in &blocks {
                println!("  [{:5.2} → {:5.2}] {}", b.start, b.end, b.text);
            }
            // silence sanity for callers
            pcm.clear();
        }
        Cmd::Auto { wav } => {
            let asr = AsrService::new(data_models());
            let pcm = load_pcm16k(&wav)?;
            let dur = pcm.len() as f64 / ASR_RATE as f64;
            println!("audio: {dur:.2}s  candidates: {:?}", asr.candidates());
            let t0 = Instant::now();
            let utts = asr.detect_utterances(&pcm)?;
            println!("detect_utterances: {} in {:.0} ms", utts.len(), t0.elapsed().as_secs_f64() * 1000.0);
            for u in &utts {
                println!("  [{:5.2} → {:5.2}] {} ({})", u.start as f32 / ASR_RATE as f32, u.end as f32 / ASR_RATE as f32, u.lang, u.pack);
            }
            let t1 = Instant::now();
            let blocks = asr.transcribe_auto(&pcm, |_b| {})?;
            println!("transcribe_auto: {} blocks in {:.2}s", blocks.len(), t1.elapsed().as_secs_f64());
            for b in &blocks {
                println!("  [{:5.2} → {:5.2}] [{}] {}", b.start, b.end, b.lang, b.text);
            }
        }
        Cmd::Mt { text, to, temp, max_tokens } => {
            let paths = data_models();
            let model = paths.mt_models().into_iter().next().ok_or_else(|| anyhow!("no GGUF in {}", paths.mt_dir().display()))?;
            let to_lang = lang(&to).ok_or_else(|| anyhow!("unknown target language {to}"))?;
            let t0 = Instant::now();
            let engine = MtEngine::load(&model, 999, 6)?;
            println!("loaded {} in {:.0} ms", model.display(), t0.elapsed().as_secs_f64() * 1000.0);
            let mut params = MtParams::default();
            if let Some(t) = temp {
                params.temperature = t;
            }
            if let Some(m) = max_tokens {
                params.max_tokens = m;
            }
            let cancel = AtomicBool::new(false);
            let t1 = Instant::now();
            let mut first: Option<f64> = None;
            let out = engine.translate(&text, to_lang.en, params, &cancel, &mut |delta| {
                first.get_or_insert(t1.elapsed().as_secs_f64() * 1000.0);
                print!("{delta}");
                use std::io::Write;
                let _ = std::io::stdout().flush();
            })?;
            println!("\n--- {:.0} ms (first token {:.0} ms) ---\n{out}", t1.elapsed().as_secs_f64() * 1000.0, first.unwrap_or(0.0));
        }
        Cmd::LiveSim { wav, pack, lang, beam } => {
            use bamboo_core::asr::{new_live_session, words_to_text, Event};
            let asr = AsrService::new(data_models());
            let models = asr.load_pack(&pack)?;
            let mut session = new_live_session(&models, &lang, beam)?;
            let pcm = load_pcm16k(&wav)?;
            let dur = pcm.len() as f64 / ASR_RATE as f64;
            println!("live-sim: {:.2}s of audio, pack={pack} lang={lang} beam={beam}", dur);
            let t0 = Instant::now();
            let chunk = 1600usize; // 100 ms at 16 kHz
            let mut idx = 0;
            let mut last_partial = String::new();
            let mut handle = |ev: Event, last_partial: &mut String| match ev {
                Event::Commit(words) => {
                    let text = words_to_text(&words);
                    if !text.trim().is_empty() {
                        println!("[{:6.2}s] COMMIT: {}", t0.elapsed().as_secs_f64(), text.trim());
                    }
                    last_partial.clear();
                }
                Event::Partial { open, tail } => {
                    let mut all = open;
                    all.extend(tail);
                    let text = words_to_text(&all).trim().to_string();
                    if !text.is_empty() && text != *last_partial {
                        println!("[{:6.2}s]   partial: {}", t0.elapsed().as_secs_f64(), text);
                        *last_partial = text;
                    }
                }
                Event::Eou { at, p } => {
                    println!("[{:6.2}s]   eou at={at:.2} p={p:.2}", t0.elapsed().as_secs_f64());
                }
                Event::Replace(_) => {}
            };
            while idx < pcm.len() {
                let end = (idx + chunk).min(pcm.len());
                for ev in session.push(&pcm[idx..end]) {
                    handle(ev, &mut last_partial);
                }
                idx = end;
                let target = idx as f64 / ASR_RATE as f64;
                let elapsed = t0.elapsed().as_secs_f64();
                if target > elapsed {
                    std::thread::sleep(std::time::Duration::from_secs_f64(target - elapsed));
                }
            }
            for ev in session.finish() {
                handle(ev, &mut last_partial);
            }
            println!("live-sim done in {:.2}s wall ({:.1}x realtime)", t0.elapsed().as_secs_f64(), dur / t0.elapsed().as_secs_f64().max(1e-6));
        }
        Cmd::Pipeline { wav, src, tgt, voice, out_dir } => {
            std::fs::create_dir_all(&out_dir)?;
            let paths = data_models();
            let src_lang = lang(&src).ok_or_else(|| anyhow!("unknown source language {src}"))?;
            let tgt_lang = lang(&tgt).ok_or_else(|| anyhow!("unknown target language {tgt}"))?;
            let pack = src_lang.asr_pack.ok_or_else(|| anyhow!("no TinyASR pack for {}", src_lang.code))?;
            // 1. ASR
            let asr = AsrService::new(paths.clone());
            let pcm = load_pcm16k(&wav)?;
            let t0 = Instant::now();
            let blocks = asr.transcribe(pack, src_lang.code, &pcm, |_| {})?;
            let transcript = blocks.iter().map(|b| b.text.as_str()).collect::<Vec<_>>().join(" ");
            println!("[1/3 STT {:.0} ms] {transcript}", t0.elapsed().as_secs_f64() * 1000.0);
            if transcript.trim().is_empty() {
                return Err(anyhow!("transcript rỗng"));
            }
            // 2. MT
            let model = paths.mt_models().into_iter().next().ok_or_else(|| anyhow!("no GGUF"))?;
            let engine = MtEngine::load(&model, 999, 6)?;
            let t1 = Instant::now();
            let cancel = AtomicBool::new(false);
            let translation = engine.translate(&transcript, tgt_lang.en, MtParams::default(), &cancel, &mut |_| {})?;
            println!("[2/3 MT  {:.0} ms] {translation}", t1.elapsed().as_secs_f64() * 1000.0);
            // 3. TTS
            let t2 = Instant::now();
            let (pcm_out, sr) = if backend_for(tgt_lang.code) == TtsBackend::VietTiny {
                let svc = TtsService::new(paths.tts_repo());
                let rx = svc.stream(&translation, &voice)?;
                let mut v = Vec::new();
                loop {
                    match rx.recv()? {
                        TtsEvent::Chunk(c) => v.extend_from_slice(&c),
                        TtsEvent::Done => break,
                        TtsEvent::Error(e) => return Err(anyhow!(e)),
                    }
                }
                (v, TTS_RATE)
            } else {
                let voices = model_status(&paths).say_voices;
                let name = pick_say_voice(tgt_lang.code, &voices).ok_or_else(|| anyhow!("no say voice for {}", tgt_lang.code))?;
                (say_synthesize(&translation, &name)?, TTS_RATE)
            };
            let out_wav = out_dir.join(format!("pipeline-{}-{}.wav", src_lang.code, tgt_lang.code));
            write_wav(&out_wav, &pcm_out, sr)?;
            println!(
                "[3/3 TTS {:.0} ms] {:.2}s audio → {}",
                t2.elapsed().as_secs_f64() * 1000.0,
                pcm_out.len() as f32 / sr as f32,
                out_wav.display()
            );
            // Also keep the 16k source in the out dir for quick ASR retests
            let _ = resample(&pcm, ASR_RATE, ASR_RATE);
        }
        Cmd::App { cmd } => {
            run_app_bridge(socket_override.as_deref(), &cmd)?;
        }
    }
    Ok(())
}

// ---------------------------------------------------------------------------------------------
// Local UI bridge client (JSON Lines over Unix socket)
// ---------------------------------------------------------------------------------------------

fn bridge_socket_path(override_path: Option<&Path>) -> PathBuf {
    if let Some(p) = override_path {
        return p.to_path_buf();
    }
    if let Ok(env) = std::env::var("BAMBOO_BRIDGE_SOCKET") {
        if !env.is_empty() {
            return PathBuf::from(env);
        }
    }
    bamboo_core::paths::data_dir().join("bridge.sock")
}

fn bridge_connect(socket: &Path) -> Result<UnixStream> {
    UnixStream::connect(socket).map_err(|e| {
        anyhow!(
            "cannot connect to Bamboo app bridge at {} (is Bamboo running?): {e}",
            socket.display()
        )
    })
}

fn bridge_send(socket: &Path, request: &Value) -> Result<()> {
    let stream = bridge_connect(socket)?;
    let mut writer = stream.try_clone()?;
    let mut line = serde_json::to_string(request)?;
    line.push('\n');
    writer.write_all(line.as_bytes())?;
    writer.flush()?;
    let mut reader = BufReader::new(stream);
    let mut response = String::new();
    if reader.read_line(&mut response)? == 0 {
        return Err(anyhow!("Bamboo bridge closed the connection without a response"));
    }
    print!("{response}");
    std::io::stdout().flush()?;
    let parsed: Value = serde_json::from_str(response.trim())?;
    if parsed.get("ok").and_then(|v| v.as_bool()) == Some(false) {
        let msg = parsed
            .get("error")
            .and_then(|v| v.as_str())
            .unwrap_or("bridge command failed");
        return Err(anyhow!(msg.to_string()));
    }
    Ok(())
}

fn run_app_bridge(socket_override: Option<&Path>, cmd: &AppCmd) -> Result<()> {
    let socket = bridge_socket_path(socket_override);
    match cmd {
        AppCmd::Ping => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "ping"}))?;
        }
        AppCmd::Status => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "status"}))?;
        }
        AppCmd::Sources => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "sources"}))?;
        }
        AppCmd::SetSource { source, app, bundle_id } => {
            let mut req = json!({"id": 1, "cmd": "set_source", "source": source});
            if let Some(a) = app {
                req["app"] = json!(a);
            }
            if let Some(b) = bundle_id {
                req["bundle_id"] = json!(b);
            }
            bridge_send(&socket, &req)?;
        }
        AppCmd::Start { source, app, bundle_id } => {
            let mut req = json!({"id": 1, "cmd": "start"});
            if let Some(s) = source {
                req["source"] = json!(s);
            }
            if let Some(a) = app {
                req["app"] = json!(a);
            }
            if let Some(b) = bundle_id {
                req["bundle_id"] = json!(b);
            }
            bridge_send(&socket, &req)?;
        }
        AppCmd::Stop => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "stop"}))?;
        }
        AppCmd::NewSession => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "new_session"}))?;
        }
        AppCmd::Settings => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "settings"}))?;
        }
        AppCmd::UpdateSettings { patch, patch_stdin } => {
            let raw = if *patch_stdin {
                let mut s = String::new();
                std::io::stdin().read_to_string(&mut s)?;
                s
            } else if let Some(p) = patch {
                p.clone()
            } else {
                let mut s = String::new();
                std::io::stdin().read_to_string(&mut s)?;
                s
            };
            let patch_value: Value = serde_json::from_str(&raw)
                .map_err(|e| anyhow!("settings patch must be a JSON object: {e}"))?;
            if !patch_value.is_object() {
                return Err(anyhow!("settings patch must be a JSON object"));
            }
            bridge_send(&socket, &json!({"id": 1, "cmd": "update_settings", "patch": patch_value}))?;
        }
        AppCmd::History { limit, session } => {
            let mut req = json!({"id": 1, "cmd": "history", "limit": limit});
            if let Some(s) = session {
                req["session"] = json!(s);
            }
            bridge_send(&socket, &req)?;
        }
        AppCmd::Job { id } => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "job", "id": id}))?;
        }
        AppCmd::SubmitFile { path } => {
            let resolved = std::fs::canonicalize(path).unwrap_or_else(|_| PathBuf::from(path));
            bridge_send(
                &socket,
                &json!({"id": 1, "cmd": "submit_file", "path": resolved.display().to_string()}),
            )?;
        }
        AppCmd::SubmitText { text, target } => {
            let content = match text.as_deref() {
                None | Some("-") => {
                    let mut s = String::new();
                    std::io::stdin().read_to_string(&mut s)?;
                    s
                }
                Some(t) => t.to_string(),
            };
            bridge_send(
                &socket,
                &json!({"id": 1, "cmd": "submit_text", "text": content, "target": target}),
            )?;
        }
        AppCmd::StopPlayback => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "stop_playback"}))?;
        }
        AppCmd::DeleteJob { id } => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "delete_job", "id": id}))?;
        }
        AppCmd::DeleteSession { session_id } => {
            bridge_send(
                &socket,
                &json!({"id": 1, "cmd": "delete_session", "session_id": session_id}),
            )?;
        }
        AppCmd::ClearHistory => {
            bridge_send(&socket, &json!({"id": 1, "cmd": "clear_history"}))?;
        }
        AppCmd::Watch { events } => {
            let mut req = json!({"id": 1, "cmd": "subscribe"});
            if let Some(ev) = events {
                let list: Vec<String> = ev
                    .split(',')
                    .map(|s| s.trim().to_string())
                    .filter(|s| !s.is_empty())
                    .collect();
                req["events"] = json!(list);
            }
            let stream = bridge_connect(&socket)?;
            let mut writer = stream.try_clone()?;
            let mut line = serde_json::to_string(&req)?;
            line.push('\n');
            writer.write_all(line.as_bytes())?;
            writer.flush()?;
            let reader = BufReader::new(stream);
            for incoming in reader.lines() {
                let incoming = incoming?;
                println!("{incoming}");
                std::io::stdout().flush()?;
            }
        }
    }
    Ok(())
}
