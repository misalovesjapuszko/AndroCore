//! Replay the on-device apexd permission failure with the actual Android ROM.
use std::os::unix::fs::PermissionsExt;
use std::path::PathBuf;
use std::sync::{Arc, Mutex};
use std::time::Duration;

#[test]
#[ignore = "requires INDROID_TEST_ROM pointing at the unpacked Android 13 ROM"]
fn apexd_bootstrap_needs_restored_overlay_execute_bits() {
    let rom = PathBuf::from(std::env::var_os("INDROID_TEST_ROM").expect("INDROID_TEST_ROM"));
    let root = PathBuf::from(env!("CARGO_TARGET_TMPDIR"))
        .join(format!("overlay-bootstrap-{}", std::process::id()));
    let overlay = root.join("overlay");
    let script = overlay.join("system/bin/apexd");
    std::fs::create_dir_all(script.parent().unwrap()).unwrap();
    std::fs::copy(
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../rom-overlay/common/system/bin/apexd"),
        &script,
    )
    .unwrap();
    let output = Arc::new(Mutex::new(String::new()));
    let make_kernel = |state: &str| {
        let output = output.clone();
        indroid_kernel::Kernel::new(indroid_kernel::Config {
            rom: rom.clone(),
            state: root.join(state),
            overlays: vec![overlay.clone()],
            console: Arc::new(move |bytes| {
                output
                    .lock()
                    .unwrap()
                    .push_str(&String::from_utf8_lossy(bytes));
            }),
        })
    };
    let argv = ["/system/bin/apexd", "--bootstrap"];
    let env = ["PATH=/system/bin:/apex/com.android.runtime/bin"];
    std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o644)).unwrap();
    let denied = make_kernel("denied-state");
    assert_eq!(denied.spawn(argv[0], &argv, &env).unwrap_err(), -13);

    std::fs::set_permissions(&script, std::fs::Permissions::from_mode(0o755)).unwrap();
    let restored = make_kernel("restored-state");
    restored.spawn(argv[0], &argv, &env).unwrap();
    assert!(restored.wait_idle(Some(Duration::from_secs(30))));
    // An orphaned root process is reaped immediately, so observe the emitted
    // exit status rather than looking for a zombie in the process table.
    let text = output.lock().unwrap();
    assert!(text.contains("exited: Exited(0)"), "{text}");
    std::fs::remove_dir_all(root).unwrap();
}
