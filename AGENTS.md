# AGENTS.md

Guidance for AI coding agents working in this repository. This is the
vendor-neutral entry point ([agents.md](https://agents.md)). Two companion docs
go deeper — read the relevant one before non-trivial work:

- **`CLAUDE.md`** — the engineering memory: *why* the code is shaped the way it
  is, dead-ends already explored, and the invariants that must not regress.
  Read it before changing matching, status, notifications, or packaging.
- **`README.md`** — the user-facing pitch, requirements, and setup.

## The one thing to know first

Rows are **session-centric**: status, cwd, and token counts always come from the
parsed Claude Code session — **never** from the matched terminal window. A window
is matched best-effort for the row label + focus/close/rename target only; a wrong
match must never corrupt status. Windows with no live session are not shown at all.
Break this and the app lies about what needs attention — it's the core invariant.

## What this is

A native **macOS menu-bar app** (Swift 6, SwiftPM — no Xcode project) that shows
which live **Claude Code** sessions running in **Ghostty** windows need attention
(working / needs-reply / idle / safe-to-close) and lets you focus, close, rename,
reply, or launch them from a dashboard. Requires macOS 14+ and an Xcode 16+ /
Swift 6 toolchain to build.

## Setup, build, test, run

```sh
swift build                      # build
swift test                       # core unit tests (Tests/GhosttyClaudeBarCoreTests)
swift run ghostty-claude-bar     # run the menu-bar app
scripts/package-app.sh           # wrap into dist/GhosttyClaudeBar.app
scripts/package-app.sh --install # also copy to /Applications + wire Claude Code hooks
```

Useful binary flags (`$(swift build --show-bin-path)/ghostty-claude-bar <flag>`):
`--print` (dump rows, no GUI — fastest way to verify the data/matching layer),
`--fonts`, `--open-report`, `--test-notify`, `--install-hooks` / `--uninstall-hooks`.
`GCB_DEBUG=1` logs each refresh via NSLog.

**Always run `swift build` and `swift test` before declaring a change done** —
both must be green.

## Architecture

Two SwiftPM targets:

- **`GhosttyClaudeBarCore`** — pure data layer, **no AppKit**. Unit-testable.
  Keep it that way: anything AppKit/SwiftUI belongs in the app target.
- **`GhosttyClaudeBar`** — the AppKit/SwiftUI app (menu bar, windows, hooks,
  model calls).

The Core files you'll touch most (`Sources/GhosttyClaudeBarCore/`):

| File | Role |
|---|---|
| `Models.swift` | `TabRow` + `SessionState` enum (working/needsReply/idle/safeToClose/other; **case order = sort order**). |
| `SessionStore.swift` | Loads live PID-filtered sessions; skips `IgnoredPIDs`; **filters `kind:"bg"`** daemon jobs. `parse(pid:json:)` is the testable seam. |
| `Matcher.swift` | IDF-weighted window↔session matching + process-of-elimination pairing. |
| `Recommender.swift` | session → `SessionState` + reason. **busy always wins.** |
| `Collector.swift` | orchestrates everything → `[TabRow]`. Session-centric. |
| `NotificationPlanner.swift` | pure, unit-tested notify-on-transition dedupe. |
| `GhosttyClient.swift` | all Ghostty AppleScript: `focus`, `sendText`, `closeTerminal`, `newSession`. |
| `Shell.swift` | process runner with a timeout watchdog + stderr drain. |

App target (`Sources/GhosttyClaudeBar/`): `SessionMonitor` (single source of
truth — FSEvents + timer), `ClaudeCLI` / `Judge` / `JudgeService` (model
verdicts), `Notifier`, `ReportView`, `StatusItemController`, `HookRunner` /
`HookInstaller`. The full per-file map for both targets is in `CLAUDE.md` →
"Architecture".

## Status engine — read before touching

This is the most intricate subsystem; **read `CLAUDE.md` → "Status engine" before
changing it.** Flow: a session-file write triggers an FSEvents refresh; a Claude
Code **Stop hook** writes an instant heuristic verdict sidecar flagged
`needsJudge`; the app's `JudgeService` refines that verdict via Haiku and rewrites
the sidecar; the UI upgrades. Judging shells out to **`claude -p --model haiku`**
(no API key — it reuses the existing Claude Code auth) and is guarded against
recursion by a `GCB_JUDGE=1` env marker. Careless changes here cause notification
double-fires or a hung judge.

## Invariants — do not regress (see CLAUDE.md for the full why)

- **`busy` always wins** in the recommender. Needs-reply applies only when not busy.
- **`kind:"bg"` sessions are filtered out** (daemon/background jobs are not tabs).
- **Act on Ghostty's stable terminal `id` (UUID)**, never on window/tab indices
  (they reorder on focus). There is no reliable window↔session join key — matching
  is necessarily fuzzy and IDF-weighted.
- **Claude Code submits on a real Enter key**, not a CR char: `input text` must be
  followed by `send key "enter"` (`GhosttyClient.sendText(submit:)` does this).
- **Guessed (round-3 elimination) matches** must not drive destructive actions —
  `TabRow.isGuessed` hides close + fix-name on those rows.
- **`Shell` drains stderr** and runs a timeout watchdog; route subprocesses
  through it so a hung/chatty `claude -p` can't freeze refreshes.

## Code style

- Swift 6, strict concurrency. Match the surrounding file's idiom, naming, and
  comment density. `Core` stays AppKit-free and unit-tested.
- Add a unit test in `Tests/GhosttyClaudeBarCoreTests` for any new Core logic —
  matching, recommender, and notification planning are all tested seams.

## Commits & pull requests

- Work on a `feature/*` or `docs/*` branch and open a PR; don't push straight to a
  release branch.
- Match the existing commit-message style — a short imperative summary line (see
  `git log`).
- `swift build` and `swift test` must be green before opening a PR.

## What can't be verified headlessly

Whether injected `/close` / `/rename` / quick-reply text actually lands, force-close
hits the right surface, launch-at-login registers (packaged `.app` only), and
whether notification banners display — these need a running app and a human
watching. Build + unit tests + a smoke launch cover everything else. The
notification *dedupe* logic is unit-tested even though display is not.
