#!/bin/zsh
# Builds Shot.app (and, with --dmg, a distributable disk image) using only the
# Swift toolchain that ships with Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME=Shot
BUILD=build
APP="$BUILD/$NAME.app"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Info.plist)

echo "▸ compiling (release)"
swift build -c release --arch arm64 >/dev/null
BIN=$(swift build -c release --arch arm64 --show-bin-path)/$NAME

echo "▸ bundling"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$NAME"
cp Info.plist "$APP/Contents/Info.plist"

if [[ ! -f "$BUILD/AppIcon.icns" ]]; then
  echo "▸ icon"
  swift scripts/makeicon.swift "$BUILD" >/dev/null
  iconutil -c icns "$BUILD/AppIcon.iconset" -o "$BUILD/AppIcon.icns"
fi
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature with a requirement based on the bundle id rather than the code hash,
# so macOS keeps the Screen Recording permission across rebuilds and updates.
echo "▸ signing (ad-hoc, stable identity)"
codesign --force --deep -s - -r='designated => identifier "com.rishabhpandya.shot"' "$APP"

echo "✓ $APP  ($(du -sh "$APP" | cut -f1))  v$VERSION"

if [[ "${1:-}" == "--dmg" ]]; then
  echo "▸ disk image"
  STAGE="$BUILD/dmg"
  DMG="$BUILD/$NAME-$VERSION.dmg"
  rm -rf "$STAGE" "$DMG"
  mkdir -p "$STAGE"
  cp -R "$APP" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "$NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG" >/dev/null
  rm -rf "$STAGE"
  echo "✓ $DMG  ($(du -sh "$DMG" | cut -f1))"
fi
