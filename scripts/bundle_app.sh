#!/usr/bin/env bash
set -euo pipefail

CONFIG="${1:-debug}"
ARCH="${2:-${ARCH:-}}"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="SnapClip"
BUNDLE_ID="com.snapclip.app"
BUILD_DIR="${OUTPUT_DIR:-$ROOT_DIR/build}"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

BUILD_ARGS=(-c "$CONFIG")
if [[ -n "$ARCH" ]]; then
  BUILD_ARGS+=(--arch "$ARCH")
fi

echo "Building $APP_NAME ($CONFIG${ARCH:+, $ARCH})..."
cd "$ROOT_DIR"
swift build "${BUILD_ARGS[@]}"

BIN_PATH="$(swift build "${BUILD_ARGS[@]}" --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Binary not found at $BIN_PATH" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

if [[ -f "$ROOT_DIR/Resources/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
fi

for language in zh-Hans en; do
  destination="$APP_BUNDLE/Contents/Resources/$language.lproj"
  mkdir -p "$destination"
  for resource in Localizable.strings Localizable.stringsdict InfoPlist.strings; do
    cp "$ROOT_DIR/Resources/$language.lproj/$resource" "$destination/$resource"
  done
done

sed \
  -e "s|\$(EXECUTABLE_NAME)|$APP_NAME|g" \
  -e "s|\$(PRODUCT_BUNDLE_IDENTIFIER)|$BUNDLE_ID|g" \
  "$ROOT_DIR/Resources/Info.plist" > "$APP_BUNDLE/Contents/Info.plist"

if [[ -n "${APP_VERSION:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $APP_VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi
if [[ -n "${APP_BUILD_NUMBER:-}" ]]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $APP_BUILD_NUMBER" "$APP_BUNDLE/Contents/Info.plist"
fi

printf "APPL????" > "$APP_BUNDLE/Contents/PkgInfo"

if [[ -z "${SIGN_IDENTITY:-}" ]]; then
  if command -v security >/dev/null 2>&1 && security find-identity -v -p codesigning 2>/dev/null | grep -Fq '"SnapClip Dev"'; then
    SIGN_IDENTITY="SnapClip Dev"
  else
    SIGN_IDENTITY="-"
  fi
fi
if command -v codesign >/dev/null 2>&1; then
  echo "Signing $APP_BUNDLE with identity: $SIGN_IDENTITY"
  codesign --force --deep --sign "$SIGN_IDENTITY" --entitlements "$ROOT_DIR/Resources/SnapClip.entitlements" "$APP_BUNDLE"
fi

echo "App bundle ready: $APP_BUNDLE"
