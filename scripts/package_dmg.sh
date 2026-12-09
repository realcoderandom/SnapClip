#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="SnapClip"
ARCH="${1:-$(uname -m)}"
DEFAULT_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$ROOT_DIR/Resources/Info.plist")"
VERSION="${2:-$DEFAULT_VERSION}"

case "$ARCH" in
  arm64|x86_64) ;;
  *)
    echo "Error: Unsupported arch '$ARCH'. Expected 'arm64' or 'x86_64'." >&2
    exit 1
    ;;
esac

BUILD_DIR="$ROOT_DIR/build"
APP_STAGE_DIR="$BUILD_DIR/app-$ARCH"
DMG_STAGE_DIR="$BUILD_DIR/dmg-staging-$ARCH"
DMG_PATH="$BUILD_DIR/${APP_NAME}-${VERSION}-${ARCH}.dmg"

mkdir -p "$BUILD_DIR"

OUTPUT_DIR="$APP_STAGE_DIR" \
APP_VERSION="$VERSION" \
SIGN_IDENTITY="${SIGN_IDENTITY:--}" \
"$ROOT_DIR/scripts/bundle_app.sh" release "$ARCH"

BIN_PATH="$APP_STAGE_DIR/$APP_NAME.app/Contents/MacOS/$APP_NAME"
BUILT_ARCHS="$(lipo -archs "$BIN_PATH")"
if [[ "$BUILT_ARCHS" != "$ARCH" ]]; then
  echo "Error: Expected binary arch '$ARCH', got '$BUILT_ARCHS'." >&2
  exit 1
fi

rm -rf "$DMG_STAGE_DIR" "$DMG_PATH"
mkdir -p "$DMG_STAGE_DIR"
cp -R "$APP_STAGE_DIR/$APP_NAME.app" "$DMG_STAGE_DIR/"
ln -s /Applications "$DMG_STAGE_DIR/Applications"

echo "Creating DMG: $DMG_PATH"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$DMG_STAGE_DIR"
echo "DMG ready: $DMG_PATH"
