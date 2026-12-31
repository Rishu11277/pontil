#!/bin/bash
# Tries a release before anybody gets it: installs an older Pontil, and lets it update itself from build/release.
cd "$(dirname "$0")/.." || exit 1
[ -f build/release/update.json ] || { echo "Run scripts/release.sh first."; exit 1; }
osascript -e 'tell application id "app.pontil.Pontil" to quit' > /dev/null 2>&1
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -xq Pontil || break; sleep 1; done
defaults write app.pontil.Pontil updateFolder "$PWD/build/release"
defaults delete app.pontil.Pontil lastUpdateCheck > /dev/null 2>&1
bash scripts/xcode.sh MARKETING_VERSION=0.9.9
tail -3 build/build.log | grep -q SUCCEEDED || exit 1
version() { defaults read /Applications/Pontil.app/Contents/Info CFBundleShortVersionString; }
echo "Pontil $(version) is open. It should offer Restart to Update by itself."
for _ in $(seq 1 120); do
  if [ "$(version 2> /dev/null)" != "0.9.9" ]; then
    sleep 3
    { echo "updated to $(version)"; codesign --verify --deep --strict /Applications/Pontil.app && echo "signature ok"; xattr -r /Applications/Pontil.app | grep -c quarantine; pgrep -xl Pontil; } | tee build/update.log
    break
  fi
  sleep 2
done
defaults delete app.pontil.Pontil updateFolder
