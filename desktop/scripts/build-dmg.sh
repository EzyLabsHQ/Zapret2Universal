#!/bin/sh
# Builds dist/Zapret2Universal-macOS.dmg (drag-to-Applications installer) from build/Zapret2Universal.app
# Usage: scripts/build-dmg.sh   (run scripts/build-app.sh first)
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
APP="$ROOT/build/Zapret2Universal.app"
DIST="$ROOT/dist"
STAGE="$ROOT/build/dmg"
VOL="Zapret2Universal"
RW="$ROOT/build/rw.dmg"
OUT="$DIST/Zapret2Universal-macOS.dmg"

[ -d "$APP" ] || { echo "no $APP, run scripts/build-app.sh first" >&2; exit 1; }
hdiutil detach "/Volumes/$VOL" -force >/dev/null 2>&1 || true
rm -rf "$STAGE" "$RW"
mkdir -p "$STAGE/.background" "$DIST"
ditto "$APP" "$STAGE/Zapret2Universal.app"
ln -s /Applications "$STAGE/Applications"
swift "$ROOT/scripts/dmg-background.swift" "$STAGE/.background/bg.png" "$ROOT/macos/icon/icon-1024.png"
cp "$ROOT/macos/icon/AppIcon.icns" "$STAGE/.VolumeIcon.icns"

hdiutil create -srcfolder "$STAGE" -volname "$VOL" -fs HFS+ -format UDRW -ov "$RW" >/dev/null
DEV=$(hdiutil attach "$RW" -readwrite -noverify -noautoopen | awk '/Apple_HFS/ {print $1; exit}')
SetFile -a C "/Volumes/$VOL" 2>/dev/null || true

# window layout (Finder); skipped gracefully if automation is not permitted
osascript <<EOF || echo "warning: Finder layout not applied (allow automation for Terminal)" >&2
tell application "Finder"
  tell disk "$VOL"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set the bounds of container window to {200, 120, 860, 540}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 112
    set text size of opts to 13
    set background picture of opts to file ".background:bg.png"
    set position of item "Zapret2Universal.app" of container window to {180, 195}
    set position of item "Applications" of container window to {480, 195}
    close
    open
    update without registering applications
    delay 2
    close
  end tell
end tell
EOF
sync
hdiutil detach "$DEV" >/dev/null
rm -f "$OUT"
hdiutil convert "$RW" -format UDZO -imagekey zlib-level=9 -o "$OUT" >/dev/null
rm -f "$RW"
codesign --force --sign - "$OUT" 2>/dev/null || true
echo "built: $OUT"
