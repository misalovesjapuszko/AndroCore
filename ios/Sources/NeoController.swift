import UIKit
import os
import Darwin

/// AndroCore: Android 13 (arm64) starts the moment the app opens. The first launch
/// installs the system image bundled in the IPA;
/// every launch after that boots straight away. There is nothing to tap: the
/// launch screen leads to local installation or the Core Chip animation, then
/// to Android's own display once it produces visible content.
final class NeoController: UIViewController {
    private let fm = FileManager.default
    private var timer: Timer?
    private let display = DisplayView()
    private let splash = UIView()
    private let bootSplash = BootSplashView()
    private let statusStack = UIStackView()
    private let activity = UIActivityIndicatorView(style: .medium)
    private let status = UILabel()
    private let retryButton = UIButton(type: .system)
    private let logButton = UIButton(type: .system)
    private let settingsButton = UIButton(type: .system)
    private let controlsButton = GuestControlsButton()
    private var framePending = false
    private var latestFrame: (Int, Int, Data)?
    private let frameLock = NSLock()
    private var sawFrame = false
    private var showingGuestDisplay = false
    private var androidReady = false

    private var base: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("neo", isDirectory: true) }
    private var rom: URL { base.appendingPathComponent("rom13", isDirectory: true) }
    private var state: URL { base.appendingPathComponent("state13", isDirectory: true) }
    private var romReady: Bool { fm.fileExists(atPath: rom.appendingPathComponent("system/bin/init").path) }

    // Android's screen is portrait and fills the display: hide system chrome once it shows.
    override var prefersStatusBarHidden: Bool { showingGuestDisplay }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override var prefersHomeIndicatorAutoHidden: Bool { showingGuestDisplay }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Match the named launch-screen color in both appearance modes.
        view.backgroundColor = BootSplashView.canvasColor
        display.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(display)

        splash.backgroundColor = BootSplashView.canvasColor
        splash.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(splash)
        bootSplash.translatesAutoresizingMaskIntoConstraints = false
        bootSplash.isHidden = true
        splash.addSubview(bootSplash)

        status.font = .preferredFont(forTextStyle: .footnote)
        status.adjustsFontForContentSizeCategory = true
        status.textColor = UIColor.white.withAlphaComponent(0.6)
        status.textAlignment = .center
        status.numberOfLines = 0
        status.accessibilityTraits = .updatesFrequently

        var retry = UIButton.Configuration.filled()
        retry.title = "Try Again"
        retry.cornerStyle = .capsule
        retry.baseBackgroundColor = BootSplashView.accentColor
        retry.baseForegroundColor = BootSplashView.canvasColor
        retryButton.configuration = retry
        retryButton.isHidden = true
        retryButton.addTarget(self, action: #selector(retryTapped), for: .touchUpInside)

        // Always available: the log is how a stuck or failed start gets diagnosed.
        var logConfig = UIButton.Configuration.plain()
        logConfig.title = "Log"
        logConfig.image = UIImage(systemName: "doc.text")
        logConfig.imagePadding = 6
        logConfig.baseForegroundColor = UIColor.white.withAlphaComponent(0.5)
        logConfig.background.backgroundColor = BootSplashView.canvasColor.withAlphaComponent(0.8)
        logConfig.background.cornerRadius = 14
        logButton.configuration = logConfig
        logButton.translatesAutoresizingMaskIntoConstraints = false
        logButton.addTarget(self, action: #selector(showLog), for: .touchUpInside)
        view.addSubview(logButton)

        var settingsConfig = logConfig
        settingsConfig.title = "Settings"
        settingsConfig.image = UIImage(systemName: "gearshape")
        settingsButton.configuration = settingsConfig
        settingsButton.translatesAutoresizingMaskIntoConstraints = false
        settingsButton.addTarget(self, action: #selector(showSettings), for: .touchUpInside)
        view.addSubview(settingsButton)

        controlsButton.isHidden = true
        controlsButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controlsButton)
        UIDevice.current.isBatteryMonitoringEnabled = true
        for name in [UIDevice.batteryLevelDidChangeNotification, UIDevice.batteryStateDidChangeNotification,
                     UIApplication.didBecomeActiveNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(reportBattery), name: name, object: nil)
        }
        reportBattery()

        activity.hidesWhenStopped = true
        activity.color = BootSplashView.accentColor
        let stack = statusStack
        for item in [status, activity, retryButton] { stack.addArrangedSubview(item) }
        stack.axis = .vertical
        stack.alignment = .center
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        splash.addSubview(stack)

        NSLayoutConstraint.activate([
            display.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            display.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            display.topAnchor.constraint(equalTo: view.topAnchor),
            display.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            splash.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            splash.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            splash.topAnchor.constraint(equalTo: view.topAnchor),
            splash.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            bootSplash.leadingAnchor.constraint(equalTo: splash.leadingAnchor),
            bootSplash.trailingAnchor.constraint(equalTo: splash.trailingAnchor),
            bootSplash.topAnchor.constraint(equalTo: splash.topAnchor),
            bootSplash.bottomAnchor.constraint(equalTo: splash.bottomAnchor),
            stack.centerXAnchor.constraint(equalTo: splash.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: splash.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: splash.layoutMarginsGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: splash.layoutMarginsGuide.trailingAnchor, constant: -16),
            retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            logButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            logButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            logButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            settingsButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            settingsButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            settingsButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            controlsButton.widthAnchor.constraint(equalToConstant: 48),
            controlsButton.heightAnchor.constraint(equalToConstant: 48),
            controlsButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            controlsButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
    }

    private var started = false
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !started else { return }
        started = true
        start()
    }

    private func start() {
        retryButton.isHidden = true
        LogStore.shared.append("[app] start: ROM \(romReady ? "installed" : "missing")\n")
        if romReady { boot() } else { installBundledROM() }
    }

    @objc private func retryTapped() { start() }

    @objc private func reportBattery() {
        let device = UIDevice.current
        let level: Int32 = device.batteryLevel < 0 ? -1 : Int32((device.batteryLevel * 100).rounded())
        let state: Int32
        switch device.batteryState {
        case .unplugged: state = 1
        case .charging: state = 2
        case .full: state = 3
        default: state = 0
        }
        _ = indroid_neo_set_battery(level, state)
    }

    /// Console and logcat: selectable, copyable, shareable as a file.
    @objc private func showLog() {
        present(UINavigationController(rootViewController: LogController()), animated: true)
    }

    @objc private func showSettings() {
        let settings = SettingsController(rom: rom, state: state) { [weak self] url, completion in
            guard let self, self.androidReady else {
                completion("Android is still starting. Try again after the home screen appears.")
                return
            }
            DispatchQueue.global(qos: .userInitiated).async {
                let result = url.absoluteString.withCString { indroid_neo_open_url($0) }
                DispatchQueue.main.async {
                    completion(result > 0 ? nil : "Android couldn’t accept the request. Open Log for details.")
                }
            }
        }
        let navigation = UINavigationController(rootViewController: settings)
        navigation.overrideUserInterfaceStyle = .dark
        navigation.view.tintColor = BootSplashView.accentColor
        present(navigation, animated: true)
    }

    private func fail(_ message: String) {
        timer?.invalidate()
        activity.stopAnimating()
        bootSplash.stop()
        bootSplash.isHidden = true
        statusStack.isHidden = false
        showingGuestDisplay = false
        controlsButton.isHidden = true
        splash.isHidden = false
        splash.alpha = 1
        status.text = message
        retryButton.isHidden = false
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        LogStore.shared.append("[app] \(message)\n")
    }

    /// Called on a renderer thread for every composed frame. Copies the pixels
    /// and keeps only the newest one so a slow main thread never builds a backlog.
    fileprivate func deliver(width: Int, height: Int, rgba: UnsafePointer<UInt8>) {
        let data = Data(bytes: rgba, count: width * height * 4)
        frameLock.lock()
        latestFrame = (width, height, data)
        let schedule = !framePending
        framePending = true
        frameLock.unlock()
        guard schedule else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.frameLock.lock()
            let frame = self.latestFrame
            self.latestFrame = nil
            self.framePending = false
            self.frameLock.unlock()
            guard let (w, h, data) = frame else { return }
            if !self.sawFrame && !FrameVisibility.hasContent(data) { return }
            guard let provider = CGDataProvider(data: data as CFData),
                  let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                      provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return }
            self.display.show(image)
            if !self.sawFrame {
                self.sawFrame = true
                self.timer?.invalidate()
                self.append("[display] first guest frame: \(w)x\(h)\n")
                UIView.animate(withDuration: 0.25, animations: { self.splash.alpha = 0 }) { _ in
                    self.splash.isHidden = true
                    self.bootSplash.stop()
                }
            }
        }
    }

    private func append(_ s: String) {
        LogStore.shared.append(s)
        // init's completion line survives builds where service stdout is not
        // forwarded, so browser readiness must not depend only on shell echo.
        let setupExited = s.contains("Service 'androcore-provision'") && s.contains("exited with status 0")
        if s.contains("[boot] emulator setup complete; HOME requested") || setupExited {
            DispatchQueue.main.async { [weak self] in
                self?.androidReady = true
                self?.controlsButton.isHidden = false
            }
        }
    }

    private func installBundledROM() {
        guard let zip = Bundle.main.url(forResource: "Android13", withExtension: "zip") else {
            fail("This build is missing Android 13. Install the full AndroCore IPA.")
            return
        }
        timer?.invalidate()
        status.text = "Installing bundled Android 13…"
        activity.startAnimating()
        append("[install] using bundled Android13.zip; no download required\n")
        DispatchQueue.global(qos: .userInitiated).async { self.install(zip) }
    }

    private func install(_ zip: URL) {
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        let rc = indroid_neo_install(zip.path, rom.path, base.appendingPathComponent("work").path, { ctx, text, len in
            guard let ctx, let text else { return }
            let me = Unmanaged<NeoController>.fromOpaque(ctx).takeUnretainedValue()
            let s = String(decoding: UnsafeBufferPointer(start: text, count: len), as: UTF8.self)
            me.append("[install] \(s)\n")
        }, ctx)
        DispatchQueue.main.async {
            if rc == 0 { self.boot() } else { self.fail("Couldn’t install Android.") }
        }
    }

    private func boot() {
        activity.stopAnimating()
        showingGuestDisplay = true
        statusStack.isHidden = true
        bootSplash.isHidden = false
        splash.isHidden = false
        splash.alpha = 1
        bootSplash.start()
        setNeedsStatusBarAppearanceUpdate()
        setNeedsUpdateOfHomeIndicatorAutoHidden()
        append("[display] Core Chip animation active; waiting for Android's first visible frame\n")
        let overlay: URL
        do {
            guard let bundled = Bundle.main.url(forResource: "rom-overlay", withExtension: nil) else {
                fail("This build is missing Android startup files.")
                return
            }
            overlay = try GuestOverlay.stage(from: bundled, to: base.appendingPathComponent("overlay"))
            try GuestSettings.load().stage(in: overlay, rom: rom)
            append("[boot] startup scripts staged with executable guest permissions\n")
        } catch {
            append("[boot] startup-file preparation failed: \(error.localizedDescription)\n")
            fail("Couldn’t prepare Android startup files. Open Log for details.")
            return
        }
        let overlays = [overlay.appendingPathComponent("emu13").path, overlay.appendingPathComponent("common").path].joined(separator: ":")
        try? fm.createDirectory(at: state, withIntermediateDirectories: true)
        let ctx = Unmanaged.passUnretained(self).toOpaque()
        indroid_neo_set_frame_callback({ ctx, w, h, rgba in
            guard let ctx, let rgba else { return }
            Unmanaged<NeoController>.fromOpaque(ctx).takeUnretainedValue().deliver(width: Int(w), height: Int(h), rgba: rgba)
        }, ctx)
        // GPU: the gfxstream renderer ships inside the app bundle (Frameworks/).
        if let gpu = Bundle.main.privateFrameworksURL?.appendingPathComponent("libgfxstream_backend.dylib"),
           fm.fileExists(atPath: gpu.path) {
            setenv("INDROID_GFXSTREAM", gpu.path, 1)
            // iOS has no system Vulkan loader: gfxstream talks to the bundled MoltenVK directly.
            if let mvk = Bundle.main.privateFrameworksURL?.appendingPathComponent("MoltenVK.framework/MoltenVK") {
                // Android 13's ANGLE defers device creation when multiple
                // families support both graphics and compute, then uses the
                // missing device during allocator setup. MoltenVK normally
                // exposes four such families; specialization leaves one match.
                setenv("MVK_CONFIG_SPECIALIZED_QUEUE_FAMILIES", "1", 1)
                setenv("ANDROID_EMU_VK_LOADER_PATH", mvk.path, 1)
                setenv("ANDROID_EMU_VK_ICD", "moltenvk", 1)
                append("[gpu] Specialized MoltenVK queue families enabled for Android 13 ANGLE\n")
            }
        } else {
            append("[gpu] libgfxstream_backend.dylib is not bundled in this build: Android will boot without a display.\n")
        }
        let rc = indroid_neo_boot(rom.path, state.path, overlays, nil, { ctx, text, len in
            guard let ctx, let text else { return }
            let me = Unmanaged<NeoController>.fromOpaque(ctx).takeUnretainedValue()
            me.append(String(decoding: UnsafeBufferPointer(start: text, count: len), as: UTF8.self))
        }, ctx)
        guard rc == 0 else { fail("Android couldn’t start."); return }
        let began = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, !self.sawFrame else { return }
            guard indroid_neo_boot_alive() != 0 else {
                indroid_neo_stop()
                self.fail("Android stopped during startup. Open Log, then restart AndroCore.")
                self.retryButton.isHidden = true
                return
            }
            let seconds = Int(Date().timeIntervalSince(began))
            if seconds % 10 == 0 {
                LogStore.shared.append("[mem] \(seconds)s: \(os_proc_available_memory() / 1_048_576) MB available to the app, \(String(format: "%.1f", Double(indroid_neo_instructions()) / 1e9)) G instructions\n")
            }
        }
    }
}

/// Persists everything the app and Android print to a file, so the log survives a
/// crash or a jetsam kill and can be exported afterwards (also visible in the Files
/// app under AndroCore > AndroCore.log). The previous run is kept as AndroCore.previous.log.
final class LogStore {
    static let shared = LogStore()
    private let queue = DispatchQueue(label: "dev.androcore.log")
    private var handle: FileHandle?
    private var nativeOutput: Pipe?
    private var written = 0
    private let limit = 24 * 1024 * 1024
    let url: URL
    let previousURL: URL

    private init() {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        url = dir.appendingPathComponent("AndroCore.log")
        previousURL = dir.appendingPathComponent("AndroCore.previous.log")
        let fm = FileManager.default
        try? fm.removeItem(at: previousURL)
        try? fm.moveItem(at: url, to: previousURL)
        fm.createFile(atPath: url.path, contents: nil)
        handle = try? FileHandle(forWritingTo: url)
        let info = ProcessInfo.processInfo
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?"
        append("[app] AndroCore \(version), iOS \(info.operatingSystemVersionString), \(info.physicalMemory / 1_048_576) MB RAM, \(os_proc_available_memory() / 1_048_576) MB available\n")
        // gfxstream/MoltenVK and Rust diagnostics use native stdout/stderr,
        // outside the guest log callback. Keep them in the exported log too.
        let pipe = Pipe()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] reader in
            let bytes = reader.availableData
            guard !bytes.isEmpty else { return }
            self?.append(String(decoding: bytes, as: UTF8.self))
        }
        fflush(stdout)
        fflush(stderr)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDOUT_FILENO)
        dup2(pipe.fileHandleForWriting.fileDescriptor, STDERR_FILENO)
        setvbuf(stdout, nil, _IONBF, 0)
        setvbuf(stderr, nil, _IONBF, 0)
        nativeOutput = pipe
    }

    func append(_ text: String) {
        queue.async {
            guard let handle = self.handle, self.written < self.limit, let data = text.data(using: .utf8) else { return }
            self.written += data.count
            if #available(iOS 13.4, *) { try? handle.write(contentsOf: data) } else { handle.write(data) }
            if self.written >= self.limit { handle.write(Data("\n[log truncated at 24 MB]\n".utf8)) }
        }
    }

    /// The tail of the current log (and of the previous run's, if any) for display.
    func text() -> String {
        queue.sync {
            func tail(_ url: URL) -> String {
                guard let h = try? FileHandle(forReadingFrom: url) else { return "" }
                defer { try? h.close() }
                let size = (try? h.seekToEnd()) ?? 0
                try? h.seek(toOffset: size > 400_000 ? size - 400_000 : 0)
                return String(decoding: h.readDataToEndOfFile(), as: UTF8.self)
            }
            let previous = tail(previousURL)
            let current = tail(url)
            return previous.isEmpty ? current : "=== previous run ===\n\(previous)\n=== this run ===\n\(current)"
        }
    }
}

/// Console and logcat: text is selectable (long-press > Copy), and the Share button
/// exports the log file (AirDrop, Save to Files, Messages, …).
final class LogController: UIViewController {
    private let textView = UITextView()
    private var refresh: Timer?

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Log"
        view.backgroundColor = .systemBackground
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.adjustsFontForContentSizeCategory = true
        textView.alwaysBounceVertical = true
        textView.frame = view.bounds
        textView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(textView)
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        navigationItem.rightBarButtonItems = [
            UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), primaryAction: UIAction { [weak self] _ in self?.share() }),
            UIBarButtonItem(image: UIImage(systemName: "doc.on.doc"), primaryAction: UIAction { [weak self] _ in
                UIPasteboard.general.string = self?.textView.text
            }),
        ]
        navigationItem.rightBarButtonItems?[0].accessibilityLabel = "Share log"
        navigationItem.rightBarButtonItems?[1].accessibilityLabel = "Copy log"
        reload(scrollToEnd: true)
        refresh = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.reload(scrollToEnd: false) }
    }
    deinit { refresh?.invalidate() }

    private func reload(scrollToEnd: Bool) {
        let text = LogStore.shared.text()
        // Don't fight the reader: only follow the end when they are already near it.
        let nearEnd = textView.contentOffset.y + textView.bounds.height >= textView.contentSize.height - 80
        guard text != textView.text else { return }
        textView.text = text
        if scrollToEnd || nearEnd {
            textView.scrollRangeToVisible(NSRange(location: (text as NSString).length, length: 0))
        }
    }

    private func share() {
        let sheet = UIActivityViewController(activityItems: [LogStore.shared.url], applicationActivities: nil)
        sheet.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItems?.first
        present(sheet, animated: true)
    }
}

/// Shows Android's composed frames (1080x2340 RGBA) and turns UIKit touches into
/// touchscreen events in the guest's pixel space.
final class DisplayView: UIView {
    static let guestWidth: CGFloat = 1080
    static let guestHeight: CGFloat = 2340
    private var slots: [UITouch: Int] = [:]
    private var nextTrackingID: Int32 = 1

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isMultipleTouchEnabled = true
        layer.contentsGravity = .resizeAspect
        layer.magnificationFilter = .linear
    }
    required init?(coder: NSCoder) { fatalError() }

    func show(_ image: CGImage) { layer.contents = image }

    /// Where the guest screen sits inside the view (aspect fit).
    private var screenRect: CGRect {
        let scale = min(bounds.width / Self.guestWidth, bounds.height / Self.guestHeight)
        let size = CGSize(width: Self.guestWidth * scale, height: Self.guestHeight * scale)
        return CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2, width: size.width, height: size.height)
    }
    private func guestPoint(_ t: UITouch) -> (Int32, Int32) {
        let r = screenRect, p = t.location(in: self)
        let x = max(0, min(1, (p.x - r.minX) / r.width)) * (Self.guestWidth - 1)
        let y = max(0, min(1, (p.y - r.minY) / r.height)) * (Self.guestHeight - 1)
        return (Int32(x), Int32(y))
    }
    private func send(_ touches: Set<UITouch>, begin: Bool = false) {
        for t in touches {
            guard let slot = slots[t] else { continue }
            let (x, y) = guestPoint(t)
            indroid_neo_touch(Int32(slot), slotIDs[slot], x, y)
        }
    }
    private var slotIDs = [Int32](repeating: 0, count: 10)
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        for t in touches {
            guard let slot = (0..<10).first(where: { !slots.values.contains($0) }) else { continue }
            slots[t] = slot
            slotIDs[slot] = nextTrackingID
            nextTrackingID = nextTrackingID == Int32.max ? 1 : nextTrackingID + 1
        }
        send(touches)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches) }
    private func lift(_ touches: Set<UITouch>) {
        for t in touches {
            if let slot = slots.removeValue(forKey: t) { indroid_neo_touch(Int32(slot), -1, 0, 0) }
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { send(touches); lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lift(touches) }
}
