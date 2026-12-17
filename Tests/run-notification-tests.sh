#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="$(/usr/bin/mktemp -d /private/tmp/coreguard-notification-tests.XXXXXX)"
trap '/bin/rm -rf "$BUILD_DIR"' EXIT

/usr/bin/xcrun swiftc \
    -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -target arm64-apple-macos14.0 \
    -parse-as-library \
    -framework UserNotifications \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    "$PROJECT_DIR/Sources/CoreGuardLocalIO.swift" \
    "$PROJECT_DIR/Sources/BitcoinCoreRPC.swift" \
    "$PROJECT_DIR/Sources/CoreGuardConfiguration.swift" \
    "$PROJECT_DIR/Sources/CoreGuardAlerts.swift" \
    "$PROJECT_DIR/Sources/CoreGuardNotificationSender.swift" \
    "$PROJECT_DIR/Tests/Unit/CoreGuardNotificationTests.swift" \
    -o "$BUILD_DIR/CoreGuardNotificationTests"

"$BUILD_DIR/CoreGuardNotificationTests"
