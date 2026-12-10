import AppKit
import AVFoundation

/// The mirror's window, laid out like the iOS Simulator's: a floating toolbar (window buttons, the phone's name,
/// its buttons and settings) above the phone, which is shown in its frame or, without one, as a screen with rounded
/// corners. See-through around them, with room all around for their shadow (drawn by the views, to follow the phone's
/// outline and the bar's); dragging the toolbar or the frame moves it. Its title bar is invisible, but its own close,
/// minimize and zoom buttons sit in the toolbar: buttons made apart from a title bar always look like an inactive
/// window's on macOS 12.
final class PhoneWindow: NSWindow, NSWindowDelegate {
    let phone: PhoneView
    let bar = PhoneToolbar()
    private static let gap: CGFloat = 10
    private static let margin = PhoneView.margin  // the shadow's room around the phone and the bar
    private static let minPhoneWidth: CGFloat = 300  // room for the toolbar

    init(video: AVSampleBufferDisplayLayer, art: FrameArt?, send: @escaping (ControlMessage) -> Void) {
        phone = PhoneView(video: video, art: art, send: send)
        // Made at its size: views laid out in a window that later grows from nothing would lose their margins.
        let p = phone.size(height: 800), m = Self.margin
        let size = NSSize(width: p.width + 2 * m, height: PhoneToolbar.height + Self.gap + p.height + 2 * m)
        super.init(contentRect: NSRect(origin: .zero, size: size),
                   styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                   backing: .buffered, defer: false)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        if #available(macOS 11, *) { titlebarSeparatorStyle = .none }
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        isReleasedWhenClosed = false
        collectionBehavior = [.managed, .fullScreenNone]
        delegate = self

        // Toolbar on top, phone below, both following the window's size. The phone view takes in the margin around
        // the phone, so its top reaches under the bar, which goes over it to keep its clicks.
        let content = HoverView(frame: NSRect(origin: .zero, size: size))
        bar.frame = NSRect(x: m, y: size.height - m - PhoneToolbar.height, width: size.width - 2 * m, height: PhoneToolbar.height)
        bar.autoresizingMask = [.width, .minYMargin]
        phone.frame = NSRect(x: 0, y: 0, width: size.width, height: size.height - PhoneToolbar.height - Self.gap)
        phone.autoresizingMask = [.width, .height]
        content.addSubview(phone)
        content.addSubview(bar)
        content.topZone = m + PhoneToolbar.height + Self.gap + 70  // the bar, and the top of the phone
        content.onHover = { [weak self] inside in self?.hovered(inside) }
        contentView = content
        sizeButtonsSpace()
        hasPlace = UserDefaults.standard.string(forKey: "NSWindow Frame Phone") != nil
        setFrameAutosaveName("Phone")
        fitAspect()
        // Screens added, removed or changed (resolution, arrangement).
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.fitScreen() }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil,
                                               queue: .main) { [weak self] _ in self?.phone.cancelTouch() }
    }

    /// The soft shadow around the phone and the bar.
    var showsShadow = true {
        didSet {
            phone.showsShadow = showsShadow
            bar.shadow = showsShadow ? PhoneToolbar.shadow() : nil
        }
    }

    // MARK: The bar on hover

    /// The bar shows only while the pointer is near the top of the window (or `pinBar`, e.g. while its settings are
    /// open).
    var barOnHover = false { didSet { updateBar() } }
    var pinBar = false { didSet { updateBar() } }
    private var pointerInside = false
    private var hideLater: DispatchWorkItem?

    /// Leaving waits a moment, so the pointer can cross the gap between the phone and the bar.
    private func hovered(_ inside: Bool) {
        hideLater?.cancel()
        guard !inside else {
            pointerInside = true
            return updateBar()
        }
        let work = DispatchWorkItem { [weak self] in
            self?.pointerInside = false
            self?.updateBar()
        }
        hideLater = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    private func updateBar() {
        let shown: CGFloat = !barOnHover || pointerInside || pinBar ? 1 : 0
        guard bar.alphaValue != shown else { return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.2
            bar.animator().alphaValue = shown
            for b in windowButtons { b.animator().alphaValue = shown }
        }
    }

    // MARK: The window's buttons, in the bar

    private var windowButtons: [NSButton] {
        [.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
    }

    /// From one button to the next, as macOS spaces them.
    private lazy var buttonStep: CGFloat = {
        let b = windowButtons
        guard b.count == 3 else { return 20 }
        return max(b[1].frame.minX - b[0].frame.minX, b[0].frame.width + 6)
    }()

    private func sizeButtonsSpace() {
        let b = windowButtons
        guard let width = b.first?.frame.width else { return }
        bar.lightsSpace.constraints.first { $0.firstAttribute == .width }?.constant = 2 * buttonStep + width
    }

    /// Moves the buttons into the bar's space for them. macOS lays out the title bar again when the window resizes or
    /// changes state, and puts them back in its corner, so this follows each time. The title bar's view is narrowed
    /// to them, so it doesn't cover the rest of the bar.
    private func placeButtons() {
        let b = windowButtons
        guard b.count == 3, let titlebar = b[0].superview?.superview else { return }
        let step = buttonStep
        contentView?.layoutSubtreeIfNeeded()
        let spot = bar.lightsSpace.convert(bar.lightsSpace.bounds, to: nil)
        titlebar.frame = NSRect(x: 0, y: spot.minY, width: spot.maxX, height: frame.height - spot.minY)
        for (i, button) in b.enumerated() {
            button.setFrameOrigin(NSPoint(x: spot.minX + CGFloat(i) * step, y: (spot.height - button.frame.height) / 2))
        }
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        placeButtons()
    }

    func windowDidBecomeKey(_: Notification) { placeButtons() }
    func windowDidEndLiveResize(_: Notification) { placeButtons() }
    func windowDidChangeBackingProperties(_: Notification) { placeButtons() }

    override var title: String { didSet { placeButtons() } }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// The window for a phone this tall: toolbar, gap, phone, and the margin around them.
    private func size(phoneHeight: CGFloat) -> NSSize {
        let p = phone.size(height: phoneHeight), m = Self.margin
        return NSSize(width: p.width + 2 * m, height: PhoneToolbar.height + Self.gap + p.height + 2 * m)
    }

    /// The phone's long side as shown, in points (without the margin).
    private var phoneLength: CGFloat { max(phone.frame.width, phone.frame.height) - 2 * Self.margin }

    /// The largest window within a size that keeps the phone's proportions (and room for the toolbar).
    private func fitted(_ bounds: NSSize) -> NSSize {
        let unit = phone.size(height: 1000), m = Self.margin
        let byHeight = bounds.height - PhoneToolbar.height - Self.gap - 2 * m
        let byWidth = (bounds.width - 2 * m) * unit.height / unit.width
        let minHeight = Self.minPhoneWidth * unit.height / unit.width
        return size(phoneHeight: max(minHeight, min(byHeight, byWidth)))
    }

    func windowWillResize(_: NSWindow, to proposed: NSSize) -> NSSize { fitted(proposed) }

    /// No longer in front mid-drag: the release of the button won't come here.
    func windowDidResignKey(_: Notification) {
        phone.cancelTouch()
        placeButtons()
    }

    // MARK: Fitting the screen it's on

    /// Each screen remembers the phone's size on it (screens differ: a Retina laptop's, a plain external one's). On a
    /// screen it was on before, the window takes that size again; on a new one it keeps its size; either way, as big
    /// as fits if that's too big there (the screen's visible frame: below the menu bar, above the Dock).
    func windowDidChangeScreen(_: Notification) {
        placeButtons()
        fitScreen()
    }

    /// Sizes changed by the user (dragging the corner, the green button) are remembered for the screen they're on.
    func windowDidResize(_: Notification) {
        placeButtons()
        guard !fitPending, let key = screen.flatMap(Self.key) else { return }
        var sizes = Self.sizes
        sizes[key] = Double(phoneLength)
        UserDefaults.standard.set(sizes, forKey: Self.sizesKey)
    }

    private static let sizesKey = "PhoneSizeByScreen"
    /// The phone's long side, in points, by screen.
    private static var sizes: [String: Double] { UserDefaults.standard.dictionary(forKey: sizesKey) as? [String: Double] ?? [:] }

    /// A screen's identity that lasts across reconnecting it: its display UUID.
    private static func key(_ screen: NSScreen) -> String? {
        guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String
    }

    /// Several screen changes come during one drag: one fit once it ends.
    private var fitPending = false

    private func fitScreen() {
        guard !fitPending else { return }
        fitPending = true
        settle()
    }

    private func settle() {
        // Not while a drag is moving it: once the mouse is let go.
        guard NSEvent.pressedMouseButtons == 0 else {
            return DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.settle() }
        }
        defer { fitPending = false }
        guard let screen else { return }
        var wanted = frame.size
        if let key = Self.key(screen), let long = Self.sizes[key] {
            let unit = phone.size(height: 1000)
            wanted = size(phoneHeight: unit.height >= unit.width ? long : long * unit.height / unit.width)
        }
        let visible = screen.visibleFrame
        let size = fitted(NSSize(width: min(wanted.width, visible.width), height: min(wanted.height, visible.height)))
        guard abs(size.height - frame.height) > 0.5 else { return }
        // In one step, keeping the spot under the pointer under it (the window was just dragged by it), on the screen.
        let mouse = NSEvent.mouseLocation, k = size.width / frame.width
        let anchor = frame.contains(mouse) ? mouse : NSPoint(x: frame.midX, y: frame.maxY)
        let x = min(max(anchor.x - (anchor.x - frame.minX) * k, visible.minX), visible.maxX - size.width)
        let y = min(max(anchor.y - (anchor.y - frame.minY) * k, visible.minY), visible.maxY - size.height)
        setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
    }

    /// After the picture changed shape (the phone turned): the phone keeps its long side and turns, around the same
    /// centre, kept on the screen.
    func fitAspect() {
        let old = frame, long = phoneLength
        let unit = phone.size(height: 1000)
        var size = size(phoneHeight: unit.height >= unit.width ? long : long * unit.height / unit.width)
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        if size.width > visible.width || size.height > visible.height { size = fitted(visible.size) }
        let x = min(max(old.midX - size.width / 2, visible.minX), visible.maxX - size.width)
        let y = min(max(old.midY - size.height / 2, visible.minY), visible.maxY - size.height)
        setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true, animate: isVisible)
    }

    /// Where the window was last (remembered by macOS under its autosave name), or nowhere yet.
    private var hasPlace = false

    /// The first time, in the middle of a screen: the one the setup window is on, where the user is looking. Later,
    /// where it was left.
    func placeFirstTime(on screen: NSScreen?) {
        guard !hasPlace, let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        hasPlace = true
        let size = frame.width > visible.width || frame.height > visible.height ? fitted(visible.size) : frame.size
        setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height),
                 display: true)
    }

    /// Puts the phone in a frame, or takes it out, and fits the window to its new shape.
    func setDeviceFrame(_ art: FrameArt?) {
        phone.art = art
        fitAspect()
    }

    /// Dragging the phone's bottom-right corner (the window's edges are out in the margin), top-left kept in place.
    func resize(from start: NSRect, by dy: CGFloat) {
        let size = fitted(NSSize(width: .greatestFiniteMagnitude, height: start.height + dy))
        setFrame(NSRect(x: start.minX, y: start.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    /// The green button: as big as the screen allows, or back to the size before.
    private var unzoomed: NSRect?
    override func zoom(_: Any?) {
        if let unzoomed {
            self.unzoomed = nil
            return setFrame(unzoomed, display: true, animate: true)
        }
        guard let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        unzoomed = frame
        let size = fitted(visible.size)
        setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height, width: size.width, height: size.height),
                 display: true, animate: true)
    }
}

/// The window's content: says when the pointer comes near the top (the bar, and the top of the phone below it) and
/// when it leaves, for the bar on hover.
private final class HoverView: NSView {
    var onHover: ((Bool) -> Void)?
    /// How far down from the top the pointer brings the bar.
    var topZone: CGFloat = 0
    private var near = false

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    private func pointer(_ event: NSEvent) {
        let now = convert(event.locationInWindow, from: nil).y >= bounds.height - topZone
        guard now != near else { return }
        near = now
        onHover?(now)
    }

    override func mouseEntered(with event: NSEvent) { pointer(event) }
    override func mouseMoved(with event: NSEvent) { pointer(event) }
    override func mouseExited(with _: NSEvent) {
        near = false
        onHover?(false)
    }
}
