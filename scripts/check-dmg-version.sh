#!/usr/bin/env bash
# Usage: scripts/check-dmg-version.sh <path/to/GTop-X.Y.Z.dmg> <expected version, e.g. 1.2.0 or v1.2.0>
# Mounts the DMG read-only and fails unless GTop.app's CFBundleShortVersionString equals the
# expected version and CFBundleVersion equals major*10000 + minor*100 + patch (1.1.2 -> 10102),
# the same formula scripts/build-app.sh uses. Never opens or copies the app.
set -euo pipefail

if [[ $# -ne 2 ]]; then
    echo "Usage: $0 <dmg> <expected-version>" >&2
    exit 2
fi
DMG="$1"
EXPECTED="${2#v}"
if [[ ! "$EXPECTED" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Error: expected version '$EXPECTED' must look like X.Y or X.Y.Z" >&2
    exit 2
fi
IFS=. read -r V_MAJOR V_MINOR V_PATCH <<< "$EXPECTED"
EXPECTED_BUILD=$(( 10#$V_MAJOR * 10000 + 10#$V_MINOR * 100 + 10#${V_PATCH:-0} ))

MOUNT_POINT="$(mktemp -d)"
cleanup() {
    hdiutil detach "$MOUNT_POINT" -quiet >/dev/null 2>&1 || true
    rmdir "$MOUNT_POINT" 2>/dev/null || true
}
trap cleanup EXIT

hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$MOUNT_POINT" "$DMG" >/dev/null

PLIST="$MOUNT_POINT/GTop.app/Contents/Info.plist"
if [[ ! -f "$PLIST" ]]; then
    echo "Error: GTop.app/Contents/Info.plist not found in $DMG" >&2
    exit 1
fi

SHORT="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$PLIST")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$PLIST")"
echo "DMG:      $(basename "$DMG")"
echo "Expected: CFBundleShortVersionString=$EXPECTED CFBundleVersion=$EXPECTED_BUILD"
echo "App:      CFBundleShortVersionString=$SHORT CFBundleVersion=$BUILD"

if [[ "$SHORT" != "$EXPECTED" || "$BUILD" != "$EXPECTED_BUILD" ]]; then
    echo "Error: app version in the DMG does not match $EXPECTED (build $EXPECTED_BUILD)" >&2
    exit 1
fi
echo "OK: app version matches $EXPECTED (build $EXPECTED_BUILD)"
