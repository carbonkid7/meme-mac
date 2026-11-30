#!/bin/bash
# Builds build/Meme Mac.app. Usage: ./build.sh [--install]  (--install copies it to ~/Applications)
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Meme Mac.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift \
  -o "$APP/Contents/MacOS/MemeMac" -framework IOKit -framework AppKit -framework AVFoundation -framework SwiftUI -framework Carbon -framework ServiceManagement
cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
if [[ "${1:-}" == "--install" ]]; then
  mkdir -p ~/Applications && rm -rf ~/Applications/"Meme Mac.app" && cp -R "$APP" ~/Applications/
  echo "Installed to ~/Applications/Meme Mac.app"
fi
