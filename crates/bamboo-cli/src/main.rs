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
use std::path::PathBuf;
use std::sync::atomic::AtomicBool;
use std::time::Instant;

#[derive(Parser)]
#[command(name = "bamboo-cli", about = "Bamboo Live Translation engine playground")]
struct Cli {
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
}

fn data_models() -> ModelPaths {
    ModelPaths::new()
}

fn main() -> Result<()> {
    let cli = Cli::parse();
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
    }
    Ok(())
}
