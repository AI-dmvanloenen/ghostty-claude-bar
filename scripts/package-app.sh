#!/usr/bin/env bash
#
# Package the SwiftPM executable into a proper macOS .app bundle.
#
# A bare `swift run` / `swift build` binary has no Info.plist and no icon
# resource, so macOS shows the generic "EXEC" placeholder. This wraps the
# release binary in a real bundle with:
#   - AppIcon.icns generated from the app's own runtime icon art (single source
#     of truth — see AppIcon.exportIconset / `--export-iconset`),
#   - an Info.plist with a stable CFBundleIdentifier + LSUIElement (menu-bar
#     agent; runtime still flips .accessory<->.regular via WindowActivation),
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

# Resource bundle (fonts). The SwiftPM-generated Bundle.module accessor resolves
# it via Bundle.main.bundleURL — which for an .app is the .app directory itself —
# so it MUST live at the .app root, not in Contents/Resources.
cp -R "$BIN/$RES_BUNDLE" "$APP/$RES_BUNDLE"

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
    <key>LSUIElement</key>                 <true/>
    <key>NSHighResolutionCapable</key>     <true/>
    <key>NSPrincipalClass</key>            <string>NSApplication</string>
    <key>NSHumanReadableCopyright</key>    <string>MIT licensed.</string>
</dict>
</plist>
PLIST

# Signing: the Apple-Silicon linker already applies an ad-hoc signature to the
# binary at build time, which is preserved by the copy above — enough to run and
# to carry a code identity. We deliberately do NOT `codesign` the outer .app: the
# SwiftPM resource bundle must live at the .app root for Bundle.module to resolve
# it, and codesign rejects anything outside Contents/ as "unsealed contents in
# the bundle root". For a locally-built, non-notarized app that's fine — it has
# no quarantine flag, so it launches on double-click without a Gatekeeper prompt.
# (Notarization / a sealed bundle needs an Apple Dev account — that's P5-future.)
SIG="$(codesign -dvv "$MACOS/$APP_NAME" 2>&1 | grep -m1 Signature= || echo 'Signature=unsigned')"
echo "✓ Built $APP ($(du -sh "$APP" | cut -f1), $SIG)"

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
