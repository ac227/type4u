#!/bin/bash
# build-mac.sh — builds the single native Type4u.app bundle.
#
# The app is an InputMethodKit input method, the completion engine, the
# menu bar item and the settings window in one process. Everything is
# built with SwiftPM (no Xcode required), then hand-assembled into a
# .app bundle and ad-hoc signed.
#
# Usage: ./build-mac.sh [debug|release]

set -euo pipefail

CONFIG="${1:-release}"
case "$CONFIG" in
  debug|Debug)
    SWIFT_CONFIG="debug"
    ;;
  release|Release)
    SWIFT_CONFIG="release"
    ;;
  *)
    echo "Usage: ./build-mac.sh [debug|release]" >&2
    exit 1
    ;;
esac

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_PKG="$SCRIPT_DIR/mac/Type4uIM"
OUT_DIR="$SCRIPT_DIR/out"
APP="$OUT_DIR/Type4uIM.app"

echo "=== [1/3] Building Type4uIM ($SWIFT_CONFIG) ==="
swift build --package-path "$APP_PKG" -c "$SWIFT_CONFIG" --product Type4uIM
BIN_DIR="$(swift build --package-path "$APP_PKG" -c "$SWIFT_CONFIG" --show-bin-path)"

if [ ! -x "$BIN_DIR/Type4uIM" ]; then
  echo "ERROR: Type4uIM executable not found in $BIN_DIR" >&2
  exit 1
fi

echo "=== [2/3] Assembling $APP ==="
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp "$BIN_DIR/Type4uIM" "$APP/Contents/MacOS/Type4uIM"
cp "$APP_PKG/Resources/Info.plist" "$APP/Contents/Info.plist"
cp "$APP_PKG/Resources/AppIcon.tiff" "$APP/Contents/Resources/AppIcon.tiff"
for lproj in "$APP_PKG/Resources"/*.lproj; do
  [ -d "$lproj" ] && cp -R "$lproj" "$APP/Contents/Resources/"
done
cp -R "$BIN_DIR/Type4uCore_Type4uCore.bundle" "$APP/Contents/Resources/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "=== [3/3] Signing (ad-hoc) ==="
codesign --force --deep --sign - "$APP"

echo ""
echo "=== Build complete ==="
echo "  Bundle : $APP"
echo "  Size   : $(du -sh "$APP" | cut -f1)"
echo ""
echo "Install with:"
echo "  ./install-mac.sh"
