#!/bin/bash
# Builds Pontil on this Mac and puts it in Applications. It uses Xcode when it is here, and Apple's Command Line Tools when it isn't.
set -euo pipefail
VERSION=1.0.0
WORK="$HOME/Library/Caches/Pontil Build"
mkdir -p "$WORK"
say() { printf '\n\033[1m%s\033[0m\n' "$1"; }
stop() { printf '\n\033[1;31m%s\033[0m\n' "$1"; exit 1; }

[ "$(uname -m)" = arm64 ] || stop "Pontil needs a Mac with Apple silicon."
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || stop "Pontil needs macOS 26 or later."

# Xcode doesn't have to be the selected one. It only has to have been opened once, so that its license is accepted.
XCODE=""
if [ "${PONTIL_TOOLS:-}" != small ]; then
  while IFS= read -r candidate; do
    [ -x "$candidate/Contents/Developer/usr/bin/xcodebuild" ] || continue
    export DEVELOPER_DIR="$candidate/Contents/Developer"
    found=$(xcodebuild -version 2> /dev/null | sed -n 's/^Xcode \([0-9]*\).*/\1/p' || true)
    if [ "${found:-0}" -ge 26 ] && xcodebuild -license check > /dev/null 2>&1 && xcodebuild -checkFirstLaunchStatus > /dev/null 2>&1; then XCODE="$candidate"; break; fi
    [ "${found:-0}" -ge 26 ] && echo "$(basename "$candidate") hasn't finished setting up. Open it once to use it here. Carrying on without it."
    unset DEVELOPER_DIR
  done < <(
    case "$(xcode-select -p 2> /dev/null || true)" in *.app/Contents/Developer) dirname "$(dirname "$(xcode-select -p)")" ;; esac
    ls -d /Applications/Xcode*.app "$HOME"/Applications/Xcode*.app 2> /dev/null || true
    mdfind "kMDItemCFBundleIdentifier == 'com.apple.dt.Xcode'" 2> /dev/null || true
  )
fi

# Without an Xcode that is ready, the small tools do it, even when an unfinished Xcode is the selected one.
SMALL=/Library/Developer/CommandLineTools
if [ -z "$XCODE" ]; then
  if [ ! -x "$SMALL/usr/bin/swift" ]; then
    say "Apple's Command Line Tools are missing. Click Install in the window that opens. This script waits for it."
    xcode-select --install || true
    until [ -x "$SMALL/usr/bin/swift" ] && [ -d "$SMALL/SDKs/MacOSX.sdk" ]; do sleep 5; done
  fi
  export DEVELOPER_DIR="$SMALL"
fi
SDK=$(xcrun --sdk macosx --show-sdk-version 2> "$WORK/xcrun.log" || echo 0)
[ "$SDK" != 0 ] || { cat "$WORK/xcrun.log"; stop "Apple's developer tools don't answer. Send the lines above to Claude."; }
[ "${SDK%%.*}" -ge 26 ] || stop "Apple's developer tools here are for an older macOS (SDK $SDK). Update them in System Settings › General › Software Update, then run this again."

say "Getting the code"
if [ -d "$WORK/pontil/.git" ]; then
  git -C "$WORK/pontil" fetch -q --depth 1 origin "${PONTIL_BRANCH:-main}"
  git -C "$WORK/pontil" reset -q --hard FETCH_HEAD
else
  git clone -q --depth 1 --branch "${PONTIL_BRANCH:-main}" https://github.com/Rishu11277/pontil.git "$WORK/pontil"
fi
CODE="$WORK/pontil"

APP="$WORK/Pontil.app"
rm -rf "$APP"

build_with_xcode() {
  say "Building with $(basename "$XCODE" .app) (two to four minutes)"
  xcodebuild build -project "$CODE/Pontil.xcodeproj" -scheme Pontil -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$WORK/xcode" MARKETING_VERSION="$VERSION" > "$WORK/xcode.log" 2>&1 || return 1
  cp -R "$WORK/xcode/Build/Products/Release/Pontil.app" "$APP" && codesign --verify --deep --strict "$APP"
}

build_with_small_tools() {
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
  for candidate in "$DEVELOPER_DIR"/SDKs/MacOSX26*.sdk; do [ -d "$candidate" ] && export SDKROOT="$candidate"; done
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
}

if [ -n "$XCODE" ] && ! build_with_xcode; then
  grep "error:" "$WORK/xcode.log" | sort -u | head -20 || true
  echo "Xcode couldn't build it. Trying the smaller tools."
  rm -rf "$APP"; XCODE=""
  if [ -x "$SMALL/usr/bin/swift" ]; then export DEVELOPER_DIR="$SMALL"; fi
  build_with_small_tools
elif [ -z "$XCODE" ]; then
  build_with_small_tools
fi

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
