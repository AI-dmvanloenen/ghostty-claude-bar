import AppKit
import GhosttyClaudeBarCore

/// Owns the `NSStatusItem` and builds its dropdown from `SessionMonitor`.
///
/// The menu rebuilds synchronously on open (`menuNeedsUpdate`) so it's always
/// current; the icon repaints whenever the monitor refreshes (its `onUpdate`).
/// All refresh scheduling lives in the monitor, not here.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let renderer = IconRenderer()
    private let badge = StatusBadgeView()
    private let menu = NSMenu()
    private let monitor: SessionMonitor
    private let onOpenReport: () -> Void
    private let onOpenSettings: () -> Void

    init(monitor: SessionMonitor, onOpenReport: @escaping () -> Void, onOpenSettings: @escaping () -> Void) {
        self.monitor = monitor
        self.onOpenReport = onOpenReport
        self.onOpenSettings = onOpenSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        menu.delegate = self
        statusItem.menu = menu
        if let button = statusItem.button {
            button.image = renderer.statusBarImage(needsReply: false)
            button.imagePosition = .imageOnly
            // Badge overlays the glyph's top-right corner (Dropbox-style). It's a
            // subview, not part of the button image, so the glyph stays a template.
            button.addSubview(badge)
            badge.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                badge.trailingAnchor.constraint(equalTo: button.trailingAnchor),
                badge.topAnchor.constraint(equalTo: button.topAnchor),
            ])
        }

        monitor.onUpdate = { [weak self] m in self?.applyIcon(m) }
    }

    private func applyIcon(_ monitor: SessionMonitor) {
        guard let button = statusItem.button else { return }
        button.image = renderer.statusBarImage(needsReply: monitor.needsReply)
        button.imagePosition = .imageOnly
        badge.count = monitor.rows.count
    }

    // MARK: - NSMenuDelegate (fresh-on-open)

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Populate from cache so the menu opens INSTANTLY. The cache is kept fresh
        // by FSEvents + the timer, so it's current within ~1s of any change. Only
        // the very first open (cold cache) pays for a synchronous collect.
        let rows = monitor.rows.isEmpty ? monitor.refreshSync() : monitor.rows
        populate(menu, with: rows)
        monitor.refreshAsync() // refresh for the next open + the icon
    }

    private func populate(_ menu: NSMenu, with rows: [TabRow]) {
        menu.removeAllItems()

        if rows.isEmpty {
            let empty = NSMenuItem(title: "No open Ghostty windows", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }

        for row in rows {
            let item = NSMenuItem(title: row.menuTitle,
                                  action: #selector(focusRow(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.image = renderer.dotImage(for: row.state)
            item.toolTip = [row.cwd, row.reason].compactMap { $0 }.joined(separator: " — ")
            item.representedObject = row.terminalID
            item.isEnabled = row.terminalID != nil
            menu.addItem(item)
        }

        menu.addItem(.separator())

        addItem(to: menu, "Open", #selector(openReport), key: "o")
        addItem(to: menu, "New session…", #selector(newSession), key: "n")
        addItem(to: menu, "Refresh", #selector(refresh), key: "r")
        addItem(to: menu, "Settings…", #selector(openSettings), key: ",")
        menu.addItem(.separator())
        addItem(to: menu, "Quit ghostty-claude-bar", #selector(quit), key: "q")
    }

    private func addItem(to menu: NSMenu, _ title: String, _ action: Selector, key: String) {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    // MARK: - Actions

    @objc private func focusRow(_ sender: NSMenuItem) {
        guard let uuid = sender.representedObject as? String, !uuid.isEmpty else { return }
        Task.detached { GhosttyClient.focus(terminalID: uuid) }
    }

    @objc private func refresh() { monitor.refreshAsync() }
    @objc private func newSession() { SessionLauncher.promptAndLaunch() }
    @objc private func openReport() { onOpenReport() }
    @objc private func openSettings() { onOpenSettings() }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// Small red count badge pinned to the status-item button's top-right corner,
/// like the Dropbox menu-bar badge. Drawn as a separate subview (not baked into
/// the button image) on purpose: the `terminal` glyph stays a template image, so
/// it keeps auto-adapting to light/dark menu bars and inverting on click, while
/// this badge carries its own colour. Hidden at zero; collapses to a circle for a
/// single digit and grows to a pill for more. `hitTest` returns nil so clicks fall
/// through to the button and still open the menu.
@MainActor
final class StatusBadgeView: NSView {
    var count: Int = 0 {
        didSet {
            guard count != oldValue else { return }
            isHidden = count <= 0
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    private let fill = NSColor(hex: 0xFF3B30) // notification red
    private var label: String { count > 99 ? "99+" : "\(count)" }
    private var font: NSFont { .systemFont(ofSize: 9, weight: .bold) }

    override var isFlipped: Bool { false }

    override var intrinsicContentSize: NSSize {
        let h: CGFloat = 13
        let w = max(h, (label as NSString).size(withAttributes: [.font: font]).width + 6)
        return NSSize(width: w, height: h)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard count > 0 else { return }
        let r = bounds
        fill.setFill()
        NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2).fill()
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.white,
            .paragraphStyle: para,
        ]
        let ts = (label as NSString).size(withAttributes: attrs)
        (label as NSString).draw(at: NSPoint(x: r.midX - ts.width / 2, y: r.midY - ts.height / 2),
                                 withAttributes: attrs)
    }
}
