#!/bin/bash
set -euo pipefail

if (($# < 2 || $# > 3)); then
    echo "Usage: ./scripts/release.sh APP_PATH KEYCHAIN_PROFILE [OUTPUT_ZIP]" >&2
    exit 2
fi

APP_PATH="${1%/}"
KEYCHAIN_PROFILE="$2"
OUTPUT_ZIP="${3:-${APP_PATH}.zip}"

if [[ ! -d "$APP_PATH/Contents" ]]; then
    echo "APP_PATH must point to a macOS .app bundle." >&2
    exit 2
fi
if [[ "$OUTPUT_ZIP" != *.zip || -e "$OUTPUT_ZIP" || -L "$OUTPUT_ZIP" ]]; then
    echo "OUTPUT_ZIP must be an unused .zip path." >&2
    exit 2
fi

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
"$SCRIPT_DIR/verify-app.sh" "$APP_PATH"
SIGNATURE=$(/usr/bin/codesign --display --verbose=4 "$APP_PATH" 2>&1)
if ! /usr/bin/grep -q '^Authority=Developer ID Application:' <<<"$SIGNATURE"; then
    echo "Sign the app with an Apple Developer ID Application certificate before notarizing." >&2
    exit 2
fi

STAGING_DIR=$(/usr/bin/mktemp -d "$(/usr/bin/dirname "$OUTPUT_ZIP")/.coreguard-release.XXXXXX")
VERIFY_DIR=""
trap '/bin/rm -rf "$STAGING_DIR" ${VERIFY_DIR:+"$VERIFY_DIR"}' EXIT
VERIFY_DIR=$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/coreguard-release-check.XXXXXX")

/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$STAGING_DIR/notarization.zip"
/usr/bin/xcrun notarytool submit "$STAGING_DIR/notarization.zip" --keychain-profile "$KEYCHAIN_PROFILE" --wait
/usr/bin/xcrun stapler staple "$APP_PATH"

CANDIDATE_ZIP="$STAGING_DIR/verified.zip"
/usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$CANDIDATE_ZIP"
/usr/bin/ditto -x -k "$CANDIDATE_ZIP" "$VERIFY_DIR"
EXTRACTED_APP="$VERIFY_DIR/$(/usr/bin/basename "$APP_PATH")"
"$SCRIPT_DIR/verify-app.sh" "$EXTRACTED_APP"
/usr/bin/xcrun stapler validate "$EXTRACTED_APP"
/usr/sbin/spctl --assess --type execute --verbose "$EXTRACTED_APP"

/bin/ln "$CANDIDATE_ZIP" "$OUTPUT_ZIP"
echo "Notarized release archive created at: $OUTPUT_ZIP"
