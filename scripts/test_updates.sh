#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

# Exercise the release path without the Keychain, production assets or CI secrets.
OUTPUT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/SnapClip-updates.XXXXXXXX")"
trap 'rm -rf "$OUTPUT_DIR"' EXIT
export OUTPUT_DIR APP_VERSION=1.2.3 APP_BUILD_NUMBER=123 SIGN_IDENTITY=-
unset SPARKLE_FEED_URL SPARKLE_DOWNLOAD_URL_PREFIX SPARKLE_PRIVATE_KEY
read -r SPARKLE_PUBLIC_ED_KEY test_key < <(swift -e '
    import CryptoKit
    let key = Curve25519.Signing.PrivateKey()
    print(key.publicKey.rawRepresentation.base64EncodedString(), key.rawRepresentation.base64EncodedString())
')
export SPARKLE_PUBLIC_ED_KEY
for arch in arm64 x86_64; do
  ./scripts/package_dmg.sh "$arch" "$APP_VERSION"
done
printf '%s\n' 'SnapClip update test · 测试 < & >' > "$OUTPUT_DIR/release-notes.txt"
SPARKLE_PRIVATE_KEY="$test_key" ./scripts/generate_appcasts.sh

# A different key must not produce publishable feeds.
if SPARKLE_PRIVATE_KEY="$(openssl rand -base64 32)" ./scripts/generate_appcasts.sh > "$OUTPUT_DIR/mismatch.log" 2>&1; then
  echo "Error: Mismatched signing key accepted." >&2
  exit 1
fi
grep -q 'SUPublicEDKey' "$OUTPUT_DIR/mismatch.log" || {
  echo "Error: Failed for a reason other than a mismatched signing key." >&2
  exit 1
}
echo "Verified both signed appcasts, DMGs and mismatched-key rejection."
