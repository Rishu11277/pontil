#!/bin/bash
# Runs the tests that need no windows, then loads popular Chrome extensions into WebKit and notes which ones start.
# The results stay in build/core.log and build/extensions.log.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
rm -f build/checked; mkdir -p build/Look.app/Contents/MacOS
echo "1 of 2: testing Pontil's core (about two minutes)..."
(cd PontilCore && swift test --skip SyncTests > ../build/core.log 2>&1)
grep -E "Test run with|error:" build/core.log | tail -3
echo "2 of 2: trying 40 popular Chrome extensions (about ten minutes, in the background)..."
swiftc -O -swift-version 5 -enable-bare-slash-regex -target arm64-apple-macos26.0 PontilCore/Sources/PontilCore/Extension*.swift compare/extensions/main.swift -o build/Look.app/Contents/MacOS/Look > build/extensions.log 2>&1
cat > build/Look.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>CFBundleIdentifier</key><string>app.pontil.look</string><key>CFBundleExecutable</key><string>Look</string><key>CFBundlePackageType</key><string>APPL</string><key>LSUIElement</key><true/></dict></plist>
PLIST
codesign --force --sign - build/Look.app >> build/extensions.log 2>&1
build/Look.app/Contents/MacOS/Look App/Resources/Compat.js compare/extensions/ids.txt >> build/extensions.log 2>&1
grep "RESULT" build/extensions.log
date > build/checked
echo "Done. Claude can read the results."
