import SwiftUI

struct SettingsDrawerView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var confirmClear = StateBox(false)
    @StateObject private var tempDraft = StateBox(0.7)

    var body: some View {
        DrawerContainer(
            width: 460,
            title: "Cài đặt",
            subtitle: "Bamboo Live Translation v\(model.version)",
            onClose: { model.drawer = nil },
            trailing: { EmptyView() }
        ) {
            VStack(alignment: .leading, spacing: 22) {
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
        Rectangle().fill(Palette.line).frame(height: 1)
    }

    // MARK: - TTS

    private var ttsSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: "Đọc thành tiếng", detail: "VietTiny · macOS say")
                .padding(.bottom, 2)
            rowDivider()
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tự động đọc bản dịch")
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text("Phát âm thanh ngay khi dịch xong (kể cả câu mới trong phiên mic).")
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
                    Text("Bật đọc thành tiếng (TTS)")
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text("Tắt để chỉ dùng nhận dạng + dịch, tiết kiệm CPU.")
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
        }
    }

    // MARK: - Live

    private var liveSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: "Phiên trực tiếp", detail: "TinyASR streaming")
                .padding(.bottom, 2)
            rowDivider()
            VStack(alignment: .leading, spacing: 10) {
                Text("Beam của lượt đọc lại toàn ngữ cảnh")
                    .font(uiFont(13.5, .semibold))
                    .foregroundColor(Palette.ink)
                Text("1 = nhanh nhất (greedy), 4 = cân bằng (mặc định), 8 = chính xác nhất nhưng tốn CPU hơn. Chữ hiện trực tiếp luôn dùng greedy.")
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
                                        .fill(model.settings.live_beam == beam ? Color.white : Color.clear)
                                )
                                .shadow(color: model.settings.live_beam == beam ? .black.opacity(0.12) : .clear, radius: 2, x: 0, y: 1)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Color(hex: 0x1B2A22, opacity: 0.06))
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
            .padding(.vertical, 11)
            rowDivider()
        }
    }

    // MARK: - MT

    private var mtSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            DrawerSectionTitle(title: "Dịch", detail: "Hy-MT2")
                .padding(.bottom, 2)
            rowDivider()
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 4) {
                    Text("Nhiệt độ (temperature): ")
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text(String(format: "%.2f", tempDraft.value))
                        .font(uiFont(13.5, .semibold))
                        .monospacedDigit()
                        .foregroundColor(Palette.greenDeep)
                }
                Text("Khuyến nghị 0.70 của Tencent. Giảm về 0.2–0.4 nếu muốn bản dịch ổn định, ít sáng tạo.")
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
                    Text("Độ dài tối đa mỗi lượt dịch")
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text("Giới hạn token sinh ra cho mỗi đoạn (64–4096).")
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
            DrawerSectionTitle(title: "Dữ liệu", detail: "Lưu trên máy")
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
                .background(Color(hex: 0x1B2A22, opacity: 0.05))
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .padding(.vertical, 10)
            rowDivider()
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Xoá toàn bộ lịch sử")
                        .font(uiFont(13.5, .semibold))
                        .foregroundColor(Palette.ink)
                    Text("Xoá các lượt dịch đã lưu và tệp âm thanh đã tạo.")
                        .font(uiFont(12))
                        .foregroundColor(Palette.ink3)
                }
                Spacer(minLength: 8)
                if confirmClear.value {
                    MiniButton(title: "Xác nhận xoá", kind: .danger) {
                        confirmClear.value = false
                        model.clearHistory()
                    }
                } else {
                    MiniButton(title: "Xoá", systemImage: "trash") {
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
