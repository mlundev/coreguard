#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(/usr/bin/mktemp -d /private/tmp/coreguard-tor-control-tests.XXXXXX)"
trap '/bin/rm -rf "$BUILD_DIR"' EXIT

/usr/bin/xcrun swiftc \
    -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -target arm64-apple-macos14.0 \
    -parse-as-library \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    "$PROJECT_DIR/Sources/CoreGuardLocalIO.swift" \
    "$PROJECT_DIR/Sources/CoreGuardTorPeerInspector.swift" \
    "$PROJECT_DIR/Tests/Support/FakeTorControlPort.swift" \
    "$PROJECT_DIR/Tests/Integration/CoreGuardTorControlIntegrationTests.swift" \
    -o "$BUILD_DIR/CoreGuardTorControlIntegrationTests"

"$BUILD_DIR/CoreGuardTorControlIntegrationTests"
