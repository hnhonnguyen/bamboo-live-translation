//! Audio helpers: decoding files, resampling, WAV I/O.

use anyhow::{anyhow, Context, Result};
use std::path::Path;
use symphonia::core::audio::SampleBuffer;
use symphonia::core::codecs::DecoderOptions;
use symphonia::core::errors::Error as SymError;
use symphonia::core::formats::FormatOptions;
use symphonia::core::io::MediaSourceStream;
use symphonia::core::meta::MetadataOptions;
use symphonia::core::probe::Hint;

/// Sample rate used by TinyASR (mono f32 in [-1, 1]).
pub const ASR_RATE: u32 = 16_000;
/// Sample rate produced by VietTiny-TTS.
pub const TTS_RATE: u32 = 24_000;

/// Band-limited resampler (windowed-sinc interpolation). Good enough for speech at 24k↔48k↔16k.
pub fn resample(input: &[f32], from: u32, to: u32) -> Vec<f32> {
    if from == to || input.is_empty() || from == 0 || to == 0 {
        return input.to_vec();
    }
    let ratio = to as f64 / from as f64;
    // Cutoff relative to the input Nyquist frequency; below 1.0 when downsampling (anti-aliasing).
    let cutoff = ratio.min(1.0) * 0.96;
    let half: i64 = if ratio < 1.0 { 16 } else { 8 };
    let n_out = ((input.len() as f64) * ratio).round() as usize;
    let mut out = Vec::with_capacity(n_out);
    let n_in = input.len() as i64;
    for n in 0..n_out {
        let t = n as f64 / ratio;
        let c = t.floor() as i64;
        let mut acc = 0.0f64;
        for i in (c - half + 1)..=(c + half) {
            if i < 0 || i >= n_in {
                continue;
            }
            let x = t - i as f64;
            let s = if x.abs() < 1e-9 {
                1.0
            } else {
                let a = std::f64::consts::PI * cutoff * x;
                a.sin() / a
            };
            let w = x / half as f64;
            let win = if w.abs() >= 1.0 {
                0.0
            } else {
                0.42 + 0.5 * (std::f64::consts::PI * w).cos() + 0.08 * (2.0 * std::f64::consts::PI * w).cos()
            };
            acc += input[i as usize] as f64 * s * win;
        }
        out.push((acc * cutoff) as f32);
    }
    out
}

/// Peak-normalise gently if the signal is quiet; never amplifies above `max_gain`.
pub fn normalize(input: &mut [f32], target_peak: f32, max_gain: f32) {
    let peak = input.iter().fold(0.0f32, |m, x| m.max(x.abs()));
    if peak > 1e-4 && peak < target_peak {
        let gain = (target_peak / peak).min(max_gain);
        for x in input.iter_mut() {
            *x *= gain;
        }
    }
}

/// Decode any audio file Symphonia understands (wav, mp3, m4a/aac, flac, ogg) to mono f32 + its rate.
pub fn decode_file(path: &Path) -> Result<(Vec<f32>, u32)> {
    let file = std::fs::File::open(path).with_context(|| format!("open {}", path.display()))?;
    let mss = MediaSourceStream::new(Box::new(file), Default::default());
    let mut hint = Hint::new();
    if let Some(ext) = path.extension().and_then(|e| e.to_str()) {
        hint.with_extension(ext);
    }
    let probed = symphonia::default::get_probe()
        .format(&hint, mss, &FormatOptions { enable_gapless: true, ..Default::default() }, &MetadataOptions::default())
        .with_context(|| format!("unsupported audio format: {}", path.display()))?;
    let mut format = probed.format;
    let track = format.default_track().ok_or_else(|| anyhow!("no audio track in {}", path.display()))?;
    let track_id = track.id;
    let mut sample_rate = track.codec_params.sample_rate.unwrap_or(0);
    let mut decoder = symphonia::default::get_codecs().make(&track.codec_params, &DecoderOptions::default())?;
    let mut out: Vec<f32> = Vec::new();
    loop {
        let packet = match format.next_packet() {
            Ok(p) => p,
            Err(SymError::IoError(e)) if e.kind() == std::io::ErrorKind::UnexpectedEof => break,
            Err(SymError::ResetRequired) => break,
            Err(e) => return Err(e.into()),
        };
        if packet.track_id() != track_id {
            continue;
        }
        match decoder.decode(&packet) {
            Ok(decoded) => {
                let spec = *decoded.spec();
                if sample_rate == 0 {
                    sample_rate = spec.rate;
                }
                let channels = spec.channels.count().max(1);
                let mut buf = SampleBuffer::<f32>::new(decoded.capacity() as u64, spec);
                buf.copy_interleaved_ref(decoded);
                let samples = buf.samples();
                if channels == 1 {
                    out.extend_from_slice(samples);
                } else {
                    for frame in samples.chunks_exact(channels) {
                        out.push(frame.iter().sum::<f32>() / channels as f32);
                    }
                }
            }
            Err(SymError::DecodeError(_)) => continue,
            Err(e) => return Err(e.into()),
        }
    }
    if sample_rate == 0 {
        return Err(anyhow!("could not determine sample rate of {}", path.display()));
    }
    Ok((out, sample_rate))
}

/// Decode an audio file straight to 16 kHz mono f32 for TinyASR.
pub fn load_pcm16k(path: &Path) -> Result<Vec<f32>> {
    let (pcm, rate) = decode_file(path)?;
    let mut pcm = resample(&pcm, rate, ASR_RATE);
    normalize(&mut pcm, 0.9, 8.0);
    Ok(pcm)
}

/// Write mono 16-bit WAV.
pub fn write_wav(path: &Path, pcm: &[f32], sample_rate: u32) -> Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent).ok();
    }
    // Write to a sibling temp file and rename atomically so the audio player never opens a
    // half-written session WAV while it keeps growing with each streamed sentence.
    let ext = path.extension().and_then(|s| s.to_str()).unwrap_or("wav");
    let tmp = path.with_extension(format!("{ext}.part"));
    let res = (|| -> Result<()> {
        let spec = hound::WavSpec {
            channels: 1,
            sample_rate,
            bits_per_sample: 16,
            sample_format: hound::SampleFormat::Int,
        };
        let mut w = hound::WavWriter::create(&tmp, spec).with_context(|| format!("create {}", tmp.display()))?;
        for &x in pcm {
            let v = (x.clamp(-1.0, 1.0) * 32767.0) as i16;
            w.write_sample(v)?;
        }
        w.finalize()?;
        std::fs::rename(&tmp, path).with_context(|| format!("rename {}", path.display()))?;
        Ok(())
    })();
    if res.is_err() {
        let _ = std::fs::remove_file(&tmp);
    }
    res
}

/// Read a 16-bit WAV (used for macOS `say` output) to mono f32.
pub fn read_wav(path: &Path) -> Result<(Vec<f32>, u32)> {
    let mut r = hound::WavReader::open(path).with_context(|| format!("open {}", path.display()))?;
    let spec = r.spec();
    let ch = spec.channels.max(1) as usize;
    let mut out: Vec<f32> = Vec::new();
    match spec.sample_format {
        hound::SampleFormat::Int => {
            let scale = if spec.bits_per_sample <= 16 { 32768.0 } else { 2147483648.0 };
            let it = r.samples::<i32>();
            let mut frame = Vec::with_capacity(ch);
            for s in it {
                frame.push(s? as f32 / scale);
                if frame.len() == ch {
                    out.push(frame.iter().sum::<f32>() / ch as f32);
                    frame.clear();
                }
            }
        }
        hound::SampleFormat::Float => {
            let mut frame = Vec::with_capacity(ch);
            for s in r.samples::<f32>() {
                frame.push(s?);
                if frame.len() == ch {
                    out.push(frame.iter().sum::<f32>() / ch as f32);
                    frame.clear();
                }
            }
        }
    }
    Ok((out, spec.sample_rate))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resample_keeps_duration_and_tone() {
        let sr = 48_000u32;
        let input: Vec<f32> = (0..sr).map(|i| (2.0 * std::f32::consts::PI * 440.0 * i as f32 / sr as f32).sin() * 0.5).collect();
        let out = resample(&input, sr, 16_000);
        assert_eq!(out.len(), 16_000);
        let rms = (out.iter().map(|x| x * x).sum::<f32>() / out.len() as f32).sqrt();
        // 0.5 amplitude sine → RMS ≈ 0.3535
        assert!((rms - 0.3535).abs() < 0.02, "rms={rms}");
    }
}
