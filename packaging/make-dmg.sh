#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="${1:-$PWD/../纸译.app}"
out="${2:-$PWD/../PaperLing-macOS-$(uname -m).dmg}"
codesign --verify --strict "$app"
tmp=$(mktemp -d)
swift packaging/Background.swift "$tmp"
dmgbuild -s packaging/settings.py -D app="$app" -D icon="$PWD/App.icns" -D art="$tmp" "纸译 PaperLing" "$out"
hdiutil verify "$out"
