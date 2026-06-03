import Foundation

/// Curated sample rows for the `--demo` flag — renders the report window with a
/// realistic spread of every *live* session state (working / needs-reply / idle /
/// safe-to-close) so it can be screenshotted for the README without needing real
/// sessions.
///
/// The projects here are invented (no real client names) — keep it that way. Pure
/// data: touches nothing on disk and is never used on the live path. The `.other`
/// state is intentionally absent — the session-centric app doesn't render windows
/// with no live session, so a gray "other" row would misrepresent it. The
/// needs-reply rows carry valid-form (but fake) terminal UUIDs so the inline reply
/// action shows up in a screenshot; typing into them harmlessly matches no real
/// Ghostty window.
public enum DemoData {
    public static func demoRows() -> [TabRow] {
        [
            // WORKING (red) — a turn is actively running; the dominant, pulsing rows.
            TabRow(
                id: "demo-working-1",
                title: "refactor checkout flow to server actions",
                cwd: "~/Code/storefront",
                ageText: "0m",
                state: .working,
                reason: "busy — working now",
                terminalID: "11111111-1111-1111-1111-111111111111",
                windowLabel: "W2",
                pid: 41201,
                lastMessage: "The fresh review landed. Let me pull it and its new inline comments (newer than the stale ones)."
            ),
            TabRow(
                id: "demo-working-2",
                title: "add retry/backoff to the sync worker",
                cwd: "~/Code/pulse-api",
                ageText: "3m",
                state: .working,
                reason: "busy — working now",
                terminalID: "22222222-2222-2222-2222-222222222222",
                windowLabel: "W5",
                pid: 41330,
                lastMessage: "Running the integration suite against the new queue backend — 41/58 green so far."
            ),

            // NEEDS REPLY (orange) — finished, blocked on you; carries the reply action.
            // Two sessions in the same project/window (W4·T1, W4·T2) show the
            // folder-color grouping at work.
            TabRow(
                id: "demo-needsreply-1",
                title: "design the notifications data model",
                cwd: "~/Code/harbor",
                ageText: "22.5h",
                state: .needsReply,
                reason: "waiting on you · 22.5h idle",
                terminalID: "33333333-3333-3333-3333-333333333333",
                windowLabel: "W4·T1",
                pid: 38110,
                lastMessage: "Fair challenge — and you're half right. Let me draw the line precisely, because there are two separate things and only one of them is custom."
            ),
            TabRow(
                id: "demo-needsreply-2",
                title: "release PR #35",
                cwd: "~/Code/harbor",
                ageText: "1.2h",
                state: .needsReply,
                reason: "waiting on you · 1.2h idle",
                terminalID: "44444444-4444-4444-4444-444444444444",
                windowLabel: "W4·T2",
                pid: 38222,
                lastMessage: "Code work is **done** — PR #35 is review-complete, 59/59 green, description updated. What's left is mostly your decisions plus a couple of optional follow-ups:"
            ),

            // IDLE (yellow) — alive but quiet; nothing pending.
            TabRow(
                id: "demo-idle-1",
                title: "draft the onboarding email sequence",
                cwd: "~/Code/marketing-site",
                ageText: "18m",
                state: .idle,
                reason: "idle 18m",
                terminalID: "55555555-5555-5555-5555-555555555555",
                windowLabel: "W2·T3",
                pid: 40880,
                lastMessage: "Created 6 sections with copy drafts."
            ),

            // SAFE TO CLOSE (green) — done + stale, fine to wrap up.
            TabRow(
                id: "demo-safe-1",
                title: "fix flaky fsevents test",
                cwd: "~/GitHub/ghostty-claude-bar",
                ageText: "42m",
                state: .safeToClose,
                reason: "done · safe to close",
                terminalID: "66666666-6666-6666-6666-666666666666",
                windowLabel: "W1",
                pid: 39550,
                lastMessage: "All 25 tests pass; the debounce race is fixed and committed. ✅"
            ),
        ]
    }
}
