#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="FanShot"
DIST_DIR="$ROOT_DIR/dist"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
BUILD_TMP="$ROOT_DIR/.build/icon_tmp"

echo "==> Building $APP_NAME (release)..."
cd "$ROOT_DIR"
swift build -c release

BIN_PATH="$ROOT_DIR/.build/release/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
    echo "Error: Binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> Packaging $APP_BUNDLE..."
rm -rf "$APP_BUNDLE" "$BUILD_TMP"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$BUILD_TMP"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"

echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$BUILD_TMP/AppIcon.iconset"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -rf "$BUILD_TMP"

echo "==> Code signing..."
# Prefer a real Apple Development certificate so macOS TCC keeps Screen Recording
# permission stable across rebuilds (ad-hoc signatures change CDHash on every build).
SIGN_ID="${CODESIGN_IDENTITY:-}"
if [[ -z "$SIGN_ID" ]]; then
    SIGN_ID="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development:/{print $2; exit}' || true)"
fi
if [[ -n "$SIGN_ID" ]]; then
    echo "    Using identity: $SIGN_ID"
    codesign --force --deep --options runtime --sign "$SIGN_ID" "$APP_BUNDLE"
else
    echo "    No Apple Development identity found; falling back to ad-hoc signing (-)"
    codesign --force --deep --sign - "$APP_BUNDLE"
fi

echo "==> Done! App bundle created at: $APP_BUNDLE"
