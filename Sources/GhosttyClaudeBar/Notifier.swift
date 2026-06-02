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
    /// Category + action identifiers for the inline "Reply" text field on a
    /// needs-reply banner (UN routes the typed text back to our delegate).
    static let replyCategoryID = "GCB_NEEDS_REPLY"
    static let replyActionID = "GCB_REPLY"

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

        // A "Reply" text-input action so you can answer a waiting session straight
        // from the banner — the typed text is injected into that Ghostty window.
        let reply = UNTextInputNotificationAction(
            identifier: replyActionID,
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Reply to Claude…"
        )
        let category = UNNotificationCategory(
            identifier: replyCategoryID,
            actions: [reply],
            intentIdentifiers: [],
            options: []
        )
        center.setNotificationCategories([category])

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
            // Offer the inline Reply field only when it's a waiting session we can
            // actually inject into (matched, confident window).
            let replyable = event == .needsReply && row.terminalID != nil && !row.isGuessed
            postUN(title: title, subtitle: subtitle, body: body,
                   terminalID: row.terminalID, replyable: replyable)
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

    private static func postUN(title: String, subtitle: String, body: String, terminalID: String?, replyable: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.subtitle = subtitle
        content.body = body
        content.sound = .default
        if let terminalID { content.userInfo = ["terminalID": terminalID] }
        if replyable { content.categoryIdentifier = replyCategoryID }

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
        // Route through Shell.run for the watchdog + drained stderr, and so a
        // newline in any field can't break the generated AppleScript (esc flattens
        // them) — the bare Process here previously left stderr undrained and never
        // reaped the child.
        Shell.run("/usr/bin/osascript", ["-e", script])
    }

    /// Escape for an AppleScript double-quoted literal (newlines flattened too).
    private static func esc(_ s: String) -> String {
        GhosttyClient.escapeForAppleScript(s)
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

    /// Typed a reply → inject it into that Ghostty window (answer without leaving
    /// the banner). Plain tap → focus the window. `GhosttyClient` calls are
    /// nonisolated + thread-safe, so the framework's callback queue is fine.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let id = response.notification.request.content.userInfo["terminalID"] as? String
        if let textResponse = response as? UNTextInputNotificationResponse {
            let reply = textResponse.userText.trimmingCharacters(in: .whitespacesAndNewlines)
            if let id, !reply.isEmpty {
                GhosttyClient.sendText(reply, toTerminal: id, submit: true)
            }
        } else if let id {
            GhosttyClient.focus(terminalID: id)
        }
        completionHandler()
    }
}
