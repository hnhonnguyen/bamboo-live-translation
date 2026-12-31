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
        case "file": return "waveform"
        default: return "text.alignleft"
        }
    }

    private func sourceColor(_ source: String) -> Color {
        switch source {
        case "mic": return Palette.greenDeep
        case "file": return Palette.blue
        default: return Palette.amber
        }
    }

    private func sourceBg(_ source: String) -> Color {
        switch source {
        case "mic": return Palette.greenSoft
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
                            Text("Dừng mic")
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
                                ProgressView().controlSize(.small).scaleEffect(0.7)
                            } else {
                                Image(systemName: "mic.fill").font(.system(size: 12.5, weight: .semibold))
                            }
                            Text(model.liveStarting ? "Đang mở mic…" : "Nói vào mic")
                        }
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(micBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .shadow(color: model.canLive ? Palette.green.opacity(0.35) : .clear, radius: 6, x: 0, y: 4)
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(model.liveStarting || !model.canLive)
                    .help(model.liveDisabledReason ?? "Bắt đầu dịch trực tiếp từ micro (⌘⇧M)")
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

    private var micBackground: LinearGradient {
        if !model.canLive || model.liveStarting {
            return LinearGradient(colors: [Color(hex: 0xC8D2CB), Color(hex: 0xC8D2CB)], startPoint: .top, endPoint: .bottom)
        }
        return LinearGradient(colors: [Color(hex: 0x238A58), Color(hex: 0x1C7350)], startPoint: .top, endPoint: .bottom)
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
