//! Model downloads via the system `curl` (resumable, with progress events).

use crate::state::AppState;
use bamboo_core::paths::DownloadSpec;
use serde::Serialize;
use std::io::Read;
use std::path::PathBuf;
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;
use std::time::Duration;

#[derive(Clone, Serialize)]
pub struct DownloadProgress {
    pub id: String,
    pub received_mb: f64,
    pub total_mb: f64,
    /// "downloading" | "done" | "error" | "cancelled"
    pub state: String,
    pub error: Option<String>,
}

pub fn start(state: &Arc<AppState>, id: &str) -> Result<(), String> {
    let spec = bamboo_core::paths::download_specs(&state.paths)
        .into_iter()
        .find(|s| s.id == id)
        .ok_or_else(|| format!("không rõ mục tải: {id}"))?;
    let cancel = Arc::new(AtomicBool::new(false));
    {
        let mut dl = state.downloads.lock().unwrap();
        if dl.contains_key(id) {
            return Err("Mục này đang được tải".into());
        }
        dl.insert(id.to_string(), cancel.clone());
    }
    let state2 = state.clone();
    let id2 = id.to_string();
    let spawned = std::thread::Builder::new().name("bamboo-download".into()).spawn(move || {
        let outcome = download_blocking(&state2, &spec, &cancel);
        state2.downloads.lock().unwrap().remove(&id2);
        if let Err(e) = outcome {
            let rel = bamboo_core::paths::download_specs(&state2.paths)
                .into_iter()
                .find(|s| s.id == id2)
                .map(|s| s.rel_path)
                .unwrap_or_default();
            let received = state2.paths.root.join(rel).metadata().map(|m| m.len() as f64 / 1048576.0).unwrap_or(0.0);
            state2.sink.emit(
                "download-progress",
                &DownloadProgress { id: id2.clone(), received_mb: received, total_mb: 0.0, state: "error".into(), error: Some(e) },
            );
        }
        state2.sink.emit("models-changed", &state2.status());
    });
    if let Err(e) = spawned {
        state.downloads.lock().unwrap().remove(id);
        return Err(format!("không tạo được luồng tải: {e}"));
    }
    Ok(())
}

pub fn cancel(state: &AppState, id: &str) {
    if let Some(flag) = state.downloads.lock().unwrap().get(id) {
        flag.store(true, Ordering::SeqCst);
    }
}

fn download_blocking(state: &AppState, spec: &DownloadSpec, cancel: &AtomicBool) -> Result<(), String> {
    let dest: PathBuf = state.paths.root.join(&spec.rel_path);
    if let Some(parent) = dest.parent() {
        std::fs::create_dir_all(parent).map_err(|e| format!("tạo thư mục {}: {e}", parent.display()))?;
    }
    if dest.is_file() && dest.metadata().map(|m| m.len() > 0).unwrap_or(false) {
        state.sink.emit(
            "download-progress",
            &DownloadProgress { id: spec.id.clone(), received_mb: spec.expected_mb, total_mb: spec.expected_mb, state: "done".into(), error: None },
        );
        return Ok(());
    }
    let part = PathBuf::from(format!("{}.part", dest.display()));
    let mut child = Command::new("curl")
        .args(["-sS", "-L", "--fail", "--retry", "5", "--retry-delay", "2", "-C", "-", "-o"])
        .arg(&part)
        .arg(&spec.url)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("không chạy được curl: {e}"))?;

    let mut cancelled = false;
    let status = loop {
        if cancel.load(Ordering::Relaxed) {
            cancelled = true;
            let _ = child.kill();
            let _ = child.wait();
            break None;
        }
        match child.try_wait() {
            Ok(Some(st)) => break Some(st),
            Ok(None) => {
                let received = part.metadata().map(|m| m.len() as f64 / 1048576.0).unwrap_or(0.0);
                state.sink.emit(
                    "download-progress",
                    &DownloadProgress {
                        id: spec.id.clone(),
                        received_mb: (received * 10.0).round() / 10.0,
                        total_mb: spec.expected_mb,
                        state: "downloading".into(),
                        error: None,
                    },
                );
                std::thread::sleep(Duration::from_millis(300));
            }
            Err(e) => {
                let _ = child.kill();
                return Err(format!("theo dõi curl: {e}"));
            }
        }
    };

    if cancelled {
        let received = part.metadata().map(|m| m.len() as f64 / 1048576.0).unwrap_or(0.0);
        state.sink.emit(
            "download-progress",
            &DownloadProgress { id: spec.id.clone(), received_mb: received, total_mb: spec.expected_mb, state: "cancelled".into(), error: None },
        );
        return Ok(());
    }
    let status = status.ok_or_else(|| "curl dừng bất thường".to_string())?;
    if !status.success() {
        let mut err_text = String::new();
        if let Some(mut se) = child.stderr.take() {
            let _ = se.read_to_string(&mut err_text);
        }
        return Err(format!("curl thoát với {}: {}", status.code().unwrap_or(-1), err_text.trim()));
    }
    std::fs::rename(&part, &dest).map_err(|e| format!("đổi tên {}: {e}", dest.display()))?;
    let size = dest.metadata().map(|m| m.len() as f64 / 1048576.0).unwrap_or(0.0);
    let _ = spec;
    state.sink.emit(
        "download-progress",
        &DownloadProgress {
            id: spec.id.clone(),
            received_mb: (size * 10.0).round() / 10.0,
            total_mb: if spec.expected_mb > 0.0 { spec.expected_mb } else { (size * 10.0).round() / 10.0 },
            state: "done".into(),
            error: None,
        },
    );
    Ok(())
}
