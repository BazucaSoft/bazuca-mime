import AppKit

/// What the app's window shows: an illustrated header, a title and message, a note in small print, and optionally a
/// progress bar and buttons. Used for setting up scrcpy, pairing a phone and problems while mirroring.
struct Sheet {
    enum Art: Equatable {
        case download, connecting, success, problem
        case code(CGImage)  // a QR code for the phone to scan, in place of the phone
    }
    enum Progress { case fraction(Double), busy }
    struct Button {
        var title: String
        var action: () -> Void
    }

    var art: Art
    var title: String
    var message: String
    var note: String? = nil
    var link: (text: String, url: URL)? = nil  // the words of the note that open a page
    var field: String? = nil  // a text field, with this placeholder; the primary button reads it (SheetWindow.fieldText)
    var progress: Progress? = nil
    var detail: String? = nil  // under the bar, e.g. "4.2 MB of 12.6 MB"
    var primary: Button? = nil
    var secondary: Button? = nil
}

/// The one window: shown again with new content as a setup goes on, so it never jumps around.
final class SheetWindow: NSObject, NSWindowDelegate {
    static let shared = SheetWindow()

    /// Called when the window is closed with its close button (not by a button action).
    var onClose: (() -> Void)?

    private var window: NSWindow?
    private let hero = HeroView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let messageLabel = NSTextField(wrappingLabelWithString: "")
    private let noteView = NoteView(width: SheetWindow.width - 2 * SheetWindow.margin)
    private let field = NSTextField()
    private let bar = ProgressBar()
    private let detailLabel = NSTextField(labelWithString: "")
    private let progressStack = NSStackView()
    private let primaryButton = PillButton(style: .primary)
    private let secondaryButton = PillButton(style: .secondary)
    private let buttonRow = NSStackView()
    private var primaryAction: (() -> Void)?
    private var secondaryAction: (() -> Void)?
    private var timer: Timer?
    private var lastTick = Date()
    private var closingByButton = false

    private static let width: CGFloat = 440
    private static let margin: CGFloat = 34
    private static let inset: CGFloat = 14  // the header's, from the window's sides

    var isVisible: Bool { window?.isVisible ?? false }
    /// The screen it's open on.
    var screen: NSScreen? { isVisible ? window?.screen : nil }
    /// Counts the screens shown, so whoever showed one can tell when it's been replaced.
    private(set) var shown = 0
    /// What's typed in the text field.
    var fieldText: String { field.stringValue }

    /// Changes the small text under the progress bar, leaving the rest (and what's typed) as it is.
    func setDetail(_ s: String) { detailLabel.stringValue = s }

    func show(_ s: Sheet) {
        shown += 1
        let w = window ?? makeWindow()
        if w.firstResponder === noteView { w.makeFirstResponder(nil) }  // its link was clicked: let go of the old note
        hero.art = s.art
        titleLabel.stringValue = s.title
        messageLabel.stringValue = s.message
        noteView.text = noteText(s.note ?? "", link: s.link)
        noteView.isHidden = s.note == nil
        field.stringValue = ""
        field.placeholderString = s.field
        field.isHidden = s.field == nil
        switch s.progress {
        case .fraction(let f)?:
            if bar.busy { bar.reset() }  // from "finding" to downloading: start from empty, not from the full busy bar
            bar.busy = false
            bar.target = f
            hero.fill = f
            hero.busy = false
        case .busy?:
            bar.busy = true  // the phone's screen stays as it was: empty while finding, full once downloaded
            hero.busy = true
        case nil:
            bar.target = 0
            bar.reset()
            hero.fill = s.art == .success ? 1 : nil
            hero.busy = false
        }
        progressStack.isHidden = s.progress == nil
        detailLabel.stringValue = s.detail ?? " "
        configure(primaryButton, s.primary) { self.primaryAction = $0 }
        configure(secondaryButton, s.secondary) { self.secondaryAction = $0 }
        buttonRow.isHidden = s.primary == nil && s.secondary == nil
        resize(w)
        if s.field != nil { w.makeFirstResponder(field) }
        // Progress updates come many times a second: only a window that wasn't open comes to the front.
        guard !w.isVisible else { return }
        w.center()
        startTimer()
        bringToFront()
    }

    /// Brings the window in front of every app's, even when macOS doesn't make this app the active one (a warning
    /// can come long after the last click); it asks to be active too, so the close button shows in colour.
    func bringToFront() {
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        window?.orderFrontRegardless()
        window?.makeKey()
    }

    func close() {
        closingByButton = true
        window?.close()
        closingByButton = false
    }

    /// The note, centred, with its link.
    private func noteText(_ note: String, link: (text: String, url: URL)?) -> NSAttributedString {
        let centred = NSMutableParagraphStyle()
        centred.alignment = .center
        let text = NSMutableAttributedString(string: note, attributes: [
            .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: centred,
        ])
        if let link, let range = note.range(of: link.text) {
            text.addAttribute(.link, value: link.url, range: NSRange(range, in: note))
        }
        return text
    }

    private func configure(_ b: PillButton, _ spec: Sheet.Button?, _ set: (@escaping () -> Void) -> Void) {
        b.isHidden = spec == nil
        b.title = spec?.title ?? ""
        b.invalidateIntrinsicContentSize()
        b.needsDisplay = true
        set(spec?.action ?? {})
    }

    // MARK: Building

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 420),
                         styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.title = "Bazuca Mime"
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.delegate = self
        w.backgroundColor = .windowBackgroundColor
        // Only the close button, like other setup windows: minimise and zoom would just sit there disabled.
        w.standardWindowButton(.miniaturizeButton)?.isHidden = true
        w.standardWindowButton(.zoomButton)?.isHidden = true
        // An empty toolbar makes the title bar as tall as modern windows': without it the close button sits so close
        // to the rounded corner that the corner clips it into an oval.
        w.toolbar = NSToolbar()
        w.toolbarStyle = .unifiedCompact
        w.titlebarSeparatorStyle = .none

        let content = NSView()
        w.contentView = content

        hero.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(hero)

        titleLabel.font = rounded(22, .bold)
        titleLabel.alignment = .center
        titleLabel.textColor = .labelColor
        messageLabel.font = .systemFont(ofSize: 13)
        messageLabel.textColor = .secondaryLabelColor
        messageLabel.alignment = .center
        messageLabel.preferredMaxLayoutWidth = Self.width - 2 * Self.margin
        field.font = .monospacedDigitSystemFont(ofSize: 22, weight: .medium)
        field.alignment = .center
        field.bezelStyle = .roundedBezel
        field.translatesAutoresizingMaskIntoConstraints = false

        detailLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.alignment = .center
        progressStack.orientation = .vertical
        progressStack.spacing = 8
        progressStack.addArrangedSubview(bar)
        progressStack.addArrangedSubview(detailLabel)
        bar.translatesAutoresizingMaskIntoConstraints = false

        primaryButton.target = self
        primaryButton.action = #selector(primaryClicked)
        primaryButton.keyEquivalent = "\r"
        secondaryButton.target = self
        secondaryButton.action = #selector(secondaryClicked)
        secondaryButton.keyEquivalent = "\u{1b}"
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 10
        buttonRow.addArrangedSubview(secondaryButton)
        buttonRow.addArrangedSubview(primaryButton)
        buttonRow.setHuggingPriority(.required, for: .horizontal)  // stays centred, also with one button

        let stack = NSStackView(views: [titleLabel, messageLabel, noteView, field, progressStack, buttonRow])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 8
        stack.setCustomSpacing(22, after: messageLabel)
        stack.setCustomSpacing(22, after: noteView)
        stack.setCustomSpacing(22, after: field)
        stack.setCustomSpacing(22, after: progressStack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)

        NSLayoutConstraint.activate([
            // A card below the title bar: on its colours, the close button's light rim would blend in and make it
            // look oval.
            hero.topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            hero.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.inset),
            hero.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.inset),
            hero.heightAnchor.constraint(equalToConstant: 200),
            stack.topAnchor.constraint(equalTo: hero.bottomAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.margin),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Self.margin),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -26),
            content.widthAnchor.constraint(equalToConstant: Self.width),
            bar.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.margin),
            messageLabel.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.margin),
            noteView.widthAnchor.constraint(equalToConstant: Self.width - 2 * Self.margin),
            field.widthAnchor.constraint(equalToConstant: 170),
        ])
        window = w
        return w
    }

    /// Fits the height to the content, keeping the top edge where it is.
    private func resize(_ w: NSWindow) {
        guard let content = w.contentView else { return }
        content.layoutSubtreeIfNeeded()
        let size = NSSize(width: Self.width, height: content.fittingSize.height)
        var frame = w.frameRect(forContentRect: NSRect(origin: .zero, size: size))
        guard frame.height != w.frame.height else { return }
        frame.origin = NSPoint(x: w.frame.minX, y: w.frame.maxY - frame.height)
        w.setFrame(frame, display: true, animate: w.isVisible)
    }

    // MARK: Animation

    /// 60 frames a second, only while the window is open.
    private func startTimer() {
        timer?.invalidate()
        lastTick = Date()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = Date()
            let dt = min(0.1, now.timeIntervalSince(self.lastTick))
            self.lastTick = now
            self.hero.tick(dt)
            self.bar.tick(dt)
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func windowWillClose(_: Notification) {
        timer?.invalidate()
        timer = nil
        if !closingByButton { onClose?() }
    }

    @objc private func primaryClicked() { primaryAction?() }
    @objc private func secondaryClicked() { secondaryAction?() }
}

// MARK: - Drawing

private func rounded(_ size: CGFloat, _ weight: NSFont.Weight) -> NSFont {
    let f = NSFont.systemFont(ofSize: size, weight: weight)
    return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
}

private func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> NSColor { NSColor(srgbRed: r, green: g, blue: b, alpha: 1) }

/// The app's colours: the icon's magenta and plum, a brighter pink for what fills up, and reds for problems.
private let plumLight = rgb(0.62, 0.11, 0.46)  // #9F1D76
private let plumDark = rgb(0.29, 0.05, 0.26)   // #4A0E42
private let pink = rgb(0.94, 0.36, 0.67)       // #F05BAB
private let redLight = rgb(0.90, 0.28, 0.33)   // #E5484D
private let redDark = rgb(0.42, 0.06, 0.20)    // #6B1033

/// The header: a gradient with drifting bubbles, and the phone from the icon floating in the middle with a badge.
/// The note under the message: a text view, not a label, since only a text view shows the pointing hand over its
/// link (a label shows the text cursor there) and opens it with one click. As tall as its text.
final class NoteView: NSTextView {
    private let storage = NSTextStorage()  // a text view built on its own container doesn't keep the storage

    init(width: CGFloat) {
        let layout = NSLayoutManager(), container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 0), textContainer: container)
        isEditable = false
        isSelectable = true  // links only open in selectable text
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
    }

    required init?(coder: NSCoder) { fatalError() }

    var text: NSAttributedString {
        get { storage }
        set {
            storage.setAttributedString(newValue)
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        guard let layout = layoutManager, let container = textContainer else { return super.intrinsicContentSize }
        layout.ensureLayout(for: container)
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(layout.usedRect(for: container).height))
    }
}

/// While downloading, its screen fills up like a glass of water.
final class HeroView: NSView {
    var art: Sheet.Art = .download { didSet { needsDisplay = true } }
    var fill: Double? { didSet { if fill == nil { level = 0 } } }  // 0...1; nil = empty screen
    var busy = false
    private var level = 0.0   // the drawn fill, easing toward `fill`
    private var phase = 0.0   // seconds, for the bobbing, waves and shimmer

    override var isFlipped: Bool { false }
    override var mouseDownCanMoveWindow: Bool { true }

    func tick(_ dt: Double) {
        phase += dt
        if let fill { level += (fill - level) * min(1, dt * 5) }
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        let b = bounds
        NSBezierPath(roundedRect: b, xRadius: 16, yRadius: 16).addClip()  // also keeps the bubbles in (views don't clip since macOS 14)
        let light = art == .problem ? redLight : plumLight
        let dark = art == .problem ? redDark : plumDark
        NSGradient(starting: light, ending: dark)?.draw(in: b, angle: -65)

        NSColor.white.withAlphaComponent(0.09).setFill()
        for (x, y, r, s) in [(0.10, 0.78, 50.0, 0.0), (0.88, 0.28, 70.0, 1.7), (0.74, 0.92, 26.0, 3.1), (0.22, 0.14, 20.0, 4.4), (0.95, 0.85, 12.0, 2.2)] {
            let dx = sin(phase * 0.4 + s) * 6, dy = cos(phase * 0.3 + s) * 5
            NSBezierPath(ovalIn: NSRect(x: b.width * x + dx - r, y: b.height * y + dy - r, width: 2 * r, height: 2 * r)).fill()
        }
        if case .code(let code) = art { return drawCode(code, in: b) }

        // The phone, bobbing gently: a modern one, all screen with thin even bezels, a punch-hole camera and
        // the power and volume keys on the right.
        let w = 74.0, h = 156.0
        let bob = sin(phase * 1.7) * 3
        let phone = NSRect(x: b.midX - w / 2, y: b.midY - h / 2 - 4 + bob, width: w, height: h)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 20
        shadow.shadowOffset = NSSize(width: 0, height: -10)
        shadow.set()
        NSColor.white.setFill()
        for (top, length) in [(34.0, 15.0), (58.0, 26.0)] {  // power, volume
            NSBezierPath(roundedRect: NSRect(x: phone.maxX - 1, y: phone.maxY - top - length, width: 2.6, height: length),
                         xRadius: 1.3, yRadius: 1.3).fill()
        }
        NSBezierPath(roundedRect: phone, xRadius: 20, yRadius: 20).fill()
        NSGraphicsContext.restoreGraphicsState()

        let bezel = 3.6
        let screen = phone.insetBy(dx: bezel, dy: bezel)
        let screenPath = NSBezierPath(roundedRect: screen, xRadius: 20 - bezel, yRadius: 20 - bezel)
        dark.blended(withFraction: 0.25, of: .black)?.setFill()
        screenPath.fill()

        NSGraphicsContext.saveGraphicsState()
        screenPath.addClip()
        if level > 0.001 {
            // Liquid with a wavy top; the wave calms down when full.
            let top = screen.minY + screen.height * level
            let amp = 2.6 * (1 - pow(level, 4))
            let liquid = NSBezierPath()
            liquid.move(to: NSPoint(x: screen.minX, y: screen.minY))
            var x = screen.minX
            while x <= screen.maxX + 1 {
                liquid.line(to: NSPoint(x: x, y: top + sin(x / 7 + phase * 4) * amp))
                x += 2
            }
            liquid.line(to: NSPoint(x: screen.maxX, y: screen.minY))
            liquid.close()
            NSGradient(starting: pink, ending: pink.blended(withFraction: 0.35, of: light) ?? pink)?.draw(in: liquid, angle: 90)
        }
        if busy {
            // A light sweeping across the screen.
            let span = screen.width + 120
            let x = screen.minX - 60 + (phase * 70).truncatingRemainder(dividingBy: span)
            let band = NSBezierPath()
            band.move(to: NSPoint(x: x, y: screen.minY))
            band.line(to: NSPoint(x: x + 26, y: screen.minY))
            band.line(to: NSPoint(x: x + 66, y: screen.maxY))
            band.line(to: NSPoint(x: x + 40, y: screen.maxY))
            band.close()
            NSColor.white.withAlphaComponent(0.22).setFill()
            band.fill()
        }
        NSGraphicsContext.restoreGraphicsState()

        // Punch-hole camera, with a glint on the lens.
        let cam = NSPoint(x: screen.midX, y: screen.maxY - 8.5)
        rgb(0.04, 0.06, 0.05).setFill()
        NSBezierPath(ovalIn: NSRect(x: cam.x - 3.4, y: cam.y - 3.4, width: 6.8, height: 6.8)).fill()
        NSColor.white.withAlphaComponent(0.35).setFill()
        NSBezierPath(ovalIn: NSRect(x: cam.x + 0.4, y: cam.y + 0.6, width: 1.6, height: 1.6)).fill()

        drawBadge(center: NSPoint(x: phone.maxX - 2, y: phone.minY + 18), color: dark)
    }

    /// The QR code on a white card, still (a phone's camera reads it better), its modules kept sharp.
    private func drawCode(_ code: CGImage, in b: NSRect) {
        let side = 180.0
        let card = NSRect(x: b.midX - side / 2, y: b.midY - side / 2, width: side, height: side)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 16
        shadow.shadowOffset = NSSize(width: 0, height: -6)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(roundedRect: card, xRadius: 18, yRadius: 18).fill()
        NSGraphicsContext.restoreGraphicsState()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.interpolationQuality = .none
        ctx.draw(code, in: card.insetBy(dx: 20, dy: 20))  // the quiet zone a scanner wants: 4 modules or more
        ctx.restoreGState()
    }

    private func drawBadge(center c: NSPoint, color: NSColor) {
        let r = 22.0
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.25)
        shadow.shadowBlurRadius = 8
        shadow.shadowOffset = NSSize(width: 0, height: -3)
        shadow.set()
        NSColor.white.setFill()
        NSBezierPath(ovalIn: NSRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)).fill()
        NSGraphicsContext.restoreGraphicsState()

        let g = NSBezierPath()
        g.lineWidth = 4
        g.lineCapStyle = .round
        g.lineJoinStyle = .round
        color.setStroke()
        switch art {
        case .download:
            let drop = busy ? 0 : sin(phase * 3) * 1.5
            g.move(to: NSPoint(x: c.x, y: c.y + 9 + drop))
            g.line(to: NSPoint(x: c.x, y: c.y - 5 + drop))
            g.move(to: NSPoint(x: c.x - 6.5, y: c.y + 1.5 + drop))
            g.line(to: NSPoint(x: c.x, y: c.y - 5 + drop))
            g.line(to: NSPoint(x: c.x + 6.5, y: c.y + 1.5 + drop))
            g.move(to: NSPoint(x: c.x - 8, y: c.y - 10))
            g.line(to: NSPoint(x: c.x + 8, y: c.y - 10))
            g.stroke()
        case .connecting:
            // Wi-Fi waves, rippling outwards.
            g.lineWidth = 3.2
            let base = NSPoint(x: c.x, y: c.y - 8)
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: base.x - 2.4, y: base.y - 2.4, width: 4.8, height: 4.8)).fill()
            for (i, r) in [7.0, 12.5].enumerated() {
                let pulse = 0.55 + 0.45 * sin(phase * 4 - Double(i) * 1.2)
                color.withAlphaComponent(pulse).setStroke()
                let arc = NSBezierPath()
                arc.appendArc(withCenter: base, radius: r, startAngle: 45, endAngle: 135)
                arc.lineWidth = 3.2
                arc.lineCapStyle = .round
                arc.stroke()
            }
            return
        case .success:
            g.lineWidth = 4.5
            g.move(to: NSPoint(x: c.x - 8.5, y: c.y + 0.5))
            g.line(to: NSPoint(x: c.x - 2.5, y: c.y - 6))
            g.line(to: NSPoint(x: c.x + 9, y: c.y + 7))
            g.stroke()
        case .code:
            break  // drawn without the phone
        case .problem:
            g.move(to: NSPoint(x: c.x, y: c.y + 9))
            g.line(to: NSPoint(x: c.x, y: c.y - 2))
            g.stroke()
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: c.x - 2.6, y: c.y - 10.6, width: 5.2, height: 5.2)).fill()
        }
    }
}

/// A capsule bar with a pink gradient that glides to new values; striped and moving while busy.
final class ProgressBar: NSView {
    var target = 0.0
    var busy = false
    private var shown = 0.0
    private var phase = 0.0

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 10) }

    func reset() { shown = 0 }

    func tick(_ dt: Double) {
        phase += dt
        shown += ((busy ? 1 : target) - shown) * min(1, dt * 6)
        needsDisplay = true
    }

    override func draw(_: NSRect) {
        let b = bounds
        let radius = b.height / 2
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect: b, xRadius: radius, yRadius: radius).fill()

        let width = max(b.height, b.width * min(1, max(0, shown)))
        guard shown > 0.002 else { return }
        let fill = NSRect(x: 0, y: 0, width: width, height: b.height)
        let path = NSBezierPath(roundedRect: fill, xRadius: radius, yRadius: radius)
        NSGradient(starting: plumLight, ending: pink)?.draw(in: path, angle: 0)

        NSGraphicsContext.saveGraphicsState()
        path.addClip()
        if busy {
            NSColor.white.withAlphaComponent(0.25).setFill()
            let step = 16.0
            var x = -step * 2 + (phase * 28).truncatingRemainder(dividingBy: step)
            while x < width + step {
                let s = NSBezierPath()
                s.move(to: NSPoint(x: x, y: 0))
                s.line(to: NSPoint(x: x + step / 2, y: 0))
                s.line(to: NSPoint(x: x + step / 2 + b.height, y: b.height))
                s.line(to: NSPoint(x: x + b.height, y: b.height))
                s.close()
                s.fill()
                x += step
            }
        }
        NSColor.white.withAlphaComponent(0.28).setFill()  // gloss
        NSBezierPath(rect: NSRect(x: 0, y: b.height / 2, width: width, height: b.height / 2)).fill()
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// Capsule buttons: magenta for the main action, a soft grey for the other.
final class PillButton: NSButton {
    enum Style { case primary, secondary }
    private let style: Style
    private var hovering = false { didSet { needsDisplay = true } }

    init(style: Style) {
        self.style = style
        super.init(frame: .zero)
        isBordered = false
        focusRingType = .none
        setButtonType(.momentaryPushIn)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var label: NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: rounded(14, .semibold),
            .foregroundColor: style == .primary ? NSColor.white : NSColor.labelColor,
        ])
    }

    override var intrinsicContentSize: NSSize { NSSize(width: max(104, ceil(label.size().width) + 44), height: 34) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with _: NSEvent) { hovering = true }
    override func mouseExited(with _: NSEvent) { hovering = false }

    override func draw(_: NSRect) {
        let r = bounds.insetBy(dx: 1, dy: 1)
        let path = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        let pressed = isHighlighted
        switch style {
        case .primary:
            // Between the pink and the icon's magenta, so the white title stays readable.
            var top = rgb(0.82, 0.24, 0.56), bottom = plumLight
            if hovering && !pressed { top = top.blended(withFraction: 0.12, of: .white) ?? top }
            if pressed { top = top.blended(withFraction: 0.2, of: .black) ?? top; bottom = bottom.blended(withFraction: 0.2, of: .black) ?? bottom }
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = plumDark.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = pressed ? 2 : 5
            shadow.shadowOffset = NSSize(width: 0, height: -2)
            shadow.set()
            bottom.setFill()
            path.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGradient(starting: top, ending: bottom)?.draw(in: path, angle: -90)
        case .secondary:
            NSColor.labelColor.withAlphaComponent(pressed ? 0.16 : hovering ? 0.11 : 0.07).setFill()
            path.fill()
        }
        let l = label
        let s = l.size()
        l.draw(at: NSPoint(x: bounds.midX - s.width / 2, y: bounds.midY - s.height / 2))
    }
}
