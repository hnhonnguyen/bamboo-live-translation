//! TinyASR wrapper: on-device streaming / file speech recognition.

use crate::paths::{unpack_gz, ModelPaths};
use anyhow::{anyhow, Result};
use serde::Serialize;
use std::collections::HashMap;
use std::sync::{Arc, Mutex};
pub use tinyasr::Event;
use tinyasr::{Models, Options, Session, Transcription, Word};

#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct AsrSegment {
    pub text: String,
    pub start: f32,
    pub end: f32,
}

/// Join tinyasr words into text, honouring the `join` flag (no space before punctuation / CJK units).
pub fn words_to_text(words: &[Word]) -> String {
    let mut s = String::new();
    for w in words {
        if !w.join && !s.is_empty() && !s.ends_with('\n') {
            s.push(' ');
        }
        s.push_str(&w.text);
    }
    s
}

pub fn words_times(words: &[Word]) -> (f32, f32) {
    let start = words.first().map(|w| w.start).unwrap_or(0.0);
    let end = words.last().map(|w| w.end).unwrap_or(0.0);
    (start, end)
}

/// Pick the code to pass to TinyASR for the app-level language `wanted` (e.g. `zh-Hant` → `zh`).
pub fn resolve_asr_lang(langs: &[String], wanted: &str) -> Option<String> {
    if let Some(l) = langs.iter().find(|l| l.eq_ignore_ascii_case(wanted)) {
        return Some(l.clone());
    }
    let base = wanted.split(['-', '_']).next().unwrap_or(wanted);
    if let Some(l) = langs.iter().find(|l| l.eq_ignore_ascii_case(base)) {
        return Some(l.clone());
    }
    langs
        .iter()
        .find(|l| l.split(['-', '_']).next().is_some_and(|b| b.eq_ignore_ascii_case(base)))
        .cloned()
}

pub struct AsrService {
    paths: ModelPaths,
    packs: Mutex<HashMap<String, Arc<Models>>>,
    lid: Mutex<Option<tinyasr::lid::Model>>,
}

impl AsrService {
    pub fn new(paths: ModelPaths) -> Self {
        Self { paths, packs: Mutex::new(HashMap::new()), lid: Mutex::new(None) }
    }

    pub fn paths(&self) -> &ModelPaths {
        &self.paths
    }

    fn unpacked_file(&self, gz_name: &str, out_name: &str) -> Result<std::path::PathBuf> {
        let gz = self.paths.asr_dir().join(gz_name);
        let out = self.paths.asr_unpacked_dir().join(out_name);
        unpack_gz(&gz, &out)
    }

    /// Load (or reuse) the TinyASR models of one language pack. `pack` is e.g. `vi` or `en-es-it-pt`.
    pub fn load_pack(&self, pack: &str) -> Result<Arc<Models>> {
        if let Some(m) = self.packs.lock().unwrap().get(pack) {
            return Ok(m.clone());
        }
        let tzf = self.unpacked_file(&format!("{pack}.tzf.gz"), &format!("{pack}.tzf"))?;
        let vad = self.unpacked_file("silero_vad.onnx.gz", "silero_vad.onnx")?;
        let mut models = match Models::load_file(&tzf, &vad) {
            Ok(m) => m,
            Err(first_err) => {
                // Cached unpacked file may be stale/corrupt: unpack again once.
                let _ = std::fs::remove_file(&tzf);
                let tzf = self.unpacked_file(&format!("{pack}.tzf.gz"), &format!("{pack}.tzf"))?;
                Models::load_file(&tzf, &vad).map_err(|e| anyhow!("TinyASR không nạp được pack '{pack}': {e} (lần đầu: {first_err})"))?
            }
        };
        if self.paths.para_gz().is_file() {
            if let Ok(para) = self.unpacked_file("tinypar.tpar.gz", "tinypar.tpar") {
                let _ = models.set_para_file(Some(&para));
            }
        }
        let threads = std::thread::available_parallelism().map(|n| n.get()).unwrap_or(4).saturating_sub(2).clamp(2, 6);
        models.set_threads(threads);
        let arc = Arc::new(models);
        self.packs.lock().unwrap().insert(pack.to_string(), arc.clone());
        Ok(arc)
    }

    /// Languages a loaded pack actually recognises (handy for diagnostics/tests).
    pub fn pack_langs(&self, pack: &str) -> Result<Vec<String>> {
        let m = self.load_pack(pack)?;
        Ok(m.langs().into_iter().map(|s| s.to_string()).collect())
    }

    /// Transcribe a 16 kHz mono recording with the full-context pass. Blocks are emitted through `on_block`.
    pub fn transcribe(
        &self,
        pack: &str,
        lang: &str,
        pcm: &[f32],
        mut on_block: impl FnMut(&AsrSegment),
    ) -> Result<Vec<AsrSegment>> {
        let models = self.load_pack(pack)?;
        let langs: Vec<String> = models.langs().into_iter().map(|s| s.to_string()).collect();
        let code = resolve_asr_lang(&langs, lang)
            .ok_or_else(|| anyhow!("TinyASR pack '{pack}' không hỗ trợ ngôn ngữ '{lang}' (có: {})", langs.join(", ")))?;
        let mut t = Transcription::new(&models, &code, 4).map_err(|e| anyhow!("TinyASR: {e}"))?;
        let mut blocks: Vec<AsrSegment> = Vec::new();
        let collect = |words: Vec<Word>, blocks: &mut Vec<AsrSegment>, on_block: &mut dyn FnMut(&AsrSegment)| {
            if words.is_empty() {
                return;
            }
            let text = words_to_text(&words);
            let text = text.trim().to_string();
            if text.is_empty() {
                return;
            }
            let (start, end) = words_times(&words);
            let seg = AsrSegment { text, start, end };
            on_block(&seg);
            blocks.push(seg);
        };
        // Feed in 20 s chunks and drain ready pieces so memory stays bounded on long files.
        let chunk = 20 * crate::audio::ASR_RATE as usize;
        for part in pcm.chunks(chunk) {
            t.push(part);
            while let Some(words) = t.next() {
                collect(words, &mut blocks, &mut on_block);
            }
        }
        t.finish();
        while let Some(words) = t.next() {
            collect(words, &mut blocks, &mut on_block);
        }
        Ok(blocks)
    }

    /// Spoken language identification (tinylid) restricted to `candidates` (e.g. installed languages).
    pub fn detect_language(&self, pcm16k: &[f32], candidates: &[&str]) -> Result<Option<(String, f32)>> {
        let mut guard = self.lid.lock().unwrap();
        if guard.is_none() {
            let vad = self.unpacked_file("silero_vad.onnx.gz", "silero_vad.onnx")?;
            let lid_path = self.unpacked_file("tinylid.bin.gz", "tinylid.bin")?;
            let mut model = tinyasr::lid::Model::from_file(&lid_path).map_err(|e| anyhow!("tinylid: {e}"))?;
            let vad_bytes = std::fs::read(&vad)?;
            let _ = model.set_vad(&vad_bytes);
            *guard = Some(model);
        }
        let model = guard.as_ref().unwrap();
        Ok(model.detect(pcm16k, candidates).map(|(l, p)| (l, p)))
    }
}

/// Create a live streaming session for `lang` on a loaded pack.
pub fn new_live_session<'m>(models: &'m Models, lang: &str, beam: usize) -> Result<Session<'m>> {
    let langs: Vec<String> = models.langs().into_iter().map(|s| s.to_string()).collect();
    let code = resolve_asr_lang(&langs, lang)
        .ok_or_else(|| anyhow!("TinyASR pack không hỗ trợ ngôn ngữ '{lang}' (có: {})", langs.join(", ")))?;
    let mut opt = Options::default();
    if beam > 0 {
        opt.beam = beam;
    }
    Session::new(models, &code, opt).map_err(|e| anyhow!("TinyASR: {e}"))
}
