<p align="center">
  <img src="app/Resources/icon-256.png" width="120" alt="Bamboo Live Translation">
</p>

<h1 align="center">Bamboo Live Translation</h1>
<p align="center">
  <strong>Live translation right on your Mac — 100% offline, data never leaves your Mac</strong><br>
  Meetings · Videos · Lectures · Calls · Text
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

Bamboo Live Translation is a translation assistant that runs right on your Mac, helping you understand and work across languages in meetings, videos, lectures, calls, and text. It translates live as people speak and can read translations aloud. All audio, text, and history are processed and stored locally; once models are downloaded, the app runs fully offline and sends no data off your device.

## Features

- **Live translation**: follow the microphone, system audio, or audio files; translations appear while you speak.
- **38 languages**: automatic language detection for every sentence, even in multilingual conversations; natural voices for Vietnamese and English.
- **Text input**: translate or read aloud any text in seconds.
- **Refined results when you stop**: automatically reviews the whole session so translations, subtitles, and dubbed audio are more accurate and in sync.
- **Speaker separation**: distinguishes up to 2 speakers in a conversation, labels each sentence clearly, and lets you choose a separate voice for each speaker.
- **Natural speech playback**: plays continuously without cutting off the current sentence; speed adjustable from 0.25× to 3×.
- **Subtitles & audio export**: export SRT subtitles and dubbed audio that match the timing of the original recording, ready to share or archive.
- **History & appearance**: keeps every session for review; 3 themes (Light, Dark, Transparent); Vietnamese/English interface; download and manage models inside the app.
- **Private by design**: all audio, text, and history are processed on your Mac; internet is only needed to download models.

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

### 1. App MCP server

While the app is running, it serves `http://127.0.0.1:8765/mcp` (Streamable HTTP, localhost only). Enable or disable it in **Settings → MCP (agent integration) → Enable MCP server**; override the port with `BAMBOO_MCP_PORT`, force it off with `BAMBOO_MCP_DISABLE=1`. If the port is busy, the actual URL is written to `mcp-endpoint.json` in the data directory.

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

Other clients supporting `mcpServers` with URL: `{"mcpServers": {"bamboo": {"url": "http://127.0.0.1:8765/mcp"}}}`.

### 2. Engine MCP server (`bamboo-mcp`)

The Homebrew cask bundles `bamboo-mcp` (stdio, no running app required; shares models in the data directory). Client configuration:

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

From source: `make mcp` → `./target/release/bamboo-mcp`.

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
