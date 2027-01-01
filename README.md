<p align="center">
  <img src="app/Resources/icon-256.png" width="120" alt="Bamboo Live Translation">
</p>

<h1 align="center">Bamboo Live Translation</h1>
<p align="center">
  <strong>Dịch trực tiếp ngay trên máy Mac — 100% offline, dữ liệu không rời khỏi máy</strong><br>
  Họp · Video · Bài giảng · Cuộc gọi · Văn bản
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

Bamboo Live Translation là trợ lý phiên dịch ngay trên máy Mac, giúp bạn hiểu và làm việc bằng nhiều ngôn ngữ trong cuộc họp, video, bài giảng, cuộc gọi hay văn bản. Ứng dụng dịch trực tiếp theo thời gian thực và đọc bản dịch thành tiếng. Mọi âm thanh, văn bản và lịch sử được xử lý và lưu trên máy; sau khi tải model, ứng dụng chạy hoàn toàn offline và không gửi dữ liệu ra ngoài.

## Tính năng

- **Dịch trực tiếp**: theo dõi micro, âm thanh hệ thống hoặc tệp âm thanh; bản dịch xuất hiện ngay khi đang nói.
- **38 ngôn ngữ**: tự nhận biết ngôn ngữ theo từng câu, kể cả khi hội thoại trộn nhiều thứ tiếng; giọng đọc tự nhiên cho tiếng Việt và tiếng Anh.
- **Nhập văn bản**: dịch nhanh hoặc đọc to nội dung bất kỳ.
- **Hoàn thiện phiên khi dừng**: tự động rà soát toàn bộ nội dung để bản dịch, phụ đề và giọng đọc chính xác, đồng bộ hơn.
- **Tách người nói**: phân biệt tối đa 2 người trong hội thoại, hiển thị rõ trên từng câu và cho phép chọn giọng đọc riêng cho từng người.
- **Đọc thành tiếng tự nhiên**: phát liền mạch, không cắt ngang câu đang đọc; điều chỉnh tốc độ từ 0.25× đến 3×.
- **Xuất phụ đề và audio**: xuất phụ đề SRT cùng bản lồng tiếng khớp theo thời gian của audio gốc, sẵn sàng để chia sẻ hoặc lưu trữ.
- **Lịch sử & giao diện**: lưu từng phiên để xem lại; 3 giao diện Sáng, Tối, Trong suốt; song ngữ Việt/Anh; tải và quản lý model ngay trong ứng dụng.
- **Riêng tư tuyệt đối**: mọi âm thanh, văn bản và lịch sử được xử lý ngay trên máy; chỉ cần mạng khi tải model.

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

### 1. MCP server trong app

Khi app chạy, server mở tại `http://127.0.0.1:8765/mcp` (Streamable HTTP, chỉ localhost). Bật/tắt trong **Cài đặt → MCP (tích hợp agent) → Bật MCP server**; đổi cổng bằng `BAMBOO_MCP_PORT`, tắt hẳn bằng `BAMBOO_MCP_DISABLE=1`. Nếu cổng bận, URL thực được ghi vào `mcp-endpoint.json` trong thư mục dữ liệu.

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

Client khác hỗ trợ `mcpServers` với URL: `{"mcpServers": {"bamboo": {"url": "http://127.0.0.1:8765/mcp"}}}`.

### 2. MCP server engine (`bamboo-mcp`)

Cask Homebrew cài lệnh `bamboo-mcp` (stdio, không cần app đang mở; dùng chung model trong thư mục dữ liệu). Cấu hình client:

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

Chạy từ mã nguồn: `make mcp` → `./target/release/bamboo-mcp`.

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
