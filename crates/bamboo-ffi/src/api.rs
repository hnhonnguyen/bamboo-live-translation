//! C ABI exported to the SwiftUI host.

use crate::downloads;
use crate::live;
use crate::pipeline;
use crate::state::*;
use bamboo_core::langs::{AsrPack, Lang, VietVoice, ASR_PACKS, LANGS, VIETVOICES};
use bamboo_core::paths::ModelStatus;
use serde::Serialize;
use std::ffi::{c_char, c_void, CStr, CString};
use std::sync::Arc;

pub struct Bamboo {
    state: Arc<AppState>,
}

fn cstr_to_string(p: *const c_char) -> String {
    if p.is_null() {
        String::new()
    } else {
        unsafe { CStr::from_ptr(p) }.to_string_lossy().into_owned()
    }
}

fn ok_json<T: Serialize>(data: T) -> *mut c_char {
    let text = serde_json::json!({ "ok": true, "data": data }).to_string();
    CString::new(text).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
}

fn err_json(msg: impl Into<String>) -> *mut c_char {
    let text = serde_json::json!({ "ok": false, "error": msg.into() }).to_string();
    CString::new(text).map(|c| c.into_raw()).unwrap_or(std::ptr::null_mut())
}

fn result_json<T: Serialize>(r: Result<T, String>) -> *mut c_char {
    match r {
        Ok(v) => ok_json(v),
        Err(e) => err_json(e),
    }
}

fn guarded(f: impl FnOnce() -> *mut c_char) -> *mut c_char {
    match std::panic::catch_unwind(std::panic::AssertUnwindSafe(f)) {
        Ok(p) => p,
        Err(_) => err_json("lỗi nội bộ của lõi Rust"),
    }
}

#[derive(Serialize)]
struct Bootstrap {
    settings: Settings,
    status: ModelStatus,
    langs: Vec<Lang>,
    asr_packs: Vec<AsrPack>,
    voices: Vec<VietVoice>,
    history: Vec<Job>,
    data_dir: String,
    version: String,
}

#[no_mangle]
pub extern "C" fn bamboo_new(callback: Option<extern "C" fn(*const c_char, *mut c_void)>, userdata: *mut c_void) -> *mut Bamboo {
    guarded_new(callback, userdata)
}

fn guarded_new(callback: Option<extern "C" fn(*const c_char, *mut c_void)>, userdata: *mut c_void) -> *mut Bamboo {
    match std::panic::catch_unwind(move || {
        let sink = EventSink::new(callback, userdata);
        let state = AppState::new(sink);
        Box::into_raw(Box::new(Bamboo { state }))
    }) {
        Ok(p) => p,
        Err(_) => std::ptr::null_mut(),
    }
}

/// Register the host speaker-diarizer callback (called from the finalize background thread).
#[no_mangle]
pub extern "C" fn bamboo_set_diarizer(
    b: *mut Bamboo,
    callback: Option<extern "C" fn(*const c_char, *const c_char, *mut c_void) -> *mut c_char>,
    userdata: *mut c_void,
) {
    let _ = std::panic::catch_unwind(|| {
        let Some(st) = (unsafe { state(b) }) else { return };
        *st.diarizer.lock().unwrap() = callback.map(|callback| DiarizeHook { callback, userdata: userdata as usize });
    });
}

/// Register the host online diarizer used during live sessions (raw 16 kHz PCM → 1-based speaker).
#[no_mangle]
pub extern "C" fn bamboo_set_live_diarizer(
    b: *mut Bamboo,
    callback: Option<extern "C" fn(*const c_char, *const f32, usize, *mut c_void) -> i32>,
    userdata: *mut c_void,
) {
    let _ = std::panic::catch_unwind(|| {
        let Some(st) = (unsafe { state(b) }) else { return };
        *st.live_diarizer.lock().unwrap() = callback.map(|callback| LiveDiarizerHook { callback, userdata: userdata as usize });
    });
}

#[no_mangle]
pub extern "C" fn bamboo_free(b: *mut Bamboo) {
    if b.is_null() {
        return;
    }
    let _ = std::panic::catch_unwind(|| unsafe {
        drop(Box::from_raw(b));
    });
}

#[no_mangle]
pub extern "C" fn bamboo_string_free(s: *mut c_char) {
    if s.is_null() {
        return;
    }
    unsafe {
        drop(CString::from_raw(s));
    }
}

unsafe fn state<'a>(b: *mut Bamboo) -> Option<&'a Arc<AppState>> {
    if b.is_null() {
        None
    } else {
        Some(&(*b).state)
    }
}

#[no_mangle]
pub extern "C" fn bamboo_bootstrap(b: *mut Bamboo) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        let boot = Bootstrap {
            settings: st.settings_snapshot(),
            status: st.status(),
            langs: LANGS.to_vec(),
            asr_packs: ASR_PACKS.to_vec(),
            voices: VIETVOICES.to_vec(),
            history: st.history_snapshot(),
            data_dir: bamboo_core::paths::data_dir().display().to_string(),
            version: env!("CARGO_PKG_VERSION").to_string(),
        };
        ok_json(boot)
    })
}

#[no_mangle]
pub extern "C" fn bamboo_update_settings(b: *mut Bamboo, settings_json: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        let raw = cstr_to_string(settings_json);
        let parsed: Settings = match serde_json::from_str(&raw) {
            Ok(s) => s,
            Err(e) => return err_json(format!("cài đặt không hợp lệ: {e}")),
        };
        let clean = sane_settings(parsed);
        *st.settings.lock().unwrap() = clean.clone();
        st.save_settings();
        st.sink.emit("settings", &clean);
        ok_json(clean)
    })
}

#[no_mangle]
pub extern "C" fn bamboo_refresh_say_voices(b: *mut Bamboo) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        let fresh = bamboo_core::paths::say_voices();
        *st.say_voices.lock().unwrap() = fresh.clone();
        ok_json(fresh)
    })
}

#[no_mangle]
pub extern "C" fn bamboo_download_specs(b: *mut Bamboo) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        ok_json(bamboo_core::paths::download_specs(&st.paths))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_missing_models(b: *mut Bamboo, prefix: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        let prefix = cstr_to_string(prefix);
        ok_json(bamboo_core::paths::missing_ids(&st.paths, &prefix))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_missing_essentials(b: *mut Bamboo) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        ok_json(bamboo_core::paths::missing_essential_ids(&st.paths))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_download_model(b: *mut Bamboo, id: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        let id = cstr_to_string(id);
        result_json(downloads::start(st, &id).map(|_| serde_json::json!({})))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_cancel_download(b: *mut Bamboo, id: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        downloads::cancel(st, &cstr_to_string(id));
        ok_json(serde_json::json!({}))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_transcribe_file(b: *mut Bamboo, path: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        result_json(pipeline::transcribe_file(st, cstr_to_string(path)))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_run_text_source(b: *mut Bamboo, text: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        result_json(pipeline::run_text_source(st, cstr_to_string(text)))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_run_text_target(b: *mut Bamboo, text: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        result_json(pipeline::run_text_target(st, cstr_to_string(text)))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_delete_job(b: *mut Bamboo, id: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        st.remove_job(&cstr_to_string(id));
        ok_json(serde_json::json!({}))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_delete_session(b: *mut Bamboo, session_id: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        st.remove_session(&cstr_to_string(session_id));
        ok_json(serde_json::json!({}))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_clear_history(b: *mut Bamboo) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        st.clear_history();
        ok_json(serde_json::json!({}))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_cancel_pending(b: *mut Bamboo) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        let flags: Vec<Arc<std::sync::atomic::AtomicBool>> = st.cancels.lock().unwrap().values().cloned().collect();
        for f in flags {
            f.store(true, std::sync::atomic::Ordering::Relaxed);
        }
        ok_json(serde_json::json!({}))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_live_start(b: *mut Bamboo, source_kind: *const c_char, source_label: *const c_char) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        let kind = cstr_to_string(source_kind);
        let label = cstr_to_string(source_label);
        result_json(live::start(st, &kind, &label).map(|_| serde_json::json!({})))
    })
}

/// Hot path: called from the audio thread with 16 kHz mono f32 samples. Never blocks, never allocates
/// unbounded memory (drops audio if the recogniser is behind).
#[no_mangle]
pub extern "C" fn bamboo_live_push(b: *mut Bamboo, pcm16k: *const f32, n: usize) {
    if b.is_null() || pcm16k.is_null() || n == 0 {
        return;
    }
    let st = unsafe { &(*b).state };
    if !st.live_active.load(std::sync::atomic::Ordering::Relaxed) {
        return;
    }
    let slice = unsafe { std::slice::from_raw_parts(pcm16k, n) };
    live::push(st, slice.to_vec());
}

#[no_mangle]
pub extern "C" fn bamboo_live_stop(b: *mut Bamboo) -> *mut c_char {
    guarded(|| {
        let Some(st) = (unsafe { state(b) }) else { return err_json("handle rỗng") };
        live::stop(st);
        ok_json(serde_json::json!({}))
    })
}

#[no_mangle]
pub extern "C" fn bamboo_version() -> *const c_char {
    concat!(env!("CARGO_PKG_VERSION"), "\0").as_ptr() as *const c_char
}
