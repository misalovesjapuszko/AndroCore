import Foundation

@main
enum GuestSettingsTests {
    static func main() throws {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let rom = root.appendingPathComponent("rom")
        let bundle = root.appendingPathComponent("bundle")
        let overlay = root.appendingPathComponent("overlay")
        for path in ["system/build.prop", "vendor/build.prop", "product/build.prop"] {
            let target = rom.appendingPathComponent(path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "ro.product.model=Original\nro.product.vendor.model=Original\nro.zygote=zygote64\n".write(to: target, atomically: true, encoding: .utf8)
        }
        let bin = bundle.appendingPathComponent("common/system/bin")
        try files.createDirectory(at: bin, withIntermediateDirectories: true)
        for name in ["apexd", "iptables"] {
            try "#!/system/bin/sh\nexit 0\n".write(to: bin.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        var settings = GuestSettings()
        settings.resolution = .balanced
        settings.deviceName = "DJ's $(device); name"
        settings.spoofDevice = true
        settings.model = "Custom Phone"
        settings.disableAnimations = true
        settings.disableLocation = true
        try settings.save(to: defaults)
        let loaded = GuestSettings.load(from: defaults)
        precondition(loaded.deviceName == settings.deviceName && loaded.resolution == .balanced)
        _ = try GuestOverlay.stage(from: bundle, to: overlay)
        try loaded.stage(in: overlay, rom: rom)
        let scriptURL = overlay.appendingPathComponent("emu13/vendor/bin/androcore-user-settings")
        let script = try String(contentsOf: scriptURL)
        precondition(script.contains("cmd window size 720x1560"))
        precondition(script.contains("cmd window density 294"))
        precondition(script.contains("device_name 'DJ'\\''s $(device); name'"))
        precondition(script.contains("disable-user --user 0 com.android.bluetooth"))
        precondition(script.contains("window_animation_scale 0"))
        precondition(script.contains("secure location_mode 0"))
        // Execute the generated script with a fake Android command, so quoted
        // names must survive a real shell without command substitution.
        let command = root.appendingPathComponent("cmd")
        try "#!/bin/sh\nprintf '%s\\n' \"$@\"\n".write(to: command, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        func execute(_ script: String) throws -> (Int32, String) {
            let hostScript = root.appendingPathComponent("host-settings")
            try script.replacingOccurrences(of: "/data/local/tmp", with: root.appendingPathComponent("state").path)
                .write(to: hostScript, atomically: true, encoding: .utf8)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = [hostScript.path]
            process.environment = ProcessInfo.processInfo.environment.merging(["PATH": root.path + ":/usr/bin:/bin"]) { _, new in new }
            let output = Pipe()
            process.standardOutput = output
            try process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            return (process.terminationStatus, text)
        }
        let (status, text) = try execute(script)
        precondition(status == 0)
        precondition(text.contains("DJ's $(device); name"))
        let (warmStatus, warmText) = try execute(script)
        precondition(warmStatus == 0 && warmText.isEmpty, "Unchanged settings must not launch Android commands again")
        for path in ["system/build.prop", "vendor/build.prop", "product/build.prop"] {
            let changed = try String(contentsOf: overlay.appendingPathComponent("emu13/" + path))
            precondition(changed.contains("ro.product.model=Custom Phone\n"))
            precondition(changed.contains("ro.product.product.model=Custom Phone\n"))
            precondition(changed.contains("ro.zygote=zygote64"))
            precondition(!changed.contains("Original"))
            let original = try String(contentsOf: rom.appendingPathComponent(path))
            precondition(original.contains("ro.product.model=Original"))
        }
        // Turning spoofing off starts from pristine overlays, and restores feature defaults.
        settings.spoofDevice = false
        settings.disableAnimations = false
        settings.disableLocation = false
        settings.disableBluetooth = false
        settings.resolution = .native
        _ = try GuestOverlay.stage(from: bundle, to: overlay)
        try settings.stage(in: overlay, rom: rom)
        precondition(!files.fileExists(atPath: overlay.appendingPathComponent("emu13/system/build.prop").path))
        let restored = try String(contentsOf: scriptURL)
        precondition(restored.contains("cmd window size reset"))
        precondition(restored.contains("cmd window density 440"))
        precondition(restored.contains("enable --user 0 com.android.bluetooth"))
        precondition(restored.contains("window_animation_scale 1"))
        precondition(restored.contains("secure location_mode 3"))
        let (changedStatus, changedText) = try execute(restored)
        precondition(changedStatus == 0 && changedText.contains("440"), "Changed settings must be reapplied")
        var retry = settings
        retry.deviceName = "Retry required"
        try "#!/bin/sh\nexit 7\n".write(to: command, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        let (failedStatus, _) = try execute(retry.bootScript)
        precondition(failedStatus == 1)
        try "#!/bin/sh\nprintf '%s\\n' \"$@\"\n".write(to: command, atomically: true, encoding: .utf8)
        try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: command.path)
        let (retryStatus, retryText) = try execute(retry.bootScript)
        precondition(retryStatus == 0 && retryText.contains("Retry required"), "Failed settings must not be cached")
        for bad in ["", "\nro.product.model=Injected", "x=y", String(repeating: "a", count: 81)] {
            var invalid = settings
            invalid.deviceName = bad
            do {
                try invalid.validate()
                fatalError("Invalid settings accepted")
            } catch is GuestSettings.ValidationError { }
        }
        defaults.set(Data("broken".utf8), forKey: "guestSettings.v1")
        precondition(GuestSettings.load(from: defaults).deviceName == "AndroCore")
        print("Settings checks passed: persistence, quoting, identity isolation, reset and validation.")
    }
}
