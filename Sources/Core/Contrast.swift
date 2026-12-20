import Foundation

/// An sRGB color, 0 to 255 a channel.
struct RGB: Equatable, Sendable {
    let red: Int, green: Int, blue: Int

    init(_ hex: UInt32) {
        red = Int(hex >> 16 & 0xff)
        green = Int(hex >> 8 & 0xff)
        blue = Int(hex & 0xff)
    }

    /// WCAG 2's relative luminance.
    var luminance: Double {
        func linear(_ channel: Int) -> Double {
            let c = Double(channel) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    /// WCAG 2's contrast ratio of this color against `other`, from 1 to 21. Body text needs 4.5 (AA).
    func contrast(with other: RGB) -> Double {
        let (a, b) = (luminance, other.luminance)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }
}

/// The colors of status text: warnings and errors written in orange and red, which the system's own orange and red
/// are too light for on a light background (2.2:1 and 3.6:1). Each has a light and a dark value that reads at 4.5:1
/// or better on every background it is drawn on in that appearance (`backgrounds`); the app resolves them for the
/// appearance they are drawn in. Fills and marks that aren't text keep the system colors.
enum StatusText: CaseIterable, Sendable {
    case warning, critical

    var light: RGB {
        switch self {
        case .warning: RGB(0x9C4A00)
        case .critical: RGB(0xB3261E)
        }
    }

    var dark: RGB {
        switch self {
        case .warning: RGB(0xFF9F0A)
        case .critical: RGB(0xFF8F87)
        }
    }

    /// The darkest light-mode background and the lightest dark-mode one status text is drawn on: windows, grouped
    /// boxes and Liquid Glass over a plain desktop, with room to spare.
    static let backgrounds = (light: [RGB(0xFFFFFF), RGB(0xECECEC), RGB(0xE0E0E0)],
                              dark: [RGB(0x1E1E1E), RGB(0x323232), RGB(0x3C3C3C)])

    /// WCAG AA for body text.
    static let minimum = 4.5
}

extension Tint {
    /// The color of a Mac's or a flock's name or short name written in this tint: the system color, darker in light
    /// mode and lighter in dark mode where it would read below 4.5:1 (`StatusText.backgrounds`). Nil for Default,
    /// which is the color of text.
    var text: (light: RGB, dark: RGB)? {
        switch self {
        case .red: (RGB(0xBA2B23), RGB(0xFF847D))
        case .orange: (RGB(0x8F5300), RGB(0xFF9F0A))
        case .yellow: (RGB(0x755E00), RGB(0xFFD60A))
        case .green: (RGB(0x1D6F32), RGB(0x30D158))
        case .mint: (RGB(0x006D68), RGB(0x63E6E2))
        case .teal: (RGB(0x1D6B79), RGB(0x40CBE0))
        case .cyan: (RGB(0x1E688A), RGB(0x64D2FF))
        case .blue: (RGB(0x005EC4), RGB(0x5BADFF))
        case .indigo: (RGB(0x5452CB), RGB(0xA2A0F0))
        case .purple: (RGB(0x8A41AF), RGB(0xD28CF6))
        case .pink: (RGB(0xBD213F), RGB(0xFF819A))
        case .brown: (RGB(0x735E43), RGB(0xBDA586))
        case .gray: (RGB(0x626265), RGB(0xA7A7AB))
        case .primary: nil
        }
    }
}
