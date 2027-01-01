//! Bamboo MCP server (stdio, JSON-RPC 2.0 / newline-delimited).
//!
//! Exposes Bamboo's on-device engines (TinyASR, Hy-MT2, VietTiny-TTS / macOS say) as MCP tools.
//! Runs standalone in its own process, shares models/settings directory with the app
//! (`BAMBOO_DATA_DIR` or `~/Library/Application Support/com.bamboo.livetranslation`), and does not
//! require the app to be running. All inference is local; no network access.

use anyhow::{anyhow, Context, Result};
use bamboo_core::asr::AsrService;
use bamboo_core::audio::{load_pcm16k, write_wav, ASR_RATE, TTS_RATE};
use bamboo_core::langs::{lang, TtsBackend, LANGS, VIETVOICES};
use bamboo_core::mt::{translate_long, MtEngine, MtParams};
use bamboo_core::paths::{model_status, say_voices, ModelPaths};
use bamboo_core::tts::{pick_say_voice, say_synthesize, TtsEvent, TtsService};
use serde_json::{json, Value};
use std::io::{BufRead, Write};
use std::path::{Path, PathBuf};
use std::sync::atomic::AtomicBool;
use std::time::Instant;

const FALLBACK_PROTOCOL: &str = "2024-11-05";

fn ms_of(seconds: f32) -> u64 {
    (seconds.max(0.0) as f64 * 1000.0).round() as u64
}

fn expand_tilde(path: &str) -> PathBuf {
    if path == "~" {
        if let Ok(home) = std::env::var("HOME") {
            return PathBuf::from(home);
        }
    }
    if let Some(rest) = path.strip_prefix("~/") {
        if let Ok(home) = std::env::var("HOME") {
            return PathBuf::from(home).join(rest);
        }
    }
    PathBuf::from(path)
}

fn resolve_input_path(raw: &str) -> Result<PathBuf> {
    let p = expand_tilde(raw.trim());
    if p.as_os_str().is_empty() {
        return Err(anyhow!("path is empty"));
    }
    let p = if p.is_absolute() {
        p
    } else {
        std::env::current_dir().context("current directory")?.join(p)
    };
    if !p.is_file() {
        return Err(anyhow!("audio file not found: {}", p.display()));
    }
    Ok(p)
}

fn resolve_output_path(raw: &str) -> Result<PathBuf> {
    let p = expand_tilde(raw.trim());
    if p.as_os_str().is_empty() {
        return Err(anyhow!("out_path is empty"));
    }
    let p = if p.is_absolute() {
        p
    } else {
        std::env::current_dir().context("current directory")?.join(p)
    };
    if let Some(parent) = p.parent() {
        std::fs::create_dir_all(parent).with_context(|| format!("create output directory {}", parent.display()))?;
    }
    Ok(p)
}

// ---------------------------------------------------------------------------------------------
// Tool argument helpers
// ---------------------------------------------------------------------------------------------

fn req_str(args: &Value, key: &str) -> Result<String> {
    match args.get(key) {
        Some(Value::String(s)) if !s.trim().is_empty() => Ok(s.clone()),
        Some(Value::String(_)) => Err(anyhow!("argument '{key}' is empty")),
        Some(_) => Err(anyhow!("argument '{key}' must be a string")),
        None => Err(anyhow!("missing required argument '{key}'")),
    }
}

fn opt_str(args: &Value, key: &str) -> Result<Option<String>> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(Value::String(s)) => Ok(Some(s.clone())),
        Some(_) => Err(anyhow!("argument '{key}' must be a string")),
    }
}

fn opt_str_any(args: &Value, keys: &[&str]) -> Result<Option<String>> {
    for key in keys {
        if let Some(v) = opt_str(args, key)? {
            if !v.trim().is_empty() {
                return Ok(Some(v));
            }
        }
    }
    Ok(None)
}

fn opt_f64(args: &Value, key: &str) -> Result<Option<f64>> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(v) => v
            .as_f64()
            .map(Some)
            .ok_or_else(|| anyhow!("argument '{key}' must be a number")),
    }
}

fn opt_usize(args: &Value, key: &str) -> Result<Option<usize>> {
    match args.get(key) {
        None | Some(Value::Null) => Ok(None),
        Some(v) => {
            let n = v
                .as_u64()
                .ok_or_else(|| anyhow!("argument '{key}' must be a non-negative integer"))?;
            Ok(Some(n as usize))
        }
    }
}

// ---------------------------------------------------------------------------------------------
// Server / tools
// ---------------------------------------------------------------------------------------------

struct TranscribeOutcome {
    transcript: String,
    segments: Vec<Value>,
    languages: Vec<String>,
    duration_ms: u64,
    elapsed_ms: u64,
}

struct TranslateOutcome {
    translation: String,
    target_lang: String,
    target_language_en: String,
    elapsed_ms: u64,
}

struct SynthOutcome {
    out_path: String,
    backend: &'static str,
    voice: String,
    language: String,
    duration_ms: u64,
    elapsed_ms: u64,
}

struct BambooServer {
    paths: ModelPaths,
    asr: AsrService,
    tts: TtsService,
    mt: Option<MtEngine>,
    mt_path: Option<PathBuf>,
    mt_threads: i32,
}

impl BambooServer {
    fn new() -> Self {
        let paths = ModelPaths::new();
        let asr = AsrService::new(paths.clone());
        let tts = TtsService::new(paths.tts_repo());
        let mt_threads = std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(6)
            .saturating_sub(2)
            .clamp(2, 6) as i32;
        Self { paths, asr, tts, mt: None, mt_path: None, mt_threads }
    }

    fn mt_model_path(&self) -> Result<PathBuf> {
        self.paths.mt_models().into_iter().next().ok_or_else(|| {
            anyhow!(
                "No Hy-MT2 GGUF model found in {}. Download models in the Bamboo app (Models) or copy them there.",
                self.paths.mt_dir().display()
            )
        })
    }

    fn ensure_mt(&mut self) -> Result<&MtEngine> {
        let path = self.mt_model_path()?;
        let needs_load = self.mt_path.as_deref() != Some(path.as_path()) || self.mt.is_none();
        if needs_load {
            let engine = MtEngine::load(&path, 999, self.mt_threads)
                .with_context(|| format!("load translation model {}", path.display()))?;
            self.mt = Some(engine);
            self.mt_path = Some(path);
        }
        Ok(self.mt.as_ref().expect("MT engine loaded"))
    }

    fn status(&self) -> Result<Value> {
        let st = model_status(&self.paths);
        let languages: Vec<Value> = LANGS
            .iter()
            .map(|l| {
                json!({
                    "code": l.code,
                    "en": l.en,
                    "native": l.native,
                    "asr_pack": l.asr_pack,
                    "tts": match l.tts { TtsBackend::VietTiny => "viettiny", TtsBackend::System => "say" },
                })
            })
            .collect();
        let voices: Vec<Value> = VIETVOICES
            .iter()
            .map(|v| {
                json!({
                    "id": v.id,
                    "name": v.name,
                    "gender": v.gender,
                    "region": v.region,
                })
            })
            .collect();
        Ok(json!({
            "data_dir": bamboo_core::paths::data_dir().display().to_string(),
            "models_root": st.root,
            "mt_models": st.mt,
            "asr_packs": st.asr_packs,
            "asr_common": st.asr_common,
            "tts_ready": st.tts_ready,
            "tts_models": st.tts,
            "say_voices": st.say_voices,
            "languages": languages,
            "viettiny_voices": voices,
        }))
    }

    fn transcribe_inner(&self, path: &Path, language: &str) -> Result<TranscribeOutcome> {
        let pcm = load_pcm16k(path).with_context(|| format!("decode audio {}", path.display()))?;
        if pcm.is_empty() {
            return Err(anyhow!("audio file is empty or could not be decoded: {}", path.display()));
        }
        let duration_ms = (pcm.len() as u64 * 1000) / ASR_RATE as u64;
        let t0 = Instant::now();
        let want = language.trim();
        let mut segments: Vec<Value> = Vec::new();
        let mut languages: Vec<String> = Vec::new();
        let transcript: String;
        if want.eq_ignore_ascii_case("auto") || want.is_empty() {
            let blocks = self
                .asr
                .transcribe_auto(&pcm, |_| {})
                .map_err(|e| anyhow!("automatic transcription failed: {e:#}"))?;
            for b in &blocks {
                if !languages.contains(&b.lang) {
                    languages.push(b.lang.clone());
                }
                segments.push(json!({
                    "start_ms": ms_of(b.start),
                    "end_ms": ms_of(b.end.max(b.start)),
                    "lang": b.lang,
                    "text": b.text,
                }));
            }
            transcript = blocks
                .iter()
                .map(|b| b.text.trim())
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join(" ");
        } else {
            let l = lang(want).ok_or_else(|| {
                anyhow!("unknown language code '{want}'; call bamboo_status to list supported language codes")
            })?;
            let pack = l.asr_pack.ok_or_else(|| {
                anyhow!(
                    "TinyASR has no recognition pack for language '{}' ({}); use another language or 'auto'",
                    l.code,
                    l.native
                )
            })?;
            if !self.paths.asr_pack_installed(pack) {
                return Err(anyhow!(
                    "TinyASR pack '{pack}' for language '{}' is not installed; download it in the Bamboo app Models page",
                    l.code
                ));
            }
            let blocks = self
                .asr
                .transcribe(pack, l.code, &pcm, |_| {})
                .map_err(|e| anyhow!("transcription failed ({pack}/{}): {e:#}", l.code))?;
            languages.push(l.code.to_string());
            for b in &blocks {
                segments.push(json!({
                    "start_ms": ms_of(b.start),
                    "end_ms": ms_of(b.end.max(b.start)),
                    "text": b.text,
                }));
            }
            transcript = blocks
                .iter()
                .map(|b| b.text.trim())
                .filter(|s| !s.is_empty())
                .collect::<Vec<_>>()
                .join(" ");
        }
        Ok(TranscribeOutcome {
            transcript,
            segments,
            languages,
            duration_ms,
            elapsed_ms: t0.elapsed().as_millis() as u64,
        })
    }

    fn translate_inner(
        &mut self,
        text: &str,
        target_code: &str,
        temperature: Option<f64>,
        max_tokens: Option<usize>,
    ) -> Result<TranslateOutcome> {
        let text = text.trim();
        if text.is_empty() {
            return Err(anyhow!("text is empty"));
        }
        let l = lang(target_code.trim()).ok_or_else(|| {
            anyhow!(
                "unknown target language '{}'; call bamboo_status to list supported language codes",
                target_code
            )
        })?;
        let mut params = MtParams::default();
        if let Some(t) = temperature {
            if !(0.0..=1.5).contains(&t) {
                return Err(anyhow!("temperature must be between 0 and 1.5"));
            }
            params.temperature = t as f32;
        }
        if let Some(m) = max_tokens {
            if !(64..=4096).contains(&m) {
                return Err(anyhow!("max_tokens must be between 64 and 4096"));
            }
            params.max_tokens = m;
        }
        let t0 = Instant::now();
        let cancel = AtomicBool::new(false);
        let engine = self.ensure_mt()?;
        let translation = translate_long(engine, text, l.en, params, &cancel, &mut |_| {})
            .map_err(|e| anyhow!("translation failed: {e:#}"))?;
        let elapsed_ms = t0.elapsed().as_millis() as u64;
        if translation.trim().is_empty() {
            return Err(anyhow!("translation model returned empty text"));
        }
        Ok(TranslateOutcome {
            translation,
            target_lang: l.code.to_string(),
            target_language_en: l.en.to_string(),
            elapsed_ms,
        })
    }

    fn synthesize_inner(
        &self,
        text: &str,
        out_path: &Path,
        target_code: &str,
        voice_arg: Option<&str>,
    ) -> Result<SynthOutcome> {
        let text = text.trim();
        if text.is_empty() {
            return Err(anyhow!("text is empty"));
        }
        let l = lang(target_code.trim()).ok_or_else(|| {
            anyhow!(
                "unknown language '{}'; call bamboo_status to list supported language codes",
                target_code
            )
        })?;
        let t0 = Instant::now();
        let (pcm, backend, voice) = match l.tts {
            TtsBackend::VietTiny => {
                if !self.paths.tts_ready() {
                    return Err(anyhow!(
                        "VietTiny-TTS models are not installed; download them in the Bamboo app Models page"
                    ));
                }
                let voice = voice_arg.unwrap_or("hai_dang").trim();
                let voice = if voice.is_empty() { "hai_dang" } else { voice };
                if bamboo_core::langs::viet_voice(voice).is_none() {
                    let ids = VIETVOICES.iter().map(|v| v.id).collect::<Vec<_>>().join(", ");
                    return Err(anyhow!("unknown VietTiny voice '{voice}'; available voices: {ids}"));
                }
                let rx = self.tts.stream(text, voice).map_err(|e| anyhow!("{e:#}"))?;
                let mut pcm: Vec<f32> = Vec::new();
                loop {
                    match rx.recv() {
                        Ok(TtsEvent::Chunk(c)) => pcm.extend_from_slice(&c),
                        Ok(TtsEvent::Done) => break,
                        Ok(TtsEvent::Error(e)) => return Err(anyhow!("TTS failed: {e}")),
                        Err(_) => return Err(anyhow!("TTS worker stopped unexpectedly")),
                    }
                }
                if pcm.is_empty() {
                    return Err(anyhow!("TTS produced no audio (text may be unreadable)"));
                }
                (pcm, "viettiny", voice.to_string())
            }
            TtsBackend::System => {
                let voices = say_voices();
                let name = pick_say_voice(l.code, &voices).ok_or_else(|| {
                    anyhow!(
                        "No macOS say voice installed for {} ({}); add the voice in System Settings → Accessibility → Spoken Content",
                        l.code,
                        l.native
                    )
                })?;
                let pcm = say_synthesize(text, &name).map_err(|e| anyhow!("say synthesis failed: {e:#}"))?;
                if pcm.is_empty() {
                    return Err(anyhow!("system TTS produced no audio"));
                }
                (pcm, "say", name)
            }
        };
        let duration_ms = (pcm.len() as u64 * 1000) / TTS_RATE as u64;
        write_wav(out_path, &pcm, TTS_RATE)
            .with_context(|| format!("write WAV {}", out_path.display()))?;
        Ok(SynthOutcome {
            out_path: out_path.display().to_string(),
            backend,
            voice,
            language: l.code.to_string(),
            duration_ms,
            elapsed_ms: t0.elapsed().as_millis() as u64,
        })
    }

    fn call_tool(&mut self, name: &str, args: &Value) -> Result<Value> {
        match name {
            "bamboo_status" => self.status(),
            "bamboo_transcribe" => {
                let path = resolve_input_path(&req_str(args, "path")?)?;
                let language = opt_str_any(args, &["language", "source_lang"])?.unwrap_or_else(|| "auto".to_string());
                let out = self.transcribe_inner(&path, &language)?;
                Ok(json!({
                    "path": path.display().to_string(),
                    "language": if language.trim().is_empty() { "auto" } else { language.as_str() },
                    "detected_languages": out.languages,
                    "duration_ms": out.duration_ms,
                    "elapsed_ms": out.elapsed_ms,
                    "transcript": out.transcript,
                    "segments": out.segments,
                }))
            }
            "bamboo_translate" => {
                let text = req_str(args, "text")?;
                let target = opt_str_any(args, &["target_lang", "to"])?
                    .ok_or_else(|| anyhow!("missing required argument 'target_lang'"))?;
                let temp = opt_f64(args, "temperature")?;
                let max_tokens = opt_usize(args, "max_tokens")?;
                let out = self.translate_inner(&text, &target, temp, max_tokens)?;
                Ok(json!({
                    "translation": out.translation,
                    "target_lang": out.target_lang,
                    "target_language_en": out.target_language_en,
                    "elapsed_ms": out.elapsed_ms,
                    "chars": out.translation.chars().count(),
                }))
            }
            "bamboo_synthesize" => {
                let text = req_str(args, "text")?;
                let out_path = resolve_output_path(&req_str(args, "out_path")?)?;
                let language = opt_str_any(args, &["language", "target_lang"])?.unwrap_or_else(|| "vi".to_string());
                let voice = opt_str(args, "voice")?;
                let out = self.synthesize_inner(&text, &out_path, &language, voice.as_deref())?;
                Ok(json!({
                    "out_path": out.out_path,
                    "backend": out.backend,
                    "voice": out.voice,
                    "language": out.language,
                    "duration_ms": out.duration_ms,
                    "elapsed_ms": out.elapsed_ms,
                    "sample_rate": TTS_RATE,
                }))
            }
            "bamboo_pipeline" => {
                let path = resolve_input_path(&req_str(args, "path")?)?;
                let out_path = resolve_output_path(&req_str(args, "out_path")?)?;
                let target = opt_str_any(args, &["target_lang", "to"])?
                    .ok_or_else(|| anyhow!("missing required argument 'target_lang'"))?;
                let source = opt_str_any(args, &["source_lang", "language"])?.unwrap_or_else(|| "auto".to_string());
                let voice = opt_str(args, "voice")?;
                let temp = opt_f64(args, "temperature")?;
                let max_tokens = opt_usize(args, "max_tokens")?;
                let t_all = Instant::now();
                let tr = self.transcribe_inner(&path, &source)?;
                if tr.transcript.trim().is_empty() {
                    return Err(anyhow!("transcription returned empty text (no speech recognized)"));
                }
                let mt = self.translate_inner(&tr.transcript, &target, temp, max_tokens)?;
                let syn = self.synthesize_inner(&mt.translation, &out_path, &target, voice.as_deref())?;
                Ok(json!({
                    "path": path.display().to_string(),
                    "out_path": syn.out_path,
                    "source_lang": source,
                    "detected_languages": tr.languages,
                    "target_lang": mt.target_lang,
                    "target_language_en": mt.target_language_en,
                    "voice": syn.voice,
                    "tts_backend": syn.backend,
                    "transcript": tr.transcript,
                    "translation": mt.translation,
                    "segments": tr.segments,
                    "audio_duration_ms": syn.duration_ms,
                    "sample_rate": TTS_RATE,
                    "timings": {
                        "transcribe_ms": tr.elapsed_ms,
                        "translate_ms": mt.elapsed_ms,
                        "synthesize_ms": syn.elapsed_ms,
                    },
                    "elapsed_ms": t_all.elapsed().as_millis() as u64,
                }))
            }
            _ => Err(anyhow!("unknown tool: {name}")),
        }
    }
}

fn tool_definitions() -> Value {
    json!([
        {
            "name": "bamboo_status",
            "description": "Inspect Bamboo on-device models and capabilities: data directory, installed/missing Hy-MT2 GGUF, TinyASR packs, VAD/LID, VietTiny-TTS readiness, supported language codes and VietTiny voice ids.",
            "inputSchema": {
                "type": "object",
                "properties": {},
                "additionalProperties": false
            }
        },
        {
            "name": "bamboo_transcribe",
            "description": "Transcribe an audio file (WAV/MP3/M4A/FLAC/OGG/MP4) fully on-device with TinyASR. Uses automatic per-utterance language detection when language='auto' (default) or a fixed language code from bamboo_status (e.g. 'en', 'vi'). Returns transcript and timed segments.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Path to the audio file (absolute, or relative to the MCP server working directory; ~ is expanded)."
                    },
                    "language": {
                        "type": "string",
                        "description": "Language code (e.g. 'en', 'vi') or 'auto' (default)."
                    }
                },
                "required": ["path"],
                "additionalProperties": false
            }
        },
        {
            "name": "bamboo_translate",
            "description": "Translate text into one of 38 languages fully on-device with Hy-MT2. Long text is split into chunks automatically.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": {
                        "type": "string",
                        "description": "Source text to translate."
                    },
                    "target_lang": {
                        "type": "string",
                        "description": "Target language code from bamboo_status (e.g. 'vi', 'en', 'ja')."
                    },
                    "temperature": {
                        "type": "number",
                        "description": "Sampling temperature 0..1.5 (default 0.7; 0 = greedy)."
                    },
                    "max_tokens": {
                        "type": "integer",
                        "description": "Maximum generated tokens 64..4096 (default 2048)."
                    }
                },
                "required": ["text", "target_lang"],
                "additionalProperties": false
            }
        },
        {
            "name": "bamboo_synthesize",
            "description": "Synthesize speech to a WAV file on-device. Vietnamese/English use VietTiny-TTS (24 voices; default hai_dang), other target languages use installed macOS say voices.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "text": {
                        "type": "string",
                        "description": "Text to speak."
                    },
                    "out_path": {
                        "type": "string",
                        "description": "Output WAV path (parent directories are created)."
                    },
                    "language": {
                        "type": "string",
                        "description": "Language code of the text (default 'vi')."
                    },
                    "voice": {
                        "type": "string",
                        "description": "VietTiny voice id from bamboo_status.viettiny_voices (default 'hai_dang'); ignored for macOS say languages."
                    }
                },
                "required": ["text", "out_path"],
                "additionalProperties": false
            }
        },
        {
            "name": "bamboo_pipeline",
            "description": "Full on-device file pipeline: transcribe an audio file (fixed language or auto-detect) → translate → synthesize dubbed speech to a WAV file. Returns transcript, translation, timed segments, timings and the output path.",
            "inputSchema": {
                "type": "object",
                "properties": {
                    "path": {
                        "type": "string",
                        "description": "Input audio file path."
                    },
                    "out_path": {
                        "type": "string",
                        "description": "Output dubbed WAV path (parent directories are created)."
                    },
                    "target_lang": {
                        "type": "string",
                        "description": "Target language code from bamboo_status."
                    },
                    "source_lang": {
                        "type": "string",
                        "description": "Source language code, or 'auto' (default) for per-utterance language detection."
                    },
                    "voice": {
                        "type": "string",
                        "description": "VietTiny voice id for vi/en targets (default 'hai_dang')."
                    },
                    "temperature": {
                        "type": "number",
                        "description": "Translation sampling temperature 0..1.5 (default 0.7)."
                    },
                    "max_tokens": {
                        "type": "integer",
                        "description": "Maximum translation tokens 64..4096 (default 2048)."
                    }
                },
                "required": ["path", "target_lang", "out_path"],
                "additionalProperties": false
            }
        }
    ])
}

fn known_tool(name: &str) -> bool {
    matches!(
        name,
        "bamboo_status" | "bamboo_transcribe" | "bamboo_translate" | "bamboo_synthesize" | "bamboo_pipeline"
    )
}

// ---------------------------------------------------------------------------------------------
// JSON-RPC / MCP stdio loop
// ---------------------------------------------------------------------------------------------

fn rpc_result(id: Value, result: Value) -> Value {
    json!({ "jsonrpc": "2.0", "id": id, "result": result })
}

fn rpc_error(id: Value, code: i64, message: impl Into<String>) -> Value {
    json!({
        "jsonrpc": "2.0",
        "id": id,
        "error": { "code": code, "message": message.into() }
    })
}

fn handle_message(server: &mut BambooServer, msg: &Value) -> Option<Value> {
    if !msg.is_object() {
        return Some(rpc_error(Value::Null, -32600, "Invalid Request"));
    }
    let id = msg.get("id").cloned();
    let Some(method) = msg.get("method").and_then(|v| v.as_str()) else {
        // Responses from the client or malformed requests without a method: ignore notifications,
        // answer requests with Invalid Request.
        return id.map(|id| rpc_error(id, -32600, "Invalid Request"));
    };
    // Notifications have no id and must not receive a response.
    let Some(id) = id else {
        return None;
    };
    match method {
        "initialize" => {
            let requested = msg
                .pointer("/params/protocolVersion")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .unwrap_or(FALLBACK_PROTOCOL);
            Some(rpc_result(
                id,
                json!({
                    "protocolVersion": requested,
                    "capabilities": { "tools": {} },
                    "serverInfo": {
                        "name": "bamboo",
                        "version": env!("CARGO_PKG_VERSION"),
                    },
                    "instructions": "Bamboo runs speech recognition (TinyASR), translation (Hy-MT2, 38 languages) and speech synthesis (VietTiny-TTS / macOS say) fully on-device. Start with bamboo_status to see installed models, supported language codes and voice ids. Use bamboo_transcribe for audio files, bamboo_translate for text, bamboo_synthesize for WAV speech, or bamboo_pipeline for audio -> transcript -> translation -> dubbed WAV."
                }),
            ))
        }
        "ping" => Some(rpc_result(id, json!({}))),
        "tools/list" => Some(rpc_result(id, json!({ "tools": tool_definitions() }))),
        "tools/call" => {
            let params = msg.get("params");
            let Some(name) = params.and_then(|p| p.get("name")).and_then(|v| v.as_str()) else {
                return Some(rpc_error(id, -32602, "Invalid params: missing tool name"));
            };
            if !known_tool(name) {
                return Some(rpc_error(id, -32602, format!("Unknown tool: {name}")));
            }
            let args = params
                .and_then(|p| p.get("arguments"))
                .cloned()
                .unwrap_or_else(|| json!({}));
            if !args.is_object() && !args.is_null() {
                return Some(rpc_error(id, -32602, "Invalid params: arguments must be an object"));
            }
            let args = if args.is_null() { json!({}) } else { args };
            match server.call_tool(name, &args) {
                Ok(value) => {
                    let text = serde_json::to_string_pretty(&value).unwrap_or_else(|_| value.to_string());
                    Some(rpc_result(
                        id,
                        json!({
                            "content": [{ "type": "text", "text": text }],
                            "isError": false,
                        }),
                    ))
                }
                Err(e) => {
                    let text = format!("{e:#}");
                    Some(rpc_result(
                        id,
                        json!({
                            "content": [{ "type": "text", "text": text }],
                            "isError": true,
                        }),
                    ))
                }
            }
        }
        other => Some(rpc_error(id, -32601, format!("Method not found: {other}"))),
    }
}

fn write_message(out: &mut impl Write, msg: &Value) -> Result<()> {
    let text = serde_json::to_string(msg)?;
    writeln!(out, "{text}")?;
    out.flush()?;
    Ok(())
}

fn run() -> Result<()> {
    let stdin = std::io::stdin();
    let stdout = std::io::stdout();
    let mut out = stdout.lock();
    let mut server = BambooServer::new();
    for line in stdin.lock().lines() {
        let line = line.context("read stdin")?;
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let value: Value = match serde_json::from_str(trimmed) {
            Ok(v) => v,
            Err(e) => {
                write_message(&mut out, &rpc_error(Value::Null, -32700, format!("Parse error: {e}")))?;
                continue;
            }
        };
        if let Some(batch) = value.as_array() {
            let mut responses: Vec<Value> = Vec::new();
            for item in batch {
                if let Some(resp) = handle_message(&mut server, item) {
                    responses.push(resp);
                }
            }
            if !responses.is_empty() {
                write_message(&mut out, &Value::Array(responses))?;
            }
        } else if let Some(resp) = handle_message(&mut server, &value) {
            write_message(&mut out, &resp)?;
        }
    }
    Ok(())
}

fn main() {
    if let Err(e) = run() {
        eprintln!("bamboo-mcp: {e:#}");
        std::process::exit(1);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tool_schema_lists_all_tools() {
        let defs = tool_definitions();
        let arr = defs.as_array().unwrap();
        assert_eq!(arr.len(), 5);
        for name in ["bamboo_status", "bamboo_transcribe", "bamboo_translate", "bamboo_synthesize", "bamboo_pipeline"] {
            assert!(arr.iter().any(|t| t["name"] == name));
            assert!(known_tool(name));
        }
    }

    #[test]
    fn initialize_and_tools_list() {
        let mut server = BambooServer::new();
        let init = json!({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"test","version":"1"}}});
        let resp = handle_message(&mut server, &init).unwrap();
        assert_eq!(resp["result"]["protocolVersion"], "2025-06-18");
        assert!(resp["result"]["capabilities"]["tools"].is_object());
        let notification = json!({"jsonrpc":"2.0","method":"notifications/initialized"});
        assert!(handle_message(&mut server, &notification).is_none());
        let list = json!({"jsonrpc":"2.0","id":2,"method":"tools/list"});
        let resp = handle_message(&mut server, &list).unwrap();
        assert_eq!(resp["result"]["tools"].as_array().unwrap().len(), 5);
    }

    #[test]
    fn unknown_tool_and_method_errors() {
        let mut server = BambooServer::new();
        let call = json!({"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"nope","arguments":{}}});
        let resp = handle_message(&mut server, &call).unwrap();
        assert_eq!(resp["error"]["code"], -32602);
        let other = json!({"jsonrpc":"2.0","id":4,"method":"bogus"});
        let resp = handle_message(&mut server, &other).unwrap();
        assert_eq!(resp["error"]["code"], -32601);
        let parse = rpc_error(Value::Null, -32700, "x");
        assert_eq!(parse["error"]["code"], -32700);
    }
}
