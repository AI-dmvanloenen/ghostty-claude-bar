import Foundation
import UserNotifications
import GhosttyClaudeBarCore

/// Posts macOS notifications about session transitions, with rich, actionable
/// content — project · state · the actual question Claude asked — and
/// click-to-focus.
///
/// Delivery has two backends, chosen by whether a bundle identifier is present:
/// - **Packaged `.app`** → the `UserNotifications` framework: branded app icon,
///   sound, and a tap that focuses the Ghostty window for that session
///   (`terminalID` rides along in `userInfo`).
/// - **Bare dev binary** (`swift run`, no Info.plist) → `osascript display
///   notification`. `UNUserNotificationCenter.current()` would *crash* without a
///   bundle id, so we never reach it there. The content is the same either way;
///   only the icon/clickability differ.
@MainActor
enum Notifier {
    /// Why a notification is firing — drives the headline phrase.
    enum Event {
        case needsReply
        case done

        var phrase: String {
            switch self {
            case .needsReply: return "Needs your reply"
            case .done:       return "Done — safe to close"
            }
        }
    }

    /// UserNotifications is only safe when we're a real bundle; the dev binary
    /// has no `CFBundleIdentifier` and `UNUserNotificationCenter.current()` traps.
    private static var canUseUN: Bool { Bundle.main.bundleIdentifier != nil }

    private static let delegate = NotificationDelegate()
    private static var authRequested = false

    /// Ask for notification permission once, at launch. No-op on the dev binary
    /// (no bundle id), so it never trips the trap there.
    static func requestAuthorizationIfAvailable() {
        guard canUseUN, !authRequested else { return }
        authRequested = true
        let center = UNUserNotificationCenter.current()
        center.delegate = delegate
        // The completion fires on UN's background XPC queue. Mark it @Sendable so
        // it carries NO actor isolation — otherwise, because this method is
        // @MainActor, the closure inherits main-actor isolation and Swift 6's
        // executor assertion traps (SIGTRAP) when UN calls it off the main thread.
        center.requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
    }

    /// Fire a notification for a session that just transitioned.
    static func post(_ event: Event, row: TabRow) {
        let title = projectName(for: row)
        let subtitle = subtitle(event: event, row: row)
        let body = body(for: row)

        if canUseUN {
            postUN(title: title, subtitle: subtitle, body: body, terminalID: row.terminalID)
        } else {
            postOsascript(title: title, subtitle: subtitle, body: body)
        }
    }

    // MARK: - Content

    /// The headline: the project folder name — the most stable "which one is this".
    /// Falls back to the window/topic title when there's no cwd.
    private static func projectName(for row: TabRow) -> String {
        if let cwd = row.cwd {
            let base = (cwd as NSString).lastPathComponent
            if !base.isEmpty, base != "/", base != "~" { return base }
        }
        return row.title.isEmpty ? "Claude session" : row.title
    }

    /// State + age, e.g. "Needs your reply · 2m" / "Done — safe to close · 5m".
    private static func subtitle(event: Event, row: TabRow) -> String {
        if let age = row.ageText, !age.isEmpty {
            return "\(event.phrase) · \(age)"
        }
        return event.phrase
    }

    /// The body: the last thing Claude said (the actual question, for needs-reply).
    /// Falls back so the body is NEVER empty — an empty osascript body renders as
    /// the literal placeholder "Notification".
    private static func body(for row: TabRow) -> String {
        if let m = row.lastMessage, !m.isEmpty { return m }
        if !row.title.isEmpty { return row.title }
        return row.reason ?? "Tap to view."
    }

    // MARK: - UserNotifications backend

    private static func postUN(title: String, subtitle: String, body: String, terminalID: String?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        if let terminalID { content.userInfo = ["terminalID": terminalID] }

        let request = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil // deliver immediately
        )
        UNUserNotificationCenter.current().add(request)
    }

    // MARK: - osascript backend (dev binary)

    private static func postOsascript(title: String, subtitle: String, body: String) {
        let script = "display notification \"\(esc(body))\" "
            + "with title \"\(esc(title))\" subtitle \"\(esc(subtitle))\""
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardError = Pipe()
        try? process.run()
    }

    private static func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// Handles a tap on a notification → focus the matching Ghostty window. Lives
/// outside `Notifier` so it can be an `NSObject` the notification center retains
/// as its delegate.
private final class NotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// Show the banner + play the sound even when our app is the active one
    /// (it's a `.regular` Dock app, so it can be frontmost when a turn finishes).
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    /// Tap → focus the Ghostty window for that session. `GhosttyClient.focus` is
    /// nonisolated and thread-safe, so the framework's callback queue is fine.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if let id = response.notification.request.content.userInfo["terminalID"] as? String {
            GhosttyClient.focus(terminalID: id)
        }
        completionHandler()
    }
}
