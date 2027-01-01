#!/usr/bin/env bash
# Build "Bamboo Live Translation.app" (SwiftUI app + Rust core static library).
# Usage: scripts/build-app.sh [debug|release]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

MODE="${1:-release}"
if [ "$MODE" = "debug" ]; then
  CARGO_FLAGS=""
  SWIFT_OPT="-Onone -g"
else
  CARGO_FLAGS="--release"
  SWIFT_OPT="-O -whole-module-optimization"
fi

echo "==> [1/4] Rust core (bamboo-ffi + bamboo-mcp, $MODE)"
export MACOSX_DEPLOYMENT_TARGET=14.0
cargo build $CARGO_FLAGS -p bamboo-ffi -p bamboo-mcp

TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/target}/$MODE"
APP="$ROOT/build/Bamboo Live Translation.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

echo "==> [2/4] SwiftUI app (swiftc)"
SDK="$(xcrun --show-sdk-path)"
# shellcheck disable=SC2086
swiftc \
  -swift-version 5 \
  $SWIFT_OPT \
  -target arm64-apple-macos14.2 \
  -sdk "$SDK" \
  -import-objc-header "$ROOT/app/Bamboo/Bamboo-Bridging-Header.h" \
  -I "$ROOT/crates/bamboo-ffi/include" \
  "$ROOT"/app/Bamboo/*.swift \
  "$TARGET_DIR/libbamboo_ffi.a" \
  -lc++ \
  -framework Foundation -framework CoreFoundation -framework CoreML -framework Metal -framework MetalKit -framework Accelerate \
  -framework SwiftUI -framework AppKit -framework AVFoundation -framework Combine -framework UniformTypeIdentifiers \
  -Xlinker -rpath -Xlinker "@executable_path/../Frameworks" \
  -o "$APP/Contents/MacOS/Bamboo"
# MCP stdio server bundled inside the app; the Homebrew cask exposes it as `bamboo-mcp`.
cp "$TARGET_DIR/bamboo-mcp" "$APP/Contents/MacOS/bamboo-mcp"
chmod +x "$APP/Contents/MacOS/bamboo-mcp"

echo "==> [3/4] Bundle resources"
cp "$ROOT/app/Info.plist" "$APP/Contents/Info.plist"
cp "$ROOT/app/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/app/Resources/logo.png" "$APP/Contents/Resources/logo.png"
# Speaker diarization CoreML model (WeSpeaker V2, CC-BY-4.0) + attribution notice.
cp -R "$ROOT/app/Resources/models" "$APP/Contents/Resources/"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "==> [4/4] Code sign (ad-hoc)"
codesign --force --deep --sign - --entitlements "$ROOT/app/Bamboo.entitlements" "$APP" >/dev/null 2>&1 || \
  codesign --force --deep --sign - "$APP"

echo "Built: $APP"
du -sh "$APP"
