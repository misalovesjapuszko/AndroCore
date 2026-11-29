//! Android EventHub's discovery contract, exercised by real ARM64 guest syscalls.
use std::process::Command;
use std::sync::{Arc, Mutex, Weak};

#[test]
fn eventhub_discovers_devices_and_receives_host_touches() {
    let root = std::path::Path::new(env!("CARGO_TARGET_TMPDIR"))
        .join(format!("evdev-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&root);
    let rom = root.join("rom");
    std::fs::create_dir_all(rom.join("bin")).unwrap();
    let cross_gcc = Command::new("aarch64-linux-gnu-gcc")
        .arg("--version")
        .output()
        .is_ok();
    let mut compiler = Command::new(if cross_gcc {
        "aarch64-linux-gnu-gcc"
    } else {
        "clang"
    });
    if !cross_gcc {
        compiler.args(["--target=aarch64-linux-gnu", "-fuse-ld=lld"]);
    }
    let result = compiler
        .args([
            "-O2",
            "-ffreestanding",
            "-fno-builtin",
            "-fno-stack-protector",
            "-nostdlib",
            "-static",
            "-Wl,-e,_start",
            "-o",
        ])
        .arg(rom.join("bin/input-test"))
        .arg(std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("tests/c/input-discovery.c"))
        .output()
        .expect("requires aarch64-linux-gnu-gcc or clang with lld");
    assert!(
        result.status.success(),
        "{}",
        String::from_utf8_lossy(&result.stderr)
    );
    let output = Arc::new(Mutex::new(Vec::new()));
    let captured = output.clone();
    let input_kernel: Arc<Mutex<Option<Weak<indroid_kernel::Kernel>>>> = Arc::new(Mutex::new(None));
    let sender = input_kernel.clone();
    let kernel = indroid_kernel::Kernel::new(indroid_kernel::Config {
        rom,
        state: root.join("state"),
        overlays: vec![],
        console: Arc::new(move |bytes| {
            captured.lock().unwrap().extend_from_slice(bytes);
            if bytes == b"INPUT_READY\n" {
                let kernel = sender
                    .lock()
                    .unwrap()
                    .as_ref()
                    .and_then(Weak::upgrade)
                    .unwrap();
                kernel.touchscreen.touch(0, 42, 100, 200);
                kernel.touchscreen.touch(0, 42, 300, 400);
                kernel.touchscreen.touch(0, -1, 0, 0);
            } else if bytes == b"HOST_CONTROLS_READY\n" {
                let kernel = sender
                    .lock()
                    .unwrap()
                    .as_ref()
                    .and_then(Weak::upgrade)
                    .unwrap();
                kernel
                    .battery
                    .update(indroid_kernel::battery::Snapshot::from_host(63, 2).unwrap());
                for code in [114, 115, 116, 158, 172, 580] {
                    kernel.keys.key(code, true);
                    kernel.keys.key(code, false);
                }
            }
        }),
    });
    *input_kernel.lock().unwrap() = Some(Arc::downgrade(&kernel));
    kernel
        .battery
        .update(indroid_kernel::battery::Snapshot::from_host(62, 1).unwrap());
    kernel
        .spawn("/bin/input-test", &["/bin/input-test"], &[])
        .unwrap();
    assert!(
        kernel.wait_idle(Some(std::time::Duration::from_secs(10))),
        "input guest timed out"
    );
    let text = String::from_utf8_lossy(&output.lock().unwrap()).into_owned();
    assert!(text.contains("INPUT_DIRECTORY_OK"), "{text}");
    assert!(text.contains("INPUT_DISCOVERY_OK"), "{text}");
    assert!(text.contains("INPUT_TOUCH_OK"), "{text}");
    assert!(text.contains("HOST_BATTERY_AND_KEYS_OK"), "{text}");
    std::fs::remove_dir_all(root).unwrap();
}
