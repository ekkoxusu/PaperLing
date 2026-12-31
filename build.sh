#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="../纸译.app"
tmp=$(mktemp -d)
mkdir -p "$app/Contents/"{MacOS,Resources}
cp App.icns "$app/Contents/Resources/"
cp Info.plist "$app/Contents/"
swiftc "$@" -swift-version 5 -O -target "$(uname -m)-apple-macosx15.0" -module-cache-path "${TMPDIR:-/tmp}/PaperLingModuleCache" *.swift -o "$tmp/PaperLing"
mv "$tmp/PaperLing" "$app/Contents/MacOS/"
codesign -fs - --identifier local.paperling.mac "$app"
codesign --verify --strict "$app"
