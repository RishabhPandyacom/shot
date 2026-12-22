#!/usr/bin/env bash
# Installs the latest Shot release into /Applications.
#   curl -fsSL https://raw.githubusercontent.com/RishabhPandyacom/shot/main/scripts/install.sh | bash
set -euo pipefail

APP="Shot"
REPO="RishabhPandyacom/shot"

[[ "$(uname -s)" == "Darwin" ]] || { echo "$APP is for macOS."; exit 1; }
[[ "$(uname -m)" == "arm64" ]] || { echo "$APP needs an Apple Silicon Mac."; exit 1; }

TMP="$(mktemp -d)"
MNT=""
cleanup() { [[ -n "$MNT" ]] && hdiutil detach "$MNT" -quiet 2>/dev/null || true; rm -rf "$TMP"; }
trap cleanup EXIT

URL="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | grep -o '"browser_download_url": *"[^"]*\.dmg"' | head -1 | cut -d'"' -f4)"
[[ -n "$URL" ]] || { echo "No release found for $REPO."; exit 1; }

echo "Downloading $URL"
curl -fL --progress-bar "$URL" -o "$TMP/$APP.dmg"

MNT="$TMP/mount"; mkdir "$MNT"
hdiutil attach "$TMP/$APP.dmg" -mountpoint "$MNT" -nobrowse -quiet

if [[ -d "/Applications/$APP.app" ]]; then
  osascript -e "tell application \"$APP\" to quit" >/dev/null 2>&1 || true
  sleep 1
  rm -rf "/Applications/$APP.app"
fi
cp -R "$MNT/$APP.app" /Applications/
# The app is ad-hoc signed, not notarized: clear the download flag so it opens without the Gatekeeper prompt.
xattr -dr com.apple.quarantine "/Applications/$APP.app"

echo "Installed $APP to /Applications."
open "/Applications/$APP.app"
