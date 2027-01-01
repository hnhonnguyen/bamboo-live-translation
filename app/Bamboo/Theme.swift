import AppKit
import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1.0) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0,
            opacity: opacity
        )
    }

    /// A colour that resolves to a light or dark hex variant (plus alpha) from the effective NSAppearance.
    static func adaptive(light: UInt32, dark: UInt32, lightAlpha: Double = 1, darkAlpha: Double = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: CGFloat(alpha)
            )
        })
    }
}

/// User-selectable appearance. `glass` makes the window truly transparent so the desktop shows
/// through the native Liquid Glass panels (and follows the system light/dark appearance).
enum AppTheme: String, CaseIterable, Identifiable {
    case light
    case dark
    case glass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .light: return L("Sáng")
        case .dark: return L("Tối")
        case .glass: return L("Trong suốt")
        }
    }

    var subtitle: String {
        switch self {
        case .light: return L("Giấy dịu")
        case .dark: return L("Dịu mắt")
        case .glass: return "Liquid Glass"
        }
    }

    var icon: String {
        switch self {
        case .light: return "sun.max.fill"
        case .dark: return "moon.stars.fill"
        case .glass: return "sparkles"
        }
    }

    /// `nil` lets the transparent glass theme follow the Mac's current light/dark appearance.
    var colorScheme: ColorScheme? {
        switch self {
        case .light: return .light
        case .dark: return .dark
        case .glass: return nil
        }
    }

    var isClear: Bool { self == .glass }
}

/// Colour tokens tuned for macOS 26 Liquid Glass; each token adapts between light and dark appearance.
enum Palette {
    static let bg = Color.adaptive(light: 0xECF3EF, dark: 0x08120E)
    static let bgElev = Color.adaptive(light: 0xF6FAF7, dark: 0x101C17)
    static let surface = Color.adaptive(light: 0xFFFFFF, dark: 0x16241D)
    static let ink = Color.adaptive(light: 0x10231A, dark: 0xF2F8F4)
    static let ink2 = Color.adaptive(light: 0x35483D, dark: 0xCFDDD4)
    static let ink3 = Color.adaptive(light: 0x66786D, dark: 0x9EB2A6)
    static let ink4 = Color.adaptive(light: 0x92A297, dark: 0x768B7E)
    static let line = Color.adaptive(light: 0xD7E1DB, dark: 0x2C3E34)
    static let line2 = Color.adaptive(light: 0xC7D3CC, dark: 0x3D5446)
    static let green = Color.adaptive(light: 0x1A7A51, dark: 0x4FD69A)
    static let greenDeep = Color.adaptive(light: 0x0E5A3A, dark: 0x86E6BE)
    static let green2 = Color.adaptive(light: 0x2FA66D, dark: 0x46CD92)
    static let greenFill = Color.adaptive(light: 0x1A7A51, dark: 0x1C7C58)
    static let greenFillDeep = Color.adaptive(light: 0x145C3A, dark: 0x145E41)
    static let greenSoft = Color.adaptive(light: 0xDEF3E7, dark: 0x183C2D)
    static let greenSoft2 = Color.adaptive(light: 0xC9EBD8, dark: 0x1E4A38)
    static let greenBorder = Color.adaptive(light: 0xBEE0CC, dark: 0x2E5B46)
    static let bamboo = Color.adaptive(light: 0x8FBF6A, dark: 0xA5D886)
    static let amber = Color.adaptive(light: 0xA26717, dark: 0xF2B14C)
    static let amberSoft = Color.adaptive(light: 0xFBEFD5, dark: 0x3B2E16)
    static let amberBorder = Color.adaptive(light: 0xEBD6A8, dark: 0x6B5226)
    static let red = Color.adaptive(light: 0xBD372A, dark: 0xFF7A6C)
    static let redBright = Color.adaptive(light: 0xE25542, dark: 0xFF8C7E)
    static let redFill = Color.adaptive(light: 0xBD372A, dark: 0xB53E32)
    static let redSoft = Color.adaptive(light: 0xFCE7E2, dark: 0x42211D)
    static let redBorder = Color.adaptive(light: 0xF2C7BF, dark: 0x6E3931)
    static let blue = Color.adaptive(light: 0x2866B0, dark: 0x6DB8FF)
    static let blueSoft = Color.adaptive(light: 0xE3F0FF, dark: 0x17304A)
    static let violet = Color.adaptive(light: 0x6344C7, dark: 0xB59BFF)
    static let violetFill = Color.adaptive(light: 0x6344C7, dark: 0x6849C6)
    static let violetSoft = Color.adaptive(light: 0xEDE7FC, dark: 0x2B2346)
    static let violetBorder = Color.adaptive(light: 0xD2C4F2, dark: 0x4C3F75)

    // Translucent surface tokens for elements sitting inside glass panels.
    static let divider = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.55, darkAlpha: 0.14)
    static let dashLine = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.60, darkAlpha: 0.20)
    static let insetFill = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.24, darkAlpha: 0.09)
    static let insetFillStrong = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.26, darkAlpha: 0.13)
    static let insetBorder = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.55, darkAlpha: 0.18)
    static let neutralFill = Color.adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.10)
    static let neutralFillStrong = Color.adaptive(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.10, darkAlpha: 0.14)
    static let selectionFill = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.42, darkAlpha: 0.14)
    static let selectionBorder = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.75, darkAlpha: 0.30)
    static let hoverFill = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.22, darkAlpha: 0.08)
    static let selectedPill = Color.adaptive(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.85, darkAlpha: 0.20)
    static let scrim = Color.adaptive(light: 0x0B1F16, dark: 0x000000, lightAlpha: 0.18, darkAlpha: 0.38)
    static let dropScrim = Color.adaptive(light: 0x0F4230, dark: 0x05120D, lightAlpha: 0.55, darkAlpha: 0.66)
    static let shadow = Color.adaptive(light: 0x000000, dark: 0x000000, lightAlpha: 0.10, darkAlpha: 0.35)
}

/// Accent colour for a 1-based speaker id (consistent between dialogue rows, history and badges).
func speakerColor(_ speaker: Int) -> Color {
    switch (max(1, speaker) - 1) % 6 {
    case 0: return Palette.green
    case 1: return Palette.blue
    case 2: return Palette.violet
    case 3: return Palette.amber
    case 4: return Palette.red
    default: return Palette.bamboo
    }
}

func uiFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight)
}

func serifFont(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
    .system(size: size, weight: weight, design: .serif)
}

func displayFont(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font {
    .system(size: size, weight: weight, design: .serif)
}

/// Full-window backdrop behind the Liquid Glass surfaces.
/// - `light` / `dark`: a soft mesh of bamboo green, sky blue, peach and lavender.
/// - `glass`: fully clear so the real desktop shows through the transparent window.
struct AppBackground: View {
    let theme: AppTheme

    var body: some View {
        ZStack {
            switch theme {
            case .glass:
                // True translucent window: blur the desktop behind the window, then raise opacity with
                // an adaptive tinted veil + soft mesh glows (follows the Mac's light/dark appearance).
                VisualEffectBackdrop(material: .underWindowBackground)
                Color.adaptive(light: 0xF0F6F2, dark: 0x0A1511, lightAlpha: 0.50, darkAlpha: 0.56)
                LinearGradient(
                    colors: [
                        Color.adaptive(light: 0x86D4AA, dark: 0x2E9E6E, lightAlpha: 0.26, darkAlpha: 0.24),
                        Color.adaptive(light: 0x8DB9F5, dark: 0x4E7ED6, lightAlpha: 0.20, darkAlpha: 0.20),
                        Color.adaptive(light: 0xC4A6F0, dark: 0x7B5AD6, lightAlpha: 0.16, darkAlpha: 0.16),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                .blur(radius: 70)
            case .dark:
                LinearGradient(
                    colors: [Color(hex: 0x07110D), Color(hex: 0x0B1622), Color(hex: 0x161020)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color(hex: 0x2E9E6E).opacity(0.30))
                    .frame(width: 640, height: 640)
                    .blur(radius: 120)
                    .offset(x: -300, y: -330)
                Circle()
                    .fill(Color(hex: 0x4E7ED6).opacity(0.26))
                    .frame(width: 560, height: 560)
                    .blur(radius: 120)
                    .offset(x: 380, y: -270)
                Circle()
                    .fill(Color(hex: 0xD08A4B).opacity(0.16))
                    .frame(width: 520, height: 520)
                    .blur(radius: 120)
                    .offset(x: -320, y: 360)
                Circle()
                    .fill(Color(hex: 0x7B5AD6).opacity(0.22))
                    .frame(width: 500, height: 500)
                    .blur(radius: 130)
                    .offset(x: 330, y: 350)
            case .light:
                LinearGradient(
                    colors: [Color(hex: 0xE8F5EE), Color(hex: 0xEAF1FC), Color(hex: 0xFBF2E8)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                Circle()
                    .fill(Color(hex: 0x8BD8AF).opacity(0.48))
                    .frame(width: 640, height: 640)
                    .blur(radius: 120)
                    .offset(x: -300, y: -330)
                Circle()
                    .fill(Color(hex: 0x86B6F4).opacity(0.40))
                    .frame(width: 560, height: 560)
                    .blur(radius: 120)
                    .offset(x: 380, y: -270)
                Circle()
                    .fill(Color(hex: 0xF4C08B).opacity(0.32))
                    .frame(width: 520, height: 520)
                    .blur(radius: 120)
                    .offset(x: -320, y: 360)
                Circle()
                    .fill(Color(hex: 0xC4A6F0).opacity(0.30))
                    .frame(width: 500, height: 500)
                    .blur(radius: 130)
                    .offset(x: 330, y: 350)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

/// Brand mark (bamboo icon) loaded from bundled resources.
struct LogoMark: View {
    var size: CGFloat = 38
    var body: some View {
        if let img = NSImage(named: "logo") {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .shadow(color: Palette.greenDeep.opacity(0.25), radius: 5, x: 0, y: 3)
        } else {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(LinearGradient(colors: [Color(hex: 0x0C3B2E), Color(hex: 0x1A6A4C)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
        }
    }
}

/// Native Apple Liquid Glass surface on macOS 26, with a material fallback on older systems.
extension View {
    @ViewBuilder
    func glassShape<S: InsettableShape>(_ shape: S, tint: Color? = nil, interactive: Bool = false, clear: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = {
                var g: Glass = clear ? .clear : .regular
                if let tint { g = g.tint(tint) }
                if interactive { g = g.interactive(true) }
                return g
            }()
            self.glassEffect(glass, in: shape)
        } else if let tint {
            self
                .background(tint.opacity(0.88), in: shape)
                .overlay(shape.strokeBorder(Palette.insetBorder, lineWidth: 1))
                .shadow(color: Palette.shadow, radius: 10, x: 0, y: 5)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Palette.insetBorder, lineWidth: 1))
                .shadow(color: Palette.shadow, radius: 14, x: 0, y: 6)
        }
    }

    /// Large floating panel (stage cards, history, drawers).
    func liquidGlassCard(radius: CGFloat = 26, tint: Color? = nil, clear: Bool = false) -> some View {
        glassShape(RoundedRectangle(cornerRadius: radius, style: .continuous), tint: tint, interactive: false, clear: clear)
    }

    /// Interactive capsule control (toolbar pills, primary/secondary buttons).
    func liquidGlassCapsule(tint: Color? = nil, interactive: Bool = true, clear: Bool = false) -> some View {
        glassShape(Capsule(), tint: tint, interactive: interactive, clear: clear)
    }

    /// Interactive rounded control (square buttons, icon buttons, list chips).
    func liquidGlassRounded(radius: CGFloat = 12, tint: Color? = nil, interactive: Bool = true, clear: Bool = false) -> some View {
        glassShape(RoundedRectangle(cornerRadius: radius, style: .continuous), tint: tint, interactive: interactive, clear: clear)
    }

    /// Subtle translucent inset surface used for elements sitting *inside* a glass panel (avoids stacking glass).
    func glassInset(radius: CGFloat = 12, tint: Color = Palette.insetFill, border: Color = Palette.insetBorder) -> some View {
        self
            .background(tint, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    func glassInsetCapsule(tint: Color = Palette.insetFillStrong, border: Color = Palette.insetBorder) -> some View {
        self
            .background(tint, in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
    }

    func cardSurface(radius: CGFloat = 18, fill: Color = Palette.surface) -> some View {
        liquidGlassCard(radius: radius + 6, clear: true)
    }
}

/// Groups nearby glass controls inside Apple's native `GlassEffectContainer` so they blend/morph as one.
struct LiquidGlassGroup<Content: View>: View {
    var spacing: CGFloat? = nil
    let content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

/// Blurs whatever is behind the transparent window (desktop / other windows) using AppKit vibrancy.
struct VisualEffectBackdrop: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

/// Makes the hosting NSWindow truly transparent for the "Trong suốt" Liquid Glass theme.
struct WindowThemeConfigurator: NSViewRepresentable {
    let theme: AppTheme

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        view.wantsLayer = true
        DispatchQueue.main.async { apply(to: view.window) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { apply(to: nsView.window) }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        let clear = theme.isClear
        // Explicit appearance for light/dark; nil = inherit the Mac's current appearance (syncs with OS).
        let appearance: NSAppearance?
        switch theme {
        case .light: appearance = NSAppearance(named: .aqua)
        case .dark: appearance = NSAppearance(named: .darkAqua)
        case .glass: appearance = nil
        }
        window.appearance = appearance
        window.contentView?.appearance = appearance
        window.isOpaque = !clear
        window.backgroundColor = clear ? .clear : .windowBackgroundColor
        window.titlebarAppearsTransparent = true
        window.hasShadow = true
        if clear {
            for view in [window.contentView, window.contentView?.superview] {
                view?.wantsLayer = true
                view?.layer?.backgroundColor = NSColor.clear.cgColor
            }
        }
    }
}

/// Native-like borderless button with a gentle press feedback.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Local view state without `@State`: on the macOS 26 SDK `@State` is a macro that requires the
/// SwiftUIMacros compiler plugin, which is not shipped with the Command Line Tools toolchain.
/// A tiny `@StateObject` box works everywhere (and survives view re-renders).
final class StateBox<T>: ObservableObject {
    @Published var value: T
    init(_ value: T) { self.value = value }
}
