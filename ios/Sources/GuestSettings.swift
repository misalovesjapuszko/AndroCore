import Foundation

struct GuestSettings: Codable {
    enum Resolution: String, Codable, CaseIterable {
        case native, balanced, performance
        var title: String {
            switch self {
            case .native: return "Native · 1080 × 2340"
            case .balanced: return "Balanced · 720 × 1560"
            case .performance: return "Performance · 540 × 1170"
            }
        }
        var size: String {
            switch self {
            case .native: return "reset"
            case .balanced: return "720x1560"
            case .performance: return "540x1170"
            }
        }
        var automaticDensity: Int {
            switch self {
            case .native: return 440
            case .balanced: return 294
            case .performance: return 220
            }
        }
    }

    var resolution: Resolution = .native
    var density = 0
    var deviceName = "AndroCore"
    var spoofDevice = false
    var model = "AndroCore Phone"
    var manufacturer = "AndroCore"
    var brand = "AndroCore"
    var device = "androcore"
    var disableBluetooth = true
    var disableAnimations = false
    var disableLocation = false

    static func load(from defaults: UserDefaults = .standard) -> GuestSettings {
        guard let data = defaults.data(forKey: "guestSettings.v1"),
              let settings = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        do {
            try settings.validate()
            return settings
        } catch { return Self() }
    }

    func save(to defaults: UserDefaults = .standard) throws {
        try validate()
        defaults.set(try JSONEncoder().encode(self), forKey: "guestSettings.v1")
    }

    func validate() throws {
        guard [0, 240, 320, 440, 560].contains(density) else {
            throw ValidationError(message: "Choose one of the available display densities.")
        }
        let fields = spoofDevice ? [deviceName, model, manufacturer, brand, device] : [deviceName]
        for value in fields {
            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  value.utf8.count <= 80,
                  !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }),
                  !value.contains("=") else {
                throw ValidationError(message: "Use a short, nonempty name without line breaks or equals signs.")
            }
        }
    }

    struct ValidationError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Stage over the ROM on every launch; saved changes never mutate the image.
    func stage(in overlay: URL, rom: URL) throws {
        try validate()
        let files = FileManager.default
        let script = overlay.appendingPathComponent("emu13/vendor/bin/androcore-user-settings")
        try files.createDirectory(at: script.deletingLastPathComponent(), withIntermediateDirectories: true)
        try bootScript.write(to: script, atomically: true, encoding: .utf8)
        // init invokes the script through sh, so iOS execute-bit stripping is harmless.
        if spoofDevice {
            let identity = ["model": model, "manufacturer": manufacturer, "brand": brand,
                            "device": device, "name": device]
            let paths = ["system/build.prop", "vendor/build.prop", "product/build.prop",
                         "system_ext/build.prop", "odm/etc/build.prop"]
            for path in paths {
                let target = overlay.appendingPathComponent("emu13/" + path)
                let source = files.fileExists(atPath: target.path) ? target : rom.appendingPathComponent(path)
                guard files.fileExists(atPath: source.path) else { continue }
                var props = try String(contentsOf: source, encoding: .utf8)
                let keys = Set(identity.keys.flatMap { field in
                    (["ro.product.\(field)"] + ["system", "vendor", "product", "odm", "system_ext"].map {
                        "ro.product.\($0).\(field)"
                    })
                })
                props = props.components(separatedBy: .newlines).filter { line in
                    let key = line.split(separator: "=", maxSplits: 1).first.map(String.init) ?? ""
                    return !keys.contains(key.trimmingCharacters(in: .whitespaces))
                }.joined(separator: "\n")
                props += "\n# AndroCore device identity\n"
                for field in identity.keys.sorted() {
                    for prefix in ["ro.product"] + ["system", "vendor", "product", "odm", "system_ext"].map({ "ro.product.\($0)" }) {
                        props += "\(prefix).\(field)=\(identity[field]!)\n"
                    }
                }
                try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try props.write(to: target, atomically: true, encoding: .utf8)
            }
        }
    }

    var bootScript: String {
        var commands = [
            "cmd window size \(resolution.size)",
            "cmd window density \(density == 0 ? resolution.automaticDensity : density)",
            "cmd settings put global device_name \(Self.shellQuote(deviceName))",
            "cmd settings --user 0 put system status_bar_show_battery_percent 1",
        ]
        if disableBluetooth {
            commands += ["cmd settings put global bluetooth_on 0",
                         "cmd package disable-user --user 0 com.android.bluetooth"]
        } else {
            commands += ["cmd package enable --user 0 com.android.bluetooth"]
        }
        for key in ["window_animation_scale", "transition_animation_scale", "animator_duration_scale"] {
            commands.append("cmd settings put global \(key) \(disableAnimations ? "0" : "1")")
        }
        commands.append("cmd settings --user 0 put secure location_mode \(disableLocation ? "0" : "3")")
        let signature = Data(commands.joined(separator: "\n").utf8).base64EncodedString()
        return """
        #!/system/bin/sh
        marker=/data/local/tmp/androcore-settings-v1
        expected='\(signature)'
        applied=''
        if [ -f "$marker" ]; then IFS= read -r applied < "$marker"; fi
        if [ "$applied" = "$expected" ]; then exit 0; fi
        failed=0
        \(commands.map { "\($0) || failed=1" }.joined(separator: "\n"))
        if [ "$failed" = 0 ]; then
            mkdir -p /data/local/tmp || exit 1
            printf '%s\\n' "$expected" > "$marker" || exit 1
        fi
        exit $failed

        """
    }
}
