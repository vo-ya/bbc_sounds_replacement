#!/bin/bash
set -eu
cd "$(dirname "$0")"
# The player uses a nonempty, uniquely identified station list at launch.
awk '
function invalid(reason) { print FILENAME ":" NR ": " reason; failed=1; exit 1 }
NF == 0 { next }
NF < 5 { invalid("expected service, pool, badge, colour and station name") }
$1 !~ /^[A-Za-z0-9_-]+$/ || $2 !~ /^[0-9]+$/ { invalid("invalid service or stream pool") }
length($4) != 6 || $4 !~ /^[[:xdigit:]]+$/ { invalid("expected a six-digit hex colour") }
seen[$1]++ { invalid("duplicate service " $1) }
{ count++ }
END { if (!failed && !count) { print "Stations.txt: no stations"; exit 1 } }
' Stations.txt >&2
stage=$(mktemp -d .relay-build.XXXXXXXX)
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Relay.app/Contents"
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
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleShortVersionString</key><string>1.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
swiftc -target "$(uname -m)-apple-macos14.0" -module-cache-path "${TMPDIR:-/tmp}/RelayModules" -parse-as-library *.swift -o "$app/MacOS/Relay"
codesign --force -s - "$stage/Relay.app"
codesign --verify --strict "$stage/Relay.app"
# Keep the last signed build usable until its replacement is ready.
swift -module-cache-path "${TMPDIR:-/tmp}/RelayModules" - "$stage/Relay.app" <<'SWIFT'
import Foundation
let files = FileManager.default
let source = URL(fileURLWithPath:CommandLine.arguments[1])
let target = URL(fileURLWithPath:"Relay.app")
if files.fileExists(atPath:target.path) {
    _ = try files.replaceItemAt(target,withItemAt:source,options:.usingNewMetadataOnly)
} else {
    try files.moveItem(at:source,to:target)
}
SWIFT
