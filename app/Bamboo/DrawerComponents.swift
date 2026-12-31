import SwiftUI

/// Right-hand slide-over panel shared by Models and Settings.
struct DrawerContainer<Content: View, Trailing: View>: View {
    let width: CGFloat
    let title: String
    let subtitle: String
    let onClose: () -> Void
    let trailing: Trailing
    let content: Content
    @StateObject private var appeared = StateBox(false)

    init(
        width: CGFloat,
        title: String,
        subtitle: String,
        onClose: @escaping () -> Void,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) {
        self.width = width
        self.title = title
        self.subtitle = subtitle
        self.onClose = onClose
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Color(hex: 0x0E2018, opacity: 0.30)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onClose() }

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title)
                            .font(displayFont(23, .bold))
                            .foregroundColor(Palette.ink)
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(uiFont(11.5))
                                .foregroundColor(Palette.ink3)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 2) {
                        trailing
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(Palette.ink3)
                                .frame(width: 28, height: 28)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Đóng (Esc)")
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 14)

                Rectangle().fill(Palette.line).frame(height: 1)

                ScrollView {
                    content
                        .padding(.horizontal, 22)
                        .padding(.top, 16)
                        .padding(.bottom, 26)
                }
            }
            .frame(width: width)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Palette.bgElev)
            .overlay(alignment: .leading) {
                Rectangle().fill(Palette.line2).frame(width: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 30, x: -14, y: 0)
            .offset(x: appeared.value ? 0 : width * 0.3)
            .opacity(appeared.value ? 1 : 0)
            .onAppear {
                withAnimation(.easeOut(duration: 0.24)) {
                    appeared.value = true
                }
            }
        }
        .transition(.opacity)
    }
}

struct ProgressBarView: View {
    /// 0…1, or nil for indeterminate.
    var progress: Double?
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(hex: 0x1B2A22, opacity: 0.09))
                if let p = progress {
                    Capsule()
                        .fill(LinearGradient(colors: [Palette.green2, Palette.bamboo], startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * min(1, max(0, p)))
                        .animation(.easeOut(duration: 0.25), value: p)
                } else {
                    Capsule()
                        .fill(Palette.green2.opacity(0.65))
                        .frame(width: geo.size.width * 0.32)
                }
            }
        }
        .frame(height: height)
    }
}

enum MiniButtonStyleKind {
    case plain, primary, danger
}

struct MiniButton: View {
    let title: String
    var systemImage: String? = nil
    var kind: MiniButtonStyleKind = .plain
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage).font(.system(size: 10.5, weight: .semibold))
                }
                Text(title)
            }
            .font(uiFont(12.5, .semibold))
            .foregroundColor(foreground)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(border, lineWidth: 1))
        }
        .buttonStyle(PressableStyle())
    }

    private var foreground: Color {
        switch kind {
        case .plain: return Palette.ink2
        case .primary: return Palette.greenDeep
        case .danger: return Palette.red
        }
    }

    private var background: Color {
        switch kind {
        case .plain: return .white
        case .primary: return Palette.greenSoft
        case .danger: return Palette.redSoft
        }
    }

    private var border: Color {
        switch kind {
        case .plain: return Palette.line2
        case .primary: return Color(hex: 0xC2DFC9)
        case .danger: return Palette.redBorder
        }
    }
}

struct ToggleSwitchView: View {
    let isOn: Bool
    let onChange: (Bool) -> Void

    var body: some View {
        Button {
            onChange(!isOn)
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? Palette.green2 : Color(hex: 0xD7D2C4))
                    .frame(width: 42, height: 25)
                Circle()
                    .fill(Color.white)
                    .frame(width: 19, height: 19)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, x: 0, y: 1)
                    .padding(3)
            }
            .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
        }
        .buttonStyle(.plain)
    }
}

/// Section heading used inside drawers.
struct DrawerSectionTitle: View {
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title.uppercased())
                .font(uiFont(11.5, .bold))
                .tracking(1.3)
                .foregroundColor(Palette.ink3)
            Spacer(minLength: 4)
            Text(detail)
                .font(uiFont(11))
                .foregroundColor(Palette.ink4)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.bottom, 2)
    }
}
