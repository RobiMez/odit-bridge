import AppKit
import SwiftUI

/// Odit's palette and type, mirrored from the iPhone app (Shared/Theme.swift),
/// which mirrors Android. Views take their colours from here and nowhere else.
enum Theme {
    static let background = dynamic(0xFAF9F9, 0x121414)
    static let card = dynamic(0xEFEDED, 0x1F2020)
    /// A step above a card.
    static let cardHigh = dynamic(0xE3E2E2, 0x343535)
    static let divider = dynamic(0xD9DDDE, 0x353A3B)

    static let ink = dynamic(0x1B1C1C, 0xE3E2E2)
    static let inkSecondary = dynamic(0x434848, 0xC3C7C8)
    static let inkTertiary = inkSecondary.opacity(0.8)

    static let primary = dynamic(0x586061, 0xC0C8C9)
    static let onPrimary = dynamic(0xFFFFFF, 0x2A3233)
    static let primaryContainer = dynamic(0xDCE4E5, 0x404849)
    static let onPrimaryContainer = dynamic(0x151D1E, 0xDCE4E5)

    static let moneyIn = dynamic(0x40674D, 0xA6D1B1)
    static let outBadge = dynamic(0xA03E3B, 0xFFB3AE)
    static let onOutBadge = dynamic(0xFFFFFF, 0x620F12)
    static let inBadge = dynamic(0x2E7D32, 0x2E7D32)
    static let onInBadge = dynamic(0xC8E6C9, 0xC8E6C9)

    static let radius: CGFloat = 12

    static func corner(_ radius: CGFloat = Theme.radius) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { look in
            NSColor(rgb: look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light)
        })
    }
}

extension NSColor {
    convenience init(rgb: UInt32) {
        self.init(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                  blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    /// "#RRGGBB", as the server sends categories' and banks' colours.
    init?(hex: String?) {
        let digits = (hex ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
        self.init(nsColor: NSColor(rgb: value))
    }
}

extension Font {
    /// Lexend, one weight for the whole app: size and colour do the ranking.
    /// It is a variable font, so the weight is set on its own axis.
    static func lexend(_ size: CGFloat) -> Font {
        let wght = 0x7767_6874
        let descriptor = NSFontDescriptor(fontAttributes: [
            .family: "Lexend",
            NSFontDescriptor.AttributeName(rawValue: kCTFontVariationAttribute as String): [wght: 400],
        ])
        return Font(NSFont(descriptor: descriptor, size: size) ?? .systemFont(ofSize: size))
    }

    static let title = lexend(24)
    static let heading = lexend(17)
    static let body = lexend(14)
    static let small = lexend(12)
}

/// Filled for the one thing to do, tonal beside it, plain for the rest.
struct OditButton: ButtonStyle {
    enum Kind { case primary, tonal, plain }
    var kind = Kind.primary
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body)
            .lineLimit(1)
            .foregroundStyle(kind == .primary ? Theme.onPrimary : Theme.ink)
            .padding(.horizontal, kind == .plain ? 8 : 16)
            .frame(minHeight: 36)
            .background(kind == .primary ? Theme.primary : kind == .tonal ? Theme.cardHigh : .clear, in: Theme.corner(10))
            .opacity(!isEnabled ? 0.5 : configuration.isPressed ? 0.8 : 1)
            .contentShape(Theme.corner(10))
    }
}

/// A Phosphor icon, drawn in whatever colour it stands in.
struct Icon: View {
    let name: String
    var size: CGFloat = 18

    init(_ name: String, size: CGFloat = 18) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("icon.\(name)").resizable().frame(width: size, height: size).accessibilityHidden(true)
    }
}
