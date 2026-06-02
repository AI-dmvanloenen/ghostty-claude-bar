import SwiftUI

/// Design tokens for the "mission control" aesthetic: a self-contained dark
/// surface (consistent regardless of system appearance), cool grays, sharp
/// state accents, monospaced telemetry, rounded display type.
enum Theme {
    // Surfaces
    static let base       = Color(hex: 0x0E1014)
    static let baseDeep   = Color(hex: 0x080A0D)
    static let card       = Color.white.opacity(0.035)
    static let cardRaised = Color.white.opacity(0.06)
    static let hairline   = Color.white.opacity(0.07)

    // Text
    static let textPrimary   = Color(hex: 0xEDEFF2)
    static let textSecondary = Color(hex: 0x97A0AD)
    static let textTertiary  = Color(hex: 0x5B6573)

    // Type — bundled signature faces (registered at launch by FontLoader).
    // Martian Mono: condensed, blocky, "mission control" display face for the
    // title + section labels. IBM Plex Mono: the telemetry/body face. Both fall
    // back to the system equivalent if registration ever fails.
    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .custom("Martian Mono", size: size).weight(weight)
    }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("IBM Plex Mono", size: size).weight(weight)
    }
    static func text(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .custom("IBM Plex Mono", size: size).weight(weight)
    }

    // Geometry
    static let cardRadius: CGFloat = 12
    static let rowSpacing: CGFloat = 7

    /// A stable, pleasant accent derived from a folder name — the SAME folder
    /// always maps to the SAME hue, so the colored folder badges can be scanned
    /// down the list at a glance ("the teal one is moto-gari"). Deterministic
    /// djb2 hash → hue, with saturation/brightness tuned to read on the dark card.
    static func folderColor(for name: String) -> Color {
        var hash: UInt64 = 5381
        for b in name.utf8 { hash = (hash &* 33) &+ UInt64(b) }
        let hue = Double(hash % 360) / 360.0
        return Color(hue: hue, saturation: 0.55, brightness: 0.95)
    }
}
