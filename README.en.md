<p align="center">
  <img src="app/Resources/icon-256.png" width="120" alt="Bamboo Live Translation">
</p>

<h1 align="center">Bamboo Live Translation</h1>
<p align="center">
  <strong>On-device live translation for macOS — 100% offline, data never leaves your Mac</strong><br>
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

Bamboo Live Translation is an **on-device** live translation app for Apple Silicon Macs: speech recognition with **TinyASR**, translation with **Hy-MT2** (llama.cpp Metal), and speech synthesis with **VietTiny-TTS** / macOS `say`. All audio, text, and history are processed and stored locally; once models are downloaded, the app runs fully offline.

## Features

- **Live translation** from the microphone, system audio, or audio files; draft translations appear while you speak.
- **38 languages**, automatic per-sentence language detection, and natural voices for Vietnamese and English.
- **Text input** for direct translation or text-to-speech.
- **Full-session finalize on stop**: re-runs recognition and translation with full context, re-splits sentences, and updates history, subtitles, and dubbed audio; every sentence is shown with an SRT-style timestamp.
- **On-device speaker labeling** (CoreML, up to 2 speakers): labels sentences live and refines them on finalize; shown as badges in the UI/history, prefixed in exported SRT, with separate voices per speaker in the **Text-to-speech** pane.
- **Seamless speech playback** through a queue that never cuts off the current sentence; 0.25×–3× speed slider with 0.25× snap steps.
- **Audio & SRT export**: SRT uses original audio timestamps (realtime or Sync SRT); finalized-session TTS aligns with the original timeline, speeding up pitch-preservingly (up to 3×) when a translation is longer than its slot.
- **Per-session history**, 3 themes (Light, Dark, Transparent), Vietnamese/English interface, and an in-app model manager.
- **Private by design**: no audio, text, or other data leaves your device; network access is only needed to download models.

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

> DMG releases are hosted in the `hnhonnguyen/homebrew-bamboo` tap. Homebrew requires `brew trust` for third-party taps. The cask installs the app into `/Applications` and exposes `bamboo-mcp` in `$(brew --prefix)/bin`; while running, the app also serves an MCP HTTP endpoint on localhost (see [MCP](#mcp)).

### First launch (Gatekeeper)

Releases are **ad-hoc signed** (not notarized with an Apple Developer ID), so macOS may block the first launch:

1. **System Settings (recommended)**: open the app once to trigger the warning → **System Settings → Privacy & Security → Open Anyway** (macOS 14: right-click the app → **Open**).
2. **Terminal** (official tap downloads only):
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Bamboo Live Translation.app"
   open "/Applications/Bamboo Live Translation.app"
   ```

After launch, grant **Microphone** and **System Audio Recording** access in **System Settings → Privacy & Security** when prompted.

### Requirements

| Item | Requirement / size |
|---|---|
| Operating system | macOS 14.2+ on Apple Silicon (M1 or newer) |
| Disk space | ~38 MB DMG · ~91 MB installed (includes the ~7.6 MB speaker diarization model and ~31 MB `bamboo-mcp`); essential models ~1.2 GB (Hy-MT2 1.8B Q4, TinyASR vi/en, Silero VAD, TinyPar, TinyLID, VietTiny-TTS 24 voices); total ~1.3 GB |
| Additional TinyASR packs | ~30–40 MB each (~45–50 MB unpacked) |
| RAM | ~1.5–2 GB during live translation/text-to-speech · ~0.4 GB idle · 8 GB+ recommended |
| Network | Only needed to download models; afterwards the app runs fully offline |

## Build from Source

Requirements: Command Line Tools (`swiftc`, `clang`; no Xcode needed), Rust stable, `cmake`, `curl`.

```bash
make models     # optional: pre-download essential models
make app        # build release → build/Bamboo Live Translation.app
make run        # build + launch the app
make dmg        # package build/Bamboo Live Translation.dmg
make test       # Rust core unit tests
```

The app bundle is statically linked (`libbamboo_ffi.a`) and does not depend on the `target/` directory.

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

Default directory: `~/Library/Application Support/com.bamboo.livetranslation/` (override with `BAMBOO_DATA_DIR`).

| Path | Contents |
|---|---|
| `settings.json` | Languages, voices, theme, beam, temperature… |
| `history.json` | Last 300 entries |
| `audio/<job-id>.wav` | 24 kHz TTS for file/text entries |
| `audio/session-<id>-{src,tts}.wav` | Original recording (16 kHz) / combined TTS (24 kHz) of a listening session |
| `models/` | Hy-MT2 GGUF, TinyASR packs + VAD/TinyPar/TinyLID, VietTiny-TTS |
| `logs/latency.log` | Latency diagnostics log (audio in → ASR → MT → TTS → playback), rotates at 5 MB |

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

Bamboo ships two MCP servers: an in-app server for UI/live-session control and a stdio engine server for file/text tasks.

### 1. App MCP server (UI & live sessions)

While the app is running, it serves `http://127.0.0.1:8765/mcp` (Streamable HTTP, localhost only).

- **Enable/disable**: **Settings → MCP (agent integration) → Enable MCP server** (`mcp_enabled` in `settings.json`, on by default). `BAMBOO_MCP_PORT` overrides the port; `BAMBOO_MCP_DISABLE=1` forces it off. If the port is busy, the app tries the next one and writes the actual URL to `mcp-endpoint.json` in the data directory (logs `mcp.ready` in `latency.log`).
- **Security**: binds `127.0.0.1` only, validates localhost `Origin`, and opens no external port; closing the app stops the server.
- **Tools (18)**:

```
bamboo_status          bamboo_sources         bamboo_set_source     bamboo_start
bamboo_stop            bamboo_new_session     bamboo_events         bamboo_wait_job
bamboo_settings        bamboo_update_settings bamboo_history        bamboo_job
bamboo_submit_file     bamboo_submit_text     bamboo_stop_playback
bamboo_delete_job      bamboo_delete_session  bamboo_clear_history
```

- **Live workflow**: `bamboo_start` (or `bamboo_set_source` first) returns `events_seq`; call `bamboo_events` with `after_seq` + `timeout_ms` to receive `live-state`, `live-update`, `live-preview`, `job-update`, `session-finalize`, `toast`…; `bamboo_stop` stops and runs the full-session finalize pass. `bamboo_submit_file` / `bamboo_submit_text` return a `job_id`; follow progress with `bamboo_events` or `bamboo_wait_job`.
- `bamboo_status` returns app/live state, settings, `languages`, `viettiny_voices`, and `say_voices`.

**OpenCode** (`opencode.json`):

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

For clients supporting `mcpServers` with URL: `{"mcpServers": {"bamboo": {"url": "http://127.0.0.1:8765/mcp"}}}`. UI/live control requires a Streamable HTTP-capable client.

### 2. Engine MCP server (stdio)

The Homebrew cask bundles `bamboo-mcp` (`$(brew --prefix)/bin/bamboo-mcp`): a standalone stdio MCP server (JSON-RPC over stdin/stdout), no running app required, sharing models in `BAMBOO_DATA_DIR` or `…/models`. Suitable for stdio-only clients and file/text tasks.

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
| `bamboo_status` | — | Check installed models, 38 language codes, VietTiny voices, and macOS `say` voices |
| `bamboo_transcribe` | `path`, `language?` (`"auto"`) | Transcribe an audio file (WAV/MP3/M4A/FLAC/MP4…) with TinyASR; returns `transcript` + `segments` with ms timestamps |
| `bamboo_translate` | `text`, `target_lang`, `temperature?`, `max_tokens?` | Translate into 38 languages with Hy-MT2; long text is chunked automatically |
| `bamboo_synthesize` | `text`, `out_path`, `language?` (`"vi"`), `voice?` (`"hai_dang"`) | Synthesize a WAV file with VietTiny-TTS (vi/en) or macOS `say` voices |
| `bamboo_pipeline` | `path`, `out_path`, `target_lang`, `source_lang?` (`"auto"`), `voice?`, `temperature?`, `max_tokens?` | Full file pipeline: audio → transcript → translation → dubbed WAV |

From source: `make mcp` → `./target/release/bamboo-mcp`. Each tool returns JSON in `content[0].text`; execution errors return `isError: true`; models are loaded once and reused for the lifetime of the MCP process. MCP does not bypass macOS **Microphone** / **System Audio Recording** permissions and never exposes a network port beyond localhost.

## Models & Licenses

| Component | License |
|---|---|
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) ([Telegram](https://telegram.org) / [Dmytro Karaush](https://github.com/dkaraush/tinyasr)) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [Hy-MT2-1.8B GGUF](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) (Tencent Hunyuan) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [VietTiny-TTS](https://github.com/quzanh1130/VietTiny-TTS) (quzanh1130) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [WeSpeaker V2 CoreML](https://huggingface.co/FluidInference/speaker-diarization-coreml) (pyannote / WeSpeaker / Fluid Inference, modified CoreML conversion) | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) · [ONNX Runtime](https://github.com/microsoft/onnxruntime) · [QuickJS](https://github.com/quickjs-ng/quickjs) | [MIT](https://opensource.org/license/mit) |
| [Symphonia](https://github.com/pdeljanov/Symphonia) | [MPL-2.0](https://www.mozilla.org/en-US/MPL/2.0/) |

The speaker diarization model is bundled at `app/Resources/models/`; see `NOTICE.md` and `LICENSE` in that directory for full attribution and license scope. All inference runs on-device via CoreML.

Released under the [**MIT**](LICENSE) license.
