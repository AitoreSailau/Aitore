#!/bin/bash
# Builds a universal (Apple Silicon + Intel) Aitore.app into ./build
#
# Optional environment:
#   SIGN_IDENTITY  codesign identity (name or SHA-1 of a certificate). Default: ad-hoc ("-").
#                  The self-updater only works for builds signed with a stable identity.
#   KEYCHAIN       keychain that holds SIGN_IDENTITY (default: the usual search list)
#   VERSION        e.g. 1.2 - written into the app's Info.plist (CI sets it from the git tag)
#   BUILD_NUMBER   CFBundleVersion (default: VERSION)
set -euo pipefail
cd "$(dirname "$0")"

APP="build/Aitore.app"
SIGN="${SIGN_IDENTITY:--}"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp AppIcon.icns "$APP/Contents/Resources/"      # drawn by tools/icon.swift
cp -R lproj/ "$APP/Contents/Resources/"
cp -R fonts "$APP/Contents/Resources/Fonts"      # drawn by tools/make-pixel-font.py; macOS finds them through ATSApplicationFontsPath

swiftc -O -swift-version 5 -target arm64-apple-macos12.0  main.swift Language.swift Updater.swift Notices.swift Player.swift Island.swift Lyrics.swift Voice.swift Settings.swift Themes.swift Dress.swift Aura.swift Beat.swift SongMap.swift Flow.swift Letters.swift Lines.swift Resize.swift LockScreen.swift Support.swift Startup.swift Counter.swift Welcome.swift Glow.swift -o build/aitore_arm
swiftc -O -swift-version 5 -target x86_64-apple-macos12.0 main.swift Language.swift Updater.swift Notices.swift Player.swift Island.swift Lyrics.swift Voice.swift Settings.swift Themes.swift Dress.swift Aura.swift Beat.swift SongMap.swift Flow.swift Letters.swift Lines.swift Resize.swift LockScreen.swift Support.swift Startup.swift Counter.swift Welcome.swift Glow.swift -o build/aitore_x86
lipo -create build/aitore_arm build/aitore_x86 -output "$APP/Contents/MacOS/Aitore"
rm build/aitore_arm build/aitore_x86

cp Info.plist "$APP/Contents/Info.plist"
if [ -n "${VERSION:-}" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${BUILD_NUMBER:-$VERSION}" "$APP/Contents/Info.plist"
fi

codesign --force --sign "$SIGN" ${KEYCHAIN:+--keychain "$KEYCHAIN"} "$APP"
codesign --verify --strict "$APP"

echo "Built: $(pwd)/$APP"
if [ "$SIGN" = "-" ]; then
  echo "Signed ad-hoc: auto-update is disabled for this build"
else
  codesign -d -r- "$APP" 2>&1 | grep '^designated' || true
fi
