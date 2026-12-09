import Foundation

/// A point on the phone's screen, in the video's pixels, with the video size it refers to (the server drops events
/// meant for another size, e.g. sent while the phone was turning).
struct ScreenPoint {
    var x, y: Int32
    var width, height: UInt16
}

/// Messages to scrcpy's server on the phone, sent on the control socket. Big-endian, laid out as the server's
/// ControlMessageReader.java reads them (scrcpy 5.0.1).
enum ControlMessage {
    enum Action: UInt8 { case down = 0, up = 1, move = 2, hover = 7 }  // Android's KeyEvent and MotionEvent actions

    case key(Action, code: Int32, repeatCount: Int32 = 0, meta: Int32 = 0)  // meta: Android's META_* flags
    case text(String)
    case touch(Action, at: ScreenPoint)
    case scroll(at: ScreenPoint, horizontal: Float, vertical: Float)
    case backOrScreenOn(Action)
    case expandNotificationPanel
    case copy                                   // copies the phone's selection; it comes back as a clipboard message
    case setClipboard(String, paste: Bool)
    case setDisplayPower(on: Bool)
    case resetVideo                             // the capture and encoder start over: a new picture right away

    /// The mouse pointer: the server makes primary-button presses with it touches, as a finger would, and moves without
    /// a button hover, as a mouse's (Android then shows what it has for a mouse, like the close buttons in Recents).
    private static let mousePointer: Int64 = -1
    private static let primaryButton: Int32 = 1

    var data: Data {
        var w = MessageWriter()
        switch self {
        case let .key(action, code, repeatCount, meta):
            w.u8(0, action.rawValue)
            w.i32(code, repeatCount, meta)
        case let .text(s):
            w.u8(1)
            w.string(s)
        case let .touch(action, p):
            w.u8(2, action.rawValue)
            w.i64(Self.mousePointer)
            w.point(p)
            let pressed = action == .down || action == .move
            w.u16(pressed ? .max : 0)  // pressure, 0…1 as a 16-bit fraction
            w.i32(action == .down || action == .up ? Self.primaryButton : 0, pressed ? Self.primaryButton : 0)  // action button, buttons
        case let .scroll(p, h, v):
            w.u8(3)
            w.point(p)
            w.i16(Self.fixed(h), Self.fixed(v))
            w.i32(0)  // buttons
        case let .backOrScreenOn(action):
            w.u8(4, action.rawValue)
        case .expandNotificationPanel:
            w.u8(5)
        case .copy:
            w.u8(8, 1)  // copy key: COPY
        case let .setClipboard(s, paste):
            w.u8(9)
            w.i64(0)  // sequence: no acknowledgement wanted
            w.u8(paste ? 1 : 0)
            w.string(s)
        case let .setDisplayPower(on):
            w.u8(10, on ? 1 : 0)
        case .resetVideo:
            w.u8(17)
        }
        return w.data
    }

    /// Scroll amounts travel as signed 16-bit fractions of 16 (the server multiplies them back).
    private static func fixed(_ v: Float) -> Int16 {
        let f = max(-1, min(1, v / 16))
        return f >= 1 ? Int16.max : Int16(f * 32768)
    }
}

/// What the server sends back on the control socket (its DeviceMessageWriter.java): only the clipboard is used.
enum DeviceMessage {
    case clipboard(String)
    case other

    /// Reads one message, or nil when the socket closed.
    static func read(from socket: Socket) -> DeviceMessage? {
        guard let type = socket.read(1)?.first else { return nil }
        switch type {
        case 0:
            guard let n = socket.readUInt32(), let text = socket.read(Int(n)) else { return nil }
            return .clipboard(String(decoding: text, as: UTF8.self))
        case 1:  // clipboard acknowledgement: sequence
            return socket.read(8) == nil ? nil : .other
        case 2:  // UHID output: id, then a 16-bit length and the data
            guard socket.read(2) != nil, let n = socket.read(2) else { return nil }
            return socket.read(Int(n[n.startIndex]) << 8 | Int(n[n.startIndex + 1])) == nil ? nil : .other
        default:
            return nil  // unknown: the stream can't be followed any more
        }
    }
}

// MARK: - Big-endian encoding

/// Builds a message field by field. Each method names its width, so a bare number literal can't end up the wrong
/// size (an untyped literal is an Int: 8 bytes).
private struct MessageWriter {
    private(set) var data = Data()

    mutating func u8(_ values: UInt8...) { data.append(contentsOf: values) }
    mutating func u16(_ values: UInt16...) { values.forEach { data.appendBigEndian($0) } }
    mutating func i16(_ values: Int16...) { values.forEach { data.appendBigEndian($0) } }
    mutating func i32(_ values: Int32...) { values.forEach { data.appendBigEndian($0) } }
    mutating func i64(_ value: Int64) { data.appendBigEndian(value) }

    mutating func point(_ p: ScreenPoint) {
        i32(p.x, p.y)
        u16(p.width, p.height)
    }

    /// UTF-8 with a 32-bit length before it.
    mutating func string(_ s: String) {
        let utf8 = Data(s.utf8)
        data.appendBigEndian(UInt32(utf8.count))
        data.append(utf8)
    }
}

extension Data {
    mutating func appendBigEndian<T: FixedWidthInteger>(_ value: T) {
        Swift.withUnsafeBytes(of: value.bigEndian) { append(contentsOf: $0) }
    }
}
