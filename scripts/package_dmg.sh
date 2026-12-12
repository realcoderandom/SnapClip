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
DMG_PATH="$BUILD_DIR/${APP_NAME}-${VERSION}-${ARCH}.dmg"
mkdir -p "$BUILD_DIR"

# Stage one bundle and publish the image only after hdiutil succeeds.
WORK_DIR="$(mktemp -d "$BUILD_DIR/.dmg-$ARCH.XXXXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT
DMG_STAGE_DIR="$WORK_DIR/volume"

OUTPUT_DIR="$DMG_STAGE_DIR" \
APP_VERSION="$VERSION" \
SIGN_IDENTITY="${SIGN_IDENTITY:--}" \
"$ROOT_DIR/scripts/bundle_app.sh" release "$ARCH"

BIN_PATH="$DMG_STAGE_DIR/$APP_NAME.app/Contents/MacOS/$APP_NAME"
BUILT_ARCHS="$(lipo -archs "$BIN_PATH")"
if [[ "$BUILT_ARCHS" != "$ARCH" ]]; then
  echo "Error: Expected binary arch '$ARCH', got '$BUILT_ARCHS'." >&2
  exit 1
fi

ln -s /Applications "$DMG_STAGE_DIR/Applications"

echo "Creating DMG: $DMG_PATH"
hdiutil create \
  -volname "$APP_NAME" \
  -srcfolder "$DMG_STAGE_DIR" \
  -format UDZO \
  "$WORK_DIR/$APP_NAME.dmg"

mv -f "$WORK_DIR/$APP_NAME.dmg" "$DMG_PATH"
echo "DMG ready: $DMG_PATH"
