import Foundation

/// Which of the app's two external dependencies are present: Claude Code (its
/// `~/.claude` data dir) and the Ghostty terminal. Drives the dependency-aware
/// empty state, so a machine missing one gets an actionable message instead of a
/// blank "no sessions" list.
///
/// The Claude check is a pure filesystem test and lives here. Ghostty presence is
/// a LaunchServices/AppKit lookup, so the app layer computes that and feeds it
/// into `state(claudeInstalled:ghosttyInstalled:)` — keeping Core free of AppKit
/// and the decision itself unit-testable.
public enum DependencyState: Equatable, Sendable {
    case ready          // both present — an empty list just means "no live sessions"
    case noGhostty      // Claude Code present, Ghostty missing
    case noClaudeCode   // Ghostty present, Claude Code missing
    case neither        // neither installed
}

public enum Dependencies {
    /// Pure decision from the two presence flags. Unit-tested.
    public static func state(claudeInstalled: Bool, ghosttyInstalled: Bool) -> DependencyState {
        switch (claudeInstalled, ghosttyInstalled) {
        case (true, true):   return .ready
        case (true, false):  return .noGhostty
        case (false, true):  return .noClaudeCode
        case (false, false): return .neither
        }
    }

    /// Has Claude Code ever run here? Its data directory is the signal.
    public static var claudeInstalled: Bool {
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: Paths.claudeDir, isDirectory: &isDir)
        return exists && isDir.boolValue
    }
}
