import Foundation

/// One mirroring session with scrcpy's server on the phone (protocol of scrcpy 5.0.1, see its doc/develop.md):
/// the server is pushed and started over adb, an adb tunnel brings its sockets to localhost, and then
/// - the video socket carries H.264, shown by `video` (the window's, so a new session can take over the same picture),
/// - the audio socket raw PCM, played by an AudioPlayer,
/// - the control socket takes touches and keys one way and brings the phone's clipboard the other.
final class MirrorSession {
    enum Failure: LocalizedError {
        case server(String)
        case lost

        var errorDescription: String? {
            switch self {
            case .server(let detail): "The phone didn't start mirroring. \(detail)"
            case .lost: "The connection to the phone was lost."
            }
        }
    }

    let video: VideoStream
    /// Called on the main thread: the phone's name, once connected.
    var onConnected: ((String) -> Void)?
    /// Called on the main thread when the picture's size changes (it started, or the phone turned).
    var onVideoSize: ((CGSize) -> Void)?
    /// Called on the main thread with text copied on the phone.
    var onClipboard: ((String) -> Void)?
    /// Called once on the main thread when the session ends by itself; not after stop().
    var onEnd: ((Failure) -> Void)?

    private let tools: Scrcpy
    private let options: PhoneOptions
    private let controlQueue = DispatchQueue(label: "control")

    /// Shared between the main thread and the connecting and reading threads, behind `lock`.
    private let lock = NSLock()
    private var server: Process?
    private var sockets: [Socket] = []
    private var control: Socket?
    private var stopped = false
    private var serverErrors: [String] = []

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    init(tools: Scrcpy, options: PhoneOptions, video: VideoStream) {
        self.tools = tools
        self.options = options
        self.video = video
    }

    /// Connects in the background; onConnected or onEnd follows.
    func start() {
        Thread.detachNewThread { [self] in
            do {
                try connect()
            } catch {
                DispatchQueue.main.async { self.end(error as? Failure ?? .server(error.localizedDescription)) }
            }
        }
    }

    func stop() {
        let (open, p) = locked { () -> ([Socket], Process?) in
            stopped = true
            return (sockets, server)
        }
        open.forEach { $0.close() }
        p?.terminate()  // the server also quits by itself once its sockets close, and restores the phone
    }

    func send(_ message: ControlMessage) {
        guard let control = locked({ control }) else { return }
        let data = message.data
        controlQueue.async { _ = control.write(data) }
    }

    /// Keeps a connected socket so stop() closes it; one connected after stop() is closed at once.
    @discardableResult
    private func keep(_ s: Socket?) -> Socket? {
        guard let s else { return nil }
        let late = locked { () -> Bool in
            sockets.append(s)
            return stopped
        }
        if late { s.close() }
        return s
    }

    // MARK: Connecting

    private static let remotePath = "/data/local/tmp/scrcpy-server.jar"

    private func connect() throws {
        ScreenTimeout.repair()
        guard ADB.run(["push", tools.server, Self.remotePath]) != nil else {
            throw Failure.server("Couldn't copy scrcpy's server to it.")
        }
        // A random id names the server's socket, so two sessions starting at once can't mix up their connections.
        let scid = String(format: "%08x", UInt32.random(in: 0..<0x8000_0000))
        guard let port = Socket.freePort(),
              ADB.run(["forward", "tcp:\(port)", "localabstract:scrcpy_\(scid)"]) != nil else {
            throw Failure.server("Couldn't open a tunnel to it.")
        }
        defer { ADB.run(["forward", "--remove", "tcp:\(port)"]) }  // the sockets stay open without it
        try startServer(scid: scid)

        // With the tunnel open, connecting always works; the server answers the first socket with a byte once it
        // really listens, so connect until that byte comes.
        var first: Socket?
        for _ in 0..<100 where first == nil {
            guard !locked({ stopped }) else { return }
            if let s = Socket.connect(port: port), s.read(1) != nil { first = s } else { Thread.sleep(forTimeInterval: 0.1) }
        }
        guard let videoSocket = keep(first) else { throw Failure.server(serverDetail ?? "It didn't answer.") }
        let audioSocket = options.audio ? keep(Socket.connect(port: port)) : nil
        guard let controlSocket = keep(Socket.connect(port: port)) else { throw Failure.server("Couldn't connect its controls.") }
        locked { control = controlSocket }

        // The first socket starts with the phone's name, in a 64-byte field.
        guard let name = videoSocket.read(64) else { throw Failure.lost }
        let phone = String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
        note("Connected to \(phone).")
        DispatchQueue.main.async { self.onConnected?(phone) }

        Thread.detachNewThread { [self] in readVideo(videoSocket) }
        if let audioSocket { Thread.detachNewThread { [self] in readAudio(audioSocket) } }
        Thread.detachNewThread { [self] in readControl(controlSocket) }
    }

    /// Keep Phone Awake and Show Touches are the server's to set: it starts a clean-up process on the phone that puts
    /// the phone's own values back when the server ends, even when the connection to the Mac is lost first.
    private func startServer(scid: String) throws {
        let keepAwake = options.stayAwake
        let arguments = [
            "scid=\(scid)", "log_level=info", "tunnel_forward=true",
            "video_codec=h264", "audio=\(options.audio)", "audio_codec=raw",
            "control=true", "clipboard_autosync=true", "cleanup=true",
            "show_touches=\(options.showTouches)",
            // Awake on any charger; on battery, 10 minutes without use before the screen times out (the mirror goes
            // black when it does). -1 leaves the phone's timeout alone.
            "stay_awake=\(keepAwake)", "screen_off_timeout=\(keepAwake ? ScreenTimeout.mirroring : -1)",
        ]
        let command = "CLASSPATH=\(Self.remotePath) app_process / com.genymobile.scrcpy.Server \(tools.version) "
            + arguments.joined(separator: " ")
        guard let p = ADB.process(["shell", command]) else { throw Failure.server("adb is missing.") }
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        // The server's log goes to the app's log; its errors also explain a failure.
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty else { h.readabilityHandler = nil; return }
            let lines = String(decoding: d, as: UTF8.self).split(separator: "\n")
            fputs(lines.map { $0 + "\n" }.joined(), stderr)  // its lines start with "[server]"
            let errors = lines.filter { $0.contains("ERROR") }.map(String.init)
            guard let self, !errors.isEmpty else { return }
            locked { self.serverErrors += errors }
        }
        try p.run()
        locked { server = p }
    }

    /// The server's first error, to explain why it didn't answer.
    private var serverDetail: String? {
        locked { serverErrors.first }?.components(separatedBy: "ERROR:").last?.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Streams

    /// The codec id, then session packets (12 bytes: a flag bit, then the width and height) whenever the capture
    /// starts or the phone turns, and media packets: a 12-byte header (flags and timestamp, size) and the data.
    private func readVideo(_ s: Socket) {
        let codec = s.readUInt32()
        guard codec == 0x6832_3634 else {  // "h264"; 1 means the server couldn't start capturing
            return lost(codec == 1 ? .server("Its screen couldn't be captured.") : .lost)
        }
        while let header = s.read(12) {
            let flags = header[header.startIndex]
            if flags & 0x80 != 0 {
                let w = header.uint32(at: 4), h = header.uint32(at: 8)
                DispatchQueue.main.async { self.onVideoSize?(CGSize(width: Int(w), height: Int(h))) }
                continue
            }
            guard let packet = s.read(Int(header.uint32(at: 8))) else { break }
            if flags & 0x40 != 0 { video.configure(packet) } else { video.show(packet) }
        }
        lost(.lost)
    }

    /// The codec id (0: the phone can't share its sound, mirroring goes on without it), then media packets of
    /// 16-bit stereo samples at 48 kHz.
    private func readAudio(_ s: Socket) {
        guard let codec = s.readUInt32() else { return }  // the session ended first
        guard codec == 0x0072_6177 else {  // "raw"
            note("No sound from the phone (it needs Android 11 or later).")
            return
        }
        let player = AudioPlayer()
        while let header = s.read(12), let packet = s.read(Int(header.uint32(at: 8))) {
            if header[header.startIndex] & 0x40 == 0 { player.play(packet) }
        }
        player.stop()
    }

    private func readControl(_ s: Socket) {
        while let message = DeviceMessage.read(from: s) {
            if case .clipboard(let text) = message { DispatchQueue.main.async { self.onClipboard?(text) } }
        }
    }

    private func lost(_ failure: Failure) {
        DispatchQueue.main.async { self.end(failure) }
    }

    /// The first stream to end ends the session; nothing is reported after stop().
    private func end(_ failure: Failure) {
        guard !locked({ stopped }) else { return }
        stop()
        note("Mirroring ended: \(failure.localizedDescription)")
        onEnd?(failure)
    }
}
