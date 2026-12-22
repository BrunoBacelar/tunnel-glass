#!/bin/zsh
set -eu
cd "$(dirname "$0")"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
app="$stage/Tunnel Glass.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset
swift Tools/Icon.swift
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Tunnel Glass</string>
<key>CFBundleIdentifier</key><string>com.brunobacelar.TunnelGlass</string>
<key>CFBundleExecutable</key><string>TunnelGlass</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>CFBundleShortVersionString</key><string>0.3.1</string>
<key>CFBundleVersion</key><string>7</string>
</dict></plist>
PLIST
clang -Wall -Wextra -target arm64-apple-macos26.0 Tools/Guard.c -o "$app/Contents/MacOS/Guard"
codesign --force --sign - "$app/Contents/MacOS/Guard"
swiftc -target arm64-apple-macos26.0 Tools/Ask.swift -o "$app/Contents/MacOS/Ask"
swiftc -target arm64-apple-macos26.0 -parse-as-library Sources/*.swift -o "$app/Contents/MacOS/TunnelGlass"
codesign --force --sign - "$app/Contents/MacOS/Ask"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
ditto "$app" "build/Tunnel Glass.app"
ditto -c -k --norsrc --keepParent "$app" build/Tunnel-Glass-0.3.1-arm64.zip
