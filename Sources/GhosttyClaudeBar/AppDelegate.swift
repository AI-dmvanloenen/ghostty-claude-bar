import AppKit
import GhosttyClaudeBarCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: SessionMonitor?
    private var statusController: StatusItemController?
    private var reportWindow: ReportWindowController?
    private var settingsWindow: SettingsWindowController?
    private var debugSignal: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIcon.install() // real Dock / Cmd-Tab icon (no bundled .icns in dev)
        Notifier.requestAuthorizationIfAvailable() // packaged .app only; no-op in dev

        // `--demo` freezes the monitor on a curated sample set (no live reads) so
        // the report window can be screenshotted for the README.
        let demo = CommandLine.arguments.contains("--demo")
        let monitor = SessionMonitor(
            interval: AppSettings.refreshInterval,
            demoRows: demo ? DemoData.demoRows() : nil)
        let reportWindow = ReportWindowController(monitor: monitor)
        let settingsWindow = SettingsWindowController(monitor: monitor)

        statusController = StatusItemController(
            monitor: monitor,
            onOpenReport: { reportWindow.show() },
            onOpenSettings: { settingsWindow.show() }
        )

        self.monitor = monitor
        self.reportWindow = reportWindow
        self.settingsWindow = settingsWindow

        monitor.start()
        installDebugSignalHandler()

        // Convenience for launching straight into the window (demo / dev).
        if demo || CommandLine.arguments.contains("--open-report") {
            reportWindow.show()
        }
    }

    /// `kill -USR1 <pid>` fires one sample notification through the real
    /// `Notifier` path. Unlike the `--test-notify` flag (which runs a fresh,
    /// directly-exec'd process that may lack bundle identity → osascript
    /// fallback), this runs INSIDE the already-launched app, so it exercises the
    /// genuine UserNotifications path with the app's real bundle id + icon.
    private func installDebugSignalHandler() {
        signal(SIGUSR1, SIG_IGN) // don't let the default action terminate us
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler {
            MainActor.assumeIsolated {
                let row = TabRow(
                    id: "sigtest", title: "ghostty-claude-bar",
                    cwd: "~/GitHub/ghostty-claude-bar", ageText: "2m",
                    state: .needsReply, reason: "waiting on you",
                    // Valid-form (but fake) UUID so the banner shows the Reply
                    // field; a typed reply harmlessly matches no real terminal.
                    terminalID: "00000000-0000-0000-0000-000000000000",
                    lastMessage: "Test from the running app — does this look rich (icon + this text)?"
                )
                Notifier.post(.needsReply, row: row)
            }
        }
        src.resume()
        debugSignal = src
    }

    // We're a .regular Dock app but driven from the menu bar — closing the
    // report window must keep the app (and its Dock icon) alive.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    // Clicking the Dock icon with no window open reopens the dashboard.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { reportWindow?.show() }
        return true
    }
}
