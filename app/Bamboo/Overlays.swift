import SwiftUI

// MARK: - Toasts

struct ToastsView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            ForEach(model.toasts) { toast in
                ToastRow(toast: toast) {
                    model.dismissToast(toast.id)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .allowsHitTesting(!model.toasts.isEmpty)
    }
}

struct ToastRow: View {
    let toast: Toast
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(iconColor)
                .padding(.top, 1)
            Text(toast.text)
                .font(uiFont(13))
                .lineSpacing(2.5)
                .foregroundColor(Palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            Spacer(minLength: 0)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Palette.ink3)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.leading, 13)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        .background(background)
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(border, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 18, x: 0, y: 8)
    }

    private var iconName: String {
        switch toast.kind {
        case .error: return "exclamationmark.triangle.fill"
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private var iconColor: Color {
        switch toast.kind {
        case .error: return Palette.red
        case .success: return Palette.green
        case .info: return Palette.amber
        }
    }

    private var background: Color {
        switch toast.kind {
        case .error: return Color(hex: 0xFFFAF8)
        case .success: return Color(hex: 0xFBFEFB)
        case .info: return Color(hex: 0xFFFEFB)
        }
    }

    private var border: Color {
        switch toast.kind {
        case .error: return Color(hex: 0xEFC7BE)
        case .success: return Color(hex: 0xC3E0CA)
        case .info: return Palette.line2
        }
    }
}

// MARK: - Drop overlay

struct DropOverlayView: View {
    var body: some View {
        ZStack {
            Color(hex: 0x0F4230, opacity: 0.55).ignoresSafeArea()
            VStack(spacing: 8) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundColor(.white)
                Text("Thả tệp âm thanh để phiên dịch")
                    .font(displayFont(24, .bold))
                    .foregroundColor(.white)
                    .padding(.top, 6)
                Text("wav · mp3 · m4a · flac · ogg · aiff")
                    .font(uiFont(13))
                    .foregroundColor(.white.opacity(0.8))
            }
            .padding(.horizontal, 56)
            .padding(.vertical, 40)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
            )
        }
        .allowsHitTesting(false)
        .transition(.opacity)
    }
}

// MARK: - Splash

struct SplashView: View {
    var body: some View {
        VStack(spacing: 16) {
            ZStack {
                LogoMark(size: 64)
                ProgressView()
                    .controlSize(.small)
                    .offset(y: 52)
            }
            Text("Đang khởi động Bamboo…")
                .font(uiFont(13.5))
                .foregroundColor(Palette.ink2)
                .padding(.top, 22)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
