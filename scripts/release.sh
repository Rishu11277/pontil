#!/bin/bash
# Builds Pontil, packs the disk image and signs the update file. Both end up in build/release and on the Desktop.
# With "try" it then installs an older Pontil and lets it update itself, to test a release before anybody gets it.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
VERSION=$(grep -m1 MARKETING_VERSION Pontil.xcodeproj/project.pbxproj | sed 's/[^0-9.]//g')
OUT=build/release; DMG="$OUT/Pontil-$VERSION.dmg"; APP=/Applications/Pontil.app
built() { tail -3 build/build.log | grep -q SUCCEEDED; }

rm -rf "$OUT"; mkdir -p "$OUT"; rm -f build/released build/updated
echo "Testing the core..."
(cd PontilCore && swift test --skip SyncTests > ../build/core.log 2>&1) || { grep -aE "✘|error:" build/core.log | sort -u | head -8; echo "A test failed. Claude can read the full log."; date > build/finished; exit 1; }
xcrun swiftc -O scripts/sign.swift -o build/sign && build/sign key App/Resources/UpdateKey.txt || exit 1
bash scripts/build.sh; built || exit 1
codesign --verify --deep --strict "$APP" || exit 1

echo "Packing the disk image..."
[ -x build/venv/bin/dmgbuild ] || { python3 -m venv build/venv && build/venv/bin/pip install -q dmgbuild; } > build/dmg.log 2>&1
build/venv/bin/dmgbuild -s scripts/dmg/settings.py -D app="$APP" -D here=scripts/dmg Pontil "$DMG" >> build/dmg.log 2>&1
hdiutil verify "$DMG" >> build/dmg.log 2>&1 || { echo "The disk image couldn't be made. See build/dmg.log."; exit 1; }
mkdir -p build/disk && hdiutil attach -quiet -readonly -nobrowse -mountpoint build/disk "$DMG" || exit 1
codesign --verify --deep --strict build/disk/Pontil.app; SIGNED=$?
hdiutil detach -quiet build/disk
[ $SIGNED = 0 ] || { echo "The app in the disk image isn't signed properly."; exit 1; }
build/sign update "$DMG" "$VERSION" 26.0 "$OUT/update.json" || exit 1
mkdir -p "$HOME/Desktop/Pontil $VERSION"; cp "$DMG" "$OUT/update.json" "$HOME/Desktop/Pontil $VERSION/"
date > build/released
echo "Pontil $VERSION is ready to publish. It is in a folder on your Desktop."
[ "$1" = try ] || exit 0

echo "Now trying the update from an older version..."
version() { defaults read "$APP/Contents/Info" CFBundleShortVersionString 2> /dev/null; }
defaults write app.pontil.Pontil updateFolder "$PWD/$OUT"
defaults delete app.pontil.Pontil lastUpdateCheck > /dev/null 2>&1
bash scripts/build.sh MARKETING_VERSION=0.9.9; built || exit 1
echo "Pontil $(version) is open. Click Restart to Update in its sidebar when it shows up."
for _ in $(seq 1 300); do [ "$(version)" = "$VERSION" ] && break; sleep 1; done
sleep 4
{ echo "version $(version)"; codesign --verify --deep --strict "$APP" && echo "signature fine"; echo "running: $(pgrep -xl Pontil)"; } 2>&1 | tee build/updated
defaults delete app.pontil.Pontil updateFolder
