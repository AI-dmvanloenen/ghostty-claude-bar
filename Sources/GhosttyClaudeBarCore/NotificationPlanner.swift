import Foundation

/// Decides which notifications to fire as session states change over time — the
/// pure, testable core of the notify-on-transition logic (the app layer just
/// posts whatever this returns). Kept here, not in the AppKit target, so the
/// dedupe rules can be unit-tested without UserNotifications.
///
/// Two correctness guards, both learned the hard way:
/// - **No retracted alarms:** while a Stop verdict is still `awaitingJudge` (the
///   instant heuristic guess, before Haiku refines it) we hold the ping. So a
///   heuristic WAITING that Haiku flips to DONE never fires a "needs reply" that
///   it immediately has to contradict with a "done".
/// - **No flicker spam:** needs-reply pings dedupe on the verdict's `ts`, so a
///   session that blips busy→needsReply (e.g. a background agent briefly marking
///   it busy) re-pings only on a *genuinely new* turn-end, not every flicker.
public struct NotificationPlanner {
    public enum Event: Equatable, Sendable { case needsReply, done }
    public struct Plan: Sendable { public let event: Event; public let row: TabRow }

    /// State of each session at the previous snapshot.
    private var prevStates: [String: SessionState] = [:]
    /// The verdict `ts` we last pinged for each session (sidecar-backed states).
    private var notifiedTS: [String: Double] = [:]
    /// Sessions pinged this episode via the no-`ts` heuristic path; cleared when
    /// the session leaves needs-reply.
    private var heuristicNotified: Set<String> = []
    /// First call is the baseline — it announces nothing already-open.
    private var hasBaseline = false

    public init() {}

    /// Fold a fresh snapshot in; return the notifications to fire for it.
    public mutating func plan(_ rows: [TabRow]) -> [Plan] {
        var out: [Plan] = []
        for r in rows {
            // Reset the heuristic latch once a session is no longer waiting.
            if r.state != .needsReply { heuristicNotified.remove(r.id) }

            guard hasBaseline else { continue }
            // Hold the ping until the verdict settles (DONE/WAITING judged).
            guard !r.awaitingJudge else { continue }
            let prev = prevStates[r.id]

            switch r.state {
            case .needsReply:
                if let ts = r.verdictTS {
                    if notifiedTS[r.id] != ts {
                        notifiedTS[r.id] = ts
                        out.append(Plan(event: .needsReply, row: r))
                    }
                } else if heuristicNotified.insert(r.id).inserted {
                    out.append(Plan(event: .needsReply, row: r))
                }
            case .safeToClose:
                if prev == .working || prev == .needsReply {
                    out.append(Plan(event: .done, row: r))
                }
            default:
                break
            }
        }

        // Advance prevStates — but HOLD the last settled state for any row still
        // `awaitingJudge`. Otherwise the instant heuristic's guess (e.g. a DONE
        // turn → `.safeToClose`) overwrites the prior `.working`, so when the Haiku
        // verdict settles to that same state it no longer looks like a transition
        // and the `.done` ping is silently swallowed.
        var next: [String: SessionState] = [:]
        for r in rows where next[r.id] == nil {
            next[r.id] = (r.awaitingJudge ? prevStates[r.id] : nil) ?? r.state
        }
        prevStates = next
        hasBaseline = true

        // Keep the dedupe maps bounded — drop entries for sessions that are gone.
        let live = Set(rows.map(\.id))
        notifiedTS = notifiedTS.filter { live.contains($0.key) }
        heuristicNotified = heuristicNotified.intersection(live)
        return out
    }
}
