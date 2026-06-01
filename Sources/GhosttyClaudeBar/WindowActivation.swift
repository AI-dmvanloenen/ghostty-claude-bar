import AppKit

/// The app runs as a regular Dock app (`.regular`, set once at launch) so its
/// Dock icon + Cmd-Tab entry stay visible the whole time it's running — closing
/// the report window must NOT make it look quit. This just brings a window to
/// the front and activates the app; we never drop back to `.accessory`.
@MainActor
enum WindowActivation {
    /// Show a window and pull the app to the front.
    static func present(_ window: NSWindow) {
        NSApp.setActivationPolicy(.regular)   // idempotent; guards against any drift
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
