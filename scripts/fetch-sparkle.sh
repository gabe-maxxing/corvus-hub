#!/bin/bash
set -euo pipefail

version=2.10.1
digest=1a856d2a9edb8e628de88121d7be04cf0e2167f8641650b78fca00b14244cf27
destination="${1:?usage: fetch-sparkle.sh destination}"
mkdir -p "$destination"
archive="$destination/Sparkle-$version.tar.xz"
curl --fail --location --retry 3 --silent --show-error \
    "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" -o "$archive"
printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c -
tar -xf "$archive" -C "$destination"
