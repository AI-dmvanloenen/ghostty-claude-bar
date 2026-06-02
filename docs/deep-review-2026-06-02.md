# Deep Review - 2026-06-02

Review target: current local working tree on branch `docs/code-review-2026-05-30`.

> **Resolution (2026-06-02):** all four findings confirmed against source and
> **FIXED** in the same branch. Build clean, 23 unit tests pass (incl. a new
> regression test for #2). See per-finding notes below and `CLAUDE.md` →
> "Known issues — deferred → 2026-06-02 deep review".

## Findings

### P1 - Packaged hook install is not idempotent, and uninstall misses packaged hooks ✅ FIXED

`Sources/GhosttyClaudeBar/HookInstaller.swift:33` removes commands containing
`ghostty-claude-bar`, but the packaged executable is renamed to `GhosttyClaudeBar`
in `scripts/package-app.sh:23`. The install path runs hooks from
`/Applications/GhosttyClaudeBar.app/Contents/MacOS/GhosttyClaudeBar` via
`scripts/package-app.sh:96`.

Impact: re-running `scripts/package-app.sh --install` can append duplicate
packaged Stop/Notification hooks, and `--uninstall-hooks` at
`Sources/GhosttyClaudeBar/HookInstaller.swift:56` will not remove those packaged
hooks. Duplicate hooks can double-run sidecar writes and produce duplicate
verdict timestamps/notifications.

Suggested fix: match both binary names, or identify managed hooks by exact hook
arguments such as `--stop-hook` / `--notify-hook` plus the app bundle path. Keep
legacy `tabs-on-stop.py` removal separate.

**Fix applied:** `HookInstaller` now keys removal on the `--stop-hook` /
`--notify-hook` flag (stable across the `ghostty-claude-bar` dev binary and the
`GhosttyClaudeBar` packaged one); `tabs-on-stop.py` removal kept separate on Stop;
uninstall strips by the same per-event flag. A single re-install dedupes any
duplicates the old name-based needle left behind.

### P1 - Done notifications can be swallowed for heuristic-DONE turns ✅ FIXED

`Sources/GhosttyClaudeBarCore/NotificationPlanner.swift:41` correctly holds
notifications while `awaitingJudge`, but
`Sources/GhosttyClaudeBarCore/NotificationPlanner.swift:63` still records the
held state as the previous state. If the Stop hook heuristic already classified
the turn as `.safeToClose`, the later settled Haiku `.safeToClose` no longer
looks like a transition, so
`Sources/GhosttyClaudeBarCore/NotificationPlanner.swift:54` never emits `.done`.

Impact: a completed turn can turn green in the UI but never send the intended
"done / safe to close" notification.

Suggested fix: do not advance `prevStates` for rows still awaiting the judge, or
track the last stable non-awaiting state separately. Add a regression test for
`working -> safeToClose(awaitingJudge: true) -> safeToClose(awaitingJudge: false)`.

**Fix applied:** `NotificationPlanner.plan` now holds the last settled state for
any `awaitingJudge` row instead of overwriting it with the heuristic guess.
Regression test `plannerHeuristicDoneNotSwallowed` added — verified red against the
old line, green against the fix.

### P2 - Fix-name can rename empty or bad AI output verbatim ✅ FIXED

`Sources/GhosttyClaudeBar/NameSuggester.swift:10` treats the transcript
fingerprint as content, but
`Sources/GhosttyClaudeBarCore/Transcript.swift:16` seeds that fingerprint with
the cwd. Empty sessions can therefore pass the `content.count > 20` guard.

Then `Sources/GhosttyClaudeBar/NameSuggester.swift:22` accepts the first line of
model output with almost no validation, and
`Sources/GhosttyClaudeBar/ReportWindowController.swift:44` sends it directly as
`/rename <title>`.

Impact: the app can rename an empty session, or rename to a refusal,
explanation, or malformed sentence returned by the model.

Suggested fix: require actual transcript/user/assistant content beyond the cwd
seed, and validate candidates before sending `/rename`: word count, no sentence
punctuation, no refusal/opening phrases, no command-like prefixes, and a
reasonable length cap before truncation.

**Fix applied:** `NameSuggester` strips the cwd seed from the fingerprint before
the content-length guard (empty sessions now fail it), and `isValidTitle` rejects
command-like (`/`…), preamble (`Title:`…), prose punctuation, refusal/opening
phrases, and >8-word output before `/rename` is sent — a bad reply degrades to
no-op.

### P3 - AppleScript escaping and failure handling is still brittle ✅ FIXED

`Sources/GhosttyClaudeBarCore/GhosttyClient.swift:93` and
`Sources/GhosttyClaudeBarCore/GhosttyClient.swift:134` escape only backslash and
quotes before interpolating values into AppleScript. The dev notification path
in `Sources/GhosttyClaudeBar/Notifier.swift:143` does the same, then launches
`osascript` without waiting and with failures swallowed.

Impact: rare but real inputs, such as newline-bearing paths, titles, or
notification bodies, can break generated AppleScript and silently no-op.

Suggested fix: centralize AppleScript literal escaping and normalize newlines
before interpolation. Route the dev notification backend through `Shell.run` so
it inherits timeout/reaping behavior and avoids an undrained stderr pipe.

**Fix applied:** added `GhosttyClient.escapeForAppleScript` (escapes `\`/`"` and
flattens `\r\n`/`\n`/`\r` to spaces, since a raw newline can't appear in an
AppleScript `"…"` literal); `sendText` and `newSession` use it. The dev
`Notifier` osascript path now routes through `Shell.run` (watchdog + drained
stderr) and shares the same escaper. (Note: for `display notification` the
undrained-stderr deadlock was not a practical risk — output is tiny — so that part
was tidiness; the newline flattening is the real correctness win.) Locked in by
the `appleScriptEscaping` unit test.

## Verification

- `swift test` passed: 19/19 tests.
- `swift build` passed for the executable target.
- `git diff --check` passed.

`swift test` and `swift build` initially failed in the sandbox because SwiftPM
tried to write its clang module cache under `~/.cache`. Re-running with normal
SwiftPM cache permissions succeeded.

`scripts/package-app.sh` was not run during this review because it deletes and
recreates `dist/GhosttyClaudeBar.app`; the packaging path was reviewed from
source instead.
