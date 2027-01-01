#!/bin/bash
set -eu
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=15.0
cargo build --locked --release -p paperling-core
tmp=$(mktemp -d)
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -module-cache-path "$TMPDIR/PaperLingModuleCache" -import-objc-header core/bridge.h target/release/libpaperling_core.a Engines.swift SetupGuide.swift Tests/main.swift -o "$tmp/check"
"$tmp/check"
