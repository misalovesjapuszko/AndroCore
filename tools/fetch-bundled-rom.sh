#!/usr/bin/env bash
# Fetch the pinned Android 13 archive used by the first-launch installer.
set -euo pipefail
cd "$(dirname "$0")/.."
source ios/Android13-image.env
archive=build/rom/Android13.zip
mkdir -p build/rom
valid() {
    [[ -f "$archive" ]] && echo "$ANDROID13_SHA256  $archive" | shasum -a 256 -c - >/dev/null 2>&1
}
if ! valid; then
    partial="$archive.part"
    trap 'rm -f "$partial"' EXIT
    curl --fail --location --retry 2 --connect-timeout 20 --max-time 1200 \
        --output "$partial" "$ANDROID13_URL"
    echo "$ANDROID13_SHA256  $partial" | shasum -a 256 -c -
    mv "$partial" "$archive"
fi
unzip -p "$archive" arm64-v8a/NOTICE.txt > build/rom/NOTICE-Android13.txt
echo "Android 13 archive verified."
