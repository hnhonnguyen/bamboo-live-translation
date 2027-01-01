<p align="center">
  <img src="app/Resources/icon-256.png" width="120" alt="Bamboo Live Translation">
</p>

<h1 align="center">Bamboo Live Translation</h1>
<p align="center">
  <strong>On-device live translation for macOS — 100% offline, nothing leaves your Mac</strong><br>
  TinyASR → Hy-MT2 → VietTiny-TTS · SwiftUI · Rust · Apple Liquid Glass
</p>

<p align="center">
  <a href="README.en.md"><b>English</b></a> · <a href="README.md">Tiếng Việt</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.2%2B-16375C?style=flat-square" alt="macOS 14.2+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-8FCF42?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Homebrew-cask-F0A020?style=flat-square" alt="Homebrew Cask">
  <img src="https://img.shields.io/badge/100%25%20Offline-No%20data%20leaves%20your%20device-0E7A5F?style=flat-square" alt="100% offline">
  <img src="https://img.shields.io/badge/License-MIT-16375C?style=flat-square" alt="MIT">
</p>

![Bamboo Live Translation interface](docs/screenshot.en.png)

## Overview

Bamboo Live Translation is a **100% on-device** live translation app for Apple Silicon: speech recognition with **TinyASR**, translation with **Hy-MT2** (llama.cpp Metal), and speech synthesis with **VietTiny-TTS** / macOS `say`. **All audio, text, and history are processed and stored locally on your Mac — no data ever leaves your device, no cloud, no WebView.** Once models are downloaded, the app **runs completely offline** with no network connection required.

## Features

- **Live translation** from the microphone, system audio, or audio files.
- **Text input** for direct translation or text-to-speech.
- **38 languages**, with natural voices for Vietnamese and English.
- **Automatic language detection** per sentence — mix multiple languages in one conversation.
- **Translations appear while you speak**, without waiting for the sentence to finish.
- **Full-session finalize on stop** — the app automatically re-runs recognition and translation with full context over the recorded audio, **re-splits sentences** from the final content, then updates history, dubbed audio, and subtitles; every sentence shows an SRT-style timestamp on the UI.
- **Speaker labeling in conversations** — an on-device CoreML model separates up to 2 speakers (Speaker 1/2) in real time as each sentence is committed while listening, then refines the labels on finalize; it shows a colored badge next to each timestamp and in history, prefixes speaker names in exported SRT, and lets you toggle the feature and choose a separate voice for each speaker right in the Text-to-speech pane.
- **Seamless speech playback** with a queue that never cuts off the current sentence; a snap-to-step speed slider from 0.25× to 3×.
- **Per-session history** — review the full conversation and replay the dubbed audio.
- **Audio and SRT export** — SRT subtitles always use the original audio timestamps; supports both realtime and source-timestamp-aligned (Sync SRT) modes; finalized session TTS is exported aligned to the original audio timeline; translated sentences longer than their original slot are sped up pitch-preservingly (up to 3×) to keep sync.
- **3 themes**: Light, Dark, and Transparent.
- **Bilingual interface** — switch between Vietnamese and English in Settings.
- **In-app model manager** — download, update, and choose models easily.
- **100% offline & private** — no audio, text, or any other data ever leaves your device; once models are downloaded, every feature works with no internet connection.

## Installation

### Homebrew (recommended)

```bash
brew tap hnhonnguyen/bamboo
brew trust hnhonnguyen/bamboo
brew install --cask bamboo-live-translation
```

Upgrade / uninstall:

```bash
brew upgrade --cask bamboo-live-translation
brew uninstall --cask bamboo-live-translation
```

> DMG releases are hosted in the public tap repository `hnhonnguyen/homebrew-bamboo`. Recent Homebrew versions require `brew trust` for third-party taps.

### First launch (Gatekeeper)

Releases are **ad-hoc signed** (not notarized with an Apple Developer ID), so macOS may block the first launch. Choose one of these options:

1. **System Settings (recommended)** — open the app once to trigger the warning → **System Settings → Privacy & Security → Open Anyway** → enter your password/Touch ID → **Open**. On macOS 14: right-click the app → **Open**.
2. **Terminal** — only for releases downloaded from the official tap:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Bamboo Live Translation.app"
   open "/Applications/Bamboo Live Translation.app"
   ```

After launch, the app will request **Microphone** access (when you click *Speak into mic*) and **System Audio Recording** access (when listening to system audio) in **System Settings → Privacy & Security**.

### Requirements & resources

| Item | Requirement / size |
|---|---|
| Operating system | macOS 14.2+ on Apple Silicon (tested on M1 Pro 16 GB, macOS 26.7) |
| App | ~25 MB DMG download · ~60 MB installed (includes the ~7.6 MB speaker diarization model) |
| Essential models | ~1.2 GB download (Hy-MT2 1.8B Q4, TinyASR vi + en, Silero VAD, TinyPar, TinyLID, VietTiny-TTS 24 voices) |
| **Total disk space** | **~1.3 GB** (app ~60 MB + essential models ~1.2 GB) |
| Additional TinyASR language packs | ~30–40 MB each (~45–50 MB unpacked) |
| RAM | ~1.5–2 GB during live translation/text-to-speech, ~0.4 GB idle; 8 GB+ recommended (16 GB comfortable) |
| CPU / GPU | Apple Silicon (M1 or newer) · Metal |
| Network | Only needed to download models; afterwards **runs fully offline** and sends no data off your device |

## Build from Source

Requirements: Command Line Tools (`swiftc`, `clang` — no Xcode needed), Rust stable, `cmake`, `curl`.

```bash
make models     # optional: pre-download essential models
make app        # build release → build/Bamboo Live Translation.app
make run        # build + launch the app
make dmg        # package build/Bamboo Live Translation.dmg
make test       # Rust core unit tests
```

The app bundle is **statically** linked (`libbamboo_ffi.a`) and does not depend on the `target/` directory.

## Architecture

![Bamboo Live Translation architecture](docs/architecture.en.png)

| Component | Role |
|---|---|
| `app/Bamboo/` | SwiftUI app: Liquid Glass, live UI, audio capture, playback queue, file export, CoreML speaker diarization (`SpeakerDiarizer.swift`) |
| `crates/bamboo-core/` | Pure Rust engines: ASR, MT, TTS, audio, languages, model paths |
| `crates/bamboo-ffi/` | C ABI (`bamboo.h`) + state, pipeline, live session, preview, downloads |
| `crates/bamboo-cli/` | Development CLI: `models`, `asr`, `mt`, `tts`, `pipeline`, `live-sim`, `auto`, `app` (UI bridge for agents) |
| `vendor/tinyasr/`, `vendor/viettiny/` | TinyASR and VietTiny-TTS (Apache-2.0, Rust ports) |
| `scripts/` | Build app/DMG, fetch models, generate icons, Homebrew release |

## Data

| Path | Contents |
|---|---|
| `~/Library/Application Support/com.bamboo.livetranslation/settings.json` | Languages, voices, theme, beam, temperature… |
| `…/history.json` | Last 300 entries |
| `…/audio/<job-id>.wav` | 24 kHz TTS for file/text entries |
| `…/audio/session-<id>-src.wav` | Original recording of a listening session (16 kHz) |
| `…/audio/session-<id>-tts.wav` | Combined TTS for a listening session (24 kHz) |
| `…/models/` | Hy-MT2 GGUF, TinyASR packs + VAD/TinyPar/TinyLID, VietTiny-TTS |
| `…/logs/latency.log` | Latency diagnostics log (audio in → ASR → MT → TTS → playback), rotates at 5 MB |
| `…/bridge.sock` | JSON-lines Unix socket to control the running app for agents (current user only) |

Set `BAMBOO_DATA_DIR` to use a different data directory for testing.

## Shortcuts & CLI

| Shortcut | Action |
|---|---|
| `⌘⇧N` | Create a new session |
| `⌘⇧M` | Start / stop listening session |
| `⌘O` | Choose an audio file |
| `⌘⇧H` | Show / hide History |
| `⌘⇧B` | Open Models |
| `⌘,` | Open Settings |

```bash
cargo build --release -p bamboo-cli
./target/release/bamboo-cli mt --to vi "Hello, how are you?"
./target/release/bamboo-cli pipeline out.wav --src vi --tgt en --voice truc_ly --out-dir out/
```

### Agent UI bridge (`bridge.sock`)

The app automatically opens a current-user-only Unix socket at `…/bridge.sock` (override with `BAMBOO_BRIDGE_SOCKET`, disable with `BAMBOO_BRIDGE_DISABLE=1`). The protocol is **JSON Lines**: send `{"id":1,"cmd":"..."}` → receive `{"id":1,"ok":true,"data":...}`; the `subscribe` command switches the connection to an NDJSON event stream (`snapshot`, then `live-state`, `live-update`, `live-preview`, `job-update`, `job-remove`, `session-finalize`, `settings`, `toast`...). The bridge drives the live app directly (UI state, live sessions, history) and opens no network port.

Commands: `ping`, `status`, `sources`, `set_source`, `start`, `stop`, `new_session`, `settings`, `update_settings`, `history`, `job`, `submit_file`, `submit_text`, `stop_playback`, `delete_job`, `delete_session`, `clear_history`, `subscribe` / `unsubscribe`.

```bash
cargo build --release -p bamboo-cli
./target/release/bamboo-cli app status
./target/release/bamboo-cli app set-source system          # or mic, app:<app name>, bundle id
./target/release/bamboo-cli app update-settings --patch '{"source_lang":"en","target_lang":"vi"}'
./target/release/bamboo-cli app start                     # or --source system
./target/release/bamboo-cli app watch --events live-state,live-update,live-preview,job-update,session-finalize
./target/release/bamboo-cli app stop
./target/release/bamboo-cli app submit-file /path/to/audio.wav
./target/release/bamboo-cli app history --limit 10
```

You can also send JSON directly to the socket, or use `--socket` (before `app`) / `BAMBOO_BRIDGE_SOCKET`. Microphone and System Audio Recording permissions still belong to the app and are granted by macOS; the bridge does not bypass them.

## Models & Licenses

| Component | License |
|---|---|
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) ([Telegram](https://telegram.org) / [Dmytro Karaush](https://github.com/dkaraush/tinyasr)) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [Hy-MT2-1.8B GGUF](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) (Tencent Hunyuan) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [VietTiny-TTS](https://github.com/quzanh1130/VietTiny-TTS) (quzanh1130) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [WeSpeaker V2 CoreML](https://huggingface.co/FluidInference/speaker-diarization-coreml) (pyannote / WeSpeaker / Fluid Inference, modified CoreML conversion) | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) · [ONNX Runtime](https://github.com/microsoft/onnxruntime) · [QuickJS](https://github.com/quickjs-ng/quickjs) | [MIT](https://opensource.org/license/mit) |
| [Symphonia](https://github.com/pdeljanov/Symphonia) | [MPL-2.0](https://www.mozilla.org/en-US/MPL/2.0/) |

The speaker diarization model is bundled at `app/Resources/models/`; see the accompanying `NOTICE.md` and `LICENSE` for full attribution and license scope. All inference runs on-device via CoreML.

Released under the [**MIT**](https://opensource.org/license/mit) license.
