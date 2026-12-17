#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
INSTALL_DIR="${COREGUARD_INSTALL_DIR:-$HOME/Applications/CoreGuard}"
TARGET_APP="$INSTALL_DIR/CoreGuard.app"
MODE="build"
OUTPUT_APP="${COREGUARD_BUILD_OUTPUT:-$PROJECT_DIR/build/CoreGuard.app}"
OUTPUT_EXPLICIT="false"
SIGNING_IDENTITY="${COREGUARD_CODESIGN_IDENTITY:--}"
TARGET_TRIPLE="arm64-apple-macos14.0"
SIGNING_FLAGS=(--force --sign "$SIGNING_IDENTITY" --options runtime)
if [[ "$SIGNING_IDENTITY" != "-" ]]; then
    SIGNING_FLAGS+=(--timestamp)
fi

while (($#)); do
    case "$1" in
        --install)
            MODE="install"
            shift
            ;;
        --output)
            if (($# < 2)); then
                echo "--output requires a destination path." >&2
                exit 2
            fi
            OUTPUT_APP="$2"
            OUTPUT_EXPLICIT="true"
            shift 2
            ;;
        --help)
            echo "Usage: ./scripts/build.sh [--install] [--output APP_PATH]"
            echo "Default: build to $OUTPUT_APP without installing."
            exit 0
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: ./scripts/build.sh [--install] [--output APP_PATH]" >&2
            exit 2
            ;;
    esac
done

if [[ "$MODE" == "install" && "$OUTPUT_EXPLICIT" == "true" ]]; then
    echo "--output is only valid for build-only mode." >&2
    exit 2
fi
if [[ "$MODE" == "build" && "$OUTPUT_APP" == "$TARGET_APP" ]]; then
    echo "Build-only output cannot replace the install target; use --install." >&2
    exit 2
fi

BUILD_DIR="$(/usr/bin/mktemp -d /private/tmp/coreguard-build.XXXXXX)"
STAGED_APP="$BUILD_DIR/CoreGuard.app"
PUBLISH_DIR=""
DESTINATION="$OUTPUT_APP"
if [[ "$MODE" == "install" ]]; then DESTINATION="$TARGET_APP"; fi

cleanup() {
    /bin/rm -rf "$BUILD_DIR"
    if [[ -n "$PUBLISH_DIR" ]]; then
        if [[ -e "$PUBLISH_DIR/previous.app" ]]; then
            if [[ -e "$DESTINATION" ]] || ! /bin/mv "$PUBLISH_DIR/previous.app" "$DESTINATION"; then
                echo "Previous app retained at $PUBLISH_DIR/previous.app" >&2
                return 1
            fi
        fi
        /bin/rm -rf "$PUBLISH_DIR"
    fi
}
trap cleanup EXIT

if [[ "$DESTINATION" != *.app || -L "$DESTINATION" ]]; then
    echo "Expected a .app destination without a final symlink." >&2
    exit 2
fi
if [[ -e "$DESTINATION" ]]; then
    BUNDLE_ID="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$DESTINATION/Contents/Info.plist" 2>/dev/null || true)"
    if [[ "$BUNDLE_ID" != "dk.coreguard.app" ]]; then
        echo "Refusing to replace a non-CoreGuard destination." >&2
        exit 2
    fi
fi

/bin/mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources"

if [[ "$MODE" == "install" ]]; then
    /bin/mkdir -p "$INSTALL_DIR"
fi

if [[ "$MODE" == "install" && -e "$TARGET_APP/Contents/MacOS/CoreGuard" ]] && /usr/sbin/lsof -t "$TARGET_APP/Contents/MacOS/CoreGuard" >/dev/null 2>&1; then
    echo "Quit CoreGuard from its menu before rebuilding and installing it." >&2
    exit 1
fi

shopt -s nullglob
SOURCE_FILES=("$PROJECT_DIR"/Sources/*.swift)
if [[ ${#SOURCE_FILES[@]} -eq 0 ]]; then
    echo "No Swift source files found in $PROJECT_DIR/Sources" >&2
    exit 1
fi

/usr/bin/xcrun swiftc \
    -swift-version 6 -strict-concurrency=complete -warnings-as-errors \
    -parse-as-library \
    -target "$TARGET_TRIPLE" \
    -O \
    -module-cache-path "$BUILD_DIR/ModuleCache" \
    -framework SwiftUI \
    -framework AppKit \
    -framework ServiceManagement \
    -framework UserNotifications \
    -o "$STAGED_APP/Contents/MacOS/CoreGuard" \
    "${SOURCE_FILES[@]}"

/bin/cp "$PROJECT_DIR/Info.plist" "$STAGED_APP/Contents/Info.plist"
/bin/cp "$PROJECT_DIR/PkgInfo" "$STAGED_APP/Contents/PkgInfo"
/bin/cp "$PROJECT_DIR/Resources/"{CoreGuard.icns,bitcoin-128.png,BitcoinCore-COPYING.txt,ASSETS.txt} "$STAGED_APP/Contents/Resources/"
/bin/cp "$PROJECT_DIR/Resources/PrivacyInfo.xcprivacy" "$STAGED_APP/Contents/Resources/"
for localization in "$PROJECT_DIR"/Resources/*.lproj; do
    /usr/bin/ditto "$localization" "$STAGED_APP/Contents/Resources/$(/usr/bin/basename "$localization")"
done
/usr/bin/codesign "${SIGNING_FLAGS[@]}" \
    --entitlements "$PROJECT_DIR/CoreGuard.entitlements" \
    --identifier "dk.coreguard.app" \
    "$STAGED_APP"
/usr/bin/codesign --verify --deep --strict "$STAGED_APP"

PARENT="$(/usr/bin/dirname "$DESTINATION")"
/bin/mkdir -p "$PARENT"
PUBLISH_DIR="$(/usr/bin/mktemp -d "$PARENT/.coreguard-publish.XXXXXX")"
/usr/bin/ditto "$STAGED_APP" "$PUBLISH_DIR/CoreGuard.app"
/usr/bin/codesign --verify --deep --strict "$PUBLISH_DIR/CoreGuard.app"
if [[ -e "$DESTINATION" ]]; then
    /bin/mv "$DESTINATION" "$PUBLISH_DIR/previous.app"
fi
/bin/mv "$PUBLISH_DIR/CoreGuard.app" "$DESTINATION"
if ! /usr/bin/codesign --verify --deep --strict "$DESTINATION"; then
    /bin/mv "$DESTINATION" "$PUBLISH_DIR/rejected.app"
    exit 1
fi
/bin/rm -rf "$PUBLISH_DIR/previous.app"
echo "CoreGuard built at: $DESTINATION"
