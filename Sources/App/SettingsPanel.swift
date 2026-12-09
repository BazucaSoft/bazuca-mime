import AppKit

/// The settings popover from the toolbar: the connected phone's options as switches, applied at once, and a
/// screenshot button. The frame's options show only for a phone there's a frame for.
final class SettingsPanel: NSViewController {
    private struct Row {
        let title: String
        let key: WritableKeyPath<Config, Bool>
        let hint: String?
        var frameOnly = false
    }

    private let rows = [
        Row(title: "Device Frame", key: \.phone.showFrame, hint: nil, frameOnly: true),
        Row(title: "Shadow", key: \.phone.shadow, hint: nil),
        Row(title: "Show Touches", key: \.phone.showTouches, hint: "Dots where the screen is touched"),
        Row(title: "Phone Sound", key: \.phone.audio, hint: "Android 11 or later"),
        Row(title: "Phone Screen Off", key: \.phone.screenOff, hint: nil),
        Row(title: "Keep Phone Awake", key: \.phone.stayAwake, hint: "Always while charging, 10 min on battery"),
        Row(title: "Screenshots with Frame", key: \.phone.screenshotFrame, hint: nil, frameOnly: true),
        Row(title: "Toolbar Only on Hover", key: \.phone.toolbarOnHover, hint: "Shows when the pointer nears the top"),
    ]
    private var switches: [NSSwitch] = []
    private let grid = NSGridView(numberOfColumns: 2, rows: 0)

    var onScreenshot: (() -> Void)?
    /// There's a frame for the connected phone.
    var hasFrame = false

    override func loadView() {
        grid.rowSpacing = 10
        grid.columnSpacing = 24
        for (i, row) in rows.enumerated() {
            let title = NSTextField(labelWithString: row.title)
            title.font = .systemFont(ofSize: 13)
            var label: NSView = title
            if let hint = row.hint {
                let small = NSTextField(labelWithString: hint)
                small.font = .systemFont(ofSize: 10)
                small.textColor = .secondaryLabelColor
                let stack = NSStackView(views: [title, small])
                stack.orientation = .vertical
                stack.alignment = .leading
                stack.spacing = 1
                label = stack
            }
            let s = NSSwitch()
            s.controlSize = .small
            s.tag = i
            s.target = self
            s.action = #selector(toggled(_:))
            switches.append(s)
            grid.addRow(with: [label, s])
        }
        grid.column(at: 1).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        for i in 0..<grid.numberOfRows { grid.row(at: i).yPlacement = .center }

        let shot = NSButton(title: "Take Screenshot", target: self, action: #selector(screenshot))
        shot.controlSize = .regular
        shot.image = NSImage(systemSymbolName: "camera", accessibilityDescription: nil)
        shot.imagePosition = .imageLeading
        let note = NSTextField(labelWithString: "Saved to your Desktop  ·  ⌘S")
        note.font = .systemFont(ofSize: 10)
        note.textColor = .secondaryLabelColor
        let footer = NSStackView(views: [shot, note])
        footer.orientation = .vertical
        footer.spacing = 6

        let stack = NSStackView(views: [grid, footer])
        stack.orientation = .vertical
        stack.spacing = 16
        // Margins from a container: a popover sizes its root view to the content and ignores a stack's own insets.
        stack.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 18),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
        ])
        view = container
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        for (i, (s, row)) in zip(switches, rows).enumerated() {
            s.state = config[keyPath: row.key] ? .on : .off
            grid.row(at: i).isHidden = row.frameOnly && !hasFrame
        }
    }

    @objc private func toggled(_ s: NSSwitch) {
        let key = rows[s.tag].key
        config[keyPath: key] = s.state == .on
        config.save()
        Mirroring.shared.optionChanged(key)
    }

    @objc private func screenshot() { onScreenshot?() }
}
