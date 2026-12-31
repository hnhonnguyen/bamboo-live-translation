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

/// Colour tokens mirroring src/styles.css.
enum Palette {
    static let bg = Color(hex: 0xF3F0E6)
    static let bgElev = Color(hex: 0xFAF8F2)
    static let surface = Color(hex: 0xFFFEFB)
    static let ink = Color(hex: 0x1B2A22)
    static let ink2 = Color(hex: 0x44554B)
    static let ink3 = Color(hex: 0x7C8A81)
    static let ink4 = Color(hex: 0xA6B0A8)
    static let line = Color(hex: 0xE5E0D2)
    static let line2 = Color(hex: 0xD5CFBE)
    static let green = Color(hex: 0x1E7A4E)
    static let greenDeep = Color(hex: 0x145C3A)
    static let green2 = Color(hex: 0x2F9E66)
    static let greenSoft = Color(hex: 0xE4F1E5)
    static let greenSoft2 = Color(hex: 0xD3EAD6)
    static let greenBorder = Color(hex: 0xC6E2CD)
    static let bamboo = Color(hex: 0x8FBF6A)
    static let amber = Color(hex: 0xA5691A)
    static let amberSoft = Color(hex: 0xFBF0D8)
    static let amberBorder = Color(hex: 0xEAD9B4)
    static let red = Color(hex: 0xBF3B2C)
    static let redBright = Color(hex: 0xE0533F)
    static let redSoft = Color(hex: 0xFBE9E4)
    static let redBorder = Color(hex: 0xF2CDC5)
    static let blue = Color(hex: 0x2A66A8)
    static let blueSoft = Color(hex: 0xE6F0FA)
    static let violet = Color(hex: 0x6B46C1)
    static let violetSoft = Color(hex: 0xF0EAFB)
    static let violetBorder = Color(hex: 0xD7C8F2)
}

func speakerColor(_ id: Int) -> Color {
    let colors: [Color] = [
        Palette.greenDeep,
        Palette.violet,
        Palette.blue,
        Palette.amber,
        Palette.red,
        Color(hex: 0x0E7490),
        Color(hex: 0x9D174D),
        Color(hex: 0x3F6212),
    ]
    return colors[abs(id) % colors.count]
}

/// Small coloured "Người N" capsule shown next to a diarized sentence.
struct SpeakerBadge: View {
    let id: Int
    var body: some View {
        Text("Người \(id + 1)")
            .font(uiFont(10, .bold))
            .foregroundColor(speakerColor(id))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(speakerColor(id).opacity(0.12))
            .clipShape(Capsule())
            .fixedSize()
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

/// Full-window background: warm paper with soft radial glows.
struct AppBackground: View {
    var body: some View {
        ZStack {
            Palette.bg
            RadialGradient(colors: [Palette.bamboo.opacity(0.30), .clear], center: UnitPoint(x: 0.9, y: -0.05), startRadius: 20, endRadius: 640)
            RadialGradient(colors: [Color(hex: 0xE8C98C, opacity: 0.26), .clear], center: UnitPoint(x: -0.05, y: 1.08), startRadius: 20, endRadius: 560)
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

/// Card styling shared by the three pipeline stages and panels.
extension View {
    func cardSurface(radius: CGFloat = 18, fill: Color = Palette.surface) -> some View {
        self
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Palette.line, lineWidth: 1))
            .shadow(color: Color(hex: 0x1B2A22, opacity: 0.07), radius: 12, x: 0, y: 6)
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
