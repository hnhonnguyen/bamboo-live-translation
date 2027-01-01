<p align="center">
  <img src="app/Resources/icon-256.png" width="120" alt="Bamboo Live Translation">
</p>

<h1 align="center">Bamboo Live Translation</h1>
<p align="center">
  <strong>Dịch trực tiếp on-device trên macOS — 100% offline, không truyền dữ liệu ra ngoài</strong><br>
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

Bamboo Live Translation là ứng dụng dịch trực tiếp **100% on-device** cho Apple Silicon: nhận dạng giọng nói bằng **TinyASR**, dịch bằng **Hy-MT2** (llama.cpp Metal) và đọc thành tiếng bằng **VietTiny-TTS** / macOS `say`. **Toàn bộ âm thanh, văn bản và lịch sử được xử lý và lưu ngay trên máy — không truyền dữ liệu ra ngoài, không cloud, không WebView.** Sau khi tải model, app **chạy hoàn toàn offline**, không cần kết nối mạng.

## Tính năng

- **Dịch trực tiếp** từ micro, âm thanh máy hoặc tệp âm thanh.
- **Nhập văn bản** để dịch hoặc đọc thành tiếng trực tiếp.
- **38 ngôn ngữ** với giọng đọc tự nhiên cho tiếng Việt và tiếng Anh.
- **Tự động nhận diện ngôn ngữ** theo từng câu — thoải mái trộn nhiều thứ tiếng trong một cuộc hội thoại.
- **Bản dịch hiện ngay khi đang nói**, không phải chờ nói xong.
- **Hoàn thiện toàn phiên khi dừng** — app tự động chạy finalize trên toàn bộ audio đã ghi, nhận dạng và dịch lại trọn ngữ cảnh, **chia lại câu** theo nội dung cuối rồi cập nhật lịch sử, audio lồng tiếng và phụ đề; mỗi câu trên giao diện hiển thị mốc thời gian dạng SRT.
- **Tách người nói trong hội thoại** — model CoreML chạy on-device tách tối đa 2 người nói (Người nói 1/2) ngay khi từng câu chốt trong lúc nghe trực tiếp và chốt lại khi hoàn thiện phiên; hiển thị badge màu cạnh mốc thời gian và trong lịch sử, thêm tiền tố người nói vào SRT; người dùng bật/tắt và chọn giọng đọc riêng cho từng người ngay trong khung Đọc thành tiếng.
- **Đọc thành tiếng liền mạch** theo hàng đợi, không cắt ngang câu đang đọc; thanh trượt tốc độ 0.25×–3× với các mốc snap 0.25×.
- **Lịch sử theo phiên** — xem lại toàn bộ hội thoại và nghe lại bản lồng tiếng.
- **Xuất audio và phụ đề SRT** — phụ đề SRT luôn dùng mốc thời gian của audio gốc; hỗ trợ cả bản realtime lẫn bản khớp mốc thời gian gốc (Sync SRT); TTS của phiên đã finalize cũng được xuất khớp mốc audio gốc; câu dịch dài hơn khoảng thời gian gốc sẽ được tăng tốc giữ cao độ (tối đa 3×) để không lệch mốc.
- **3 giao diện**: Sáng, Tối và Trong suốt.
- **Giao diện song ngữ** — chuyển Tiếng Việt / English trong Cài đặt.
- **Quản lý model ngay trong app** — tải, cập nhật và chọn model dễ dàng.
- **100% offline & riêng tư** — không gửi âm thanh, văn bản hay bất kỳ dữ liệu nào ra ngoài; sau khi tải model, mọi tính năng chạy hoàn toàn không cần mạng.

## Cài đặt

### Homebrew (khuyến nghị)

```bash
brew tap hnhonnguyen/bamboo
brew trust hnhonnguyen/bamboo
brew install --cask bamboo-live-translation
```

Cập nhật / gỡ:

```bash
brew upgrade --cask bamboo-live-translation
brew uninstall --cask bamboo-live-translation
```

> Bản phát hành DMG nằm ở repo tap công khai `hnhonnguyen/homebrew-bamboo`. Homebrew mới yêu cầu `brew trust` với tap bên thứ ba.

### Lần đầu mở app (Gatekeeper)

Bản phát hành được ký **ad-hoc** (chưa notarize bằng Apple Developer ID), nên macOS có thể chặn lần mở đầu tiên. Chọn một trong hai cách:

1. **System Settings (khuyến nghị)** — mở app một lần để hiện cảnh báo → **System Settings → Privacy & Security → Open Anyway** → nhập mật khẩu/Touch ID → **Open**. Với macOS 14: chuột phải app → **Open**.
2. **Terminal** — chỉ dùng với bản tải từ tap chính thức:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Bamboo Live Translation.app"
   open "/Applications/Bamboo Live Translation.app"
   ```

Sau khi mở, app sẽ xin quyền **Microphone** (khi bấm *Nói vào mic*) và **System Audio Recording** (khi nghe âm thanh máy) trong **System Settings → Privacy & Security**.

### Yêu cầu & tài nguyên

| Hạng mục | Yêu cầu / dung lượng |
|---|---|
| Hệ điều hành | macOS 14.2+ trên Apple Silicon (đã test M1 Pro 16 GB, macOS 26.7) |
| Ứng dụng | ~25 MB DMG tải về · ~60 MB sau khi cài đặt (kèm model tách người nói ~7,6 MB) |
| Model thiết yếu | ~1.2 GB tải về (Hy-MT2 1.8B Q4, TinyASR vi + en, Silero VAD, TinyPar, TinyLID, VietTiny-TTS 24 giọng) |
| **Tổng dung lượng đĩa** | **~1.3 GB** (ứng dụng ~60 MB + model thiết yếu ~1.2 GB) |
| Gói ngôn ngữ TinyASR thêm | ~30–40 MB mỗi gói (~45–50 MB sau giải nén) |
| RAM | ~1.5–2 GB khi dịch/đọc trực tiếp, ~0.4 GB khi nhàn rỗi; khuyến nghị 8 GB trở lên (thoải mái với 16 GB) |
| CPU / GPU | Apple Silicon (M1 trở lên) · Metal |
| Kết nối mạng | Chỉ cần khi tải model; sau đó **chạy hoàn toàn offline**, không truyền dữ liệu ra ngoài |

## Build từ nguồn

Yêu cầu: Command Line Tools (`swiftc`, `clang` — không cần Xcode), Rust stable, `cmake`, `curl`.

```bash
make models     # tuỳ chọn: tải sẵn model thiết yếu
make app        # build release → build/Bamboo Live Translation.app
make run        # build + mở app
make dmg        # đóng gói build/Bamboo Live Translation.dmg
make test       # unit test lõi Rust
```

App bundle được link **tĩnh** (`libbamboo_ffi.a`), không phụ thuộc thư mục `target/`.

## Kiến trúc

![Kiến trúc Bamboo Live Translation](docs/architecture.png)

| Thành phần | Vai trò |
|---|---|
| `app/Bamboo/` | SwiftUI app: Liquid Glass, live UI, audio capture, playback queue, xuất tệp, tách người nói CoreML (`SpeakerDiarizer.swift`) |
| `crates/bamboo-core/` | Engine thuần Rust: ASR, MT, TTS, audio, ngôn ngữ, model paths |
| `crates/bamboo-ffi/` | C ABI (`bamboo.h`) + state, pipeline, live session, preview, downloads |
| `crates/bamboo-cli/` | CLI phát triển: `models`, `asr`, `mt`, `tts`, `pipeline`, `live-sim`, `auto`, `app` (bridge UI cho agent) |
| `vendor/tinyasr/`, `vendor/viettiny/` | TinyASR và VietTiny-TTS (Apache-2.0, port Rust) |
| `scripts/` | Build app/DMG, fetch models, tạo icon, release Homebrew |

## Dữ liệu

| Đường dẫn | Nội dung |
|---|---|
| `~/Library/Application Support/com.bamboo.livetranslation/settings.json` | Ngôn ngữ, giọng, giao diện, beam, temperature… |
| `…/history.json` | 300 lượt gần nhất |
| `…/audio/<job-id>.wav` | TTS 24 kHz cho lượt tệp/văn bản |
| `…/audio/session-<id>-src.wav` | Bản ghi gốc phiên nghe (16 kHz) |
| `…/audio/session-<id>-tts.wav` | TTS gộp cả phiên nghe (24 kHz) |
| `…/models/` | Hy-MT2 GGUF, gói TinyASR + VAD/TinyPar/TinyLID, VietTiny-TTS |
| `…/logs/latency.log` | Log chẩn đoán latency (audio vào → nhận dạng → dịch → TTS → phát), tự xoay vòng 5 MB |
| `…/bridge.sock` | Unix socket JSON-lines điều khiển app đang chạy cho agent (chỉ user hiện tại) |

Đặt `BAMBOO_DATA_DIR` để dùng thư mục dữ liệu khác khi test.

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

### Cầu nối UI cho agent (`bridge.sock`)

App tự mở một Unix socket chỉ dành cho user hiện tại tại `…/bridge.sock` (đổi bằng `BAMBOO_BRIDGE_SOCKET`, tắt bằng `BAMBOO_BRIDGE_DISABLE=1`). Giao thức **JSON Lines**: gửi `{"id":1,"cmd":"..."}` → nhận `{"id":1,"ok":true,"data":...}`; lệnh `subscribe` chuyển kết nối sang NDJSON sự kiện (`snapshot`, rồi `live-state`, `live-update`, `live-preview`, `job-update`, `job-remove`, `session-finalize`, `settings`, `toast`...). Cầu nối thao tác trực tiếp trên app đang chạy (cập nhật UI, phiên live, Lịch sử), không mở cổng mạng.

Lệnh: `ping`, `status`, `sources`, `set_source`, `start`, `stop`, `new_session`, `settings`, `update_settings`, `history`, `job`, `submit_file`, `submit_text`, `stop_playback`, `delete_job`, `delete_session`, `clear_history`, `subscribe` / `unsubscribe`.

```bash
cargo build --release -p bamboo-cli
./target/release/bamboo-cli app status
./target/release/bamboo-cli app set-source system          # hoặc mic, app:<tên app>, bundle id
./target/release/bamboo-cli app update-settings --patch '{"source_lang":"en","target_lang":"vi"}'
./target/release/bamboo-cli app start                     # hoặc --source system
./target/release/bamboo-cli app watch --events live-state,live-update,live-preview,job-update,session-finalize
./target/release/bamboo-cli app stop
./target/release/bamboo-cli app submit-file /duong/dan/audio.wav
./target/release/bamboo-cli app history --limit 10
```

Có thể gửi JSON trực tiếp vào socket, hoặc dùng `--socket` (đặt trước `app`) / `BAMBOO_BRIDGE_SOCKET`. Quyền Microphone và System Audio Recording vẫn do macOS cấp cho app; cầu nối không vượt quyền đó.

## Model & giấy phép

| Thành phần | Giấy phép |
|---|---|
| [TinyASR](https://huggingface.co/TelegramMessenger/TinyASR) ([Telegram](https://telegram.org) / [Dmytro Karaush](https://github.com/dkaraush/tinyasr)) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [Hy-MT2-1.8B GGUF](https://huggingface.co/tencent/Hy-MT2-1.8B-GGUF) (Tencent Hunyuan) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [VietTiny-TTS](https://github.com/quzanh1130/VietTiny-TTS) (quzanh1130) | [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0) |
| [WeSpeaker V2 CoreML](https://huggingface.co/FluidInference/speaker-diarization-coreml) (pyannote / WeSpeaker / Fluid Inference, bản chuyển đổi CoreML đã chỉnh sửa) | [CC-BY-4.0](https://creativecommons.org/licenses/by/4.0/) |
| [llama.cpp](https://github.com/ggml-org/llama.cpp) · [ONNX Runtime](https://github.com/microsoft/onnxruntime) · [QuickJS](https://github.com/quickjs-ng/quickjs) | [MIT](https://opensource.org/license/mit) |
| [Symphonia](https://github.com/pdeljanov/Symphonia) | [MPL-2.0](https://www.mozilla.org/en-US/MPL/2.0/) |

Model tách người nói được đóng gói trong app tại `app/Resources/models/`; xem `NOTICE.md` và `LICENSE` kèm theo để biết đầy đủ ghi công và phạm vi giấy phép. Mọi suy luận đều chạy on-device bằng CoreML.

Dự án phát hành theo giấy phép [**MIT**](https://opensource.org/license/mit).
