import AppKit
import GhosttyClaudeBarCore

// Claude Code hook entry points — run, write a verdict sidecar, exit. No GUI,
// no model call (the running app refines Stop verdicts with Haiku).
if CommandLine.arguments.contains("--stop-hook") {
    HookRunner.runStopHook()
    exit(0)
}
if CommandLine.arguments.contains("--notify-hook") {
    HookRunner.runNotificationHook()
    exit(0)
}

// Install / remove the Claude Code hooks in ~/.claude/settings.json.
if CommandLine.arguments.contains("--install-hooks") {
    print(HookInstaller.install())
    exit(0)
}
if CommandLine.arguments.contains("--uninstall-hooks") {
    print(HookInstaller.uninstall())
    exit(0)
}

// Debug: list registered custom font families and exit.
if CommandLine.arguments.contains("--fonts") {
    FontLoader.registerBundledFonts()
    print("Martian: \(FontLoader.families(matching: "martian"))")
    print("Plex:    \(FontLoader.families(matching: "plex"))")
    exit(0)
}

// Packaging: write a full `.iconset` directory (consumed by `iconutil` in
// scripts/package-app.sh to build AppIcon.icns) and exit. Reuses the live icon
// art so the bundled .icns can never drift from what the app draws at runtime.
if let i = CommandLine.arguments.firstIndex(of: "--export-iconset") {
    let dir = CommandLine.arguments.indices.contains(i + 1)
        ? CommandLine.arguments[i + 1]
        : "GhosttyClaudeBar.iconset"
    // Top-level main runs on the main thread; AppIcon is @MainActor.
    MainActor.assumeIsolated {
        do {
            try AppIcon.exportIconset(to: dir)
            print("Wrote iconset → \(dir)")
        } catch {
            FileHandle.standardError.write(Data("export-iconset failed: \(error)\n".utf8))
            exit(1)
        }
    }
    exit(0)
}

// Debug: fire one sample notification through the real Notifier path (UN when
// packaged, osascript in dev), then exit. Notifications can't be verified
// headlessly otherwise — run the packaged .app's binary to see the branded,
// clickable version (grant permission on first launch). A short runloop keeps
// the process alive long enough for UNUserNotificationCenter to deliver.
if CommandLine.arguments.contains("--test-notify") {
    MainActor.assumeIsolated {
        Notifier.requestAuthorizationIfAvailable()
        let row = TabRow(
            id: "test", title: "ghostty-claude-bar",
            cwd: "~/GitHub/ghostty-claude-bar", ageText: "2m",
            state: .needsReply, reason: "waiting on you",
            terminalID: nil,
            lastMessage: "Want me to update CLAUDE.md once you confirm this fires?"
        )
        // Small delay so a first-run permission grant can resolve before we post.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            MainActor.assumeIsolated { Notifier.post(.needsReply, row: row) }
        }
    }
    RunLoop.main.run(until: Date().addingTimeInterval(4))
    exit(0)
}

// Debug path: print the collected rows and exit (no GUI). Handy for verifying
// the data layer against the real ~/.claude without launching the menu bar.
if CommandLine.arguments.contains("--print") {
    let rows = Collector.collect()
    for r in rows {
        let dot: String
        switch r.state {
        case .working: dot = "🔴"
        case .needsReply: dot = "🟠"
        case .idle: dot = "🟡"
        case .safeToClose: dot = "🟢"
        case .other: dot = "⚪"
        }
        let term = r.terminalID.map { String($0.prefix(8)) } ?? "—"
        print("\(dot) [\(term)] \(r.menuTitle) — \(r.reason ?? "")")
    }
    print("— \(rows.count) row(s)")
    exit(0)
}

FontLoader.registerBundledFonts()

// Menu-bar app with a *persistent* Dock presence: `.regular` keeps the Dock
// icon + Cmd-Tab entry visible the whole time it runs, so closing the report
// window never makes it look quit (the menu-bar item stays either way). It does
// NOT terminate on last-window-close — see AppDelegate.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
