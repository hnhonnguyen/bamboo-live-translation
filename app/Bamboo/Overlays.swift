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
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        .liquidGlassRounded(radius: 20, tint: iconColor.opacity(0.10), interactive: false)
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
}

// MARK: - Drop overlay

struct DropOverlayView: View {
    var body: some View {
        ZStack {
            Color(hex: 0x0F4230, opacity: 0.55).ignoresSafeArea()
            VStack(spacing: 8) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 34, weight: .medium))
                    .foregroundColor(Palette.greenDeep)
                Text("Thả tệp âm thanh để phiên dịch")
                    .font(displayFont(24, .bold))
                    .foregroundColor(Palette.ink)
                    .padding(.top, 6)
                Text("wav · mp3 · m4a · flac · ogg · aiff")
                    .font(uiFont(13))
                    .foregroundColor(Palette.ink2)
            }
            .padding(.horizontal, 56)
            .padding(.vertical, 40)
            .liquidGlassCard(radius: 32, tint: Palette.green.opacity(0.18))
            .overlay(
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(Palette.green.opacity(0.55), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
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
        .padding(.horizontal, 42)
        .padding(.vertical, 34)
        .liquidGlassCard(radius: 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
