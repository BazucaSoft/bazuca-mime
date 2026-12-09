import Foundation

/// adb, talking to the app's own adb server.
///
/// macOS gives an adb server Local Network access through the app that started it, and takes it away once that app
/// quits: a server left over from an earlier copy (or started by another app on the usual port 5037) can't reach the
/// phone over Wi-Fi. So the app runs its own, on a port of its own, starts it afresh and stops it when it quits.
enum ADB {
    static let port = "5041"
    /// adb commands run one after another, off the main thread.
    static let queue = DispatchQueue(label: "adb")

    /// adb with these arguments, not started yet; nil without scrcpy.
    static func process(_ args: [String]) -> Process? {
        guard let adb = Scrcpy.find()?.adb else { return nil }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: adb)
        p.arguments = args
        var env = ProcessInfo.processInfo.environment
        env["ANDROID_ADB_SERVER_PORT"] = port
        p.environment = env
        return p
    }

    /// Runs adb and waits for it (so not on the main thread): its output, or nil when it failed.
    static func data(_ args: [String]) -> Data? {
        guard let p = process(args) else { return nil }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return p.terminationStatus == 0 ? data : nil
    }

    /// The same, as text.
    @discardableResult
    static func run(_ args: [String]) -> String? {
        data(args).map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    @discardableResult
    static func shell(_ command: String) -> String? { run(["shell", command]) }

    /// The name the phone is sold under ("Xiaomi 15S Pro"), from makers whose ro.product.model is a model number
    /// (25042PN24C); nil where there's none, as on Pixels.
    static func marketName() -> String? {
        let props = ["ro.product.marketname", "ro.product.vendor.marketname", "ro.product.odm.marketname",
                     "ro.config.marketing_name", "ro.vendor.oplus.market.name"]
        return shell(props.map { "getprop " + $0 }.joined(separator: "; "))?
            .split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
    }

    /// A fresh server: one left by a copy that crashed has no network access any more. adb then takes a few seconds
    /// to find the phone over Wi-Fi, so it's started with the app, before mirroring is asked for.
    static func restartServer() {
        run(["kill-server"])
        run(["start-server"])
    }

    static func stopServer() { run(["kill-server"]) }

    /// Turns off Wireless debugging on the phone (Android 11 and later). Over Wi-Fi that ends this very connection, so
    /// the phone does it by itself a second later, once adb and scrcpy's server have let go. Run after the phone's
    /// settings are put back: nothing more can be sent to it once it's done.
    static func turnOffWireless() {
        guard shell("nohup sh -c 'sleep 1; settings put global adb_wifi_enabled 0' >/dev/null 2>&1 &") != nil else { return }
        note("Wireless debugging turned off on the phone.")
    }

    /// Waits for the phone: adb may still be finding it over Wi-Fi just after starting, and a server that started
    /// without network access (too early at login, or right after the app was updated) never finds it until it's
    /// started again.
    static func findPhone() -> Bool {
        waitForPhone(seconds: 4) || { restartServer(); return waitForPhone(seconds: 6) }()
    }

    /// Waits up to `seconds` for a phone to be connected.
    static func waitForPhone(seconds: Double) -> Bool {
        let end = Date() + seconds
        repeat {
            if run(["get-state"]) == "device" { return true }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < end
        return false
    }
}

/// The phone's screen timeout, which scrcpy's server sets to `mirroring` with Keep Phone Awake and puts back when it
/// ends. A server started while an earlier one's value is still there (the phone reconnected before that server was
/// gone) takes it for the phone's own, and puts that back. So the app keeps each phone's own value too, and puts it
/// back before the server starts when it finds `mirroring` there: an odd number no phone is set to by itself.
enum ScreenTimeout {
    static let mirroring = 600_001  // 10 minutes

    /// Runs on ADB.queue or a session's thread, before the server starts.
    static func repair() {
        guard let lines = ADB.shell("settings get system screen_off_timeout; settings get secure android_id")?
                .split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }),
              lines.count == 2, let value = Int(lines[0]), !lines[1].isEmpty, lines[1] != "null" else { return }
        let path = configDir + "/screen-timeout-" + lines[1]  // per phone
        let saved = (try? String(contentsOfFile: path, encoding: .utf8)).flatMap(Int.init)
        if value != mirroring {
            if saved != value { try? String(value).write(toFile: path, atomically: true, encoding: .utf8) }
        } else if let saved, ADB.shell("settings put system screen_off_timeout \(saved)") != nil {
            note("Phone setting screen_off_timeout put back to \(saved), left at \(mirroring) by an earlier session.")
        }
    }
}

/// A phone setting the app changes while mirroring (turning the phone from the Mac) and puts back afterwards. The
/// phone's own value is kept on disk until it's put back, which is tried again at the next start if the phone went
/// away first. Runs on ADB.queue. (Keep Phone Awake and Show Touches are left to scrcpy's server: see MirrorSession
/// and ScreenTimeout.)
struct PhoneSetting {
    let table: String  // the settings namespace: global, system or secure
    let key: String
    let onValue: String
    let file: String   // where the phone's own value waits, in ~/.config/mime

    /// Auto-rotate off, so a phone turned from the Mac stays turned (the sensor would turn it straight back).
    static let rotationLock = PhoneSetting(table: "system", key: "accelerometer_rotation", onValue: "0", file: "auto-rotate")
    /// The orientation while auto-rotate is off, in quarter turns (see set(value:)).
    static let rotation = PhoneSetting(table: "system", key: "user_rotation", onValue: "0", file: "rotation")

    static let all = [rotation, rotationLock]  // the orientation back before auto-rotate

    func set(_ on: Bool) {
        if on { set(value: onValue) } else { restore() }
    }

    /// Sets a value, keeping the phone's own the first time. Logged, as is putting it back: what the phone was left
    /// with can then be told from the log.
    func set(value: String) {
        let path = configDir + "/" + file
        if !FileManager.default.fileExists(atPath: path) {
            guard let old = ADB.shell("settings get \(table) \(key)") else { return }
            try? (old == "null" ? "" : old).write(toFile: path, atomically: true, encoding: .utf8)  // "null": never set
            note("Phone setting \(key): \(old), kept to put back.")
        }
        if ADB.shell("settings put \(table) \(key) \(value)") != nil { note("Phone setting \(key) set to \(value).") }
    }

    /// Puts the phone's own value back, if the app changed it.
    private func restore() {
        let path = configDir + "/" + file
        if let saved = try? String(contentsOfFile: path, encoding: .utf8) {
            let restored = saved.isEmpty ? ADB.shell("settings delete \(table) \(key)") : ADB.shell("settings put \(table) \(key) \(saved)")
            guard restored != nil else { return note("Phone setting \(key) not put back yet (\(saved.isEmpty ? "unset" : saved)).") }
            try? FileManager.default.removeItem(atPath: path)
            note("Phone setting \(key) put back to \(saved.isEmpty ? "unset" : saved).")
        }
    }
}
