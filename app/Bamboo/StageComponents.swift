import SwiftUI

// MARK: - Stage header

struct StageHeaderView: View {
    @EnvironmentObject var model: AppModel
    var icon: String = "waveform"
    let title: String
    let subtitle: String
    var copyText: String = ""
    var copyLabel: String = ""

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(Palette.greenDeep)
                .frame(width: 28, height: 28)
                .background(Palette.green.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(uiFont(15.5, .semibold))
                    .foregroundColor(Palette.ink)
                Text(subtitle)
                    .font(uiFont(12))
                    .foregroundColor(Palette.ink3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 4)
            if !copyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    model.copyText(copyText, label: copyLabel)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(Palette.ink3)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(L("Sao chép"))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }
}

// MARK: - Step content

struct OriginTag: View {
    let text: String
    var dim: Bool = false

    var body: some View {
        Text(text.uppercased())
            .font(uiFont(10.5, .bold))
            .tracking(0.8)
            .foregroundColor(dim ? Palette.ink3 : Palette.amber)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(dim ? Palette.neutralFill : Palette.amber.opacity(0.16), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct ErrorBoxView: View {
    let message: String
    var soft: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .semibold))
                .padding(.top, 1)
            Text(message)
                .font(uiFont(12.8))
                .lineSpacing(2.5)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
        }
        .foregroundColor(soft ? Palette.red.opacity(0.85) : Palette.red)
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .glassInset(radius: 13, tint: Palette.red.opacity(soft ? 0.07 : 0.11), border: Palette.red.opacity(0.20))
    }
}

struct StepContentView: View {
    let step: StepView
    let empty: String
    var keepTextInError: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch step.status {
            case .running, .pending:
                if step.text.isEmpty {
                    HStack(spacing: 9) {
                        ProgressView().controlSize(.small).scaleEffect(0.85)
                        Text(step.status == .pending ? L("Đang chờ…") : L("Đang xử lý…"))
                            .font(uiFont(13.5))
                            .foregroundColor(Palette.ink2)
                    }
                    .padding(.vertical, 4)
                } else {
                    StreamingText(text: step.text)
                }
            case .done:
                if step.text.isEmpty {
                    Text(empty).placeholderStyle()
                } else {
                    BodyText(text: step.text)
                }
            case .input:
                OriginTag(text: L("Văn bản nhập tay"))
                BodyText(text: step.text)
            case .error:
                if keepTextInError, !step.text.isEmpty {
                    BodyText(text: step.text, dim: true)
                }
                ErrorBoxView(message: L(step.error ?? "Có lỗi xảy ra"))
            case .skipped:
                Text(empty).placeholderStyle()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BodyText: View {
    let text: String
    var dim: Bool = false

    var body: some View {
        Text(text)
            .font(serifFont(17))
            .lineSpacing(4.5)
            .foregroundColor(dim ? Palette.ink2.opacity(0.72) : Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StreamingText: View {
    let text: String

    var body: some View {
        // Static caret (no repeatForever animation: perpetual animations keep SwiftUI's display link busy).
        (Text(text) + Text(" ▌").foregroundColor(Palette.green2.opacity(0.8)))
            .font(serifFont(17))
            .lineSpacing(4.5)
            .foregroundColor(Palette.ink)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension Text {
    func placeholderStyle() -> some View {
        self
            .font(uiFont(13.5))
            .lineSpacing(3)
            .foregroundColor(Palette.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct StageNoteView: View {
    let text: String
    var warn: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            if warn {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.top, 1.5)
            }
            Text(text)
                .font(uiFont(11.5))
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundColor(warn ? Palette.amber : Palette.ink3)
        .padding(.horizontal, 16)
        .padding(.bottom, 12)
    }
}

// MARK: - Live draft

struct LiveDraftView: View {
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
                ScrollView {
                    VStack(alignment: .leading, spacing: 5) {
                        if !model.livePartialTranslation.isEmpty {
                            BodyText(text: model.livePartialTranslation)
                        }
                        Text(model.livePartial)
                            .font(serifFont(14.5))
                            .lineSpacing(3)
                            .foregroundColor(Palette.ink2.opacity(0.85))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxHeight: 132)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .glassInset(radius: 16, tint: Palette.red.opacity(0.08), border: Palette.insetBorder)
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }
}

struct PulsingDot: View {
    var body: some View {
        // Static recording indicator (kept cheap: no perpetual animation while listening).
        ZStack {
            Circle()
                .stroke(Palette.redBright.opacity(0.35), lineWidth: 2)
                .frame(width: 13, height: 13)
            Circle()
                .fill(Palette.redBright)
                .frame(width: 8, height: 8)
        }
        .frame(width: 14, height: 14)
    }
}

/// Observes only `LiveMeter` so level updates redraw just the bars.
struct LiveLevelMeter: View {
    @ObservedObject var meter: LiveMeter
    var body: some View {
        LevelMeterView(level: meter.level)
    }
}

struct LevelMeterView: View {
    let level: Float

    var body: some View {
        let v = min(1.0, pow(max(0, level) * 9.0, 0.7))
        let factors: [Float] = [0.35, 0.7, 1.0, 0.8, 0.5, 0.65, 0.4]
        HStack(alignment: .center, spacing: 3) {
            ForEach(Array(factors.enumerated()), id: \.offset) { idx, f in
                Capsule()
                    .fill(LinearGradient(colors: [Palette.redBright, Color(hex: 0xEE9C63)], startPoint: .top, endPoint: .bottom))
                    .frame(width: 3, height: 20)
                    .scaleEffect(x: 1, y: max(0.18, CGFloat(v * f)), anchor: .center)
            }
        }
        .frame(height: 20)
        .animation(.linear(duration: 0.09), value: level)
    }
}

// MARK: - Text entry (steps 2 & 3)

struct TextEntryView: View {
    let placeholder: String
    @Binding var text: String
    let onSubmit: () -> Void

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(uiFont(13.5))
                .foregroundColor(Palette.ink)
                .padding(.vertical, 6)
                .onSubmit(onSubmit)
            Button(action: onSubmit) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
                    .liquidGlassRounded(
                        radius: 11,
                        tint: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Palette.neutralFillStrong : Palette.greenFill,
                        interactive: true
                    )
            }
            .buttonStyle(PressableStyle())
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .help(L("Gửi (Enter)"))
        }
        .padding(.leading, 12)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .glassInset(radius: 15, tint: Palette.insetFillStrong, border: Palette.insetBorder)
    }
}

// MARK: - Voice picker

struct VoiceMenuView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var open = StateBox(false)

    var body: some View {
        HStack(spacing: 8) {
            Text(L("GIỌNG"))
                .font(uiFont(11, .bold))
                .tracking(0.8)
                .foregroundColor(Palette.ink3)
            Button {
                open.value.toggle()
            } label: {
                HStack(spacing: 6) {
                    if let v = model.voice(model.settings.voice) {
                        Text(model.voiceCaption(v))
                            .font(uiFont(12.5, .medium))
                            .foregroundColor(Palette.ink2)
                            .lineLimit(1)
                    } else {
                        Text(L("Chọn giọng"))
                            .font(uiFont(12.5, .medium))
                            .foregroundColor(Palette.ink2)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(Palette.ink3)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .glassInset(radius: 11, tint: Palette.insetFill, border: Palette.insetBorder)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .popover(isPresented: $open.value, arrowEdge: .top) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(model.voices) { v in
                            Button {
                                open.value = false
                                model.setVoice(v.id)
                            } label: {
                                HStack(spacing: 8) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(v.name)
                                            .font(uiFont(13, .semibold))
                                            .foregroundColor(Palette.ink)
                                        Text(model.voiceMeta(v))
                                            .font(uiFont(11))
                                            .foregroundColor(Palette.ink3)
                                    }
                                    Spacer(minLength: 8)
                                    if v.id == model.settings.voice {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundColor(Palette.green)
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(v.id == model.settings.voice ? Palette.green.opacity(0.16) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(8)
                }
                .frame(width: 250, height: 360)
            }
        }
    }
}

// MARK: - Per-speaker voice picker

/// Compact voice picker for Speaker 1/2 used in the TTS settings section.
struct SpeakerVoicePicker: View {
    @EnvironmentObject var model: AppModel
    let speaker: Int
    @StateObject private var open = StateBox(false)

    private var currentId: String { model.effectiveSpeakerVoice(speaker) }

    var body: some View {
        Button {
            open.value.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text(L("Người nói {0}", speaker))
                        .font(uiFont(10.5, .bold))
                }
                .foregroundColor(speakerColor(speaker))
                HStack(spacing: 4) {
                    if let v = model.voice(currentId) {
                        Text(v.name)
                            .font(uiFont(12.5, .semibold))
                            .foregroundColor(Palette.ink)
                            .lineLimit(1)
                        Text(model.voiceGenderLabel(v.gender))
                            .font(uiFont(10))
                            .foregroundColor(Palette.ink3)
                            .lineLimit(1)
                    } else {
                        Text(L("Chọn giọng"))
                            .font(uiFont(12.5, .semibold))
                            .foregroundColor(Palette.ink2)
                    }
                    Spacer(minLength: 2)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(Palette.ink3)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassInset(radius: 12, tint: Palette.insetFill, border: Palette.insetBorder)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("Chọn giọng đọc cho người nói {0}", speaker))
        .popover(isPresented: $open.value, arrowEdge: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(model.voices) { v in
                        Button {
                            open.value = false
                            model.setSpeakerVoice(speaker, v.id)
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(v.name)
                                        .font(uiFont(13, .semibold))
                                        .foregroundColor(Palette.ink)
                                    Text(model.voiceMeta(v))
                                        .font(uiFont(11))
                                        .foregroundColor(Palette.ink3)
                                }
                                Spacer(minLength: 8)
                                if v.id == currentId {
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(Palette.green)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(v.id == currentId ? Palette.green.opacity(0.16) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
            .frame(width: 250, height: 360)
        }
    }
}

// MARK: - TTS player

struct TtsPlayerView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var player: AudioPlayer
    let job: Job

    var body: some View {
        let playing = player.playingJobId == job.id
        let total = (playing && player.durationMs > 0) ? player.durationMs : Double(job.tts.duration_ms)
        let pos = playing ? min(player.positionMs, total) : 0
        let progress = total > 0 ? min(1, max(0, pos / total)) : 0

        HStack(spacing: 12) {
            Button {
                player.toggle(job: job)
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
            .help(playing ? L("Dừng") : L("Nghe lại"))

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
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 10, weight: .medium))
                        Text(voiceCaption)
                            .lineLimit(1)
                    }
                    .font(uiFont(11.5))
                    .foregroundColor(Palette.ink3)
                }
            }

            Button {
                model.exportEntry(.job(job), kind: .translatedAudio)
            } label: {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Palette.ink3)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Lưu tệp WAV"))
        }
        .padding(12)
        .glassInset(radius: 16, tint: Palette.green.opacity(0.08), border: Palette.insetBorder)
    }

    private var voiceCaption: String {
        job.tts.voice ?? "—"
    }
}

// MARK: - Session translation lines (step 2 for a whole live session)

/// One sentence of a live session in the "Dịch" card.
struct SessionTranslationLine: View {
    let job: Job

    var body: some View {
        switch job.mt.status {
        case .done, .input:
            if !job.mt.text.isEmpty {
                BodyText(text: job.mt.text)
            }
        case .running:
            if job.mt.text.isEmpty {
                waiting(L("Đang dịch…"))
            } else {
                StreamingText(text: job.mt.text)
            }
        case .pending:
            waiting(L("Chờ dịch…"))
        case .error:
            if !job.mt.text.isEmpty {
                BodyText(text: job.mt.text, dim: true)
            }
            ErrorBoxView(message: L(job.mt.error ?? "Lỗi dịch"))
        case .skipped:
            EmptyView()
        }
    }

    private func waiting(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).scaleEffect(0.75)
            Text(text)
                .font(uiFont(13))
                .foregroundColor(Palette.ink3)
        }
        .frame(height: 24)
    }
}

// MARK: - Playback speed control (step 3)

/// Speed of the synthesized speech; applies immediately, even to the sentence currently being read.
struct SpeedControlView: View {
    @EnvironmentObject var model: AppModel
    static let minSpeed = 0.25
    static let maxSpeed = 3.0
    static let step = 0.25

    private var speedBinding: Binding<Double> {
        Binding(
            get: { Self.snapped(model.settings.tts_speed) },
            set: { raw in
                let v = Self.snapped(raw)
                guard abs(model.settings.tts_speed - v) > 0.001 else { return }
                model.update { $0.tts_speed = v }
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L("TỐC ĐỘ"))
                    .font(uiFont(11, .bold))
                    .tracking(0.7)
                    .foregroundColor(Palette.ink3)
                Spacer(minLength: 4)
                Text(Self.label(model.settings.tts_speed))
                    .font(uiFont(12, .bold))
                    .monospacedDigit()
                    .foregroundColor(Palette.greenDeep)
            }
            Slider(value: speedBinding, in: Self.minSpeed...Self.maxSpeed, step: Self.step)
                .tint(Palette.green2)
                .controlSize(.small)
            SpeedTickMarks(speed: model.settings.tts_speed)
        }
        .help(L("Tốc độ đọc của giọng TTS (0.25×–3×, mốc 0.25×) — đổi được ngay cả khi đang phát, áp dụng cho cả hàng đợi"))
    }

    static func snapped(_ v: Double) -> Double {
        let clamped = min(maxSpeed, max(minSpeed, v))
        let steps = (clamped - minSpeed) / step
        return minSpeed + steps.rounded() * step
    }

    static func label(_ v: Double) -> String {
        let snapped = Self.snapped(v)
        if abs(snapped - snapped.rounded()) < 0.001 {
            return "\(Int(snapped.rounded()))×"
        }
        if abs(snapped * 10 - (snapped * 10).rounded()) < 0.001 {
            return String(format: "%.1f×", snapped)
        }
        return String(format: "%.2f×", snapped)
    }
}

/// Snap-point ticks aligned under the speed slider (0.25× … 3× in 0.25× increments).
struct SpeedTickMarks: View {
    let speed: Double

    var body: some View {
        GeometryReader { geo in
            let minV = SpeedControlView.minSpeed
            let maxV = SpeedControlView.maxSpeed
            let step = SpeedControlView.step
            let inset: CGFloat = 7
            let usable = max(1, geo.size.width - inset * 2)
            let count = Int(round((maxV - minV) / step)) + 1
            let current = SpeedControlView.snapped(speed)
            ZStack(alignment: .topLeading) {
                ForEach(0..<count, id: \.self) { i in
                    let v = minV + Double(i) * step
                    let x = inset + usable * CGFloat((v - minV) / (maxV - minV))
                    let major = abs(v - 1.0) < 0.001 || abs(v - 2.0) < 0.001
                    let active = abs(v - current) < 0.001
                    Capsule()
                        .fill(active ? Palette.greenDeep : (major ? Palette.green2.opacity(0.85) : Palette.ink3.opacity(0.35)))
                        .frame(width: 2, height: active || major ? 6 : 4)
                        .position(x: x, y: 3)
                }
            }
        }
        .frame(height: 7)
    }
}
