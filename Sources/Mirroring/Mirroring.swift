import AppKit

/// Starts and stops mirroring, shows the phone's window, and applies the options while it runs.
/// While the window is open the app is a regular one (Dock, ⌘-Tab, its own menus, with the phone's commands);
/// otherwise it lives in the menu bar only.
final class Mirroring: NSObject {
    static let shared = Mirroring()

    private var session: MirrorSession?
    private var window: PhoneWindow?
    private var video: VideoStream?  // the window's picture, kept when a new session takes over
    private let screen = PhoneScreenWatcher()
    private var screenHeldOn = false  // for a moment while the phone turns
    /// The phone was woken on the phone itself (its power button, a tap, a call), not from the Mac: with Phone Screen
    /// Off, its screen is left on for whoever's holding it, until the phone sleeps or the Mac is used again.
    private var inHand = false
    /// When the Mac last sent the phone a click or a key: the phone waking soon after was woken from here.
    private var lastInput = Date.distantPast
    /// The window just came up: a fresh picture is asked for once the server's capture runs (see videoSizeChanged).
    private var freshPictureWanted = false
    private var starting = false
    /// The connected phone, to look up its frame when the frame is turned on. `name` is the one it's sold under
    /// where the maker sets one, otherwise its model.
    private var phone = (maker: "", model: "", name: "")
    /// Its frame, if there's one for its model, whether shown or not.
    private var frameArt: FrameArt?
    private var closeObserver: NSObjectProtocol?
    private let settingsPanel = SettingsPanel()
    private lazy var settings: NSPopover = {
        let p = NSPopover()
        let panel = settingsPanel
        panel.onScreenshot = { [weak self] in self?.screenshot() }
        p.contentViewController = panel
        p.delegate = self
        p.behavior = .transient
        p.appearance = NSAppearance(named: .vibrantDark)
        return p
    }()

    /// Text the app put on the phone's clipboard (pasting, typing accents): when the phone sends it back, the Mac's
    /// clipboard is left alone.
    private var sentClipboard: String?

    var isOn: Bool { session != nil || starting }

    func toggle() { isOn ? stop(byUser: true) : start() }

    func start() {
        guard !isOn else { return bringToFront() }
        guard let tools = Scrcpy.find() else { return Installer.shared.offer() }
        starting = true
        menuBar.update()
        // Asked for while the click that started this is fresh: macOS turns down activating an app a few seconds
        // later, once the phone has answered.
        activate()
        // When the phone doesn't answer at once, say what's going on rather than nothing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, starting, window == nil else { return }
            SheetWindow.shared.show(Sheet(
                art: .connecting, title: "Looking for your phone…",
                message: "Over Wi-Fi this can take a few seconds.", progress: .busy,
                secondary: .init(title: "Cancel") { SheetWindow.shared.close(); self.stop() }))
            SheetWindow.shared.bringToFront()
        }
        ADB.queue.async {
            guard ADB.findPhone() else {
                return DispatchQueue.main.async { self.failed(noPhone: true, "No phone found.") }
            }
            let model = ADB.shell("getprop ro.product.model") ?? ""
            let phone = (maker: ADB.shell("getprop ro.product.manufacturer") ?? "", model: model, name: ADB.marketName() ?? model)
            let android = ADB.shell("getprop ro.build.version.release").map { "Android " + $0 } ?? "Android"
            // Looked up even with the frame off: whether there's one decides if its options show.
            let art = FrameStore.frame(manufacturer: phone.maker, model: phone.model, name: phone.name)
            DispatchQueue.main.async {
                guard self.starting else { return }  // stopped while looking for the phone
                self.phone = phone
                self.frameArt = art
                config.use(phone: phone.maker + " " + phone.model)
                let options = config.phone
                self.begin(tools, art: options.showFrame ? art : nil, android: android, options: options)
            }
        }
    }

    private func begin(_ tools: Scrcpy, art: FrameArt?, android: String, options: PhoneOptions) {
        starting = false
        let video = VideoStream()
        let w = PhoneWindow(video: video.layer, art: art) { [weak self] in self?.send($0) }
        w.showsShadow = options.shadow
        w.barOnHover = options.toolbarOnHover
        w.bar.setPhone(name: phone.name, system: android)
        w.title = phone.name  // the Window menu's, Mission Control's
        w.bar.onHome = { [weak self] in self?.press(AndroidKey.home) }
        w.bar.onRecents = { [weak self] in self?.press(AndroidKey.appSwitch) }
        w.bar.onScreenshot = { [weak self] in self?.screenshot() }
        w.bar.onRotate = { [weak self] in self?.rotate() }
        settingsPanel.hasFrame = frameArt != nil
        w.bar.onSettings = { [weak self] button in self?.settings.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY) }
        // Closed with its red button: mirroring stops (the window is already on its way out).
        closeObserver = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) {
            [weak self] _ in
            self?.forgetWindow()
            self?.stop(byUser: true)
        }
        window = w
        self.video = video
        connect(tools, options: options)
        inHand = false
        lastInput = Date()  // started from the Mac
        screen.onChange = { [weak self] state, before in
            guard let self else { return }
            // Back from sleep, the picture can stay black after unlocking (the screen's power was switched under
            // the capture): a fresh capture brings it back.
            if state.awake, !state.locked, !before.awake || before.locked { session?.send(.resetVideo) }
            // The watcher looks once a second and the phone takes a moment to answer: a wake within a few seconds
            // of a click or key was the Mac's.
            if state.awake, !before.awake { inHand = Date().timeIntervalSince(lastInput) > 5 }
            if !state.awake { inHand = false }
            window?.phone.showNotice(state.notice)
            window?.phone.asleep = !state.awake
            window?.bar.canRotate = state.canRotate
            applyScreen()
        }
        screen.start()
        menuBar.update()
    }

    /// The phone's own screen, with Phone Screen Off: off while mirroring, but on while it's needed (the lock screen
    /// and the fingerprint prompt, since the sensor is under the screen, and protected screens, black in the mirror),
    /// while it's in someone's hand, or for a moment while turning; off again once they're gone. Looked at again
    /// whenever the phone's state changes: waking turns the screen back on, so it's turned off again. Left alone
    /// while the phone sleeps (lighting a sleeping phone's screen would be odd, and drain it), and without the option.
    private func applyScreen() {
        guard config.phone.screenOff, let session, screen.state.awake else { return }
        session.send(.setDisplayPower(on: screen.state.needsScreen || inHand || screenHeldOn))
    }

    /// A session into the open window: at the start, and again for options the server only reads when it starts
    /// (the window stays, showing the last picture, until the new session's first one arrives).
    private func connect(_ tools: Scrcpy, options: PhoneOptions) {
        guard let w = window, let video else { return }
        let s = MirrorSession(tools: tools, options: options, video: video)
        s.onConnected = { [weak self] _ in
            self?.lastInput = Date()  // the server wakes a sleeping phone as it starts: not someone picking it up
            self?.applyScreen()
            if !w.isVisible {
                self?.show(w)
                self?.freshPictureWanted = true
            }
            if SheetWindow.shared.isVisible, Installer.shared.isIdle, Updates.isIdle { SheetWindow.shared.close() }  // "Looking for…"
        }
        s.onVideoSize = { [weak self] size in self?.videoSizeChanged(size) }
        s.onClipboard = { [weak self] text in self?.phoneCopied(text) }
        s.onEnd = { [weak self] failure in self?.failed(noPhone: false, failure.localizedDescription) }
        session = s
        s.start()
    }

    /// `byUser`: stopped from the menu or by closing the window (not lost, not quitting), which turns off Wireless
    /// debugging on the phone when that option is on.
    func stop(byUser: Bool = false) {
        let wireless = byUser && session != nil && config.wirelessOffOnStop
        starting = false
        screen.stop()
        session?.stop()
        session = nil
        video = nil
        closeWindow()
        ADB.queue.async {
            PhoneSetting.all.forEach { $0.set(false) }
            if wireless { ADB.turnOffWireless() }
        }
        menuBar.update()
    }

    /// For options the server only reads when it starts (sound, keep awake, show touches), and after scrcpy was
    /// updated: a new session in the same window.
    func restart() {
        guard let session, let tools = Scrcpy.find() else { return }
        session.onEnd = nil
        session.stop()
        connect(tools, options: config.phone)
    }

    /// Before quitting or another copy taking over: everything put back on the phone, then Wireless debugging turned
    /// off if asked, and adb stopped.
    func stopAndWait(turningOffWireless wireless: Bool = false) {
        stop()
        ADB.queue.sync {
            PhoneSetting.all.forEach { $0.set(false) }
            if wireless { ADB.turnOffWireless() }
            ADB.stopServer()
        }
    }

    /// Applies a changed option at once.
    func optionChanged(_ key: PartialKeyPath<Config>) {
        guard isOn else { return }
        switch key {
        case \Config.phone.screenOff:
            inHand = false  // asked for from the Mac
            if config.phone.screenOff { applyScreen() } else if screen.state.awake { session?.send(.setDisplayPower(on: true)) }
        case \Config.phone.shadow:
            window?.showsShadow = config.phone.shadow
        case \Config.phone.showFrame:
            window?.setDeviceFrame(config.phone.showFrame ? frameArt : nil)
        case \Config.phone.toolbarOnHover:
            window?.barOnHover = config.phone.toolbarOnHover
        case \Config.phone.screenshotFrame:
            break  // read when a screenshot is taken
        default:
            restart()
        }
    }

    // MARK: The session's events

    /// To the phone from the window, the menus or the bar. A click or a key (not the pointer passing over) is the Mac
    /// being used: a phone left lit for someone holding it goes dark again.
    private func send(_ message: ControlMessage) {
        if case .setClipboard(let text, _) = message { sentClipboard = text }
        if case .touch(.hover, _) = message {} else {
            lastInput = Date()
            if inHand {
                inHand = false
                applyScreen()
            }
        }
        session?.send(message)
    }

    private func press(_ code: Int32) {
        send(.key(.down, code: code))
        send(.key(.up, code: code))
    }

    private func phoneCopied(_ text: String) {
        guard text != sentClipboard else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// The capture started, or the phone turned.
    private func videoSizeChanged(_ size: CGSize) {
        note("Video \(Int(size.width))×\(Int(size.height)).")
        // A fresh picture once the window shows: macOS 12 drops frames that came before, and a still screen (the
        // phone's own off) sends no new ones until something on it changes. Only now: asked for before the capture
        // runs, the server fails and drops the connection.
        if freshPictureWanted {
            freshPictureWanted = false
            session?.send(.resetVideo)
        }
        guard let window else { return }
        window.phone.videoSize = size
        window.fitAspect()
        // A frame lying sideways needs to know which way: ask the phone (its display's rotation, in degrees:
        // 90 is turned anticlockwise, top to the left; 270 clockwise).
        guard window.phone.art != nil, size.width > size.height else { return }
        ADB.queue.async {
            let line = ADB.shell("dumpsys window | grep -m1 -o 'mDisplayRotation=ROTATION_[0-9]*'") ?? ""
            let degrees = line.split(separator: "_").last.flatMap { Int($0) }
            DispatchQueue.main.async { window.phone.sideways = degrees == 270 ? 3 : 1 }
        }
    }

    private func failed(noPhone: Bool, _ detail: String) {
        let wasShowing = window?.isVisible ?? false
        stop()
        let sheet = SheetWindow.shared
        if noPhone {
            // A phone mirrored here before is paired: it's out of reach. A first one has to be paired.
            return config.knowsPhones ? Pairing.shared.waitForPhone() : Pairing.shared.start()
        } else {
            sheet.show(Sheet(
                art: .problem, title: wasShowing ? "Lost your phone" : "Couldn't mirror your phone", message: detail,
                primary: .init(title: "Try Again") { sheet.close(); self.start() },
                secondary: .init(title: "OK") { sheet.close() }))
        }
        sheet.bringToFront()
    }

    // MARK: Screenshots

    /// The phone's screen at its own resolution (adb's screencap), in its frame if wanted, saved to the Desktop as
    /// "<phone> <date> at <time>.png", like the Mac's own screenshots.
    @objc func screenshot() {
        guard let window else { return }
        window.phone.flashScreen()
        let name = window.bar.phoneName
        let framed = config.phone.screenshotFrame
        ADB.queue.async {
            guard let png = ADB.data(["exec-out", "screencap", "-p"]), let shot = NSImage(data: png) else {
                return note("Screenshot failed.")
            }
            DispatchQueue.main.async {
                let image = framed ? window.phone.framed(shot) : shot
                let f = DateFormatter()
                f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
                let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0]
                let url = desktop.appendingPathComponent("\(name.isEmpty ? "Phone" : name) \(f.string(from: Date())).png")
                guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                      let data = rep.representation(using: .png, properties: [:]), (try? data.write(to: url)) != nil
                else { return note("Couldn't save the screenshot.") }
                note("Screenshot: \(url.path)")
            }
        }
    }

    // MARK: Window

    /// The window comes in front of every other app's, even if macOS doesn't make this app the active one (the user
    /// switched to another app while the phone was connecting): it becomes active at the first click.
    private func show(_ w: PhoneWindow) {
        NSApp.setActivationPolicy(.regular)
        NSApp.mainMenu = mainMenu
        w.placeFirstTime(on: SheetWindow.shared.screen)  // still open: it closes once the phone shows
        w.makeFirstResponder(w.phone)
        bringToFront()
    }

    private func bringToFront() {
        activate()
        window?.orderFrontRegardless()
        window?.makeKey()
    }

    private func activate() {
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    private func closeWindow() {
        let w = window
        forgetWindow()
        w?.close()
    }

    private func forgetWindow() {
        guard window != nil else { return }
        window = nil
        if let closeObserver { NotificationCenter.default.removeObserver(closeObserver) }
        closeObserver = nil
        settings.close()
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Menus

    private lazy var mainMenu: NSMenu = {
        let bar = NSMenu()
        func submenu(_ title: String, _ items: [NSMenuItem]) {
            let menu = NSMenu(title: title)
            items.forEach(menu.addItem)
            bar.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = menu
        }
        func item(_ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command,
                  target: AnyObject? = nil) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
            i.keyEquivalentModifierMask = modifiers
            i.target = target
            return i
        }
        let up = String(UnicodeScalar(NSUpArrowFunctionKey)!), down = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
        submenu("Bazuca Mime", [
            item("About Bazuca Mime", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            item("Check for Updates…", #selector(checkForUpdates), "", target: self),
            .separator(),
            item("Hide Bazuca Mime", #selector(NSApplication.hide(_:)), "h"),
            item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            item("Show All", #selector(NSApplication.unhideAllApplications(_:)), ""),
            .separator(),
            item("Quit Bazuca Mime", #selector(quit), "q", target: self),
        ])
        submenu("Edit", [
            item("Copy", #selector(NSText.copy(_:)), "c"),
            item("Paste", #selector(NSText.paste(_:)), "v"),
        ])
        // The phone's buttons, on the iOS Simulator's shortcuts where it has them.
        submenu("Phone", [
            item("Home", #selector(home), "h", [.command, .shift], target: self),
            item("Back", #selector(back), "b", target: self),
            item("Recent Apps", #selector(recents), "h", [.command, .shift, .control], target: self),
            item("Notifications", #selector(notifications), "n", target: self),
            .separator(),
            item("Volume Up", #selector(volumeUp), up, target: self),
            item("Volume Down", #selector(volumeDown), down, target: self),
            item("Lock", #selector(lock), "l", target: self),
            item("Rotate", #selector(rotate), right, target: self),
            .separator(),
            item("Screenshot", #selector(screenshot), "s", target: self),
            item("Turn Phone Screen Off", #selector(toggleScreen), "o", target: self),
        ])
        submenu("Window", [
            item("Minimize", #selector(NSWindow.miniaturize(_:)), "m"),
            item("Zoom", #selector(NSWindow.zoom(_:)), ""),
            item("Close", #selector(closePhone), "w", target: self),
        ])
        return bar
    }()

    @objc private func home() { press(AndroidKey.home) }
    @objc private func back() { press(AndroidKey.back) }
    @objc private func recents() { press(AndroidKey.appSwitch) }
    @objc private func checkForUpdates() { Updates.check() }
    @objc private func notifications() { send(.expandNotificationPanel) }
    @objc private func volumeUp() { press(AndroidKey.volumeUp) }
    @objc private func volumeDown() { press(AndroidKey.volumeDown) }
    @objc private func lock() { press(AndroidKey.power) }
    /// Turns the phone between upright and lying on its right side (as the Simulator's ⌘→), with auto-rotate off
    /// until mirroring stops, so it stays that way.
    ///
    /// With its screen off, the phone doesn't redraw its apps for the new orientation (the mirror would show the old
    /// picture stretched), so the screen comes on for a moment while it turns.
    @objc private func rotate() {
        guard screen.state.canRotate, let size = window?.phone.videoSize else { return }
        let next = size.width > size.height ? "0" : "3"  // Android's quarter turns: 3 = turned clockwise
        screenHeldOn = true
        applyScreen()
        ADB.queue.async {
            PhoneSetting.rotationLock.set(true)
            PhoneSetting.rotation.set(value: next)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.screenHeldOn = false
            self?.applyScreen()
        }
    }
    @objc private func closePhone() { stop(byUser: true) }
    @objc private func quit() { quitApp() }

    @objc private func toggleScreen() {
        config.phone.screenOff.toggle()
        config.save()
        optionChanged(\Config.phone.screenOff)
    }
}

/// The bar stays while its settings are open, even when it shows only on hover.
extension Mirroring: NSPopoverDelegate {
    func popoverWillShow(_: Notification) { window?.pinBar = true }
    func popoverDidClose(_: Notification) { window?.pinBar = false }
}

extension Mirroring: NSMenuItemValidation {
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleScreen) { item.state = config.phone.screenOff ? .on : .off }
        if item.action == #selector(rotate) { return screen.state.canRotate }
        return true
    }
}
