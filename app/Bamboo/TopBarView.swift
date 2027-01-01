import SwiftUI

struct TopBarView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        ZStack {
            HStack(spacing: 12) {
                brand
                Spacer(minLength: 12)
                actions
            }
            langSwitch
        }
        .padding(.horizontal, 22)
        .padding(.top, 14)
        .padding(.bottom, 12)
    }

    private var brand: some View {
        Group {
            if model.theme.isClear {
                brandMark
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .liquidGlassCapsule(interactive: false)
            } else {
                brandMark
            }
        }
        .padding(.leading, 64)
        .frame(minWidth: 234, alignment: .leading)
    }

    private var brandMark: some View {
        HStack(spacing: 10) {
            LogoMark(size: 38)
            VStack(alignment: .leading, spacing: 2) {
                Text("Bamboo")
                    .font(displayFont(22, .bold))
                    .foregroundColor(Palette.ink)
                Text("LIVE TRANSLATION")
                    .font(uiFont(9.5, .semibold))
                    .tracking(1.6)
                    .foregroundColor(Palette.ink3)
            }
        }
    }

    private var langSwitch: some View {
        HStack(spacing: 6) {
            LangPicker(
                caption: L("NGUỒN"),
                current: model.lang(model.settings.source_lang),
                suffix: { $0.asr_pack == nil ? L(" (chỉ văn bản)") : "" },
                allowAuto: true,
                disabled: model.liveActive || model.liveStarting,
                onPick: { model.setSourceLang($0) }
            )
            Button {
                model.swapLangs()
            } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(Palette.greenDeep)
                    .frame(width: 34, height: 34)
                    .background(Palette.green.opacity(0.16), in: Circle())
            }
            .buttonStyle(PressableStyle())
            .disabled(model.liveActive || model.liveStarting || model.settings.source_lang == "auto")
            .opacity(model.liveActive || model.liveStarting || model.settings.source_lang == "auto" ? 0.45 : 1)
            .help(model.settings.source_lang == "auto" ? L("Không đảo chiều khi NGUỒN đang Tự động") : L("Đảo chiều dịch"))

            LangPicker(
                caption: L("ĐÍCH"),
                current: model.lang(model.settings.target_lang),
                suffix: { $0.tts == "System" ? L(" (giọng hệ thống)") : "" },
                allowAuto: false,
                disabled: model.liveActive || model.liveStarting,
                onPick: { model.setTargetLang($0) }
            )
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .liquidGlassCapsule(interactive: false)
        .opacity(model.liveActive ? 0.78 : 1)
        .help(model.liveActive ? L("Dừng mic trước khi đổi ngôn ngữ") : "")
    }

    private var actions: some View {
        LiquidGlassGroup(spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    model.newSession()
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(Palette.ink2)
                        .frame(width: 34, height: 34)
                        .liquidGlassRounded(radius: 17, interactive: true)
                }
                .buttonStyle(PressableStyle())
                .disabled(model.liveActive || model.liveStarting)
                .opacity(model.liveActive || model.liveStarting ? 0.45 : 1)
                .help(model.liveActive || model.liveStarting
                      ? L("Dừng phiên hiện tại trước khi tạo phiên mới")
                      : L("Phiên mới (⌘⇧N)"))

                Button {
                    model.toggleHistory()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "clock")
                            .font(.system(size: 12.5, weight: .medium))
                        Text(L("Lịch sử")).font(uiFont(13, .semibold))
                        Text("\(model.historyEntries.count)")
                            .font(uiFont(11, .semibold))
                            .foregroundColor(model.showHistory ? Palette.greenDeep : Palette.ink3)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Palette.neutralFill, in: Capsule())
                    }
                    .foregroundColor(model.showHistory ? Palette.greenDeep : Palette.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .liquidGlassCapsule(tint: model.showHistory ? Palette.green.opacity(0.20) : nil, interactive: true)
                    .fixedSize(horizontal: true, vertical: false)
                }
                .buttonStyle(PressableStyle())
                .help(L("Hiện / ẩn lịch sử (⌘⇧H)"))

                Button {
                    model.toggleDrawer(.models)
                } label: {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(model.coreReady ? Palette.green : Palette.amber)
                            .frame(width: 7, height: 7)
                        Text(model.coreReady ? L("Sẵn sàng") : L("Thiếu model"))
                            .font(uiFont(12.5, .semibold))
                            .foregroundColor(model.coreReady ? Palette.green : Palette.amber)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .liquidGlassCapsule(tint: model.coreReady ? Palette.green.opacity(0.16) : Palette.amber.opacity(0.20), interactive: true)
                }
                .buttonStyle(PressableStyle())
                .help(L("Quản lý model"))

                Button {
                    model.toggleDrawer(.models)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "shippingbox")
                            .font(.system(size: 13, weight: .medium))
                        Text("Models").font(uiFont(13, .semibold))
                    }
                    .foregroundColor(Palette.ink2)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .liquidGlassCapsule(interactive: true)
                }
                .buttonStyle(PressableStyle())

                Button {
                    model.toggleDrawer(.settings)
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(Palette.ink2)
                        .frame(width: 34, height: 34)
                        .liquidGlassRounded(radius: 17, interactive: true)
                }
                .buttonStyle(PressableStyle())
                .help(L("Cài đặt (⌘,)"))
            }
        }
        .frame(minWidth: 170, alignment: .trailing)
    }
}

/// Language selector with a popover list (avoids the macOS `Menu` label quirks).
struct LangPicker: View {
    @EnvironmentObject var model: AppModel
    let caption: String
    let current: Lang?
    let suffix: (Lang) -> String
    var allowAuto: Bool = false
    let disabled: Bool
    let onPick: (String) -> Void
    @StateObject private var open = StateBox(false)

    var body: some View {
        Button {
            open.value.toggle()
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(caption)
                    .font(uiFont(9.5, .bold))
                    .tracking(1.1)
                    .foregroundColor(Palette.ink3)
                HStack(spacing: 6) {
                    Text(current.map { model.langName($0.code) } ?? "—")
                        .font(uiFont(14.5, .semibold))
                        .foregroundColor(Palette.ink)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(Palette.ink3)
                }
            }
            .frame(width: 138, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .popover(isPresented: $open.value, arrowEdge: .bottom) {
            LangListPopover(currentCode: current?.code, suffix: suffix, allowAuto: allowAuto) { code in
                open.value = false
                onPick(code)
            }
        }
    }
}

struct LangListPopover: View {
    @EnvironmentObject var model: AppModel
    let currentCode: String?
    let suffix: (Lang) -> String
    var allowAuto: Bool = false
    let onPick: (String) -> Void

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 1) {
                if allowAuto {
                    Button {
                        onPick("auto")
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "wand.and.stars")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(Palette.greenDeep)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(L("Tự động"))
                                    .font(uiFont(13.5, .semibold))
                                    .foregroundColor(Palette.ink)
                                Text(L("Nhận diện ngôn ngữ theo từng câu — trộn nhiều thứ tiếng"))
                                    .font(uiFont(11))
                                    .foregroundColor(Palette.ink3)
                            }
                            Spacer(minLength: 8)
                            if currentCode == "auto" {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Palette.green)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(currentCode == "auto" ? Palette.green.opacity(0.16) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.vertical, 4)
                }
                ForEach(model.langs) { l in
                    Button {
                        onPick(l.code)
                    } label: {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.langName(l.code))
                                    .font(uiFont(13.5, .semibold))
                                    .foregroundColor(Palette.ink)
                                Text("\(L10n.isEnglish ? (l.native != l.en ? l.native : l.en) : l.en)\(suffix(l))")
                                    .font(uiFont(11))
                                    .foregroundColor(Palette.ink3)
                            }
                            Spacer(minLength: 8)
                            if l.code == currentCode {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(Palette.green)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(l.code == currentCode ? Palette.green.opacity(0.16) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
        .frame(width: 286, height: 400)
    }
}
