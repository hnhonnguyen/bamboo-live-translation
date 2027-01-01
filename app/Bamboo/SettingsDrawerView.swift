import SwiftUI

struct SettingsDrawerView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var confirmClear = StateBox(false)
    @StateObject private var tempDraft = StateBox(0.7)

    var body: some View {
        DrawerContainer(
            width: 460,
            title: L("Cài đặt"),
            subtitle: "Bamboo Live Translation v\(model.version)",
            onClose: { model.drawer = nil },
            trailing: { EmptyView() }
        ) {
            VStack(alignment: .leading, spacing: 22) {
                languageSection
                themeSection
                ttsSection
                liveSection
                mtSection
                dataSection
            }
        }
        .onAppear { tempDraft.value = model.settings.mt_temperature }
        .onChange(of: model.settings.mt_temperature) { _, newValue in
            tempDraft.value = newValue
        }
    }

    private func rowDivider() -> some View {
        Rectangle().fill(Palette.divider).frame(height: 1)
    }

    // MARK: - Language

    private var languageSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: L("Ngôn ngữ giao diện"), detail: L("Tiếng Việt · English"))
                .padding(.bottom, 2)
            rowDivider()
            HStack(spacing: 8) {
                languageCard(code: "vi", name: "Tiếng Việt")
                languageCard(code: "en", name: "English")
            }
            .padding(.vertical, 12)
            rowDivider()
        }
    }

    private func languageCard(code: String, name: String) -> some View {
        let selected = model.settings.ui_language == code
        return Button {
            model.update { $0.ui_language = code }
        } label: {
            HStack(spacing: 7) {
                Text(code.uppercased())
                    .font(uiFont(9.5, .bold))
                    .foregroundColor(selected ? Palette.greenDeep : Palette.ink3)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background((selected ? Palette.green.opacity(0.18) : Palette.neutralFill), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                Text(name)
                    .font(uiFont(13.5, .semibold))
            }
            .foregroundColor(selected ? Palette.greenDeep : Palette.ink2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .glassInset(
                radius: 13,
                tint: selected ? Palette.green.opacity(0.18) : Palette.insetFill,
                border: selected ? Palette.green.opacity(0.42) : Palette.insetBorder
            )
        }
        .buttonStyle(PressableStyle())
        .help(L("Đổi ngôn ngữ hiển thị của ứng dụng"))
    }

    // MARK: - Theme

    private var themeSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: L("Giao diện"), detail: L("Sáng · Tối · Trong suốt"))
                .padding(.bottom, 2)
            rowDivider()
            HStack(spacing: 8) {
                ForEach(AppTheme.allCases) { theme in
                    themeCard(theme)
                }
            }
            .padding(.vertical, 12)
            Text(L("**Trong suốt** dùng cửa sổ kính thật, thấy desktop phía sau và tự theo chế độ Sáng/Tối của macOS."))
                .font(uiFont(11.5))
                .lineSpacing(2)
                .foregroundColor(Palette.ink3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 12)
            rowDivider()
        }
    }

    private func themeCard(_ theme: AppTheme) -> some View {
        let selected = model.theme == theme
        return Button {
            model.update { $0.theme = theme.rawValue }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: theme.icon)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(height: 20)
                Text(theme.title)
                    .font(uiFont(12.5, .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(theme.subtitle)
                    .font(uiFont(10.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .opacity(selected ? 0.85 : 0.75)
            }
            .foregroundColor(selected ? Palette.greenDeep : Palette.ink2)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .padding(.horizontal, 4)
            .glassInset(
                radius: 14,
                tint: selected ? Palette.green.opacity(0.18) : Palette.insetFill,
                border: selected ? Palette.green.opacity(0.42) : Palette.insetBorder
            )
        }
        .buttonStyle(PressableStyle())
        .help(theme == .glass ? L("Cửa sổ trong suốt, thấy desktop phía sau") : L("Giao diện {0}", L(theme.title).lowercased()))
    }

    // MARK: - TTS

    private var ttsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: L("Đọc thành tiếng"), detail: "VietTiny · macOS say")
                .padding(.bottom, 2)
            rowDivider()
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Tự động đọc bản dịch"))
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text(L("Phát âm thanh ngay khi dịch xong (kể cả câu mới trong phiên mic)."))
                        .font(uiFont(12))
                        .lineSpacing(2)
                        .foregroundColor(Palette.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                ToggleSwitchView(isOn: model.settings.auto_speak) { v in
                    model.update { $0.auto_speak = v }
                }
            }
            .padding(.vertical, 11)
            rowDivider()
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Bật đọc thành tiếng (TTS)"))
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text(L("Tắt để chỉ dùng nhận dạng + dịch, tiết kiệm CPU."))
                        .font(uiFont(12))
                        .lineSpacing(2)
                        .foregroundColor(Palette.ink3)
                }
                Spacer(minLength: 8)
                ToggleSwitchView(isOn: model.settings.tts_enabled) { v in
                    model.update { $0.tts_enabled = v }
                }
            }
            .padding(.vertical, 11)
            rowDivider()
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Giọng đọc riêng theo người nói"))
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text(L("Phiên có 2 người nói sẽ được đọc bằng giọng khác nhau cho từng người (khi hoàn thiện phiên)."))
                        .font(uiFont(12))
                        .lineSpacing(2)
                        .foregroundColor(Palette.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                ToggleSwitchView(isOn: model.settings.tts_multi_voice) { v in
                    model.update { $0.tts_multi_voice = v }
                }
            }
            .padding(.vertical, 11)
            .opacity(model.settings.tts_enabled ? 1 : 0.55)
            if model.settings.tts_enabled && model.settings.tts_multi_voice {
                VStack(alignment: .leading, spacing: 9) {
                    Text(L("Giọng cho từng người nói"))
                        .font(uiFont(13, .semibold))
                        .foregroundColor(Palette.ink)
                    HStack(spacing: 9) {
                        SpeakerVoicePicker(speaker: 1)
                        SpeakerVoicePicker(speaker: 2)
                    }
                    Text(L("Chỉ áp dụng cho phiên hoàn thiện có 2 người nói (VietTiny-TTS). Với giọng hệ thống macOS, app tự chọn giọng khác nếu có."))
                        .font(uiFont(11.5))
                        .lineSpacing(2)
                        .foregroundColor(Palette.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 11)
            }
            rowDivider()
        }
    }

    // MARK: - Live

    private var liveSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: L("Phiên trực tiếp"), detail: "TinyASR streaming")
                .padding(.bottom, 2)
            rowDivider()
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Beam của lượt đọc lại toàn ngữ cảnh"))
                    .font(uiFont(13.5, .semibold))
                    .foregroundColor(Palette.ink)
                Text(L("1 = nhanh nhất (greedy), 4 = cân bằng (mặc định), 8 = chính xác nhất nhưng tốn CPU hơn. Chữ hiện trực tiếp luôn dùng greedy."))
                    .font(uiFont(12))
                    .lineSpacing(2)
                    .foregroundColor(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 4) {
                    ForEach([1, 2, 4, 6, 8], id: \.self) { beam in
                        Button {
                            model.update { $0.live_beam = beam }
                        } label: {
                            Text("\(beam)")
                                .font(uiFont(13, .semibold))
                                .foregroundColor(model.settings.live_beam == beam ? Palette.greenDeep : Palette.ink2)
                                .frame(minWidth: 42)
                                .padding(.vertical, 6)
                                .padding(.horizontal, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(model.settings.live_beam == beam ? Palette.selectedPill : Color.clear)
                                )
                                .shadow(color: model.settings.live_beam == beam ? Palette.shadow : .clear, radius: 2, x: 0, y: 1)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Palette.insetFillStrong, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .padding(.vertical, 11)
            rowDivider()
        }
    }

    // MARK: - MT

    private var mtSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: L("Dịch"), detail: "Hy-MT2")
                .padding(.bottom, 2)
            rowDivider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text(L("Nhiệt độ (temperature): "))
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text(String(format: "%.2f", tempDraft.value))
                        .font(uiFont(13.5, .semibold))
                        .monospacedDigit()
                        .foregroundColor(Palette.greenDeep)
                }
                Text(L("Khuyến nghị 0.70 của Tencent. Giảm về 0.2–0.4 nếu muốn bản dịch ổn định, ít sáng tạo."))
                    .font(uiFont(12))
                    .lineSpacing(2)
                    .foregroundColor(Palette.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                Slider(value: $tempDraft.value, in: 0...1.2, step: 0.05) { editing in
                    if !editing {
                        let v = tempDraft.value
                        model.update { $0.mt_temperature = v }
                    }
                }
                .tint(Palette.green2)
            }
            .padding(.vertical, 11)
            rowDivider()
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Độ dài tối đa mỗi lượt dịch"))
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text(L("Giới hạn token sinh ra cho mỗi đoạn (64–4096)."))
                        .font(uiFont(12))
                        .foregroundColor(Palette.ink3)
                }
                Spacer(minLength: 8)
                Stepper(value: Binding(
                    get: { model.settings.max_new_tokens },
                    set: { v in model.update { $0.max_new_tokens = min(4096, max(64, v)) } }
                ), in: 64...4096, step: 64) {
                    Text("\(model.settings.max_new_tokens)")
                        .font(uiFont(13.5, .semibold))
                        .monospacedDigit()
                        .foregroundColor(Palette.ink)
                        .frame(minWidth: 44, alignment: .trailing)
                }
                .fixedSize()
            }
            .padding(.vertical, 11)
            rowDivider()
        }
    }

    // MARK: - Data

    private var dataSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: L("Dữ liệu"), detail: L("Lưu trên máy"))
                .padding(.bottom, 2)
            rowDivider()
            Text(model.dataDir)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(Palette.ink2)
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .glassInset(radius: 12, tint: Palette.insetFill, border: Palette.insetBorder)
                .padding(.vertical, 10)
            rowDivider()
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Xoá toàn bộ lịch sử"))
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text(L("Xoá các lượt dịch đã lưu và tệp âm thanh đã tạo."))
                        .font(uiFont(12))
                        .foregroundColor(Palette.ink3)
                }
                Spacer(minLength: 8)
                if confirmClear.value {
                    MiniButton(title: L("Xác nhận xoá"), kind: .danger) {
                        confirmClear.value = false
                        model.clearHistory()
                    }
                } else {
                    MiniButton(title: L("Xoá"), systemImage: "trash") {
                        confirmClear.value = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                            confirmClear.value = false
                        }
                    }
                }
            }
            .padding(.vertical, 11)
            rowDivider()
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
