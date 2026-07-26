#!/bin/bash
# build-mac.sh — builds the complete Type4u bundle:
#   1. Type4uIM.xcodeproj → Type4uIM.app (input method)
#   2. Rust/Tauri settings app (frontend built via beforeBuildCommand)
#   3. Injects Type4uIM.app into the Tauri bundle
#
# Usage: ./build-mac.sh [debug|release]

set -eo pipefail

CONFIG="${1:-release}"
case "$CONFIG" in
  debug|Debug)
    XCODE_CONFIG="Debug"
    TAURI_FLAGS="--debug"
    TAURI_PROFILE="debug"
    ;;
  release|Release)
    XCODE_CONFIG="Release"
    TAURI_FLAGS=""
    TAURI_PROFILE="release"
    ;;
  *)
    echo "Usage: ./build-mac.sh [debug|release]" >&2
    exit 1
    ;;
esac

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PROJECT_ROOT="$SCRIPT_DIR"
SRC_TAURI="$PROJECT_ROOT/src-tauri"
MAC_DIR="$PROJECT_ROOT/mac/Type4uIM"
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/Type4uIM-$(whoami)"
IMK_BUILD="$DERIVED_DATA/Build/Products/$XCODE_CONFIG/Type4uIM.app"
FINAL_BUNDLE="$PROJECT_ROOT/out/Type4u.app"
TAURI_CLI="$PROJECT_ROOT/node_modules/.bin/tauri"

echo "=== [1/3] Building Type4uIM (Swift + IMKSwift) ==="
mkdir -p "$DERIVED_DATA"
cd "$MAC_DIR"
xcodebuild -project Type4uIM.xcodeproj \
  -scheme Type4uIM \
  -configuration "$XCODE_CONFIG" \
  -derivedDataPath "$DERIVED_DATA" \
  build 2>&1 | tail -3

if [ ! -d "$IMK_BUILD" ]; then
  echo "ERROR: Type4uIM.app not found at $IMK_BUILD" >&2
  exit 1
fi
echo "Type4uIM.app built: $IMK_BUILD"

echo "=== [2/3] Building Tauri app ==="
cd "$SRC_TAURI"
export PATH="/opt/homebrew/bin:$HOME/.cargo/bin:$PATH"
"$TAURI_CLI" build $TAURI_FLAGS 2>&1 | tail -5

# Tauri writes the bundle under the cargo target dir.
BUNDLE_DIR="$SRC_TAURI/target/$TAURI_PROFILE/bundle/macos/Type4u.app"
if [ ! -d "$BUNDLE_DIR" ]; then
  # Fallback: workspace-level target dir (e.g. CARGO_TARGET_DIR).
  BUNDLE_DIR="$PROJECT_ROOT/target/$TAURI_PROFILE/bundle/macos/Type4u.app"
fi
if [ ! -d "$BUNDLE_DIR" ]; then
  echo "ERROR: Could not find Tauri bundle at src-tauri/target/$TAURI_PROFILE/bundle/macos/Type4u.app" >&2
  exit 1
fi

echo "=== [3/3] Injecting Type4uIM.app into bundle ==="
mkdir -p "$(dirname "$FINAL_BUNDLE")"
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
