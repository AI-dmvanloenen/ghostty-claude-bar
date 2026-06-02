#!/usr/bin/env bash
#
# Package the SwiftPM executable into a proper macOS .app bundle.
#
# A bare `swift run` / `swift build` binary has no Info.plist and no icon
# resource, so macOS shows the generic "EXEC" placeholder. This wraps the
# release binary in a real bundle with:
#   - AppIcon.icns generated from the app's own runtime icon art (single source
#     of truth — see AppIcon.exportIconset / `--export-iconset`),
#   - an Info.plist with a stable CFBundleIdentifier (NO LSUIElement — the app
#     keeps a persistent Dock icon via .regular; see WindowActivation),
#   - an ad-hoc code signature (notarization needs an Apple Dev account; for
#     local use, right-click -> Open the first time to clear Gatekeeper).
#
# Usage:
#   scripts/package-app.sh            # build dist/GhosttyClaudeBar.app
#   scripts/package-app.sh --install  # also copy to /Applications + re-point hooks
#
set -euo pipefail

cd "$(dirname "$0")/.."

APP_NAME="GhosttyClaudeBar"                              # CFBundleExecutable / .app name
DISPLAY_NAME="Ghostty Claude Bar"
BUNDLE_ID="io.github.ai-dmvanloenen.ghostty-claude-bar"
PRODUCT="ghostty-claude-bar"                             # SwiftPM product name
RES_BUNDLE="GhosttyClaudeBar_GhosttyClaudeBar.bundle"    # SwiftPM resource bundle
VERSION="0.1.0"

APP="dist/$APP_NAME.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

echo "▸ Building release…"
swift build -c release
BIN="$(swift build -c release --show-bin-path)"

echo "▸ Assembling $APP …"
rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"

# Binary, renamed to match CFBundleExecutable.
cp "$BIN/$PRODUCT" "$MACOS/$APP_NAME"

# Resource bundle (fonts). Lives in Contents/Resources so the outer .app can be
# codesigned — codesign rejects content sitting at the .app ROOT as "unsealed
# contents present in the bundle root". FontLoader.resourceBundle resolves it
# from Bundle.main.resourceURL (= Contents/Resources) here, and from next-to-the-
# binary in the `swift run` dev build.
cp -R "$BIN/$RES_BUNDLE" "$RESOURCES/$RES_BUNDLE"

echo "▸ Generating icon…"
ICONSET="$(mktemp -d)/$APP_NAME.iconset"
"$BIN/$PRODUCT" --export-iconset "$ICONSET"
iconutil -c icns "$ICONSET" -o "$RESOURCES/AppIcon.icns"

echo "▸ Writing Info.plist…"
cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>                <string>$DISPLAY_NAME</string>
    <key>CFBundleDisplayName</key>         <string>$DISPLAY_NAME</string>
    <key>CFBundleIdentifier</key>          <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>          <string>$APP_NAME</string>
    <key>CFBundleIconFile</key>            <string>AppIcon</string>
    <key>CFBundlePackageType</key>         <string>APPL</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleShortVersionString</key>  <string>$VERSION</string>
    <key>CFBundleVersion</key>             <string>$VERSION</string>
    <key>LSMinimumSystemVersion</key>      <string>14.0</string>
    <key>NSHighResolutionCapable</key>     <true/>
    <key>NSPrincipalClass</key>            <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>    <string>MIT licensed.</string>
</dict>
</plist>
PLIST

# Signing. Now that the resource bundle lives in Contents/Resources, the outer
# .app is a well-formed bundle and we CAN seal it. Signing with a STABLE cert
# (vs the linker's ad-hoc signature, whose cdhash changes every build) is what
# makes macOS TCC remember an allow/deny across rebuilds — otherwise each build
# looks like a brand-new app and the prompts return.
#
# Identity: override with GCB_SIGN_ID, else auto-pick the first Apple Development
# / Developer ID Application cert in the keychain. No cert → fall back to ad-hoc
# (still runs locally; TCC just won't remember across rebuilds). A free Apple ID
# "Apple Development" cert is enough for local use; notarization (clean launch on
# OTHER Macs) additionally needs a paid Developer ID cert + `xcrun notarytool`.
SIGN_ID="${GCB_SIGN_ID:-$(security find-identity -v -p codesigning 2>/dev/null \
    | awk -F'"' '/Apple Development|Developer ID Application/{print $2; exit}' || true)}"
if [[ -n "$SIGN_ID" ]]; then
    echo "▸ Signing with: $SIGN_ID"
    # No --options runtime / --timestamp: those are for notarization (network +
    # an Apple Dev account). A plain stable-cert signature is all TCC needs to
    # remember decisions across rebuilds.
    codesign --force -s "$SIGN_ID" "$APP"
    codesign --verify --strict --verbose=2 "$APP"
else
    echo "▸ No stable signing identity found — leaving the ad-hoc (linker) signature."
    echo "  (Set GCB_SIGN_ID or add a free 'Apple Development' cert to stop TCC re-prompts.)"
fi
SIG="$(codesign -dvv "$APP" 2>&1 | awk -F= '/^Authority=/{print $2; exit}')"
[[ -z "$SIG" ]] && SIG="ad-hoc"
echo "✓ Built $APP ($(du -sh "$APP" | cut -f1), signed: $SIG)"

if [[ "${1:-}" == "--install" ]]; then
    DEST="/Applications/$APP_NAME.app"
    echo "▸ Installing to $DEST …"
    rm -rf "$DEST"
    cp -R "$APP" "$DEST"
    echo "▸ Re-pointing Claude Code hooks at the installed binary…"
    "$DEST/Contents/MacOS/$APP_NAME" --install-hooks
    echo "✓ Installed. Launch from /Applications, Spotlight, or:"
    echo "    open \"$DEST\""
fi
