#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="GTop"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

# Version: first argument (e.g. "1.2.0" or "v1.2.0"), else the VERSION file at the repo root.
# The release workflow passes the version it tags, so the app always reports the tag's version.
APP_VERSION="${1:-$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")}"
APP_VERSION="${APP_VERSION#v}"
if [[ ! "$APP_VERSION" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "Error: version '$APP_VERSION' must look like X.Y or X.Y.Z (digits only)" >&2
    exit 1
fi
# CFBundleVersion is an integer derived from the version: major*10000 + minor*100 + patch
# (1.1.2 -> 10102). It must stay a plain integer that grows with every release: v1.1.1 and
# earlier shipped 1 and 2, and macOS compares CFBundleVersion numerically per component,
# so a dotted "1.1.2" would sort below "2". Minor and patch must therefore stay below 100.
IFS=. read -r V_MAJOR V_MINOR V_PATCH <<< "$APP_VERSION"
V_PATCH="${V_PATCH:-0}"
if (( 10#$V_MINOR > 99 || 10#$V_PATCH > 99 )); then
    echo "Error: minor and patch must be at most 99 (got $APP_VERSION)" >&2
    exit 1
fi
BUILD_NUMBER=$(( 10#$V_MAJOR * 10000 + 10#$V_MINOR * 100 + 10#$V_PATCH ))

# Prefer CommandLineTools MacOSX26 SDK when Xcode license isn't accepted, since macOS 27
# SwiftUI macros require full Xcode plugins while MacOSX26 SDK compiles natively with CLT.
if [[ -z "${DEVELOPER_DIR:-}" && -z "${SDKROOT:-}" ]]; then
    if [[ -d "/Applications/Xcode.app/Contents/Developer" ]] && DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer" xcodebuild -checkFirstLaunchStatus </dev/null >/dev/null 2>&1; then
        export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    elif [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
        export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
    fi
fi

echo "==> Building release binary..."
cd "$ROOT_DIR"
EXTRA_FLAGS=()
if [[ -z "${DEVELOPER_DIR:-}" ]]; then
    EXTRA_FLAGS+=(--build-system native)
fi
if [[ -n "${GTOP_SWIFT_FLAGS:-}" ]]; then
    # shellcheck disable=SC2206
    EXTRA_FLAGS+=(${GTOP_SWIFT_FLAGS})
fi
swift build -c release --product GTop ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"}

BIN_PATH="$(swift build -c release --show-bin-path ${EXTRA_FLAGS[@]+"${EXTRA_FLAGS[@]}"})/GTop"
if [[ ! -x "$BIN_PATH" ]]; then
    echo "Error: compiled binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Assembling ${APP_NAME}.app bundle..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"

# Generate App Icon (.icns)
swift "$ROOT_DIR/scripts/generate-icon.swift" "$RESOURCES_DIR/AppIcon.icns"

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>GTop</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.cliecy.gtop</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>GTop</string>
    <key>CFBundleDisplayName</key>
    <string>GTop</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
EOF

# PRs and local builds can use ad-hoc signing. The release workflow requires the pinned key.
if [[ -n ${GTOP_REQUIRE_RELEASE_ID:-} ]]; then : "${MACOS_RELEASE_ID:?Missing release identity}"; fi
codesign --force --timestamp=none --sign "${MACOS_RELEASE_ID:--}" "$APP_BUNDLE"
codesign --verify --deep --strict "$APP_BUNDLE"
if [[ -n ${MACOS_RELEASE_ID:-} ]]; then
    codesign --verify -R="certificate leaf = H\"$MACOS_RELEASE_ID\"" "$APP_BUNDLE"
fi

echo "==> Done! App bundle (version $APP_VERSION) created at: $APP_BUNDLE"
echo "    Launch with: open \"$APP_BUNDLE\""
