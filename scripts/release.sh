#!/bin/bash
# Builds Pontil, packs the disk image, and signs the update file. Both end up in build/release and on the Desktop.
cd "$(dirname "$0")/.." || exit 1
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
VERSION=$(grep -m1 MARKETING_VERSION Pontil.xcodeproj/project.pbxproj | sed 's/[^0-9.]//g')
OUT=build/release; DMG="$OUT/Pontil-$VERSION.dmg"; APP=/Applications/Pontil.app
rm -rf "$OUT" build/stage; mkdir -p "$OUT"
xcrun swiftc -O scripts/sign.swift -o build/sign || exit 1
build/sign key App/Resources/UpdateKey.txt || exit 1
bash scripts/xcode.sh
tail -3 build/build.log | grep -q SUCCEEDED || exit 1
codesign --verify --deep --strict "$APP" || exit 1
echo "Packing the disk image..."
{ python3 -m venv build/venv && build/venv/bin/pip install -q dmgbuild && build/venv/bin/dmgbuild -s scripts/dmg.py -D app="$APP" -D scripts=scripts Pontil "$DMG"; } > build/dmg.log 2>&1
if [ ! -f "$DMG" ]; then
  mkdir -p build/stage; ditto "$APP" build/stage/Pontil.app; ln -s /Applications build/stage/Applications
  hdiutil create -quiet -volname Pontil -srcfolder build/stage -format UDZO "$DMG"
  rm -rf build/stage
fi
hdiutil verify "$DMG" >> build/dmg.log 2>&1 || exit 1
build/sign update "$DMG" "$VERSION" 26.0 "$OUT/update.json" || exit 1
mkdir -p "$HOME/Desktop/Pontil $VERSION"
cp "$DMG" "$OUT/update.json" "$HOME/Desktop/Pontil $VERSION/"
ls -la "$OUT"
date > build/released
echo "Done. Claude takes it from here."
