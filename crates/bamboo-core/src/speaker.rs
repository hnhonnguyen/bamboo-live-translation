//! On-device speaker embeddings (3D-Speaker CAM++ ONNX) and online speaker clustering.
//!
//! The model takes 80-bin Kaldi log-mel features (same front-end as TinyASR) with global mean
//! subtraction and returns an L2-normalised speaker embedding. Utterances are clustered online by
//! cosine similarity so each speaker in a live conversation gets a stable id (and therefore its own
//! TTS voice).

use crate::paths::ModelPaths;
use anyhow::{anyhow, Context, Result};
use ort::session::builder::{AutoDevicePolicy, GraphOptimizationLevel};
use ort::session::Session;
use ort::value::Tensor;
use std::path::{Path, PathBuf};
use std::sync::mpsc::{self, Sender, SyncSender};
use std::sync::Mutex;
use std::thread;
use std::time::Duration;
use tinyasr::fbank::Fbank;

/// Minimum audio fed to the embedder (0.6 s, zero-padded) so very short utterances still work.
const MIN_SAMPLES: usize = 9_600;

struct SpeakerEmbedder {
    session: Session,
    fbank: Fbank,
    input: String,
    output: String,
}

impl SpeakerEmbedder {
    fn load(path: &Path) -> Result<Self> {
        let env = ort::init().with_name("bamboo-speaker").build().map_err(|e| anyhow!("ONNX Runtime: {e}"))?;
        let mut builder = Session::builder(&env)
            .map_err(|e| anyhow!("tạo ONNX session: {e}"))?
            .with_auto_device(AutoDevicePolicy::PreferCPU)
            .map_err(|e| anyhow!("chọn thiết bị ONNX: {e}"))?
            .with_execution_providers([ort::ep::CPU::default().build()])
            .map_err(|e| anyhow!("CPU EP: {e}"))?
            .with_optimization_level(GraphOptimizationLevel::Level3)
            .map_err(|e| anyhow!("tối ưu ONNX: {e}"))?
            .with_intra_threads(2)
            .map_err(|e| anyhow!("luồng ONNX: {e}"))?;
        let session = builder
            .commit_from_file(path)
            .with_context(|| format!("không nạp được model phân biệt người nói {}", path.display()))?;
        let input = session
            .inputs()
            .iter()
            .next()
            .map(|i| i.name().to_string())
            .ok_or_else(|| anyhow!("model phân biệt người nói không có input"))?;
        let output = session
            .outputs()
            .iter()
            .next()
            .map(|o| o.name().to_string())
            .ok_or_else(|| anyhow!("model phân biệt người nói không có output"))?;
        Ok(Self { session, fbank: Fbank::new(), input, output })
    }

    fn embed(&mut self, pcm16k: &[f32]) -> Result<Vec<f32>> {
        let padded;
        let pcm = if pcm16k.len() < MIN_SAMPLES {
            padded = {
                let mut v = vec![0.0f32; MIN_SAMPLES];
                v[..pcm16k.len()].copy_from_slice(pcm16k);
                v
            };
            padded.as_slice()
        } else {
            pcm16k
        };
        let frames = tinyasr::fbank::Fbank::num_frames(pcm.len());
        if frames < 4 {
            return Err(anyhow!("âm thanh quá ngắn để phân biệt người nói"));
        }
        let mut feats = self.fbank.frames(pcm, 0, frames);
        // The ONNX metadata says feature_normalize_type=global-mean: subtract the per-bin mean over frames.
        let mut mean = [0.0f32; 80];
        for frame in feats.chunks_exact(80) {
            for (m, x) in mean.iter_mut().zip(frame) {
                *m += *x;
            }
        }
        for m in mean.iter_mut() {
            *m /= frames as f32;
        }
        for frame in feats.chunks_exact_mut(80) {
            for (x, m) in frame.iter_mut().zip(&mean) {
                *x -= *m;
            }
        }
        let input = self.input.clone();
        let output = self.output.clone();
        let tensor = Tensor::from_array(([1usize, frames, 80usize], feats))
            .map_err(|e| anyhow!("tạo tensor fbank: {e}"))?;
        let outputs = self
            .session
            .run(ort::inputs![input.as_str() => tensor])
            .map_err(|e| anyhow!("chạy model phân biệt người nói: {e}"))?;
        let (_, data) = outputs[output.as_str()]
            .try_extract_tensor::<f32>()
            .map_err(|e| anyhow!("đọc embedding: {e}"))?;
        let mut v: Vec<f32> = data.to_vec();
        let norm = v.iter().map(|x| x * x).sum::<f32>().sqrt();
        if norm <= 1e-9 {
            return Err(anyhow!("embedding người nói rỗng"));
        }
        for x in &mut v {
            *x /= norm;
        }
        Ok(v)
    }
}

enum SpeakerCmd {
    Warm,
    Embed { pcm: Vec<f32>, reply: SyncSender<Result<Vec<f32>, String>> },
}

/// Worker-backed speaker embedding service: the ONNX session lives on its own thread.
pub struct SpeakerService {
    model_path: PathBuf,
    tx: Mutex<Option<Sender<SpeakerCmd>>>,
}

impl SpeakerService {
    pub fn new(paths: &ModelPaths) -> Self {
        Self { model_path: paths.spk_model(), tx: Mutex::new(None) }
    }

    pub fn available(&self) -> bool {
        self.model_path.is_file()
    }

    /// Load the model in the background so the first live utterance does not wait for it.
    pub fn warmup(&self) {
        if !self.available() {
            return;
        }
        if let Ok(tx) = self.worker() {
            let _ = tx.send(SpeakerCmd::Warm);
        }
    }

    fn worker(&self) -> Result<Sender<SpeakerCmd>> {
        let mut guard = self.tx.lock().unwrap();
        if let Some(tx) = guard.as_ref() {
            return Ok(tx.clone());
        }
        let (tx, rx) = mpsc::channel::<SpeakerCmd>();
        let path = self.model_path.clone();
        thread::Builder::new()
            .name("bamboo-speaker".into())
            .spawn(move || {
                let mut embedder: Option<SpeakerEmbedder> = None;
                while let Ok(cmd) = rx.recv() {
                    match cmd {
                        SpeakerCmd::Warm => {
                            if embedder.is_none() && path.is_file() {
                                if let Ok(e) = SpeakerEmbedder::load(&path) {
                                    embedder = Some(e);
                                }
                            }
                        }
                        SpeakerCmd::Embed { pcm, reply } => {
                            if embedder.is_none() {
                                if !path.is_file() {
                                    let _ = reply.send(Err(
                                        "Chưa có model phân biệt người nói (speaker-embedding.onnx). Hãy tải trong mục Models.".into(),
                                    ));
                                    continue;
                                }
                                match SpeakerEmbedder::load(&path) {
                                    Ok(e) => embedder = Some(e),
                                    Err(e) => {
                                        let _ = reply.send(Err(format!("{e:#}")));
                                        continue;
                                    }
                                }
                            }
                            let res = embedder.as_mut().unwrap().embed(&pcm).map_err(|e| format!("{e:#}"));
                            let _ = reply.send(res);
                        }
                    }
                }
            })
            .context("spawn speaker worker")?;
        *guard = Some(tx.clone());
        Ok(tx)
    }

    /// Compute the L2-normalised speaker embedding of 16 kHz mono audio.
    pub fn embed(&self, pcm16k: &[f32]) -> Result<Vec<f32>> {
        if pcm16k.is_empty() {
            return Err(anyhow!("âm thanh rỗng"));
        }
        let tx = self.worker()?;
        let (rtx, rrx) = mpsc::sync_channel(1);
        tx.send(SpeakerCmd::Embed { pcm: pcm16k.to_vec(), reply: rtx })
            .map_err(|_| anyhow!("speaker worker đã dừng"))?;
        match rrx.recv_timeout(Duration::from_secs(20)) {
            Ok(Ok(v)) => Ok(v),
            Ok(Err(e)) => Err(anyhow!(e)),
            Err(_) => Err(anyhow!("speaker worker quá thời gian")),
        }
    }
}

/// Online speaker clustering for a live session: compares each utterance embedding with the
/// running centroids and either reuses a speaker id or creates a new one.
pub struct SpeakerTracker {
    profiles: Vec<Vec<f32>>,
    counts: Vec<u32>,
    pub threshold: f32,
    pub max_speakers: usize,
}

impl Default for SpeakerTracker {
    fn default() -> Self {
        Self::new()
    }
}

impl SpeakerTracker {
    pub fn new() -> Self {
        Self { profiles: Vec::new(), counts: Vec::new(), threshold: 0.65, max_speakers: 8 }
    }

    pub fn speaker_count(&self) -> usize {
        self.profiles.len()
    }

    /// Assign a normalised speaker embedding to a speaker id (0-based, in order of first appearance).
    pub fn assign(&mut self, emb: &[f32]) -> u32 {
        let mut best: Option<(usize, f32)> = None;
        for (i, p) in self.profiles.iter().enumerate() {
            let sim: f32 = p.iter().zip(emb).map(|(a, b)| a * b).sum();
            if best.map(|(_, bs)| sim > bs).unwrap_or(true) {
                best = Some((i, sim));
            }
        }
        if let Some((i, sim)) = best {
            if sim >= self.threshold || self.profiles.len() >= self.max_speakers {
                let count = self.counts[i] as f32;
                let w = (count / (count + 1.0)).min(0.9);
                let p = &mut self.profiles[i];
                for (pv, ev) in p.iter_mut().zip(emb) {
                    *pv = *pv * w + *ev * (1.0 - w);
                }
                let norm = p.iter().map(|x| x * x).sum::<f32>().sqrt();
                if norm > 1e-9 {
                    for x in p.iter_mut() {
                        *x /= norm;
                    }
                }
                self.counts[i] += 1;
                return i as u32;
            }
        }
        let id = self.profiles.len();
        self.profiles.push(emb.to_vec());
        self.counts.push(1);
        id as u32
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn norm(v: Vec<f32>) -> Vec<f32> {
        let n = v.iter().map(|x| x * x).sum::<f32>().sqrt();
        v.into_iter().map(|x| x / n).collect()
    }

    #[test]
    fn clusters_similar_embeddings_and_separates_others() {
        let mut t = SpeakerTracker::new();
        let a = norm(vec![1.0, 0.0, 0.0]);
        let a2 = norm(vec![0.98, 0.15, 0.0]);
        let b = norm(vec![0.0, 1.0, 0.0]);
        let c = norm(vec![0.0, 0.0, 1.0]);
        assert_eq!(t.assign(&a), 0);
        assert_eq!(t.assign(&a2), 0);
        assert_eq!(t.assign(&b), 1);
        assert_eq!(t.assign(&c), 2);
        assert_eq!(t.speaker_count(), 3);
    }
}
