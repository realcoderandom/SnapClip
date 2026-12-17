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

finish_bundle() {
  codesign --verify --deep --strict "$APP_BUNDLE"
  echo "App bundle ready: $APP_BUNDLE"
  if [[ "${SNAPCLIP_RUN:-}" == 1 && "$CONFIG" == debug ]]; then
    open "$APP_BUNDLE"
  fi
}

# Normal Debug builds share Xcode's output and signing settings. Keep custom
# SwiftPM preview bundles separate so they never overwrite Xcode's products.
if [[ "$CONFIG" == debug && -z "${OUTPUT_DIR:-}${APP_VERSION:-}${APP_BUILD_NUMBER:-}" &&
      -z "${SPARKLE_FEED_URL:-}${SPARKLE_PUBLIC_ED_KEY:-}" ]]; then
  APP_BUNDLE="$BUILD_DIR/Debug/$APP_NAME.app"
  XCODE_ARGS=(-project "$ROOT_DIR/SnapClip.xcodeproj" -scheme "$APP_NAME" -configuration Debug
              -destination "platform=macOS,arch=${ARCH:-$(uname -m)}")
  if [[ -n "${SIGN_IDENTITY:-}" ]]; then
    XCODE_ARGS+=("CODE_SIGN_IDENTITY=$SIGN_IDENTITY")
  fi
  xcodebuild "${XCODE_ARGS[@]}" build
  finish_bundle
  exit 0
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

# The host running CI may have a different architecture from the update target.
BUILT_ARCH="$(lipo -archs "$BIN_PATH")"
case "$BUILT_ARCH" in
  arm64|x86_64) ;;
  *)
    echo "Error: Expected a single supported architecture, got '$BUILT_ARCH'." >&2
    exit 1
    ;;
esac
if [[ -n "$ARCH" && "$BUILT_ARCH" != "$ARCH" ]]; then
  echo "Error: Expected binary arch '$ARCH', got '$BUILT_ARCH'." >&2
  exit 1
fi

SPARKLE_DIR="$ROOT_DIR/.build/artifacts/sparkle/Sparkle"
FRAMEWORK="$SPARKLE_DIR/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework"
if [[ ! -x "$FRAMEWORK/Autoupdate" || ! -x "$FRAMEWORK/Updater.app/Contents/MacOS/Updater" ]]; then
  echo "Error: Missing Sparkle update helpers in $FRAMEWORK" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources" "$APP_BUNDLE/Contents/Frameworks"

cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

# Preserve the framework's version symlinks and the helpers' own signatures and entitlements.
ditto "$FRAMEWORK" "$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
cp "$SPARKLE_DIR/LICENSE" "$APP_BUNDLE/Contents/Resources/Sparkle-LICENSE.txt"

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
  -e "s|appcast-auto\.xml|appcast-$BUILT_ARCH.xml|g" \
  "$ROOT_DIR/Resources/Info.plist" > "$APP_BUNDLE/Contents/Info.plist"

if [[ -n "${SPARKLE_FEED_URL:-}" ]]; then
  plutil -replace SUFeedURL -string "$SPARKLE_FEED_URL" "$APP_BUNDLE/Contents/Info.plist"
fi
if [[ -n "${SPARKLE_PUBLIC_ED_KEY:-}" ]]; then
  plutil -replace SUPublicEDKey -string "$SPARKLE_PUBLIC_ED_KEY" "$APP_BUNDLE/Contents/Info.plist"
fi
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

echo "Signing $APP_BUNDLE with identity: $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" --entitlements "$ROOT_DIR/Resources/SnapClip.entitlements" "$APP_BUNDLE"
finish_bundle
