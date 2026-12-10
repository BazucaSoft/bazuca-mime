import AppKit
import Security
import ServiceManagement

var menuBar: MenuBar!

let label = "com.bazucasoft.mime"  // bundle id, also the launchd label
let plistPath = home + "/Library/LaunchAgents/\(label).plist"  // macOS 12 and ad-hoc builds (see signedWithTeam)
let logPath = home + "/Library/Logs/mime.log"
let timeFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss "; return f }()

func note(_ s: String) { fputs(timeFormat.string(from: Date()) + s + "\n", stderr) }

/// Opening Bazuca Mime while it runs (Finder, Spotlight, Launchpad) starts mirroring, or shows the phone.
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set once scrcpy is found: mirroring starts when the app has opened, unless it opened at login.
    var mirrorWhenOpened = false

    func applicationDidFinishLaunching(_: Notification) {
        let quiet = FileManager.default.fileExists(atPath: quietPath)  // reopened by an update (see Updates)
        try? FileManager.default.removeItem(atPath: quietPath)
        if mirrorWhenOpened && !quiet && !openedAtLogin() { Mirroring.shared.start() }
    }

    /// Quitting other than from the menus (an update, logging out): the phone's settings are put back.
    func applicationWillTerminate(_: Notification) {
        Mirroring.shared.stopAndWait()
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        Mirroring.shared.start()
        return false
    }
}

private let appDelegate = AppDelegate()

/// Quits from either menu: the phone is left as it was found, with Wireless debugging turned off if asked (quitting
/// while mirroring also stops mirroring).
func quitApp() {
    let wireless = config.wirelessOffOnQuit || (config.wirelessOffOnStop && Mirroring.shared.isOn)
    Mirroring.shared.stopAndWait(turningOffWireless: wireless)
    exit(0)
}

// MARK: - Daemon

func runDaemon() {
    // Opened by Finder or at login, its output goes nowhere: to the log instead.
    if isatty(STDERR_FILENO) == 0 { freopen(logPath, "a", stderr); setvbuf(stderr, nil, _IOLBF, 0) }  // freopen makes it fully buffered
    try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
    // Held while running, so only one copy runs. Close-on-exec: adb, which outlives the app, must not inherit it,
    // or the next copy would find it still held.
    let lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else { note("Bazuca Mime is already running."); exit(1) }
    startAtLoginOnFirstOpen()
    updateLoginItem()

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = appDelegate
    config = Config.load()
    menuBar = MenuBar()
    Updates.start()
    guard Scrcpy.find() != nil else {
        Installer.shared.offer()
        return app.run()
    }
    ADB.queue.async {
        ADB.restartServer()
        PhoneSetting.all.forEach { $0.set(false) }  // left on by a crash, or by a phone that went away first
        FrameStore.forgetMissing()  // sources add phones over time
    }
    appDelegate.mirrorWhenOpened = true
    app.run()
}

// MARK: - Commands

@discardableResult
func run(_ path: String, _ args: [String]) -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    guard (try? p.run()) != nil else { return -1 }
    p.waitUntilExit()
    return p.terminationStatus
}

/// Starts at every login, and now, as it does at login (without mirroring).
func install() {
    guard enableStartAtLogin() else { exit(1) }
    // Opening it while it runs would start mirroring (see applicationShouldHandleReopen).
    if NSRunningApplication.runningApplications(withBundleIdentifier: label).isEmpty {
        run("/usr/bin/open", [Bundle.main.bundlePath, "--args", "login"])
    }
    print("""
        Installed: Bazuca Mime starts now and at every login.
        Log: ~/Library/Logs/mime.log
        """)
}

func uninstall() {
    disableStartAtLogin()
    print("Removed start at login.")
}

// MARK: - Start at login

// The login item only opens the app, as Finder would: turning it on or off leaves the running app alone.

/// Older versions' login item ran the app itself (launchd's job was the app, kept alive), so removing it stopped
/// the app.
let runByOldLoginItem = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label

/// Opened at login (not from Finder, Spotlight or Terminal): it waits to be asked before mirroring. Asked while the
/// app opens (applicationDidFinishLaunching), when the event that opened it is at hand.
func openedAtLogin() -> Bool {
    // The LaunchAgent opens it with "login"; one from an older version ran the app itself.
    if args.first == "login" || runByOldLoginItem { return true }
    let event = NSAppleEventManager.shared().currentAppleEvent  // the login item (macOS 13+)
    return event?.eventID == kAEOpenApplication
        && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
}

/// Adds the app to the login items. Errors go to the log.
@discardableResult
func enableStartAtLogin() -> Bool {
    if #available(macOS 13, *), signedWithTeam() {
        // Registered from inside the app, Login Items shows it with the app's name and icon.
        legacyUninstall()
        unregisterOldAgent()
        let app = SMAppService.mainApp
        if app.status == .enabled { return true }
        do { try app.register() } catch {
            // Refused when it was turned off in Login Items: a plain LaunchAgent does the same job.
            note("Could not register \(label) (\(error.localizedDescription)): using a LaunchAgent instead.")
            if legacyInstall() { return true }
            SMAppService.openSystemSettingsLoginItems()  // only the user can turn it on there
            return false
        }
        if app.status == .requiresApproval {
            note("Turn on Bazuca Mime in System Settings > General > Login Items.")
            SMAppService.openSystemSettingsLoginItems()
        }
        return true
    }
    unregisterLoginItem()
    return legacyInstall()
}

func disableStartAtLogin() {
    unregisterLoginItem()
    legacyUninstall()
}

func startsAtLogin() -> Bool {
    if FileManager.default.fileExists(atPath: plistPath) { return true }  // a LaunchAgent, or the fallback to one
    if #available(macOS 13, *), signedWithTeam() { return SMAppService.mainApp.status == .enabled }
    return false
}

func setStartAtLogin(_ on: Bool) {
    if on { enableStartAtLogin() } else { disableStartAtLogin() }
}

/// The first time the app is opened (Finder, Spotlight) it also starts at every login.
func startAtLoginOnFirstOpen() {
    let flag = configDir + "/opened"
    guard args.first != "login", isatty(STDIN_FILENO) == 0, !FileManager.default.fileExists(atPath: flag) else { return }
    FileManager.default.createFile(atPath: flag, contents: nil)
    enableStartAtLogin()
}

/// An older version's login item is replaced by one that opens the app.
func updateLoginItem() {
    if let plist = try? String(contentsOfFile: plistPath, encoding: .utf8), !plist.contains("/usr/bin/open") {
        enableStartAtLogin()
    } else if #available(macOS 13, *), oldAgent.status == .enabled || oldAgent.status == .requiresApproval {
        enableStartAtLogin()
    }
}

/// Opens the app at login with "login" (see openedAtLogin). Loaded by launchd at the next login, not now: the app
/// is already running.
func legacyInstall() -> Bool {
    unloadOldJob()
    let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key><array>
                <string>/usr/bin/open</string><string>\(Bundle.main.bundlePath)</string><string>--args</string><string>login</string>
            </array>
            <key>RunAtLoad</key><true/>
            <key>AssociatedBundleIdentifiers</key><string>\(label)</string>
        </dict>
        </plist>

        """
    do { try plist.write(toFile: plistPath, atomically: true, encoding: .utf8) } catch {
        note("Could not write \(plistPath): \(error)"); return false
    }
    return true
}

/// Removing the file is enough: launchd only reads it at login.
func legacyUninstall() {
    try? FileManager.default.removeItem(atPath: plistPath)
    unloadOldJob()
}

/// An older version's job is unloaded too, or it would start the app again after a crash; not when it is this copy,
/// which unloading would stop (it is gone at logout anyway).
func unloadOldJob() {
    if !runByOldLoginItem { run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"]) }
}

/// SMAppService pins the login item to the app's signature: an ad-hoc signed build (no team) is refused after every
/// rebuild or update (OS_REASON_CODESIGNING), so those builds use a LaunchAgent in ~/Library/LaunchAgents instead.
func signedWithTeam() -> Bool {
    var code: SecStaticCode?
    var info: CFDictionary?
    guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, [], &code) == errSecSuccess, let code,
          SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess
    else { return false }
    return (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] != nil
}

func unregisterLoginItem() {
    if #available(macOS 13, *) { try? SMAppService.mainApp.unregister() }
    unregisterOldAgent()
}

/// Older signed builds registered an agent bundled in the app, which ran the app itself.
@available(macOS 13, *)
var oldAgent: SMAppService { SMAppService.agent(plistName: "\(label).plist") }

/// Removed, unless it is this copy, which removing would stop (the bundle no longer has its plist, so it doesn't run
/// at the next login).
func unregisterOldAgent() {
    guard #available(macOS 13, *), !runByOldLoginItem, oldAgent.status == .enabled || oldAgent.status == .requiresApproval
    else { return }
    do { try oldAgent.unregister() } catch { note("Could not remove the old login item: \(error.localizedDescription)") }
}

func help() {
    print("""
        mime — shows and controls an Android phone on the Mac, in a window of its own, with scrcpy's server
        (menu bar masks: click for the menu to start or stop; opening Bazuca Mime starts too)

        Commands:
          mime install     start automatically at login, and now
          mime uninstall   remove start at login
          mime run         run in the foreground
          mime help        show this list

        Config: ~/.config/mime/config
        """)
}

// MARK: - main

setvbuf(stdout, nil, _IOLBF, 0)
var args = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-psn") }
// Opened from Finder, Spotlight or Launchpad while not running (no arguments, no terminal): run.
if args.isEmpty && isatty(STDIN_FILENO) == 0 { args = ["run"] }

switch args.first {
case "run", "login": runDaemon()
case "install": install()
case "uninstall": uninstall()
case nil, "help", "-h", "--help": help()
default:
    note("Unknown command: \(args[0])\n")
    help()
    exit(1)
}
