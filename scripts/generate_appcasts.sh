#!/usr/bin/env bash
set +x
set -euo pipefail

: "${APP_VERSION:?Missing app version}"
: "${APP_BUILD_NUMBER:?Missing app build number}"
: "${SPARKLE_PRIVATE_KEY:?Missing Sparkle signing key}"
# Only Sparkle's signing tools need the key, via stdin.
export -n SPARKLE_PRIVATE_KEY

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MINIMUM_MACOS="$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$ROOT_DIR/Resources/Info.plist")"
TOOLS="$ROOT_DIR/.build/artifacts/sparkle/Sparkle/bin"
BUILD_DIR="${OUTPUT_DIR:-$ROOT_DIR/build}"
RELEASES="https://github.com/realcoderandom/SnapClip/releases"
PREFIX="${SPARKLE_DOWNLOAD_URL_PREFIX:-$RELEASES/download/v$APP_VERSION/}"
PREFIX="${PREFIX%/}/"
WORK_DIR="$(mktemp -d "$BUILD_DIR/.appcasts.XXXXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

# Fresh directories prevent Sparkle from merging stale feeds or combining
# different architecture archives with identical CFBundleVersion values.
for arch in arm64 x86_64; do
  stage="$WORK_DIR/$arch"
  archive="SnapClip-$APP_VERSION-$arch.dmg"
  feed="$WORK_DIR/appcast-$arch.xml"
  mkdir "$stage"
  cp "$BUILD_DIR/$archive" "$stage/"
  cp "$BUILD_DIR/release-notes.txt" "$stage/${archive%.dmg}.txt"
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$TOOLS/generate_appcast" --ed-key-file - \
    --download-url-prefix "$PREFIX" --full-release-notes-url "$RELEASES" \
    --embed-release-notes -o "$feed" "$stage"

  # generate_appcast may only warn and omit the archive signature when
  # the embedded SUPublicEDKey does not match the supplied private key.
  signature="$(python3 - "$feed" "$BUILD_DIR/$archive" "$PREFIX" "$arch" "$MINIMUM_MACOS" <<'PY'
import os
from pathlib import Path
import sys
import xml.etree.ElementTree as ET

feed, archive, prefix, arch, minimum_macos = sys.argv[1:]
sparkle = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
channel, = ET.parse(feed).findall("channel")
item, = channel.findall("item")
enclosure, = item.findall("enclosure")
signature = enclosure.get(sparkle + "edSignature")
if not signature:
    sys.exit(f"{feed}: missing DMG signature, check SUPublicEDKey and SPARKLE_PRIVATE_KEY")
if item.findtext(sparkle + "minimumSystemVersion") != minimum_macos:
    sys.exit(f"{feed}: expected Sparkle minimumSystemVersion {minimum_macos}")
if (channel.findtext(sparkle + "bundleIdentifier") != "com.snapclip.app"
        or item.findtext(sparkle + "version") != os.environ["APP_BUILD_NUMBER"]
        or item.findtext(sparkle + "shortVersionString") != os.environ["APP_VERSION"]
        or item.findtext(sparkle + "hardwareRequirements") != ("arm64" if arch == "arm64" else None)
        or not (item.findtext("description") or "").strip()
        or enclosure.get("url") != prefix + Path(archive).name
        or enclosure.get("length") != str(Path(archive).stat().st_size)):
    sys.exit(f"{feed}: unexpected release metadata")
print(signature)
PY
)"
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$TOOLS/sign_update" --ed-key-file - --verify "$feed"
  printf '%s\n' "$SPARKLE_PRIVATE_KEY" | "$TOOLS/sign_update" --ed-key-file - --verify "$BUILD_DIR/$archive" "$signature"
done

mv "$WORK_DIR/appcast-arm64.xml" "$WORK_DIR/appcast-x86_64.xml" "$BUILD_DIR/"
