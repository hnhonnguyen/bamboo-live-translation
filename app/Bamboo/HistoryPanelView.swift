import SwiftUI

struct HistoryPanelView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var confirmClear = StateBox(false)

    var body: some View {
        let entries = model.historyEntries
        let draftOnly = model.liveActive && !model.currentLiveSessionHasJobs

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "clock")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(Palette.ink3)
                    Text(L("Lịch sử"))
                        .font(uiFont(14, .semibold))
                        .foregroundColor(Palette.ink)
                    Text("\(entries.count)")
                        .font(uiFont(11.5, .semibold))
                        .foregroundColor(Palette.ink3)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Palette.neutralFill)
                        .clipShape(Capsule())
                }
                Spacer()
                if !entries.isEmpty {
                    if confirmClear.value {
                        Button(L("Xác nhận xoá?")) {
                            confirmClear.value = false
                            model.clearHistory()
                        }
                        .font(uiFont(12.5, .semibold))
                        .foregroundColor(Palette.red)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                    } else {
                        Button(L("Xoá hết")) {
                            confirmClear.value = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                                confirmClear.value = false
                            }
                        }
                        .font(uiFont(12.5, .semibold))
                        .foregroundColor(Palette.ink3)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Rectangle().fill(Palette.divider).frame(height: 1)

            ScrollView {
                LazyVStack(spacing: 3) {
                    if draftOnly {
                        LiveHistoryRow(partial: model.livePartial)
                    }
                    if entries.isEmpty && !draftOnly {
                        emptyState
                    }
                    ForEach(entries) { entry in
                        Group {
                            switch entry {
                            case .session(let group):
                                SessionHistoryCard(group: group, selected: entry.id == model.activeEntryId)
                            case .job(let job):
                                HistoryRowView(job: job, selected: entry.id == model.activeEntryId)
                            }
                        }
                        .onTapGesture {
                            model.newSessionDraft = false
                            model.pinnedId = entry.id
                        }
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 336)
        .frame(maxHeight: .infinity)
        .liquidGlassCard(radius: 28)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            BambooIllustration()
                .frame(width: 120, height: 96)
                .padding(.bottom, 6)
            Text(L("Chưa có lượt dịch nào."))
                .font(uiFont(13.5, .semibold))
                .foregroundColor(Palette.ink2)
            Text(L("Mỗi câu bạn nói, mỗi tệp hay văn bản gửi đi sẽ được lưu tại đây kèm đủ 3 bước."))
                .font(uiFont(12))
                .lineSpacing(2.5)
                .foregroundColor(Palette.ink3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 230)
        }
        .padding(.top, 30)
        .padding(.bottom, 26)
        .padding(.horizontal, 12)
    }
}

/// Small decorative bamboo drawing for the empty history state.
struct BambooIllustration: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width
            let h = size.height
            // ground
            ctx.fill(Path(ellipseIn: CGRect(x: w * 0.18, y: h * 0.86, width: w * 0.64, height: h * 0.1)), with: .color(Palette.line))
            let stalks: [(CGFloat, CGFloat, CGFloat, CGFloat, UInt32)] = [
                (0.33, 0.085, 0.24, 0.86, 0xCFE5C2),
                (0.50, 0.095, 0.12, 0.86, 0xB7D9A4),
                (0.68, 0.085, 0.32, 0.86, 0xCFE5C2),
            ]
            for (cx, sw, top, bottom, color) in stalks {
                let rect = CGRect(x: w * (cx - sw / 2), y: h * top, width: w * sw, height: h * (bottom - top))
                ctx.fill(Path(roundedRect: rect, cornerRadius: w * sw * 0.5), with: .color(Color(hex: color)))
                // nodes
                var y = h * top + h * 0.16
                var i = 0
                while y < h * bottom - h * 0.08 {
                    let nr = CGRect(x: w * (cx - sw / 2 - 0.012), y: y, width: w * (sw + 0.024), height: h * 0.032)
                    ctx.fill(Path(roundedRect: nr, cornerRadius: h * 0.016), with: .color(Color(hex: 0x7FAE72)))
                    y += h * (0.17 + (i % 2 == 0 ? 0 : 0.025))
                    i += 1
                }
            }
            // leaves
            func leaf(_ x: CGFloat, _ y: CGFloat, _ len: CGFloat, _ angle: CGFloat, _ width: CGFloat, _ color: UInt32) {
                let origin = CGPoint(x: w * x, y: h * y)
                var p = Path()
                let steps = 16
                var pts: [CGPoint] = []
                for i in 0...steps {
                    let t = CGFloat(i) / CGFloat(steps)
                    let ww = sin(.pi * t) * width
                    let px = origin.x + cos(angle) * len * w - sin(angle) * ww * w
                    let py = origin.y + sin(angle) * len * h + cos(angle) * ww * h
                    pts.append(CGPoint(x: px, y: py))
                }
                for i in stride(from: steps, through: 0, by: -1) {
                    let t = CGFloat(i) / CGFloat(steps)
                    let ww = sin(.pi * t) * width
                    let px = origin.x + cos(angle) * len * w + sin(angle) * ww * w
                    let py = origin.y + sin(angle) * len * h - cos(angle) * ww * h
                    pts.append(CGPoint(x: px, y: py))
                }
                p.addLines(pts)
                p.closeSubpath()
                ctx.fill(p, with: .color(Color(hex: color)))
            }
            leaf(0.50, 0.12, 0.34, -2.45, 0.085, 0x9CCC86)
            leaf(0.505, 0.12, 0.30, -0.65, 0.08, 0x7FBF6B)
            leaf(0.33, 0.235, 0.26, -2.6, 0.07, 0x9CCC86)
            leaf(0.68, 0.315, 0.24, -0.45, 0.07, 0x7FBF6B)
        }
    }
}

struct LiveHistoryRow: View {
    let partial: String

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "mic.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Palette.red)
                .frame(width: 30, height: 30)
                .background(Palette.red.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(partial.isEmpty ? L("Đang nghe…") : partial)
                    .font(partial.isEmpty ? uiFont(13.5, .semibold) : serifFont(14.5))
                    .italic(partial.isEmpty ? false : true)
                    .lineSpacing(3)
                    .foregroundColor(partial.isEmpty ? Palette.ink : Palette.ink2)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(L("Phiên trực tiếp · câu sẽ tự chốt khi ngắt hơi"))
                    .font(uiFont(12))
                    .foregroundColor(Palette.ink3)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .glassInset(radius: 16, tint: Palette.red.opacity(0.08), border: Palette.insetBorder)
    }
}

/// One live listening session in the history: its full transcript with one sentence per line.
struct SessionHistoryCard: View {
    @EnvironmentObject var model: AppModel
    let group: SessionGroup
    let selected: Bool
    @StateObject private var hovering = StateBox(false)

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: iconName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(iconColor)
                    .frame(width: 26, height: 26)
                    .background(iconBg)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(L(group.sourceLabel))
                            .font(uiFont(12.5, .semibold))
                            .foregroundColor(Palette.ink)
                            .lineLimit(1)
                        if group.active {
                            HStack(spacing: 4) {
                                Circle().fill(Palette.redBright).frame(width: 5, height: 5)
                                Text(L("trực tiếp"))
                                    .font(uiFont(10.5, .semibold))
                                    .foregroundColor(Palette.red)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Palette.red.opacity(0.14))
                            .clipShape(Capsule())
                        } else if group.finalizing {
                            Text(L("Đang hoàn thiện…"))
                                .font(uiFont(10.5, .semibold))
                                .foregroundColor(Palette.amber)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Palette.amber.opacity(0.16))
                                .clipShape(Capsule())
                        }
                    }
                    Text("\(model.langCodeLabel(group.srcLang)) → \(model.langCodeLabel(group.tgtLang)) · \(formatTimeOfDay(group.startedAt)) · \(L10n.sentenceCount(group.count))")
                        .font(uiFont(10.5, .medium))
                        .foregroundColor(Palette.ink3)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                if hovering.value && !group.active {
                    Button {
                        model.deleteSession(group.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(Palette.red)
                            .frame(width: 24, height: 24)
                            .background(Palette.red.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(L("Xoá cả phiên này"))
                }
            }

            // Full transcript of the session — one sentence per line.
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(transcriptLines.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 5) {
                        if let time = line.time {
                            Text(time)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundColor(Palette.ink4)
                                .monospacedDigit()
                                .padding(.top, 2.5)
                                .frame(width: 32, alignment: .leading)
                        }
                        if let speaker = line.speaker {
                            HStack(spacing: 2) {
                                Image(systemName: "person.fill")
                                    .font(.system(size: 7.5, weight: .bold))
                                Text("\(speaker)")
                                    .font(.system(size: 9, weight: .bold))
                                    .monospacedDigit()
                            }
                            .foregroundColor(speakerColor(speaker))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1.5)
                            .background(speakerColor(speaker).opacity(0.14), in: Capsule())
                            .padding(.top, 1.5)
                            .help(L("Người nói {0}", speaker))
                        }
                        Text(line.text)
                            .font(serifFont(13.5))
                            .lineSpacing(2.5)
                            .foregroundColor(selected ? Palette.ink : Palette.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                }
                if group.active {
                    HStack(alignment: .top, spacing: 6) {
                        PulsingDot()
                            .scaleEffect(0.7)
                            .frame(width: 10, height: 14)
                        Text(model.livePartial.isEmpty ? L("Đang nghe…") : model.livePartial)
                            .font(model.livePartial.isEmpty ? uiFont(12.5) : serifFont(13.5))
                            .italic(!model.livePartial.isEmpty)
                            .lineSpacing(2.5)
                            .foregroundColor(model.livePartial.isEmpty ? Palette.ink3 : Palette.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 2)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? Palette.selectionFill : (group.active ? Palette.red.opacity(0.07) : (hovering.value ? Palette.hoverFill : Color.clear)))
        )
        .overlay(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Palette.green2)
                    .frame(width: 3, height: 30)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? Palette.selectionBorder : (group.active ? Palette.red.opacity(0.22) : Color.clear), lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering.value = $0 }
    }

    private var transcriptLines: [(time: String?, speaker: Int?, text: String)] {
        let showSpeakers = Set(group.jobs.compactMap { $0.speaker }).count > 1
        var lines: [(time: String?, speaker: Int?, text: String)] = []
        for job in group.jobs {
            let cues = (job.source_cues ?? []).sorted { $0.start_ms < $1.start_ms }
            if !cues.isEmpty {
                for c in cues where !c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let s = max(0, c.start_ms)
                    let compact = String(format: "%02d:%02d", s / 60_000, (s % 60_000) / 1_000)
                    let speaker = showSpeakers ? (c.speaker ?? job.speaker) : nil
                    lines.append((compact, speaker, c.text))
                }
            } else if !job.asr.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append((nil, nil, job.asr.text))
            }
        }
        return lines
    }

    private var iconName: String {
        switch group.source {
        case "mic": return "mic.fill"
        case "system": return "display"
        default: return "clock"
        }
    }

    private var iconColor: Color {
        switch group.source {
        case "mic": return Palette.greenDeep
        case "system": return Palette.violet
        default: return Palette.ink2
        }
    }

    private var iconBg: Color {
        switch group.source {
        case "mic": return Palette.green.opacity(0.16)
        case "system": return Palette.violet.opacity(0.16)
        default: return Palette.neutralFill
        }
    }
}

struct HistoryRowView: View {
    @EnvironmentObject var model: AppModel
    let job: Job
    let selected: Bool
    @StateObject private var hovering = StateBox(false)

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(iconColor)
                .frame(width: 30, height: 30)
                .background(iconBg)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(uiFont(13.5, .semibold))
                    .foregroundColor(Palette.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if !subtitleText.isEmpty {
                    Text(subtitleText)
                        .font(uiFont(12.5))
                        .foregroundColor(job.mt.status == .error ? Palette.red : Palette.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                HStack(spacing: 8) {
                    Text("\(model.langCodeLabel(job.src_lang)) → \(model.langCodeLabel(job.tgt_lang))")
                        .font(uiFont(10.5, .medium))
                        .tracking(0.3)
                        .foregroundColor(Palette.ink3)
                    Text(formatTimeOfDay(job.created_at))
                        .font(uiFont(10.5, .medium))
                        .foregroundColor(Palette.ink3)
                    Spacer(minLength: 0)
                    statusDots
                }
                .padding(.top, 3)
            }

            if hovering.value {
                Button {
                    model.deleteJob(job.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Palette.red)
                        .frame(width: 24, height: 24)
                        .background(Palette.red.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Xoá"))
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? Palette.selectionFill : (hovering.value ? Palette.hoverFill : Color.clear))
        )
        .overlay(alignment: .leading) {
            if selected {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Palette.green2)
                    .frame(width: 3, height: 28)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(selected ? Palette.selectionBorder : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onHover { hovering.value = $0 }
    }

    private var iconName: String {
        switch job.source {
        case "mic": return "mic.fill"
        case "system": return "display"
        case "file": return "waveform"
        default: return "paperplane.fill"
        }
    }

    private var iconColor: Color {
        switch job.source {
        case "mic": return Palette.greenDeep
        case "system": return Palette.violet
        case "file": return Palette.blue
        default: return Palette.amber
        }
    }

    private var iconBg: Color {
        switch job.source {
        case "mic": return Palette.green.opacity(0.16)
        case "system": return Palette.violet.opacity(0.16)
        case "file": return Palette.blue.opacity(0.14)
        default: return Palette.amber.opacity(0.18)
        }
    }

    private var titleText: String {
        if job.input_step == 3 { return job.mt.text.isEmpty ? L("Văn bản đích") : job.mt.text }
        if !job.asr.text.isEmpty { return job.asr.text }
        if job.asr.status == .error { return L("Không nhận dạng được") }
        if job.asr.status == .running { return L("Đang nhận dạng…") }
        return L(job.source_label)
    }

    private var subtitleText: String {
        if job.input_step == 3 { return L("Đọc trực tiếp văn bản đích") }
        if !job.mt.text.isEmpty { return job.mt.text }
        if job.mt.status == .error { return L(job.mt.error ?? "Lỗi dịch") }
        if job.mt.status == .running { return L("Đang dịch…") }
        if job.mt.status == .pending { return L("Chờ dịch…") }
        return ""
    }

    private var statusDots: some View {
        HStack(spacing: 4) {
            dot(job.asr.status)
            dot(job.mt.status)
            dot(job.tts.status)
        }
    }

    private func dot(_ s: StepStatus) -> some View {
        Circle()
            .fill(color(for: s))
            .frame(width: 6, height: 6)
    }

    private func color(for s: StepStatus) -> Color {
        switch s {
        case .done: return Palette.green2
        case .input: return Palette.blue
        case .running, .pending: return Palette.amber
        case .error: return Palette.red
        case .skipped: return Palette.ink4
        }
    }
}
