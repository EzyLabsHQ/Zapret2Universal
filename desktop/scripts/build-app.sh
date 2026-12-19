#!/bin/sh
# Builds Zapret2Universal.app and dist/Zapret2Universal-macOS.zip
# Usage: scripts/build-app.sh [version] [github-repo owner/name]
#   needs: upstream/zapret2 (official zapret2), upstream/flowseal-win (Flowseal strategies), deps/luajit
set -eu
ROOT=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
VERSION=${1:-$(tr -d '[:space:]' < "$ROOT/VERSION").0}   # local builds: 1.0.0; GitHub sets the real number
REPO=${2:-}
BUILD="$ROOT/build"
APP="$BUILD/Zapret2Universal.app"
DIST="$ROOT/dist"
SDK=$(/usr/bin/xcrun --sdk macosx --show-sdk-path)
SWIFTC=$(/usr/bin/xcrun -f swiftc)

if [ "${REUSE_ENGINE:-0}" != 1 ]; then
    sh "$ROOT/scripts/build-engine.sh" "$ROOT/upstream/zapret2" "$ROOT/deps/luajit"
fi
rm -rf "$BUILD/strategies"
python3 "$ROOT/scripts/convert-flowseal.py" "$ROOT/upstream/flowseal-win" "$BUILD/strategies"

rm -rf "$APP"
P="$APP/Contents/Resources/Payload"
mkdir -p "$APP/Contents/MacOS" "$P/bin" "$P/lua"
for ARCH in arm64 x86_64; do
    "$SWIFTC" -module-cache-path "${CLANG_MODULE_CACHE_PATH:-$BUILD/swift-cache}" -parse-as-library -sdk "$SDK" -target $ARCH-apple-macos14.0 -framework AppKit \
        "$ROOT/macos/App/Zapret2MacApp.swift" -o "$BUILD/Zapret2Mac-$ARCH"
done
lipo -create -output "$APP/Contents/MacOS/Zapret2Mac" "$BUILD/Zapret2Mac-arm64" "$BUILD/Zapret2Mac-x86_64"
if [ "${REUSE_ICON:-0}" != 1 ] && xcrun --find actool >/dev/null 2>&1; then
    sh "$ROOT/scripts/compose.sh"
    cp "$BUILD/composer/AppIcon.icns" "$BUILD/composer/Assets.car" "$ROOT/macos/icon/"
fi
cp "$ROOT/macos/icon/AppIcon.icns" "$ROOT/macos/icon/Assets.car" "$APP/Contents/Resources/"
cp -R "$ROOT/macos/icon/Symbols" "$APP/Contents/Resources/"
sed -e "s|@VERSION@|$VERSION|g" -e "s|@REPO@|$REPO|g" "$ROOT/macos/Info.plist" > "$APP/Contents/Info.plist"

cp "$ROOT"/macos/Payload/* "$P/"
cp "$BUILD/engine/nfqws2" "$P/bin/nfqws2"
cp "$BUILD/engine/zapret2-version.txt" "$P/"
cp "$BUILD"/engine/lua/*.lua "$P/lua/"          # zapret-lib / zapret-antidpi from official zapret2
cp "$BUILD"/strategies/lua/*.lua "$P/lua/"      # blobs.lua and extras from Flowseal
cp "$BUILD"/strategies/bin/*.bin "$P/bin/"
cp -R "$BUILD/strategies/strategies" "$P/strategies"
cp "$BUILD/strategies/strategies.tsv" "$P/"
[ -f "$BUILD/strategies/targets.txt" ] && cp "$BUILD/strategies/targets.txt" "$P/" || cp "$ROOT/macos/targets-default.txt" "$P/targets.txt"
cp -R "$BUILD/strategies/default-lists" "$P/default-lists"
cp "$ROOT"/macos/user-lists/*.txt "$P/default-lists/"
echo '2.0.0' > "$P/strategies-version.txt"
cp "$ROOT/LICENSE" "$APP/Contents/Resources/LICENSE"
cp "$ROOT/deps/luajit/COPYRIGHT" "$APP/Contents/Resources/LuaJIT.txt"
cp "$ROOT/upstream/zapret2/docs/LICENSE.txt" "$APP/Contents/Resources/zapret2.txt"
chmod 755 "$APP/Contents/MacOS/Zapret2Mac" "$P"/*.sh "$P/bin/nfqws2"

codesign --force --deep --sign - "$APP"
codesign --verify --deep --strict "$APP"
mkdir -p "$DIST"
rm -f "$DIST/Zapret2Universal-macOS.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$DIST/Zapret2Universal-macOS.zip"
echo "built $VERSION: $DIST/Zapret2Universal-macOS.zip"
