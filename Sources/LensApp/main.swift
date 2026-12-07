import AppKit
import AVFoundation
import MetalKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    var window: NSWindow!
    var renderer: Renderer!
    let camera = CameraManager()
    let statusLabel = NSTextField(labelWithString: "")
    let cameraMenu = NSMenu(title: "Camera")

    func applicationDidFinishLaunching(_ notification: Notification) {
        let view = MTKView(frame: NSRect(x: 0, y: 0, width: 960, height: 720))
        guard let renderer = Renderer(view: view) else {
            fatalError("Metal is not available on this machine")
        }
        self.renderer = renderer
        renderer.frameProvider = { [camera] in camera.latestFrame() }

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
        window.center()
        window.makeKeyAndOrderFront(nil)

        buildMenus()
        camera.onChange = { [weak self] in self?.cameraChanged() }
        camera.start()
        NSApp.activate(ignoringOtherApps: true)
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
