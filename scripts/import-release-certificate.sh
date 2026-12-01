#!/bin/bash
set -euo pipefail
: "${APPLE_CERTIFICATE_P12:?missing base64 PKCS#12 certificate}"
: "${APPLE_CERTIFICATE_PASSWORD:?missing PKCS#12 password}"
keychain="$RUNNER_TEMP/corvus-release.keychain-db"
password=$(openssl rand -hex 32)
certificate=$(mktemp)
trap 'rm -f "$certificate"' EXIT
printf '%s' "$APPLE_CERTIFICATE_P12" | base64 -D > "$certificate"
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 21600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$certificate" -k "$keychain" -P "$APPLE_CERTIFICATE_PASSWORD" -T /usr/bin/codesign
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain"
security list-keychains -d user -s "$keychain"
