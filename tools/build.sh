#!/bin/bash
# Builds "Aleph Keys.app" into build/; --install copies it to ~/Applications, --dmg makes dist/AlephKeys-<version>.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."
NAME="Aleph Keys"
APP="build/$NAME.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# universal: Apple silicon (macOS 11+) and Intel (macOS 10.15+). The Command Line Tools ship the
# Swift back-deploy shims for arm64 only, so the Intel build links none (the app needs none of them).
swiftc -O -swift-version 5 -target arm64-apple-macos11.0 Sources/*.swift -o build/aleph-arm64 \
  -framework AppKit -framework Carbon -framework ServiceManagement
swiftc -O -swift-version 5 -target x86_64-apple-macos10.15 -runtime-compatibility-version none Sources/*.swift \
  -o build/aleph-x86_64 -framework AppKit -framework Carbon -framework ServiceManagement
lipo -create build/aleph-arm64 build/aleph-x86_64 -output "$APP/Contents/MacOS/$NAME"
rm -f build/aleph-arm64 build/aleph-x86_64
cp tools/Info.plist "$APP/Contents/Info.plist"
cp tools/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp Resources/*.txt "$APP/Contents/Resources/"
cp Resources/brand/*.pdf "$APP/Contents/Resources/"
# a stable local identity keeps macOS permissions across rebuilds (same bundle id since Rozkladka); ad-hoc if it is missing
ID="Rozkladka Local Signing"
if security find-certificate -c "$ID" >/dev/null 2>&1; then
  codesign --force --sign "$ID" --identifier agency.peretz.rozkladka "$APP"
else
  codesign --force --sign - "$APP" >/dev/null
fi
echo "built $APP"
if [ "${1:-}" = "--install" ]; then
  pkill -x "$NAME" 2>/dev/null || true
  rm -rf ~/Applications/"$NAME.app"
  mkdir -p ~/Applications
  cp -R "$APP" ~/Applications/
  echo "installed ~/Applications/$NAME.app"
fi

if [ "${1:-}" = "--dmg" ]; then
  V=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" tools/Info.plist)
  S=build/dmg; rm -rf "$S"; mkdir -p "$S" dist
  cp -R "$APP" "$S/"
  ln -s /Applications "$S/Applications"
  cp tools/INSTALL_EN.txt "$S/How to install.txt"
  cp tools/INSTALL_UA.txt "$S/Як встановити.txt"
  cp tools/INSTALL_RU.txt "$S/Как установить.txt"
  rm -f "dist/AlephKeys-$V.dmg"
  hdiutil create -volname "$NAME" -srcfolder "$S" -format UDZO -o "dist/AlephKeys-$V.dmg" >/dev/null
  # the DMG stays unsigned: a disk image signed by a local identity is rejected by Gatekeeper before it even opens,
  # an unsigned one mounts and only the app asks once. Sign it only with a Developer ID and notarization.
  rm -rf "$S"
  echo "dmg dist/AlephKeys-$V.dmg"
fi
