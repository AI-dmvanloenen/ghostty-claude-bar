import Foundation

/// Decides a session's `SessionState` + a human reason, porting the Python
/// `recommend()`. Order matters: `busy` always wins, then the model-judged Stop
/// verdict, then heuristics on the last assistant message + idle age.
public enum Recommender {
    /// Phrases that put the ball in the user's court — a BLOCKING ask. An optional
    /// "want me to also…?" offer is deliberately NOT here: that's a finished turn
    /// offering extra help, not a session stuck waiting on you.
    static let questionHints = [
        "should i", "shall i", "do you want", "which one",
        "ready to proceed", "which would you", "let me know which",
    ]
    /// Completion phrases that can appear anywhere in the final message.
    static let doneHints = [
        "done.", "complete.", "completed.", "finished.", "all set", "summary:",
        "wrapped up", "all done", "✅", "ready for review", "ready to merge",
        "good to go", "nothing left",
    ]
    /// Done-words that signal completion when they OPEN the message, regardless of
    /// trailing punctuation ("Done —", "Done!", "Completed:", "Finished,").
    static let doneLeads = ["done", "completed", "finished", "task complete"]

    /// A session goes "quiet long enough to likely be safe to close" after this
    /// many hours with no pending question — whether it was tagged WAITING by the
    /// judge or just went idle. Short on purpose: surfacing closable tabs is the
    /// whole point. A genuine pending question keeps it needs-reply at any age.
    static let quietHours = 2.0

    /// True when the last message reads as a completion: a done-phrase anywhere,
    /// or a done-word opening the message.
    static func looksDone(_ lower: String) -> Bool {
        if doneHints.contains(where: { lower.contains($0) }) { return true }
        let head = lower.drop(while: { $0 == " " || $0 == "\n" }).prefix(13)
        return doneLeads.contains { head.hasPrefix($0) }
    }

    public struct Verdict {
        public let state: SessionState
        public let reason: String
        /// Timestamp (epoch secs) of the hook verdict this state came from, when
        /// any — lets the notifier tell a genuinely new turn-end from a flicker.
        public let verdictTS: Double?
        /// True while a Stop-hook heuristic verdict is still awaiting the Haiku
        /// refine — the notifier holds its ping until the verdict settles, so a
        /// wrong heuristic guess never fires a notification it has to retract.
        public let awaitingJudge: Bool
        public init(state: SessionState, reason: String, verdictTS: Double? = nil, awaitingJudge: Bool = false) {
            self.state = state
            self.reason = reason
            self.verdictTS = verdictTS
            self.awaitingJudge = awaitingJudge
        }
    }

    public static func recommend(session: Session, lastText: String?, now: Date) -> Verdict {
        let ageH = session.ageHours(now: now)
        let age = fmtAge(ageH)
        let hookVerdict = readVerdict(sessionId: session.sessionId)

        // `busy` always means working — including while background agents / a
        // workflow run (Claude Code keeps the session busy then, even though the
        // main loop is quiet and the session file's updatedAt goes stale). A
        // Notification verdict must NOT override this: notifications fire for
        // noisy reasons (session-limit warnings, idle pings), and during long
        // background work a stale WAITING would wrongly read as "needs reply".
        if session.status == "busy" {
            return Verdict(state: .working, reason: "busy — working now")
        }

        // Does the last message actually put the ball in the user's court? A
        // trailing "?" or a blocking-question hint = a real ask. This is the
        // gatekeeper for needs-reply: NO age-based "safe to close" below ever
        // overrides a genuine pending question.
        let lower = (lastText ?? "").lowercased()
        let pendingQuestion = !lower.isEmpty
            && (lower.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
                || questionHints.contains { lower.contains($0) })
        let hintDone = looksDone(lower)

        // Stop-hook / Notification verdict — a model (or the notify hook) judged
        // the turn.
        switch hookVerdict?.state {
        case "DONE":
            return Verdict(state: .safeToClose, reason: "done — Claude judged complete · idle \(age)",
                           verdictTS: hookVerdict?.ts, awaitingJudge: hookVerdict?.needsJudge ?? false)
        case "WAITING":
            // Keep it yellow only while it plausibly still needs you: a real
            // pending question (forever), or until it's been quiet for
            // `quietHours`. After that an offer-only "waiting" — the judge tends
            // to over-tag finished-but-chatty turns this way — decays to
            // safe-to-close, so genuinely-done tabs actually turn green.
            if pendingQuestion || ageH <= quietHours {
                return Verdict(state: .needsReply, reason: "waiting on you · \(age) idle",
                               verdictTS: hookVerdict?.ts, awaitingJudge: hookVerdict?.needsJudge ?? false)
            }
        default:
            break
        }

        guard !lower.isEmpty else {
            return Verdict(state: .idle, reason: "no readable activity")
        }
        if pendingQuestion {
            return Verdict(state: .needsReply, reason: "waiting on you · \(age) idle")
        }
        if ageH < 0.5 {
            return Verdict(state: .idle, reason: "active \(age) ago")
        }
        // Nothing pending. Explicit completion → green now; otherwise green once
        // it's been quiet for `quietHours`.
        if hintDone {
            return Verdict(state: .safeToClose, reason: "idle \(age) — done")
        }
        if ageH > quietHours {
            let verdict = ageH > 24 ? "safe to close" : "likely safe"
            return Verdict(state: .safeToClose, reason: "idle \(age) — \(verdict)")
        }
        return Verdict(state: .idle, reason: "idle \(age)")
    }

    public struct HookVerdict { public let state: String; public let ts: Double; public let needsJudge: Bool }

    /// Verdict from the hook sidecar `<sessionId>.state` (`{state, ts, needsJudge}`,
    /// ts in epoch seconds). Written by the Stop hook (done/waiting at turn end,
    /// flagged `needsJudge` until Haiku refines it) or the Notification hook
    /// (waiting-on-you mid-turn, already settled).
    static func readVerdict(sessionId: String) -> HookVerdict? {
        guard !sessionId.isEmpty else { return nil }
        let path = "\(Paths.sessionsDir)/\(sessionId).state"
        guard let data = FileManager.default.contents(atPath: path),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let state = d["state"] as? String
        else { return nil }
        let ts = (d["ts"] as? Double) ?? (d["ts"] as? NSNumber)?.doubleValue ?? 0
        let needsJudge = (d["needsJudge"] as? Bool) ?? false
        return HookVerdict(state: state, ts: ts, needsJudge: needsJudge)
    }

    /// Instant, model-free classification of a finished turn from its last
    /// assistant message — the placeholder shown the moment a turn ends, before
    /// the Haiku judge refines it. Returns "DONE" / "WAITING" / "ACTIVE".
    public static func heuristicState(lastText: String?) -> String {
        guard let t = lastText, !t.isEmpty else { return "ACTIVE" }
        let lower = t.lowercased()
        if t.trimmingCharacters(in: .whitespacesAndNewlines).hasSuffix("?")
            || questionHints.contains(where: { lower.contains($0) }) {
            return "WAITING"
        }
        if looksDone(lower) { return "DONE" }
        return "ACTIVE"
    }

    public static func fmtAge(_ hours: Double) -> String {
        if hours < 1 { return "\(Int(hours * 60))m" }
        if hours < 24 { return String(format: "%.1fh", hours) }
        return String(format: "%.1fd", hours / 24)
    }
}
