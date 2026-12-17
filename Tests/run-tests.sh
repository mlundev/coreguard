#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(/usr/bin/mktemp -d /private/tmp/coreguard-tests.XXXXXX)"
trap '/bin/rm -rf "$BUILD_DIR"' EXIT

/usr/bin/xcrun swiftc \
    -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -target arm64-apple-macos14.0 \
    -parse-as-library \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    "$PROJECT_DIR/Sources/CoreGuardLocalIO.swift" \
    "$PROJECT_DIR/Sources/CoreGuardProxyProbe.swift" \
    "$PROJECT_DIR/Sources/BitcoinCoreRPC.swift" \
    "$PROJECT_DIR/Sources/CoreGuardConfiguration.swift" \
    "$PROJECT_DIR/Sources/CoreGuardTorPeerInspector.swift" \
    "$PROJECT_DIR/Sources/CoreGuardPeerSummary.swift" \
    "$PROJECT_DIR/Sources/CoreGuardDashboardPlacement.swift" \
    "$PROJECT_DIR/Sources/CoreGuardDataCollector.swift" \
    "$PROJECT_DIR/Tests/Support/MockBitcoinCoreRPC.swift" \
    "$PROJECT_DIR/Tests/Unit/CoreGuardProxyProbeTests.swift" \
    -o "$BUILD_DIR/CoreGuardProxyProbeTests"

"$BUILD_DIR/CoreGuardProxyProbeTests" "$@"
if [[ "${1:-}" == "--rpc-only" ]]; then exit 0; fi
"$PROJECT_DIR/Tests/run-localization-tests.sh"
"$PROJECT_DIR/Tests/run-tor-correlation-tests.sh"
"$PROJECT_DIR/Tests/run-tor-control-integration-tests.sh"
"$PROJECT_DIR/Tests/run-tor-live-integration-tests.sh"
"$PROJECT_DIR/Tests/run-notification-tests.sh"
"$PROJECT_DIR/Tests/run-settings-integration-tests.sh"
