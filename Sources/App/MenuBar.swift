import AppKit

/// The masks in the menu bar: a click opens a short menu to start or stop mirroring, with the app's own options
/// (start at login, Wireless debugging). The mirroring options live in the phone window's settings, next to the phone
/// they're about.
final class MenuBar: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let idle = statusIcon(on: false)
    private let on = statusIcon(on: true)

    override init() {
        super.init()
        item.button?.setAccessibilityLabel("Bazuca Mime")
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        update()
    }

    func update() {
        item.button?.image = Mirroring.shared.isOn ? on : idle
        item.button?.setAccessibilityValue(Mirroring.shared.isOn ? "Mirroring the phone" : "Not mirroring")
    }

    /// Built again each time it opens, so it shows the current state.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        menu.addItem(withTitle: Mirroring.shared.isOn ? "Stop Mirroring" : "Start Mirroring", action: #selector(toggle), keyEquivalent: "").target = self
        menu.addItem(.separator())
        let tools = Scrcpy.find()
        if tools == nil {
            menu.addItem(withTitle: "Set Up scrcpy…", action: #selector(setUp), keyEquivalent: "").target = self
        } else if tools?.downloaded == true {
            // Homebrew's copy is updated with brew.
            menu.addItem(withTitle: "Check for scrcpy Updates…", action: #selector(checkUpdates), keyEquivalent: "").target = self
        }
        if tools != nil {
            menu.addItem(withTitle: "Pair a Phone…", action: #selector(pair), keyEquivalent: "").target = self
        }
        let update = Updates.available.map { "Update Bazuca Mime to \($0)…" } ?? "Check for Updates…"
        menu.addItem(withTitle: update, action: #selector(checkForUpdates), keyEquivalent: "").target = self
        let login = NSMenuItem(title: "Start at Login", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.target = self
        login.state = startsAtLogin() ? .on : .off
        menu.addItem(login)
        let wireless = NSMenu()
        wireless.addItem(option("Turn Off When Mirroring Stops", config.wirelessOffOnStop, #selector(toggleWirelessOnStop)))
        wireless.addItem(option("Turn Off When Quitting", config.wirelessOffOnQuit, #selector(toggleWirelessOnQuit)))
        menu.addItem(withTitle: "Wireless Debugging", action: nil, keyEquivalent: "").submenu = wireless
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Bazuca Mime", action: #selector(quit), keyEquivalent: "q").target = self
    }

    @objc private func toggle() { Mirroring.shared.toggle() }
    @objc private func setUp() { Installer.shared.offer() }
    @objc private func pair() { Pairing.shared.start() }
    @objc private func checkUpdates() { Installer.shared.checkForUpdate() }
    @objc private func checkForUpdates() { Updates.check() }

    @objc private func toggleLogin(_ mi: NSMenuItem) { setStartAtLogin(mi.state == .off) }

    private func option(_ title: String, _ on: Bool, _ action: Selector) -> NSMenuItem {
        let mi = NSMenuItem(title: title, action: action, keyEquivalent: "")
        mi.target = self
        mi.state = on ? .on : .off
        return mi
    }

    /// Wireless debugging leaves the phone listening on the network: these turn it off on the phone when done.
    /// Turning it on again is done on the phone (Developer options, or its Quick Settings tile).
    @objc private func toggleWirelessOnStop() { config.wirelessOffOnStop.toggle(); config.save() }
    @objc private func toggleWirelessOnQuit() { config.wirelessOffOnQuit.toggle(); config.save() }

    @objc private func quit() { quitApp() }
}

/// The masks from the app icon (menubar.png, in black) as an 18 pt high template image: faded while
/// not mirroring, solid while mirroring, as status icons usually show off and on.
private func statusIcon(on: Bool) -> NSImage {
    guard let glyph = Bundle.main.image(forResource: "menubar") else { return NSImage() }
    let size = NSSize(width: (18 * glyph.size.width / glyph.size.height).rounded(), height: 18)
    let img = NSImage(size: size, flipped: false) { rect in
        glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: on ? 1 : 0.5)
        return true
    }
    img.isTemplate = true
    img.accessibilityDescription = "Bazuca Mime"
    return img
}
