//! Where models and app data live on disk, plus integrity/availability helpers.

use anyhow::{anyhow, Context, Result};
use flate2::read::GzDecoder;
use serde::Serialize;
use std::collections::HashMap;
use std::fs;
use std::io;
use std::path::{Path, PathBuf};

pub const APP_ID: &str = "com.bamboo.livetranslation";
pub const DEFAULT_MT_FILE: &str = "Hy-MT2-1.8B-Q4_K_M.gguf";

/// `~/Library/Application Support/com.bamboo.livetranslation` (override: `BAMBOO_DATA_DIR`).
pub fn data_dir() -> PathBuf {
    if let Ok(d) = std::env::var("BAMBOO_DATA_DIR") {
        if !d.trim().is_empty() {
            return PathBuf::from(d);
        }
    }
    let home = std::env::var("HOME").unwrap_or_else(|_| ".".to_string());
    PathBuf::from(home).join("Library/Application Support").join(APP_ID)
}

#[derive(Clone, Debug)]
pub struct ModelPaths {
    pub root: PathBuf,
}

impl ModelPaths {
    pub fn new() -> Self {
        Self { root: data_dir().join("models") }
    }

    pub fn from_root(root: impl Into<PathBuf>) -> Self {
        Self { root: root.into() }
    }

    // ---------- MT ----------
    pub fn mt_dir(&self) -> PathBuf {
        self.root.join("mt")
    }
    pub fn default_mt_path(&self) -> PathBuf {
        self.mt_dir().join(DEFAULT_MT_FILE)
    }
    /// All GGUF files dropped into `models/mt` (the default one first).
    pub fn mt_models(&self) -> Vec<PathBuf> {
        let mut found: Vec<(String, u64, PathBuf)> = Vec::new();
        if let Ok(rd) = fs::read_dir(self.mt_dir()) {
            for e in rd.flatten() {
                let p = e.path();
                if p.extension().and_then(|s| s.to_str()).is_some_and(|s| s.eq_ignore_ascii_case("gguf")) {
                    let size = e.metadata().map(|m| m.len()).unwrap_or(0);
                    if size > 1024 * 1024 {
                        let name = p.file_name().and_then(|s| s.to_str()).unwrap_or_default().to_string();
                        found.push((name, size, p));
                    }
                }
            }
        }
        found.sort_by(|a, b| {
            let ad = a.0 == DEFAULT_MT_FILE;
            let bd = b.0 == DEFAULT_MT_FILE;
            bd.cmp(&ad).then(a.0.cmp(&b.0))
        });
        found.into_iter().map(|(_, _, p)| p).collect()
    }

    // ---------- ASR ----------
    pub fn asr_dir(&self) -> PathBuf {
        self.root.join("asr")
    }
    pub fn asr_unpacked_dir(&self) -> PathBuf {
        self.asr_dir().join("unpacked")
    }
    pub fn asr_pack_gz(&self, pack: &str) -> PathBuf {
        self.asr_dir().join(format!("{pack}.tzf.gz"))
    }
    pub fn asr_pack_installed(&self, pack: &str) -> bool {
        self.asr_pack_gz(pack).is_file()
    }
    pub fn asr_unpacked_from_gz(&self, _gz_name: &str, out_name: &str) -> PathBuf {
        self.asr_unpacked_dir().join(out_name)
    }
    pub fn vad_gz(&self) -> PathBuf {
        self.asr_dir().join("silero_vad.onnx.gz")
    }
    pub fn para_gz(&self) -> PathBuf {
        self.asr_dir().join("tinypar.tpar.gz")
    }
    pub fn lid_gz(&self) -> PathBuf {
        self.asr_dir().join("tinylid.bin.gz")
    }
    /// 3D-Speaker CAM++ ONNX model (speaker embeddings / diarization).
    pub fn spk_model(&self) -> PathBuf {
        self.asr_dir().join("speaker-embedding.onnx")
    }
    pub fn spk_ready(&self) -> bool {
        self.spk_model().metadata().map(|m| m.len() > 1024 * 1024).unwrap_or(false)
    }

    // ---------- TTS ----------
    /// VietTiny-TTS "repo" folder (contains `models/viettiny`, `web` and `examples/native/bridge.js`).
    pub fn tts_repo(&self) -> PathBuf {
        self.root.join("tts")
    }
    pub fn tts_ready(&self) -> bool {
        let r = self.tts_repo();
        r.join("models/viettiny/viettiny_int8.onnx").is_file()
            && r.join("models/viettiny/viettiny_rhythm.onnx").is_file()
            && r.join("models/viettiny/vocab.json").is_file()
            && r.join("web/g2p.js").is_file()
            && r.join("web/lexicon.txt.gz").is_file()
            && r.join("examples/native/bridge.js").is_file()
    }

    // ---------- output audio ----------
    pub fn audio_dir(&self) -> PathBuf {
        data_dir().join("audio")
    }
}

/// Decompress a `.gz` file to `out` (atomically, via a temp file). Skips when `out` already exists and is non-empty.
pub fn unpack_gz(gz: &Path, out: &Path) -> Result<PathBuf> {
    if out.is_file() && fs::metadata(out).map(|m| m.len() > 0).unwrap_or(false) {
        return Ok(out.to_path_buf());
    }
    if !gz.is_file() {
        return Err(anyhow!("missing model file: {}", gz.display()));
    }
    if let Some(parent) = out.parent() {
        fs::create_dir_all(parent).with_context(|| format!("create {}", parent.display()))?;
    }
    let tmp = out.with_extension(format!(
        "{}.part",
        out.extension().and_then(|s| s.to_str()).unwrap_or("tmp")
    ));
    let mut input = GzDecoder::new(io::BufReader::new(fs::File::open(gz).with_context(|| format!("open {}", gz.display()))?));
    let mut output = fs::File::create(&tmp).with_context(|| format!("create {}", tmp.display()))?;
    io::copy(&mut input, &mut output).with_context(|| format!("decompress {}", gz.display()))?;
    drop(output);
    fs::rename(&tmp, out).with_context(|| format!("rename {}", out.display()))?;
    Ok(out.to_path_buf())
}

pub fn file_mb(path: &Path) -> f64 {
    fs::metadata(path).map(|m| m.len() as f64 / (1024.0 * 1024.0)).unwrap_or(0.0)
}

// ---------- status snapshots ----------

#[derive(Clone, Debug, Serialize)]
pub struct ModelFile {
    pub id: String,
    pub label: String,
    pub filename: String,
    /// Where to download it from (Hugging Face `resolve` URL).
    pub url: String,
    /// Where it is stored, relative to the models root (for display).
    pub rel_path: String,
    pub installed: bool,
    pub size_mb: f64,
    pub expected_mb: f64,
}

#[derive(Clone, Debug, Serialize)]
pub struct ModelStatus {
    pub root: String,
    pub mt: Vec<ModelFile>,
    pub asr_packs: Vec<ModelFile>,
    pub asr_common: Vec<ModelFile>,
    pub tts: ModelFile,
    pub tts_ready: bool,
    pub say_voices: Vec<SayVoiceInfo>,
}

#[derive(Clone, Debug, Serialize)]
pub struct SayVoiceInfo {
    pub name: String,
    pub locale: String,
    pub lang: String,
}

pub const HF: &str = "https://huggingface.co";

pub fn mt_downloads() -> Vec<(&'static str, &'static str, &'static str, f64)> {
    // (id, label, filename, expected MiB)
    vec![
        ("mt-1.8b-q4", "Hy-MT2 1.8B · Q4_K_M (khuyến nghị)", "Hy-MT2-1.8B-Q4_K_M.gguf", 1080.5),
        ("mt-1.8b-q6", "Hy-MT2 1.8B · Q6_K", "Hy-MT2-1.8B-Q6_K.gguf", 1406.5),
        ("mt-1.8b-q8", "Hy-MT2 1.8B · Q8_0", "Hy-MT2-1.8B-Q8_0.gguf", 1820.1),
    ]
}

pub fn mt_url(filename: &str) -> String {
    format!("{HF}/tencent/Hy-MT2-1.8B-GGUF/resolve/main/{filename}?download=true")
}

pub fn asr_url(filename: &str) -> String {
    format!("{HF}/TelegramMessenger/TinyASR/resolve/main/models/{filename}?download=true")
}

pub fn asr_common_files() -> Vec<(&'static str, &'static str, &'static str, f64)> {
    vec![
        ("asr-vad", "Silero VAD", "silero_vad.onnx.gz", 1.85),
        ("asr-para", "TinyPar (chia đoạn)", "tinypar.tpar.gz", 0.68),
        ("asr-lid", "TinyLID (nhận diện ngôn ngữ nói)", "tinylid.bin.gz", 3.70),
        ("asr-spk", "3D-Speaker CAM++ (phân biệt người nói)", "speaker-embedding.onnx", 27.0),
    ]
}

/// Download URL of the speaker-embedding model (3D-Speaker CAM++, Apache-2.0).
pub fn spk_url() -> String {
    format!("{HF}/csukuangfj/speaker-embedding-models/resolve/main/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx?download=true")
}

pub fn tts_files() -> Vec<(&'static str, &'static str, &'static str)> {
    vec![
        ("tts-main", "viettiny_int8.onnx", "models/viettiny/viettiny_int8.onnx"),
        ("tts-rhythm", "viettiny_rhythm.onnx", "models/viettiny/viettiny_rhythm.onnx"),
        ("tts-vocab", "vocab.json", "models/viettiny/vocab.json"),
        ("tts-g2p", "g2p.js", "web/g2p.js"),
        ("tts-lexicon", "lexicon.txt.gz", "web/lexicon.txt.gz"),
        ("tts-letters", "letters.onnx", "web/letters.onnx"),
        ("tts-bridge", "bridge.js", "examples/native/bridge.js"),
    ]
}

pub fn tts_url(rel_path: &str) -> String {
    format!("{HF}/quzanh1130/VietTiny-TTS/resolve/main/{rel_path}?download=true")
}

/// One downloadable file entry for the model manager.
#[derive(Clone, Debug, Serialize)]
pub struct DownloadSpec {
    pub id: String,
    pub label: String,
    pub rel_path: String,
    pub url: String,
    pub expected_mb: f64,
}

/// Build the full list of files that make up every component (for status + download UI).
pub fn download_specs(paths: &ModelPaths) -> Vec<DownloadSpec> {
    let mut v = Vec::new();
    for (id, label, filename, mb) in mt_downloads() {
        v.push(DownloadSpec {
            id: id.into(),
            label: label.into(),
            rel_path: format!("mt/{filename}"),
            url: mt_url(filename),
            expected_mb: mb,
        });
    }
    for p in crate::langs::ASR_PACKS {
        let filename = format!("{}.tzf.gz", p.id);
        v.push(DownloadSpec {
            id: format!("asr-pack-{}", p.id),
            label: format!("TinyASR · {}", p.id),
            rel_path: format!("asr/{filename}"),
            url: asr_url(&filename),
            expected_mb: p.size_mb as f64,
        });
    }
    for (id, label, filename, mb) in asr_common_files() {
        v.push(DownloadSpec {
            id: id.into(),
            label: label.into(),
            rel_path: format!("asr/{filename}"),
            url: if id == "asr-spk" { spk_url() } else { asr_url(filename) },
            expected_mb: mb,
        });
    }
    for (id, label, rel) in tts_files() {
        v.push(DownloadSpec {
            id: id.into(),
            label: label.into(),
            rel_path: format!("tts/{rel}"),
            url: tts_url(rel),
            expected_mb: 0.0,
        });
    }
    // voices (voices/index.json lists the files; fetch the bins directly)
    for voice in crate::langs::VIETVOICES {
        v.push(DownloadSpec {
            id: format!("tts-voice-{}", voice.id),
            label: format!("Giọng {}", voice.name),
            rel_path: format!("tts/models/viettiny/voices/{}.bin", voice.id),
            url: tts_url(&format!("models/viettiny/voices/{}.bin", voice.id)),
            expected_mb: 0.0,
        });
        v.push(DownloadSpec {
            id: format!("tts-voice-en-{}", voice.id),
            label: format!("Giọng {} (EN)", voice.name),
            rel_path: format!("tts/models/viettiny/voices/en/{}.bin", voice.id),
            url: tts_url(&format!("models/viettiny/voices/en/{}.bin", voice.id)),
            expected_mb: 0.0,
        });
    }
    let _ = paths;
    v
}

/// `say -v '?'` parsed into voices (macOS only; empty elsewhere).
pub fn say_voices() -> Vec<SayVoiceInfo> {
    let out = std::process::Command::new("say").arg("-v").arg("?").output();
    let Ok(out) = out else { return Vec::new() };
    let text = String::from_utf8_lossy(&out.stdout);
    let mut voices = Vec::new();
    for line in text.lines() {
        // "Alex                en_US    # Most people recognize me by my voice."
        let head = line.split('#').next().unwrap_or(line).trim();
        let mut parts = head.split_whitespace();
        let Some(name) = parts.next() else { continue };
        let locale = parts.next().unwrap_or("");
        if locale.is_empty() {
            continue;
        }
        let lang = locale.split(['_', '-']).next().unwrap_or("").to_string();
        voices.push(SayVoiceInfo { name: name.to_string(), locale: locale.to_string(), lang });
    }
    voices
}

pub fn model_status(paths: &ModelPaths) -> ModelStatus {
    let mut mt = Vec::new();
    let installed_mt: HashMap<String, bool> = paths
        .mt_models()
        .into_iter()
        .filter_map(|p| p.file_name().and_then(|s| s.to_str()).map(|s| s.to_string()))
        .map(|n| (n, true))
        .collect();
    for (id, label, filename, mb) in mt_downloads() {
        let p = paths.mt_dir().join(filename);
        mt.push(ModelFile {
            id: id.into(),
            label: label.into(),
            filename: filename.into(),
            url: mt_url(filename),
            rel_path: format!("mt/{filename}"),
            installed: installed_mt.contains_key(filename),
            size_mb: (file_mb(&p) * 10.0).round() / 10.0,
            expected_mb: mb,
        });
    }
    let mut asr_packs = Vec::new();
    for p in crate::langs::ASR_PACKS {
        let filename = format!("{}.tzf.gz", p.id);
        let gz = paths.asr_pack_gz(p.id);
        asr_packs.push(ModelFile {
            id: format!("asr-pack-{}", p.id),
            label: format!("TinyASR · {}", p.langs.join(", ")),
            filename: filename.clone(),
            url: asr_url(&filename),
            rel_path: format!("asr/{filename}"),
            installed: gz.is_file(),
            size_mb: (file_mb(&gz) * 10.0).round() / 10.0,
            expected_mb: p.size_mb as f64,
        });
    }
    let mut asr_common = Vec::new();
    for (id, label, filename, mb) in asr_common_files() {
        let gz = paths.asr_dir().join(filename);
        asr_common.push(ModelFile {
            id: id.into(),
            label: label.into(),
            filename: filename.into(),
            url: if id == "asr-spk" { spk_url() } else { asr_url(filename) },
            rel_path: format!("asr/{filename}"),
            installed: gz.is_file(),
            size_mb: (file_mb(&gz) * 10.0).round() / 10.0,
            expected_mb: mb,
        });
    }
    let tts_ok = paths.tts_ready();
    let tts = ModelFile {
        id: "tts".into(),
        label: "VietTiny-TTS (ONNX + G2P + 24 giọng)".into(),
        filename: "tts".into(),
        url: String::new(),
        rel_path: "tts/".into(),
        installed: tts_ok,
        size_mb: 0.0,
        expected_mb: 0.0,
    };
    ModelStatus {
        root: paths.root.display().to_string(),
        mt,
        asr_packs,
        asr_common,
        tts,
        tts_ready: tts_ok,
        say_voices: say_voices(),
    }
}

/// True when the file exists and is non-empty.
pub fn spec_present(paths: &ModelPaths, rel_path: &str) -> bool {
    let p = paths.root.join(rel_path);
    p.is_file() && p.metadata().map(|m| m.len() > 0).unwrap_or(false)
}

/// Ids of specs matching `prefix` whose file is missing (e.g. prefix "tts" → all TTS files + voices).
pub fn missing_ids(paths: &ModelPaths, prefix: &str) -> Vec<String> {
    download_specs(paths)
        .into_iter()
        .filter(|s| s.id.starts_with(prefix) && !spec_present(paths, &s.rel_path))
        .map(|s| s.id)
        .collect()
}

/// Everything needed for the out-of-the-box Vietnamese ↔ English experience.
pub fn missing_essential_ids(paths: &ModelPaths) -> Vec<String> {
    let essential = |id: &str| {
        matches!(id, "mt-1.8b-q4" | "asr-pack-vi" | "asr-pack-en-es-it-pt" | "asr-vad" | "asr-para" | "asr-lid" | "asr-spk") || id.starts_with("tts")
    };
    download_specs(paths)
        .into_iter()
        .filter(|s| essential(&s.id) && !spec_present(paths, &s.rel_path))
        .map(|s| s.id)
        .collect()
}
