import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var monitor: SessionMonitor?
    private var statusController: StatusItemController?
    private var reportWindow: ReportWindowController?
    private var settingsWindow: SettingsWindowController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIcon.install() // real Dock / Cmd-Tab icon (no bundled .icns in dev)
        Notifier.requestAuthorizationIfAvailable() // packaged .app only; no-op in dev

        let monitor = SessionMonitor(interval: AppSettings.refreshInterval)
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

        // Convenience for launching straight into the window (demo / dev).
        if CommandLine.arguments.contains("--open-report") {
            reportWindow.show()
        }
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
