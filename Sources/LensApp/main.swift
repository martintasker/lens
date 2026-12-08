import AppKit
import AVFoundation
import MetalKit
import ImageIO

/// Metal view that receives the single-key shortcuts.
final class LensView: MTKView {
    var onAction: ((Action) -> Void)?

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        // Leave Cmd/Ctrl/Option combinations (Cmd-Q etc.) to the menu system.
        let chorded = !event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        if !chorded, !event.isARepeat, let action = KeyBindings.action(forKeyCode: event.keyCode) {
            onAction?(action)
        } else if chorded {
            super.keyDown(with: event)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var window: NSWindow!
    var renderer: Renderer!
    let camera = CameraManager()
    let analyzer = PageAnalyzer()
    let overlay = OverlayView(frame: .zero)
    let autoPage = AutoPageSelector()
    /// Where the user has scrolled to within the page (nil = the whole page).
    var zoom = PageZoom(stop: AppDelegate.argument(after: "--zoom").flatMap(PageZoom.parse))
    /// The page `auto` last chose while the whole page was in view; held while scrolled.
    var lastAutoPage: PageTarget = .both
    /// True while the page is being shown flattened (the view is then in flat-page space).
    var flattened = false
    var overlayTimer: Timer?
    /// Set by `--input file`: a still image stands in for the camera.
    var stillFrame: CVPixelBuffer?
    var settings: Settings = {
        // Test runs (--screenshot) start from the defaults, not from the user's saved settings.
        var s = Settings(dictionary: AppDelegate.headless ? [:] : UserDefaults.standard.dictionary(forKey: "settings") ?? [:])
        // `--page left|right|both|auto` overrides the saved choice for this run (testing aid).
        if let name = AppDelegate.argument(after: "--page"), let t = PageTarget(rawValue: name) { s.pageTarget = t }
        if CommandLine.arguments.contains("--overlay") { s.debugOverlay = true }
        if CommandLine.arguments.contains("--binarize") { s.binarize = true }
        if CommandLine.arguments.contains("--rectify") { s.rectify = true }
        if CommandLine.arguments.contains("--dewarp") { s.dewarp = true }
        if CommandLine.arguments.contains("--no-neutral") { s.rotate180 = false }
        return s
    }() {
        didSet {
            // Test runs (--screenshot) must not overwrite the user's saved settings.
            if !Self.headless { UserDefaults.standard.set(settings.dictionary, forKey: "settings") }
            applySettings()
        }
    }
    let toastLabel = NSTextField(labelWithString: "")
    var toastGeneration = 0
    let statusLabel = NSTextField(labelWithString: "")
    let cameraMenu = NSMenu(title: "Camera")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let view = LensView(frame: NSRect(x: 0, y: 0, width: 960, height: 720))
        guard let renderer = Renderer(view: view) else {
            fatalError("Metal is not available on this machine")
        }
        self.renderer = renderer
        if let path = Self.inputPath {
            guard let still = StillImage.load(path: path, spin: Self.argument(after: "--spin").flatMap(Double.init) ?? 0) else { fatalError("Cannot load image \(path)") }
            stillFrame = still
        }
        let source: () -> CVPixelBuffer? = { [camera, stillFrame] in stillFrame ?? camera.latestFrame() }
        renderer.frameProvider = source
        analyzer.frameProvider = source

        view.onAction = { [weak self] in self?.perform($0) }

        toastLabel.textColor = .white
        toastLabel.font = .boldSystemFont(ofSize: 22)
        toastLabel.drawsBackground = true
        toastLabel.backgroundColor = NSColor.black.withAlphaComponent(0.6)
        toastLabel.alphaValue = 0
        toastLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(toastLabel)
        NSLayoutConstraint.activate([
            toastLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toastLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -30),
        ])

        overlay.frame = view.bounds
        overlay.autoresizingMask = [.width, .height]
        view.addSubview(overlay)

        statusLabel.textColor = .white
        statusLabel.font = .systemFont(ofSize: 16)
        statusLabel.alignment = .center
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            statusLabel.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
        ])

        window = NSWindow(contentRect: view.frame,
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Lens"
        window.contentView = view
        // Open maximized (filling the screen's usable area), not in full-screen mode.
        if let screen = NSScreen.main { window.setFrame(screen.visibleFrame, display: true) }
        else { window.center() }
        if !Self.headless { window.makeKeyAndOrderFront(nil) }
        window.makeFirstResponder(view)
        applySettings()

        buildMenus()
        camera.onChange = { [weak self] in self?.cameraChanged() }
        if stillFrame == nil { camera.start() } else { window.title = "Lens - \((Self.inputPath! as NSString).lastPathComponent)" }
        analyzer.start()
        if let path = Self.screenshotPath {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.writeScreenshot(to: path) }
        }
        overlayTimer = Timer.scheduledTimer(withTimeInterval: 1 / 30.0, repeats: true) { [weak self] _ in
            self?.updateFraming()
            if let self = self, self.settings.debugOverlay { self.showOverlay() }
        }
        if !Self.headless { NSApp.activate(ignoringOtherApps: true) }
    }

    // MARK: Actions

    /// Points the view at the page chosen by the user (the renderer eases toward it).
    func updateFraming() {
        let model = analyzer.model
        let page = effectivePage()
        let stops = zoomStopCount(model: model, page: page)
        let plan = settings.dewarp ? Framing.warpPlan(for: model, target: page) : nil
        let region = Framing.region(for: model, target: page, rectify: settings.rectify, frameAspect: frameAspect(),
                                    viewAspect: viewAspect(), zoomStop: zoom.stop(count: stops), dewarp: plan != nil)
        flattened = plan != nil
        renderer.setWarp(plan)
        if let plan = plan {
            // The region lives in flat-page space; upside down (neutral off) is a half-turn of the view.
            renderer.targetRegion = settings.rotate180 ? region : region.upsideDown()
        } else {
            renderer.targetRegion = settings.rotate180 ? region : region.turned180()
        }
        // Binarize only the chosen page; the maps and gutter come from the analyzer.
        renderer.setMaps(model?.maps)
        if let g = model?.gutter, page == .left || page == .right {
            renderer.pageSide = (page == .left, g.top, g.bottom)
        } else {
            renderer.pageSide = nil
        }
        if let t = Self.argument(after: "--threshold").flatMap(Float.init) { renderer.binarizeThreshold = t }
    }

    /// Width / height of the camera frame (16:9 until one has arrived).
    func frameAspect() -> Double {
        guard let f = stillFrame ?? camera.latestFrame() else { return 16.0 / 9 }
        return Double(CVPixelBufferGetWidth(f)) / Double(CVPixelBufferGetHeight(f))
    }

    /// The view of a page at one scroll stop (reader's frame).
    func region(stop: Int?, page: PageTarget) -> ViewRegion {
        Framing.region(for: analyzer.model, target: page, rectify: settings.rectify, frameAspect: frameAspect(),
                       viewAspect: viewAspect(), zoomStop: stop, dewarp: settings.dewarp)
    }

    /// Begins the wash-out of already-seen content after scrolling from one stop to another.
    /// `elapsed` back-dates it (used by the headless test run, which captures mid-hint).
    func startReadingHint(from: Int, to: Int, page: PageTarget, elapsed: Double = 0) {
        guard let hint = ReadingHint.forScroll(from: region(stop: from, page: page), to: region(stop: to, page: page)) else { return }
        // In flat-page space the hint needs no turning (the view's half-turn does it); in the camera
        // frame an upside-down display carries the hint's positions to the opposite side.
        let flat = settings.dewarp && Framing.warpPlan(for: analyzer.model, target: page) != nil
        let shown = (settings.rotate180 || flat) ? hint : hint.turned180(aspect: frameAspect())
        renderer.readingHint = (shown, CACurrentMediaTime() - elapsed)
    }

    /// The window's width / height.
    func viewAspect() -> Double {
        let size = window.contentView?.bounds.size ?? CGSize(width: 16, height: 9)
        return size.height > 0 ? Double(size.width / size.height) : 16.0 / 9
    }

    func zoomStopCount(model: PageModel?, page: PageTarget) -> Int {
        Framing.zoomStopCount(for: model, target: page, rectify: settings.rectify,
                              frameAspect: frameAspect(), viewAspect: viewAspect(), dewarp: settings.dewarp)
    }

    /// The page actually shown: the user's choice, or for `auto` the sharper page. While the
    /// user is scrolled into a page, `auto` holds still so it cannot swap pages mid-read.
    func effectivePage() -> PageTarget {
        guard settings.pageTarget == .auto else { return settings.pageTarget }
        if zoom.stop != nil { return lastAutoPage }
        lastAutoPage = autoPage.resolve(analyzer.model, at: ProcessInfo.processInfo.systemUptime)
        return lastAutoPage
    }

    func showOverlay() {
        overlay.hideShapes = flattened
        overlay.region = renderer.displayedRegion
        overlay.autoChoice = settings.pageTarget == .auto ? autoPage.choice : nil
        overlay.show(analyzer.model)
    }

    func applySettings() {
        renderer.rotate180 = settings.rotate180
        renderer.invert = settings.invert
        renderer.binarize = settings.binarize
        overlay.rotated180 = settings.rotate180
        overlay.isHidden = !settings.debugOverlay
    }

    func perform(_ action: Action) {
        // Choosing a page returns to the whole page.
        if [.pageLeft, .pageBoth, .pageRight, .pageAuto].contains(action) { zoom.reset() }
        if let message = settings.apply(action) {
            toast(message)
            return
        }
        switch action {
        case .zoomUp, .zoomDown:
            let page = effectivePage()
            let n = zoomStopCount(model: analyzer.model, page: page)
            let before = zoom.stop(count: n)
            let message = action == .zoomUp ? zoom.up(count: n) : zoom.down(count: n)
            toast(message ?? "Page fits the window")
            // Scrolling within the page: wash out what was already on screen, so it is easy to
            // pick up where the eye left off.
            if let b = before, let a = zoom.stop(count: n), a != b {
                startReadingHint(from: b, to: a, page: page)
            }
        case .cycleCamera:
            camera.cycle()
            toast(camera.current?.localizedName ?? "No camera")
        case .snapshot:
            guard let frame = camera.latestFrame() else { toast("No frame to save"); return }
            Snapshot.saveRaw(frame) { [weak self] result in
                switch result {
                case .success(let url): self?.toast("Saved raw frame: \(url.lastPathComponent)")
                case .failure(let error): self?.toast("Snapshot failed: \(error.localizedDescription)")
                }
            }
        default:
            break  // not implemented yet
        }
    }

    /// Brief on-screen confirmation, since the user's eyes are on the book.
    func toast(_ text: String) {
        toastLabel.stringValue = " \(text) "
        toastLabel.alphaValue = 1
        toastGeneration += 1
        let generation = toastGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self = self, self.toastGeneration == generation else { return }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.4; self.toastLabel.animator().alphaValue = 0 }
        }
    }

    // MARK: Menus

    func buildMenus() {
        let mainMenu = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Lens", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        mainMenu.addItem(appItem)

        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        let fullScreen = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fullScreen.keyEquivalentModifierMask = [.command, .control]
        viewMenu.addItem(fullScreen)
        viewItem.submenu = viewMenu
        mainMenu.addItem(viewItem)

        let cameraItem = NSMenuItem(title: "Camera", action: nil, keyEquivalent: "")
        cameraMenu.delegate = self
        cameraItem.submenu = cameraMenu
        mainMenu.addItem(cameraItem)

        NSApp.mainMenu = mainMenu
    }

    /// Rebuilt each time it opens, so it always reflects the current devices.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for device in camera.devices {
            let item = NSMenuItem(title: device.localizedName, action: #selector(pickCamera(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = device
            item.state = device.uniqueID == camera.current?.uniqueID ? .on : .off
            menu.addItem(item)
        }
        if camera.devices.isEmpty { menu.addItem(withTitle: "No cameras", action: nil, keyEquivalent: "") }
    }

    @objc func pickCamera(_ sender: NSMenuItem) {
        if let device = sender.representedObject as? AVCaptureDevice { camera.select(device) }
    }

    /// True for `--screenshot` runs: no window is shown and the app never takes focus.
    static var headless: Bool { screenshotPath != nil }

    static func argument(after flag: String) -> String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    /// `--screenshot <file>`: after a moment, write the window contents (processed view plus
    /// overlay) to a PNG and quit. Test aid, since the screen cannot be captured directly.
    static var screenshotPath: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--screenshot"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    func writeScreenshot(to path: String) {
        let size = window.contentView!.bounds.size
        let w = Int(size.width), h = Int(size.height)
        updateFraming()
        renderer.settleAnimation()
        // Test aid: --scroll-from N (with --zoom M) captures 0.4 s into the reading hint of a scroll N -> M.
        if let from = Self.argument(after: "--scroll-from").flatMap(Int.init), let to = zoom.stop(count: zoomStopCount(model: analyzer.model, page: effectivePage())) {
            startReadingHint(from: from, to: to, page: effectivePage(), elapsed: 0.4)
        }
        guard let base = renderer.renderImage(width: w, height: h),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { print("screenshot failed"); NSApp.terminate(nil); return }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: w, height: h))
        updateFraming()
        renderer.settleAnimation()
        showOverlay()
        overlay.layer?.render(in: ctx)
        if let image = ctx.makeImage(),
           let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
            print("wrote \(path)")
        }
        NSApp.terminate(nil)
    }

    /// `--input <file>` on the command line.
    static var inputPath: String? {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--input"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    func cameraChanged() {
        if stillFrame != nil { return }
        statusLabel.stringValue = camera.statusMessage ?? ""
        statusLabel.isHidden = camera.statusMessage == nil
        window.title = camera.current.map { "Lens - \($0.localizedName)" } ?? "Lens"
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { camera.stop(); analyzer.stop() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(AppDelegate.headless ? .prohibited : .regular)
app.run()
