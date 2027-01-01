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

/// Languages the installed TinyASR packs can recognise *and* the app can translate:
/// (language code as TinyLID/TinyASR know it, pack id). Deduplicated in registry order and skipping script
/// variants (`zh-Hant`) that spoken LID cannot tell apart.
pub fn installed_candidates(paths: &ModelPaths) -> Vec<(String, &'static str)> {
    let mut out: Vec<(String, &'static str)> = Vec::new();
    for p in crate::langs::ASR_PACKS {
        if !paths.asr_pack_installed(p.id) {
            continue;
        }
        for l in p.langs {
            if l.contains('-') || crate::langs::lang(l).is_none() {
                continue;
            }
            if !out.iter().any(|(c, _)| c == l) {
                out.push((l.to_string(), p.id));
            }
        }
    }
    out
}

/// One stretched of speech heard by Silero VAD, with the language TinyLID picked for it.
#[derive(Clone, Debug, PartialEq)]
pub struct DetectedUtterance {
    /// Sample range in the analysed 16 kHz audio.
    pub start: usize,
    pub end: usize,
    /// App language code (one of `installed_candidates`).
    pub lang: String,
    /// TinyASR pack that recognises `lang`.
    pub pack: String,
}

/// A transcribed block from automatic-language input (file / audio). Times are seconds in the original audio.
#[derive(Clone, Debug, Serialize, PartialEq)]
pub struct AutoSegment {
    pub text: String,
    pub start: f32,
    pub end: f32,
    /// Language detected for the utterance this block came from.
    pub lang: String,
}

/// A pause between words at least this long starts a new sentence.
const SENTENCE_PAUSE_S: f32 = 0.38;

fn ends_sentence(text: &str) -> bool {
    let trimmed = text.trim_end_matches(|c: char| matches!(c, '"' | '\'' | '”' | '’' | ')' | ']' | '»' | ' '));
    trimmed
        .chars()
        .last()
        .map(|c| matches!(c, '.' | '!' | '?' | '…' | '。' | '！' | '？' | '；' | ';'))
        .unwrap_or(false)
}

fn flush_word_sentence(
    pending: &mut Vec<Word>,
    blocks: &mut Vec<AsrSegment>,
    on_block: &mut dyn FnMut(&AsrSegment),
) {
    if pending.is_empty() {
        return;
    }
    let text = words_to_text(pending).trim().to_string();
    let (start, end) = words_times(pending);
    pending.clear();
    if text.is_empty() {
        return;
    }
    let end = if end > start { end } else { start + 0.4 };
    let seg = AsrSegment { text, start, end };
    on_block(&seg);
    blocks.push(seg);
}

fn push_transcribed_words(
    words: Vec<Word>,
    pending: &mut Vec<Word>,
    blocks: &mut Vec<AsrSegment>,
    on_block: &mut dyn FnMut(&AsrSegment),
) {
    for w in words {
        if let Some(prev) = pending.last() {
            if w.start - prev.end >= SENTENCE_PAUSE_S && !pending.is_empty() {
                flush_word_sentence(pending, blocks, on_block);
            }
        }
        let boundary = ends_sentence(&w.text);
        pending.push(w);
        if boundary {
            flush_word_sentence(pending, blocks, on_block);
        }
    }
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
    /// Each block is split into sentences using punctuation and short pauses between words.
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
        let mut pending: Vec<Word> = Vec::new();
        // Feed in 20 s chunks and drain ready pieces so memory stays bounded on long files.
        let chunk = 20 * crate::audio::ASR_RATE as usize;
        for part in pcm.chunks(chunk) {
            t.push(part);
            while let Some(words) = t.next() {
                push_transcribed_words(words, &mut pending, &mut blocks, &mut on_block);
            }
        }
        t.finish();
        while let Some(words) = t.next() {
            push_transcribed_words(words, &mut pending, &mut blocks, &mut on_block);
        }
        flush_word_sentence(&mut pending, &mut blocks, &mut on_block);
        Ok(blocks)
    }

    /// Load the spoken-language-identification model (tinylid + Silero VAD) once.
    fn load_lid(&self, guard: &mut Option<tinyasr::lid::Model>) -> Result<()> {
        if guard.is_none() {
            let vad = self.unpacked_file("silero_vad.onnx.gz", "silero_vad.onnx")?;
            let lid_path = self.unpacked_file("tinylid.bin.gz", "tinylid.bin")?;
            let mut model = tinyasr::lid::Model::from_file(&lid_path).map_err(|e| anyhow!("tinylid: {e}"))?;
            let vad_bytes = std::fs::read(&vad)?;
            let _ = model.set_vad(&vad_bytes);
            *guard = Some(model);
        }
        Ok(())
    }

    /// Spoken language identification (tinylid) restricted to `candidates` (e.g. installed languages).
    pub fn detect_language(&self, pcm16k: &[f32], candidates: &[&str]) -> Result<Option<(String, f32)>> {
        let mut guard = self.lid.lock().unwrap();
        self.load_lid(&mut guard)?;
        let model = guard.as_ref().unwrap();
        Ok(model.detect(pcm16k, candidates).map(|(l, p)| (l, p)))
    }

    /// Stretches of speech in 16 kHz audio as Silero VAD hears them (sample ranges). Needs tinylid + VAD.
    pub fn speech_ranges(&self, pcm16k: &[f32]) -> Result<Option<Vec<(usize, usize)>>> {
        let mut guard = self.lid.lock().unwrap();
        self.load_lid(&mut guard)?;
        let model = guard.as_ref().unwrap();
        Ok(model.speech_ranges(pcm16k))
    }

    /// Languages of the installed TinyASR packs (for automatic speech-language detection).
    pub fn candidates(&self) -> Vec<(String, &'static str)> {
        installed_candidates(&self.paths)
    }

    /// Raw Silero VAD ONNX bytes (for custom VAD segmentation in live auto mode).
    pub fn vad_bytes(&self) -> Result<Vec<u8>> {
        let vad = self.unpacked_file("silero_vad.onnx.gz", "silero_vad.onnx")?;
        Ok(std::fs::read(&vad)?)
    }

    /// Split 16 kHz audio into speech utterances (Silero VAD) and detect the spoken language of each,
    /// restricted to the installed TinyASR packs that cover translatable languages. Empty when no speech.
    pub fn detect_utterances(&self, pcm16k: &[f32]) -> Result<Vec<DetectedUtterance>> {
        let cands = self.candidates();
        if cands.is_empty() {
            return Err(anyhow!("Chưa có gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch"));
        }
        let names: Vec<&str> = cands.iter().map(|(l, _)| l.as_str()).collect();
        let mut guard = self.lid.lock().unwrap();
        self.load_lid(&mut guard)?;
        let model = guard.as_ref().unwrap();
        let ranges = model.speech_ranges(pcm16k).unwrap_or_default();
        let mut out: Vec<DetectedUtterance> = Vec::new();
        for (start, end) in ranges {
            if end <= start {
                continue;
            }
            // Small safety margin around the VAD range so word edges are not clipped; never cross into the
            // neighbouring range's samples.
            let pad = (0.08 * crate::audio::ASR_RATE as f32) as usize;
            let s = start.saturating_sub(pad);
            let e = (end + pad).min(pcm16k.len());
            let Some((lang, _prob)) = model.detect(&pcm16k[s..e], &names) else { continue };
            let Some((_, pack)) = cands.iter().find(|(l, _)| l == &lang) else { continue };
            out.push(DetectedUtterance { start: s, end: e, lang, pack: pack.to_string() });
        }
        // Adjacent (padded) utterances with the same language are merged back into one transcription span.
        let mut merged: Vec<DetectedUtterance> = Vec::new();
        for u in out {
            if let Some(last) = merged.last_mut() {
                let gap = u.start.saturating_sub(last.end);
                let max_gap = (0.35 * crate::audio::ASR_RATE as f32) as usize;
                if last.lang == u.lang && last.pack == u.pack && gap <= max_gap {
                    last.end = last.end.max(u.end);
                    continue;
                }
            }
            merged.push(u);
        }
        Ok(merged)
    }

    /// Transcribe audio with automatic per-utterance language detection (mixed-language files supported).
    /// Calls `on_block` as each block is recognised and returns the full ordered list with times in seconds.
    pub fn transcribe_auto(
        &self,
        pcm16k: &[f32],
        mut on_block: impl FnMut(&AutoSegment),
    ) -> Result<Vec<AutoSegment>> {
        let utts = self.detect_utterances(pcm16k)?;
        let rate = crate::audio::ASR_RATE as f32;
        let mut all: Vec<AutoSegment> = Vec::new();
        for u in utts {
            let slice = &pcm16k[u.start..u.end];
            if slice.is_empty() {
                continue;
            }
            let offset_s = u.start as f32 / rate;
            let mut local: Vec<AutoSegment> = Vec::new();
            self.transcribe(&u.pack, &u.lang, slice, |seg| {
                let block = AutoSegment {
                    text: seg.text.clone(),
                    start: seg.start + offset_s,
                    end: seg.end + offset_s,
                    lang: u.lang.clone(),
                };
                on_block(&block);
                local.push(block);
            })?;
            all.extend(local);
        }
        Ok(all)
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn candidates_only_cover_translatable_installed_packs() {
        let dir = std::env::temp_dir().join(format!("bamboo-asr-test-{}", std::process::id()));
        let root = dir.join("models");
        let asr = root.join("asr");
        std::fs::create_dir_all(&asr).unwrap();
        for name in ["vi.tzf.gz", "zh.tzf.gz", "el.tzf.gz", "en-es-it-pt.tzf.gz"] {
            std::fs::write(asr.join(name), b"x").unwrap();
        }
        let paths = ModelPaths::from_root(&root);
        let cands = installed_candidates(&paths);
        assert!(cands.contains(&("vi".to_string(), "vi")));
        assert!(cands.contains(&("zh".to_string(), "zh")));
        assert!(cands.contains(&("en".to_string(), "en-es-it-pt")));
        assert!(cands.contains(&("es".to_string(), "en-es-it-pt")));
        // Script variants and languages outside the translation registry are not candidates.
        assert!(!cands.iter().any(|(l, _)| l == "zh-Hant" || l == "el"));
        // Each candidate appears once, even when several packs contain the language.
        let ens = cands.iter().filter(|(l, _)| l == "en").count();
        assert_eq!(ens, 1);
        std::fs::remove_dir_all(&dir).ok();
    }
}
