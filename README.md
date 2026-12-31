<p align="center">
  <img src="app/Resources/icon-256.png" width="120" alt="Bamboo Live Translation">
</p>

<h1 align="center">Bamboo Live Translation</h1>
<p align="center">
  <strong>Dịch trực tiếp on-device trên macOS</strong><br>
  TinyASR → Hy-MT2 → VietTiny-TTS · SwiftUI · Rust · Apple Liquid Glass
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14.2%2B-16375C?style=flat-square" alt="macOS 14.2+">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-8FCF42?style=flat-square" alt="Apple Silicon">
  <img src="https://img.shields.io/badge/Homebrew-cask-F0A020?style=flat-square" alt="Homebrew Cask">
  <img src="https://img.shields.io/badge/License-MIT-16375C?style=flat-square" alt="MIT">
</p>

![Giao diện Bamboo Live Translation](docs/screenshot.png)

## Giới thiệu

Bamboo Live Translation là ứng dụng dịch trực tiếp **100% on-device** cho Apple Silicon: nhận dạng giọng nói bằng **TinyASR**, dịch bằng **Hy-MT2** (llama.cpp Metal) và đọc thành tiếng bằng **VietTiny-TTS** / macOS `say`. Không cloud, không WebView, không gửi dữ liệu ra ngoài.

## Tính năng

- **Nghe & Dịch trong một khung** — bản dịch ở trên, câu gốc ở dưới, cả hai stream realtime; câu mới append xuống cuối và tự cuộn.
- **Nhiều nguồn nhập** — micro, âm thanh máy (toàn bộ hoặc từng ứng dụng), kéo thả tệp âm thanh (`wav/mp3/m4a/aac/flac/ogg/aiff`), hoặc gõ văn bản nguồn/đích.
- **Tự động nhận diện ngôn ngữ theo từng câu** — Silero VAD + TinyLID chia câu và chọn gói TinyASR phù hợp; trộn nhiều thứ tiếng trong cùng phiên/tệp.
- **38 ngôn ngữ Hy-MT2**, 38 gói TinyASR tải trong app; tiếng Việt/Anh đọc bằng VietTiny-TTS (24 giọng), ngôn ngữ khác dùng giọng macOS.
- **Giảm độ trễ** — dịch nháp song song lúc đang nghe, tái sử dụng khi chốt câu; TTS stream từng câu vào hàng đợi phát, không cắt ngang câu đang đọc.
- **Tốc độ đọc** 0.75×–2× áp dụng tức thì cho câu đang đọc và cả hàng đợi.
- **Lịch sử & xuất** — mỗi phiên nghe là một mục với một WAV gốc + một WAV lồng tiếng; xuất audio/SRT, hỗ trợ **Realtime** và **Sync SRT**.
- **3 giao diện** trong **Cài đặt → Giao diện**: Sáng, Tối, Trong suốt (cửa sổ kính thật, tự đồng bộ Sáng/Tối theo macOS).
- **Quản lý model trong app** — tải có tiến độ, resume, chọn GGUF hoặc thả `.gguf` vào `models/mt/`.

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

### Yêu cầu

- macOS 14.2+ trên Apple Silicon (đã test M1 Pro 16 GB, macOS 26.7)
- Model thiết yếu ~1.2 GB; RAM ~1.5–2 GB khi chạy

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
| `app/Bamboo/` | SwiftUI app: Liquid Glass, live UI, audio capture, playback queue, xuất tệp |
| `crates/bamboo-core/` | Engine thuần Rust: ASR, MT, TTS, audio, ngôn ngữ, model paths |
| `crates/bamboo-ffi/` | C ABI (`bamboo.h`) + state, pipeline, live session, preview, downloads |
| `crates/bamboo-cli/` | CLI phát triển: `models`, `asr`, `mt`, `tts`, `pipeline`, `live-sim`, `auto` |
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

Đặt `BAMBOO_DATA_DIR` để dùng thư mục dữ liệu khác khi test.

## Phím tắt & CLI

| Phím tắt | Thao tác |
|---|---|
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

## Model & giấy phép

| Thành phần | Giấy phép |
|---|---|
| TinyASR (Telegram / Dmytro Karaush) | Apache-2.0 |
| Hy-MT2-1.8B GGUF (Tencent Hunyuan) | Apache-2.0 |
| VietTiny-TTS (quzanh1130) | Apache-2.0 |
| llama.cpp · ONNX Runtime · QuickJS | MIT |
| Symphonia | MPL-2.0 |

Dự án phát hành theo giấy phép **MIT**.

## Giới hạn đã biết

- Filipino, Tây Tạng, Duy Ngô Nhĩ chưa có gói TinyASR → chỉ nhập văn bản; tiếng Anh nằm trong gói `en-es-it-pt`.
- Tự động ngôn ngữ nhận diện theo từng câu (dựa trên khoảng lặng VAD); đổi ngôn ngữ giữa chừng trong cùng một câu liền hơi có thể bị nhận nhầm.
- Âm thanh máy của Apple chỉ chọn được theo **ứng dụng**, không theo từng cửa sổ/tab.
- Xuất **Sync SRT** chỉ áp dụng cho phiên nghe trực tiếp; lượt nhập tệp/văn bản chỉ có kiểu Realtime.
- Bản phát hành ký ad-hoc, chưa notarize; quyền micro có thể bị hỏi lại sau mỗi lần build lại.
