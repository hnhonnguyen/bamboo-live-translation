//! Hy-MT2 translation engine backed by llama.cpp (Metal on Apple Silicon).

use anyhow::{anyhow, Result};
use llama_cpp_2::context::params::LlamaContextParams;
use llama_cpp_2::llama_backend::LlamaBackend;
use llama_cpp_2::llama_batch::LlamaBatch;
use llama_cpp_2::model::params::LlamaModelParams;
use llama_cpp_2::model::{LlamaChatMessage, LlamaChatTemplate, LlamaModel};
use llama_cpp_2::sampling::LlamaSampler;
use std::num::NonZeroU32;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::OnceLock;

static BACKEND: OnceLock<LlamaBackend> = OnceLock::new();

fn backend() -> Result<&'static LlamaBackend> {
    if let Some(b) = BACKEND.get() {
        return Ok(b);
    }
    // llama.cpp's Metal residency-set collection has a process-exit destructor that asserts if
    // any residency set is still registered when the app quits (macOS 15+). Disable it here;
    // the official GGML_METAL_NO_RESIDENCY switch avoids the abort and leaves translation intact.
    if std::env::var_os("GGML_METAL_NO_RESIDENCY").is_none() {
        std::env::set_var("GGML_METAL_NO_RESIDENCY", "1");
    }
    match LlamaBackend::init() {
        Ok(mut b) => {
            // Keep llama.cpp's stderr chatter out of the app / CLI output.
            b.void_logs();
            let _ = BACKEND.set(b);
            BACKEND.get().ok_or_else(|| anyhow!("llama backend unavailable"))
        }
        Err(e) => {
            // Another engine in this process initialised it first.
            BACKEND.get().ok_or_else(|| anyhow!("llama backend init failed: {e}"))
        }
    }
}

/// Sampling settings recommended by Tencent for Hy-MT2 1.8B / 7B.
#[derive(Clone, Copy, Debug)]
pub struct MtParams {
    pub temperature: f32,
    pub top_p: f32,
    pub top_k: i32,
    pub repeat_penalty: f32,
    pub max_tokens: usize,
    pub seed: Option<u32>,
}

impl Default for MtParams {
    fn default() -> Self {
        Self { temperature: 0.7, top_p: 0.6, top_k: 20, repeat_penalty: 1.05, max_tokens: 2048, seed: None }
    }
}

/// Official Hy-MT2 default translation instruction (English prompt).
pub fn translation_prompt(text: &str, target_en: &str) -> String {
    format!(
        "Translate the following text into {target_en}. Note that you should only output the translated result without any additional explanation:\n\n{text}"
    )
}

/// Fallback chat framing of Hy-MT2, used if the GGUF's embedded chat template cannot be applied.
fn fallback_chat(prompt: &str) -> String {
    format!("<｜hy_begin▁of▁sentence｜><｜hy_User｜>{prompt}<｜hy_Assistant｜>")
}

pub struct MtEngine {
    backend: &'static LlamaBackend,
    model: LlamaModel,
    template: Option<LlamaChatTemplate>,
    n_threads: i32,
    pub path: std::path::PathBuf,
}

// The model is only used through `&self` and guarded by a Mutex at the service layer.
unsafe impl Send for MtEngine {}
unsafe impl Sync for MtEngine {}

impl MtEngine {
    pub fn load(path: &Path, n_gpu_layers: u32, n_threads: i32) -> Result<Self> {
        let backend = backend()?;
        let params = LlamaModelParams::default().with_n_gpu_layers(n_gpu_layers);
        let model = LlamaModel::load_from_file(backend, path, &params)
            .map_err(|e| anyhow!("Không nạp được model dịch {}: {e}", path.display()))?;
        let template = model.chat_template(None).ok();
        Ok(Self { backend, model, template, n_threads, path: path.to_path_buf() })
    }

    fn apply_template(&self, user_prompt: &str) -> String {
        if let Some(tmpl) = &self.template {
            if let Ok(msg) = LlamaChatMessage::new("user".to_string(), user_prompt.to_string()) {
                if let Ok(formatted) = self.model.apply_chat_template(tmpl, &[msg], true) {
                    return formatted;
                }
            }
        }
        fallback_chat(user_prompt)
    }

    /// Translate `text` into the language whose English name is `target_en` (e.g. "Vietnamese").
    /// `on_delta` receives incremental text as tokens are generated. Returns the final text.
    pub fn translate(
        &self,
        text: &str,
        target_en: &str,
        params: MtParams,
        cancel: &AtomicBool,
        on_delta: &mut dyn FnMut(&str),
    ) -> Result<String> {
        let text = text.trim();
        if text.is_empty() || cancel.load(Ordering::Relaxed) {
            return Ok(String::new());
        }
        let user_prompt = translation_prompt(text, target_en);
        let prompt = self.apply_template(&user_prompt);

        let vocab = self.model.vocab();
        let tokens = vocab.tokenize(prompt.as_bytes(), false, true);
        if tokens.is_empty() {
            return Err(anyhow!("prompt tokenize rỗng"));
        }
        let n_ctx: usize = 4096;
        if tokens.len() + 32 >= n_ctx {
            return Err(anyhow!("Văn bản quá dài để dịch trong một lượt ({} token). Hãy chia nhỏ.", tokens.len()));
        }
        let max_new = params.max_tokens.min(n_ctx - tokens.len() - 8);
        if cancel.load(Ordering::Relaxed) {
            return Ok(String::new());
        }

        let ctx_params = LlamaContextParams::default()
            .with_n_ctx(NonZeroU32::new(n_ctx as u32))
            .with_n_batch(512)
            .with_n_threads(self.n_threads)
            .with_n_threads_batch(self.n_threads);
        let mut ctx = self
            .model
            .new_context(self.backend, ctx_params)
            .map_err(|e| anyhow!("tạo context dịch: {e}"))?;

        let mut batch = LlamaBatch::new(512, 1);
        let last = tokens.len() - 1;
        for (i, chunk) in tokens.chunks(512).enumerate() {
            if cancel.load(Ordering::Relaxed) {
                return Ok(String::new());
            }
            batch.clear();
            for (j, &t) in chunk.iter().enumerate() {
                let pos = i * 512 + j;
                batch.add(t, pos as i32, &[0], pos == last).map_err(|e| anyhow!("batch: {e}"))?;
            }
            ctx.decode(&mut batch).map_err(|e| anyhow!("decode prompt: {e}"))?;
        }

        let seed = params.seed.unwrap_or_else(|| {
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .map(|d| d.subsec_nanos() ^ d.as_secs() as u32)
                .unwrap_or(42)
        });
        let mut samplers: Vec<LlamaSampler> = Vec::new();
        if params.repeat_penalty > 1.0 {
            samplers.push(LlamaSampler::penalties(self.model.n_vocab(), 64, params.repeat_penalty, 0.0, 0.0));
        }
        if params.top_k > 0 {
            samplers.push(LlamaSampler::top_k(params.top_k));
        }
        if params.top_p < 1.0 {
            samplers.push(LlamaSampler::top_p(params.top_p, 1));
        }
        if params.temperature > 0.0 {
            samplers.push(LlamaSampler::temp(params.temperature));
        }
        samplers.push(LlamaSampler::dist(seed));
        let mut sampler = LlamaSampler::chain_simple(samplers);

        let mut out = String::new();
        let mut pending: Vec<u8> = Vec::new();
        let mut n_past = tokens.len() as i32;

        for _ in 0..max_new {
            if cancel.load(Ordering::Relaxed) {
                break;
            }
            let token = sampler.sample(&ctx, -1);
            sampler.accept(token);
            if vocab.is_eog(token) {
                break;
            }
            let mut piece: Vec<u8> = Vec::new();
            vocab.token_to_piece_into(token, &mut piece, true, None);
            // Special / turn markers end the assistant message.
            if piece.windows(4).any(|w| w == "<｜hy".as_bytes()) || piece.starts_with(b"<|hy") {
                break;
            }
            pending.extend_from_slice(&piece);
            let mut emit = String::new();
            loop {
                match std::str::from_utf8(&pending) {
                    Ok(s) => {
                        emit.push_str(s);
                        pending.clear();
                        break;
                    }
                    Err(e) => {
                        let valid = e.valid_up_to();
                        if valid > 0 {
                            emit.push_str(std::str::from_utf8(&pending[..valid]).unwrap_or(""));
                        }
                        if e.error_len().is_none() {
                            pending.drain(..valid);
                            break;
                        } else {
                            // Invalid bytes: skip them rather than failing the whole translation.
                            pending.drain(..valid + e.error_len().unwrap_or(1));
                        }
                    }
                }
            }
            if !emit.is_empty() {
                out.push_str(&emit);
                on_delta(&emit);
            }
            if n_past as usize + 1 < n_ctx {
                batch.clear();
                if batch.add(token, n_past, &[0], true).is_ok() {
                    if ctx.decode(&mut batch).is_err() {
                        break;
                    }
                    n_past += 1;
                } else {
                    break;
                }
            } else {
                break;
            }
        }
        // Flush any complete UTF-8 tail.
        if let Ok(s) = std::str::from_utf8(&pending) {
            if !s.is_empty() {
                out.push_str(s);
                on_delta(s);
            }
        }
        Ok(clean_translation(&out))
    }
}

/// Split long input into chunks of at most `max_chars` characters, preferring paragraph and sentence boundaries.
pub fn split_chunks(text: &str, max_chars: usize) -> Vec<String> {
    let max_chars = max_chars.max(80);
    let mut chunks: Vec<String> = Vec::new();
    for para in text.split('\n') {
        let para = para.trim();
        if para.is_empty() {
            continue;
        }
        if para.chars().count() <= max_chars {
            chunks.push(para.to_string());
            continue;
        }
        // Split on sentence-ending punctuation (Latin + CJK), keeping the punctuation with its sentence.
        let mut sentences: Vec<String> = Vec::new();
        let mut cur = String::new();
        let mut chars = para.chars().peekable();
        while let Some(c) = chars.next() {
            cur.push(c);
            let is_end = matches!(c, '.' | '!' | '?' | '…' | '。' | '！' | '？' | '；' | ';');
            if is_end {
                // Absorb closing quotes/brackets and following spaces.
                while let Some(&n) = chars.peek() {
                    if matches!(n, '"' | '\'' | '”' | '’' | ')' | ']' | '»' | ' ') {
                        cur.push(n);
                        chars.next();
                    } else {
                        break;
                    }
                }
                sentences.push(std::mem::take(&mut cur));
            }
        }
        if !cur.trim().is_empty() {
            sentences.push(cur);
        }
        let mut buf = String::new();
        for s in sentences {
            let s = s.trim();
            if s.is_empty() {
                continue;
            }
            if s.chars().count() > max_chars {
                // Flush what we have, then hard-split the oversized sentence on spaces.
                if !buf.is_empty() {
                    chunks.push(std::mem::take(&mut buf));
                }
                let mut piece = String::new();
                for word in s.split_whitespace() {
                    if piece.chars().count() + word.chars().count() + 1 > max_chars && !piece.is_empty() {
                        chunks.push(std::mem::take(&mut piece));
                    }
                    if !piece.is_empty() {
                        piece.push(' ');
                    }
                    piece.push_str(word);
                }
                if !piece.is_empty() {
                    buf = piece;
                }
                continue;
            }
            if !buf.is_empty() && buf.chars().count() + 1 + s.chars().count() > max_chars {
                chunks.push(std::mem::take(&mut buf));
            }
            if !buf.is_empty() {
                buf.push(' ');
            }
            buf.push_str(s);
        }
        if !buf.is_empty() {
            chunks.push(buf);
        }
    }
    if chunks.is_empty() && !text.trim().is_empty() {
        chunks.push(text.trim().to_string());
    }
    chunks
}

/// Translate arbitrarily long text by splitting it into chunks and translating them in order.
/// Deltas stream through `on_delta`; chunk boundaries are deltas too ("\n" between paragraphs / chunks).
pub fn translate_long(
    engine: &MtEngine,
    text: &str,
    target_en: &str,
    params: MtParams,
    cancel: &AtomicBool,
    on_delta: &mut dyn FnMut(&str),
) -> Result<String> {
    let chunks = split_chunks(text, 900);
    let mut out = String::new();
    for (i, chunk) in chunks.iter().enumerate() {
        if cancel.load(Ordering::Relaxed) {
            break;
        }
        if i > 0 {
            out.push('\n');
            on_delta("\n");
        }
        let mut piece = engine.translate(chunk, target_en, params, cancel, on_delta)?;
        // Guard against the model repeating itself inside one chunk.
        piece = cleanup_repeats(&piece);
        if piece.trim().is_empty() {
            piece = String::new();
        }
        out.push_str(&piece);
    }
    Ok(out.trim().to_string())
}

/// Collapse an immediately repeated tail (a classic small-model loop): "a b c a b c a b c" → "a b c".
pub fn cleanup_repeats(s: &str) -> String {
    let t = s.trim();
    let words: Vec<&str> = t.split_whitespace().collect();
    let n = words.len();
    if n >= 12 {
        for period in 3..=(n / 3) {
            let tail = &words[n - period..];
            let ok = (0..3).all(|k| &words[n - period * (k + 1)..n - period * k] == tail);
            if ok && tail.join(" ").chars().count() >= 12 {
                let keep = n - period * 2;
                return words[..keep].join(" ");
            }
        }
    }
    t.to_string()
}

/// Remove leftover chat markers / leading assistant prefix and trim.
pub fn clean_translation(s: &str) -> String {
    let mut t = s.trim().to_string();
    for marker in ["<｜hy_Assistant｜>", "<｜hy_place▁holder▁no▁2｜>", "<｜hy_User｜>"] {
        t = t.replace(marker, "");
    }
    if let Some(idx) = t.find("<｜hy_") {
        t.truncate(idx);
    }
    t.trim().to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn prompt_matches_official_template() {
        let p = translation_prompt("Xin chào", "English");
        assert!(p.starts_with("Translate the following text into English."));
        assert!(p.ends_with("\n\nXin chào"));
    }

    #[test]
    fn strips_markers() {
        assert_eq!(clean_translation("  Hello <｜hy_place▁holder▁no▁2｜> "), "Hello");
    }

    #[test]
    fn splits_long_text_into_bounded_chunks() {
        let sentence = "Hôm nay trời đẹp quá, chúng ta cùng đi dạo quanh công viên nhé. ";
        let text = sentence.repeat(40);
        let chunks = split_chunks(&text, 300);
        assert!(chunks.len() > 3);
        for c in &chunks {
            assert!(c.chars().count() <= 300, "chunk too long: {}", c.chars().count());
            assert!(!c.trim().is_empty());
        }
        let joined = chunks.join(" ");
        assert!(joined.contains("công viên"));
        // Short text stays a single chunk.
        assert_eq!(split_chunks("Xin chào", 900), vec!["Xin chào".to_string()]);
    }

    #[test]
    fn collapses_repeated_tail() {
        assert_eq!(cleanup_repeats("Hello world this is a test Hello world this is a test Hello world this is a test"), "Hello world this is a test");
        assert_eq!(cleanup_repeats("Một câu bình thường không lặp lại."), "Một câu bình thường không lặp lại.");
    }
}
