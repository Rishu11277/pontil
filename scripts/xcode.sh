#!/bin/bash
# Builds Pontil with Xcode, puts it in Applications and opens it. The log stays in build/build.log.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
mkdir -p build
echo "Building Pontil (about two minutes the first time, seconds after that)..."
if xcodebuild build -project Pontil.xcodeproj -scheme Pontil -configuration Release -destination 'generic/platform=macOS' ARCHS=arm64 -derivedDataPath build/xcode > build/build.log 2>&1; then
  osascript -e 'tell application "Pontil" to quit' > /dev/null 2>&1
  sleep 2
  rm -rf /Applications/Pontil.app
  cp -R build/xcode/Build/Products/Release/Pontil.app /Applications/
  open /Applications/Pontil.app
  echo "Done. Pontil is open."
else
  grep "error:" build/build.log | sort -u | head -5
  echo "It didn't build yet. Claude can read the full log, so there is nothing to copy."
fi
date > build/finished
