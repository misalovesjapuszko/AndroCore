#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tools/fetch-bundled-rom.sh

if [[ "${SIMULATOR:-0}" == "1" ]]; then
  rust_target=aarch64-apple-ios-sim
  sdk=iphonesimulator
  swift_target=arm64-apple-ios15.0-simulator
  app=build/sim/AndroCore.app
else
  rust_target=aarch64-apple-ios
  sdk=iphoneos
  swift_target=arm64-apple-ios15.0
  app=build/Payload/AndroCore.app
  rm -rf build/Payload
fi

cargo build --locked --profile release-ffi -p indroid-ffi --target "$rust_target"
rm -rf "$app"
mkdir -p "$app"
xcrun -sdk "$sdk" swiftc -sdk "$(xcrun --sdk "$sdk" --show-sdk-path)" \
  -target "$swift_target" -O -import-objc-header ios/Bridging-Header.h \
  -L "target/$rust_target/release-ffi" -lindroid_ffi \
  -framework UIKit -framework QuickLook -framework Security -framework SystemConfiguration -lc++ \
  -Xlinker -rpath -Xlinker @executable_path/Frameworks \
  ios/Sources/*.swift -o "$app/AndroCore"
cp ios/Info.plist "$app/Info.plist"
cp ios/Branding/AndroCore-boot-logo.png "$app/AndroCoreLogo.png"
xcrun actool ios/Assets.xcassets --compile "$app" --platform "$sdk" \
  --minimum-deployment-target 15.0 --target-device iphone --target-device ipad \
  --app-icon AppIcon --output-partial-info-plist build/icon-info.plist
python3 - "$app/Info.plist" build/icon-info.plist <<'PY'
import plistlib
import sys
from pathlib import Path
plist = Path(sys.argv[1])
info = plistlib.loads(plist.read_bytes())
info.update(plistlib.loads(Path(sys.argv[2]).read_bytes()))
plist.write_bytes(plistlib.dumps(info))
PY
# indroid neo: our patches layered over the Android ROM.
cp -Rp rom-overlay "$app/rom-overlay"
mkdir -p "$app/Licenses"
cp LICENSE NOTICE "$app/Licenses/"
cp build/rom/NOTICE-Android13.txt "$app/Licenses/"
cp build/rom/Android13.zip "$app/Android13.zip"
# GPU: gfxstream renderer + MoltenVK (tools/build-gfxstream-ios.sh). Device builds only.
# REQUIRE_GFXSTREAM=1 (CI) turns a missing renderer into an error instead of a display-less app.
gfx_out=${GFX_DIR:-build/gfx-ios}/out
if [[ "${SIMULATOR:-0}" != "1" ]]; then
  if [[ -f "$gfx_out/lib/libgfxstream_backend.dylib" ]]; then
    mkdir -p "$app/Frameworks"
    cp "$gfx_out/lib/libgfxstream_backend.dylib" "$app/Frameworks/"
    cp -R "$gfx_out/Frameworks/MoltenVK.framework" "$app/Frameworks/"
    tools/verify-ios-bundle.sh "$app"
  elif [[ "${REQUIRE_GFXSTREAM:-0}" == "1" ]]; then
    echo "error: $gfx_out/lib/libgfxstream_backend.dylib missing; run tools/build-gfxstream-ios.sh" >&2
    exit 1
  fi
fi
printf 'APPL????' > "$app/PkgInfo"
if [[ "${SIMULATOR:-0}" != "1" ]]; then
  rm -f build/AndroCore.ipa
  (cd build && zip -qry AndroCore.ipa Payload)
fi
