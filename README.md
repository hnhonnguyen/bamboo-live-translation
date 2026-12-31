# Bamboo Live Translation

Dịch trực tiếp on-device trên macOS: **TinyASR** (Telegram) → **Hy-MT2** (Tencent, chạy bằng llama.cpp Metal) → **VietTiny-TTS**.
App **SwiftUI** native, lõi **Rust**, một binary duy nhất — không WebView, không cloud, không gửi dữ liệu ra ngoài.

```
┌─────────────────────────── Bamboo Live Translation.app (SwiftUI) ───────────────────────────┐
│  TopBar · 3 thẻ pipeline (STT → Dịch → Đọc) · Lịch sử · Models · Cài đặt · Toasts            │
│  AVAudioEngine (mic → 16 kHz)        AVAudioPlayer (nghe lại WAV 24 kHz)                     │
└───────────────────────────────▲───────────────────────────────┬──────────────────────────────┘
                   JSON events  │                               │  C ABI (bamboo.h)
┌───────────────────────────────┴───────────────────────────────▼──────────────────────────────┐
│ crates/bamboo-ffi  (libbamboo_ffi.a, link tĩnh)                                               │
│  state (settings/history/jobs) · pipeline (threads) · live session · downloads (curl)       │
└───────┬───────────────────────────────┬────────────────────────────────┬─────────────────────┘
        ▼                               ▼                                ▼
  TinyASR (vendor, Rust)         Hy-MT2 GGUF (llama-cpp-2, Metal)   VietTiny-TTS (ONNX + QuickJS)
  streaming + VAD + EOU          streaming token                    streaming chunk 24 kHz
```

## Tính năng

- **Một pipeline 3 bước, nhập được ở bất kỳ bước nào** — mỗi lượt đều có đủ 3 đầu ra (bản phiên âm / bản dịch / âm thanh) và được lưu vào Lịch sử kèm WAV:
  1. **Nghe trực tiếp từ máy** — chọn nguồn ở thẻ 1: **Micro** hoặc **Âm thanh máy** (cuộc họp Zoom/Meet/Teams, YouTube, video…). Với âm thanh máy có thể nghe **toàn bộ âm thanh hệ thống (trừ Bamboo)** hoặc **chỉ một ứng dụng đang phát** (Chrome, Edge, Zoom…). Chữ hiện realtime, câu tự chốt theo VAD + end-of-turn của TinyASR, tự động dịch và đọc thành tiếng.
  2. **Tệp âm thanh** — chọn hoặc kéo thả `wav / mp3 / m4a / aac / flac / ogg / aiff` vào cửa sổ.
  3. **Văn bản nguồn (bước 2)** — bỏ qua STT, dùng nguyên văn làm bản gốc rồi dịch + đọc.
  4. **Văn bản đích (bước 3)** — chỉ chạy TTS, đọc thẳng văn bản người dùng gõ.
- **38 ngôn ngữ** của Hy-MT2. Tiếng Việt / tiếng Anh đọc bằng **VietTiny-TTS** (24 giọng ba miền, stream từng khúc); ngôn ngữ đích khác dùng giọng hệ thống macOS (`say`) nếu máy đã cài giọng đó, nếu không bản dịch vẫn hiển thị đầy đủ.
- **38 gói nhận dạng TinyASR** tải ngay trong app (bản cài sẵn: `vi` và `en-es-it-pt`), kèm Silero VAD, TinyPar (chia đoạn) và TinyLID.
- **Phân biệt người nói — mỗi người một giọng đọc**: trong phiên nghe trực tiếp (mic / âm thanh máy), mỗi câu nói được trích **speaker embedding** bằng **3D-Speaker CAM++ ONNX** (28 MB, chạy CPU on-device) rồi phân cụm online theo cosine (ngưỡng 0.65, tối đa 8 người/phiên). Câu của từng người được gắn nhãn màu **Người 1 / Người 2…** trong khung Nghe & Dịch, Lịch sử và toàn bộ bản ghi phiên. Mỗi speaker được gán **một giọng đọc riêng**: người đầu tiên dùng giọng bạn chọn, những người tiếp theo lấy các giọng khác trong cùng backend (VietTiny 24 giọng cho vi/en; với ngôn ngữ đích dùng macOS `say` thì lấy các giọng `say` khác nhau có trên máy). Người nói có thể đổi ngôn ngữ giữa các câu (kết hợp với chế độ NGUỒN **Tự động**) mà vẫn giữ đúng nhãn người và giọng đọc. Nếu chưa tải model phân biệt người nói (`asr-spk` trong **Models**), app tự bỏ qua bước này và đọc một giọng như cũ.
- **Ngôn ngữ nguồn “Tự động” — nhận diện theo từng câu, trộn được nhiều thứ tiếng**: chọn **Tự động** ở bộ chọn **NGUỒN**. Với mic / âm thanh máy, Silero VAD cắt luồng thành từng câu, TinyLID chọn ngôn ngữ cho từng câu (giới hạn trong các gói TinyASR đã tải) rồi TinyASR phiên âm đúng gói/ngôn ngữ đó — nên một hội thoại có thể chuyển qua lại Việt → Anh → Tây Ban Nha… giữa các câu; chữ đang nói hiện kèm nhãn ngôn ngữ nhận diện được, mỗi câu đã chốt có nhãn ngôn ngữ riêng. Với tệp âm thanh, app cũng tự cắt câu bằng VAD, nhận diện ngôn ngữ từng câu và phiên âm trộn nhiều ngôn ngữ trong cùng một tệp. Cần tải TinyLID (đã có trong gói thiết yếu) và ít nhất một gói TinyASR hỗ trợ ngôn ngữ dịch.
- **Hai khung, không đánh số**: **Nghe & Dịch** (một khung duy nhất cho nhận dạng + dịch) và **Đọc thành tiếng**. Trong khung Nghe & Dịch, mỗi câu là một cặp dòng: **bản dịch ở trên**, **câu gốc ở dưới** (mờ hơn, có số thứ tự); câu mới **luôn được append xuống cuối** và danh sách tự cuộn theo. Câu đang nói hiện thành dòng “ĐANG NGHE…” ở đáy với bản gốc stream dần; khi TinyASR chốt câu, bản dịch stream ra ở dòng trên và câu gốc nằm ngay dưới — cả hai cùng stream.
- **Dịch đồng thời lúc đang nghe (giảm latency)**: trong khi người nói còn đang nói, bản gốc stream dần ở dòng “ĐANG NGHE…” và **bản dịch nháp được dịch song song, hiện ngay phía trên bản gốc** (ô này bố cục giống từng câu: bản dịch trên, câu gốc dưới). Khi TinyASR chốt câu, nếu bản dịch nháp khớp câu chốt (so khớp đã chuẩn hoá dấu câu/hoa thường) app **tái sử dụng luôn**, không phải dịch lại — nên chỉ còn chờ TTS. Nếu lệch, app dịch lại toàn câu như bình thường. Kết thúc câu bằng Silero VAD (~450 ms im lặng) cho cả chế độ chọn tay lẫn Tự động; Hy-MT2 và VietTiny-TTS được **nạp sẵn trong nền khi mở app** để câu đầu không phải chờ nạp model.
- **Đọc thành tiếng có hàng đợi (queue)**: khi dịch xong từng câu, giọng đọc được **xếp hàng và đọc lần lượt đến hết câu** — câu mới không bao giờ cắt ngang câu đang đọc; câu đọc nhanh hơn phát thì chờ trong hàng đợi (khung nghe hiển thị “Hàng đợi: còn N câu sẽ đọc tiếp”). Với phiên nghe, **từng câu được tổng hợp xong là ghi ngay vào WAV phiên và đưa vào hàng đợi phát** (câu 1 phát trong khi câu 2 đang được tổng hợp), không đợi cả đoạn dịch xong mới phát. **Tốc độ đọc** điều chỉnh ngay lúc đang phát (0.75× · 1× · 1.25× · 1.5× · 2×), áp dụng tức thì cho câu đang đọc và cả hàng đợi.
- **Mỗi phiên nghe = 1 mục lịch sử, 1 tệp âm thanh**: các câu TinyASR chốt trong cùng một lần bấm *Nói vào mic / Bắt đầu nghe → Dừng* được gom vào **một session duy nhất** — trong Lịch sử là một thẻ chứa **toàn bộ bản phiên âm, mỗi câu một dòng** (kèm dòng “Đang nghe…” khi đang chạy); khung Đọc thành tiếng hiển thị **một player duy nhất cho cả phiên** (một tệp audio lồng tiếng gồm các câu nối liền, khoảng lặng 120 ms). Lượt nhập tệp hoặc gõ văn bản vẫn là từng mục riêng.
- **Pane Lịch sử mặc định ẩn** — bấm nút **Lịch sử** trên thanh trên (hoặc ⌘⇧H) để mở/đóng; bảng 3 bước tự giãn rộng khi không có Lịch sử.
- **Xuất đầy đủ** (nút **Xuất** ở thanh thông tin mục/phiên):
  - **Audio gốc** — lượt nhập tệp: chép nguyên tệp gốc bạn đã chọn (giữ định dạng); phiên nghe trực tiếp (mic / âm thanh máy): bản ghi 16 kHz mono `audio/session-<id>-src.wav` đúng bằng âm thanh TinyASR đã nghe (xuất được sau khi dừng phiên).
  - **Audio lồng tiếng** — WAV 24 kHz: mỗi lượt tệp/văn bản là 1 tệp riêng; mỗi phiên nghe là **1 tệp duy nhất** `audio/session-<id>-tts.wav` gồm mọi câu đã đọc. Với phiên nghe, popover Xuất có thêm lựa chọn **kiểu xuất bản dịch**: **Realtime** (giữ file đang phát: các câu nối tiếp nhau) hoặc **Sync SRT** (đặt từng câu lồng tiếng vào đúng mốc thời gian của câu gốc, đệm im lặng — khớp video / SRT gốc; nếu câu trước còn dài hơn mốc câu sau thì câu sau bắt đầu ngay sau câu trước, cách 60 ms).
  - **SRT audio gốc** — phụ đề bản phiên âm theo mốc thời gian của audio gốc (file: từng đoạn ASR của TinyASR; phiên nghe: mốc thời gian từ của từng câu đã chốt).
  - **SRT audio lồng tiếng** — phụ đề bản dịch khớp với **audio lồng tiếng**: ở kiểu Realtime, mốc thời gian cộng dồn theo đúng thời lượng giọng đọc (kể cả khoảng lặng 120 ms); ở kiểu Sync SRT, mốc thời gian là mốc đặt câu trên timeline gốc — cùng mốc với tệp audio sync.
- **Quản lý model trong app**: tải có thanh tiến độ (resume bằng `curl -C -`), huỷ giữa chừng, chọn model dịch (Q4_K_M / Q6_K / Q8_0 hoặc tệp `.gguf` tự thả vào `models/mt/`).
- Lịch sử + cài đặt lưu tại `~/Library/Application Support/com.bamboo.livetranslation`.

## Yêu cầu

- macOS 14.2+ trên Apple Silicon (đã test trên M1 Pro 16 GB, macOS 26.7). Bản 14.2 là mức tối thiểu vì tính năng nghe âm thanh máy dùng Core Audio process taps.
- Command Line Tools (`swiftc` 6.x, `clang`) — **không cần cài Xcode**. (App tránh macro `@State` của SwiftUI vì plugin `SwiftUIMacros` chỉ đi kèm Xcode; view dùng `StateBox` nhỏ gọn thay thế.)
- Rust stable (đã test 1.99), `cmake` (`brew install cmake`) để build llama.cpp, `curl`.
- Model thiết yếu ~1.2 GB; RAM lúc chạy ~1.5–2 GB.

## Build & chạy

```bash
make models     # tuỳ chọn: tải sẵn model thiết yếu (hoặc bấm “Tải gói thiết yếu” trong app)
make app        # build release → build/Bamboo Live Translation.app
make run        # build + mở app
make dmg        # build + đóng gói build/Bamboo Live Translation.dmg
make test       # unit test của lõi Rust
```

Lần đầu bấm **“Nói vào mic”**, macOS sẽ hỏi quyền micro. App hiện được ký ad-hoc: mỗi lần build lại, chữ ký thay đổi nên macOS có thể hỏi lại quyền; bản phát hành thật nên ký Developer ID + notarize.

### Dùng app

| Thao tác | Cách làm |
|---|---|
| Dịch từ micro | Chọn **Micro** ở “NGUỒN NGHE” → **Nói vào mic** (⌘⇧M) → nói → ngắt hơi để chốt câu; bấm **Dừng mic** để kết thúc (câu đang dở cũng được chốt) |
| Ngôn ngữ nguồn Tự động | Bấm bộ chọn **NGUỒN** trên thanh trên → chọn **Tự động** (nhận diện theo từng câu, trộn nhiều thứ tiếng trong một phiên/tệp). Nút ⇄ đảo chiều tạm khoá khi NGUỒN đang Tự động; cần gói TinyASR cho các ngôn ngữ sẽ nói (và TinyLID/VAD) |
| Dịch âm thanh máy (họp, YouTube…) | Bấm pill **Âm thanh máy** → chọn **Toàn bộ âm thanh máy** hoặc một **ứng dụng đang phát** → **Bắt đầu nghe**; bấm **Dừng nghe** để kết thúc |
| Dịch tệp âm thanh | **Tệp âm thanh** (⌘O) hoặc kéo thả tệp vào cửa sổ |
| Nhập ở bước 2 | Gõ vào ô cuối thẻ **Dịch** → Enter |
| Nhập ở bước 3 | Gõ vào ô cuối thẻ **Đọc thành tiếng** → Enter |
| Nghe lại / lưu WAV | Nút phát trong khung **Đọc thành tiếng** (phiên nghe: 1 player cho cả phiên; bấm phát lại từ đầu), nút tải xuống bên cạnh hoặc nút **Xuất** |
| Đổi tốc độ đọc | Hàng **TỐC ĐỘ** trong khung Đọc thành tiếng: 0.75× · 1× · 1.25× · 1.5× · 2× — đổi được ngay khi đang phát, áp dụng cho câu đang đọc và cả hàng đợi |
| Xuất audio gốc / lồng tiếng / SRT | Nút **Xuất** trên thanh thông tin (cạnh tên nguồn & ngôn ngữ) — chọn *Audio gốc*, *Audio lồng tiếng*, *SRT audio gốc*, *SRT audio lồng tiếng*; phiên nghe có thêm công tắc **Realtime / Sync SRT** cho 2 mục bản dịch |
| Hiện / ẩn Lịch sử | Nút **Lịch sử** trên thanh trên hoặc ⌘⇧H (mặc định ẩn) |
| Models | Nút **Models** hoặc ⌘⇧B |
| Cài đặt | Nút bánh răng hoặc ⌘, |
| Đổi chiều dịch | Nút ⇄ giữa hai bộ chọn ngôn ngữ |

**Nghe âm thanh máy** dùng Core Audio process taps: không cần cài driver ảo (BlackHole/Loopback), bạn vẫn nghe bình thường, không cần quyền Screen Recording, và âm thanh của chính Bamboo (giọng đọc TTS) được tự động loại trừ để không bị nghe lại thành vòng lặp. Lần đầu bấm **Bắt đầu nghe** với nguồn âm thanh máy, macOS sẽ hỏi quyền **System Audio Recording** (System Settings → Privacy & Security → Screen & System Audio Recording → mục *System Audio Recording Only*). Nếu quyền bị từ chối, tap vẫn “chạy” nhưng chỉ trả về im lặng — app sẽ hiện cảnh báo trong khung “ĐANG NGHE” sau ~4 giây không có tín hiệu. Danh sách ứng dụng trong popover là các ứng dụng **đang phát âm thanh tại lúc mở menu**; muốn nghe Chrome/Edge/Zoom thì mở video hoặc cuộc họp trước rồi mở lại menu.

Trong **Models**: gói thiết yếu gồm Hy-MT2 1.8B Q4_K_M (~1.08 GB) + TinyASR `vi`, `en-es-it-pt` + VAD/TinyPar/TinyLID + **3D-Speaker CAM++ (phân biệt người nói, ~27 MB)** + VietTiny-TTS và 24 giọng. Có thể tải thêm bất kỳ gói ngôn ngữ nào (35–38 MB/gói) hoặc thả `.gguf` khác vào `models/mt/`.

### Dữ liệu

```
~/Library/Application Support/com.bamboo.livetranslation/
  settings.json          # ngôn ngữ, giọng, chế độ đọc, beam, temperature…
  history.json           # 300 lượt gần nhất
  audio/<job-id>.wav                 # TTS của lượt tệp / văn bản (24 kHz mono)
  audio/session-<id>-src.wav         # bản ghi gốc của phiên nghe (16 kHz mono) — xuất "Audio gốc"
  audio/session-<id>-tts.wav         # TTS gộp của cả phiên nghe (24 kHz mono, các câu nối tiếp)
  models/
    mt/Hy-MT2-1.8B-Q4_K_M.gguf
    asr/{vi,en-es-it-pt,…}.tzf.gz, silero_vad.onnx.gz, tinypar.tpar.gz, tinylid.bin.gz, speaker-embedding.onnx
    tts/…                # VietTiny ONNX, g2p.js + lexicon, 24 giọng
```

Đặt biến môi trường `BAMBOO_DATA_DIR` để dùng thư mục dữ liệu khác (hữu ích khi test).

## Kiến trúc mã nguồn

```
app/Bamboo/            SwiftUI app (BambooApp, AppModel, RustCore, AudioEngine, SystemAudioCapture, các View)
app/Resources/         icon, logo
crates/bamboo-core/    engine thuần: asr.rs, speaker.rs, mt.rs, tts.rs, audio.rs, langs.rs, paths.rs
crates/bamboo-ffi/     C ABI (include/bamboo.h), state.rs, pipeline.rs, live.rs, downloads.rs, api.rs
crates/bamboo-cli/     CLI thử engine & pipeline
vendor/tinyasr/        TinyASR upstream (Apache-2.0) — bỏ [profile] để hết cảnh báo workspace
vendor/viettiny/       VietTiny Rust port (Apache-2.0), sửa nhỏ: buộc ONNX Runtime dùng CPU EP
scripts/               build-app.sh · build-dmg.sh · fetch-models.sh · make_icon.py
```

- **Rust → Swift**: `crates/bamboo-ffi/include/bamboo.h`. Hàm trả `char*` JSON `{"ok":true,"data":…}` (hoặc `{"ok":false,"error":…}`), giải phóng bằng `bamboo_string_free`. Sự kiện bất đồng bộ đẩy qua callback `bamboo_event_fn` dạng `{"event":"…","payload":{…}}` (`job-update`, `job-remove`, `history-cleared`, `settings`, `models-changed`, `download-progress`, `live-state`, `live-update`) — Swift decode và dispatch lên main thread.
- **Pipeline** (`bamboo-ffi/src/pipeline.rs`): mỗi job là một `Job` gồm 3 `StepView` + `TtsView` + `audio_path`. Dịch tuần tự qua một llama context (Mutex), văn bản dài được chia theo đoạn/câu (≤900 ký tự). TTS chạy trên worker thread riêng (QuickJS + ONNX session không `Send`). Khi TTS xong, `job-update` cuối chứa `audio_path`; Swift tự phát nếu `auto_speak` bật (hoặc job từ bước 3).
- **Mic live**: AVAudioEngine tap → AVAudioConverter về 16 kHz mono float32 → `bamboo_live_push` (channel có giới hạn, không bao giờ block audio thread) → luồng `bamboo-live` chạy `tinyasr::Session`; mỗi `Commit` tạo job và spawn dịch + đọc.
- **Live (chọn tay & tự động)** (`live.rs` → `AutoLive`): mọi phiên live đều chạy Silero VAD độc lập trên từng khung 32 ms (pre-roll 200 ms, câu kết thúc sau 450 ms im lặng, tối đa 20 s/câu), rồi một worker TinyASR streaming riêng cho câu đó phát chữ nháp (`live-update`); chế độ chọn tay dùng thẳng gói/ngôn ngữ đã chọn, chế độ Tự động đợi ~0.8 s tiếng nói để TinyLID đoán ngôn ngữ rồi cuối câu chốt lại (nếu đổi thì phiên âm lại toàn ngữ cảnh bằng gói đúng) và tạo job với `src_lang = "auto"` + `detected_lang = <mã ngôn ngữ>` (UI hiện nhãn ngôn ngữ cho từng câu). Bản ghi gốc `session-<id>-src.wav` vẫn ghi liên tục.
- **Dịch nháp khi đang nghe** (`pipeline.rs` → `PreviewHub` + `preview_worker`): mỗi partial mới của TinyASR được đưa vào một worker dịch nháp dùng chung llama context với job thật nhưng **nhường quyền ưu tiên** cho bản dịch chốt (`mt_final_waiters`); worker dịch bản gốc tạm rồi phát `live-preview` (chỉ phát kết quả hoàn chỉnh để UI không nhấp nháy). Khi job live chốt, `translate_live_job` so khớp chuẩn hoá với bản dịch nháp gần nhất/đang chạy: khớp thì tái sử dụng ngay (`mt = done`), lệch thì huỷ nháp và dịch lại. `speak_live_session` tổng hợp từng câu, ghi WAV phiên kiểu atomic (temp + rename) và phát `job-update` sau mỗi câu để Swift enqueue từng cue ngay. `write_wav` trong `bamboo-core/src/audio.rs` ghi temp rồi rename để player không bao giờ đọc tệp dở khi WAV phiên đang dài thêm.
- **Tệp tự động ngôn ngữ** (`asr.rs` → `transcribe_auto`): `detect_utterances` cắt tệp bằng Silero VAD, TinyLID nhận diện từng đoạn (gộp các đoạn cùng ngôn ngữ liền kề), `Transcription` phiên âm từng đoạn với đúng gói/ngôn ngữ và cộng mốc thời gian gốc; `pipeline.rs` ghi `source_cues` cho từng đoạn, `detected_lang` nếu cả tệp một ngôn ngữ (hỗn hợp thì `null`, UI hiện “Tự động”).
- **Hàng đợi phát & tốc độ** (`AudioEngine.swift`): `AudioPlayer` là một FIFO queue các `PlaybackItem` (file + đoạn `[startMs, endMs]`); mỗi câu live TTS xong được `enqueue` đoạn `tts_cues` của nó trong tệp phiên, phát hết đoạn mới sang câu kế tiếp; `AVAudioPlayer.enableRate = true` + `rate` cho phép đổi tốc độ 0.5–2× tức thì. `tts_speed` lưu trong `settings.json`.
- **Khung Nghe & Dịch** (`DialoguePaneView` + `DialogueRow`): một `ScrollViewReader` cuộn xuống cuối mỗi khi danh sách/câu đang nói/bản dịch đổi; `LiveDraftRow` ở đáy hiển thị câu đang nói.
- **Xuất sync** (`Export.swift` → `buildSyncedDub`): đọc WAV TTS 24 kHz bằng `AVAudioFile`, cắt từng cụm câu theo `tts_cues`, đặt vào mốc `source_cues.start_ms` (đệm 0), ghi WAV 16-bit bằng `writeWav16`; SRT sync lấy đúng các mốc đã đặt.
- **Session & xuất tệp**: mỗi lần bấm bắt đầu nghe, `bamboo_live_start` sinh một `session_id`; mọi `Job` chốt trong phiên mang `session_id` đó cùng `source_cues` (mốc thời gian từ TinyASR). `pipeline.rs` đọc `mt.text` thành từng câu (`split_sentences`), tổng hợp từng câu, ghi `tts_cues` theo mốc thời gian cộng dồn và nối PCM vào `session_pcm` (trong bộ nhớ) rồi ghi lại **một** `session-<id>-tts.wav`. Luồng live ghi song song bản ghi gốc `session-<id>-src.wav` vào WAV. Swift gom các `Job` theo `session_id` (`SessionGroup`), xuất SRT bằng `Export.swift` (`srtString`), xuất audio bằng `NSSavePanel` (chép tệp). Xoá phiên sẽ xoá mọi câu + 2 tệp WAV của phiên.
  - **Hiệu năng UI**: level meter tách thành `LiveMeter` riêng (chỉ ô đo vẽ lại, throttle ~15 Hz); token dịch được gộp và phát `job-update` tối đa ~12 lần/giây thay vì mỗi token; không dùng animation `repeatForever` để tránh SwiftUI bận rộn khi đang nghe.
  - **Vì sao không dùng Tauri/React?** Ban đầu dự án thử Tauri + React; sau khi chuyển sang yêu cầu SwiftUI, phần web được bỏ, còn lõi Rust giữ nguyên và được đóng gói lại thành static lib cho Swift.
- **Ghi chú kỹ thuật**:
  - VietTiny chạy ONNX Runtime với `AutoDevicePolicy::PreferCPU` + CPU EP; mặc định ONNX Runtime trên macOS tự chọn CoreML EP và lỗi với đồ thị int8/dynamic-shape của VietTiny.
  - `crates/bamboo-cli/build.rs` và `crates/bamboo-ffi/build.rs` link `libclang_rt.osx.a` vì ONNX Runtime tĩnh (CoreML EP) cần `___isPlatformVersionAtLeast` mà link kiểu Rust không kéo vào; app Swift nhận sẵn qua `swiftc`.
  - llama.cpp được im log (`LlamaBackend::void_logs`) để không rác stderr.
  - **Âm thanh máy** (`SystemAudioCapture.swift`): `CATapDescription` + `AudioHardwareCreateProcessTap` + một aggregate device riêng tư (`kAudioAggregateDeviceIsPrivateKey`) + `AudioDeviceCreateIOProcIDWithBlock`; tap “toàn bộ” loại trừ HAL process object của chính Bamboo; tap “một ứng dụng” gom mọi process con (helper) cùng tên app (ví dụ `com.google.Chrome.helper.*` → Google Chrome) vào một mixdown. Dữ liệu được chuyển về 16 kHz mono qua `AVAudioConverter` rồi đi chung đường `bamboo_live_push` với micro. `bamboo_live_start(kind, label)` lưu loại nhãn (“mic”/“system”, “Âm thanh máy”, tên app) vào `Job.source`/`Job.source_label`.

## CLI phát triển

```bash
cargo build --release -p bamboo-cli
CLI=./target/release/bamboo-cli

$CLI models                        # trạng thái model
$CLI tts "Xin chào các bạn" --voice hai_dang --out out.wav
$CLI asr out.wav --pack vi --lang vi
$CLI mt "Hôm nay trời đẹp quá." --to en
$CLI pipeline out.wav --src vi --tgt en --voice truc_ly --out-dir out/
$CLI live-sim out.wav --pack vi --lang vi   # phát lại WAV theo thời gian thực qua TinyASR streaming
$CLI auto out.wav                  # VAD + TinyLID theo từng câu + TinyASR (tệp trộn nhiều ngôn ngữ)
```

Đo trên M1 Pro (bản release): STT 3.77 s audio ≈ 0.21 s; dịch câu ngắn ≈ 0.45 s (gồm nạp model lần đầu); TTS 4.8 s audio ≈ 0.7 s.

## Model & giấy phép

| Thành phần | Nguồn | Giấy phép |
|---|---|---|
| TinyASR (mô hình + code Rust) | github.com/dkaraush/tinyasr · TelegramMessenger/TinyASR | Apache-2.0 |
| Hy-MT2-1.8B GGUF | tencent/Hy-MT2-1.8B-GGUF | Apache-2.0 (theo model card) |
| VietTiny-TTS (ONNX, giọng, G2P) | quzanh1130/VietTiny-TTS | Apache-2.0 |
| 3D-Speaker CAM++ speaker embedding (ONNX) | modelscope/3D-Speaker · mirror csukuangfj/speaker-embedding-models | Apache-2.0 |
| llama.cpp (qua crate `llama-cpp-2`) | ggml-org/llama.cpp | MIT |
| ONNX Runtime (qua crate `ort`) | microsoft/onnxruntime | MIT |
| QuickJS (qua crate `rquickjs`) | quickjs-ng | MIT |
| Symphonia | pdeljanov/Symphonia | MPL-2.0 |

Ghi công: TinyASR (Dmytro Karaush / Telegram), HY-MT2 (Tencent Hunyuan), VietTiny-TTS (quzanh1130).

## Giới hạn đã biết

- TTS tiếng Việt/Anh dùng VietTiny; ngôn ngữ đích khác dùng `say` của macOS nếu có giọng, nếu không chỉ xuất chữ.
- ASR cần gói TinyASR cho ngôn ngữ nguồn. Filipino, Tây Tạng, Duy Ngô Nhĩ (có trong Hy-MT2) chưa có gói TinyASR → chỉ nhập văn bản. Tiếng Anh nằm trong gói `en-es-it-pt`.
- **Tự động ngôn ngữ** nhận diện **theo từng câu/đoạn** (dựa trên khoảng lặng VAD): chuyển ngôn ngữ giữa các câu hoạt động tốt (kể cả trộn 2–3 thứ tiếng trong một hội thoại/tệp); đổi ngôn ngữ giữa chừng bên trong cùng một câu liền hơi (code-switching không ngắt hơi) có thể bị nhận nhầm vì mỗi phiên TinyASR chỉ nhận một ngôn ngữ. Chỉ nhận diện các ngôn ngữ thuộc 38 ngôn ngữ dịch của Hy-MT2 và có gói TinyASR đã tải; chưa hỗ trợ nhận diện ngôn ngữ cho văn bản gõ tay (cứ dịch theo ngôn ngữ đích như bình thường).
- **Phân biệt người nói** (`speaker.rs` + `live.rs`): `SpeakerService` giữ một worker thread sở hữu ONNX session 3D-Speaker CAM++ (fbank 80 bin Kaldi giống TinyASR + trừ global mean theo metadata model, embedding 192 chiều chuẩn hoá L2). `AutoLive::identify_speaker` chạy trên từng utterance (bỏ pre-roll/khoảng lặng cuối), `SpeakerTracker` so cosine với centroid đang có: `>= 0.65` thì gộp vào người đó (cập nhật centroid có trọng số), dưới ngưỡng thì tạo speaker mới (tối đa 8). `pipeline::voice_for_speaker` chọn giọng: VietTiny xoay vòng `VIETVOICES` với giọng mặc định đứng đầu; macOS `say` dùng `say_voice_pool` (ưu tiên locale của ngôn ngữ đích) và `synthesize_blocking` ưu tiên giọng đã gán trong `Job.voice`.
- **Thứ tự đọc realtime**: các câu live được dịch + tổng hợp TTS **tuần tự đúng thứ tự chốt câu** (`live_seq`/`live_turn`), rồi mới đẩy cue vào hàng đợi phát; câu mới không thể vượt câu cũ dù câu cũ phải dịch lại (fallback) hay câu mới tái sử dụng bản dịch nháp ngay.
- **Phân biệt người nói** hiện áp dụng cho **phiên nghe trực tiếp** (mic / âm thanh máy), phân cụm theo từng câu nên phù hợp hội thoại 2–4 người; giọng quá giống nhau, câu quá ngắn hoặc ồn có thể bị gộp/tách nhầm. Tối đa 8 người/phiên; phiên mới bắt đầu lại từ Người 1 (không nhận diện lại người cũ qua các phiên). Với ngôn ngữ đích dùng `say`, nếu macOS chỉ cài 1 giọng cho ngôn ngữ đó thì các người vẫn cùng giọng đó dù có nhãn người. Chưa áp dụng phân biệt người nói cho lượt nhập **tệp âm thanh** (1 job/tệp dùng 1 giọng).
- **Dịch nháp / độ trễ live**: bản dịch nháp được dịch lại theo từng partial nên có thể chậm hơn chữ gốc vài trăm ms (chữ dịch nháp chỉ cập nhật khi bản dịch của một partial hoàn tất, không hiện từng token để tránh nhấp nháy); khi câu chốt lệch nhiều so với partial cuối (hoặc câu quá ngắn chưa kịp dịch nháp) app sẽ dịch lại toàn câu — vẫn nhanh vì model đã nạp sẵn, nhưng câu đầu tiên ngay sau khi mở app có thể chậm hơn vài trăm ms trong lúc warmup chạy nền. Câu vẫn chốt sau ~450 ms im lặng để tránh cắt lời.
- Văn bản dài dịch tuần tự theo đoạn/câu; mỗi đoạn giới hạn 4096 token ngữ cảnh.
- Live: câu chốt theo end-of-turn của TinyASR; nói liên tục không ngắt hơi thì câu được chốt khi bấm Dừng (hoặc khi TinyASR tự cắt ~20 s).
- Xuất sync: chỉ áp dụng cho **phiên nghe trực tiếp** (mỗi câu nguồn ứng với một cụm câu dịch); lượt nhập tệp/văn bản chỉ có kiểu realtime. Tệp sync dài bằng mốc kết thúc của câu lồng tiếng cuối cùng (có thể ngắn hơn hoặc dài hơn audio gốc nếu giọng đọc nhanh/chậm).
- Xuất tệp: **SRT audio gốc** chỉ có khi có âm thanh gốc (tệp hoặc phiên nghe) — văn bản gõ tay không có mốc thời gian; **SRT audio lồng tiếng** có sau khi TTS xong. **Audio gốc** của phiên đang nghe chỉ xuất được sau khi bấm Dừng (WAV đang được ghi tiếp). Bản dịch được đọc theo từng câu để có mốc SRT, nên một câu rất dài có thể tốn thêm vài trăm ms so với đọc cả khối.
- Âm thanh máy: Apple chỉ cho chọn theo **ứng dụng**, không theo từng cửa sổ/tab. Ứng dụng chưa phát âm thanh sẽ không hiện trong danh sách “ứng dụng đang phát”. Nếu chọn một ứng dụng cụ thể mà tiến trình phát âm thanh của nó được tạo sau khi bắt đầu, hãy chọn lại (hoặc dùng “Toàn bộ âm thanh máy”).
- Quyền: app cần cả **Microphone** và **System Audio Recording Only** (chỉ khi dùng âm thanh máy).
- Phân phối: chưa ký Developer ID/notarize; quyền micro có thể bị hỏi lại sau mỗi lần build lại (chữ ký ad-hoc đổi).
