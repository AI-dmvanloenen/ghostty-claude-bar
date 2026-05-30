import AppKit
import GhosttyClaudeBarCore

/// Draws the menu-bar glyph and the per-row status dots.
///
/// Going native is the whole point here: we control every `NSImage` directly,
/// so the SwiftBar-era pain — vibrancy desaturating `sfcolor`, the `sfconfig`
/// Palette-mode workaround, washed-out dropdowns — simply does not exist. A
/// `circle.fill` rendered with a palette color shows full-strength.
@MainActor
struct IconRenderer {
    /// Status-bar template glyph. The `terminal` prompt (`>_`) is the most
    /// on-identity mark for a Claude-Code-in-Ghostty tool. It stays a calm
    /// outline normally and *fills solid* on needs-reply — same silhouette
    /// (no layout jump), but the filled variant is visually loud, so the icon
    /// pops exactly when it needs you. Fill (not color) keeps it monochrome —
    /// a template image can't carry color anyway, and outline→fill is the
    /// native "inactive→active" convention that adapts to light/dark/tint.
    ///
    /// The explicit `pointSize` matters: without a `SymbolConfiguration` the
    /// symbol renders at its tiny default size and looks dwarfed next to the
    /// ~22–24pt system icons. 16pt matches their optical weight.
    func statusBarImage(needsReply: Bool) -> NSImage {
        let name = needsReply ? "terminal.fill" : "terminal"
        let config = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "Claude Code sessions")?
            .withSymbolConfiguration(config)
            ?? NSImage()
        image.isTemplate = true
        return image
    }

    /// A colored status dot for a menu row.
    func dotImage(for state: SessionState) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color(for: state)]))
        let base = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)
            ?? NSImage()
        let image = base.withSymbolConfiguration(config) ?? base
        image.isTemplate = false
        return image
    }

    private func color(for state: SessionState) -> NSColor {
        switch state {
        case .working:     return NSColor(hex: 0xE0726B) // red
        case .needsReply:  return NSColor(hex: 0xE0A458) // orange
        case .idle:        return NSColor(hex: 0xD4C46A) // yellow
        case .safeToClose: return NSColor.systemGreen
        case .other:       return NSColor.secondaryLabelColor
        }
    }
}

extension NSColor {
    /// 0xRRGGBB convenience.
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
