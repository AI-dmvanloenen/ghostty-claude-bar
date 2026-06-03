import AppKit
import SwiftUI
import GhosttyClaudeBarCore

/// Hosts the SwiftUI `ReportView` in a real, reusable AppKit window. Created
/// lazily on first open; kept alive across closes (`isReleasedWhenClosed = false`).
@MainActor
final class ReportWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let monitor: SessionMonitor

    init(monitor: SessionMonitor) {
        self.monitor = monitor
        super.init()
    }

    func show() {
        if window == nil {
            let monitor = self.monitor
            let view = ReportView(
                monitor: monitor,
                onFocus: { uuid in Task.detached { GhosttyClient.focus(terminalID: uuid) } },
                onClose: { uuid in
                    Task.detached {
                        GhosttyClient.focus(terminalID: uuid)
                        GhosttyClient.sendText("/close", toTerminal: uuid)
                    }
                },
                onForceClose: { uuid in
                    // Hard close, no wrap-up — then refresh so the row drops once
                    // the session's process exits.
                    Task.detached {
                        GhosttyClient.closeTerminal(uuid)
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        await monitor.refreshAsync()
                    }
                },
                onNewSession: { SessionLauncher.promptAndLaunch() },
                onFixName: { row in
                    guard let uuid = row.terminalID, let sid = row.sessionId,
                          let cwd = row.cwd else { return }
                    Task.detached {
                        guard let title = NameSuggester.suggest(sessionId: sid, displayCwd: cwd) else { return }
                        GhosttyClient.sendText("/rename \(title)", toTerminal: uuid)
                    }
                },
                onReply: { uuid, text in
                    // Type the reply into that window + Enter; refresh so it flips
                    // to "working" once the turn starts.
                    Task.detached {
                        GhosttyClient.sendText(text, toTerminal: uuid, submit: true)
                        try? await Task.sleep(nanoseconds: 400_000_000)
                        await monitor.refreshAsync()
                    }
                }
            )
            let hosting = NSHostingController(rootView: view)
            let window = NSWindow(contentViewController: hosting)
            window.title = "Claude Code Sessions"
            // The demo set has six rows across four sections — open taller so the
            // whole spread fits in a screenshot without a manual resize.
            let demo = CommandLine.arguments.contains("--demo")
            window.setContentSize(NSSize(width: demo ? 700 : 660, height: demo ? 880 : 560))
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden            // our header is the title
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.appearance = NSAppearance(named: .darkAqua)
            window.backgroundColor = NSColor(red: 0x0E / 255, green: 0x10 / 255, blue: 0x14 / 255, alpha: 1)
            window.center()
            self.window = window
        }
        // Pull the dashboard to the front (the app already lives in the Dock).
        if let window { WindowActivation.present(window) }
        monitor.refreshAsync()
    }
}
