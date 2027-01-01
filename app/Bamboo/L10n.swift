import Foundation

/// Lightweight runtime localization for the SwiftUI interface (Tiếng Việt / English).
/// Vietnamese source strings are the lookup keys; English translations live in `en`.
enum L10n {
    /// Current UI language code ("vi" or "en"), synced from `Settings.ui_language`.
    static var lang: String = "vi"

    static var isEnglish: Bool { lang == "en" }

    /// Translates `vi` and substitutes `{0}`, `{1}`, … placeholders with `args`.
    static func t(_ vi: String, _ args: [Any]) -> String {
        var out: String
        if isEnglish {
            if let exact = en[vi] {
                out = exact
            } else {
                out = localizeDynamic(vi)
            }
        } else {
            out = vi
        }
        for (i, arg) in args.enumerated() {
            out = out.replacingOccurrences(of: "{\(i)}", with: "\(arg)")
        }
        return out
    }

    /// Localized "{n} câu" / "{n} sentence(s)".
    static func sentenceCount(_ n: Int) -> String {
        if isEnglish {
            return n == 1 ? "1 sentence" : "\(n) sentences"
        }
        return "\(n) câu"
    }

    /// Best-effort translation for dynamic messages emitted by the Rust core.
    private static func localizeDynamic(_ s: String) -> String {
        let patterns: [(String, String)] = [
            ("^Ngôn ngữ đích không hợp lệ: (.+)$", "Invalid target language: $1"),
            ("^ngôn ngữ đích không hợp lệ: (.+)$", "Invalid target language: $1"),
            ("^macOS chưa cài giọng đọc cho (.+)$", "No macOS voice installed for $1"),
            ("^Không tìm thấy tệp: (.+)$", "File not found: $1"),
            ("^Không nạp được VietTiny-TTS: (.+)$", "Could not load VietTiny-TTS: $1"),
            ("^Không nạp được model dịch (.+)$", "Could not load translation model $1"),
            ("^Văn bản quá dài để dịch trong một lượt \\((.+) token\\)\\. Hãy chia nhỏ\\.$",
             "Text is too long to translate in one pass ($1 tokens). Please split it up."),
            ("^TinyASR không có gói nhận dạng cho (.+) — hãy chọn ngôn ngữ khác hoặc nhập bằng văn bản\\.$",
             "TinyASR has no recognition pack for $1 — choose another language or type text instead."),
            ("^Chưa có gói nhận dạng TinyASR cho (.+) \\(pack ([^)]+)\\)\\. Hãy tải trong mục Models\\.$",
             "TinyASR recognition pack for $1 (pack $2) is not installed. Download it in Models."),
            ("^Chưa có model dịch Hy-MT2 \\(GGUF\\)\\. Hãy tải trong mục Models \\((.+)\\)\\.$",
             "Hy-MT2 translation model (GGUF) is not installed. Download it in Models ($1)."),
            ("^TinyASR không nạp được pack '([^']+)': (.+) \\(lần đầu: (.+)\\)$",
             "Could not load TinyASR pack '$1': $2 (first attempt: $3)"),
            ("^TinyASR pack '([^']+)' không hỗ trợ ngôn ngữ '([^']+)' \\(có: (.+)\\)$",
             "TinyASR pack '$1' does not support language '$2' (available: $3)"),
            ("^TinyASR pack không hỗ trợ ngôn ngữ '([^']+)' \\(có: (.+)\\)$",
             "TinyASR pack does not support language '$1' (available: $2)"),
            ("^say thất bại: (.+)$", "say failed: $1"),
            ("^curl thoát với (.+)$", "curl exited with $1"),
            ("^tạo thư mục (.+)$", "Could not create directory $1"),
            ("^không rõ mục tải: (.+)$", "Unknown download item: $1"),
            ("^không tạo được luồng tải: (.+)$", "Could not start download thread: $1"),
            ("^không chạy được curl: (.+)$", "Could not run curl: $1"),
            ("^theo dõi curl: (.+)$", "curl monitor error: $1"),
            ("^đổi tên (.+)$", "Could not rename $1"),
            ("^không tạo được luồng mic: (.+)$", "Could not start microphone thread: $1"),
            ("^cài đặt không hợp lệ: (.+)$", "Invalid settings: $1"),
            ("^Giọng (.+) \\(EN\\)$", "Voice $1 (EN)"),
            ("^Giọng (.+)$", "Voice $1"),
            ("\\(lần đầu: ", "(first attempt: "),
            ("\\(có: ", "(available: "),
        ]
        for (pattern, template) in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern),
               let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) {
                var out = template
                for i in stride(from: match.numberOfRanges - 1, through: 1, by: -1) {
                    if let r = Range(match.range(at: i), in: s) {
                        out = out.replacingOccurrences(of: "$\(i)", with: String(s[r]))
                    }
                }
                if !out.contains("$") || out == s {
                    return out
                }
            }
        }
        return s
    }

    private static let en: [String: String] = [
        // MARK: App / menus
        "Cài đặt…": "Settings…",
        "Dịch": "Translate",
        "Dừng mic": "Stop mic",
        "Bắt đầu dịch trực tiếp": "Start live translation",
        "Chọn tệp âm thanh…": "Choose Audio File…",
        "Ẩn lịch sử": "Hide History",
        "Hiện lịch sử": "Show History",
        "Quản lý model…": "Manage Models…",
        "Đóng (Esc)": "Close (Esc)",

        // MARK: Overlays / splash
        "Thả tệp âm thanh để phiên dịch": "Drop an audio file to transcribe",
        "Đang khởi động Bamboo…": "Starting Bamboo…",

        // MARK: Errors from Swift audio capture / Rust bridge
        "Lỗi Rust không trả về dữ liệu": "Rust error returned no data",
        "Lỗi không xác định từ lõi Rust": "Unknown Rust core error",
        "Không tìm thấy micro khả dụng": "No microphone available",
        "Không tạo được định dạng 16 kHz": "Could not create 16 kHz audio format",
        "Không tạo được bộ chuyển đổi âm thanh": "Could not create audio converter",
        "Không tìm thấy thiết bị âm thanh đầu ra": "No audio output device found",
        "Không đọc được UID thiết bị âm thanh đầu ra": "Could not read audio output device UID",
        "Ứng dụng đã chọn không còn phát âm thanh. Hãy chọn “Toàn bộ âm thanh máy” hoặc mở lại danh sách.":
            "The selected app is no longer playing audio. Choose “All system audio” or reopen the list.",
        "Không tạo được bộ thu âm thanh máy (Core Audio {0})": "Could not create system audio tap (Core Audio {0})",
        "Không đọc được định dạng luồng âm thanh máy": "Could not read system audio stream format",
        "Không tạo được bộ chuyển đổi âm thanh máy": "Could not create system audio converter",
        "Không tạo được thiết bị thu âm thanh máy (Core Audio {0})": "Could not create system audio capture device (Core Audio {0})",
        "Không đăng ký được luồng đọc âm thanh máy (Core Audio {0})": "Could not register system audio stream (Core Audio {0})",
        "Không khởi động được bộ thu âm thanh máy (Core Audio {0})": "Could not start system audio capture (Core Audio {0})",

        // MARK: Theme
        "Sáng": "Light",
        "Tối": "Dark",
        "Trong suốt": "Transparent",
        "Giấy dịu": "Soft paper",
        "Dịu mắt": "Easy on the eyes",

        // MARK: AppModel
        "Tự động": "Auto",
        "Chưa tải Silero VAD (mở Models để tải)": "Silero VAD not downloaded (open Models to download)",
        "Chưa tải TinyLID (nhận diện ngôn ngữ nói) (mở Models để tải)": "TinyLID (spoken language detection) not downloaded (open Models to download)",
        "Chưa tải gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch (mở Models để tải)": "No TinyASR recognition pack supporting translation languages is downloaded (open Models to download)",
        "Chọn ngôn ngữ nguồn": "Choose a source language",
        "TinyASR chưa có gói cho {0} — hãy nhập văn bản hoặc chọn ngôn ngữ khác": "TinyASR has no pack for {0} — type text or choose another language",
        "Chưa tải gói nhận dạng {0} cho {1} (mở Models để tải)": "Recognition pack {0} for {1} is not downloaded (open Models to download)",
        "Không khởi động được: {0}": "Could not start: {0}",
        "Tải {0} lỗi: {1}": "Download failed for {0}: {1}",
        "không rõ": "unknown",
        "Câu {0}": "Sentence {0}",
        "Không mở được micro: {0}": "Could not open microphone: {0}",
        "Chưa nhận được âm thanh nào từ máy. Nếu video/cuộc họp đang phát mà vẫn im lặng: mở System Settings → Privacy & Security → Screen & System Audio Recording, bật quyền cho Bamboo (mục System Audio Recording Only) rồi dừng và bắt đầu lại.":
            "No system audio received. If a video or meeting is playing silently: open System Settings → Privacy & Security → Screen & System Audio Recording, enable Bamboo (System Audio Recording Only), then stop and start again.",
        "Không lưu được cài đặt: {0}": "Could not save settings: {0}",
        "Chưa được cấp quyền dùng micro. Mở System Settings → Privacy & Security → Microphone và bật cho Bamboo Live Translation.":
            "Microphone access not granted. Open System Settings → Privacy & Security → Microphone and enable Bamboo Live Translation.",
        "Chọn tệp âm thanh": "Choose Audio File",
        "Chưa có audio gốc để xuất (hoặc phiên đang nghe chưa kết thúc).": "No source audio to export (or the listening session hasn't finished).",
        "Xuất audio gốc": "Export source audio",
        "Chưa có audio lồng tiếng để xuất.": "No dubbed audio to export.",
        "Chỉ phiên nghe trực tiếp mới có bản sync theo mốc thời gian gốc.": "Only live listening sessions have a source-timeline synced version.",
        "Chưa đủ dữ liệu để tạo bản sync (cần bản dịch đã đọc xong).": "Not enough data to build the synced version (translation must finish speaking first).",
        "Xuất audio lồng tiếng (sync SRT)": "Export dubbed audio (Sync SRT)",
        "Đã lưu {0}": "Saved {0}",
        "Không lưu được tệp: {0}": "Could not save file: {0}",
        "Xuất audio lồng tiếng": "Export dubbed audio",
        "Không có mốc thời gian cho bản gốc (chỉ có với audio hoặc phiên nghe).": "No timestamps for the source (only available for audio or listening sessions).",
        "Xuất SRT audio gốc": "Export source audio SRT",
        "Chưa đủ dữ liệu để tạo SRT sync (cần bản dịch đã đọc xong).": "Not enough data to build Sync SRT (translation must finish speaking first).",
        "Xuất SRT audio lồng tiếng (sync)": "Export dubbed audio SRT (Sync)",
        "Chưa có phụ đề bản dịch cho mục này.": "No translated subtitles for this item.",
        "Xuất SRT audio lồng tiếng": "Export dubbed audio SRT",
        "Không tìm thấy tệp nguồn: {0}": "Source file not found: {0}",
        "Đã sao chép {0}": "Copied {0}",
        "Hãy dừng mic trước khi thả tệp âm thanh": "Stop listening before dropping an audio file",
        "Chỉ hỗ trợ tệp âm thanh (wav, mp3, m4a, flac, ogg…)": "Only audio files are supported (wav, mp3, m4a, flac, ogg…)",
        "Micro": "Microphone",
        "Âm thanh máy": "System audio",
        "Mic trực tiếp": "Live mic",

        // MARK: History
        "Lịch sử": "History",
        "Xác nhận xoá?": "Confirm delete?",
        "Xoá hết": "Clear all",
        "Chưa có lượt dịch nào.": "No translations yet.",
        "Mỗi câu bạn nói, mỗi tệp hay văn bản gửi đi sẽ được lưu tại đây kèm đủ 3 bước.":
            "Every sentence you speak, every file or text you submit is saved here with all 3 steps.",
        "Đang nghe…": "Listening…",
        "Phiên trực tiếp · câu sẽ tự chốt khi ngắt hơi": "Live session · sentences commit when you pause",
        "trực tiếp": "live",
        "Xoá cả phiên này": "Delete this session",
        "Xoá": "Delete",
        "Văn bản đích": "Target text",
        "Văn bản nguồn": "Source text",
        "Không nhận dạng được": "Recognition failed",
        "Đang nhận dạng…": "Recognizing…",
        "Đọc trực tiếp văn bản đích": "Speaking target text directly",
        "Lỗi dịch": "Translation error",
        "Đang dịch…": "Translating…",
        "Chờ dịch…": "Waiting for translation…",

        // MARK: Models drawer
        "Lưu cục bộ tại {0}": "Stored locally at {0}",
        "Kiểm tra lại": "Refresh",
        "Đang tải gói thiết yếu… {0}/{1}{2}": "Downloading essential bundle… {0}/{1}{2}",
        " · {0} lỗi": " · {0} failed",
        "Tệp hiện tại: {0}": "Current file: {0}",
        "Dừng sau tệp này": "Stop after this file",
        "Gói thiết yếu đã sẵn sàng": "Essential bundle is ready",
        "Hy-MT2 1.8B Q4 · TinyASR (vi, en) · VietTiny-TTS 24 giọng": "Hy-MT2 1.8B Q4 · TinyASR (vi, en) · VietTiny-TTS 24 voices",
        "{0} tệp còn thiếu cho trải nghiệm đầy đủ": "{0} files missing for the full experience",
        "Hy-MT2 1.8B Q4 (~1.08 GB) · TinyASR vi + en (~70 MB) · VietTiny-TTS + 24 giọng":
            "Hy-MT2 1.8B Q4 (~1.08 GB) · TinyASR vi + en (~70 MB) · VietTiny-TTS + 24 voices",
        "Tải gói thiết yếu": "Download essential bundle",
        "Bạn có thể thả thêm tệp .gguf của Hy-MT2 vào thư mục mt/; app sẽ dùng nếu là model mặc định hoặc được chọn.":
            "You can also drop a Hy-MT2 .gguf file into the mt/ folder; the app will use it if it is the default or selected model.",
        "Nhận dạng giọng nói": "Speech recognition",
        "Thu gọn danh sách gói": "Collapse pack list",
        "Hiện tất cả {0} gói ngôn ngữ": "Show all {0} language packs",
        "Giọng đọc": "Text-to-speech",
        "VietTiny-TTS · 24 giọng (vi + en)": "VietTiny-TTS · 24 voices (vi + en)",
        "Đã cài": "Installed",
        "Đủ {0} tệp model + giọng": "All {0} model + voice files",
        "Còn thiếu {0}/{1} tệp (~15 MB)": "Missing {0}/{1} files (~15 MB)",
        "Tải": "Download",
        "Ngôn ngữ đích khác tiếng Việt / tiếng Anh sẽ đọc bằng giọng hệ thống macOS (say) nếu máy đã cài giọng đó; nếu chưa có, bản dịch vẫn hiển thị đầy đủ.":
            "Target languages other than Vietnamese / English are spoken with a macOS system voice (say) if installed; otherwise the translation is still shown in full.",
        "Đang dùng": "In use",
        "Dùng": "Use",
        "Huỷ": "Cancel",
        "Đã cài · {0}": "Installed · {0}",
        "Tải lỗi": "Download failed",
        "Hy-MT2 1.8B · Q4_K_M (khuyến nghị)": "Hy-MT2 1.8B · Q4_K_M (recommended)",
        "TinyPar (chia đoạn)": "TinyPar (segmentation)",
        "TinyLID (nhận diện ngôn ngữ nói)": "TinyLID (spoken language detection)",
        "VietTiny-TTS (ONNX + G2P + 24 giọng)": "VietTiny-TTS (ONNX + G2P + 24 voices)",

        // MARK: Settings
        "Cài đặt": "Settings",
        "Giao diện": "Appearance",
        "Sáng · Tối · Trong suốt": "Light · Dark · Transparent",
        "**Trong suốt** dùng cửa sổ kính thật, thấy desktop phía sau và tự theo chế độ Sáng/Tối của macOS.":
            "**Transparent** uses a true glass window that shows the desktop behind it and follows the macOS Light/Dark mode.",
        "Cửa sổ trong suốt, thấy desktop phía sau": "Transparent window that shows the desktop behind it",
        "Giao diện {0}": "{0} theme",
        "Ngôn ngữ giao diện": "Interface language",
        "Tiếng Việt · English": "Tiếng Việt · English",
        "Đổi ngôn ngữ hiển thị của ứng dụng": "Change the app's display language",
        "Tiếng Việt": "Tiếng Việt",
        "Tự động đọc bản dịch": "Auto-speak translations",
        "Phát âm thanh ngay khi dịch xong (kể cả câu mới trong phiên mic).": "Play audio as soon as translation finishes (including new sentences in a live session).",
        "Bật đọc thành tiếng (TTS)": "Enable text-to-speech (TTS)",
        "Tắt để chỉ dùng nhận dạng + dịch, tiết kiệm CPU.": "Turn off to use recognition + translation only and save CPU.",
        "Phiên trực tiếp": "Live session",
        "MCP (tích hợp agent)": "MCP (agent integration)",
        "Bật MCP server": "Enable MCP server",
        "Cho phép agent điều khiển app qua MCP tại http://127.0.0.1:8765/mcp. Tắt để không mở cổng nào.":
            "Allow agents to control the app via MCP at http://127.0.0.1:8765/mcp. Turn off to open no port.",
        "Chưa mở được cổng MCP": "MCP listener is not running",
        "Beam của lượt đọc lại toàn ngữ cảnh": "Beam width for full-context re-decoding",
        "1 = nhanh nhất (greedy), 4 = cân bằng (mặc định), 8 = chính xác nhất nhưng tốn CPU hơn. Chữ hiện trực tiếp luôn dùng greedy.":
            "1 = fastest (greedy), 4 = balanced (default), 8 = most accurate but uses more CPU. Live preview text always uses greedy.",
        "Nhiệt độ (temperature): ": "Temperature: ",
        "Khuyến nghị 0.70 của Tencent. Giảm về 0.2–0.4 nếu muốn bản dịch ổn định, ít sáng tạo.":
            "Tencent recommends 0.70. Lower to 0.2–0.4 for more stable, less creative translations.",
        "Độ dài tối đa mỗi lượt dịch": "Maximum length per translation",
        "Giới hạn token sinh ra cho mỗi đoạn (64–4096).": "Token limit generated per segment (64–4096).",
        "Dữ liệu": "Data",
        "Lưu trên máy": "Stored locally",
        "Log chẩn đoán latency": "Latency diagnostics log",
        "Hiện trong Finder": "Reveal in Finder",
        "Xoá toàn bộ lịch sử": "Clear all history",
        "Xoá các lượt dịch đã lưu và tệp âm thanh đã tạo.": "Delete saved translations and generated audio files.",
        "Xác nhận xoá": "Confirm delete",
        "Đọc thành tiếng": "Text-to-speech",

        // MARK: Stage / dialogue / audio
        "Xoá mục này": "Delete this item",
        "Chưa có lượt dịch nào — hãy bắt đầu ở bất kỳ bước nào bên dưới.": "No translations yet — start from any step below.",
        "Phiên nghe này chưa có câu nào.": "This listening session has no sentences yet.",
        "Phiên mới": "New session",
        "Phiên mới (⌘⇧N)": "New session (⌘⇧N)",
        "Dừng phiên hiện tại trước khi tạo phiên mới": "Stop the current session before starting a new one",
        "Đang hoàn thiện…": "Finalizing…",
        "Đang hoàn thiện bản dịch cuối…": "Finalizing the full-session translation…",
        "Đã hoàn thiện bản dịch phiên": "Session translation finalized",
        "Hoàn thiện phiên thất bại: {0}": "Session finalization failed: {0}",
        "Phiên nghe chưa xử lý xong — hãy thử lại sau.": "The listening session is still processing — please try again shortly.",
        "Đang nghe — câu đầu tiên sẽ hiện ngay khi bạn ngắt hơi.": "Listening — the first sentence appears as soon as you pause.",
        "Chưa có gì — hãy nói vào mic, chọn âm thanh máy, thả tệp, hoặc gõ văn bản nguồn bên dưới.":
            "Nothing yet — speak into the mic, choose system audio, drop a file, or type source text below.",
        "Nghe & Dịch": "Listen & Translate",
        "Bản dịch": "Translation",
        "Sao chép bản dịch": "Copy translation",
        "Bản gốc": "Original",
        "Sao chép bản gốc": "Copy original",
        "Gõ văn bản nguồn để dịch…": "Type source text to translate…",
        "Dừng nghe": "Stop listening",
        "Bắt đầu một phiên nghe mới (⌘⇧M)": "Start a new listening session (⌘⇧M)",
        "Tệp âm thanh": "Audio file",
        "Chọn tệp âm thanh (hoặc kéo thả vào cửa sổ)": "Choose an audio file (or drag and drop into the window)",
        "Đang kết nối…": "Connecting…",
        "Đang mở mic…": "Opening mic…",
        "Bắt đầu nghe": "Start listening",
        "Nói vào mic": "Speak into mic",
        "Văn bản đích nhập tay": "Typed target text",
        "Văn bản nguồn nhập tay": "Typed source text",
        "Bỏ qua — chỉ đọc thành tiếng bên phải.": "Skipped — text-to-speech only on the right.",
        "VĂN BẢN NGUỒN": "SOURCE TEXT",
        "Chờ nhận dạng…": "Waiting for recognition…",
        "Lỗi nhận dạng": "Recognition error",
        "Không có câu gốc — đầu vào là văn bản đích.": "No source sentence — input is target text.",
        "ĐANG NGHE…": "LISTENING…",
        "Đang phát video hoặc cuộc họp — câu hoàn chỉnh sẽ tự động được dịch và đọc.":
            "Playing video or meeting audio — complete sentences are automatically translated and spoken.",
        "Nói vào micro — câu hoàn chỉnh sẽ tự động được dịch và đọc.":
            "Speak into the microphone — complete sentences are automatically translated and spoken.",
        "NGUỒN NGHE": "AUDIO SOURCE",
        "Nghe từ micro của máy": "Listen from this Mac's microphone",
        "Nghe âm thanh phát ra từ máy (họp, YouTube…) hoặc từ một ứng dụng": "Listen to audio playing on this Mac (meetings, YouTube…) or from one app",
        "Toàn bộ âm thanh máy": "All system audio",
        "Mọi âm thanh phát ra từ máy, trừ âm thanh của Bamboo": "All audio playing on this Mac except Bamboo's own audio",
        "ỨNG DỤNG ĐANG PHÁT ÂM THANH": "APPS PLAYING AUDIO",
        "Chỉ nghe âm thanh từ ứng dụng này": "Listen only to audio from this app",
        "Ứng dụng đang mở âm thanh": "App has audio open",
        "Chưa có ứng dụng nào đang phát âm thanh. Hãy mở video hoặc cuộc họp rồi mở lại menu này.":
            "No apps are playing audio. Start a video or meeting, then reopen this menu.",
        "Apple không cho phép chọn từng cửa sổ — chỉ theo ứng dụng.": "Apple does not allow per-window capture — only per app.",
        "Xuất": "Export",
        "Xuất audio gốc, audio lồng tiếng và phụ đề SRT": "Export source audio, dubbed audio, and SRT subtitles",
        "KIỂU XUẤT BẢN DỊCH": "TRANSLATION EXPORT MODE",
        "Mỗi câu lồng tiếng đặt vào đúng mốc thời gian của câu gốc (đệm im lặng); SRT bản dịch dùng cùng mốc — khớp video / SRT gốc.":
            "Each dubbed sentence is placed at the original sentence's timestamp (with silence padding); translated SRT uses the same timestamps — matches the source video / SRT.",
        "Giữ file realtime: các câu nối tiếp nhau như lúc phát; SRT bản dịch vẫn dùng mốc thời gian của audio gốc.":
            "Keep realtime timing: sentences play back-to-back as spoken; translated SRT still uses the original audio timestamps.",
        "XUẤT AUDIO": "EXPORT AUDIO",
        "Audio gốc": "Source audio",
        "Audio lồng tiếng": "Dubbed audio",
        "PHỤ ĐỀ SRT": "SRT SUBTITLES",
        "SRT audio gốc": "Source audio SRT",
        "Không có mốc thời gian cho mục này": "No timestamps for this item",
        "{0} câu · bản phiên âm theo audio gốc": "{0} sentences · transcript following source audio",
        "SRT audio lồng tiếng": "Dubbed audio SRT",
        "Phiên đang nghe — dừng phiên để hoàn tất bản ghi gốc": "Session is live — stop it to finish the source recording",
        "Không có bản ghi gốc cho phiên này": "No source recording for this session",
        "Bản ghi 16 kHz của phiên nghe (WAV)": "16 kHz recording of the listening session (WAV)",
        "Không có audio gốc cho lượt này": "No source audio for this entry",
        "Tệp gốc bạn đã chọn (giữ nguyên định dạng)": "The original file you chose (format preserved)",
        "Chưa có audio lồng tiếng": "No dubbed audio yet",
        "Giọng đọc bản dịch (WAV 24 kHz · {0})": "Spoken translation (WAV 24 kHz · {0})",
        "Các câu đặt đúng mốc thời gian gốc — khớp video / SRT gốc": "Sentences placed at original timestamps — matches the source video / SRT",
        "Một tệp WAV cho cả phiên · {0} · câu nối tiếp": "One WAV for the whole session · {0} · sentences back-to-back",
        "Chưa có phụ đề bản dịch": "No translated subtitles yet",
        "{0} câu · mốc thời gian gốc, khớp audio sync": "{0} sentences · original timestamps, matching synced audio",
        "{0} câu · bản dịch, mốc thời gian audio gốc": "{0} sentences · translation, original audio timestamps",
        "Giọng hệ thống{0} · {1}": "System voice{0} · {1}",
        "Đang đọc tiếp {0} câu còn lại…": "Continuing with {0} remaining sentences…",
        "Đang tạo giọng đọc…": "Generating speech…",
        "Không tạo được giọng đọc": "Could not generate speech",
        "Chưa có giọng đọc": "No speech yet",
        "Lỗi đọc thành tiếng": "Text-to-speech error",
        "Giọng macOS: {0}": "macOS voice: {0}",
        "Chưa có giọng macOS cho {0}": "No macOS voice for {0}",
        "ngôn ngữ này": "this language",
        "Gõ văn bản đích để đọc…": "Type target text to speak…",
        "Chưa có VietTiny-TTS — mở Models để tải.": "VietTiny-TTS is not installed — open Models to download.",
        "macOS chưa cài giọng đọc cho ngôn ngữ này — bản dịch sẽ chỉ hiện chữ.":
            "No macOS voice is installed for this language — translations will be shown as text only.",
        "Dừng": "Stop",
        "Nghe toàn bộ phiên (từ đầu)": "Play the whole session (from the start)",
        "Lưu WAV của cả phiên (realtime)": "Save the whole session WAV (realtime)",
        "Hàng đợi: còn {0} câu sẽ đọc tiếp": "Queue: {0} more sentences to play",

        // MARK: Speakers / diarization
        "Người nói {0}": "Speaker {0}",
        "Giọng riêng theo người nói": "Separate voice per speaker",
        "Bật để tách tối đa 2 người nói và chọn giọng riêng cho từng người khi hoàn thiện phiên":
            "Enable to separate up to 2 speakers and choose a separate voice for each when the session is finalized",
        "Giọng cho từng người nói": "Voice for each speaker",
        "Chọn giọng đọc cho người nói {0}": "Choose the voice for Speaker {0}",
        "{0} giọng theo người nói": "{0} voices by speaker",

        // MARK: Stage components
        "Sao chép": "Copy",
        "Đang chờ…": "Waiting…",
        "Đang xử lý…": "Processing…",
        "Văn bản nhập tay": "Typed text",
        "Có lỗi xảy ra": "Something went wrong",
        "Gửi (Enter)": "Send (Enter)",
        "GIỌNG": "VOICE",
        "Chọn giọng": "Choose voice",
        "Nghe lại": "Play again",
        "Lưu tệp WAV": "Save WAV file",
        "TỐC ĐỘ": "SPEED",
        "Tốc độ đọc của giọng TTS (0.25×–3×, mốc 0.25×) — đổi được ngay cả khi đang phát, áp dụng cho cả hàng đợi":
            "TTS playback speed (0.25×–3×, 0.25× snap) — changes take effect immediately, including the current sentence and queue",

        // MARK: Top bar
        "NGUỒN": "SOURCE",
        " (chỉ văn bản)": " (text only)",
        "Không đảo chiều khi NGUỒN đang Tự động": "Cannot swap while SOURCE is Auto",
        "Đảo chiều dịch": "Swap languages",
        "ĐÍCH": "TARGET",
        " (giọng hệ thống)": " (system voice)",
        "Dừng mic trước khi đổi ngôn ngữ": "Stop listening before changing languages",
        "Hiện / ẩn lịch sử (⌘⇧H)": "Show / hide history (⌘⇧H)",
        "Sẵn sàng": "Ready",
        "Thiếu model": "Missing models",
        "Quản lý model": "Manage models",
        "Cài đặt (⌘,)": "Settings (⌘,)",
        "Nhận diện ngôn ngữ theo từng câu — trộn nhiều thứ tiếng": "Detect language per sentence — mix multiple languages",

        // MARK: Rust core strings (fixed)
        "Model không trả về bản dịch": "Model returned no translation",
        "Chưa có VietTiny-TTS. Hãy tải trong mục Models.": "VietTiny-TTS is not installed. Download it in Models.",
        "TTS worker dừng bất ngờ": "TTS worker stopped unexpectedly",
        "TTS không tạo ra âm thanh (văn bản có thể không đọc được)": "TTS produced no audio (the text may not be speakable)",
        "giọng hệ thống không tạo ra âm thanh": "System voice produced no audio",
        "ngôn ngữ nguồn không hợp lệ": "Invalid source language",
        "Tệp âm thanh rỗng hoặc không giải mã được": "Audio file is empty or could not be decoded",
        "Không nhận dạng được giọng nói trong tệp": "No speech recognized in the file",
        "Chưa có Silero VAD (silero_vad.onnx.gz). Hãy tải trong mục Models.": "Silero VAD (silero_vad.onnx.gz) is not installed. Download it in Models.",
        "Chưa có TinyLID (nhận diện ngôn ngữ nói). Hãy tải trong mục Models.": "TinyLID (spoken language detection) is not installed. Download it in Models.",
        "Chưa có gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch. Hãy tải trong mục Models.":
            "No TinyASR recognition pack supports translation languages. Download one in Models.",
        "Chưa có gói nhận dạng TinyASR nào hỗ trợ ngôn ngữ dịch": "No TinyASR recognition pack supports translation languages",
        "Văn bản trống": "Text is empty",
        "Đang có phiên nghe hoạt động": "A listening session is already active",
        "curl dừng bất thường": "curl terminated unexpectedly",
        "prompt tokenize rỗng": "Prompt tokenized to empty",
        "TTS chưa sẵn sàng": "TTS is not ready",
        "TTS worker đã dừng": "TTS worker has stopped",
        "không chạy được lệnh say": "Could not run the say command",
        "Phiên trước đã dừng giữa chừng": "Previous session was interrupted",
        "lỗi nội bộ của lõi Rust": "Rust core internal error",
        "handle rỗng": "null handle",
    ]
}

/// Translate a Vietnamese UI string with optional `{0}`-style arguments.
func L(_ vi: String, _ args: Any...) -> String {
    return L10n.t(vi, args)
}
