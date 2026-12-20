#!/bin/zsh
# Builds Keepfront.app. Needs the Xcode Command Line Tools.
#
#   ./build.sh            build for this Mac: build/Keepfront.app
#   ./build.sh release    universal build (Apple silicon + Intel): dist/Keepfront-<version>.zip, .sha256 and .sig
#   ./build.sh test       run the unit tests
#   ./build.sh thief      build the Thief and Victim test apps in build/ (see Tools/README.md)
#   ./build.sh snapshot   render the real views with demo data to docs/snapshots (offscreen)
#
# The app is ad-hoc signed only. It is not notarized. It needs no permissions, so an ad-hoc signature is enough.
set -euo pipefail
cd "$(dirname "$0")"

VERSION=1.0.3
BUILD=1
MIN_MACOS=14.0
MODE=${1:-build}
SOURCES=(Source/Logic.swift Source/Store.swift Source/Input.swift Source/Engine.swift Source/Hotkey.swift Source/Updater.swift Source/Pill.swift Source/Windows.swift Source/Settings.swift Source/main.swift)
FRAMEWORKS=(-framework AppKit -framework SwiftUI -framework Charts -framework Carbon -framework ServiceManagement -framework CryptoKit)

run_tests() {
    mkdir -p build
    swiftc -swift-version 6 -o build/logic-tests Source/Logic.swift Tests/main.swift
    ./build/logic-tests
    swiftc -swift-version 6 -o build/window-tests Source/Windows.swift Tests/Windows/main.swift -framework AppKit
    ./build/window-tests
}

compile() { # $1 = arch, $2 = output
    swiftc -swift-version 6 -O -target "$1-apple-macos$MIN_MACOS" -o "$2" "${SOURCES[@]}" "${FRAMEWORKS[@]}"
}

make_app() { # $@ = arches
    local app=build/Keepfront.app
    rm -rf "$app" build/AppIcon.iconset
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset

    local bins=()
    for arch in "$@"; do
        compile "$arch" "build/Keepfront-$arch"
        bins+=("build/Keepfront-$arch")
    done
    lipo -create "${bins[@]}" -output "$app/Contents/MacOS/Keepfront"

    # App icon from Source/icon.png (regenerate it with: swift Tools/make_icon.swift Source/icon.png)
    for s in 16 32 128 256 512; do
        sips -z $s $s Source/icon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
        sips -z $((s*2)) $((s*2)) Source/icon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
    done
    iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"

    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Keepfront</string>
    <key>CFBundleDisplayName</key><string>Keepfront</string>
    <key>CFBundleIdentifier</key><string>io.github.runtuck.keepfront</string>
    <key>CFBundleExecutable</key><string>Keepfront</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$BUILD</string>
    <key>NSHumanReadableCopyright</key><string>MIT License</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
    plutil -lint "$app/Contents/Info.plist" >/dev/null
    # Ad-hoc signature with the hardened runtime (no Apple Developer account).
    codesign --force --options runtime --sign - "$app"
    codesign --verify --strict "$app"
}

case "$MODE" in
    test)
        run_tests
        ;;
    release)
        run_tests
        make_app arm64 x86_64
        mkdir -p dist
        zip="dist/Keepfront-$VERSION.zip"
        rm -f "$zip" "$zip.sha256" "$zip.sig"
        ditto -c -k --keepParent build/Keepfront.app "$zip"
        (cd dist && shasum -a 256 "Keepfront-$VERSION.zip" > "Keepfront-$VERSION.zip.sha256")
        # Sign the hash for the in-app updater (key: $KEEPFRONT_SIGNING_KEY or ~/.config/runtuck/keepfront-signing.key).
        if [ -n "${KEEPFRONT_SIGNING_KEY:-}" ] || [ -f ~/.config/runtuck/keepfront-signing.key ]; then
            swift Tools/sign_release.swift sign "$zip" "$(cut -d' ' -f1 "$zip.sha256")"
        else
            echo "No signing key: built without $zip.sig (the in-app updater will refuse this release)." >&2
        fi
        lipo -archs build/Keepfront.app/Contents/MacOS/Keepfront
        cat "$zip.sha256"
        ;;
    thief)
        mkdir -p build
        Tools/Thief/build.sh build
        ;;
    snapshot)
        # Demo-data renders of the real views for docs and the video. Offscreen; never shipped.
        mkdir -p build
        swiftc -swift-version 6 -D SNAPSHOT -target "$(uname -m)-apple-macos$MIN_MACOS" -o build/keepfront-snapshot \
            "${SOURCES[@]}" Source/Snapshot.swift "${FRAMEWORKS[@]}"
        KEEPFRONT_SNAPSHOT_DIR="${2:-docs/snapshots}" ./build/keepfront-snapshot
        ;;
    build)
        make_app "$(uname -m)"
        echo "Built build/Keepfront.app"
        ;;
    *)
        echo "usage: ./build.sh [build|release|test|thief|snapshot [dir]]" >&2
        exit 2
        ;;
esac
