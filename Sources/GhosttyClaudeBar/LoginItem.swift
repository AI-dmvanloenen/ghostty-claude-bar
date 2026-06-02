import Foundation
import ServiceManagement

/// Launch-at-login, via `SMAppService.mainApp` (macOS 13+). The OS owns the real
/// state, so we read it back from `status` rather than caching a bool.
///
/// Only works for the packaged `.app` — a bare `swift run` binary has no bundle
/// identity for LaunchServices to register, so `isAvailable` is false in dev and
/// every call no-ops (Settings disables the toggle there with a hint).
enum LoginItem {
    /// True only when launched as a real bundle (a `CFBundleIdentifier` exists).
    static var isAvailable: Bool { Bundle.main.bundleIdentifier != nil }

    /// Whether the app is currently registered to open at login.
    static var isEnabled: Bool {
        guard isAvailable else { return false }
        return SMAppService.mainApp.status == .enabled
    }

    /// Register / unregister. Returns whether it succeeded (false in dev or on a
    /// thrown error, e.g. the user revoked it in System Settings → Login Items).
    @discardableResult
    static func setEnabled(_ on: Bool) -> Bool {
        guard isAvailable else { return false }
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            return true
        } catch {
            return false
        }
    }
}
