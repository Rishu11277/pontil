#!/bin/bash
# Builds Pontil on this Mac with Apple's Command Line Tools, without Xcode, and puts it in Applications.
set -euo pipefail
VERSION=1.0.0
WORK="$HOME/Library/Caches/Pontil Build"
say() { printf '\n\033[1m%s\033[0m\n' "$1"; }
stop() { printf '\n\033[1;31m%s\033[0m\n' "$1"; exit 1; }

[ "$(uname -m)" = arm64 ] || stop "Pontil needs a Mac with Apple silicon."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || stop "Pontil needs macOS 26 or later."

# Always the Command Line Tools, whatever else is selected on this Mac.
TOOLS=/Library/Developer/CommandLineTools
if [ ! -x "$TOOLS/usr/bin/swift" ]; then
  say "Apple's Command Line Tools are missing. Click Install in the window that opens. This script waits for it."
  xcode-select --install || true
  until [ -x "$TOOLS/usr/bin/swift" ]; do sleep 5; done
fi
export DEVELOPER_DIR="$TOOLS"
mkdir -p "$WORK"
SDK=$(xcrun --sdk macosx --show-sdk-version 2> "$WORK/xcrun.log" || echo 0)
if [ "$SDK" = 0 ]; then cat "$WORK/xcrun.log"; stop "Apple's Command Line Tools don't answer. Send the lines above to Claude."; fi
[ "${SDK%%.*}" -ge 26 ] || stop "The Command Line Tools here are for an older macOS (SDK $SDK). Update them in System Settings › General › Software Update, then run this again."

say "Getting the code"
if [ -d "$WORK/pontil/.git" ]; then
  git -C "$WORK/pontil" fetch -q --depth 1 origin "${PONTIL_BRANCH:-main}"
  git -C "$WORK/pontil" reset -q --hard FETCH_HEAD
else
  git clone -q --depth 1 --branch "${PONTIL_BRANCH:-main}" https://github.com/Rishu11277/pontil.git "$WORK/pontil"
fi
CODE="$WORK/pontil"

say "Building (one to three minutes)"
PACKAGE="$WORK/package"
rm -rf "$PACKAGE/Sources" "$PACKAGE/PontilCore"
mkdir -p "$PACKAGE/Sources"
cp -R "$CODE/App" "$PACKAGE/Sources/Pontil"
cp -R "$CODE/PontilCore" "$PACKAGE/PontilCore"
# In newer SDKs `@State` is a macro whose plugin only comes with Xcode. The type behind it works everywhere under another name.
find "$PACKAGE/Sources/Pontil" -name '*.swift' -exec /usr/bin/sed -i '' -E 's/@State([^A-Za-z])/@Kept\1/g' {} +
printf 'import SwiftUI\n\ntypealias Kept = SwiftUI.State\n' > "$PACKAGE/Sources/Pontil/Kept.swift"
# Pontil is tested against the macOS 26 SDK, so that one goes first when it is here.
for candidate in "$TOOLS"/SDKs/MacOSX26*.sdk; do if [ -d "$candidate" ]; then export SDKROOT="$candidate"; fi; done
echo "Swift $(swift --version 2>/dev/null | grep -oE 'version [0-9.]+' | head -1 | cut -d' ' -f2), SDK $(basename "${SDKROOT:-MacOSX$SDK.sdk}")"
cat > "$PACKAGE/Package.swift" <<'SWIFT'
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "PontilApp",
    platforms: [.macOS(.v26)],
    dependencies: [.package(path: "PontilCore")],
    targets: [
        .executableTarget(
            name: "Pontil", dependencies: [.product(name: "PontilCore", package: "PontilCore")], exclude: ["Resources"],
            swiftSettings: [
                .defaultIsolation(MainActor.self), .enableUpcomingFeature("InferIsolatedConformances"), .enableUpcomingFeature("NonisolatedNonsendingByDefault"),
            ])
    ],
    swiftLanguageModes: [.v6]
)
SWIFT
swift build --package-path "$PACKAGE" --configuration release --product Pontil > "$WORK/build.log" 2>&1 || true
BINARY="$(swift build --package-path "$PACKAGE" --configuration release --show-bin-path)/Pontil"
if grep -q "error:" "$WORK/build.log"; then grep "^/.*error:" "$WORK/build.log" | sort -u | head -20 || true; stop "The build failed. Send the lines above to Claude."; fi
[ -x "$BINARY" ] || { tail -20 "$WORK/build.log"; stop "The build failed. Send the lines above to Claude."; }

say "Making the app"
APP="$WORK/Pontil.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/Pontil"
strip -x "$APP/Contents/MacOS/Pontil"
find "$CODE/App/Resources" -maxdepth 1 -type f -exec cp {} "$APP/Contents/Resources/" \;
cp "$CODE/PontilCore/Sources/PontilCore/Resources/baseline.txt" "$APP/Contents/Resources/"

ICONS="$WORK/Pontil.iconset"
rm -rf "$ICONS"; mkdir -p "$ICONS"
for size in 16 32 128 256 512; do
  sips -z $size $size "$CODE/docs/images/icon.png" --out "$ICONS/icon_${size}x${size}.png" > /dev/null
  sips -z $((size * 2)) $((size * 2)) "$CODE/docs/images/icon.png" --out "$ICONS/icon_${size}x${size}@2x.png" > /dev/null
done
iconutil --convert icns --output "$APP/Contents/Resources/Pontil.icns" "$ICONS"

PLIST="$APP/Contents/Info.plist"
cp "$CODE/Support/Info.plist" "$PLIST"
add() { /usr/libexec/PlistBuddy -c "Add :$1 string $2" "$PLIST"; }
add CFBundleDevelopmentRegion en
add CFBundleExecutable Pontil
add CFBundleIconFile Pontil
add CFBundleIdentifier app.pontil.Pontil
add CFBundleInfoDictionaryVersion 6.0
add CFBundleName Pontil
add CFBundleDisplayName Pontil
add CFBundlePackageType APPL
add CFBundleShortVersionString "$VERSION"
add CFBundleVersion 1
add LSMinimumSystemVersion 26.0
add LSApplicationCategoryType public.app-category.productivity
add NSPrincipalClass NSApplication
add NSHumanReadableCopyright "© 2026 Rishik Goenka. All rights reserved."
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --options runtime --entitlements "$CODE/Support/Pontil.entitlements" --sign - "$APP"
codesign --verify --strict "$APP"

say "Packing the disk image"
STAGE="$WORK/stage"; DMG="$HOME/Desktop/Pontil-$VERSION.dmg"
rm -rf "$STAGE" "$DMG"; mkdir -p "$STAGE"
cp -R "$APP" "$STAGE/"; ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname Pontil -srcfolder "$STAGE" -format UDZO "$DMG"

if pgrep -xq Pontil; then osascript -e 'tell application "Pontil" to quit' || true; sleep 3; fi
rm -rf /Applications/Pontil.app
cp -R "$APP" /Applications/
open /Applications/Pontil.app
say "Done. Pontil is in Applications and open. The disk image is on your Desktop."
