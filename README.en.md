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
> The cask installs the app into `/Applications` and exposes the **`bamboo-mcp`** command (stdio engine MCP) in `$(brew --prefix)/bin`. While running, the app also opens a **localhost MCP HTTP server** (`http://127.0.0.1:8765/mcp`) so agents can control the UI/live sessions — see the **MCP** section below.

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
| App | ~38 MB DMG download · ~91 MB installed (includes the ~7.6 MB speaker diarization model and the ~31 MB `bamboo-mcp` binary) |
| Essential models | ~1.2 GB download (Hy-MT2 1.8B Q4, TinyASR vi + en, Silero VAD, TinyPar, TinyLID, VietTiny-TTS 24 voices) |
| **Total disk space** | **~1.3 GB** (app ~91 MB + essential models ~1.2 GB) |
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
| `crates/bamboo-cli/` | Development CLI: `models`, `asr`, `mt`, `tts`, `pipeline`, `live-sim`, `auto` |
| `crates/bamboo-mcp/` | MCP stdio server (`bamboo-mcp`): on-device tools for agents |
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

## MCP

Bamboo ships 2 MCP servers:

### 1. App MCP server (controls UI & live sessions)

While the app is running, it opens an **MCP Streamable HTTP** endpoint on localhost only:

```
http://127.0.0.1:8765/mcp
```

- Enable/disable it in the app: **Settings → MCP (agent integration) → Enable MCP server** (persisted as `mcp_enabled` in `settings.json`, on by default). Override the port with `BAMBOO_MCP_PORT`; force it off with `BAMBOO_MCP_DISABLE=1`. If the default port is busy, the app tries the next ports and writes the actual URL to `~/Library/Application Support/com.bamboo.livetranslation/mcp-endpoint.json` (and logs `mcp.ready` in `latency.log`).
- Binds `127.0.0.1` only, validates localhost `Origin`, and opens no external network port. Closing the app stops the endpoint.
- Tools (18): `bamboo_status`, `bamboo_sources`, `bamboo_set_source`, `bamboo_start`, `bamboo_stop`, `bamboo_new_session`, `bamboo_events`, `bamboo_wait_job`, `bamboo_settings`, `bamboo_update_settings`, `bamboo_history`, `bamboo_job`, `bamboo_submit_file`, `bamboo_submit_text`, `bamboo_stop_playback`, `bamboo_delete_job`, `bamboo_delete_session`, `bamboo_clear_history`.
- Live workflow: `bamboo_start` (or `bamboo_set_source` then `bamboo_start`) returns `events_seq`; call `bamboo_events` with `after_seq` + `timeout_ms` to receive recorded events: `live-state`, `live-update` (partial), `live-preview` (draft translation), `job-update` (translated/TTS sentences), `session-finalize`, `toast`…; `bamboo_stop` stops and runs the full-session finalize pass. `bamboo_submit_file` / `bamboo_submit_text` return a `job_id`; follow progress with `bamboo_events` or `bamboo_wait_job`.
- `bamboo_status` returns app/live state, settings, language codes (`languages`), VietTiny voices (`viettiny_voices`) and macOS `say` voices (`say_voices`).

Client configuration for Streamable HTTP:

- **OpenCode** (`opencode.json`):

```json
{
  "$schema": "https://opencode.ai/config.json",
  "mcp": {
    "bamboo": {
      "type": "remote",
      "url": "http://127.0.0.1:8765/mcp",
      "enabled": true
    }
  }
}
```

- **Clients using `mcpServers` with URL support**:

```json
{
  "mcpServers": {
    "bamboo": {
      "url": "http://127.0.0.1:8765/mcp"
    }
  }
}
```

> Some MCP clients only support stdio; for those, use the engine server below for file/text tasks — controlling the UI/live session requires a Streamable HTTP capable client.

### 2. Stdio engine MCP (`bamboo-mcp`)

The Homebrew cask bundles the **`bamboo-mcp`** command (`which bamboo-mcp` → usually `/opt/homebrew/bin/bamboo-mcp`): a standalone stdio MCP server (JSON-RPC over stdin/stdout), no running app required, sharing models in `BAMBOO_DATA_DIR` or `~/Library/Application Support/com.bamboo.livetranslation/models`.

`mcpServers` client configuration (Claude Desktop, …):

```json
{
  "mcpServers": {
    "bamboo-engine": {
      "command": "bamboo-mcp",
      "args": []
    }
  }
}
```

| Tool | Arguments | Purpose |
|---|---|---|
| `bamboo_status` | — | Check installed models, 38 language codes, VietTiny voices and macOS `say` voices |
| `bamboo_transcribe` | `path`, `language?` (default `"auto"`) | Transcribe an audio file (WAV/MP3/M4A/FLAC/MP4…) with TinyASR; returns `transcript` + `segments` with ms timestamps |
| `bamboo_translate` | `text`, `target_lang`, `temperature?`, `max_tokens?` | Translate text into 38 languages with Hy-MT2 (long text chunked automatically) |
| `bamboo_synthesize` | `text`, `out_path`, `language?` (default `"vi"`), `voice?` (`"hai_dang"`) | Synthesize a WAV file with VietTiny-TTS (vi/en) or macOS `say` voices |
| `bamboo_pipeline` | `path`, `out_path`, `target_lang`, `source_lang?` (`"auto"`), `voice?`, `temperature?`, `max_tokens?` | Full file pipeline: audio → transcript → translation → dubbed WAV |

From source: `make mcp` → `./target/release/bamboo-mcp`. Each tool returns JSON in `content[0].text`; execution errors return `isError: true`; models are loaded once and reused for the lifetime of the MCP process.

**Microphone** and **System Audio Recording** permissions remain granted by macOS to the app; MCP does not bypass them and never exposes a network port beyond localhost.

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
