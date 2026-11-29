# Performance work

## Twoyi investigation — 30 November 2026

[Twoyi's official explanation](https://twoyi.app/) reports Android 13 starting
in 1.68–1.74 seconds on an iPad mini with A17 Pro, across six runs. It attributes
its execution speed to build-time translation of Android system code to native
ARM64, an interpreter for remaining code, and a runtime providing Linux kernel
interfaces. The first launch also prepares the system. These are the project's
reported results, not measurements made with AndroCore or an independently
verified description of Twoyi's implementation.

AndroCore already provides Linux ABI interfaces in-process, but boots Android
through its ARM64 interpreter. Its existing ROM-page AOT generator is an
experimental opt-in path; no translated system modules are enabled in the IPA.
Matching Twoyi calls for a separate AOT project, including guest memory and
register conventions, Linux syscall transitions, signals, code identity checks,
fallback execution and a reproducible translated system build. Reducing a
loading animation or changing a setting does not provide that execution path.

## Implemented in 0.1.10

- Cache completed provisioning in Android's data directory.
- Fingerprint the generated settings commands, skip unchanged commands on later
  boots, and cache only successful runs. Changes and failures trigger execution.
- Reuse the renderer's per-thread capture buffer. The composed frame is still
  read back and delivered, preserving the final frame of an animation.
- Present host battery data as sysfs files read by the existing Android health
  service, without a recurring guest shell or command-launch process.

## Validation and remaining measurements

The shell tests check that warm provisioning skips setup commands. Swift tests
exercise unchanged, changed and failed settings. ARM64 guest tests cover battery
reads after a host update and hardware key press/release delivery. CI's real
Vulkan graphics-stream test checks frame delivery after the capture change.

No iPhone speedup is claimed without device measurements. Compare five starts
on the same device and unchanged Android data, recording app-open to first frame
and to the home screen separately. For rendering, compare the same scrolling
workload and resolution. The remaining large execution cost is the interpreter;
readback and guest service startup should also be profiled before expanding AOT.
