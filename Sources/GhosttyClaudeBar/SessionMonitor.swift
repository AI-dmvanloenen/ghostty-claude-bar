import AppKit
import Foundation
import GhosttyClaudeBarCore

/// Single source of truth for the current sessions. Owns the refresh triggers
/// (FSEvents on `~/.claude/sessions/` + a backstop timer) and publishes `[TabRow]`
/// so both the SwiftUI report window (`@ObservedObject`) and the AppKit menu-bar
/// icon (`onUpdate` callback) stay in sync from one collect.
@MainActor
final class SessionMonitor: ObservableObject {
    @Published private(set) var rows: [TabRow] = []
    /// Which external dependencies (Claude Code, Ghostty) are present — drives the
    /// dependency-aware empty state. Recomputed each refresh, so installing a
    /// missing dependency mid-session is picked up on the next collect.
    @Published private(set) var dependencyState: DependencyState = .ready
    @Published private(set) var lastUpdated: Date = .distantPast

    /// Called on the main actor after every refresh — used by the status item to
    /// repaint its icon without pulling in Combine.
    var onUpdate: ((SessionMonitor) -> Void)?

    private var timer: Timer?
    private var watcher: FSEventsWatcher?
    private(set) var interval: TimeInterval

    /// When set (the `--demo` flag), the monitor is frozen on this fixed sample
    /// set: no FSEvents / timer / judge / notifications and no `~/.claude` reads.
    /// Used only to render the report window for screenshots.
    private let demoRows: [TabRow]?

    private lazy var judge = JudgeService { [weak self] in self?.refreshAsync() }

    // Coalesce bursts: while a collect runs, extra requests set `pending` and one
    // trailing collect runs after — so mid-turn FSEvents storms don't thrash.
    private var refreshing = false
    private var pending = false

    init(interval: TimeInterval, demoRows: [TabRow]? = nil) {
        self.interval = interval
        self.demoRows = demoRows
    }

    func start() {
        if let demoRows { applyDemo(demoRows); return }
        refreshAsync()
        installTimer()
        let watcher = FSEventsWatcher(path: Paths.sessionsDir) { [weak self] in
            MainActor.assumeIsolated { self?.refreshAsync() }
        }
        watcher.start()
        self.watcher = watcher
    }

    func setInterval(_ newInterval: TimeInterval) {
        interval = newInterval
        installTimer()
    }

    private func installTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshAsync() }
        }
    }

    /// Collect off-main, apply on main. Coalesced so overlapping requests don't
    /// stack up into redundant collects.
    func refreshAsync() {
        if let demoRows { applyDemo(demoRows); return }
        if refreshing { pending = true; return }
        refreshing = true
        Task.detached(priority: .utility) {
            let rows = Collector.collect()
            await MainActor.run {
                self.apply(rows)
                self.refreshing = false
                if self.pending {
                    self.pending = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.refreshAsync() }
                }
            }
        }
    }

    /// Collect synchronously (for the menu's fresh-on-open path). ~100ms.
    @discardableResult
    func refreshSync() -> [TabRow] {
        if let demoRows { applyDemo(demoRows); return demoRows }
        let rows = Collector.collect()
        apply(rows)
        return rows
    }

    /// Seed the published rows from the demo set, skipping the entire live path
    /// (notifications, judge, dependency probe). The refresh button + menu re-open
    /// route here too, so they re-seed instead of blanking the demo window.
    private func applyDemo(_ rows: [TabRow]) {
        self.rows = rows
        self.dependencyState = .ready
        self.lastUpdated = Date()
        onUpdate?(self)
    }

    /// The pure dedupe/transition logic (unit-tested in Core); we just post what
    /// it decides.
    private var planner = NotificationPlanner()

    private func apply(_ rows: [TabRow]) {
        notifyTransitions(rows)
        self.rows = rows
        self.dependencyState = Dependencies.state(
            claudeInstalled: Dependencies.claudeInstalled,
            ghosttyInstalled: Self.ghosttyInstalled)
        self.lastUpdated = Date()
        onUpdate?(self)
        judge.scan() // refine any freshly-finished turns with Haiku
    }

    /// Is Ghostty installed? A LaunchServices lookup by bundle id. Only consulted
    /// to pick the empty-state copy when there are no rows to show.
    private static var ghosttyInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.mitchellh.ghostty") != nil
    }

    /// Fire a native notification when a session newly needs you, or just
    /// finished. The decision (baseline skip, await-judge hold, flicker dedupe)
    /// lives in `NotificationPlanner`; see its doc for the why.
    private func notifyTransitions(_ rows: [TabRow]) {
        for plan in planner.plan(rows) {
            switch plan.event {
            case .needsReply: Notifier.post(.needsReply, row: plan.row)
            case .done:       Notifier.post(.done, row: plan.row)
            }
        }
    }

    /// Rows grouped by state in display order.
    func grouped() -> [(state: SessionState, rows: [TabRow])] {
        SessionState.allCases.compactMap { state in
            let group = rows.filter { $0.state == state }
            return group.isEmpty ? nil : (state, group)
        }
    }

    var needsReply: Bool { rows.contains { $0.state == .needsReply } }
}
