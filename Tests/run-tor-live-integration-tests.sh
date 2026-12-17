#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TOR_BINARY="${COREGUARD_TOR_BINARY:-$(command -v tor || true)}"
if [[ "${COREGUARD_RUN_LIVE_TOR:-0}" != "1" ]]; then
    echo "Live Tor ControlPort checks skipped (set COREGUARD_RUN_LIVE_TOR=1 to opt in)."
    exit 0
fi
if [[ -z "$TOR_BINARY" || ! -x "$TOR_BINARY" ]]; then
    echo "Live Tor ControlPort checks skipped (Tor executable not found)."
    exit 0
fi

BUILD_DIR="$(/usr/bin/mktemp -d /private/tmp/coreguard-tor-live-tests.XXXXXX)"
trap '/bin/rm -rf "$BUILD_DIR"' EXIT

/usr/bin/xcrun swiftc \
    -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -target arm64-apple-macos14.0 \
    -parse-as-library \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    "$PROJECT_DIR/Sources/CoreGuardLocalIO.swift" \
    "$PROJECT_DIR/Sources/CoreGuardTorPeerInspector.swift" \
    "$PROJECT_DIR/Tests/Integration/CoreGuardTorLiveIntegrationTests.swift" \
    -o "$BUILD_DIR/CoreGuardTorLiveIntegrationTests"

COREGUARD_TOR_BINARY="$TOR_BINARY" "$BUILD_DIR/CoreGuardTorLiveIntegrationTests"
