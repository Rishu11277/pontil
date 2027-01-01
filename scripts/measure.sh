#!/bin/bash
# Compares the last released Pontil, the one in this folder, Safari and Chrome: how fast they open, how fast pages load
# and how much memory five sites take. It takes about eight minutes. Please leave the Mac alone while windows open and
# close. The older results are used again unless this is called with "all". With "opening" it only looks at how fast the
# new one opens, which takes less than a minute.
cd "$(dirname "$0")/.." || exit 1
mkdir -p build/measure; rm -f build/measured
TEMP=/private/tmp/pontil-measure
DMG=$(ls -t build/release/Pontil-*.dmg 2> /dev/null | head -1)
if [ "$1" = all ]; then rm -f build/measure/*; fi
if [ ! -f build/measure/Safari.json ]; then
  while pgrep -xq Safari; do read -r -p "Please quit Safari, then press Return. " || exit 1; done
  # macOS asks once whether Terminal may control Safari. Asking now means nobody has to wait for it later.
  osascript -e 'tell application "Safari" to count windows' > /dev/null 2>&1
  osascript -e 'tell application "Safari" to quit' > /dev/null 2>&1
fi
echo "1 of 3: building the new Pontil..."
bash scripts/build.sh
if ! grep -q "BUILD SUCCEEDED" build/build.log; then date > build/measured; exit 1; fi
sleep 5
if [ ! -f build/measure/before.json ] && [ -n "$DMG" ]; then
  echo "2 of 3: measuring $(basename "$DMG" .dmg), Chrome and Safari (about five minutes)..."
  rm -rf $TEMP; mkdir -p $TEMP/disk $TEMP/old
  hdiutil attach "$DMG" -nobrowse -readonly -mountpoint $TEMP/disk > /dev/null && ditto $TEMP/disk/Pontil.app $TEMP/old/Pontil.app
  hdiutil detach $TEMP/disk > /dev/null
  python3 scripts/measure.py before $TEMP/old/Pontil.app 2>&1 | tee build/measure/before.log
  # Otherwise macOS would show a second Pontil.
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u $TEMP/old/Pontil.app > /dev/null 2>&1
  rm -rf $TEMP/old
fi
echo "3 of 3: measuring the new Pontil (about two minutes)..."
python3 scripts/measure.py after /Applications/Pontil.app $([ "$1" = opening ] && echo opening) 2>&1 | tee build/measure/after.log
python3 scripts/measure.py table
open /Applications/Pontil.app
date > build/measured
