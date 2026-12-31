#!/bin/bash
# Builds Pontil with Xcode and packs the disk image for a release into build/release.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
VERSION=$(grep -m1 MARKETING_VERSION Pontil.xcodeproj/project.pbxproj | sed 's/[^0-9.]//g')
OUT=build/release; DMG="$OUT/Pontil-$VERSION.dmg"
rm -rf "$OUT"; mkdir -p "$OUT"
bash scripts/xcode.sh
tail -3 build/build.log | grep -q SUCCEEDED || exit 1
APP=build/xcode/Build/Products/Release/Pontil.app
codesign --verify --deep --strict "$APP" || exit 1
echo "Packing the disk image..."
{ python3 -m venv build/venv && build/venv/bin/pip install -q dmgbuild && build/venv/bin/dmgbuild -s scripts/dmg.py -D app="$APP" -D scripts=scripts Pontil "$DMG"; } > build/dmg.log 2>&1
if [ ! -f "$DMG" ]; then
  mkdir -p build/stage; rm -rf build/stage/*; cp -R "$APP" build/stage/; ln -s /Applications build/stage/Applications
  hdiutil create -quiet -volname Pontil -srcfolder build/stage -format UDZO "$DMG"
fi
hdiutil verify "$DMG" >> build/dmg.log 2>&1 && (cd "$OUT" && shasum -a 256 "Pontil-$VERSION.dmg" > "Pontil-$VERSION.dmg.sha256")
cp "$DMG" "$HOME/Desktop/"
ls -la "$OUT"
echo "Done. Claude takes it from here."
