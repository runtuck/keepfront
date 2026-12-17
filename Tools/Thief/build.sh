#!/bin/zsh
# Builds the Thief and Victim test apps into build/ at the repo root.
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p build
swiftc -swift-version 5 -O -o build/keepfront-testapp Tools/Thief/TestApp.swift -framework AppKit
swiftc -swift-version 5 -O -o build/focuslab Tools/Thief/FocusLab.swift -framework AppKit
for role in Thief Victim; do
    app="build/$role.app"
    rm -rf "$app"; mkdir -p "$app/Contents/MacOS"
    cp build/keepfront-testapp "$app/Contents/MacOS/$role"
    id=$(echo "$role" | tr '[:upper:]' '[:lower:]')
    cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$role</string>
<key>CFBundleIdentifier</key><string>io.github.runtuck.keepfront.test.$id</string>
<key>CFBundleExecutable</key><string>$role</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
    codesign --force --sign - "$app" 2>/dev/null
done
echo "Built build/Thief.app, build/Victim.app and build/focuslab"
