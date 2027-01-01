<p align="center">
  <img src="app/Resources/icon-256.png" width="120" alt="Bamboo Live Translation">
</p>

<h1 align="center">Bamboo Live Translation</h1>
<p align="center">
  <strong>Dịch trực tiếp on-device trên macOS — 100% offline, dữ liệu không rời khỏi máy</strong><br>
  TinyASR → Hy-MT2 → VietTiny-TTS · SwiftUI · Rust · Apple Liquid Glass
</p>

<p align="center">
  <a href="README.en.md">English</a> · <a href="README.md"><b>Tiếng Việt</b></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.2%2B-16375C?style=flat-square" alt="macOS 14.2+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-8FCF42?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Homebrew-cask-F0A020?style=flat-square" alt="Homebrew Cask">
  <img src="https://img.shields.io/badge/100%25%20Offline-Kh%C3%B4ng%20g%E1%BB%ADi%20d%E1%BB%AF%20li%E1%BB%87u%20ra%20ngo%C3%A0i-0E7A5F?style=flat-square" alt="100% offline">
  <img src="https://img.shields.io/badge/License-MIT-16375C?style=flat-square" alt="MIT">
</p>

![Giao diện Bamboo Live Translation](docs/screenshot.png)

## Giới thiệu

Bamboo Live Translation là ứng dụng dịch trực tiếp **on-device** cho macOS Apple Silicon: nhận dạng giọng nói bằng **TinyASR**, dịch bằng **Hy-MT2** (llama.cpp Metal) và đọc thành tiếng bằng **VietTiny-TTS** / macOS `say`. Toàn bộ âm thanh, văn bản và lịch sử được xử lý và lưu trên máy; sau khi tải model, ứng dụng chạy hoàn toàn offline.

## Tính năng

- **Dịch trực tiếp** từ micro, âm thanh hệ thống hoặc tệp âm thanh; bản dịch nháp hiển thị ngay khi đang nói.
- **38 ngôn ngữ**, tự nhận diện ngôn ngữ theo từng câu; giọng đọc tự nhiên cho tiếng Việt và tiếng Anh.
- **Nhập văn bản** để dịch hoặc đọc thành tiếng.
- **Hoàn thiện phiên khi dừng**: nhận dạng và dịch lại toàn bộ audio theo ngữ cảnh, chia lại câu, cập nhật lịch sử, phụ đề và audio lồng tiếng; mỗi câu có mốc thời gian dạng SRT.
- **Tách người nói on-device** (CoreML, tối đa 2 người): gắn nhãn khi nghe trực tiếp và tinh chỉnh khi hoàn thiện phiên; hiển thị badge trong giao diện/lịch sử, thêm tiền tố vào SRT và cho phép chọn giọng riêng từng người trong mục **Đọc thành tiếng**.
- **Đọc thành tiếng liền mạch** theo hàng đợi, không cắt câu đang đọc; tốc độ 0.25×–3×, snap theo bước 0.25×.
- **Xuất audio & SRT**: SRT theo mốc thời gian audio gốc (realtime hoặc Sync SRT); TTS của phiên đã hoàn thiện khớp timeline gốc, tự tăng tốc giữ cao độ (tối đa 3×) khi câu dịch dài hơn khoảng thời gian gốc.
- **Lịch sử theo phiên**, 3 giao diện (Sáng, Tối, Trong suốt), giao diện Việt/Anh và trình quản lý model trong app.
- **Riêng tư 100%**: không gửi âm thanh, văn bản hay dữ liệu ra ngoài; chỉ cần mạng khi tải model.

## Cài đặt

### Homebrew (khuyến nghị)

```bash
brew tap hnhonnguyen/bamboo
brew trust hnhonnguyen/bamboo
brew install --cask bamboo-live-translation
```

Cập nhật / gỡ cài đặt:

```bash
brew upgrade --cask bamboo-live-translation
brew uninstall --cask bamboo-live-translation
```

> DMG được phát hành tại tap `hnhonnguyen/homebrew-bamboo`. Homebrew yêu cầu `brew trust` với tap bên thứ ba. Cask cài app vào `/Applications` và tạo lệnh `bamboo-mcp` trong `$(brew --prefix)/bin`; khi chạy, app cũng mở MCP server HTTP trên localhost (xem [MCP](#mcp)).

### Mở lần đầu (Gatekeeper)

Bản phát hành được ký **ad-hoc** (chưa notarize bằng Apple Developer ID), nên macOS có thể chặn lần mở đầu tiên:

1. **System Settings (khuyến nghị)**: mở app một lần để hiện cảnh báo → **System Settings → Privacy & Security → Open Anyway** (macOS 14: chuột phải app → **Open**).
2. **Terminal** (chỉ với bản tải từ tap chính thức):
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Bamboo Live Translation.app"
   open "/Applications/Bamboo Live Translation.app"
   ```

Sau khi mở, cấp quyền **Microphone** và **System Audio Recording** trong **System Settings → Privacy & Security** khi được yêu cầu.

### Yêu cầu hệ thống

| Hạng mục | Yêu cầu / dung lượng |
|---|---|
| Hệ điều hành | macOS 14.2+ trên Apple Silicon (M1 trở lên) |
| Dung lượng | ~38 MB DMG · ~91 MB sau cài đặt (gồm model tách người nói ~7,6 MB và `bamboo-mcp` ~31 MB); model thiết yếu ~1.2 GB (Hy-MT2 1.8B Q4, TinyASR vi/en, Silero VAD, TinyPar, TinyLID, VietTiny-TTS 24 giọng); tổng ~1.3 GB |
| Gói TinyASR thêm | ~30–40 MB mỗi gói (~45–50 MB sau giải nén) |
| RAM | ~1.5–2 GB khi dịch/đọc trực tiếp · ~0.4 GB khi nhàn rỗi · khuyến nghị 8 GB+ |
| Kết nối mạng | Chỉ khi tải model; sau đó chạy hoàn toàn offline |

## Build từ nguồn

Yêu cầu: Command Line Tools (`swiftc`, `clang`; không cần Xcode), Rust stable, `cmake`, `curl`.

```bash
make models     # tuỳ chọn: tải sẵn model thiết yếu
make app        # build release → build/Bamboo Live Translation.app
make run        # build + mở app
make dmg        # đóng gói build/Bamboo Live Translation.dmg
make test       # unit test lõi Rust
```

App bundle được link tĩnh (`libbamboo_ffi.a`) và không phụ thuộc thư mục `target/`.

## Kiến trúc

![Kiến trúc Bamboo Live Translation](docs/architecture.png)

| Thành phần | Vai trò |
|---|---|
| `app/Bamboo/` | SwiftUI app: Liquid Glass, live UI, audio capture, playback queue, xuất tệp, tách người nói CoreML (`SpeakerDiarizer.swift`) |
| `crates/bamboo-core/` | Engine thuần Rust: ASR, MT, TTS, audio, ngôn ngữ, model paths |
| `crates/bamboo-ffi/` | C ABI (`bamboo.h`) + state, pipeline, live session, preview, downloads |
| `crates/bamboo-cli/` | CLI phát triển: `models`, `asr`, `mt`, `tts`, `pipeline`, `live-sim`, `auto` |
| `crates/bamboo-mcp/` | MCP stdio server (`bamboo-mcp`): công cụ on-device cho agent |
| `vendor/tinyasr/`, `vendor/viettiny/` | TinyASR và VietTiny-TTS (Apache-2.0, Rust port) |
| `scripts/` | Build app/DMG, tải model, tạo icon, phát hành Homebrew |

## Dữ liệu

Thư mục mặc định: `~/Library/Application Support/com.bamboo.livetranslation/` (đổi bằng `BAMBOO_DATA_DIR`).

| Đường dẫn | Nội dung |
|---|---|
| `settings.json` | Ngôn ngữ, giọng đọc, giao diện, beam, temperature… |
| `history.json` | 300 lượt gần nhất |
| `audio/<job-id>.wav` | TTS 24 kHz cho lượt tệp/văn bản |
| `audio/session-<id>-{src,tts}.wav` | Bản ghi gốc (16 kHz) / TTS gộp (24 kHz) của phiên nghe |
| `models/` | Hy-MT2 GGUF, gói TinyASR + VAD/TinyPar/TinyLID, VietTiny-TTS |
| `logs/latency.log` | Log chẩn đoán latency (audio vào → ASR → MT → TTS → phát), xoay vòng 5 MB |

## Phím tắt & CLI

| Phím tắt | Thao tác |
|---|---|
| `⌘⇧N` | Tạo phiên mới |
| `⌘⇧M` | Bắt đầu / dừng phiên nghe |
| `⌘O` | Chọn tệp âm thanh |
| `⌘⇧H` | Hiện / ẩn Lịch sử |
| `⌘⇧B` | Mở Models |
| `⌘,` | Mở Cài đặt |

```bash
cargo build --release -p bamboo-cli
./target/release/bamboo-cli mt --to vi "Hello, how are you?"
./target/release/bamboo-cli pipeline out.wav --src vi --tgt en --voice truc_ly --out-dir out/
```

## MCP

Bamboo cung cấp hai MCP server: server trong app để điều khiển UI/phiên live và server engine stdio để xử lý tệp/văn bản.

### 1. MCP server trong app (UI & phiên live)

Khi app chạy, server mở tại `http://127.0.0.1:8765/mcp` (Streamable HTTP, chỉ localhost).

- **Bật/tắt**: **Cài đặt → MCP (tích hợp agent) → Bật MCP server** (`mcp_enabled` trong `settings.json`, mặc định bật). `BAMBOO_MCP_PORT` đổi cổng; `BAMBOO_MCP_DISABLE=1` ép tắt. Nếu cổng bận, app tự thử cổng kế tiếp và ghi URL thực vào `mcp-endpoint.json` trong thư mục dữ liệu (log `mcp.ready` trong `latency.log`).
- **Bảo mật**: chỉ bind `127.0.0.1`, kiểm tra `Origin` localhost, không mở cổng ra ngoài; app tắt thì server tắt theo.
- **Tool (18)**:

```
bamboo_status          bamboo_sources         bamboo_set_source     bamboo_start
bamboo_stop            bamboo_new_session     bamboo_events         bamboo_wait_job
bamboo_settings        bamboo_update_settings bamboo_history        bamboo_job
bamboo_submit_file     bamboo_submit_text     bamboo_stop_playback
bamboo_delete_job      bamboo_delete_session  bamboo_clear_history
```

- **Quy trình live**: `bamboo_start` (hoặc `bamboo_set_source` trước) trả `events_seq`; gọi `bamboo_events` với `after_seq` + `timeout_ms` để nhận `live-state`, `live-update`, `live-preview`, `job-update`, `session-finalize`, `toast`…; `bamboo_stop` dừng và finalize toàn phiên. `bamboo_submit_file` / `bamboo_submit_text` trả `job_id`, theo dõi bằng `bamboo_events` hoặc `bamboo_wait_job`.
- `bamboo_status` trả trạng thái app/live, settings, `languages`, `viettiny_voices` và `say_voices`.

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

Với client hỗ trợ `mcpServers` bằng URL: `{"mcpServers": {"bamboo": {"url": "http://127.0.0.1:8765/mcp"}}}`. Điều khiển UI/live cần client hỗ trợ Streamable HTTP.

### 2. MCP server engine (stdio)

Cask Homebrew cài lệnh `bamboo-mcp` (`$(brew --prefix)/bin/bamboo-mcp`): MCP stdio server (JSON-RPC qua stdin/stdout), chạy độc lập không cần app, dùng chung model trong `BAMBOO_DATA_DIR` hoặc `…/models`. Phù hợp với client chỉ hỗ trợ stdio và tác vụ tệp/văn bản.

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

| Tool | Tham số | Chức năng |
|---|---|---|
| `bamboo_status` | — | Kiểm tra model đã tải, 38 mã ngôn ngữ, giọng VietTiny và giọng `say` |
| `bamboo_transcribe` | `path`, `language?` (`"auto"`) | Nhận dạng tệp audio (WAV/MP3/M4A/FLAC/MP4…) bằng TinyASR; trả `transcript` + `segments` kèm mốc ms |
| `bamboo_translate` | `text`, `target_lang`, `temperature?`, `max_tokens?` | Dịch sang 38 ngôn ngữ bằng Hy-MT2; văn bản dài tự chia đoạn |
| `bamboo_synthesize` | `text`, `out_path`, `language?` (`"vi"`), `voice?` (`"hai_dang"`) | Tạo WAV bằng VietTiny-TTS (vi/en) hoặc giọng `say` của macOS |
| `bamboo_pipeline` | `path`, `out_path`, `target_lang`, `source_lang?` (`"auto"`), `voice?`, `temperature?`, `max_tokens?` | Trọn quy trình tệp: audio → transcript → dịch → WAV lồng tiếng |

Chạy từ mã nguồn: `make mcp` → `./target/release/bamboo-mcp`. Kết quả mỗi tool là JSON trong `content[0].text`; lỗi thực thi trả `isError: true`; model được nạp một lần và tái sử dụng trong tiến trình MCP. MCP không vượt quyền **Microphone** / **System Audio Recording** của macOS và không mở cổng mạng ngoài localhost.

## Mô hình & giấy phép

| Thành phần | Giấy phép |
|---|---|
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) ([Telegram](https://telegram.org) / [Dmytro Karaush](https://github.com/dkaraush/tinyasr)) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [Hy-MT2-1.8B GGUF](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) (Tencent Hunyuan) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [VietTiny-TTS](https://github.com/quzanh1130/VietTiny-TTS) (quzanh1130) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [WeSpeaker V2 CoreML](https://huggingface.co/FluidInference/speaker-diarization-coreml) (pyannote / WeSpeaker / Fluid Inference, bản chuyển đổi CoreML đã chỉnh sửa) | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) · [ONNX Runtime](https://github.com/microsoft/onnxruntime) · [QuickJS](https://github.com/quickjs-ng/quickjs) | [MIT](https://opensource.org/license/mit) |
| [Symphonia](https://github.com/pdeljanov/Symphonia) | [MPL-2.0](https://www.mozilla.org/en-US/MPL/2.0/) |

Model tách người nói được đóng gói tại `app/Resources/models/`; xem `NOTICE.md` và `LICENSE` trong thư mục này để biết đầy đủ ghi công và phạm vi giấy phép. Mọi suy luận chạy on-device bằng CoreML.

Dự án phát hành theo giấy phép [**MIT**](LICENSE).
