import AppKit
import CoreImage

/// Brings in a phone that mirroring couldn't find, with one screen that waits for it and starts mirroring once it's
/// there:
/// - a phone mirrored from this Mac before is paired already: it's out of reach (Wireless debugging off, another
///   Wi-Fi), and adb connects to it by itself once it's back;
/// - a first phone is paired over Wi-Fi the way Android Studio does: the window shows a QR code holding a name and a
///   password; the phone scans it (Wireless debugging › Pair device with QR code) and announces itself on the
///   network under that name; adb finds it there and pairs with the password, and connects to it by itself from then
///   on, whenever it's on the same Wi-Fi;
/// - or with the code the phone shows instead (Pair device with pairing code): it announces itself while showing it,
///   so only the code has to be typed, not its address.
/// Any way, a phone plugged in with USB debugging on will do too. It looks only while its screen shows.
final class Pairing {
    static let shared = Pairing()

    private enum Mode: Equatable {
        case waiting                                // for a phone paired before
        case scanning(name: String, password: String)  // the QR code's
        case typing                                 // the phone's own code
    }

    private let sheet = SheetWindow.shared
    private var timer: DispatchSourceTimer?
    private var shown = 0        // the window's screen this waits behind: once it shows another, waiting stops
    private var mode = Mode.waiting
    private var found: String?   // typing: the phone's pairing address, once it announces it
    private var looking = false  // an adb call is under way: no pile-up

    /// The README's steps for Developer options and Wireless debugging, in plain words.
    private static let help = (text: "how to set up your phone",
                               url: URL(string: "https://github.com/BazucaSoft/bazuca-mime#setting-up-your-phone")!)

    /// A phone paired before, out of reach.
    func waitForPhone() {
        wait(.waiting, behind: Sheet(
            art: .connecting, title: "Turn on Wireless debugging",
            message: "Bazuca Mime can't reach your phone. On your phone, turn on Developer options › Wireless "
                + "debugging, with the phone on the same Wi-Fi as this Mac.",
            note: "Or plug it in with USB debugging on. Mirroring starts as soon as your phone is there.",
            progress: .busy, detail: "Waiting for your phone…",
            secondary: .init(title: "Cancel") { self.cancel() }), every: 2)
    }

    /// A first phone: shows a new QR code and waits for the phone to scan it.
    func start() {
        // Shaped like adb's own (adb pair --qr): what Android's scanner surely takes.
        let name = "cli-" + Self.random(10), password = Self.random(12)
        guard let code = Self.qrCode("WIFI:T:ADB;S:\(name);P:\(password);;") else { return }
        wait(.scanning(name: name, password: password), behind: Sheet(
            art: .code(code), title: "Pair your phone",
            message: "On your phone, turn on Developer options › Wireless debugging, tap Pair device with QR code, "
                + "and scan this code.",
            note: "Your phone and this Mac need to be on the same Wi-Fi. New to Developer options and Wireless "
                + "debugging? See \(Self.help.text).",
            link: Self.help,
            progress: .busy, detail: "Waiting for your phone…",
            primary: .init(title: "Use Pairing Code") { self.startTyping() },
            secondary: .init(title: "Cancel") { self.cancel() }), every: 1)
    }

    /// A first phone, with the code it shows.
    private func startTyping() {
        found = nil
        wait(.typing, behind: Sheet(
            art: .connecting, title: "Pair with a code",
            message: "On your phone, turn on Developer options › Wireless debugging, tap Pair device with pairing "
                + "code, and type the code it shows.",
            note: "Your phone and this Mac need to be on the same Wi-Fi. New to this? See \(Self.help.text).",
            link: Self.help,
            field: "6-digit code",
            progress: .busy, detail: "Looking for your phone…",
            primary: .init(title: "Pair") { self.pairTyped() },
            secondary: .init(title: "Use QR Code") { self.start() }), every: 1)
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    private func cancel() {
        stop()
        sheet.close()
    }

    private func wait(_ mode: Mode, behind s: Sheet, every seconds: Double) {
        stop()
        self.mode = mode
        sheet.show(s)
        sheet.bringToFront()
        shown = sheet.shown
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + seconds, repeating: seconds, leeway: .milliseconds(200))
        t.setEventHandler { [weak self] in self?.look() }
        t.resume()
        timer = t
    }

    private func look() {
        // Closed with its close button, or showing something else: no longer waiting.
        guard sheet.isVisible, sheet.shown == shown else { return stop() }
        guard !looking else { return }
        looking = true
        let mode = mode
        ADB.queue.async {
            let here = ADB.run(["get-state"]) == "device"  // plugged in, or a paired phone back within reach
            var address: String?
            if !here, mode != .waiting {
                let services = ADB.run(["mdns", "services"]) ?? ""
                if case .scanning(let name, _) = mode {
                    address = Self.address(of: { $0 == name }, service: "_adb-tls-pairing", in: services)
                } else {
                    address = Self.address(of: { !$0.hasPrefix("cli-") }, service: "_adb-tls-pairing", in: services)
                }
            }
            DispatchQueue.main.async {
                self.looking = false
                guard self.timer != nil, mode == self.mode else { return }  // stopped, or started over
                if here {
                    self.stop()
                    self.sheet.close()
                    Mirroring.shared.start()
                } else if let address {
                    switch mode {
                    case .scanning(_, let password):
                        self.stop()
                        self.pair(address, password)
                    case .typing:
                        if self.found == nil { self.sheet.setDetail("Found your phone: type the code it shows.") }
                        self.found = address
                    case .waiting:
                        break
                    }
                }
            }
        }
    }

    private func pairTyped() {
        let code = sheet.fieldText.filter(\.isNumber)
        guard code.count == 6 else { return sheet.setDetail("Type the 6-digit code your phone shows.") }
        guard let found else {
            return sheet.setDetail("Can't see your phone yet: keep Pair device with pairing code open on it.")
        }
        stop()
        pair(found, code)
    }

    /// The phone has the code (scanned, or showing it): pair, then wait for adb to connect to it (it does by itself
    /// once paired; if it's slow to, connect to the phone's address directly).
    private func pair(_ address: String, _ password: String) {
        let typed = mode == .typing
        sheet.show(Sheet(art: .connecting, title: "Pairing…", message: "Talking to your phone.",
                         progress: .busy, detail: " "))
        ADB.queue.async {
            let out = ADB.run(["pair", address, password]) ?? ""
            let paired = out.contains("Successfully paired")
            note(paired ? "Paired with the phone at \(address)." : "Pairing with \(address) failed: \(out)")
            var connected = false
            if paired {
                connected = ADB.waitForPhone(seconds: 8)
                if !connected, let host = address.split(separator: ":").first,
                   let target = Self.address(onHost: String(host), service: "_adb-tls-connect",
                                             in: ADB.run(["mdns", "services"]) ?? "") {
                    ADB.run(["connect", target])
                    connected = ADB.waitForPhone(seconds: 5)
                }
            }
            DispatchQueue.main.async {
                if connected {
                    self.sheet.close()
                    Mirroring.shared.start()
                } else {
                    self.sheet.show(Sheet(
                        art: .problem, title: paired ? "Paired, but not connected" : "Pairing didn't work",
                        message: paired ? "Make sure Wireless debugging is still on, then try again."
                            : typed ? "Check the code, and that your phone and this Mac are on the same Wi-Fi."
                            : "Make sure your phone and this Mac are on the same Wi-Fi, then scan a new code.",
                        primary: .init(title: "Try Again") {
                            if paired {
                                self.sheet.close()
                                Mirroring.shared.start()
                            } else if typed {
                                self.startTyping()
                            } else {
                                self.start()
                            }
                        },
                        secondary: .init(title: "Cancel") { self.sheet.close() }))
                }
            }
        }
    }

    // MARK: Helpers

    /// From `adb mdns services`, lines like
    ///     cli-K3x9Q2maPz  _adb-tls-pairing._tcp  192.168.1.23:37215
    /// the address of a service whose instance name passes the test.
    private static func address(of name: (Substring) -> Bool, service: String, in text: String) -> String? {
        for line in text.split(separator: "\n") {
            let f = line.split(whereSeparator: \.isWhitespace)
            if f.count >= 3, name(f[0]), f[1].hasPrefix(service) { return String(f[f.count - 1]) }
        }
        return nil
    }

    /// The address of a service on a host (the phone that just paired: its connection port differs).
    private static func address(onHost host: String, service: String, in text: String) -> String? {
        for line in text.split(separator: "\n") {
            let f = line.split(whereSeparator: \.isWhitespace)
            if f.count >= 3, f[1].hasPrefix(service), f[f.count - 1].hasPrefix(host + ":") { return String(f[f.count - 1]) }
        }
        return nil
    }

    private static func random(_ n: Int) -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789")
        return String((0..<n).map { _ in chars.randomElement()! })
    }

    /// The code at one pixel per module, drawn larger without smoothing.
    private static func qrCode(_ text: String) -> CGImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let image = filter.outputImage else { return nil }
        return CIContext().createCGImage(image, from: image.extent)
    }
}
