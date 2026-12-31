#!/usr/bin/env bash
# Package build/Bamboo Live Translation.app into a compressed DMG.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/build/Bamboo Live Translation.app"
STAGE="$ROOT/build/dmg-stage"
DMG="$ROOT/build/Bamboo Live Translation.dmg"

if [ ! -d "$APP" ]; then
  echo "Chưa có $APP — chạy scripts/build-app.sh trước." >&2
  exit 1
fi

rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Bamboo Live Translation" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
rm -rf "$STAGE"
echo "DMG: $DMG"
