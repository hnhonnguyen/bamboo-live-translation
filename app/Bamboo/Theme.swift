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
}

/// Colour tokens tuned for macOS 26 Liquid Glass (crisp ink on translucent, vibrant surfaces).
enum Palette {
    static let bg = Color(hex: 0xECF3EF)
    static let bgElev = Color(hex: 0xF6FAF7)
    static let surface = Color(hex: 0xFFFFFF)
    static let ink = Color(hex: 0x10231A)
    static let ink2 = Color(hex: 0x35483D)
    static let ink3 = Color(hex: 0x66786D)
    static let ink4 = Color(hex: 0x92A297)
    static let line = Color(hex: 0xD7E1DB)
    static let line2 = Color(hex: 0xC7D3CC)
    static let green = Color(hex: 0x1A7A51)
    static let greenDeep = Color(hex: 0x0E5A3A)
    static let green2 = Color(hex: 0x2FA66D)
    static let greenSoft = Color(hex: 0xDEF3E7)
    static let greenSoft2 = Color(hex: 0xC9EBD8)
    static let greenBorder = Color(hex: 0xBEE0CC)
    static let bamboo = Color(hex: 0x8FBF6A)
    static let amber = Color(hex: 0xA26717)
    static let amberSoft = Color(hex: 0xFBEFD5)
    static let amberBorder = Color(hex: 0xEBD6A8)
    static let red = Color(hex: 0xBD372A)
    static let redBright = Color(hex: 0xE25542)
    static let redSoft = Color(hex: 0xFCE7E2)
    static let redBorder = Color(hex: 0xF2C7BF)
    static let blue = Color(hex: 0x2866B0)
    static let blueSoft = Color(hex: 0xE3F0FF)
    static let violet = Color(hex: 0x6344C7)
    static let violetSoft = Color(hex: 0xEDE7FC)
    static let violetBorder = Color(hex: 0xD2C4F2)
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

/// Full-window backdrop behind the Liquid Glass surfaces: a soft, vibrant mesh of bamboo green,
/// sky blue, peach and lavender so the native glass refraction has colour to play with.
struct AppBackground: View {
    var body: some View {
        ZStack {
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
        .ignoresSafeArea()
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
                .overlay(shape.strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                .shadow(color: .black.opacity(0.12), radius: 10, x: 0, y: 5)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.10), radius: 14, x: 0, y: 6)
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
    func glassInset(radius: CGFloat = 12, tint: Color = Color.white.opacity(0.24), border: Color = Color.white.opacity(0.55)) -> some View {
        self
            .background(tint, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(border, lineWidth: 1))
    }

    func glassInsetCapsule(tint: Color = Color.white.opacity(0.26), border: Color = Color.white.opacity(0.55)) -> some View {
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

/// Native-like borderless button with a gentle press feedback.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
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
