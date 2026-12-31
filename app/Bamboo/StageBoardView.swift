import SwiftUI

// MARK: - Board

struct StageBoardView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 10) {
            JobBarView(job: model.activeJob)
            HStack(alignment: .top, spacing: 12) {
                AsrStageView(job: model.activeJob)
                MtStageView(job: model.activeJob)
                TtsStageView(job: model.activeJob)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

struct DashedLine: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                p.move(to: .zero)
                p.addLine(to: CGPoint(x: geo.size.width, y: 0))
            }
            .stroke(Palette.line, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .frame(height: 1)
    }
}

extension View {
    /// The white rounded card used by the three pipeline stages, with the green (or red when live) accent bar.
    func stageCard(live: Bool = false) -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Palette.surface)
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: live ? [Palette.redBright, Color(hex: 0xE89A5A)] : [Palette.green2, Palette.bamboo],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(height: 3)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(live ? Color(hex: 0xE7B9B0) : Palette.line, lineWidth: 1)
            )
            .shadow(color: live ? Palette.red.opacity(0.12) : Color(hex: 0x1B2A22, opacity: 0.07), radius: 12, x: 0, y: 6)
    }
}

// MARK: - Job bar

struct JobBarView: View {
    @EnvironmentObject var model: AppModel
    let job: Job?

    var body: some View {
        Group {
            if let job {
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: sourceIcon(job.source))
                            .font(.system(size: 10.5, weight: .semibold))
                        Text(job.source_label)
                            .lineLimit(1)
                    }
                    .font(uiFont(12, .semibold))
                    .foregroundColor(sourceColor(job.source))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(sourceBg(job.source))
                    .clipShape(Capsule())

                    Text(formatTimeOfDay(job.created_at))
                        .font(uiFont(12))
                        .foregroundColor(Palette.ink3)

                    if job.live {
                        Text("trực tiếp")
                            .font(uiFont(11, .semibold))
                            .foregroundColor(Palette.red)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Palette.redSoft)
                            .clipShape(Capsule())
                    }

                    Spacer(minLength: 8)

                    HStack(spacing: 6) {
                        Text(model.lang(job.src_lang)?.native ?? job.src_lang)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(Palette.ink4)
                        Text(model.lang(job.tgt_lang)?.native ?? job.tgt_lang)
                    }
                    .font(uiFont(12.5, .medium))
                    .foregroundColor(Palette.ink2)
                    .lineLimit(1)

                    Button {
                        model.deleteJob(job.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Palette.ink3)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Xoá mục này")
                }
            } else {
                Text("Chưa có lượt dịch nào — hãy bắt đầu ở bất kỳ bước nào bên dưới.")
                    .font(uiFont(12.5))
                    .foregroundColor(Palette.ink3)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: 28)
        .padding(.horizontal, 4)
    }

    private func sourceIcon(_ source: String) -> String {
        switch source {
        case "mic": return "mic.fill"
        case "system": return "display"
        case "file": return "waveform"
        default: return "text.alignleft"
        }
    }

    private func sourceColor(_ source: String) -> Color {
        switch source {
        case "mic": return Palette.greenDeep
        case "system": return Palette.violet
        case "file": return Palette.blue
        default: return Palette.amber
        }
    }

    private func sourceBg(_ source: String) -> Color {
        switch source {
        case "mic": return Palette.greenSoft
        case "system": return Palette.violetSoft
        case "file": return Palette.blueSoft
        default: return Palette.amberSoft
        }
    }
}

// MARK: - Stage 1: speech recognition

struct AsrStageView: View {
    @EnvironmentObject var model: AppModel
    let job: Job?

    private var emptyText: String {
        if job == nil {
            return "Chưa có bản phiên âm. Hãy nói vào mic, thả tệp âm thanh, hoặc gõ văn bản ở bước 2."
        }
        return job?.input_step == 3 ? "Bỏ qua — đầu vào là văn bản đích" : "—"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StageHeaderView(
                step: 1,
                title: "Nhận dạng giọng nói",
                subtitle: "TinyASR · \(model.lang(model.settings.source_lang)?.native ?? "—")",
                copyText: job?.asr.text ?? "",
                copyLabel: "Bản phiên âm"
            )

            InputSourcePicker()
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            if model.liveActive {
                LiveDraftView()
            }

            ScrollView {
                Group {
                    if model.liveActive && model.livePartial.isEmpty, let job, job.asr.status == .done, !job.asr.text.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            OriginTag(text: "Câu trước", dim: true)
                            BodyText(text: job.asr.text, dim: true)
                        }
                    } else {
                        StepContentView(step: job?.asr ?? .skipped, empty: emptyText)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            DashedLine()

            HStack(spacing: 8) {
                if model.liveActive {
                    Button {
                        model.stopLive()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "stop.fill").font(.system(size: 10.5, weight: .bold))
                            Text(model.inputSourceKind == "system" ? "Dừng nghe" : "Dừng mic")
                        }
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(LinearGradient(colors: [Palette.redBright, Color(hex: 0xBB3D2D)], startPoint: .top, endPoint: .bottom))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(PressableStyle())
                } else {
                    Button {
                        model.startLive()
                    } label: {
                        HStack(spacing: 7) {
                            if model.liveStarting {
                                ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                            } else {
                                Image(systemName: model.inputSourceKind == "system" ? "display" : "mic.fill")
                                    .font(.system(size: 12.5, weight: .semibold))
                            }
                            Text(liveButtonTitle)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(micBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: model.canLive ? accentColor.opacity(0.35) : .clear, radius: 6, x: 0, y: 4)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(model.liveStarting || !model.canLive)
                    .help(model.liveDisabledReason ?? "Bắt đầu dịch trực tiếp (⌘⇧M)")
                }

                Button {
                    model.pickFile()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: "waveform").font(.system(size: 12.5, weight: .medium))
                        Text("Tệp âm thanh")
                    }
                    .font(uiFont(13.5, .semibold))
                    .foregroundColor(model.liveActive ? Palette.ink3.opacity(0.5) : Palette.ink2)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
                }
                .buttonStyle(PressableStyle())
                .disabled(model.liveActive)
                .help("Chọn tệp âm thanh (hoặc kéo thả vào cửa sổ)")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if !model.liveActive {
                if let reason = model.liveDisabledReason {
                    StageNoteView(text: reason, warn: true)
                } else {
                    StageNoteView(text: "Thả tệp wav / mp3 / m4a vào cửa sổ để phiên dịch cả tệp.")
                }
            }
        }
        .stageCard(live: model.liveActive)
    }

    private var isSystem: Bool { model.inputSourceKind == "system" }
    private var accentColor: Color { isSystem ? Palette.violet : Palette.green }

    private var liveButtonTitle: String {
        if model.liveStarting {
            return isSystem ? "Đang kết nối…" : "Đang mở mic…"
        }
        if isSystem {
            return "Bắt đầu nghe"
        }
        return "Nói vào mic"
    }

    private var micBackground: LinearGradient {
        if !model.canLive || model.liveStarting {
            return LinearGradient(colors: [Color(hex: 0xC8D2CB), Color(hex: 0xC8D2CB)], startPoint: .top, endPoint: .bottom)
        }
        if isSystem {
            return LinearGradient(colors: [Color(hex: 0x7C5AD6), Color(hex: 0x5F3DB8)], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(colors: [Color(hex: 0x238A58), Color(hex: 0x1C7350)], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Input source picker (step 1)

/// "NGUỒN NGHE  [Micro]  [Âm thanh máy ▾]" — choose what step 1 listens to.
struct InputSourcePicker: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var open = StateBox(false)
    @StateObject private var apps = StateBox<[AudioApp]>([])

    private var isMic: Bool { model.inputSourceKind == "mic" }
    private var locked: Bool { model.liveActive || model.liveStarting }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("NGUỒN NGHE")
                .font(uiFont(9.5, .bold))
                .tracking(0.9)
                .foregroundColor(Palette.ink3)

            HStack(spacing: 6) {
            // Microphone
            Button {
                model.selectInputSource(.mic)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "mic.fill").font(.system(size: 10.5, weight: .semibold))
                    Text("Micro")
                }
                .font(uiFont(12, .semibold))
                .foregroundColor(isMic ? Palette.greenDeep : Palette.ink2)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isMic ? Palette.greenSoft : Color(hex: 0xFBFAF5))
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(isMic ? Palette.greenBorder : Palette.line, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .disabled(locked)
            .help("Nghe từ micro của máy")

            // Computer audio (all, or one app)
            Button {
                apps.value = SystemAudioCapture.availableApps()
                open.value = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isMic ? "display" : "speaker.wave.2.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(isMic ? "Âm thanh máy" : model.inputSourceCaption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .opacity(0.7)
                }
                .font(uiFont(12, .semibold))
                .foregroundColor(isMic ? Palette.ink2 : Palette.violet)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isMic ? Color(hex: 0xFBFAF5) : Palette.violetSoft)
                .clipShape(Capsule())
                .overlay(Capsule().strokeBorder(isMic ? Palette.line : Palette.violetBorder, lineWidth: 1))
            }
            .buttonStyle(PressableStyle())
            .disabled(locked)
            .help("Nghe âm thanh phát ra từ máy (họp, YouTube…) hoặc từ một ứng dụng")
            .popover(isPresented: $open.value, arrowEdge: .bottom) {
                SystemSourcePopover(apps: apps.value, current: model.inputSource) { source in
                    open.value = false
                    model.selectInputSource(source)
                }
            }

            Spacer(minLength: 0)
            }
        }
    }
}

struct SystemSourcePopover: View {
    let apps: [AudioApp]
    let current: LiveInputSource
    let onPick: (LiveInputSource) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    PopoverRow(
                        icon: "display",
                        title: "Toàn bộ âm thanh máy",
                        subtitle: "Mọi âm thanh phát ra từ máy, trừ âm thanh của Bamboo",
                        selected: current == .systemAll
                    ) {
                        onPick(.systemAll)
                    }

                    if !apps.isEmpty {
                        Text("ỨNG DỤNG ĐANG PHÁT ÂM THANH")
                            .font(uiFont(10, .bold))
                            .tracking(0.9)
                            .foregroundColor(Palette.ink3)
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                            .padding(.bottom, 4)
                        ForEach(apps) { app in
                            PopoverRow(
                                icon: "app",
                                title: app.name,
                                subtitle: app.isPlaying ? "Chỉ nghe âm thanh từ ứng dụng này" : "Ứng dụng đang mở âm thanh",
                                selected: current == .systemApp(app)
                            ) {
                                onPick(.systemApp(app))
                            }
                        }
                    } else {
                        Text("Chưa có ứng dụng nào đang phát âm thanh. Hãy mở video hoặc cuộc họp rồi mở lại menu này.")
                            .font(uiFont(11.5))
                            .lineSpacing(2)
                            .foregroundColor(Palette.ink3)
                            .padding(.horizontal, 10)
                            .padding(.top, 10)
                    }
                }
                .padding(8)
            }
            .frame(width: 300, height: apps.isEmpty ? 190 : 340)

            Text("Apple không cho phép chọn từng cửa sổ — chỉ theo ứng dụng.")
                .font(uiFont(10.5))
                .foregroundColor(Palette.ink4)
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
        }
    }
}

struct PopoverRow: View {
    let icon: String
    let title: String
    let subtitle: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(selected ? Palette.violet : Palette.ink2)
                    .frame(width: 26, height: 26)
                    .background(selected ? Palette.violetSoft : Color(hex: 0x1B2A22, opacity: 0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(uiFont(13, .semibold))
                        .foregroundColor(Palette.ink)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(uiFont(11))
                        .foregroundColor(Palette.ink3)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(Palette.violet)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Palette.violetSoft.opacity(0.65) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Stage 2: translation

struct MtStageView: View {
    @EnvironmentObject var model: AppModel
    let job: Job?
    @StateObject private var sourceBox = StateBox("")

    private var emptyText: String {
        if job == nil {
            return "Bản dịch sẽ xuất hiện ở đây. Bạn cũng có thể gõ thẳng văn bản nguồn bên dưới."
        }
        return job?.input_step == 3 ? "Bỏ qua — không cần dịch" : "Đang chờ bản phiên âm…"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            StageHeaderView(
                step: 2,
                title: "Dịch",
                subtitle: "Hy-MT2 · \(model.lang(model.settings.target_lang)?.native ?? "—")",
                copyText: job?.mt.text ?? "",
                copyLabel: "Bản dịch"
            )

            ScrollView {
                StepContentView(step: job?.mt ?? .skipped, empty: emptyText)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            DashedLine()

            VStack(alignment: .leading, spacing: 8) {
                TextEntryView(placeholder: "Gõ văn bản nguồn để dịch…", text: $sourceBox.value) {
                    let text = sourceBox.value
                    sourceBox.value = ""
                    model.submitSource(text)
                }
                Text("Nhập ở bước 2 → bỏ qua STT, dùng nguyên văn làm bản gốc")
                    .font(uiFont(11))
                    .foregroundColor(Palette.ink4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .stageCard()
    }
}

// MARK: - Stage 3: speech synthesis

struct TtsStageView: View {
    @EnvironmentObject var model: AppModel
    let job: Job?
    @StateObject private var targetBox = StateBox("")

    var body: some View {
        let tgt = model.lang(model.settings.target_lang)
        let backend = tgt?.tts ?? "System"
        let sayVoice = model.sayVoiceFor(tgt)
        let ttsReady = backend == "VietTiny" ? model.ttsInstalled : (sayVoice != nil)
        let subtitle: String = {
            if backend == "VietTiny" { return "VietTiny-TTS · \(tgt?.native ?? "—")" }
            return "Giọng hệ thống\(sayVoice.map { " · \($0)" } ?? "") · \(tgt?.native ?? "—")"
        }()

        VStack(alignment: .leading, spacing: 0) {
            StageHeaderView(step: 3, title: "Đọc thành tiếng", subtitle: subtitle)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let job, job.tts.status == .done, job.audio_path != nil {
                        TtsPlayerView(job: job)
                    } else {
                        StepContentView(
                            step: StepView(status: job?.tts.status ?? .skipped, text: "", error: job?.tts.error),
                            empty: job == nil
                                ? "Âm thanh đọc bản dịch sẽ xuất hiện ở đây. Bạn có thể gõ văn bản đích bên dưới để đọc trực tiếp."
                                : "Chưa có giọng đọc"
                        )
                    }
                    if let job, job.tts.status == .done, let err = job.tts.error {
                        ErrorBoxView(message: err, soft: true)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            DashedLine()

            VStack(alignment: .leading, spacing: 8) {
                if backend == "VietTiny" {
                    VoiceMenuView()
                } else {
                    Text(sayVoice != nil ? "Giọng macOS: \(sayVoice!)" : "Chưa có giọng macOS cho \(tgt?.native ?? "ngôn ngữ này")")
                        .font(uiFont(12))
                        .foregroundColor(Palette.ink2)
                        .padding(.vertical, 2)
                }
                TextEntryView(placeholder: "Gõ văn bản đích để đọc…", text: $targetBox.value) {
                    let text = targetBox.value
                    targetBox.value = ""
                    model.submitTarget(text)
                }
                Text("Nhập ở bước 3 → chỉ chạy TTS, đọc thẳng văn bản đích")
                    .font(uiFont(11))
                    .foregroundColor(Palette.ink4)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if !ttsReady {
                StageNoteView(
                    text: backend == "VietTiny"
                        ? "Chưa có VietTiny-TTS — mở Models để tải."
                        : "macOS chưa cài giọng đọc cho ngôn ngữ này — bản dịch sẽ chỉ hiện chữ.",
                    warn: true
                )
            }
        }
        .stageCard()
    }
}
