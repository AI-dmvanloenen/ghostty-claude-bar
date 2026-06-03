import Testing
import Foundation
@testable import GhosttyClaudeBarCore

@Test("demo rows cover every live session state")
func demoRowsCoverAllStates() {
    let rows = DemoData.demoRows()
    let states = Set(rows.map(\.state))
    // `.other` is intentionally excluded — the session-centric app never renders
    // windows with no live session, so the demo screenshot shouldn't either.
    #expect(states == Set([.working, .needsReply, .idle, .safeToClose]))
}

@Test("dependency state: both present is ready")
func dependencyBothReady() {
    #expect(Dependencies.state(claudeInstalled: true, ghosttyInstalled: true) == .ready)
}

@Test("dependency state: each missing-dependency combination is distinct")
func dependencyMissingVariants() {
    #expect(Dependencies.state(claudeInstalled: true,  ghosttyInstalled: false) == .noGhostty)
    #expect(Dependencies.state(claudeInstalled: false, ghosttyInstalled: true)  == .noClaudeCode)
    #expect(Dependencies.state(claudeInstalled: false, ghosttyInstalled: false) == .neither)
}

@Test("menuTitle appends age when present")
func menuTitleIncludesAge() {
    let row = TabRow(id: "x", title: "Do a thing", ageText: "2h", state: .idle)
    #expect(row.menuTitle.contains("2h"))
    #expect(row.menuTitle.hasPrefix("Do a thing"))
}

@Test("menuTitle omits age when absent")
func menuTitleNoAge() {
    let row = TabRow(id: "x", title: "Bare", state: .other)
    #expect(row.menuTitle == "Bare")
}

// MARK: - Ported logic

@Test("encodeCwd maps the dot too (the phantom-orphan fix)")
func encodeCwdDot() {
    // The trailing '.' rule is the one that bit the Python tool.
    #expect(Paths.encodeCwd("/Users/d/.claude/skills") == "-Users-d--claude-skills")
    #expect(Paths.encodeCwd("/a b/c_d&e") == "-a-b-c-d-e")
}

@Test("titleKeywords strips glyphs, stopwords, and short tokens")
func titleKeywords() {
    let kw = TextAnalysis.titleKeywords("✳ Analyze Mopo codebase for technical debt")
    #expect(kw == ["analyze", "mopo", "codebase", "technical", "debt"]) // "for" dropped
}

@Test("fmtAge picks the right unit")
func fmtAge() {
    #expect(Recommender.fmtAge(0.5) == "30m")
    #expect(Recommender.fmtAge(2.0) == "2.0h")
    #expect(Recommender.fmtAge(48.0) == "2.0d")
}

private func session(status: String?, ageHours: Double, sessionId: String = "") -> Session {
    let now = Date().timeIntervalSince1970
    let updatedMs = (now - ageHours * 3600) * 1000
    return Session(pid: 1, sessionId: sessionId, cwd: "/tmp/x",
                   status: status, startedAt: updatedMs, updatedAt: updatedMs)
}

@Test("busy status always wins")
func busyWins() {
    let v = Recommender.recommend(session: session(status: "busy", ageHours: 100),
                                  lastText: "done.", now: Date())
    #expect(v.state == .working)
}

@Test("a trailing question means it needs a reply")
func questionNeedsReply() {
    let v = Recommender.recommend(session: session(status: nil, ageHours: 1),
                                  lastText: "Which option do you prefer?", now: Date())
    #expect(v.state == .needsReply)
}

@Test("long-idle non-question session is safe to close")
func staleIsSafe() {
    let v = Recommender.recommend(session: session(status: nil, ageHours: 100),
                                  lastText: "still chugging along", now: Date())
    #expect(v.state == .safeToClose)
}

@Test("Matcher round-3 elimination binds every session but flags them guessed")
func eliminationGuessed() {
    let tabs = [
        GhosttyTab(window: 1, tab: 1, terminalID: "aaaaaaaa-aaaa", title: "Zzz Unrelated One"),
        GhosttyTab(window: 2, tab: 1, terminalID: "bbbbbbbb-bbbb", title: "Yyy Unrelated Two"),
    ]
    let sessions = [
        Session(pid: 101, sessionId: "s1", cwd: "/tmp/alpha", status: nil, startedAt: 1, updatedAt: 1),
        Session(pid: 202, sessionId: "s2", cwd: "/tmp/beta", status: nil, startedAt: 2, updatedAt: 2),
    ]
    var sessForTerm: [String: Int] = [:]
    var guessed: Set<Int> = []
    Matcher.pairLeftovers(tabs: tabs, sessions: sessions, sessForTerm: &sessForTerm, guessedPids: &guessed)
    #expect(sessForTerm.count == 2)   // every session still gets a window (focus works)
    #expect(guessed == [101, 202])    // ...but both are flagged → /close & /rename disabled
}

@Test("heuristic state classifies obvious cases")
func heuristic() {
    #expect(Recommender.heuristicState(lastText: "Which one do you want?") == "WAITING")
    #expect(Recommender.heuristicState(lastText: "All set, summary: done.") == "DONE")
    #expect(Recommender.heuristicState(lastText: "Done — all six items handled, verified live.") == "DONE")
    #expect(Recommender.heuristicState(lastText: "Now editing the file") == "ACTIVE")
    #expect(Recommender.heuristicState(lastText: nil) == "ACTIVE")
}

@Test("busy always wins — even over a WAITING verdict (background agents / noisy notifications)")
func busyAlwaysWins() {
    let sid = "gcb-unittest-busy-\(getpid())"
    defer { try? FileManager.default.removeItem(atPath: VerdictStore.path(for: sid)) }

    let now = Date()
    let s = Session(pid: 1, sessionId: sid, cwd: "/tmp/x", status: "busy",
                    startedAt: (now.timeIntervalSince1970 - 10) * 1000,
                    updatedAt: (now.timeIntervalSince1970 - 10) * 1000)

    // Even a fresh WAITING (e.g. a session-limit Notification) must not flip a
    // busy session — Claude stays busy while a workflow / background agents run.
    VerdictStore.write(sessionId: sid, state: "WAITING", ts: now.timeIntervalSince1970)
    #expect(Recommender.recommend(session: s, lastText: nil, now: now).state == .working)
}

@Test("SessionStore drops kind:bg background jobs, keeps interactive/shell/missing")
func skipsBackgroundSessions() {
    func json(_ kind: String?) -> [String: Any] {
        var d: [String: Any] = ["sessionId": "s", "cwd": "/Users/d/GitHub/AdvanceInsight",
                                 "status": "busy", "startedAt": 1, "updatedAt": 2]
        if let kind { d["kind"] = kind }
        return d
    }
    // bg = daemon worker / forked job → never a tab.
    #expect(SessionStore.parse(pid: 7139, json: json("bg")) == nil)
    // real tabs are kept, kind preserved.
    #expect(SessionStore.parse(pid: 1, json: json("interactive"))?.kind == "interactive")
    #expect(SessionStore.parse(pid: 2, json: json("shell"))?.kind == "shell")
    // older sessions without the field are still shown.
    #expect(SessionStore.parse(pid: 3, json: json(nil))?.sessionId == "s")
}

@Test("a WAITING verdict applies only when NOT busy")
func waitingWhenIdle() {
    let sid = "gcb-unittest-idle-\(getpid())"
    defer { try? FileManager.default.removeItem(atPath: VerdictStore.path(for: sid)) }
    let now = Date()
    let s = Session(pid: 1, sessionId: sid, cwd: "/tmp/x", status: "idle",
                    startedAt: (now.timeIntervalSince1970 - 600) * 1000,
                    updatedAt: (now.timeIntervalSince1970 - 600) * 1000)
    VerdictStore.write(sessionId: sid, state: "WAITING", ts: now.timeIntervalSince1970 - 600)
    #expect(Recommender.recommend(session: s, lastText: nil, now: now).state == .needsReply)
}

@Test("an offer-only WAITING decays to safe-to-close once quiet (so green actually shows)")
func waitingDecaysToSafe() {
    let sid = "gcb-unittest-decay-\(getpid())"
    defer { try? FileManager.default.removeItem(atPath: VerdictStore.path(for: sid)) }
    let now = Date()
    // Idle 3h, judge tagged it WAITING, but the final message has NO pending
    // question — it's a completion. Past `quietHours` this must turn green.
    let s = Session(pid: 1, sessionId: sid, cwd: "/tmp/x", status: "idle",
                    startedAt: (now.timeIntervalSince1970 - 3 * 3600) * 1000,
                    updatedAt: (now.timeIntervalSince1970 - 3 * 3600) * 1000)
    VerdictStore.write(sessionId: sid, state: "WAITING", ts: now.timeIntervalSince1970 - 3 * 3600)
    let v = Recommender.recommend(session: s, lastText: "Done — all six items handled, verified live.", now: now)
    #expect(v.state == .safeToClose)
}

@Test("a real pending question stays needs-reply no matter how stale")
func questionNeverDecays() {
    let sid = "gcb-unittest-q-\(getpid())"
    defer { try? FileManager.default.removeItem(atPath: VerdictStore.path(for: sid)) }
    let now = Date()
    // Idle 50h and WAITING, but the message ends in a real question → the safety
    // rule holds: never tell the user it's safe to close something it asked about.
    let s = Session(pid: 1, sessionId: sid, cwd: "/tmp/x", status: "idle",
                    startedAt: (now.timeIntervalSince1970 - 50 * 3600) * 1000,
                    updatedAt: (now.timeIntervalSince1970 - 50 * 3600) * 1000)
    VerdictStore.write(sessionId: sid, state: "WAITING", ts: now.timeIntervalSince1970 - 50 * 3600)
    let v = Recommender.recommend(session: s, lastText: "Should I proceed with the merge?", now: now)
    #expect(v.state == .needsReply)
}

@Test("AppleScript escaping flattens newlines and escapes quotes/backslashes")
func appleScriptEscaping() {
    // A raw newline can't live inside an AppleScript "…" literal — it must become
    // a space, or the generated script breaks and the action silently no-ops.
    #expect(GhosttyClient.escapeForAppleScript("a\nb") == "a b")
    #expect(GhosttyClient.escapeForAppleScript("a\r\nb") == "a b")
    #expect(GhosttyClient.escapeForAppleScript("say \"hi\"") == "say \\\"hi\\\"")
    #expect(GhosttyClient.escapeForAppleScript("a\\b") == "a\\\\b")
}

// MARK: - Notification planner (the notify-on-transition dedupe logic)

/// Helper: a needs-reply row carrying a sidecar ts + judge flag.
private func reply(_ id: String, ts: Double?, awaiting: Bool = false) -> TabRow {
    TabRow(id: id, title: id, state: .needsReply, verdictTS: ts, awaitingJudge: awaiting)
}

@Test("planner announces nothing on the baseline snapshot")
func plannerBaselineSilent() {
    var p = NotificationPlanner()
    let plans = p.plan([reply("a", ts: 100)])
    #expect(plans.isEmpty)
}

@Test("planner: heuristic WAITING→Haiku DONE never fires a retracted needs-reply")
func plannerNoDoubleFire() {
    var p = NotificationPlanner()
    _ = p.plan([TabRow(id: "a", title: "a", state: .working)]) // baseline

    // Instant heuristic guesses WAITING but is still awaiting the judge → hold.
    #expect(p.plan([reply("a", ts: 100, awaiting: true)]).isEmpty)
    // Haiku settles it as DONE → exactly one "done", and crucially no needs-reply.
    let settled = p.plan([TabRow(id: "a", title: "a", state: .safeToClose, verdictTS: 100)])
    #expect(settled.map(\.event) == [.done])
}

@Test("planner: heuristic-DONE→settled-DONE still fires the done ping (no prevState clobber)")
func plannerHeuristicDoneNotSwallowed() {
    var p = NotificationPlanner()
    _ = p.plan([TabRow(id: "a", title: "a", state: .working)]) // baseline
    // The instant heuristic already guesses DONE (safe-to-close) but is awaiting
    // the judge → the ping is held...
    #expect(p.plan([TabRow(id: "a", title: "a", state: .safeToClose, verdictTS: 100, awaitingJudge: true)]).isEmpty)
    // ...and once Haiku confirms DONE the held `.working` baseline must still make
    // this read as a working→safe-to-close transition, so the `.done` ping fires.
    let settled = p.plan([TabRow(id: "a", title: "a", state: .safeToClose, verdictTS: 100)])
    #expect(settled.map(\.event) == [.done])
}

@Test("planner: a judged WAITING fires needs-reply exactly once")
func plannerJudgedWaitingFiresOnce() {
    var p = NotificationPlanner()
    _ = p.plan([TabRow(id: "a", title: "a", state: .working)]) // baseline
    #expect(p.plan([reply("a", ts: 100, awaiting: true)]).isEmpty)         // held
    #expect(p.plan([reply("a", ts: 100)]).map(\.event) == [.needsReply])   // settled → fire
    #expect(p.plan([reply("a", ts: 100)]).isEmpty)                          // same ts → no re-fire
}

@Test("planner: a busy→needsReply flicker does not re-fire; a new turn-end does")
func plannerFlickerDeduped() {
    var p = NotificationPlanner()
    _ = p.plan([TabRow(id: "a", title: "a", state: .working)]) // baseline
    #expect(p.plan([reply("a", ts: 100)]).map(\.event) == [.needsReply])   // first ping
    _ = p.plan([TabRow(id: "a", title: "a", state: .working)])             // busy flicker
    #expect(p.plan([reply("a", ts: 100)]).isEmpty)                          // same ts → silent
    #expect(p.plan([reply("a", ts: 200)]).map(\.event) == [.needsReply])   // new turn-end → fire
}

@Test("planner: heuristic-only needs-reply (no ts) pings once per episode")
func plannerHeuristicEpisode() {
    var p = NotificationPlanner()
    _ = p.plan([TabRow(id: "a", title: "a", state: .working)]) // baseline
    #expect(p.plan([reply("a", ts: nil)]).map(\.event) == [.needsReply])   // fire once
    #expect(p.plan([reply("a", ts: nil)]).isEmpty)                          // still waiting → silent
    _ = p.plan([TabRow(id: "a", title: "a", state: .idle)])                 // left needs-reply → latch reset
    #expect(p.plan([reply("a", ts: nil)]).map(\.event) == [.needsReply])   // new episode → fire again
}
