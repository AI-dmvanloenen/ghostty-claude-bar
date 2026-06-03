# ghostty-claude-bar — context & engineering memory

For whoever next develops this (human or AI). Captures **why** the code is
the way it is, the dead-ends already explored, and the rules that must not
regress. `README.md` is the user-facing pitch; this is the engineering memory.

## What this is

A native **macOS menu-bar app** that shows which live **Claude Code** sessions
(running in **Ghostty** windows) need you right now — color-coded
working / needs-reply / idle / safe-to-close — and lets you act on them
(focus, close, rename, launch new) without leaving the dashboard.

- Repo: https://github.com/AI-dmvanloenen/ghostty-claude-bar (public, MIT), under the `AI-dmvanloenen` GitHub account.
- It is a **ground-up Swift rewrite** of an earlier Python + SwiftBar Claude Code skill (whose own notes carry the original Python-era hard-won facts — some now outdated, see below).

## Dev workflow

Requires macOS 14+ and a Swift 6 toolchain (Xcode 16+). SwiftPM, no Xcode project.

```sh
swift build            # build
swift test             # core unit tests (23, all in Tests/GhosttyClaudeBarCoreTests)
swift run ghostty-claude-bar          # run the menu-bar app
```

The app reads from `~/.claude` (Claude Code's data directory).

**Debug / utility flags on the binary** (run `$(swift build --show-bin-path)/ghostty-claude-bar <flag>`):
- `--print` — dump collected rows to stdout (no GUI). Best way to verify the data/matching layer fast.
- `--fonts` — list the registered bundled font families.
- `--open-report` — launch and immediately open the report window (handy for eyeballing UI).
- `--demo` — open the report window seeded with curated mock sessions covering every live state (working / needs-reply / idle / safe-to-close), with the live refresh **frozen** (no FSEvents / timer / judge / notifications, no `~/.claude` reads). For README screenshots. Rows live in `Core/DemoData.demoRows()`; the monitor takes a `demoRows:` arg and short-circuits through `applyDemo`. Opens at 700×880 so all six rows fit. **Capture gotcha:** the window may open on a different macOS *Space* than your active one → `screencapture -R`/`-l` from a headless context grabs the wrong Space ("could not create image from window"). Switch to the window's Space and use a native window capture (`⌘⇧4`, Space, click) for the cleanest shot.
- `--test-notify` — fire one sample notification through the real path, then exit. Caveat: running the bundle's binary *directly by path* lacks a bundle identity → it falls back to osascript (generic Script Editor icon). The UN path needs a LaunchServices launch; the reliable test is `kill -USR1 <pid>` against the **running** app, which posts a UN notification from its genuine bundle context (see gotchas).
- `--stop-hook` / `--notify-hook` — Claude Code hook entry points (read stdin, write a verdict sidecar, exit). Wired into `~/.claude/settings.json`.
- `--install-hooks` / `--uninstall-hooks` — register/remove the hooks in settings.json.
- `GCB_DEBUG=1` env → logs each refresh via NSLog.

**Relaunch pattern used during dev** (the menu-bar app has no Dock presence unless a window is open):
```sh
pkill -f "ghostty-claude-bar"; sleep 1
nohup "$(swift build --show-bin-path)/ghostty-claude-bar" --open-report >/tmp/gcb-run.log 2>&1 & disown
```

**Cannot be verified headlessly** (no terminal-content reads): whether injected
`/close` / `/rename` / **quick-reply** text actually lands, whether **force-close**
(`closeTerminal`) shuts the right surface, whether **launch-at-login** registers
(packaged `.app` only), and whether notifications (incl. the banner Reply field)
display. Build + unit tests + a smoke launch are clean; these last-mile bits need
running the app and watching. The notification *dedupe* logic IS unit-tested
(`NotificationPlanner` tests) even though display isn't.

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
| `Shell.swift` | Tiny process runner with a polling **timeout watchdog** (so a hung osascript/claude can't freeze refreshes). **`public`** so the app's `ClaudeCLI` reuses it; takes `env:` + an `onLaunch:(pid)` hook; **drains stderr to `/dev/null`** (an undrained Pipe deadlocks a chatty `claude -p` past ~64 KB). |
| `GhosttyClient.swift` | All Ghostty AppleScript: `tabs()` (enumerate, with one-frame keep-last-good anti-flicker), `focus`, `sendText` (input text + `send key "enter"`), `closeTerminal` (hard `close` of the surface — the no-wrap-up force-close), `newSession` (surface configuration). |
| `TextAnalysis.swift` | title keyword extraction, message flattening, glyph stripping. |
| `Transcript.swift` | single-pass scan of a `.jsonl` → fingerprint + last-assistant text. |
| `TranscriptCache.swift` | mtime+size keyed cache so only changed transcripts are re-scanned. |
| `Recommender.swift` | session → `SessionState` + reason + verdict sidecar read. **busy always wins.** `Verdict`/`HookVerdict` now also carry `verdictTS` + `awaitingJudge` (sidecar ts + the needsJudge flag) — fed to `TabRow` so the notifier can dedupe (see `NotificationPlanner`). |
| `Matcher.swift` | IDF-weighted window↔session matching + leftover/elimination pairing. |
| `Collector.swift` | orchestrates everything → `[TabRow]`. **Session-centric.** |
| `NotificationPlanner.swift` | pure, unit-tested notify-on-transition dedupe: skips the baseline, **holds a ping while `awaitingJudge`** (no retracted heuristic alarm), and dedupes needs-reply on `verdictTS` (no busy-flicker spam). `SessionMonitor` just posts what it returns. |
| `VerdictStore.swift` | read/write `<sid>.state` sidecars `{state, ts, needsJudge, lastMessage}`. |
| `IgnoredPIDs.swift` | PIDs to hide (the judge's transient `claude -p`). |

### App file map (`Sources/GhosttyClaudeBar/`)
| File | Role |
|---|---|
| `main.swift` | entry: handles hook/util flags (incl. `--test-notify`), registers fonts, sets `.regular`, runs. |
| `AppDelegate.swift` | wires monitor + status item + window controllers; sets app icon; requests notification auth; installs a `SIGUSR1` handler that debug-fires a test notification from the running app. |
| `SessionMonitor.swift` | `ObservableObject` single source of truth. Owns FSEvents + timer, coalesces refreshes, drives JudgeService. Notification firing is delegated to `NotificationPlanner` (Core) — it just posts the plan. |
| `StatusItemController.swift` | `NSStatusItem` + menu (fresh-on-open, cache-rendered). Also owns `StatusBadgeView` — the Dropbox-style red count badge (see UI notes). |
| `IconRenderer.swift` | menu-bar glyph + (legacy) dot images; `NSColor(hex:)`. |
| `ReportView.swift` | the SwiftUI report window (header, status strip, rows, actions, motion). Row actions: **quick-reply popover** on needs-reply rows (a small `↩` button in the action area → popover with an auto-focused field; types into the window + Enter, then closes), graceful **/close** (green check), **force-close** (red ✕ → `closeTerminal`), fix-name (sparkles). Focus is the whole-info-area tap — the dead decorative focus icon was removed. Reply was an always-on inline bar that ate a full row per needs-reply session; it's now a popover so rows stay compact (and living in its own popover window, it can't conflict with the row's click-to-focus — the old "keep the bar outside the tap-gesture" hack is gone). The reply `↩` is always visible (discoverable); the other action icons are hover-gated. **Status-dot vertical alignment gotcha:** the dot is top-aligned in the row HStack + a manual `.padding(.top, prominent ? 8 : 7)` nudge to sit level with the title's first line. Do NOT center-align that HStack to "fix" it — it also holds the flexible full-height `AccentEdge`, and a center-aligned stack computes a row height *shorter than its content*, overflowing the last-message text down into the next element (clipped text / collision). Top-align keeps row height = details height. The question/last-message is given more lines + a louder color on needs-reply rows. |
| `ReportWindowController.swift` / `SettingsWindowController.swift` | host SwiftUI in dark `NSWindow`s; wire the action closures (focus / close / **force-close** / new / fix-name / **reply**). |
| `SettingsView.swift` / `AppSettings.swift` | refresh-cadence + **launch-at-login** toggle (UserDefaults / `LoginItem`). |
| `LoginItem.swift` | launch-at-login via `SMAppService.mainApp` (macOS 13+). Reads real state from `.status`; no-op in the dev binary (no bundle id → toggle disabled in Settings). |
| `FSEventsWatcher.swift` | FSEvents on `~/.claude/sessions/`, debounced. |
| `Theme.swift` / `StateStyle.swift` / `AmbientBackground.swift` / `StatusDot.swift` | design system: tokens, per-state styling, glow+grain background, pulsing dot. |
| `ClaudeCLI.swift` | shared headless `claude -p --model haiku` runner (recursion guard + PID-ignore). Now routes through the public `Shell.run` (25 s watchdog + drained stderr) instead of its own bare `Process` — so a hung/chatty `claude -p` is killed at the deadline instead of blocking the judge forever. |
| `Judge.swift` / `JudgeService.swift` | classify finished turns DONE/WAITING/ACTIVE; refine sidecars. |
| `NameSuggester.swift` | Haiku title for the fix-name action. |
| `HookRunner.swift` / `HookInstaller.swift` | hook entry points + safe settings.json install. |
| `Notifier.swift` | macOS notifications: `UserNotifications` (branded icon + tap-to-focus via a delegate) when bundled, enriched `osascript` fallback for the bare dev binary. Needs-reply banners carry an **inline "Reply" text action** (category `GCB_NEEDS_REPLY`) — typed text is injected into that window via `sendText`; only attached when the match is confident (`terminalID` + `!isGuessed`). |
| `SessionLauncher.swift` | folder picker → `GhosttyClient.newSession`. |
| `WindowActivation.swift` | brings a window to the front (app is always `.regular` now; no more `.accessory` flipping). |
| `FontLoader.swift` / `AppIcon.swift` | register bundled fonts; draw the runtime Dock/Cmd-Tab icon. |
| `Resources/Fonts/` | bundled OFL fonts (Martian Mono, IBM Plex Mono) + OFL licenses. |

## Hard-won facts — Ghostty AppleScript (verified via full sdef dump, current Ghostty)

The original Python skill's notes are **partly outdated**. Current truth:
- `terminal` exposes only `id`, `name`, `working directory`. **`working directory` is empty.** No pid/tty/process. → there is **NO reliable window↔session join key**; matching is necessarily fuzzy.
- Window/tab **indices are unstable** (reorder on focus). Always act by the stable terminal **`id` (UUID)**.
- Ghostty **DOES expose** (newer versions): `input text`, `send key`, `send mouse …`, `new window`/`new tab`/`split` (with a `surface configuration`), `focus`, `close`, `perform action`. The old "no injection possible" note is wrong.
- **Claude Code submits on a real Enter KEY, not a CR char.** `input text "x" & return` types but does NOT submit — you must follow with `send key "enter" to theTerm`. (`GhosttyClient.sendText(submit:)` does this.)
- `surface configuration` (record-type) has `initial working directory`, `command`, `initial input`, `wait after command`, `environment variables`. `newSession` opens a window directly in a cwd via this (no `cd` detour). A shell configured to auto-start `claude` in new windows means `newSession` should only set the cwd — injecting `claude` would double it.

## Key design decisions (don't relitigate without reason)

- **Full native Swift app**, not a Claude Code plugin — accepted separate distribution (Homebrew/Sparkle, Apple Dev account for notarization). Going native killed the SwiftBar-era bug class (menu vibrancy desaturating colors, `sfconfig`, focus-stealing `open -g`, the HTTP focus server).
- **SESSION-CENTRIC** rows (the original Python tool was deliberately *tab-centric* — this diverges). One row per live session; status/cwd always come from the session, so a bad window match can't corrupt status. Windows with no live session are NOT shown (this killed the "ghost row" class). The window is matched best-effort for **title label + focus/close/rename target only**.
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

**Why green was rare, and the 2026-06-02 rebalance (working tree).** Symptom: `safeToClose` (green) almost never appeared — across all live sidecars there were **0 `DONE` verdicts**. Two causes: the judge's old prompt counted any *offer* of next steps as `WAITING`, and a `WAITING` verdict then locked the row yellow for a full 24h. Fix — all preserving the safety rule that **a genuine pending question is NEVER marked safe-to-close**:
- `Judge.swift` prompt now separates a *blocking* question/decision/credential request (`WAITING`) from an *optional* "want me to…?" offer on a finished turn (`DONE`).
- `Recommender` decays an offer-only `WAITING` to `safeToClose` after `quietHours` (= **2.0**, the tunable knob) with no pending question; a trailing `?` / blocking hint keeps it `needsReply` at any age. `looksDone` recognises completion beyond a trailing `"done."` (leading "Done —/!", "ready to merge", ✅, …); `"want me to"`/`"let me know"` were dropped from `questionHints` (optional offers aren't blocking — the trailing-`?` check still gates real questions). Unit-tested: `waitingDecaysToSafe`, `questionNeverDecays`.

**Hooks are installed live** in `~/.claude/settings.json` (pointing at the `.build` debug binary), and the **legacy `tabs-on-stop.py` Stop hook was removed** (it wrote the same sidecar → would race). Backup: `~/.claude/settings.json.bak-gcb-*`. Re-run `--install-hooks` after packaging to repoint at `/Applications`.

## UI / design system

"Mission control" dark aesthetic. **Martian Mono** (display: title + section labels) + **IBM Plex Mono** (telemetry/body), registered at launch by `FontLoader` from `Bundle.module`. `Theme` is the single source for color/type/spacing. `AmbientBackground` glow tracks the most urgent state. Working rows are visually dominant + get a pulsing dot (`StatusDot`) and a shimmer on the accent edge; rows animate on reorder. **Token/cost measurement was removed entirely (2026-06-02)** — cost first (summing tokens at API rates wildly overstated real spend vs the subscription), then the token counts too (they didn't add value as displayed). The whole accounting layer (`Usage.swift`, the usage scan in `Transcript`, the `tokens/tokensText/costText/costUSD` fields on `TabRow`, the `SessionMonitor` totals, the header `↓ <tokens>` readout, the per-row token text) is gone — to bring it back, restore `Usage.swift` + the `TranscriptScan.usage` field and re-thread it. The status engine never depended on it.

**Menu-bar icon** (`IconRenderer.statusBarImage` + `StatusBadgeView`): the glyph is `terminal` (the `>_` prompt) — the most on-identity mark for a Claude-Code-in-Ghostty tool, and distinctive among system icons. It stays a **template** image (auto-adapts to light/dark menu bars, inverts on click) and **fills solid** (`terminal.fill`) on needs-reply — same silhouette, no layout jump, but visually loud, so it pops exactly when it needs you. Fill (not color) because a template image can't carry color anyway, and outline→fill is the native inactive→active convention. **An explicit `SymbolConfiguration(pointSize: 16)` is mandatory** — without it the symbol renders at its tiny default size and looks dwarfed next to the ~22–24pt system icons (this was the original "doesn't align" bug). The session count is a **Dropbox-style red badge** (`StatusBadgeView`, `0xFF3B30`) pinned to the button's top-right corner — NOT the old plain `" 5"` title. It's a separate subview (not baked into the button image) so the glyph stays a template; circle for one digit, pill for more (`99+` cap), hidden at 0, and `hitTest` returns nil so clicks fall through to open the menu. Earlier dead-ends rejected: `macwindow` (generic), `macwindow.badge.plus` for needs-reply (reads as "add a window"), a custom hand-drawn glyph (no gain over stock `terminal`, fiddly template knockout).

## Dev-binary vs bundle gotchas

- **`Bundle.module`** works when running the built binary from `.build/.../debug/` (SwiftPM copies the resource bundle next to it). Fonts load fine in dev.
- **Notifications use `UserNotifications` when bundled, `osascript` otherwise** (`Notifier`, commit `3ac8561`). `Notifier.canUseUN` gates on `Bundle.main.bundleIdentifier != nil`. Two hard-won facts: **(1) `Bundle.main.bundleIdentifier` is only set on a LaunchServices launch** (`open` / double-click / installed `.app`). Running the bundle's Mach-O *directly by path* (e.g. `dist/.../GhosttyClaudeBar --test-notify`) leaves it nil → osascript fallback fires with the generic Script Editor icon + "Notification" placeholder. That's a TEST artifact, not the real app — to fire a genuine UN notification, `kill -USR1 <pid>` the running app. **(2) The `requestAuthorization` completion MUST be `@Sendable`** — `Notifier` is `@MainActor`, so an un-annotated closure inherits main-actor isolation and Swift 6's executor assertion `SIGTRAP`s when UN calls it back on its background XPC queue (this cost a crash — fixed in `3ac8561`).
- **App icon**: a bare `swift run` binary has no `.icns` → macOS shows a generic "EXEC" placeholder. Two mitigations: (a) in dev, `AppIcon` draws one at runtime and sets `NSApp.applicationIconImage` at launch — but that only repaints the live Dock/Cmd-Tab icon *after* launch, so on-disk surfaces (Finder, first launch frame) still show EXEC; (b) the **packaged `.app`** carries a real `AppIcon.icns` in its `Info.plist`, so LaunchServices itself has the icon and EXEC never appears. See "Packaging" below.
- **Dock presence**: the app is now `.regular` for its whole run (persistent Dock icon + Cmd-Tab; commit `7aa9f34`). It used to be `.accessory`/`LSUIElement` and flip to `.regular` only while a window was open — but closing the window then made it look quit. Trade-off introduced by this: as a foreground `.regular` app, Sequoia throws a one-time TCC cascade (Photos / Apple Music / network-volume) the app never actually needs. Denying all is safe — and now that the bundle is signed with a stable cert (see "Code signing & TCC"), the deny **sticks across rebuilds** instead of re-prompting every build.

## Code signing & TCC

- **The app needs ZERO of the TCC permissions Sequoia prompts for** (Photos, Apple Music / Media Library, network volumes). Verified: no `Photos`/`MediaPlayer`/`iTunesLibrary` linked (`otool -L`), no PhotoKit/MediaPlayer/`NSAppleScript`-to-media code, no session `cwd` on a network/media volume. The prompts are macOS being aggressive toward an untrusted foreground app, NOT a real access — denying every one breaks nothing.
- **Why they USED to keep re-asking** (now fixed, 2026-06-02): an **ad-hoc** signature's code hash changes every build, so TCC — which keys its remembered allow/deny on the signing identity — saw each rebuild as a new app and forgot the deny.
- **FIXED — the bundle is now signed with a stable cert.** `package-app.sh` codesigns the whole `.app` with the first available **Apple Development** / **Developer ID Application** cert (`security find-identity`; override via `GCB_SIGN_ID`; ad-hoc fallback when no cert, so the script still runs on the mini / other machines). The current cert is `Apple Development: douwe@hey.com`, stable `TeamIdentifier=82DV55SJB9` — a free Apple-ID dev cert, no paid account. Because the identity is now stable across rebuilds, a TCC "Don't Allow" sticks. Verified: `codesign --verify --strict` passes, `Authority=Apple Development…`. This required moving the font bundle into `Contents/Resources` first (see Packaging) — `codesign` rejects content at the `.app` root, and that rejection hits even when you target just the inner Mach-O.
- **`spctl --assess` still reports "rejected" — that's expected and harmless here.** Gatekeeper's *distribution* assessment only passes for a **Developer ID** cert + **notarization**; an Apple Development cert fails it. But a locally-built app carries no quarantine flag, so Gatekeeper never gates its launch, and the TCC-stability win comes from the signing *identity*, not from passing spctl. A **paid** Apple Developer Program ($99/yr) is only needed for the Developer-ID + notarization path (clean launch on *other* people's Macs) and the App Store — still deferred.

## Packaging (`scripts/package-app.sh`)

Wraps the SwiftPM binary into `dist/GhosttyClaudeBar.app` (gitignored). `--install` also copies to `/Applications` and re-points the Claude Code hooks at the installed binary (via `--install-hooks`, which reads `Bundle.main.executablePath`). Key facts:

- **The `.icns` is generated from the app's own runtime icon art** — `AppIcon.exportIconset(to:)` (invoked by the `--export-iconset <dir>` flag) renders every size `iconutil` needs into a `.iconset`, then the script runs `iconutil -c icns`. No separate art file to drift; the icon is defined once in `AppIcon.draw(size:)`. `pngData(pixels:)` draws into a fixed-size `NSBitmapImageRep` (not `lockFocus`, which would render at the display's backing scale) for deterministic pixel sizes.
- **The SwiftPM resource bundle (`GhosttyClaudeBar_GhosttyClaudeBar.bundle`, the fonts) now lives in `Contents/Resources/`** (moved there 2026-06-02 so the `.app` can be codesigned — content at the `.app` root is what `codesign` rejects). It is NOT resolved via the compiler-generated `Bundle.module` (which `fatalError`s if the bundle isn't where its toolchain-specific candidates expect). Instead `FontLoader.resourceBundle` does an explicit search: `Bundle.main.resourceURL` (= `Contents/Resources` in the packaged `.app`) → next-to-the-binary (`swift run` dev build) → `Bundle.module` as a last resort. Verified: `--fonts` lists both families from the packaged binary running out of `Contents/Resources`.
- **The outer `.app` IS now `codesign`-sealed** with a stable cert (see "Code signing & TCC") — possible precisely because the font bundle moved out of the root. The script signs with `codesign --force -s "<identity>"` (no `--options runtime`/`--timestamp`: those are for notarization, which needs network + a paid Dev account). Locally built ⇒ no quarantine flag ⇒ launches on double-click without a Gatekeeper prompt regardless of `spctl`.
- `Info.plist` sets a stable `CFBundleIdentifier` (`io.github.ai-dmvanloenen.ghostty-claude-bar` — drives the `UserNotifications`/TCC identity), `CFBundleIconFile=AppIcon`, min system 14.0. **`LSUIElement` was removed** (commit `7aa9f34`): the app is a persistent `.regular` Dock app via `setActivationPolicy(.regular)` at launch, which the menu-bar-agent flag contradicted.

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
2. ✅ **FIXED — `ClaudeCLI` hang / stderr deadlock (P0 #2).** `Shell` is now
   `public` with `env:` + `onLaunch:`, and **drains stderr to `/dev/null`**;
   `ClaudeCLI` routes through it with a 25 s watchdog. A stuck/chatty `claude -p`
   is killed at the deadline instead of pinning the judge + its `IgnoredPIDs` entry.

P1 (notification correctness): ✅ **double-fire (heuristic WAITING → Haiku DONE)
and ✅ re-fire on busy flicker are FIXED** — extracted into the pure, unit-tested
`NotificationPlanner` (holds the ping while `awaitingJudge`; dedupes needs-reply on
`verdictTS`).

### 2026-06-02 deep review (`docs/deep-review-2026-06-02.md`, Codex) — all 4 ✅ FIXED

1. ✅ **Packaged hooks: install not idempotent + uninstall missed them.** `HookInstaller`
   keyed its removal needle on the binary NAME `ghostty-claude-bar`, but the packaged
   executable is `GhosttyClaudeBar` (case + dashes differ; `String.contains` is
   case-sensitive) → re-install appended DUPLICATE Stop/Notification hooks (double
   sidecar writes / notifications) and uninstall couldn't remove them. Now keyed on the
   stable `--stop-hook` / `--notify-hook` FLAG (matches dev + packaged; a single
   re-install also dedupes any duplicates the old bug left).
2. ✅ **`.done` notification swallowed on heuristic-DONE turns.** `NotificationPlanner`
   held the ping while `awaitingJudge` but still advanced `prevStates` to the held
   `.safeToClose`, so the settled Haiku DONE was no longer a transition → no ping. Now
   it HOLDS the last settled state for `awaitingJudge` rows (regression test
   `plannerHeuristicDoneNotSwallowed` — verified red on the old line, green on the fix).
3. ✅ **Fix-name renamed empty / bad output verbatim.** The fingerprint is seeded with
   the cwd, so an empty session cleared the `> 20` guard. `NameSuggester` now strips the
   cwd seed before the content check, and `isValidTitle` rejects refusals / prose /
   command-like / over-long output before it's typed as `/rename` (degrades to no-op).
4. ✅ **AppleScript escaping brittle on newlines.** Centralized
   `GhosttyClient.escapeForAppleScript` (escapes `\`/`"` AND flattens newlines, which
   can't live in an AScript `"…"` literal) used by `sendText`/`newSession`; the dev
   `Notifier` osascript path now routes through `Shell.run` (watchdog + drained stderr)
   and shares that escaper.

## Status & next

P0–P4 ✓, redesign ✓, perf ✓, status engine ✓, control surface ✓ (focus / **quick-reply** / graceful-close / **force-close** / fix-name / new-session / notifications). **P5 — packaging: DONE (bar notarization).** `scripts/package-app.sh` produces `dist/GhosttyClaudeBar.app` (real `.icns`, stable bundle id, **stable-cert codesigned** — Apple Development, font bundle in `Contents/Resources`; `--install` → `/Applications` + re-point hooks). **Notifications use `UserNotifications`** — branded icon, `project · state · last-message` content, tap-to-focus, **inline Reply text action**, osascript fallback for dev. Persistent `.regular` Dock app.

**Recent work (2026-06-02, on `docs/code-review-2026-05-30`):**
robustness — `Shell` public + watchdog/stderr-drain, `ClaudeCLI` routed through it (P0 #2); notification correctness — `NotificationPlanner` fixes double-fire + flicker (P1 #3/#4, unit-tested); **launch-at-login** (`LoginItem`/SMAppService + Settings toggle); **force-close** (`GhosttyClient.closeTerminal`, red ✕ button); **quick-reply** (inline row field + banner Reply action, surfaces the question); removed the dead focus icon. README got Requirements + Setup + Sharing sections. Then the **2026-06-02 Codex deep review**: all 4 findings fixed — idempotent flag-keyed hook install/uninstall, the swallowed `.done` notification, fix-name validation/empty-session guard, centralized AppleScript newline-safe escaping. Build clean, 23 tests pass, smoke launch OK. The whole uncommitted batch was then committed in 5 thematic commits, pushed, and folded into PR #1 (now 14 commits, base `main`).

**Recent work (2026-06-02, later session — committed + merged via PR #1):**
- **Token/cost measurement removed entirely** (they didn't add value as shown): deleted `Usage.swift`, the `TranscriptScan.usage` field + cost scan, the `Collector` threading, the `tokens/tokensText/costText/costUSD` fields on `TabRow`, the `SessionMonitor` totals, and both UI sites (header `↓` readout + per-row token text). To bring it back: restore `Usage.swift` + `TranscriptScan.usage` and re-thread. Status engine never touched it.
- **Min-width "last active" badge fix** (`ReportView.titleRow`): the age pill is now `.fixedSize() + .layoutPriority(1)` (never compresses/clips); `FolderBadge` lost `.fixedSize()` so it ellipsizes. Degradation order: folder badge shrinks → title truncates → age pill always whole.
- **Bundle codesigning shipped** (the P5 TCC-nag fix): font bundle relocated to `Contents/Resources`, `FontLoader` reworked to resolve it explicitly, `package-app.sh` signs the whole `.app` with a stable Apple Development cert. Installed to `/Applications`, verified (`codesign --verify --strict` ✓, fonts load ✓, launches ✓). See "Code signing & TCC" + "Packaging".
- Build clean, 23 tests pass, signed app launches. Committed + merged into `main` via **PR #1**.

**Recent work (2026-06-02, this session — `feature/graceful-empty-state`, PR #2 OPEN):**
- **Cross-machine install verified on the Mac mini.** Cloned `main`, then `swift build -c release` + `swift test` (25) + `package-app.sh` all green; the ad-hoc signing fallback was exercised (mini has no cert), and `--fonts` confirms the `Contents/Resources` font relocation resolves on a second Mac. **Gotcha:** the mini's standalone **Command Line Tools were broken for SwiftPM** (`Package.__allocating_init` undefined-symbol manifest-link error — a stale `libPackageDescription.dylib` vs a newer `.swiftmodule`); a trivial `swift package init` failed identically, proving it was the toolchain, not the app. Installing **full Xcode** fixed it. Distribution reality check: the binary is **arm64-only** + **not notarized** → another Mac needs the Gatekeeper "Open Anyway" step; a clean any-Mac install still needs a paid Apple Dev account (notarization) + a universal (arm64+x86_64) build.
- **Graceful missing-dependency empty state** (PR #2): new `Core/Dependencies.swift` — pure, unit-tested `state(claudeInstalled:ghosttyInstalled:)` → `.ready`/`.noGhostty`/`.noClaudeCode`/`.neither` (Claude = does `~/.claude` exist, via new `Paths.claudeDir`; Ghostty via `NSWorkspace` bundle-id lookup `com.mitchellh.ghostty` in the app layer, injected in to keep Core AppKit-free). `SessionMonitor` publishes `dependencyState`, recomputed each refresh. `ReportView.EmptyStateView` now branches per-case with the right copy/icon + an `InstallLinkButton` (ghostty.org / docs.claude.com), and `StatusStrip` names the reason instead of always "no live sessions". 2 new Core tests; 25 pass. Logic is unit-tested but the rendered missing-dep cards can't be eyeballed headlessly.

**Next actions (open — start here):**
1. **Eyeball the last-mile UI** (can't be verified headlessly): grant System Settings → Notifications → Ghostty Claude Bar, then `kill -USR1 $(pgrep -f GhosttyClaudeBar.app)` and check the banner shows the **Reply** field; on a real needs-reply row, click the `↩` button → type in the reply popover → confirm it lands + submits; click the red ✕ → confirm it closes the right surface; toggle launch-at-login in the packaged app.
2. ✅ **DONE — TCC prompt nags fixed** by codesigning the bundle with a stable Apple Development cert (`package-app.sh`), so "Don't Allow" sticks across rebuilds — see "Code signing & TCC". (Last-mile: deny the one-time Sequoia prompts once on the freshly-signed app; they should not return on later rebuilds.)
3. **Still open:** a *notarized* bundle (paid Apple Dev account — for clean launch on OTHER Macs; the local bundle is already stable-cert signed), README demo GIF, Sparkle auto-update + Homebrew cask. (The 2026-05-30 + 2026-06-02 review findings are all fixed.) Possible follow-ups: interrupt (Esc) button, broadcast commands, global "jump to next waiting" hotkey, terminal-backend abstraction.

**Getting it shareable:** ✅ **PR #1 is MERGED into `main`** (`docs/code-review-2026-05-30`) — all the working-app code (packaging, notifications, control surface, both review rounds) is now on `main`, so `scripts/package-app.sh` lives there. The graceful-empty-state work is in **PR #2** (`feature/graceful-empty-state` → `main`, OPEN). **Remaining to share with OTHER people:** a *notarized* bundle (paid Apple Dev account) + a universal (arm64+x86_64) build + a DMG / Homebrew cask — until then it's build-it-yourself on an Apple-Silicon Mac, or hand the ad-hoc `.app` to a fellow Apple-Silicon + Claude-Code + Ghostty user willing to do the one-time Gatekeeper "Open Anyway". Do not delete branches (Douwe, from the GitHub UI).
