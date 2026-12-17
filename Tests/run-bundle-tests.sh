#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
APP="${1:?Usage: run-bundle-tests.sh APP_PATH}"
TEMP_DIR="$(/usr/bin/mktemp -d /private/tmp/coreguard-bundle-tests.XXXXXX)"
trap '/bin/rm -rf "$TEMP_DIR"' EXIT

"$PROJECT_DIR/scripts/verify-app.sh" "$APP"
for strings in "$PROJECT_DIR"/Resources/*.lproj/Localizable.strings; do
    /usr/bin/cmp "$strings" "$APP/Contents/Resources/${strings##*/Resources/}"
done

/bin/mkdir "$TEMP_DIR/Other.app"
/usr/bin/touch "$TEMP_DIR/Other.app/keep"
/bin/ln -s "$TEMP_DIR/Other.app" "$TEMP_DIR/Link.app"
for destination in "$TEMP_DIR/Other.app" "$TEMP_DIR/Link.app" "$TEMP_DIR/Other"; do
    if "$PROJECT_DIR/scripts/build.sh" --output "$destination"; then
        echo "Unexpectedly accepted an unsafe destination" >&2
        exit 1
    else
        test "$?" -eq 2
    fi
done
test -e "$TEMP_DIR/Other.app/keep"

# A valid ad hoc signature alone must not satisfy the entitlement check.
/usr/bin/ditto "$APP" "$TEMP_DIR/UnsignedPermissions.app"
/usr/bin/codesign --force --sign - --options runtime "$TEMP_DIR/UnsignedPermissions.app"
if "$PROJECT_DIR/scripts/verify-app.sh" "$TEMP_DIR/UnsignedPermissions.app" >"$TEMP_DIR/check.log" 2>&1; then
    echo "Missing sandbox entitlements were accepted" >&2
    exit 1
fi
/usr/bin/grep -Eq 'Missing (or unreadable signed entitlements|required CoreGuard sandbox entitlement)' "$TEMP_DIR/check.log"
echo "CoreGuard signed bundle checks passed."
