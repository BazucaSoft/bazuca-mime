import AppKit

/// Android key codes (android.view.KeyEvent) the app sends.
enum AndroidKey {
    static let home: Int32 = 3
    static let back: Int32 = 4
    static let volumeUp: Int32 = 24
    static let volumeDown: Int32 = 25
    static let power: Int32 = 26
    static let appSwitch: Int32 = 187
    static let wakeUp: Int32 = 224

    private static let metaShift: Int32 = 0x41  // META_SHIFT_ON | META_SHIFT_LEFT_ON
    private static let metaCtrl: Int32 = 0x3000  // META_CTRL_ON | META_CTRL_LEFT_ON

    /// A letter (A–Z, upper case with Shift or Caps Lock), digit or space as an Android key, with Ctrl if held.
    /// Shifted digits and everything else are left to text input: they depend on the keyboard layout, the Mac's and
    /// the phone's might not match.
    static func forKey(_ event: NSEvent) -> (code: Int32, meta: Int32)? {
        let flags = event.modifierFlags
        guard !flags.contains(.option), let base = event.charactersIgnoringModifiers?.lowercased().unicodeScalars,
              base.count == 1, let c = base.first else { return nil }
        var meta: Int32 = flags.contains(.control) ? metaCtrl : 0
        switch c {
        case "a"..."z":
            if flags.contains(.shift) || event.characters?.first?.isUppercase == true { meta |= metaShift }
            return (29 + Int32(c.value - 97), meta)  // KEYCODE_A…
        case "0"..."9" where !flags.contains(.shift):
            return (7 + Int32(c.value - 48), meta)  // KEYCODE_0…
        case " ":
            return (62, meta)  // KEYCODE_SPACE
        default:
            return nil
        }
    }

    /// The Mac's editing commands (from the text input system) as Android keys.
    static let forCommand: [String: Int32] = [
        "insertNewline:": 66, "insertLineBreak:": 66,
        "deleteBackward:": 67, "deleteWordBackward:": 67, "deleteForward:": 112,
        "insertTab:": 61,
        "cancelOperation:": back,  // Esc
        "moveLeft:": 21, "moveRight:": 22, "moveUp:": 19, "moveDown:": 20,
        "moveToBeginningOfLine:": 122, "moveToLeftEndOfLine:": 122, "scrollToBeginningOfDocument:": 122,
        "moveToEndOfLine:": 123, "moveToRightEndOfLine:": 123, "scrollToEndOfDocument:": 123,
        "pageUp:": 92, "scrollPageUp:": 92, "pageDown:": 93, "scrollPageDown:": 93,
    ]
}
