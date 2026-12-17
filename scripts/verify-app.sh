#!/bin/bash
set -euo pipefail

APP="${1:?Usage: verify-app.sh APP_PATH}"
BINARY="$APP/Contents/MacOS/CoreGuard"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$APP"
/usr/bin/codesign -dv --verbose=4 "$APP" 2>&1 | /usr/bin/grep -E '^CodeDirectory .*flags=.*runtime'
test "$(/usr/bin/lipo -archs "$BINARY")" = arm64
/usr/bin/xcrun vtool -show-build "$BINARY" | /usr/bin/grep -E 'minos 14\.0$'
/usr/bin/plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Resources/PrivacyInfo.xcprivacy"
/usr/bin/codesign -d --entitlements - --xml "$APP" | /usr/bin/python3 -c '
import plistlib
import sys
from pathlib import Path

app = Path(sys.argv[1])
try:
    signed = plistlib.loads(sys.stdin.buffer.read())
except plistlib.InvalidFileException:
    sys.exit("Missing or unreadable signed entitlements")
required = {
    "com.apple.security.app-sandbox",
    "com.apple.security.network.client",
    "com.apple.security.files.user-selected.read-only",
    "com.apple.security.files.bookmarks.app-scope",
}
if any(signed.get(key) is not True for key in required):
    sys.exit("Missing required CoreGuard sandbox entitlement")
if any(key.startswith("com.apple.security.") and key not in required for key in signed):
    sys.exit("Unexpected CoreGuard security entitlement")
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
if info.get("CFBundleIdentifier") != "dk.coreguard.app" or info.get("LSMinimumSystemVersion") != "14.0":
    sys.exit("Unexpected bundle identity or minimum system version")
' "$APP"
