import AppKit
import SwiftUI

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: alpha
        )
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xff) / 255,
            green: Double((hex >> 8) & 0xff) / 255,
            blue: Double(hex & 0xff) / 255,
            opacity: opacity
        )
    }
}

/// Design tokens. Surface ladder, hairlines and accents follow the Raycast-derived
/// system in DESIGN.md: near-black canvas, 1px hairlines, no drop-shadow chrome.
enum Theme {
    static let canvas = NSColor(hex: 0x07080a)
    static let surface = NSColor(hex: 0x0d0d0d)
    static let elevated = NSColor(hex: 0x101111)
    static let card = NSColor(hex: 0x121212)
    static let hairline = NSColor(hex: 0x242728)
    static let ink = NSColor(hex: 0xf4f4f6)
    static let mute = NSColor(hex: 0x9c9c9d)
    static let accent = NSColor(hex: 0x57c1ff)

    /// Annotation palette.
    static let palette: [RGBA] = [
        RGBA(hex: 0xff6161),
        RGBA(hex: 0xffc533),
        RGBA(hex: 0x59d499),
        RGBA(hex: 0x57c1ff),
        RGBA(hex: 0xffffff),
        RGBA(hex: 0x18191a),
    ]
}

enum UI {
    static let canvas = Color(hex: 0x07080a)
    static let surface = Color(hex: 0x0d0d0d)
    static let elevated = Color(hex: 0x101111)
    static let card = Color(hex: 0x1a1b1c)
    static let hairline = Color(hex: 0x242728)
    static let hairlineStrong = Color.white.opacity(0.16)
    static let ink = Color(hex: 0xf4f4f6)
    static let body = Color(hex: 0xcdcdcd)
    static let mute = Color(hex: 0x9c9c9d)
    static let accent = Color(hex: 0x57c1ff)
}
