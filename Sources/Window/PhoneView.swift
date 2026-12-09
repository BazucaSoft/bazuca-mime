import AppKit
import AVFoundation

/// The phone: its picture (the video layer) and, over it, the frame with its screen cut out, so the rounded
/// corners and camera hole cover the picture's square corners. Without a frame, the picture has rounded corners
/// of its own. Clicks and drags on the screen are touches; around it, the frame moves the window, and its
/// bottom-right corner resizes it. A soft shadow falls around the phone, in a margin of the view kept for it.
final class PhoneView: NSView, NSTextInputClient {
    /// Room for the shadow on every side.
    static let margin: CGFloat = 38
    /// The shadow: soft and wide, falling a little below the phone, like a window's on the Mac.
    private static let shadowOpacity: Float = 0.55
    private static let shadowRadius: CGFloat = 14
    private static let shadowDrop = CGSize(width: 0, height: -8)

    /// The video's size in the phone's pixels, from the stream; the frame turns when it's wider than tall.
    var videoSize = CGSize(width: 1080, height: 2400) { didSet { layoutLayers() } }
    /// Which way the frame is turned when the phone lies sideways: 1 = top to the left, 3 = to the right.
    var sideways = 1 { didSet { layoutLayers() } }
    /// The phone is asleep (its picture is black): a click or a key wakes it instead of going to it.
    var asleep = false

    /// The frame, or nil for the screen alone; it can change while mirroring.
    var art: FrameArt? { didSet { applyArt() } }
    var showsShadow = true { didSet { shadowLayer.isHidden = !showsShadow } }
    private let video: AVSampleBufferDisplayLayer
    /// Under the rest: casts the shadow of the phone's outline, the frame's (its picture with the screen filled in)
    /// or the screen's.
    private let shadowLayer = CALayer()
    private let frameLayer = CALayer()
    private let flash = CALayer()
    private let notice = NoticeView()
    private let send: (ControlMessage) -> Void
    private var touching = false
    private var resizing: (start: NSPoint, frame: NSRect)?

    init(video: AVSampleBufferDisplayLayer, art: FrameArt?, send: @escaping (ControlMessage) -> Void) {
        self.video = video
        self.art = art
        self.send = send
        if let art { videoSize = art.screen.size }
        super.init(frame: .zero)
        wantsLayer = true
        frameLayer.minificationFilter = .trilinear  // the picture is drawn at a fraction of its pixels
        flash.backgroundColor = .white
        flash.opacity = 0
        shadowLayer.shadowColor = .black
        shadowLayer.shadowOpacity = Self.shadowOpacity
        shadowLayer.shadowRadius = Self.shadowRadius
        shadowLayer.shouldRasterize = true  // drawn once, not again for every frame of the video above it
        for l in [shadowLayer, video, flash, frameLayer] { layer?.addSublayer(l) }
        // Above the notice too, whose layer AppKit adds above these: the frame's rounded screen covers its corners.
        frameLayer.zPosition = 1
        notice.alphaValue = 0
        addSubview(notice)
        applyArt()
    }

    /// What the phone shows but won't share (its screen is black in the mirror), explained over it; nil hides it.
    func showNotice(_ kind: PhoneScreenWatcher.Notice?) {
        if let kind { notice.show(kind) }
        NSAnimationContext.runAnimationGroup { $0.duration = 0.25; notice.animator().alphaValue = kind == nil ? 0 : 1 }
    }

    private func applyArt() {
        frameLayer.contents = art?.image
        frameLayer.isHidden = art == nil
        shadowLayer.contents = art.map(Self.outline)
        video.masksToBounds = art == nil  // its own rounded corners, without a frame to cover them
        layoutLayers()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The frame's picture with its screen filled in: the phone's whole outline, for its shadow. It stays hidden
    /// under the picture and the frame.
    private static func outline(_ art: FrameArt) -> CGImage? {
        let w = Int(art.pixels.width), h = Int(art.pixels.height)
        guard let image = art.image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(.black)
        ctx.fill(CGRect(x: art.screen.minX, y: CGFloat(h) - art.screen.maxY, width: art.screen.width, height: art.screen.height))
        return ctx.makeImage()
    }

    private var turned: Bool { videoSize.width > videoSize.height }
    private var quarterTurns: Int { art != nil && turned ? sideways : 0 }

    /// The frame picture's size as shown (turned with the phone), or the video's without a frame.
    private var pictureSize: CGSize {
        guard let art else { return videoSize }
        return turned ? CGSize(width: art.pixels.height, height: art.pixels.width) : art.pixels
    }

    func size(height: CGFloat) -> NSSize {
        NSSize(width: (height * pictureSize.width / pictureSize.height).rounded(), height: height)
    }

    /// The phone's screen in the turned frame picture, top-left origin, in the picture's pixels.
    private var screenInPicture: CGRect {
        guard let art else { return CGRect(origin: .zero, size: videoSize) }
        let s = art.screen, p = art.pixels
        switch quarterTurns {
        case 1: return CGRect(x: s.minY, y: p.width - s.maxX, width: s.height, height: s.width)
        case 3: return CGRect(x: p.height - s.maxY, y: s.minX, width: s.height, height: s.width)
        default: return s
        }
    }

    /// Where the phone (its frame, or its screen alone) is in the view: inside the shadow's margin. Empty while the
    /// view is smaller than the margin (just made, before the window sizes it): insetting would give a null rect, whose
    /// infinite origin macOS 12 refuses for a view's frame.
    private var phoneRect: CGRect {
        let r = bounds.insetBy(dx: Self.margin, dy: Self.margin)
        return r.isNull ? CGRect(x: bounds.midX, y: bounds.midY, width: 0, height: 0) : r
    }

    /// Where the phone's screen is in the view.
    private var screenRect: CGRect {
        let r = screenInPicture, p = phoneRect, k = p.width / pictureSize.width
        return CGRect(x: p.minX + r.minX * k, y: p.maxY - r.maxY * k, width: r.width * k, height: r.height * k)
    }

    /// The screen's rounded corners, a little softer than a modern phone's (a frame draws its own over the picture).
    private var cornerRadius: CGFloat { min(screenRect.width, screenRect.height) * 0.05 }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        shadowLayer.rasterizationScale = window?.backingScaleFactor ?? 2
    }

    override func layout() {
        super.layout()
        layoutLayers()
    }

    private func layoutLayers() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)  // follow live resizing without lagging animations
        video.frame = screenRect
        flash.frame = screenRect
        flash.cornerRadius = cornerRadius
        notice.frame = screenRect
        notice.layer?.cornerRadius = cornerRadius
        video.cornerRadius = art == nil ? cornerRadius : 0
        if let art {
            let p = phoneRect, k = p.width / pictureSize.width
            let angle: CGFloat = quarterTurns == 1 ? .pi / 2 : quarterTurns == 3 ? -.pi / 2 : 0
            for l in [frameLayer, shadowLayer] {
                l.bounds = CGRect(x: 0, y: 0, width: art.pixels.width * k, height: art.pixels.height * k)
                l.position = CGPoint(x: p.midX, y: p.midY)
                l.setAffineTransform(CGAffineTransform(rotationAngle: angle))
            }
            // The shadow turns with its layer: turned back, it still falls downwards.
            shadowLayer.shadowOffset = Self.shadowDrop.applying(CGAffineTransform(rotationAngle: -angle))
            shadowLayer.shadowPath = nil
        } else {
            shadowLayer.setAffineTransform(.identity)
            shadowLayer.frame = bounds
            shadowLayer.shadowOffset = Self.shadowDrop
            shadowLayer.shadowPath = CGPath(roundedRect: screenRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
        }
        CATransaction.commit()
    }

    /// A white flash over the screen, like a camera's: the screenshot was taken.
    func flashScreen() {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 0.85
        a.toValue = 0
        a.duration = 0.35
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        flash.add(a, forKey: "flash")
    }

    /// A screenshot from the phone (in its own pixels) set in the frame, turned as the phone is.
    func framed(_ shot: NSImage) -> NSImage {
        guard let art else { return shot }
        let size = pictureSize, screen = screenInPicture, turns = quarterTurns
        return NSImage(size: size, flipped: false) { _ in
            shot.draw(in: NSRect(x: screen.minX, y: size.height - screen.maxY, width: screen.width, height: screen.height))
            let t = NSAffineTransform()
            switch turns {
            case 1: t.translateX(by: size.width, yBy: 0); t.rotate(byDegrees: 90)
            case 3: t.translateX(by: 0, yBy: size.height); t.rotate(byDegrees: -90)
            default: break
            }
            t.concat()
            art.image.draw(in: NSRect(origin: .zero, size: art.pixels))
            return true
        }
    }

    // MARK: Mouse

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    /// The phone's bottom-right corner, where it can be resized (outside the screen's rounded corner).
    private var resizeCorner: NSRect { NSRect(x: phoneRect.maxX - 40, y: phoneRect.minY, width: 40, height: 40) }

    override func resetCursorRects() {
        if #available(macOS 15, *) {
            addCursorRect(resizeCorner, cursor: .frameResize(position: .bottomRight, directions: .all))
        } else {
            addCursorRect(resizeCorner, cursor: .crosshair)
        }
    }

    private func point(_ event: NSEvent) -> NSPoint { convert(event.locationInWindow, from: nil) }

    private func onScreen(_ p: NSPoint) -> Bool {
        NSBezierPath(roundedRect: screenRect, xRadius: cornerRadius, yRadius: cornerRadius).contains(p)
    }

    /// A point in the view as a position on the phone's screen, kept on it.
    private func screenPoint(_ p: NSPoint) -> ScreenPoint {
        let r = screenRect
        let x = min(max((p.x - r.minX) / r.width, 0), 1), y = min(max((r.maxY - p.y) / r.height, 0), 1)
        return ScreenPoint(x: Int32(x * videoSize.width), y: Int32(y * videoSize.height),
                           width: UInt16(videoSize.width), height: UInt16(videoSize.height))
    }

    private func wake() {
        send(.key(.down, code: AndroidKey.wakeUp))
        send(.key(.up, code: AndroidKey.wakeUp))
    }

    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        if asleep, onScreen(p) { return wake() }
        if onScreen(p) {
            touching = true
            send(.touch(.down, at: screenPoint(p)))
        } else if resizeCorner.contains(p), let window {
            resizing = (NSEvent.mouseLocation, window.frame)
        } else {
            window?.performDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if touching {
            send(.touch(.move, at: screenPoint(point(event))))
        } else if let (start, frame) = resizing {
            (window as? PhoneWindow)?.resize(from: frame, by: start.y - NSEvent.mouseLocation.y)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if touching { send(.touch(.up, at: screenPoint(point(event)))) }
        touching = false
        resizing = nil
    }

    /// Right click: back (or wakes the screen), as in scrcpy.
    override func rightMouseDown(with _: NSEvent) { send(.backOrScreenOn(.down)) }
    override func rightMouseUp(with _: NSEvent) { send(.backOrScreenOn(.up)) }

    /// Middle click: home.
    /// Moves over the screen without a button hover there, as a mouse does (Android then shows what it has for a
    /// mouse, like the close buttons in Recents). Also while the window isn't in front: the pointer is still over the
    /// phone (and with Universal Control, the window of a Mac driven from another never is).
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    /// Lifts a finger left down: the button's release won't come (the window or the app stopped being in front mid-
    /// drag, or the pointer went to another Mac), and the phone would wait for it, stuck, until touched.
    func cancelTouch() {
        guard touching else { return }
        touching = false
        let p = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        send(.touch(.up, at: screenPoint(p)))
    }

    override func mouseMoved(with event: NSEvent) {
        if touching, NSEvent.pressedMouseButtons & 1 == 0 { cancelTouch() }  // released where this didn't hear it
        let p = point(event)
        guard !asleep, onScreen(p) else { return }
        send(.touch(.hover, at: screenPoint(p)))
    }

    override func otherMouseDown(with _: NSEvent) { send(.key(.down, code: AndroidKey.home)) }
    override func otherMouseUp(with _: NSEvent) { send(.key(.up, code: AndroidKey.home)) }

    override func scrollWheel(with event: NSEvent) {
        let p = point(event)
        guard onScreen(p) else { return }
        // A trackpad gives points, a wheel lines (Android's unit is about a line).
        let k: CGFloat = event.hasPreciseScrollingDeltas ? 1 / 12 : 1
        send(.scroll(at: screenPoint(p), horizontal: Float(-event.scrollingDeltaX * k), vertical: Float(event.scrollingDeltaY * k)))
    }

    // MARK: Clipboard

    /// ⌘C copies the phone's selection; it reaches the Mac's clipboard when the phone reports it.
    @objc func copy(_: Any?) { send(.copy) }

    /// ⌘V puts the Mac's clipboard on the phone and pastes it there.
    @objc func paste(_: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        send(.setClipboard(text, paste: true))
    }

    // MARK: Keyboard

    /// Letters, digits and space are pressed as keys on the phone, as scrcpy does (terminals and web pages listen for
    /// keys, and Ctrl+C has to be one); everything else goes through the Mac's text input, so accents and dead keys
    /// (~ then a → ã) come out as typed, and editing keys (arrows, delete, return…) arrive as commands, sent as
    /// Android keys. ⌘ shortcuts are left to the menus.
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) { return super.keyDown(with: event) }
        if asleep { return wake() }
        if !hasMarkedText(), let (code, meta) = AndroidKey.forKey(event) {
            send(.key(.down, code: code, repeatCount: event.isARepeat ? 1 : 0, meta: meta))
            send(.key(.up, code: code, meta: meta))
            return
        }
        interpretKeyEvents([event])
    }

    func insertText(_ string: Any, replacementRange _: NSRange) {
        markedText = ""
        let text = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        guard !text.isEmpty else { return }
        // Android types plain ASCII as key presses; other characters (ã, ç, emoji) can't be, so they are pasted.
        send(text.allSatisfy(\.isASCII) ? .text(text) : .setClipboard(text, paste: true))
    }

    override func doCommand(by selector: Selector) {
        guard let code = AndroidKey.forCommand[NSStringFromSelector(selector)] else { return }
        send(.key(.down, code: code))
        send(.key(.up, code: code))
    }

    // Marked text: a dead key waiting for its letter. Nothing is shown; the composed letter comes to insertText.
    private var markedText = ""
    func setMarkedText(_ string: Any, selectedRange _: NSRange, replacementRange _: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? string as? String ?? ""
    }
    func unmarkText() { markedText = "" }
    func hasMarkedText() -> Bool { !markedText.isEmpty }
    func markedRange() -> NSRange { hasMarkedText() ? NSRange(location: 0, length: markedText.utf16.count) : NSRange(location: NSNotFound, length: 0) }
    func selectedRange() -> NSRange { NSRange(location: NSNotFound, length: 0) }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func attributedSubstring(forProposedRange _: NSRange, actualRange _: NSRangePointer?) -> NSAttributedString? { nil }
    func characterIndex(for _: NSPoint) -> Int { NSNotFound }
    func firstRect(forCharacterRange _: NSRange, actualRange _: NSRangePointer?) -> NSRect {
        window?.convertToScreen(convert(screenRect, to: nil)) ?? .zero  // where an accent menu would appear
    }
}

/// Over the black picture of a protected screen: what's going on, and what to do.
private final class NoticeView: NSVisualEffectView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let message = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        material = .hudWindow
        blendingMode = .withinWindow
        state = .active
        appearance = NSAppearance(named: .darkAqua)
        wantsLayer = true
        layer?.masksToBounds = true
        icon.symbolConfiguration = .init(pointSize: 44, weight: .light)
        icon.contentTintColor = .white
        title.font = .systemFont(ofSize: 17, weight: .semibold)
        title.alignment = .center
        message.font = .systemFont(ofSize: 12)
        message.textColor = .secondaryLabelColor
        message.alignment = .center
        let stack = NSStackView(views: [icon, title, message])
        stack.orientation = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(14, after: icon)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 28),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -28),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    // Clicks go to the phone underneath, which is still there.
    override func hitTest(_: NSPoint) -> NSView? { nil }

    func show(_ kind: PhoneScreenWatcher.Notice) {
        let (symbol, heading, text) = switch kind {
        case .asleep: ("moon.zzz.fill", "Your phone is asleep", "Click here, or press a key, to wake it.")
        case .fingerprint: ("touchid", "Confirm on your phone",
                            "Your phone is asking for your fingerprint. Android doesn't show this on other screens.")
        case .locked: ("lock.fill", "Your phone is locked", "Unlock it on your phone to continue.")
        case .hidden: ("eye.slash", "Hidden on the Mac",
                       "This app protects its screen, so Android only shows it on the phone itself.")
        }
        icon.image = NSImage(systemSymbolName: symbol, accessibilityDescription: heading)
        title.stringValue = heading
        message.stringValue = text
    }
}
