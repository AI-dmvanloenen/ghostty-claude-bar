import Foundation
import GhosttyClaudeBarCore

/// Runs the `claude` CLI headlessly (Haiku) for the judge + name suggester.
/// No API key — uses the user's existing Claude Code auth. Guards against the
/// recursion its own call would trigger (its Stop hook re-invokes our binary)
/// and registers the spawned PID so the transient session doesn't ghost the UI.
///
/// Routes through `Shell.run` so it inherits the timeout watchdog + drained
/// stderr: a hung or chatty `claude -p` is killed at the deadline instead of
/// blocking the detached judge task forever (and leaving its PID pinned).
enum ClaudeCLI {
    /// Returns trimmed stdout, or nil if `claude` can't be found / errored.
    static func run(_ prompt: String) -> String? {
        guard let claude = path() else { return nil }
        var env = ProcessInfo.processInfo.environment
        env["GCB_JUDGE"] = "1" // recursion guard: our Stop hook no-ops on this

        // Hide the transient `claude -p` session (it writes its own session file)
        // from the UI for the moment it's alive.
        var pid: Int?
        let out = Shell.run(
            claude, ["-p", "--model", "haiku", prompt],
            timeout: 25, env: env,
            onLaunch: { p in pid = Int(p); IgnoredPIDs.shared.add(Int(p)) }
        )
        if let pid { IgnoredPIDs.shared.remove(pid) }
        return out?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func path() -> String? {
        if let override = ProcessInfo.processInfo.environment["GCB_CLAUDE"],
           FileManager.default.isExecutableFile(atPath: override) { return override }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        for p in ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        where FileManager.default.isExecutableFile(atPath: p) { return p }
        if let found = Shell.run("/bin/zsh", ["-lc", "command -v claude"], timeout: 5)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !found.isEmpty,
           FileManager.default.isExecutableFile(atPath: found) { return found }
        return nil
    }
}
