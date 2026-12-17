#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(/usr/bin/mktemp -d /private/tmp/coreguard-settings-tests.XXXXXX)"
trap '/bin/rm -rf "$BUILD_DIR"' EXIT

/usr/bin/xcrun swiftc \
    -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -target arm64-apple-macos14.0 \
    -parse-as-library \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    -framework SwiftUI \
    -framework AppKit \
    -framework UserNotifications \
    "$PROJECT_DIR/Sources/CoreGuardLocalIO.swift" \
    "$PROJECT_DIR/Sources/BitcoinCoreRPC.swift" \
    "$PROJECT_DIR/Sources/CoreGuardConfiguration.swift" \
    "$PROJECT_DIR/Sources/CoreGuardSettingsModel.swift" \
    "$PROJECT_DIR/Sources/CoreGuardFeatures.swift" \
    "$PROJECT_DIR/Sources/CoreGuardProxyProbe.swift" \
    "$PROJECT_DIR/Sources/CoreGuardTorPeerInspector.swift" \
    "$PROJECT_DIR/Sources/CoreGuardPeerSummary.swift" \
    "$PROJECT_DIR/Sources/CoreGuardDataCollector.swift" \
    "$PROJECT_DIR/Sources/CoreGuardAlerts.swift" \
    "$PROJECT_DIR/Sources/CoreGuardNotificationSender.swift" \
    "$PROJECT_DIR/Sources/NodeMonitor.swift" \
    "$PROJECT_DIR/Tests/Support/MockBitcoinCoreRPC.swift" \
    "$PROJECT_DIR/Tests/Support/FakeTorControlPort.swift" \
    "$PROJECT_DIR/Tests/Integration/CoreGuardSettingsIntegrationTests.swift" \
    -o "$BUILD_DIR/CoreGuardSettingsIntegrationTests"

"$BUILD_DIR/CoreGuardSettingsIntegrationTests" "$@"
