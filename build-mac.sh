#!/bin/bash
# build-mac.sh — builds the complete Type4u bundle:
#   1. Type4uIM.xcodeproj → Type4uIM.app (input method)
#   2. Rust/Tauri settings app
#   3. Injects Type4uIM.app into the Tauri bundle
#
# Usage: ./build-mac.sh [debug|release]

set -e

CONFIG="${1:-release}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"
SRC_TAURI="$PROJECT_ROOT/src-tauri"
MAC_DIR="$PROJECT_ROOT/mac/Type4uIM"
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/Type4uIM-$(whoami)"
IMK_BUILD="$DERIVED_DATA/Build/Products/$CONFIG/Type4uIM.app"
IMK_STAGING="$SRC_TAURI/Type4uIM.app"  # Tauri needs it here
FINAL_BUNDLE="$PROJECT_ROOT/dist/Type4u.app"
TAURI_CLI="$PROJECT_ROOT/node_modules/.bin/tauri"

echo "=== [1/4] Building Type4uIM (Swift + IMKSwift) ==="
mkdir -p "$DERIVED_DATA"
cd "$MAC_DIR"
xcodebuild -project Type4uIM.xcodeproj \
  -scheme Type4uIM \
  -configuration "$CONFIG" \
  -derivedDataPath "$DERIVED_DATA" \
  build 2>&1 | tail -3

if [ ! -d "$IMK_BUILD" ]; then
  echo "ERROR: Type4uIM.app not found at $IMK_BUILD"
  exit 1
fi
echo "Type4uIM.app built: $IMK_BUILD"

echo "=== [2/4] Staging Type4uIM.app for Tauri ==="
rm -rf "$IMK_STAGING"
cp -a "$IMK_BUILD" "$IMK_STAGING"

echo "=== [3/4] Building Tauri app ==="
cd "$SRC_TAURI"
export PATH="/opt/homebrew/bin:$HOME/.cargo/bin:$PATH"
"$TAURI_CLI" build 2>&1 | tail -5

echo "=== [4/4] Injecting Type4uIM.app into bundle ==="
BUNDLE_DIR="$(find "$HOME/Library/Developer/Xcode/DerivedData" -name "Type4u.app" -type d 2>/dev/null | grep -v "Type4uIM" | head -1)"

if [ -z "$BUNDLE_DIR" ]; then
  # Fallback: find in cargo build cache
  BUNDLE_DIR="$(find /var/folders -name "Type4u.app" -type d 2>/dev/null | grep "bundle/macos" | head -1)"
fi

if [ -z "$BUNDLE_DIR" ]; then
  echo "ERROR: Could not find Tauri bundle"
  exit 1
fi

rm -rf "$FINAL_BUNDLE"
cp -a "$BUNDLE_DIR" "$FINAL_BUNDLE"
rm -rf "$FINAL_BUNDLE/Contents/Resources/Type4uIM.app"
cp -a "$IMK_BUILD" "$FINAL_BUNDLE/Contents/Resources/Type4uIM.app"

echo ""
echo "=== Build complete ==="
echo "  Final bundle : $FINAL_BUNDLE"
echo "  Size        : $(du -sh "$FINAL_BUNDLE" | cut -f1)"
echo ""
echo "To install the input method:"
echo "  cp -R \"$FINAL_BUNDLE/Contents/Resources/Type4uIM.app\" ~/Library/Input\\ Methods/"
echo "  killall SystemUIServer  # or log out/in"
echo ""
echo "To run the settings UI:"
echo "  open \"$FINAL_BUNDLE\""
