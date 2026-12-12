#!/bin/bash
set -eu
cd "$(dirname "$0")"
app=Relay.app/Contents
mkdir -p "$app/MacOS" "$app/Resources"
swift -module-cache-path "${TMPDIR:-/tmp}/RelayModules" Assets/Icon.swift "$app/Resources/Relay.icns"
cp Stations.txt "$app/Resources/"
cat > "$app/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIconFile</key><string>Relay.icns</string>
<key>CFBundleName</key><string>Relay</string>
<key>CFBundleExecutable</key><string>Relay</string>
<key>CFBundleIdentifier</key><string>local.radio.Relay</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
swiftc -target "$(uname -m)-apple-macos14.0" -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library *.swift -o "$app/MacOS/Relay"
codesign --force -s - Relay.app
