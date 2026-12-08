import AppKit
import AVFoundation
import MetalKit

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
    var settings = Settings(dictionary:
        UserDefaults.standard.dictionary(forKey: "settings") as? [String: Bool] ?? [:]) {
        didSet {
            UserDefaults.standard.set(settings.dictionary, forKey: "settings")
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
        renderer.frameProvider = { [camera] in camera.latestFrame() }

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
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(view)
        applySettings()

        buildMenus()
        camera.onChange = { [weak self] in self?.cameraChanged() }
        camera.start()
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Actions

    func applySettings() {
        renderer.rotate180 = settings.rotate180
        renderer.invert = settings.invert
    }

    func perform(_ action: Action) {
        if let message = settings.apply(action) {
            toast(message)
            return
        }
        switch action {
        case .cycleCamera:
            camera.cycle()
            toast(camera.current?.localizedName ?? "No camera")
        case .toggleFullscreen:
            window.toggleFullScreen(nil)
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

    func cameraChanged() {
        statusLabel.stringValue = camera.statusMessage ?? ""
        statusLabel.isHidden = camera.statusMessage == nil
        window.title = camera.current.map { "Lens - \($0.localizedName)" } ?? "Lens"
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ notification: Notification) { camera.stop() }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
