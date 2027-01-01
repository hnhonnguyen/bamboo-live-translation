//! VietTiny-TTS (ONNX, Vietnamese + English) on a dedicated worker thread, plus macOS `say` fallback.

use crate::audio::{read_wav, resample, TTS_RATE};
use crate::langs::{lang as find_lang, viet_voice, TtsBackend};
use crate::paths::SayVoiceInfo;
use anyhow::{anyhow, Context, Result};
use std::path::PathBuf;
use std::sync::mpsc::{self, Receiver, Sender};
use std::sync::Mutex;
use std::thread;

#[derive(Debug)]
pub enum TtsEvent {
    /// 24 kHz mono f32 audio chunk.
    Chunk(Vec<f32>),
    Done,
    Error(String),
}

enum TtsCmd {
    Synth { text: String, voice: String, reply: Sender<TtsEvent> },
}

/// Handle to the VietTiny worker thread. `VietTiny` is `!Send` (QuickJS + ONNX sessions live on one thread).
pub struct TtsService {
    repo: PathBuf,
    tx: Mutex<Option<Sender<TtsCmd>>>,
}

impl TtsService {
    pub fn new(repo: PathBuf) -> Self {
        Self { repo, tx: Mutex::new(None) }
    }

    pub fn repo(&self) -> &PathBuf {
        &self.repo
    }

    fn worker(&self) -> Result<Sender<TtsCmd>> {
        let mut guard = self.tx.lock().unwrap();
        if let Some(tx) = guard.as_ref() {
            return Ok(tx.clone());
        }
        let (tx, rx) = mpsc::channel::<TtsCmd>();
        let repo = self.repo.clone();
        thread::Builder::new()
            .name("viettiny-tts".into())
            .spawn(move || {
                let loaded = viettiny::VietTiny::new(&repo, 4);
                let (mut engine, init_err) = match loaded {
                    Ok(e) => (Some(e), None),
                    Err(e) => (None, Some(format!("Không nạp được VietTiny-TTS: {e:#}"))),
                };
                while let Ok(TtsCmd::Synth { text, voice, reply }) = rx.recv() {
                    let Some(engine) = engine.as_mut() else {
                        let _ = reply.send(TtsEvent::Error(init_err.clone().unwrap_or_else(|| "TTS chưa sẵn sàng".into())));
                        continue;
                    };
                    let mut send_failed = false;
                    let res = engine.stream(&text, &voice, |chunk| {
                        if !send_failed && reply.send(TtsEvent::Chunk(chunk.to_vec())).is_err() {
                            // Receiver dropped (job cancelled): keep synthesizing is wasteful but harmless.
                            send_failed = true;
                        }
                    });
                    match res {
                        Ok(()) => {
                            let _ = reply.send(TtsEvent::Done);
                        }
                        Err(e) => {
                            let _ = reply.send(TtsEvent::Error(format!("VietTiny-TTS: {e:#}")));
                        }
                    }
                }
            })
            .context("spawn TTS worker")?;
        *guard = Some(tx.clone());
        Ok(tx)
    }

    /// Start the worker thread and load VietTiny in the background (first synthesis is much faster after this).
    pub fn warmup(&self) {
        let _ = self.worker();
    }

    /// Start synthesizing `text` with a VietTiny voice id (e.g. `hai_dang`). Chunks arrive on the returned channel.
    pub fn stream(&self, text: &str, voice: &str) -> Result<Receiver<TtsEvent>> {
        let voice = if viet_voice(voice).is_some() { voice } else { "hai_dang" };
        let mut tx = self.worker()?;
        let (rtx, rrx) = mpsc::channel();
        if tx.send(TtsCmd::Synth { text: text.to_string(), voice: voice.to_string(), reply: rtx.clone() }).is_err() {
            // Worker died (e.g. panic): restart it once.
            *self.tx.lock().unwrap() = None;
            tx = self.worker()?;
            tx.send(TtsCmd::Synth { text: text.to_string(), voice: voice.to_string(), reply: rtx })
                .map_err(|_| anyhow!("TTS worker đã dừng"))?;
        }
        Ok(rrx)
    }
}

/// Synthesize with the macOS system voice, returning 24 kHz mono f32.
pub fn say_synthesize(text: &str, voice: &str) -> Result<Vec<f32>> {
    let id = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let tmp = std::env::temp_dir().join(format!("bamboo-say-{}-{id}.wav", std::process::id()));
    let out = std::process::Command::new("say")
        .arg("-v")
        .arg(voice)
        .arg("-o")
        .arg(&tmp)
        .arg("--file-format=WAVE")
        .arg("--data-format=LEI16@24000")
        .arg("--")
        .arg(text)
        .output()
        .context("không chạy được lệnh say")?;
    if !out.status.success() {
        let _ = std::fs::remove_file(&tmp);
        return Err(anyhow!("say thất bại: {}", String::from_utf8_lossy(&out.stderr).trim()));
    }
    let (pcm, rate) = read_wav(&tmp)?;
    let _ = std::fs::remove_file(&tmp);
    Ok(if rate == TTS_RATE { pcm } else { resample(&pcm, rate, TTS_RATE) })
}

/// Pick a macOS system voice for the app language code, e.g. `fr` → `Thomas` (fr_FR).
pub fn pick_say_voice(lang_code: &str, voices: &[SayVoiceInfo]) -> Option<String> {
    let l = find_lang(lang_code)?;
    for loc in l.say_locales {
        if let Some(v) = voices.iter().find(|v| v.locale.eq_ignore_ascii_case(loc)) {
            return Some(v.name.clone());
        }
    }
    let prefix = l.say_locales.first().and_then(|s| s.split('_').next()).unwrap_or(l.code);
    voices
        .iter()
        .find(|v| v.lang.eq_ignore_ascii_case(prefix))
        .or_else(|| voices.iter().find(|v| v.lang.eq_ignore_ascii_case(l.code)))
        .map(|v| v.name.clone())
}

/// Like `pick_say_voice`, but picks the n-th matching system voice when several exist (so a
/// conversation can give different speakers different macOS voices). Falls back to the first match.
pub fn pick_say_voice_nth(lang_code: &str, voices: &[SayVoiceInfo], n: usize) -> Option<String> {
    let l = find_lang(lang_code)?;
    let mut candidates: Vec<&SayVoiceInfo> = Vec::new();
    for loc in l.say_locales {
        for v in voices {
            if v.locale.eq_ignore_ascii_case(loc) && !candidates.iter().any(|c| c.name == v.name) {
                candidates.push(v);
            }
        }
    }
    if candidates.is_empty() {
        let prefix = l.say_locales.first().and_then(|s| s.split('_').next()).unwrap_or(l.code);
        for v in voices {
            if (v.lang.eq_ignore_ascii_case(prefix) || v.lang.eq_ignore_ascii_case(l.code))
                && !candidates.iter().any(|c| c.name == v.name)
            {
                candidates.push(v);
            }
        }
    }
    if candidates.is_empty() {
        return None;
    }
    Some(candidates[n % candidates.len()].name.clone())
}

/// Which backend serves `target_lang` as TTS output.
pub fn backend_for(target_lang: &str) -> TtsBackend {
    find_lang(target_lang).map(|l| l.tts).unwrap_or(TtsBackend::System)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn picks_voice_by_locale() {
        let voices = vec![
            SayVoiceInfo { name: "Thomas".into(), locale: "fr_FR".into(), lang: "fr".into() },
            SayVoiceInfo { name: "Anna".into(), locale: "de_DE".into(), lang: "de".into() },
        ];
        assert_eq!(pick_say_voice("fr", &voices).as_deref(), Some("Thomas"));
        assert_eq!(pick_say_voice("de", &voices).as_deref(), Some("Anna"));
        assert_eq!(pick_say_voice("ja", &voices), None);
        let multi = vec![
            SayVoiceInfo { name: "Thomas".into(), locale: "fr_FR".into(), lang: "fr".into() },
            SayVoiceInfo { name: "Audrey".into(), locale: "fr_FR".into(), lang: "fr".into() },
            SayVoiceInfo { name: "Anna".into(), locale: "de_DE".into(), lang: "de".into() },
        ];
        assert_eq!(pick_say_voice_nth("fr", &multi, 0).as_deref(), Some("Thomas"));
        assert_eq!(pick_say_voice_nth("fr", &multi, 1).as_deref(), Some("Audrey"));
        assert_eq!(pick_say_voice_nth("fr", &multi, 2).as_deref(), Some("Thomas"));
        assert_eq!(pick_say_voice_nth("de", &multi, 1).as_deref(), Some("Anna"));
        assert_eq!(pick_say_voice_nth("ja", &multi, 0), None);
    }

    #[test]
    fn backends() {
        assert_eq!(backend_for("vi"), TtsBackend::VietTiny);
        assert_eq!(backend_for("en"), TtsBackend::VietTiny);
        assert_eq!(backend_for("fr"), TtsBackend::System);
    }
}
