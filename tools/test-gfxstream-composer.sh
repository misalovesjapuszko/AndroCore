#!/usr/bin/env bash
# Run with a Vulkan-only build: GFX_DECODERS=vulkan,composer tools/build-gfxstream.sh
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
root=${GFX_DIR:-"$HOME/gfx"}
out="$root/out"
src="$root/src/gfxstream-d047a57228332d995d36600792fa9ccc26cf8ae6"
work=$(mktemp -d "${TMPDIR:-/tmp}/indroid-composer-test.XXXXXX")
trap 'rm -rf "$work"' EXIT
"${CXX:-c++}" -std=c++17 "$repo/tools/gfxstream-composer-smoke.cpp" \
    -I"$src/host" -I"$src/host/include" -I"$out/include" -I"$out/include/aemu/host-common" \
    -L"$out/lib" -Wl,-rpath,"$out/lib" -lgfxstream_backend -laemu-base -lpthread \
    -o "$work/composer-smoke"
"$work/composer-smoke"
