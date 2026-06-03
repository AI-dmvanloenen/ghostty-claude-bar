# ghostty-claude-bar

A native macOS menu-bar app that **shows you all of your open Claude Code sessions** and tells you, at a glance, **which of your running Claude Code sessions need you right now** across every open [Ghostty](https://ghostty.org) window.

<p align="center">
  <img src="assets/screenshot.png" alt="ghostty-claude-bar report window: live Claude Code sessions grouped by working / needs-reply / idle / safe-to-close" width="720">
</p>

As you run more parallel Claude Code agents, the real problem stops being "what am I working on" and becomes "which of these six terminals is *waiting on me*?" This puts that answer in your menu bar:

- 🔴 **Working** — a turn is actively running
- 🟠 **Needs reply** — Claude finished and is waiting on you
- 🟡 **Idle** — alive but quiet
- 🟢 **Safe to close** — done and stale
- ⚪ **Other** — a Ghostty window with no Claude session

Click any row to jump straight to that window. From the report window you can also
focus, close, rename, or launch sessions without leaving the dashboard.

<p align="center">
  <img src="assets/menu.png" alt="ghostty-claude-bar menu-bar dropdown: every live session and its state, one click away" width="420">
</p>

> **Status: working, pre-release.** Built in public, phase by phase. It began life
> as a Python + SwiftBar Claude Code skill; this is the ground-up native Swift
> rewrite. Session detection, window↔session matching, the live status engine, the
> report window, and notifications are all in. Remaining before a 1.0: a
> signed/notarized build with auto-update (see [Roadmap](#roadmap)). A locally
> built `.app` runs today.

## Why native (vs the SwiftBar original)

Going native erases a whole class of bugs the SwiftBar version fought: menu **vibrancy** desaturating status colors, the `sfconfig` palette workaround, focus-stealing `open -g` refresh pings, and a separate HTTP server just to make report rows clickable. A real `NSStatusItem` draws its own icons and handles its own clicks — none of that machinery is needed.

## Requirements

| Need | Why |
|---|---|
| **macOS 14 (Sonoma) or later** | Menu-bar app target; uses `UserNotifications` + modern AppKit/SwiftUI. |
| **[Ghostty](https://ghostty.org)** (recent build) | The terminal it watches. It drives Ghostty over AppleScript — `input text` / `send key` / `focus` / `close` — which only recent Ghostty versions expose. |
| **[Claude Code](https://claude.com/claude-code)** (the `claude` CLI) | Two roles: the app reads its live session files in `~/.claude/sessions/`, and it shells out to `claude -p --model haiku` to judge whether a finished turn is *done* or *waiting on you*. **No API key** — it reuses your existing Claude Code auth. Found on `PATH` / `~/.local/bin` / Homebrew. |
| **Xcode 16+ / Swift 6 toolchain** | Only to build from source (the route below). Not needed once you have the `.app`. |

First launch also needs two macOS permissions (you'll be prompted):

- **Automation → Ghostty** — *required.* This is how it enumerates, focuses, and sends text to windows. Allow it or nothing works.
- **Notifications** — optional, only for the needs-reply banners.

> macOS may *also* prompt for **Photos / Apple Music / network volumes** on a locally built app. The app needs **none** of these — it's a side effect of an ad-hoc signature on an unsigned foreground app. **Deny them all; nothing breaks.** (A stable code signature makes the prompts stop recurring — see [Roadmap](#roadmap).)

## Setup

```sh
git clone https://github.com/AI-dmvanloenen/ghostty-claude-bar.git
cd ghostty-claude-bar
```

**Build & install the app (recommended).** This produces a real `.app` with an icon and a stable identity, copies it to `/Applications`, and wires the Claude Code status hooks into `~/.claude/settings.json` (backed up first):

```sh
scripts/package-app.sh --install
open /Applications/GhosttyClaudeBar.app
```

A `>_` glyph appears in your menu bar (with a red badge counting live sessions). Grant **Automation → Ghostty** when prompted; deny anything else.

**Or just run it from source** (no install, no hooks — good for hacking):

```sh
swift build
swift run ghostty-claude-bar    # menu-bar glyph appears; Ctrl-C to quit
swift test                      # core unit tests
```

> The hooks make status flip **instantly** on turn-end / blocked-on-you. Without them (the `swift run` path) status still updates, just on the file-watch + timer cadence rather than the moment a turn ends. `scripts/package-app.sh --install` installs them; the binary's `--install-hooks` / `--uninstall-hooks` flags manage them by hand.

### Sharing it with someone else

The clean path is the one above — **have them clone and run `scripts/package-app.sh --install` on their own Mac.** Because it's built locally there's no quarantine flag, so it launches with no Gatekeeper fuss.

If instead you hand them a **prebuilt** `dist/GhosttyClaudeBar.app` (zipped, AirDropped, downloaded), macOS quarantines it and Gatekeeper will block the first open — it's only ad-hoc-signed, not notarized. They clear it once with either:

```sh
xattr -dr com.apple.quarantine /path/to/GhosttyClaudeBar.app   # then double-click
```

…or **right-click → Open → Open** in Finder the first time. After that it launches normally. (Proper notarization — so it opens with zero friction on any Mac — needs a paid Apple Developer account; it's on the roadmap.)

## Roadmap

- [x] **P0** — Package scaffold + runnable menu bar with native colored dots (demo data)
- [x] **P1** — Core data layer: parse `~/.claude/sessions`, enumerate Ghostty via AppleScript, match windows ↔ sessions
- [x] **P2** — Wire real data into the menu; click-to-focus by terminal UUID
- [x] **P3** — Live refresh (30s timer + FSEvents on `~/.claude/sessions/` + fresh-on-open); model-judged done/waiting verdicts read from Stop-hook sidecars
- [x] **P4** — Native SwiftUI report window (sessions grouped by state, age, last-message preview, click-to-focus) + live Settings (refresh cadence)
- [x] **Status engine** — event-driven via Claude Code hooks (Stop + Notification), instant heuristic verdict refined by Haiku (`claude` CLI, no API key), `busy`-override for mid-turn blocks; incremental transcript caching + coalesced refresh for low overhead.
- [x] **Control surface** — focus / close / rename / launch-new from the report window; persistent `.regular` Dock app; `UserNotifications` banners (branded icon, tap-to-focus) with an `osascript` dev fallback.
- [~] **P5 — packaging** — `scripts/package-app.sh` builds `dist/GhosttyClaudeBar.app` (real `.icns`, stable bundle id, ad-hoc signature) and `--install`s it. Still open: **stable code signature** (stop the recurring TCC prompts), **notarization** (friction-free launch on others' Macs — needs a paid Apple Developer account), **launch-at-login**, **Sparkle auto-update**, a README demo GIF.
- [ ] **Later** — abstract the terminal backend (iTerm2, WezTerm, …); quick-reply / interrupt from the dashboard.

## Fonts

Bundles two OFL fonts for its typographic signature:
[Martian Mono](https://github.com/evilmartians/mono) (display) and
[IBM Plex Mono](https://github.com/IBM/plex) (telemetry). Licenses in
`Sources/GhosttyClaudeBar/Resources/Fonts/`.

## License

MIT © 2026 Douwe van Loenen
