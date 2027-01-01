import SwiftUI

// MARK: - Board

struct StageBoardView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        // While a new live session has not committed its first sentence yet, the board shows a fresh
        // "listening" state (live draft row) instead of the previous history entry.
        let draftOnly = (model.liveActive && !model.currentLiveSessionHasJobs) || model.newSessionDraft
        let entry: HistoryEntry? = draftOnly ? nil : model.activeEntry
        VStack(spacing: 10) {
            JobBarView(entry: entry, draftOnly: draftOnly)
            HStack(alignment: .top, spacing: 12) {
                // Steps 1 + 2 share ONE pane: newest sentence appended at the bottom, translation above, original below.
                DialoguePaneView(entry: entry, draftOnly: draftOnly)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                AudioPaneView(entry: entry, draftOnly: draftOnly)
                    .frame(width: 356)
                    .frame(maxHeight: .infinity)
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
            .stroke(Palette.dashLine, style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
        }
        .frame(height: 1)
    }
}

extension View {
    /// Native Liquid Glass stage panel (red-tinted while a live session is running).
    func stageCard(live: Bool = false) -> some View {
        self
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .liquidGlassCard(radius: 28, tint: live ? Palette.red.opacity(0.07) : nil)
    }
}

// MARK: - Job bar

struct JobBarView: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry?
    var draftOnly: Bool = false

    var body: some View {
        Group {
            if draftOnly {
                let liveDraft = model.liveActive
                bar(
                    source: model.inputSourceKind,
                    label: liveDraft ? model.inputSourceJobLabel : L("Phiên mới"),
                    time: UInt64(Date().timeIntervalSince1970 * 1000),
                    live: liveDraft,
                    srcLang: model.settings.source_lang,
                    tgtLang: model.settings.target_lang,
                    count: nil,
                    deleteHelp: "",
                    onDelete: nil
                )
            } else {
            switch entry {
            case .job(let job)?:
                bar(
                    source: job.source,
                    label: job.source_label,
                    time: job.created_at,
                    live: job.live,
                    srcLang: job.src_lang,
                    tgtLang: job.tgt_lang,
                    count: nil,
                    deleteHelp: L("Xoá mục này"),
                    onDelete: { model.deleteJob(job.id) }
                )
            case .session(let group)?:
                bar(
                    source: group.source,
                    label: group.sourceLabel,
                    time: group.startedAt,
                    live: group.active,
                    srcLang: group.srcLang,
                    tgtLang: group.tgtLang,
                    count: group.count,
                    deleteHelp: L("Xoá cả phiên này"),
                    onDelete: { model.deleteSession(group.id) },
                    finalizing: group.finalizing
                )
            case nil:
                Text(L("Chưa có lượt dịch nào — hãy bắt đầu ở bất kỳ bước nào bên dưới."))
                    .font(uiFont(12.5))
                    .foregroundColor(Palette.ink3)
                    .frame(maxWidth: .infinity)
            }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .liquidGlassCard(radius: 22)
        .padding(.horizontal, 2)
    }

    private func bar(
        source: String,
        label: String,
        time: UInt64,
        live: Bool,
        srcLang: String,
        tgtLang: String,
        count: Int?,
        deleteHelp: String,
        onDelete: (() -> Void)?,
        finalizing: Bool = false
    ) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: sourceIcon(source))
                    .font(.system(size: 10.5, weight: .semibold))
                Text(L(label))
                    .lineLimit(1)
            }
            .font(uiFont(12, .semibold))
            .foregroundColor(sourceColor(source))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(sourceBg(source))
            .clipShape(Capsule())

            Text(formatTimeOfDay(time))
                .font(uiFont(12))
                .foregroundColor(Palette.ink3)

            if let count, count > 0 {
                Text(L10n.sentenceCount(count))
                    .font(uiFont(11.5, .semibold))
                    .foregroundColor(Palette.ink2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Palette.neutralFill)
                    .clipShape(Capsule())
            }

            if live {
                Text(L("trực tiếp"))
                    .font(uiFont(11, .semibold))
                    .foregroundColor(Palette.red)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Palette.red.opacity(0.14))
                    .clipShape(Capsule())
            }

            if finalizing {
                Text(L("Đang hoàn thiện…"))
                    .font(uiFont(11, .semibold))
                    .foregroundColor(Palette.amber)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Palette.amber.opacity(0.16))
                    .clipShape(Capsule())
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                Text(model.langName(srcLang))
                Image(systemName: "arrow.right")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(Palette.ink4)
                Text(model.langName(tgtLang))
            }
            .font(uiFont(12.5, .medium))
            .foregroundColor(Palette.ink2)
            .lineLimit(1)

            if let onDelete {
                ExportMenuButton(entry: entry)

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Palette.ink3)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(deleteHelp)
            }
        }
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
        case "mic": return Palette.green.opacity(0.16)
        case "system": return Palette.violet.opacity(0.16)
        case "file": return Palette.blue.opacity(0.14)
        default: return Palette.amber.opacity(0.18)
        }
    }
}

// MARK: - Dialogue pane (steps 1 + 2 in ONE pane: translation on top, original sentence below)

struct DialoguePaneView: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry?
    var draftOnly: Bool = false
    @StateObject private var sourceBox = StateBox("")

    private var job: Job? { entry?.job }
    private var session: SessionGroup? { entry?.session }
    private var rows: [Job] { draftOnly ? [] : (session?.jobs ?? (job.map { [$0] } ?? [])) }

    /// Show the live "in-progress utterance" row at the bottom while listening.
    private var showDraft: Bool {
        if draftOnly { return model.liveActive }
        if let session { return session.active }
        return model.liveActive && !model.currentLiveSessionHasJobs
    }

    private var srcCode: String { draftOnly ? model.settings.source_lang : (session?.srcLang ?? job?.src_lang ?? model.settings.source_lang) }
    private var tgtCode: String { draftOnly ? model.settings.target_lang : (session?.tgtLang ?? job?.tgt_lang ?? model.settings.target_lang) }
    private var srcNative: String { model.langName(srcCode) }
    private var tgtNative: String { model.langName(tgtCode) }

    private var copyOriginal: String { rows.map { $0.asr.text }.filter { !$0.isEmpty }.joined(separator: "\n") }
    private var copyTranslation: String { rows.map { $0.mt.text }.filter { !$0.isEmpty }.joined(separator: "\n") }

    private var emptyText: String {
        if draftOnly && model.liveActive { return "" }
        if session != nil { return L("Phiên nghe này chưa có câu nào.") }
        if model.liveActive { return L("Đang nghe — câu đầu tiên sẽ hiện ngay khi bạn ngắt hơi.") }
        return L("Chưa có gì — hãy nói vào mic, chọn âm thanh máy, thả tệp, hoặc gõ văn bản nguồn bên dưới.")
    }

    /// Changes whenever the list content grows → auto-scroll to the newest sentence at the bottom.
    private var scrollKey: String {
        let last = rows.last
        return "\(entry?.id ?? "-")|\(rows.count)|\(model.livePartial.count)|\(model.livePartialTranslation.count)|\(showDraft ? 1 : 0)|\(last?.mt.text.count ?? 0)|\(last?.mt.status.rawValue ?? "-")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header

            InputSourcePicker()
                .padding(.horizontal, 16)
                .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if rows.isEmpty && !showDraft {
                            Text(emptyText).placeholderStyle()
                        }
                        ForEach(Array(rows.enumerated()), id: \.element.id) { idx, j in
                            DialogueRow(job: j, index: idx + 1, showIndex: session != nil)
                            if idx < rows.count - 1 || showDraft {
                                DashedLine().opacity(0.55)
                            }
                        }
                        if showDraft {
                            LiveDraftRow()
                        }
                        Color.clear.frame(height: 1).id("dialogue-bottom")
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 4)
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onChange(of: scrollKey) { _, _ in
                        withAnimation(.easeOut(duration: 0.16)) {
                            proxy.scrollTo("dialogue-bottom", anchor: .bottom)
                        }
                    }
                    .onAppear {
                        proxy.scrollTo("dialogue-bottom", anchor: .bottom)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            DashedLine()

            footer

            if !model.liveActive, let reason = model.liveDisabledReason {
                StageNoteView(text: reason, warn: true)
            }
        }
        .stageCard(live: session?.active ?? model.liveActive)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "waveform")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Palette.greenDeep)
                .frame(width: 28, height: 28)
                .background(Palette.green.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(L("Nghe & Dịch"))
                    .font(uiFont(15.5, .semibold))
                    .foregroundColor(Palette.ink)
                Text("TinyASR → Hy-MT2 · \(srcNative) → \(tgtNative)")
                    .font(uiFont(12))
                    .foregroundColor(Palette.ink3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if !copyTranslation.isEmpty {
                Button {
                    model.copyText(copyTranslation, label: L("Bản dịch"))
                } label: {
                    copyIcon("character.bubble")
                }
                .buttonStyle(.plain)
                .help(L("Sao chép bản dịch"))
            }
            if !copyOriginal.isEmpty {
                Button {
                    model.copyText(copyOriginal, label: L("Bản gốc"))
                } label: {
                    copyIcon("text.alignleft")
                }
                .buttonStyle(.plain)
                .help(L("Sao chép bản gốc"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private func copyIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(Palette.ink3)
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
    }

    // MARK: footer (live controls + step-2 text input)

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                liveButton
                fileButton
            }
            TextEntryView(placeholder: L("Gõ văn bản nguồn để dịch…"), text: $sourceBox.value) {
                let text = sourceBox.value
                sourceBox.value = ""
                model.submitSource(text)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder private var liveButton: some View {
        if model.liveActive {
            Button {
                model.stopLive()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "stop.fill").font(.system(size: 10.5, weight: .bold))
                    Text(isSystem ? L("Dừng nghe") : L("Dừng mic"))
                }
                .font(uiFont(13.5, .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .liquidGlassRounded(radius: 16, tint: Palette.redFill, interactive: true)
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
                        Image(systemName: isSystem ? "display" : "mic.fill")
                            .font(.system(size: 12.5, weight: .semibold))
                    }
                    Text(liveButtonTitle)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .font(uiFont(13.5, .semibold))
                .foregroundColor(model.canLive && !model.liveStarting ? .white : Palette.ink3)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .liquidGlassRounded(radius: 16, tint: model.canLive && !model.liveStarting ? accentColor : Palette.neutralFillStrong, interactive: true)
            }
            .buttonStyle(PressableStyle())
            .disabled(model.liveStarting || !model.canLive)
            .opacity(model.liveStarting ? 0.8 : 1)
            .help(model.liveDisabledReason ?? L("Bắt đầu một phiên nghe mới (⌘⇧M)"))
        }
    }

    private var fileButton: some View {
        Button {
            model.pickFile()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "waveform").font(.system(size: 12.5, weight: .medium))
                Text(L("Tệp âm thanh"))
            }
            .font(uiFont(13.5, .semibold))
            .foregroundColor(model.liveActive ? Palette.ink3.opacity(0.5) : Palette.ink2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .liquidGlassRounded(radius: 16, interactive: true)
        }
        .buttonStyle(PressableStyle())
        .disabled(model.liveActive)
        .opacity(model.liveActive ? 0.55 : 1)
        .help(L("Chọn tệp âm thanh (hoặc kéo thả vào cửa sổ)"))
    }

    private var isSystem: Bool { model.inputSourceKind == "system" }
    private var accentColor: Color { isSystem ? Palette.violetFill : Palette.greenFill }

    private var liveButtonTitle: String {
        if model.liveStarting {
            return isSystem ? L("Đang kết nối…") : L("Đang mở mic…")
        }
        if isSystem {
            return L("Bắt đầu nghe")
        }
        return L("Nói vào mic")
    }

}

/// One sentence pair: translation on top (the output), the original sentence below. Both stream as they arrive.
struct DialogueRow: View {
    @EnvironmentObject var model: AppModel
    let job: Job
    let index: Int
    let showIndex: Bool

    private var timeRange: (Int, Int)? {
        guard let cues = job.source_cues, !cues.isEmpty else { return nil }
        let sorted = cues.sorted { $0.start_ms < $1.start_ms }
        guard let first = sorted.first else { return nil }
        let start = max(0, first.start_ms)
        let end = max(start + 1, sorted.map(\.end_ms).max() ?? start)
        return (start, end)
    }

    private var speaker: Int? { model.visibleSpeaker(for: job) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if showIndex || timeRange != nil || speaker != nil {
                HStack(spacing: 6) {
                    if showIndex {
                        Text("\(index)")
                            .font(uiFont(10.5, .bold))
                            .foregroundColor(Palette.ink3)
                            .frame(minWidth: 14, alignment: .leading)
                    }
                    if let speaker {
                        HStack(spacing: 3) {
                            Image(systemName: "person.fill")
                                .font(.system(size: 8, weight: .bold))
                            Text(L("Người nói {0}", speaker))
                                .font(uiFont(9.5, .semibold))
                        }
                        .foregroundColor(speakerColor(speaker))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(speakerColor(speaker).opacity(0.15), in: Capsule())
                        .help(L("Người nói {0}", speaker))
                    }
                    if let range = timeRange {
                        HStack(spacing: 4) {
                            Image(systemName: "clock")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text("\(srtTime(range.0)) --> \(srtTime(range.1))")
                                .monospacedDigit()
                        }
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundColor(Palette.ink4)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Palette.neutralFill, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                    }
                }
            }
            translationLine
            originalLine
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var translationLine: some View {
        switch job.mt.status {
        case .done:
            if job.mt.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("—").font(serifFont(17)).foregroundColor(Palette.ink3)
            } else {
                BodyText(text: job.mt.text)
            }
        case .input:
            VStack(alignment: .leading, spacing: 6) {
                OriginTag(text: job.input_step == 3 ? L("Văn bản đích nhập tay") : L("Văn bản nguồn nhập tay"))
                BodyText(text: job.mt.text)
            }
        case .running:
            if job.mt.text.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).scaleEffect(0.78)
                    Text(L("Đang dịch…")).font(uiFont(13.5)).foregroundColor(Palette.ink3)
                }
                .frame(height: 24)
            } else {
                StreamingText(text: job.mt.text)
            }
        case .pending:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).scaleEffect(0.78)
                Text(L("Chờ dịch…")).font(uiFont(13.5)).foregroundColor(Palette.ink3)
            }
            .frame(height: 24)
        case .error:
            if !job.mt.text.isEmpty {
                BodyText(text: job.mt.text, dim: true)
            }
            ErrorBoxView(message: L(job.mt.error ?? "Lỗi dịch"))
        case .skipped:
            if job.input_step == 3 {
                Text(L("Bỏ qua — chỉ đọc thành tiếng bên phải.")).placeholderStyle()
            }
        }
    }

    @ViewBuilder private var originalLine: some View {
        switch job.asr.status {
        case .done:
            if !job.asr.text.isEmpty {
                originalText(job.asr.text)
            }
        case .input:
            VStack(alignment: .leading, spacing: 3) {
                Text(L("VĂN BẢN NGUỒN"))
                    .font(uiFont(9.5, .bold))
                    .tracking(0.8)
                    .foregroundColor(Palette.ink3)
                originalText(job.asr.text)
            }
        case .running:
            if job.asr.text.isEmpty {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small).scaleEffect(0.72)
                    Text(L("Đang nhận dạng…")).font(uiFont(12.5)).foregroundColor(Palette.ink3)
                }
            } else {
                originalText(job.asr.text)
            }
        case .pending:
            HStack(spacing: 7) {
                ProgressView().controlSize(.small).scaleEffect(0.72)
                Text(L("Chờ nhận dạng…")).font(uiFont(12.5)).foregroundColor(Palette.ink3)
            }
        case .error:
            ErrorBoxView(message: L(job.asr.error ?? "Lỗi nhận dạng"))
        case .skipped:
            if job.input_step == 3 {
                Text(L("Không có câu gốc — đầu vào là văn bản đích."))
                    .font(uiFont(11.5))
                    .foregroundColor(Palette.ink4)
            }
        }
    }

    private func originalText(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            if showIndex && timeRange == nil && speaker == nil {
                Text("\(index)")
                    .font(uiFont(10.5, .bold))
                    .foregroundColor(Palette.ink3)
                    .frame(minWidth: 16, alignment: .leading)
                    .padding(.top, 3)
            }
            if let detected = job.detected_lang, !detected.isEmpty {
                Text(model.langName(detected))
                    .font(uiFont(10, .semibold))
                    .foregroundColor(Palette.greenDeep)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Palette.green.opacity(0.16))
                    .clipShape(Capsule())
                    .fixedSize()
                    .padding(.top, 2)
            }
            Text(text)
                .font(serifFont(14.5))
                .lineSpacing(3)
                .foregroundColor(Palette.ink2.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The utterance currently being spoken: source text streams here, at the bottom of the pane.
struct LiveDraftRow: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                PulsingDot()
                Text(L("ĐANG NGHE…"))
                    .font(uiFont(11.5, .bold))
                    .tracking(0.7)
                    .foregroundColor(Palette.red)
                if let code = model.livePartialLang, !model.livePartial.isEmpty {
                    Text(model.langName(code))
                        .font(uiFont(10, .semibold))
                        .foregroundColor(Palette.greenDeep)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Palette.green.opacity(0.16))
                        .clipShape(Capsule())
                }
                Spacer(minLength: 4)
                LiveLevelMeter(meter: model.meter)
            }
            if let hint = model.systemAudioHint {
                HStack(alignment: .top, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.top, 1.5)
                    Text(hint)
                        .font(uiFont(11.5))
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundColor(Palette.amber)
            }
            if model.livePartial.isEmpty {
                Text(model.inputSourceKind == "system"
                    ? L("Đang phát video hoặc cuộc họp — câu hoàn chỉnh sẽ tự động được dịch và đọc.")
                    : L("Nói vào micro — câu hoàn chỉnh sẽ tự động được dịch và đọc."))
                    .font(uiFont(12.8))
                    .lineSpacing(2)
                    .foregroundColor(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    if !model.livePartialTranslation.isEmpty {
                        BodyText(text: model.livePartialTranslation)
                    }
                    Text(model.livePartial)
                        .font(serifFont(14.5))
                        .lineSpacing(3)
                        .foregroundColor(Palette.ink2.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassInset(radius: 16, tint: Palette.red.opacity(0.08), border: Palette.insetBorder)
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
            Text(L("NGUỒN NGHE"))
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
                    Text(L("Micro"))
                }
                .font(uiFont(12, .semibold))
                .foregroundColor(isMic ? Palette.greenDeep : Palette.ink2)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .glassInsetCapsule(
                    tint: isMic ? Palette.green.opacity(0.20) : Palette.insetFillStrong,
                    border: isMic ? Palette.green.opacity(0.35) : Palette.insetBorder
                )
            }
            .buttonStyle(PressableStyle())
            .disabled(locked)
            .help(L("Nghe từ micro của máy"))

            // Computer audio (all, or one app)
            Button {
                apps.value = SystemAudioCapture.availableApps()
                open.value = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: isMic ? "display" : "speaker.wave.2.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text(isMic ? L("Âm thanh máy") : model.inputSourceCaption)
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
                .glassInsetCapsule(
                    tint: isMic ? Palette.insetFillStrong : Palette.violet.opacity(0.20),
                    border: isMic ? Palette.insetBorder : Palette.violet.opacity(0.35)
                )
            }
            .buttonStyle(PressableStyle())
            .disabled(locked)
            .help(L("Nghe âm thanh phát ra từ máy (họp, YouTube…) hoặc từ một ứng dụng"))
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
                        title: L("Toàn bộ âm thanh máy"),
                        subtitle: L("Mọi âm thanh phát ra từ máy, trừ âm thanh của Bamboo"),
                        selected: current == .systemAll
                    ) {
                        onPick(.systemAll)
                    }

                    if !apps.isEmpty {
                        Text(L("ỨNG DỤNG ĐANG PHÁT ÂM THANH"))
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
                                subtitle: app.isPlaying ? L("Chỉ nghe âm thanh từ ứng dụng này") : L("Ứng dụng đang mở âm thanh"),
                                selected: current == .systemApp(app)
                            ) {
                                onPick(.systemApp(app))
                            }
                        }
                    } else {
                        Text(L("Chưa có ứng dụng nào đang phát âm thanh. Hãy mở video hoặc cuộc họp rồi mở lại menu này."))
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

            Text(L("Apple không cho phép chọn từng cửa sổ — chỉ theo ứng dụng."))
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
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(enabled ? (selected ? Palette.violet : Palette.ink2) : Palette.ink4)
                    .frame(width: 26, height: 26)
                    .background(
                        (enabled && selected ? Palette.violet.opacity(0.18) : Palette.neutralFill),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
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
                    .fill(selected ? Palette.violet.opacity(0.12) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }
}

// MARK: - Export popover (audio gốc / audio lồng tiếng / SRT; realtime hoặc sync SRT)

struct ExportMenuButton: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry?
    @StateObject private var open = StateBox(false)

    var body: some View {
        if let entry {
            Button {
                open.value.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 10.5, weight: .semibold))
                    Text(L("Xuất")).font(uiFont(12, .semibold))
                    Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .bold)).opacity(0.65)
                }
                .foregroundColor(Palette.ink2)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .liquidGlassCapsule(interactive: true)
            }
            .buttonStyle(PressableStyle())
            .help(L("Xuất audio gốc, audio lồng tiếng và phụ đề SRT"))
            .popover(isPresented: $open.value, arrowEdge: .bottom) {
                ExportPopover(entry: entry) { kind, sync in
                    open.value = false
                    model.exportEntry(entry, kind: kind, sync: sync)
                }
            }
        }
    }
}

struct ExportPopover: View {
    let entry: HistoryEntry
    let onPick: (ExportKind, Bool) -> Void
    @StateObject private var syncMode = StateBox(false)

    var body: some View {
        let canSync = entry.session != nil && !entry.sourceCues.isEmpty
        // Finalized full-session TTS is always exported aligned to the original audio timeline.
        let forceSync = entry.session?.finalized == true
        let sync = canSync && (forceSync || syncMode.value)
        let sourceAudioOK = entry.canExportSourceAudio
        let ttsAudioOK: Bool = {
            guard let p = entry.ttsAudioPath else { return false }
            return FileManager.default.fileExists(atPath: p)
        }()
        let ttsDone: Bool = {
            if let job = entry.job { return job.tts.status == .done }
            return entry.session?.ttsAudioMs ?? 0 > 0
        }()
        let sourceCues = entry.sourceCues
        let ttsCues = entry.ttsCues
        let syncReady = sync && ttsDone && !ttsCues.isEmpty

        VStack(alignment: .leading, spacing: 2) {
            if canSync {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("KIỂU XUẤT BẢN DỊCH"))
                        .font(uiFont(10, .bold))
                        .tracking(0.9)
                        .foregroundColor(Palette.ink3)
                    HStack(spacing: 3) {
                        modePill("Realtime", selected: !sync, enabled: !forceSync) { syncMode.value = false }
                        modePill("Sync SRT", selected: sync) { syncMode.value = true }
                    }
                    .padding(3)
                    .background(Palette.neutralFill)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    Text(sync
                        ? L("Mỗi câu lồng tiếng đặt vào đúng mốc thời gian của câu gốc (đệm im lặng); SRT bản dịch dùng cùng mốc — khớp video / SRT gốc.")
                        : L("Giữ file realtime: các câu nối tiếp nhau như lúc phát; SRT bản dịch vẫn dùng mốc thời gian của audio gốc."))
                        .font(uiFont(11))
                        .lineSpacing(2)
                        .foregroundColor(Palette.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 6)
                Rectangle().fill(Palette.divider).frame(height: 1).padding(.horizontal, 6).padding(.bottom, 4)
            }

            Text(L("XUẤT AUDIO"))
                .font(uiFont(10, .bold))
                .tracking(0.9)
                .foregroundColor(Palette.ink3)
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 3)
            PopoverRow(
                icon: "waveform",
                title: L("Audio gốc"),
                subtitle: sourceAudioSubtitle,
                selected: false,
                enabled: sourceAudioOK
            ) { onPick(.sourceAudio, false) }
            PopoverRow(
                icon: "speaker.wave.2.fill",
                title: L("Audio lồng tiếng"),
                subtitle: audioSubtitle(ttsAudioOK: ttsAudioOK, sync: sync),
                selected: false,
                enabled: ttsAudioOK && (!sync || syncReady)
            ) { onPick(.translatedAudio, sync) }

            Text(L("PHỤ ĐỀ SRT"))
                .font(uiFont(10, .bold))
                .tracking(0.9)
                .foregroundColor(Palette.ink3)
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, 3)
            PopoverRow(
                icon: "captions.bubble",
                title: L("SRT audio gốc"),
                subtitle: sourceCues.isEmpty ? L("Không có mốc thời gian cho mục này") : L("{0} câu · bản phiên âm theo audio gốc", sourceCues.count),
                selected: false,
                enabled: !sourceCues.isEmpty
            ) { onPick(.sourceSrt, false) }
            PopoverRow(
                icon: "captions.bubble.fill",
                title: L("SRT audio lồng tiếng"),
                subtitle: srtSubtitle(ttsCues: ttsCues, sync: sync),
                selected: false,
                enabled: !ttsCues.isEmpty && (!sync || syncReady)
            ) { onPick(.translatedSrt, sync) }
        }
        .padding(8)
        .frame(width: 352)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func modePill(_ title: String, selected: Bool, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(uiFont(12, .semibold))
                .foregroundColor(selected ? Palette.greenDeep : Palette.ink2)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(selected ? Palette.selectedPill : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
    }

    private var sourceAudioSubtitle: String {
        if let session = entry.session {
            if session.active { return L("Phiên đang nghe — dừng phiên để hoàn tất bản ghi gốc") }
            if entry.sourceAudioPath == nil { return L("Không có bản ghi gốc cho phiên này") }
            return L("Bản ghi 16 kHz của phiên nghe (WAV)")
        }
        if entry.sourceAudioPath == nil { return L("Không có audio gốc cho lượt này") }
        return L("Tệp gốc bạn đã chọn (giữ nguyên định dạng)")
    }

    private func audioSubtitle(ttsAudioOK: Bool, sync: Bool) -> String {
        guard ttsAudioOK else { return L("Chưa có audio lồng tiếng") }
        if let job = entry.job {
            return L("Giọng đọc bản dịch (WAV 24 kHz · {0})", formatDuration(Double(job.tts.duration_ms)))
        }
        if sync {
            return L("Các câu đặt đúng mốc thời gian gốc — khớp video / SRT gốc")
        }
        return L("Một tệp WAV cho cả phiên · {0} · câu nối tiếp", formatDuration(entry.ttsAudioMs))
    }

    private func srtSubtitle(ttsCues: [Cue], sync: Bool) -> String {
        if ttsCues.isEmpty { return L("Chưa có phụ đề bản dịch") }
        if sync {
            return L("{0} câu · mốc thời gian gốc, khớp audio sync", ttsCues.count)
        }
        return L("{0} câu · bản dịch, mốc thời gian audio gốc", ttsCues.count)
    }
}

// MARK: - Audio pane (step 3)

struct AudioPaneView: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry?
    var draftOnly: Bool = false
    @StateObject private var targetBox = StateBox("")

    private var job: Job? { entry?.job }
    private var session: SessionGroup? { entry?.session }

    var body: some View {
        let tgtCode = session?.tgtLang ?? model.settings.target_lang
        let tgt = model.lang(tgtCode)
        let backend = tgt?.tts ?? "System"
        let sayVoice = model.sayVoiceFor(tgt)
        let ttsReady = backend == "VietTiny" ? model.ttsInstalled : (sayVoice != nil)
        let subtitle: String = {
            if backend == "VietTiny" { return "VietTiny-TTS · \(tgt.map { model.langName($0.code) } ?? "—")" }
            return L("Giọng hệ thống{0} · {1}", sayVoice.map { " · \($0)" } ?? "", tgt.map { model.langName($0.code) } ?? "—")
        }()

        VStack(alignment: .leading, spacing: 0) {
            StageHeaderView(icon: "speaker.wave.2.fill", title: L("Đọc thành tiếng"), subtitle: subtitle)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if draftOnly {
                        Text(model.liveActive ? L("Đang nghe…") : L("Chưa có giọng đọc")).placeholderStyle()
                    } else if let session {
                        if session.jobs.isEmpty {
                            Text(sessionEmptyText).placeholderStyle()
                        } else {
                            VStack(alignment: .leading, spacing: 8) {
                                if session.finalizing {
                                    HStack(spacing: 8) {
                                        ProgressView().controlSize(.small).scaleEffect(0.75)
                                        Text(L("Đang hoàn thiện bản dịch cuối…"))
                                            .font(uiFont(12.5))
                                            .foregroundColor(Palette.ink3)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                }
                                if let path = session.ttsAudioPath, session.ttsAudioMs > 0, FileManager.default.fileExists(atPath: path) {
                                    SessionAudioPlayerView(session: session, path: path)
                                }
                                let pending = session.jobs.filter { $0.tts.status == .pending || $0.tts.status == .running }.count
                                if pending > 0 {
                                    HStack(spacing: 8) {
                                        ProgressView().controlSize(.small).scaleEffect(0.75)
                                        Text(session.ttsAudioMs > 0 ? L("Đang đọc tiếp {0} câu còn lại…", pending) : L("Đang tạo giọng đọc…"))
                                            .font(uiFont(12.5))
                                            .foregroundColor(Palette.ink3)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                }
                                if session.ttsAudioMs <= 0 && pending == 0 {
                                    Text(session.jobs.contains(where: { $0.tts.status == .error }) ? L("Không tạo được giọng đọc") : L("Chưa có giọng đọc"))
                                        .font(uiFont(13.5))
                                        .foregroundColor(Palette.ink3)
                                }
                                ForEach(session.jobs.filter { $0.tts.status == .error }) { j in
                                    ErrorBoxView(message: L(j.tts.error ?? "Lỗi đọc thành tiếng"), soft: true)
                                }
                            }
                        }
                    } else if let job, job.tts.status == .done, job.audio_path != nil {
                        TtsPlayerView(job: job)
                    } else {
                        StepContentView(
                            step: StepView(status: job?.tts.status ?? .skipped, text: "", error: job?.tts.error.map { L($0) }),
                            empty: L("Chưa có giọng đọc")
                        )
                    }
                    if let job, job.tts.status == .done, let err = job.tts.error {
                        ErrorBoxView(message: L(err), soft: true)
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
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(L("Giọng riêng theo người nói"))
                                .font(uiFont(11.5, .medium))
                                .foregroundColor(Palette.ink2)
                            Spacer(minLength: 4)
                            ToggleSwitchView(isOn: model.settings.tts_multi_voice) { v in
                                model.update { $0.tts_multi_voice = v }
                            }
                        }
                        .help(L("Bật để tách tối đa 2 người nói và chọn giọng riêng cho từng người khi hoàn thiện phiên"))
                        if model.settings.tts_multi_voice {
                            HStack(spacing: 8) {
                                SpeakerVoicePicker(speaker: 1)
                                SpeakerVoicePicker(speaker: 2)
                            }
                        } else {
                            VoiceMenuView()
                        }
                    }
                } else {
                    Text(sayVoice != nil ? L("Giọng macOS: {0}", sayVoice!) : L("Chưa có giọng macOS cho {0}", tgt.map { model.langName($0.code) } ?? L("ngôn ngữ này")))
                        .font(uiFont(12))
                        .foregroundColor(Palette.ink2)
                        .padding(.vertical, 2)
                }
                SpeedControlView()
                TextEntryView(placeholder: L("Gõ văn bản đích để đọc…"), text: $targetBox.value) {
                    let text = targetBox.value
                    targetBox.value = ""
                    model.submitTarget(text)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if !ttsReady {
                StageNoteView(
                    text: backend == "VietTiny"
                        ? L("Chưa có VietTiny-TTS — mở Models để tải.")
                        : L("macOS chưa cài giọng đọc cho ngôn ngữ này — bản dịch sẽ chỉ hiện chữ."),
                    warn: true
                )
            }
        }
        .stageCard()
    }

    private var sessionEmptyText: String {
        L("Phiên nghe này chưa có câu nào.")
    }
}

/// Single audio player for a live session (one stitched WAV for all its sentences) + queue status.
struct SessionAudioPlayerView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: AudioPlayer
    let session: SessionGroup
    let path: String

    private var playerId: String { "session:\(session.id)" }

    var body: some View {
        let playing = player.playingJobId == playerId
        let total = max(session.ttsAudioMs, 1)
        let pos = playing ? min(player.filePositionMs, total) : 0
        let progress = min(1, max(0, pos / total))

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Button {
                    if playing {
                        player.stop()
                    } else {
                        player.play(url: URL(fileURLWithPath: path), jobId: playerId)
                    }
                } label: {
                    Image(systemName: playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 46, height: 46)
                        .background(playing ? Palette.greenFillDeep : Palette.greenFill)
                        .clipShape(Circle())
                        .shadow(color: Palette.green.opacity(0.35), radius: 6, x: 0, y: 4)
                }
                .buttonStyle(PressableStyle())
                .help(playing ? L("Dừng") : L("Nghe toàn bộ phiên (từ đầu)"))

                VStack(alignment: .leading, spacing: 7) {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Palette.neutralFillStrong)
                            Capsule()
                                .fill(LinearGradient(colors: [Palette.green2, Palette.bamboo], startPoint: .leading, endPoint: .trailing))
                                .frame(width: geo.size.width * CGFloat(progress))
                        }
                    }
                    .frame(height: 6)
                    .animation(.linear(duration: 0.1), value: progress)

                    HStack(spacing: 8) {
                        Text("\(formatDuration(pos)) / \(formatDuration(total))")
                            .font(uiFont(11.5))
                            .monospacedDigit()
                            .foregroundColor(Palette.ink2)
                        Spacer(minLength: 4)
                        HStack(spacing: 4) {
                            Image(systemName: "speaker.wave.2").font(.system(size: 10, weight: .medium))
                            Text(voiceName).lineLimit(1)
                        }
                        .font(uiFont(11.5))
                        .foregroundColor(Palette.ink3)
                    }
                }

                Button {
                    model.exportEntry(.session(session), kind: .translatedAudio)
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Palette.ink3)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Lưu WAV của cả phiên (realtime)"))
            }
            if playing, player.queuedCount > 0 {
                HStack(spacing: 5) {
                    Image(systemName: "list.bullet").font(.system(size: 10, weight: .semibold))
                    Text(L("Hàng đợi: còn {0} câu sẽ đọc tiếp", player.queuedCount))
                        .font(uiFont(11.5))
                }
                .foregroundColor(Palette.ink3)
                .padding(.leading, 2)
            }
        }
        .padding(12)
        .glassInset(radius: 16, tint: Palette.green.opacity(0.08), border: Palette.insetBorder)
    }

    private var voiceName: String {
        let names = Array(Set(session.jobs.compactMap { $0.tts.voice }.filter { !$0.isEmpty })).sorted()
        if names.count > 1 { return L("{0} giọng theo người nói", names.count) }
        if let v = model.voice(session.voice) { return v.name }
        return session.voice.isEmpty ? "—" : session.voice
    }
}
