#!/bin/bash
# Builds Pontil with Xcode, puts it in Applications and opens it. The log stays in build/build.log.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
APP=build/xcode/Build/Products/Release/Pontil.app
LIST=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
mkdir -p build
echo "Building Pontil (about two minutes the first time, seconds after that)..."
if xcodebuild build -project Pontil.xcodeproj -scheme Pontil -configuration Release -destination 'generic/platform=macOS' ARCHS=arm64 -derivedDataPath build/xcode "$@" > build/build.log 2>&1; then
  osascript -e 'tell application id "app.pontil.Pontil" to quit' > /dev/null 2>&1
  for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq Pontil || break; sleep 1; done
  rm -rf /Applications/Pontil.app
  ditto "$APP" /Applications/Pontil.app
  # macOS lists every app it finds, so the copy in the build folder would show up as a second Pontil.
  "$LIST" -u "$PWD/$APP" > /dev/null 2>&1
  rm -rf "$APP"
  open /Applications/Pontil.app
  echo "Done. Pontil is open."
else
  grep "error:" build/build.log | sort -u | head -5
  echo "It didn't build yet. Claude can read the full log, so there is nothing to copy."
  date > build/finished
  exit 1
fi
date > build/finished
