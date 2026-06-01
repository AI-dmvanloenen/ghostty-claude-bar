import AppKit

/// Draws the app/Dock/Cmd-Tab icon at runtime (the dev binary has no bundled
/// .icns, so without this macOS shows a generic "EXEC" placeholder). On-brand:
/// a dark squircle with a window glyph and the three signature status dots.
@MainActor
enum AppIcon {
    static func install() {
        NSApp.applicationIconImage = make()
    }

    static func make(size: CGFloat = 512) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size))
        image.lockFocus()
        draw(size: size)
        image.unlockFocus()
        return image
    }

    /// Render the icon to PNG data at an exact *pixel* size — `NSImage.lockFocus`
    /// renders at the display's backing scale, so for deterministic .icns output
    /// we draw straight into a fixed-size bitmap rep instead.
    static func pngData(pixels px: Int) -> Data? {
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = NSSize(width: px, height: px)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        draw(size: CGFloat(px))
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// Write a full `.iconset` directory (every size `iconutil` expects), so the
    /// packaging script can turn it into `AppIcon.icns`. The icon stays defined
    /// once, here in code — no separate art file to drift out of sync.
    static func exportIconset(to dir: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        // (point size, @scale) pairs Apple's iconutil consumes.
        let specs: [(pt: Int, scale: Int)] = [
            (16, 1), (16, 2), (32, 1), (32, 2), (128, 1),
            (128, 2), (256, 1), (256, 2), (512, 1), (512, 2),
        ]
        for spec in specs {
            guard let data = pngData(pixels: spec.pt * spec.scale) else { continue }
            let name = spec.scale == 1
                ? "icon_\(spec.pt)x\(spec.pt).png"
                : "icon_\(spec.pt)x\(spec.pt)@2x.png"
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
        }
    }

    /// Entry point shared by the live `NSImage` path (`make`) and the bitmap
    /// export path (`pngData`). macOS app icons don't fill the canvas — the
    /// rounded body sits in ~80% of the grid with a transparent margin, so it
    /// matches the size of the neighbouring system icons. We inset into that
    /// body box and draw the artwork (every coordinate is relative to `size`,
    /// so passing the body size lines everything up automatically).
    private static func draw(size: CGFloat) {
        let inset = size * 0.0977          // 100/1024, Apple's icon-grid margin
        let body = size - inset * 2
        guard let ctx = NSGraphicsContext.current else { return }
        ctx.saveGraphicsState()
        let xform = NSAffineTransform()
        xform.translateX(by: inset, yBy: inset)
        xform.concat()
        drawBody(size: body)
        ctx.restoreGraphicsState()
    }

    /// The actual artwork, drawn into the current (inset) graphics context.
    private static func drawBody(size: CGFloat) {
        let rect = NSRect(x: 0, y: 0, width: size, height: size)
        let squircle = NSBezierPath(roundedRect: rect, xRadius: size * 0.225, yRadius: size * 0.225)

        // Dark gradient body.
        NSGradient(colors: [NSColor(hex: 0x1D2330), NSColor(hex: 0x0B0D11)])?
            .draw(in: squircle, angle: -90)

        // Warm ambient glow from the top.
        squircle.addClip()
        NSGradient(colors: [NSColor(hex: 0xF7B25C).withAlphaComponent(0.30), .clear])?
            .draw(fromCenter: NSPoint(x: size * 0.5, y: size * 0.92), radius: 0,
                  toCenter: NSPoint(x: size * 0.5, y: size * 0.92), radius: size * 0.62,
                  options: [])

        // Window glyph, light, upper-centre.
        let glyphConfig = NSImage.SymbolConfiguration(pointSize: size * 0.40, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor(hex: 0xEDEFF2)]))
        if let glyph = NSImage(systemSymbolName: "macwindow", accessibilityDescription: nil)?
            .withSymbolConfiguration(glyphConfig) {
            let gs = glyph.size
            glyph.draw(in: NSRect(x: (size - gs.width) / 2, y: size * 0.40,
                                  width: gs.width, height: gs.height))
        }

        // Three signature status dots.
        let dotColors = [NSColor(hex: 0xFF6B66), NSColor(hex: 0xF7B25C), NSColor(hex: 0x5FD08A)]
        let r = size * 0.050
        let gap = size * 0.085
        let totalW = CGFloat(dotColors.count - 1) * gap
        let startX = size * 0.5 - totalW / 2
        let y = size * 0.26
        for (i, color) in dotColors.enumerated() {
            let cx = startX + CGFloat(i) * gap
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: cx - r, y: y - r, width: r * 2, height: r * 2)).fill()
        }
    }
}
