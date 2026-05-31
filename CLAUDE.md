# ghostty-claude-bar — context & engineering memory

For whoever (Claude or Douwe) next develops this. Captures **why** the code is
the way it is, the dead-ends already explored, and the rules that must not
regress. `README.md` is the user-facing pitch; this is the engineering memory.

## What this is

A native **macOS menu-bar app** that shows which live **Claude Code** sessions
(running in **Ghostty** windows) need you right now — color-coded
working / needs-reply / idle / safe-to-close — and lets you act on them
(focus, close, rename, launch new) without leaving the dashboard.

- Repo: https://github.com/AI-dmvanloenen/ghostty-claude-bar (public, MIT), under the `AI-dmvanloenen` GitHub account.
- It is a **ground-up Swift rewrite** of an earlier Python + SwiftBar Claude Code skill that lives at `~/.claude/skills/tabs` (its `CLAUDE.md` has the original Python-era hard-won facts — some now outdated, see below). That skill stays untouched.

## Dev workflow

Requires macOS 14+ and a Swift 6 toolchain (Xcode 16+). SwiftPM, no Xcode project.

```sh
swift build            # build
swift test             # core unit tests (12, all in Tests/GhosttyClaudeBarCoreTests)
swift run ghostty-claude-bar          # run the menu-bar app
```

The repo lives at `~/GitHub/ghostty-claude-bar`. The app reads from `~/.claude`.

**Debug / utility flags on the binary** (run `$(swift build --show-bin-path)/ghostty-claude-bar <flag>`):
- `--print` — dump collected rows to stdout (no GUI). Best way to verify the data/matching layer fast.
- `--fonts` — list the registered bundled font families.
- `--open-report` — launch and immediately open the report window (handy for eyeballing UI).
- `--stop-hook` / `--notify-hook` — Claude Code hook entry points (read stdin, write a verdict sidecar, exit). Wired into `~/.claude/settings.json`.
- `--install-hooks` / `--uninstall-hooks` — register/remove the hooks in settings.json.
- `GCB_DEBUG=1` env → logs each refresh via NSLog.

**Relaunch pattern used during dev** (the menu-bar app has no Dock presence unless a window is open):
```sh
pkill -f "ghostty-claude-bar"; sleep 1
nohup "$(swift build --show-bin-path)/ghostty-claude-bar" --open-report >/tmp/gcb-run.log 2>&1 & disown
```

**Cannot be verified headlessly** (no terminal-content reads): whether injected
`/close` / `/rename` actually land, and whether notifications display. Test by
running the app and watching.

## Architecture

SwiftPM, two targets:
- **`GhosttyClaudeBarCore`** — pure data layer, no AppKit. Unit-testable. The port of the Python tool's brains.
- **`GhosttyClaudeBar`** — the AppKit/SwiftUI app (menu bar, windows, hooks, model calls).

### Core file map (`Sources/GhosttyClaudeBarCore/`)
| File | Role |
|---|---|
| `Models.swift` | `TabRow` (one display row) + `SessionState` enum (working/needsReply/idle/safeToClose/other; case order = sort order). |
| `Session.swift` | `Session` (parsed `~/.claude/sessions/<pid>.json`) + `GhosttyTab`. |
| `Paths.swift` | `~/.claude` locations; `encodeCwd` (maps `/ _ space & .` → `-` — the `.` is ESSENTIAL or dotted cwds break); `collapseHome`/`expandHome`. |
| `SessionStore.swift` | Loads live (PID-filtered) sessions; skips `IgnoredPIDs`; **skips `kind:"bg"`** (daemon background jobs — see below); sweeps orphan `.state` sidecars. `parse(pid:json:)` is the testable per-file seam. |
| `Shell.swift` | Tiny process runner with a polling **timeout watchdog** (so a hung osascript/claude can't freeze refreshes). |
| `GhosttyClient.swift` | All Ghostty AppleScript: `tabs()` (enumerate, with one-frame keep-last-good anti-flicker), `focus`, `sendText` (input text + `send key "enter"`), `newSession` (surface configuration). |
| `TextAnalysis.swift` | title keyword extraction, message flattening, glyph stripping. |
| `Transcript.swift` | single-pass scan of a `.jsonl` → fingerprint + last-assistant text + usage. |
| `TranscriptCache.swift` | mtime+size keyed cache so only changed transcripts are re-scanned. |
| `Usage.swift` | token/cost accounting (cost currently NOT displayed — see UI notes). |
| `Recommender.swift` | session → `SessionState` + reason + verdict sidecar read. **busy always wins.** |
| `Matcher.swift` | IDF-weighted window↔session matching + leftover/elimination pairing. |
| `Collector.swift` | orchestrates everything → `[TabRow]`. **Session-centric.** |
| `VerdictStore.swift` | read/write `<sid>.state` sidecars `{state, ts, needsJudge, lastMessage}`. |
| `IgnoredPIDs.swift` | PIDs to hide (the judge's transient `claude -p`). |

### App file map (`Sources/GhosttyClaudeBar/`)
| File | Role |
|---|---|
| `main.swift` | entry: handles hook/util flags, registers fonts, sets `.accessory`, runs. |
| `AppDelegate.swift` | wires monitor + status item + window controllers; sets app icon. |
| `SessionMonitor.swift` | `ObservableObject` single source of truth. Owns FSEvents + timer, coalesces refreshes, fires notifications on transitions, drives JudgeService. |
| `StatusItemController.swift` | `NSStatusItem` + menu (fresh-on-open, cache-rendered). Also owns `StatusBadgeView` — the Dropbox-style red count badge (see UI notes). |
| `IconRenderer.swift` | menu-bar glyph + (legacy) dot images; `NSColor(hex:)`. |
| `ReportView.swift` | the SwiftUI report window (header, status strip, rows, actions, motion). |
| `ReportWindowController.swift` / `SettingsWindowController.swift` | host SwiftUI in dark `NSWindow`s; wire the action closures. |
| `SettingsView.swift` / `AppSettings.swift` | refresh-cadence setting (UserDefaults). |
| `FSEventsWatcher.swift` | FSEvents on `~/.claude/sessions/`, debounced. |
| `Theme.swift` / `StateStyle.swift` / `AmbientBackground.swift` / `StatusDot.swift` | design system: tokens, per-state styling, glow+grain background, pulsing dot. |
| `ClaudeCLI.swift` | shared headless `claude -p --model haiku` runner (recursion guard + PID-ignore). |
| `Judge.swift` / `JudgeService.swift` | classify finished turns DONE/WAITING/ACTIVE; refine sidecars. |
| `NameSuggester.swift` | Haiku title for the fix-name action. |
| `HookRunner.swift` / `HookInstaller.swift` | hook entry points + safe settings.json install. |
| `Notifier.swift` | macOS notifications via osascript (dev). |
| `SessionLauncher.swift` | folder picker → `GhosttyClient.newSession`. |
| `WindowActivation.swift` | flips `.regular`↔`.accessory` so an open window is Cmd-Tab-able. |
| `FontLoader.swift` / `AppIcon.swift` | register bundled fonts; draw the runtime Dock/Cmd-Tab icon. |
| `Resources/Fonts/` | bundled OFL fonts (Martian Mono, IBM Plex Mono) + OFL licenses. |

## Hard-won facts — Ghostty AppleScript (verified via full sdef dump, current Ghostty)

The original Python skill's notes are **partly outdated**. Current truth:
- `terminal` exposes only `id`, `name`, `working directory`. **`working directory` is empty.** No pid/tty/process. → there is **NO reliable window↔session join key**; matching is necessarily fuzzy.
- Window/tab **indices are unstable** (reorder on focus). Always act by the stable terminal **`id` (UUID)**.
- Ghostty **DOES expose** (newer versions): `input text`, `send key`, `send mouse …`, `new window`/`new tab`/`split` (with a `surface configuration`), `focus`, `close`, `perform action`. The old "no injection possible" note is wrong.
- **Claude Code submits on a real Enter KEY, not a CR char.** `input text "x" & return` types but does NOT submit — you must follow with `send key "enter" to theTerm`. (`GhosttyClient.sendText(submit:)` does this.)
- `surface configuration` (record-type) has `initial working directory`, `command`, `initial input`, `wait after command`, `environment variables`. `newSession` opens a window directly in a cwd via this (no `cd` detour). Douwe's environment auto-starts `claude` in new windows, so `newSession` only sets the cwd — injecting `claude` would double it.

## Key design decisions (don't relitigate without reason)

- **Full native Swift app**, not a Claude Code plugin — accepted separate distribution (Homebrew/Sparkle, Apple Dev account for notarization). Going native killed the SwiftBar-era bug class (menu vibrancy desaturating colors, `sfconfig`, focus-stealing `open -g`, the HTTP focus server).
- **SESSION-CENTRIC** rows (the original Python tool was deliberately *tab-centric* — this diverges). One row per live session; status/cwd/tokens always come from the session, so a bad window match can't corrupt status. Windows with no live session are NOT shown (this killed the "ghost row" class). The window is matched best-effort for **title label + focus/close/rename target only**.
- **`kind:"bg"` sessions are filtered out** (`SessionStore.parse`). Current Claude Code (2.1.x) runs a **daemon + background-task model**: `claude daemon run`, `--bg-spare` workers, and `--fork-session` background jobs each write a `~/.claude/sessions/<pid>.json` with `"kind":"bg"` and a live PID — but they are NOT Ghostty tabs. Before the filter they matched no window and fell back to the cwd basename, producing phantom rows (e.g. two stray "AdvanceInsight" rows for 5 tabs — observed 2026-05-30). `interactive` and `shell` (a tab running a shell command) are kept; missing `kind` (older sessions) is kept. NB: extra rows can still legitimately appear if interactive `claude` PIDs survive a closed tab under the daemon model, or live in other Ghostty windows — those processes really are alive.
- **`busy` always wins** in `Recommender`. Background agents / a running workflow keep a session `busy` while its session-file `updatedAt` goes stale; a Notification `WAITING` (noisy: session-limit warnings etc.) must NOT override that. Needs-reply only applies when not busy.
- **IDF-weighted matching** + a process-of-elimination pairing round so every session gets a window. Residual limit: two same-cwd, same-topic sessions can swap *titles* (status stays correct).
- **Model-judged done/waiting** via Haiku through the `claude` CLI (no API key; uses existing auth). Instant heuristic first, refined a few seconds later.
- **Own the Ghostty niche** for now; `Core` is structured so other terminals could be added later.

## Status engine (how a dot turns green)

Event-driven, near-zero idle cost:
1. `~/.claude/sessions/<pid>.json` writes → FSEvents → refresh (working/idle/open/close, ~1s).
2. **Stop hook** (`--stop-hook`, the app binary) on turn end → writes an instant heuristic verdict sidecar flagged `needsJudge`. Never calls a model → never delays the session.
3. **Notification hook** (`--notify-hook`) → writes `WAITING` (blocked on you).
4. The running app's `JudgeService` sees `needsJudge` → calls Haiku (`ClaudeCLI`) off-main → rewrites the sidecar with the model verdict → UI upgrades.
5. **Recursion guard:** the app sets `GCB_JUDGE=1` on its `claude` call; `--stop-hook` no-ops when it sees that. The transient `claude -p` session PID is registered in `IgnoredPIDs` so it doesn't ghost the UI.

**Hooks are installed live** in `~/.claude/settings.json` (pointing at the `.build` debug binary), and the **legacy `tabs-on-stop.py` Stop hook was removed** (it wrote the same sidecar → would race). Backup: `~/.claude/settings.json.bak-gcb-*`. Re-run `--install-hooks` after packaging to repoint at `/Applications`.

## UI / design system

"Mission control" dark aesthetic. **Martian Mono** (display: title + section labels) + **IBM Plex Mono** (telemetry/body), registered at launch by `FontLoader` from `Bundle.module`. `Theme` is the single source for color/type/spacing. `AmbientBackground` glow tracks the most urgent state. Working rows are visually dominant + get a pulsing dot (`StatusDot`) and a shimmer on the accent edge; rows animate on reorder. **Cost display was removed** (summing tokens at API rates wildly overstated real spend vs the subscription) — token counts kept.

**Menu-bar icon** (`IconRenderer.statusBarImage` + `StatusBadgeView`): the glyph is `terminal` (the `>_` prompt) — the most on-identity mark for a Claude-Code-in-Ghostty tool, and distinctive among system icons. It stays a **template** image (auto-adapts to light/dark menu bars, inverts on click) and **fills solid** (`terminal.fill`) on needs-reply — same silhouette, no layout jump, but visually loud, so it pops exactly when it needs you. Fill (not color) because a template image can't carry color anyway, and outline→fill is the native inactive→active convention. **An explicit `SymbolConfiguration(pointSize: 16)` is mandatory** — without it the symbol renders at its tiny default size and looks dwarfed next to the ~22–24pt system icons (this was the original "doesn't align" bug). The session count is a **Dropbox-style red badge** (`StatusBadgeView`, `0xFF3B30`) pinned to the button's top-right corner — NOT the old plain `" 5"` title. It's a separate subview (not baked into the button image) so the glyph stays a template; circle for one digit, pill for more (`99+` cap), hidden at 0, and `hitTest` returns nil so clicks fall through to open the menu. Earlier dead-ends rejected: `macwindow` (generic), `macwindow.badge.plus` for needs-reply (reads as "add a window"), a custom hand-drawn glyph (no gain over stock `terminal`, fiddly template knockout).

## Dev-binary vs bundle gotchas

- **`Bundle.module`** works when running the built binary from `.build/.../debug/` (SwiftPM copies the resource bundle next to it). Fonts load fine in dev.
- **`UNUserNotificationCenter` needs a bundle identifier** (would crash a bare binary) → `Notifier` uses `osascript display notification` for now. Switch to `UserNotifications` once packaged (P5).
- **App icon**: a bare `swift run` binary has no `.icns` → macOS shows a generic "EXEC" placeholder. Two mitigations: (a) in dev, `AppIcon` draws one at runtime and sets `NSApp.applicationIconImage` at launch — but that only repaints the live Dock/Cmd-Tab icon *after* launch, so on-disk surfaces (Finder, first launch frame) still show EXEC; (b) the **packaged `.app`** carries a real `AppIcon.icns` in its `Info.plist`, so LaunchServices itself has the icon and EXEC never appears. See "Packaging" below.
- **Cmd-Tab**: `.accessory` apps are excluded. `WindowActivation` flips to `.regular` while a window is open (Dock icon + Cmd-Tab) and back when it closes.

## Packaging (`scripts/package-app.sh`)

Wraps the SwiftPM binary into `dist/GhosttyClaudeBar.app` (gitignored). `--install` also copies to `/Applications` and re-points the Claude Code hooks at the installed binary (via `--install-hooks`, which reads `Bundle.main.executablePath`). Key facts:

- **The `.icns` is generated from the app's own runtime icon art** — `AppIcon.exportIconset(to:)` (invoked by the `--export-iconset <dir>` flag) renders every size `iconutil` needs into a `.iconset`, then the script runs `iconutil -c icns`. No separate art file to drift; the icon is defined once in `AppIcon.draw(size:)`. `pngData(pixels:)` draws into a fixed-size `NSBitmapImageRep` (not `lockFocus`, which would render at the display's backing scale) for deterministic pixel sizes.
- **The SwiftPM resource bundle (`GhosttyClaudeBar_GhosttyClaudeBar.bundle`, the fonts) must sit at the `.app` ROOT, not `Contents/Resources`** — the generated `Bundle.module` accessor resolves it via `Bundle.main.bundleURL` (= the `.app` dir itself). Verified: `--fonts` lists both families from the packaged binary.
- **The outer `.app` is NOT `codesign`-sealed** — that root-level resource bundle is exactly what codesign rejects as "unsealed contents present in the bundle root". The Apple-Silicon linker already ad-hoc-signs the Mach-O at build time (preserved by the copy), which is enough to run and carries a code identity. A sealed/notarized bundle needs an Apple Dev account (still P5-future). Locally built ⇒ no quarantine flag ⇒ launches on double-click without a Gatekeeper prompt.
- `Info.plist` sets `LSUIElement` (menu-bar agent), a stable `CFBundleIdentifier` (`io.github.ai-dmvanloenen.ghostty-claude-bar` — needed later for `UserNotifications`/TCC), `CFBundleIconFile=AppIcon`, min system 14.0. `setActivationPolicy(.accessory)` at runtime + `WindowActivation` still drive the Dock-icon-when-window-open behavior on top of `LSUIElement`.

## Known issues — deferred (from the 2026-05-30 max code review)

Full plan in `docs/code-review-2026-05-30.md`. Fixes were **deferred, not
rejected** — address before P5 / public release.

1. ✅ **FIXED (on `docs/code-review-2026-05-30`, PR #1) — Matcher Round 3 sending
   `/close` & `/rename` to the WRONG window.** The process-of-elimination pairing
   (`Matcher.swift`, round 3) bound an arbitrary leftover session↔window with no
   guard; that `terminalID` drove the destructive actions, so two unkeyable
   sessions could hit a *different* live session (silent, irreversible). Fix
   shipped: `TabRow.isGuessed` flags round-3 binds (threaded
   `Matcher.pairLeftovers` → `Collector`); `ReportView` keeps **Focus** for
   guessed rows but hides **close + fix-name** (unit-tested, `eliminationGuessed`).
   Still open: **P0 #2** below.
2. **`ClaudeCLI.exec` has no timeout and never drains stderr** → the judge /
   name-suggester task can hang forever on a stuck/chatty `claude -p` (and pins
   its PID in `IgnoredPIDs`). **Fix:** make `Shell` public + add `env:`, route
   `ClaudeCLI.exec` and `Notifier.post` through its watchdog.

P1 (notification correctness): completed-turn double-fire (heuristic WAITING →
Haiku DONE), needsReply re-fire on busy flicker, NameSuggester renaming a refusal
verbatim, fix-name firing on empty sessions. See the plan for all 15 findings.

## Status & next

P0–P4 ✓, redesign ✓, perf ✓, status engine ✓, control surface ✓ (close / fix-name / new-session / notifications). **P5 — packaging: PARTIALLY DONE.** `scripts/package-app.sh` now produces `dist/GhosttyClaudeBar.app` with a real `.icns`, `LSUIElement`, stable bundle id, linker ad-hoc signature, and an `--install` path that copies to `/Applications` + re-points hooks (see "Packaging" above). **Still open in P5:** switch `Notifier` from `osascript` to `UserNotifications` (now that we have a bundle id), launch-at-login, a *sealed/notarized* bundle (needs Apple Dev account), and the README demo. Possible follow-ups: interrupt (Esc) button, quick-reply field on needs-reply rows, broadcast commands, the terminal-backend abstraction.
