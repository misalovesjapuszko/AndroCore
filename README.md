# AndroCore

Android 13 on iPhone and iPad. Experimental first build, based on
[indroid](https://github.com/flyingsquirrel0419/indroid).

The first milestone is booting Android 13 to its launcher and accepting touch
input without JIT. This version uses the existing ARM64 interpreter and Linux
ABI runtime. It does not yet have Twoyi-like AOT speed or optional JIT.

## Build with GitHub Actions

The **Build AndroCore IPA** workflow builds the Rust runtime, Swift app,
gfxstream renderer and MoltenVK on a macOS runner. It runs on pushes to `main`
and can be started manually from Actions. Download the **AndroCore-0.1.0**
artifact and unzip it to get `AndroCore.ipa` for your usual signing tool.
The IPA is unsigned. No Apple credentials are needed in Actions.

The **Runtime checks** workflow tests the CPU interpreter, Linux ABI kernel,
Android image installer and GPU bridge on Linux. These checks do not prove
that Android boots on a physical iPhone or iPad.

## First launch

AndroCore downloads the Android 13 ARM64 emulator image directly from Google's
Android SDK repository (about 670 MB), installs it in its app container, and
starts Android. Allow several minutes for this interpreter-based first build.
Later launches reuse the installed image and Android data.

The graphics bridge forwards Android frames to the iOS view, and the touch
bridge sends taps and swipes to Android. Physical-device validation is still
required on iPhone 15 and iPad mini 7 running iOS 27. An IPA build alone does not
establish that the launcher or touch input works on either device.

Use **Log** while starting, or the Files app under **AndroCore**, to export
`AndroCore.log` and `AndroCore.previous.log` if a start fails.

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
