#!/bin/zsh
# Builds Dusk.app, signs it with your Apple Development identity (so the
# Accessibility grant survives rebuilds) and installs it to ~/Applications.
set -e
cd "${0:A:h}"
APP=build/Dusk.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -parse-as-library -target arm64-apple-macos14.0 \
  Sources/*.swift -o "$APP/Contents/MacOS/Dusk"
cp Info.plist "$APP/Contents/"
[[ -f AppIcon.icns ]] && cp AppIcon.icns "$APP/Contents/Resources/"
IDENTITY=$(security find-identity -v -p codesigning | grep -m1 "Apple Development" | awk '{print $2}')
codesign --force --sign "${IDENTITY:--}" "$APP"
mkdir -p ~/Applications
pkill -x Dusk 2>/dev/null && sleep 0.5 || true
rm -rf ~/Applications/Dusk.app
cp -R "$APP" ~/Applications/
echo "Installed ~/Applications/Dusk.app"
