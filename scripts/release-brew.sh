#!/usr/bin/env bash
# Build the DMG, publish it as a GitHub Release in the public Homebrew tap repo, and update the cask.
# Usage: scripts/release-brew.sh
# Env: BAMBOO_TAP_REPO (default: hnhonnguyen/homebrew-bamboo)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

TAP_REPO="${BAMBOO_TAP_REPO:-hnhonnguyen/homebrew-bamboo}"
TAP_OWNER="${TAP_REPO%%/*}"
TAP_REPO_NAME="${TAP_REPO##*/}"
TAP_SHORT="${TAP_REPO_NAME#homebrew-}"
TAP_REF="${TAP_OWNER}/${TAP_SHORT}"
CASK_NAME="bamboo-live-translation"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' app/Info.plist)"
ASSET="Bamboo-Live-Translation-${VERSION}-arm64.dmg"
DMG="$ROOT/build/$ASSET"

echo "==> Building Bamboo Live Translation $VERSION"
./scripts/build-app.sh release
./scripts/build-dmg.sh
cp "$ROOT/build/Bamboo Live Translation.dmg" "$DMG"
SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
echo "    asset: $ASSET"
echo "    sha256: $SHA"

echo "==> Preparing tap $TAP_REPO"
if ! gh repo view "$TAP_REPO" >/dev/null 2>&1; then
  gh repo create "$TAP_REPO" --public --description "Homebrew tap for Bamboo Live Translation" >/dev/null
  echo "    created public repo $TAP_REPO"
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
gh repo clone "$TAP_REPO" "$TMP/tap" >/dev/null 2>&1 || {
  mkdir -p "$TMP/tap"
  git -C "$TMP/tap" init -b main >/dev/null
  git -C "$TMP/tap" remote add origin "git@github.com:${TAP_REPO}.git"
}
TAP_DIR="$TMP/tap"
if [ ! -d "$TAP_DIR/.git" ]; then
  git -C "$TAP_DIR" init -b main >/dev/null
  git -C "$TAP_DIR" remote add origin "git@github.com:${TAP_REPO}.git"
fi
mkdir -p "$TAP_DIR/Casks"
cat > "$TAP_DIR/Casks/${CASK_NAME}.rb" <<EOF
cask "${CASK_NAME}" do
  version "${VERSION}"
  sha256 "${SHA}"

  url "https://github.com/${TAP_REPO}/releases/download/v#{version}/Bamboo-Live-Translation-#{version}-arm64.dmg"
  name "Bamboo Live Translation"
  desc "On-device live speech translation (TinyASR + Hy-MT2 + TTS)"
  homepage "https://github.com/hnhonnguyen/bamboo-live-translation"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on macos: :sonoma

  app "Bamboo Live Translation.app"
  binary "#{appdir}/Bamboo Live Translation.app/Contents/MacOS/bamboo-mcp"

  caveats <<~EOS
    Bamboo Live Translation is ad-hoc signed (not notarized by Apple).
    If macOS blocks the first launch:
      1. Try opening the app once.
      2. Open System Settings -> Privacy & Security and click "Open Anyway".
    Or clear the quarantine flag from Terminal:
      xattr -dr com.apple.quarantine "/Applications/Bamboo Live Translation.app"
  EOS

  zap trash: [
    "~/Library/Application Support/com.bamboo.livetranslation",
    "~/Library/Caches/com.bamboo.livetranslation",
    "~/Library/Preferences/com.bamboo.livetranslation.plist",
  ]
end
EOF

# Push the cask first so a brand-new empty tap repo has a main branch before creating a release.
echo "==> Pushing cask"
git -C "$TAP_DIR" add "Casks/${CASK_NAME}.rb"
if ! git -C "$TAP_DIR" diff --cached --quiet; then
  git -C "$TAP_DIR" commit -m "Update ${CASK_NAME} to ${VERSION}" >/dev/null
  git -C "$TAP_DIR" pull --rebase origin main >/dev/null 2>&1 || true
  git -C "$TAP_DIR" push -u origin main
else
  echo "    cask already up to date"
fi

# Publish the DMG asset in the public tap repo release (source repo can stay private).
echo "==> Publishing release v${VERSION}"
NOTES="$(printf 'Bamboo Live Translation v%s\n\nInstall (includes `bamboo-mcp` MCP stdio server):\n\n```bash\nbrew tap %s\nbrew trust %s\nbrew install --cask %s\n```\n\nFirst launch (ad-hoc signed, not notarized):\n\nIf macOS blocks the app, open System Settings -> Privacy & Security -> Open Anyway.\nOr remove the quarantine flag:\n\n```bash\nxattr -dr com.apple.quarantine "/Applications/Bamboo Live Translation.app"\n```' "$VERSION" "$TAP_REF" "$TAP_REF" "$CASK_NAME")"
if gh release view "v${VERSION}" -R "$TAP_REPO" >/dev/null 2>&1; then
  gh release upload "v${VERSION}" "$DMG" -R "$TAP_REPO" --clobber
  gh release edit "v${VERSION}" -R "$TAP_REPO" --notes "$NOTES" >/dev/null
else
  gh release create "v${VERSION}" "$DMG" -R "$TAP_REPO" --title "Bamboo Live Translation v${VERSION}" --notes "$NOTES"
fi

echo
echo "Homebrew release ready:"
echo "  brew tap ${TAP_REF}"
echo "  brew trust ${TAP_REF}"
echo "  brew install --cask ${CASK_NAME}"
echo "Release: https://github.com/${TAP_REPO}/releases/tag/v${VERSION}"
