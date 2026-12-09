import Foundation

let home = String(cString: getenv("HOME"))
let configDir = home + "/.config/mime"
let configPath = configDir + "/config"
let lockPath = configDir + "/lock"
/// Written when another copy takes over (see prepareToQuit), so mirroring carries on there.
let resumePath = configDir + "/resume"
/// Written when the app reopens itself (see setStartAtLogin): that copy wasn't opened by the user, so it doesn't
/// start mirroring by itself.
let handoverPath = configDir + "/handover"

/// The options in the phone window's settings. Each phone keeps its own.
struct PhoneOptions {
    var screenOff = false  // the phone's own screen off while mirroring
    var stayAwake = true   // the phone doesn't lock while plugged in
    var audio = true       // the phone's sound plays on the Mac
    var showFrame = true   // the phone's frame around the mirror, when there's one for its model
    var shadow = true      // a soft shadow around the phone and the bar
    var showTouches = false
    var screenshotFrame = true  // screenshots include the frame
    var toolbarOnHover = true   // the bar above the phone shows only while the pointer nears it

    /// Their names in the config file.
    static let keys: [(name: String, key: WritableKeyPath<PhoneOptions, Bool>)] = [
        ("screen-off", \.screenOff), ("stay-awake", \.stayAwake), ("audio", \.audio), ("frame", \.showFrame),
        ("shadow", \.shadow), ("show-touches", \.showTouches), ("screenshot-frame", \.screenshotFrame),
        ("toolbar-on-hover", \.toolbarOnHover),
    ]

    mutating func set(_ name: String, _ on: Bool) {
        if let key = Self.keys.first(where: { $0.name == name })?.key { self[keyPath: key] = on }
    }
}

/// The app's options, in ~/.config/mime/config: its own first, then each phone's under the phone's name, as in
///     [Google Pixel 9a]
///     frame = on
/// (The window remembers its own place: see PhoneWindow.)
struct Config {
    var wirelessOffOnStop = false  // Wireless debugging turned off on the phone when the user stops mirroring…
    var wirelessOffOnQuit = false  // … or quits the app
    /// The connected phone's options (see use(phone:)).
    var phone = PhoneOptions()
    private var phoneID: String?
    private var phones: [String: PhoneOptions] = [:]
    /// For a phone not seen yet: the defaults, or the options from before they were kept for each phone.
    private var unseen = PhoneOptions()

    /// A phone was mirrored from this Mac before (so it's paired with it).
    var knowsPhones: Bool { !phones.isEmpty }

    /// Switches to a phone's options: the ones chosen for it before, or the defaults for a new one.
    mutating func use(phone id: String) {
        phoneID = id
        phone = phones[id] ?? unseen
    }

    static func load() -> Config {
        var c = Config()
        guard let text = try? String(contentsOfFile: configPath, encoding: .utf8) else { return c }
        var section: String?  // the phone whose options follow
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("["), trimmed.hasSuffix("]") {
                let id = String(trimmed.dropFirst().dropLast())
                section = id
                c.phones[id] = c.phones[id] ?? PhoneOptions()
                continue
            }
            let kv = trimmed.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2, !kv[0].hasPrefix("#") else { continue }
            let on = kv[1] == "on"
            switch (section, kv[0]) {
            case let (id?, name): c.phones[id]?.set(name, on)
            case (nil, "wireless-off-on-stop"): c.wirelessOffOnStop = on
            case (nil, "wireless-off-on-quit"): c.wirelessOffOnQuit = on
            case (nil, let name): c.unseen.set(name, on)
            }
        }
        return c
    }

    mutating func save() {
        if let phoneID { phones[phoneID] = phone }
        try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
        func f(_ b: Bool) -> String { b ? "on" : "off" }
        var out = """
            # Bazuca Mime — written by the app (can also be edited by hand)
            wireless-off-on-stop = \(f(wirelessOffOnStop))
            wireless-off-on-quit = \(f(wirelessOffOnQuit))

            """
        for (id, options) in phones.sorted(by: { $0.key < $1.key }) {
            out += "\n[\(id)]\n" + PhoneOptions.keys.map { "\($0.name) = \(f(options[keyPath: $0.key]))\n" }.joined()
        }
        try? out.write(toFile: configPath, atomically: true, encoding: .utf8)
    }
}

var config = Config()
