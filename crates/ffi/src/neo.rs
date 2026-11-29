//! C API for indroid neo (real Android): install a ROM, boot it, stream the
//! console/logcat, receive display frames, inject touches.

use std::ffi::{c_char, c_void, CStr};
use std::sync::{Arc, Mutex};

/// Line-oriented text callback (console output, logcat, progress).
pub type NeoTextFn = extern "C" fn(ctx: *mut c_void, text: *const u8, len: usize);

struct Sink(NeoTextFn, usize);
unsafe impl Send for Sink {}
unsafe impl Sync for Sink {}

/// Display frame callback: tightly packed RGBA8, `width * height * 4` bytes,
/// valid only during the call. Runs on a renderer thread.
pub type NeoFrameFn = extern "C" fn(ctx: *mut c_void, width: u32, height: u32, rgba: *const u8);

/// Registers the display sink. Call before `indroid_neo_boot`.
#[no_mangle]
pub extern "C" fn indroid_neo_set_frame_callback(frame: Option<NeoFrameFn>, ctx: *mut c_void) {
    indroid_gpu::set_frame_sink(frame.map(|f| (f, ctx)));
}

static KERNEL: Mutex<Option<Arc<indroid_kernel::Kernel>>> = Mutex::new(None);
static BATTERY: Mutex<indroid_kernel::battery::Snapshot> =
    Mutex::new(indroid_kernel::battery::Snapshot::UNKNOWN);

/// Mirror host battery data before boot and while Android is running.
#[no_mangle]
pub extern "C" fn indroid_neo_set_battery(level: i32, state: i32) -> i32 {
    let Some(snapshot) = indroid_kernel::battery::Snapshot::from_host(level, state) else {
        return -22;
    };
    *BATTERY.lock().unwrap() = snapshot;
    if let Some(kernel) = KERNEL.lock().unwrap().clone() {
        kernel.battery.update(snapshot);
    }
    0
}

fn allowed_key(code: i32) -> Option<u16> {
    use indroid_kernel::input::*;
    let code = u16::try_from(code).ok()?;
    [
        KEY_BACK,
        KEY_HOMEPAGE,
        KEY_APPSELECT,
        KEY_POWER,
        KEY_VOLUMEUP,
        KEY_VOLUMEDOWN,
    ]
    .contains(&code)
    .then_some(code)
}

/// Linux evdev key events for guest hardware/navigation controls.
#[no_mangle]
pub extern "C" fn indroid_neo_key(code: i32, down: i32) -> i32 {
    let Some(code) = allowed_key(code) else {
        return -22;
    };
    if down != 0 && down != 1 {
        return -22;
    }
    let Some(kernel) = KERNEL.lock().unwrap().clone() else {
        return -19;
    };
    kernel.keys.key(code, down != 0);
    0
}

fn browser_command(url: &str) -> Option<String> {
    if !(url.starts_with("https://") || url.starts_with("http://"))
        || url.len() > 8192
        || url.chars().any(char::is_control)
        || url.split_once("://")?.1.is_empty()
    {
        return None;
    }
    let quoted = url.replace('\'', "'\\''");
    Some(format!(
        "/system/bin/am start --user 0 -a android.intent.action.VIEW -d '{quoted}'"
    ))
}

/// Send a website to Android. Process output uses the existing console/log sink.
///
/// # Safety
/// `url` must be null or point to a NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn indroid_neo_open_url(url: *const c_char) -> i32 {
    if url.is_null() {
        return -22;
    }
    let Ok(url) = CStr::from_ptr(url).to_str() else {
        return -22;
    };
    let Some(command) = browser_command(url) else {
        return -22;
    };
    let Some(kernel) = KERNEL.lock().unwrap().clone() else {
        return -19;
    };
    kernel
        .spawn(
            "/system/bin/sh",
            &["sh", "-c", &command],
            &["PATH=/system/bin:/apex/com.android.runtime/bin"],
        )
        .unwrap_or_else(|errno| errno as i32)
}

/// Whether Android's init process is still running (a reboot/exit is a failed boot).
#[no_mangle]
pub extern "C" fn indroid_neo_boot_alive() -> i32 {
    let kernel = KERNEL.lock().unwrap().clone();
    let Some(kernel) = kernel else { return 0 };
    let init = kernel.procs.lock().get(&1).cloned();
    i32::from(init.is_some_and(|process| {
        !process.dying.load(std::sync::atomic::Ordering::Relaxed) && process.exit.lock().is_none()
    }))
}

/// Stop guest processes after a failed startup. Keep the renderer alive until
/// app exit: in-flight GPU callbacks may still hold references to it.
#[no_mangle]
pub extern "C" fn indroid_neo_stop() {
    let kernel = KERNEL.lock().unwrap().clone();
    if let Some(kernel) = kernel {
        let processes: Vec<_> = kernel.procs.lock().values().cloned().collect();
        for process in processes {
            kernel.exit_group(
                &process,
                indroid_kernel::task::ExitStatus::Signaled(indroid_kernel::task::SIGKILL, false),
            );
        }
    }
}

unsafe fn path(p: *const c_char) -> Option<std::path::PathBuf> {
    if p.is_null() {
        return None;
    }
    Some(CStr::from_ptr(p).to_string_lossy().into_owned().into())
}

/// Installs the system image zip at `zip` into `out` (blocking; run it on a
/// background thread). Returns 0 on success.
///
/// # Safety
/// Paths must be NUL-terminated UTF-8.
#[no_mangle]
pub unsafe extern "C" fn indroid_neo_install(
    zip: *const c_char,
    out: *const c_char,
    work: *const c_char,
    progress: NeoTextFn,
    ctx: *mut c_void,
) -> i32 {
    let (Some(zip), Some(out), Some(work)) = (path(zip), path(out), path(work)) else {
        return -1;
    };
    let mut cb = |m: &str| progress(ctx, m.as_ptr(), m.len());
    let r = indroid_rom::install(&zip, &out, &work, &mut cb);
    let _ = std::fs::remove_dir_all(&work);
    match r {
        Ok(()) => 0,
        Err(e) => {
            let m = format!("install failed: {e}");
            progress(ctx, m.as_ptr(), m.len());
            1
        }
    }
}

/// Boots `/system/bin/init second_stage` from the ROM at `rom` with writable
/// state (data, tmpfs) under `state`. Console and logcat lines go to `log`.
/// Returns 0 if init started.
///
/// # Safety
/// Paths must be NUL-terminated UTF-8; `log` must stay valid while running.
#[no_mangle]
pub unsafe extern "C" fn indroid_neo_boot(
    rom: *const c_char,
    state: *const c_char,
    overlays: *const c_char,
    cmdline: *const c_char,
    log: NeoTextFn,
    ctx: *mut c_void,
) -> i32 {
    let (Some(rom), Some(state)) = (path(rom), path(state)) else {
        return -1;
    };
    let nofile = indroid_kernel::raise_nofile_limit();
    // ':'-separated overlay directories (first wins), e.g. the app bundle's
    // rom-overlay/emu13:rom-overlay/common.
    let overlays: Vec<std::path::PathBuf> = path(overlays)
        .map(|p| {
            p.to_string_lossy()
                .split(':')
                .filter(|s| !s.is_empty())
                .map(Into::into)
                .collect()
        })
        .unwrap_or_default();
    if let Some(c) = path(cmdline) {
        std::env::set_var("INDROID_CMDLINE", c);
    }
    // Mirror logcat into the console sink.
    std::env::set_var("INDROID_LOGCAT", "1");
    let sink = Arc::new(Sink(log, ctx as usize));
    {
        let m = format!("[app] open-file limit raised to {nofile}\n");
        (sink.0)(ctx, m.as_ptr(), m.len());
    }
    let s2 = sink.clone();
    let k = indroid_kernel::Kernel::new(indroid_kernel::Config {
        rom,
        state,
        overlays,
        console: Arc::new(move |b: &[u8]| (s2.0)(s2.1 as *mut c_void, b.as_ptr(), b.len())),
    });
    k.battery.update(*BATTERY.lock().unwrap());
    // GPU: gfxstream backend library (INDROID_GFXSTREAM), e.g. from the app bundle.
    if let Some(lib) = std::env::var_os("INDROID_GFXSTREAM") {
        match indroid_gpu::KernelBackend::load(std::path::Path::new(&lib)) {
            Ok(backend) => k.set_gpu_backend(Some(backend)),
            Err(e) => {
                let m = format!("gpu: gfxstream unavailable ({e}); no display\n");
                (sink.0)(ctx, m.as_ptr(), m.len());
            }
        }
    }
    let r = k.spawn(
        "/system/bin/init",
        &["/system/bin/init", "second_stage"],
        &[],
    );
    *KERNEL.lock().unwrap() = Some(k);
    match r {
        Ok(_) => 0,
        Err(e) => {
            let m = format!("init failed to start: errno {}\n", -e);
            (sink.0)(ctx, m.as_ptr(), m.len());
            1
        }
    }
}

/// Touchscreen input in screen pixels (1080x2340 device space); id < 0 lifts.
#[no_mangle]
pub extern "C" fn indroid_neo_touch(slot: i32, id: i32, x: i32, y: i32) {
    if let Some(k) = KERNEL.lock().unwrap().as_ref() {
        k.touchscreen.touch(slot, id, x, y);
    }
}

/// Guest instructions executed so far (for a status display).
#[no_mangle]
pub extern "C" fn indroid_neo_instructions() -> u64 {
    KERNEL
        .lock()
        .unwrap()
        .as_ref()
        .map(|k| k.insns.load(std::sync::atomic::Ordering::Relaxed))
        .unwrap_or(0)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    use std::time::{Duration, SystemTime, UNIX_EPOCH};

    #[test]
    fn host_bridge_rejects_invalid_battery_and_keys() {
        for code in [114, 115, 116, 158, 172, 580] {
            assert_eq!(allowed_key(code), Some(code as u16));
        }
        for code in [-1, 0, 65536, 114 + 65536] {
            assert!(allowed_key(code).is_none());
        }
        assert_eq!(indroid_neo_key(-1, 1), -22);
        assert_eq!(indroid_neo_key(116, 2), -22);
        assert_eq!(indroid_neo_set_battery(101, 2), -22);
        assert_eq!(indroid_neo_set_battery(50, 9), -22);
    }

    #[test]
    fn browser_urls_are_quoted_and_non_web_schemes_are_rejected() {
        assert_eq!(
            browser_command("https://example.com/?q=';$(touch /tmp/nope);'"),
            Some("/system/bin/am start --user 0 -a android.intent.action.VIEW -d 'https://example.com/?q='\\'';$(touch /tmp/nope);'\\'''".into())
        );
        for url in [
            "file:///data/system",
            "javascript:alert(1)",
            "http://",
            "https://example.com/\nreboot",
        ] {
            assert!(browser_command(url).is_none(), "{url:?}");
        }
        assert!(browser_command("http://example.com").is_some());
        assert_eq!(unsafe { indroid_neo_open_url(std::ptr::null()) }, -22);
    }

    #[test]
    fn failed_init_is_reported_and_guest_threads_stop() {
        let root = std::env::temp_dir().join(format!(
            "androcore-boot-test-{}-{}",
            std::process::id(),
            SystemTime::now()
                .duration_since(UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let rom = root.join("rom");
        std::fs::create_dir_all(rom.join("system/bin")).unwrap();
        // A static ARM64 Linux ELF whose sole instruction is `b .`.
        let mut elf = vec![0u8; 124];
        elf[..7].copy_from_slice(b"\x7fELF\x02\x01\x01");
        for (offset, value) in [(16, 2u16), (18, 183), (52, 64), (54, 56), (56, 1)] {
            elf[offset..offset + 2].copy_from_slice(&value.to_le_bytes());
        }
        for (offset, value) in [(20, 1u32), (64, 1), (68, 5), (120, 0x14000000)] {
            elf[offset..offset + 4].copy_from_slice(&value.to_le_bytes());
        }
        for (offset, value) in [
            (24, 0x400078u64),
            (32, 64),
            (80, 0x400000),
            (88, 0x400000),
            (96, 124),
            (104, 124),
            (112, 4096),
        ] {
            elf[offset..offset + 8].copy_from_slice(&value.to_le_bytes());
        }
        let program = rom.join("system/bin/init");
        std::fs::write(&program, elf).unwrap();
        std::fs::set_permissions(&program, std::fs::Permissions::from_mode(0o755)).unwrap();
        let kernel = indroid_kernel::Kernel::new(indroid_kernel::Config {
            rom,
            state: root.join("state"),
            overlays: vec![],
            console: Arc::new(|_| {}),
        });
        let init_pid = kernel.spawn("/system/bin/init", &["init"], &[]).unwrap();
        assert_eq!(init_pid, 1);
        kernel.spawn("/system/bin/init", &["worker"], &[]).unwrap();
        *KERNEL.lock().unwrap() = Some(kernel.clone());
        assert_eq!(indroid_neo_boot_alive(), 1);
        let init = kernel.procs.lock().get(&init_pid).cloned().unwrap();
        kernel.exit_group(&init, indroid_kernel::task::ExitStatus::Exited(1));
        assert_eq!(indroid_neo_boot_alive(), 0);
        indroid_neo_stop();
        assert!(kernel.wait_idle(Some(Duration::from_secs(3))));
        KERNEL.lock().unwrap().take();
        std::fs::remove_dir_all(root).unwrap();
    }
}
