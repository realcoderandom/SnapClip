#!/usr/bin/env bash
set +x
set -euo pipefail
cd "$(dirname "$0")/.."

# Run once on the release maintainer's Mac. Never export the key into a file,
# a command-line argument or the environment of a child process.
repo="realcoderandom/SnapClip"
account="com.snapclip.app"
command -v gh >/dev/null || { echo "Install GitHub CLI (gh) first." >&2; exit 1; }
gh auth status --hostname github.com >/dev/null 2>&1 || gh auth login --hostname github.com

# Check access to GitHub's encryption key before prompting for the signing key.
if ! gh api --hostname github.com --silent "repos/$repo/actions/secrets/public-key"; then
  echo "Cannot read the Actions encryption key. Check connectivity and Secrets: Read and write access to $repo." >&2
  exit 1
fi

expected="$(plutil -extract SUPublicEDKey raw Resources/Info.plist)"
secret="$(security find-generic-password -s https://sparkle-project.org -a "$account" -w)"
actual="$(printf '%s' "$secret" | swift -e '
    import Foundation
    import CryptoKit
    let input = FileHandle.standardInput.readDataToEndOfFile()
    guard let seed = Data(base64Encoded: input),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: seed) else { exit(1) }
    print(key.publicKey.rawRepresentation.base64EncodedString())
')"
if [[ -z "$expected" || "$expected" != "$actual" ]]; then
  echo "Keychain signing key does not match SUPublicEDKey. No secret was uploaded." >&2
  exit 1
fi
printf '%s' "$secret" | gh secret set SPARKLE_PRIVATE_KEY --app actions --repo "github.com/$repo"
unset secret
gh api --hostname github.com --silent "repos/$repo/actions/secrets/SPARKLE_PRIVATE_KEY"
echo "Configured SPARKLE_PRIVATE_KEY for $repo."
