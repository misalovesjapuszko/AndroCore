# AndroCore

Android 13 on iPhone and iPad. Experimental first build, based on
[indroid](https://github.com/flyingsquirrel0419/indroid).

The first milestone is booting Android 13 to its launcher and accepting touch
input without JIT. This version uses the existing ARM64 interpreter and Linux
ABI runtime. It does not yet have Twoyi-like AOT speed or optional JIT.

## Build with GitHub Actions

The **Build AndroCore IPA** workflow builds the Rust runtime, Swift app,
gfxstream renderer and MoltenVK on a macOS runner. It runs on pushes to `main`
and can be started manually from Actions. Download the **AndroCore-0.1.10**
artifact and unzip it to get `AndroCore.ipa` for your usual signing tool.
The IPA is unsigned. No Apple credentials are needed in Actions. The workflow
downloads and verifies the pinned Android 13 image and bundles it in the IPA;
the image is kept out of Git.

The **Runtime checks** workflow tests the CPU interpreter, Linux ABI kernel,
Android image installer and GPU bridge on Linux. It also builds the renderer
without host GLES and checks graphics setup replies, Vulkan composition,
retire fences and visible frame delivery over the shared graphics stream.
The dedicated Metal import regression checks that Android 13's shared images
use their destination image, including allocation/bind failure cleanup.
These checks do not prove
that Android boots on a physical iPhone or iPad.

## First launch

AndroCore installs the bundled Android 13 ARM64 image in its app container and
starts Android. First launch needs no ROM download or internet connection. An
activity indicator runs while the image is unpacked; installer details go to
the log. Allow several minutes for this interpreter-based first build. Later
launches reuse the installed image and Android data.

After boot, the emulator completes provisioning and disables the SDK setup app,
whose Wi-Fi step requires hardware this runtime does not expose, then opens HOME.
This also repairs existing data images stuck in the setup app's white-screen
crash loop; reinstalling or clearing Android data is unnecessary.

The IPA is roughly 650 MB because it includes the original compressed image.
The image and its temporary installation files need additional device storage.
The immutable bundled archive is retained so installation can be retried.

The graphics bridge forwards Android frames to the iOS view, and the touch
bridge sends taps and swipes through evdev devices in `/dev/input`. The ARM64
input regression checks Android's device discovery queries and host-driven
touch down, move and release events. Physical-device input still needs testing.
After installation, a native Core Chip
mark and wordmark sit on a dark canvas with a soft mint glow and a small loading
indicator while Android boots. It fades into the guest display when
Android draws its first visible frame; empty black buffers do not dismiss it.
The animation respects Reduce Motion, and **Log** stays available. There is no
timed progress bar. Bundled startup scripts are staged into app storage with
their guest execute permissions restored. If Android init exits during
startup, the app stops guest processes and shows an error. Physical-device
validation is still required on iPhone 15 and iPad mini 7 running iOS 27. An IPA build alone does not
establish that the launcher or touch input works on either device.

Use **Log** while starting, or the Files app under **AndroCore**, to export
`AndroCore.log` and `AndroCore.previous.log` if a start fails. Native renderer
and Vulkan diagnostics are included alongside Android's log output.

**Settings** in the top-left corner saves display resolution and density,
device name, optional model/manufacturer identity overrides, and switches for
Bluetooth, animations and location. Fully close and reopen AndroCore to apply saved settings;
identity overrides are staged over the image without modifying the installed ROM.
The file browser previews Android data, shared storage and ROM files read-only.
After boot, **Open website in Android** sends an HTTP(S) address to Android's
browser; browser launch errors are recorded in Log.

The floating **Android controls** button offers volume up/down, power/wake,
Home, Back and Recents, including when Android's screen is off. Android's battery
percentage and charging state follow the iPhone through the health service's
`power_supply` interface. Android polls this interface, so its display can lag
the iOS value by roughly a minute; other battery measurements are unavailable.

Later boots skip successfully applied setup and unchanged settings. Failed
settings are retried, and changed settings are applied on the next start. Frame
readback also reuses a buffer on each render thread instead of allocating a
full-screen scratch buffer every frame. These changes reduce avoidable work;
device boot-time and frame-rate improvements still need measurement.
See [the performance notes](docs/PERFORMANCE.md) for the AOT investigation.

## Source and local checks

The runtime keeps its upstream crate and C ABI names. Attribution and the
pinned base revision are in [NOTICE](NOTICE). The retained upstream overview is
[docs/UPSTREAM.md](docs/UPSTREAM.md); Android runtime details are in
[docs/NEO.md](docs/NEO.md).

```sh
cargo test --locked -p indroid-a64 -p indroid-kernel -p indroid-rom -p indroid-gpu
```

On a Mac with the Rust iOS target and graphics prerequisites, build locally:

```sh
tools/build-gfxstream-ios.sh
REQUIRE_GFXSTREAM=1 ios/build-ipa.sh
```

Licensed under [Apache-2.0](LICENSE). Android and graphics dependencies retain
their own licenses.

## App icon

The Core Chip icon is built from geometric vector shapes. The SVG sources and
1024-pixel PNG alternatives are in `ios/Branding`; the iPhone, iPad and marketing
sizes live in `ios/Assets.xcassets`. No AI image generator is used.
Regenerate them with `python3 tools/make-icons.py` (Pillow required).
