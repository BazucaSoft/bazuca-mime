import AppKit

/// The floating bar above the phone, as in the iOS Simulator: the window's buttons, the phone's name and Android
/// version, and buttons for Home, Recent Apps, a screenshot, turning the phone and the settings. Liquid Glass on macOS 26 and
/// later, frosted glass before. Dragging it anywhere but on a button moves the window.
final class PhoneToolbar: NSView {
    static let height: CGFloat = 40

    /// Its shadow, lighter than the phone's, which it would otherwise darken just below.
    static func shadow() -> NSShadow {
        let s = NSShadow()
        s.shadowColor = NSColor(white: 0, alpha: 0.25)
        s.shadowBlurRadius = 8
        s.shadowOffset = NSSize(width: 0, height: -2)
        return s
    }
    private static let cornerRadius: CGFloat = 14

    var onHome: (() -> Void)?
    var onRecents: (() -> Void)?
    var onScreenshot: (() -> Void)?
    var onRotate: (() -> Void)?
    var onSettings: ((NSView) -> Void)?

    private let name = NSTextField(labelWithString: "")
    private let system = NSTextField(labelWithString: "")
    private var rotateButton: NSButton?
    /// Where the window's buttons go.
    let lightsSpace = NSView()

    /// Greyed out while the app on the phone keeps it upright (or sideways): turning would do nothing.
    var canRotate = true {
        didSet {
            rotateButton?.isEnabled = canRotate
            rotateButton?.toolTip = canRotate ? "Rotate" : "This app doesn't turn"
        }
    }

    init() {
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)

        // Room for the window's own close, minimize and zoom buttons, which the window puts here (see PhoneWindow).
        lightsSpace.widthAnchor.constraint(equalToConstant: 54).isActive = true
        lightsSpace.heightAnchor.constraint(equalToConstant: 16).isActive = true

        name.font = .systemFont(ofSize: 12, weight: .semibold)
        system.font = .systemFont(ofSize: 10)
        system.textColor = .secondaryLabelColor
        let titles = NSStackView(views: [name, system])
        titles.orientation = .vertical
        titles.alignment = .leading
        titles.spacing = 0
        for label in [name, system] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }

        let rotate = button("rotate.right", "Rotate", #selector(rotatePressed))
        rotateButton = rotate
        let buttons = NSStackView(views: [
            button("house", "Home", #selector(homePressed)),
            button("square.on.square", "Recent Apps", #selector(recentsPressed)),
            button("camera", "Screenshot", #selector(screenshotPressed)),
            rotate,
            button("slider.horizontal.3", "Settings", #selector(settingsPressed(_:))),
        ])
        buttons.spacing = 2

        // The empty view between the titles and the buttons takes the room left, so the buttons sit at the right end.
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [lightsSpace, titles, gap, buttons])
        row.distribution = .fill
        row.alignment = .centerY
        row.spacing = 12
        row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 6)

        let glass = Self.glass(around: row)
        glass.frame = bounds
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// The bar's material, holding its content.
    private static func glass(around content: NSView) -> NSView {
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView()
            glass.cornerRadius = cornerRadius
            glass.contentView = content
            return glass
        }
        let frosted = NSVisualEffectView()
        frosted.material = .hudWindow
        frosted.blendingMode = .behindWindow
        frosted.state = .active
        frosted.wantsLayer = true
        frosted.layer?.cornerRadius = cornerRadius
        frosted.layer?.masksToBounds = true
        frosted.layer?.borderWidth = 0.5
        frosted.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        // Pinned to its edges: with autoresizing, a stack view keeps to its own fitting size (seen on macOS 12), so the
        // buttons wouldn't reach the right end nor sit in the middle.
        content.translatesAutoresizingMaskIntoConstraints = false
        frosted.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: frosted.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: frosted.trailingAnchor),
            content.topAnchor.constraint(equalTo: frosted.topAnchor),
            content.bottomAnchor.constraint(equalTo: frosted.bottomAnchor),
        ])
        return frosted
    }

    // Clicks on the labels and the glass come up here (the buttons keep theirs).
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }

    var phoneName: String { name.stringValue }

    func setPhone(name: String, system: String) {
        self.name.stringValue = name
        self.system.stringValue = system
    }

    private func button(_ symbol: String, _ label: String, _ action: Selector) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(), target: self, action: action)
        b.isBordered = false
        b.symbolConfiguration = .init(pointSize: 13, weight: .medium)
        b.contentTintColor = .labelColor
        b.toolTip = label
        b.widthAnchor.constraint(equalToConstant: 28).isActive = true
        b.heightAnchor.constraint(equalToConstant: 28).isActive = true
        return b
    }

    @objc private func homePressed() { onHome?() }
    @objc private func recentsPressed() { onRecents?() }
    @objc private func screenshotPressed() { onScreenshot?() }
    @objc private func rotatePressed() { onRotate?() }
    @objc private func settingsPressed(_ sender: NSButton) { onSettings?(sender) }
}

