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
    exit(0)  // launchd only restarts the app after a crash
}

// MARK: - Daemon

/// Held while running, so only one copy runs; let go early by prepareToQuit for the copy taking over.
private var lock: Int32 = -1

func runDaemon() {
    // launchd can't put "~" in the bundled plist's StandardErrorPath, so the log is opened here.
    if isatty(STDERR_FILENO) == 0 { freopen(logPath, "a", stderr); setvbuf(stderr, nil, _IOLBF, 0) }  // freopen makes it fully buffered
    try? FileManager.default.createDirectory(atPath: configDir, withIntermediateDirectories: true)
    // Close-on-exec: adb must not inherit the lock, or a copy taking over would find it still held.
    lock = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
    // A copy that is handing over (see setStartAtLogin) may still hold the lock for a moment.
    var locked = false
    for _ in 0..<50 where lock >= 0 {
        if flock(lock, LOCK_EX | LOCK_NB) == 0 { locked = true; break }
        usleep(100_000)
    }
    guard locked else { note("Bazuca Mime is already running."); exit(1) }
    startAtLoginOnFirstOpen()

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.delegate = appDelegate
    config = Config.load()
    menuBar = MenuBar()
    guard Scrcpy.find() != nil else {
        Installer.shared.offer()
        return app.run()
    }
    ADB.queue.async {
        ADB.restartServer()
        PhoneSetting.all.forEach { $0.set(false) }  // left on by a crash, or by a phone that went away first
        FrameStore.forgetMissing()  // sources add phones over time
    }
    // Opened by the user (not at login, not reopening itself), or taking over from a copy that was mirroring.
    let fm = FileManager.default
    let resume = fm.fileExists(atPath: resumePath), handover = fm.fileExists(atPath: handoverPath)
    try? fm.removeItem(atPath: resumePath)
    try? fm.removeItem(atPath: handoverPath)
    if resume || !(isLoginItem || handover) { Mirroring.shared.start() }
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

func install() {
    guard enableStartAtLogin() else { exit(1) }
    print("""
        Installed: Bazuca Mime starts now and at every login.
        Log: ~/Library/Logs/mime.log
        """)
}

// MARK: - Start at login

/// Started by launchd as the login item (not opened from Finder, Spotlight or Terminal).
let isLoginItem = ProcessInfo.processInfo.environment["XPC_SERVICE_NAME"] == label

/// Starts the app at every login, and now. Errors go to the log.
@discardableResult
func enableStartAtLogin() -> Bool {
    guard let exe = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return false }
    if #available(macOS 13, *), signedWithTeam() {
        // Registered from inside the app, Login Items shows it with the app's name and icon.
        legacyUninstall()
        let service = SMAppService.agent(plistName: "\(label).plist")
        // Already registered: restarted, so a rebuilt app is the one that runs. Unregistering and registering again
        // straight away leaves macOS's record of it inconsistent ("invalid record generation"), and it then refuses.
        if service.status == .enabled, run("/bin/launchctl", ["kickstart", "-k", "gui/\(getuid())/\(label)"]) == 0 { return true }
        do { try service.register() } catch {
            // Refused when it was turned off in Login Items, or when macOS's record of it went stale: a plain
            // LaunchAgent does the same job.
            note("Could not register \(label) (\(error.localizedDescription)): using a LaunchAgent instead.")
            if legacyInstall(exe) { return true }
            SMAppService.openSystemSettingsLoginItems()  // turned off there: only the user can turn it on
            return false
        }
        if service.status == .requiresApproval {
            note("Turn on Bazuca Mime in System Settings > General > Login Items.")
            SMAppService.openSystemSettingsLoginItems()
        }
        return true
    }
    unregisterAgent()
    return legacyInstall(exe)
}

func startsAtLogin() -> Bool {
    if FileManager.default.fileExists(atPath: plistPath) { return true }  // a LaunchAgent, or the fallback to one
    if #available(macOS 13, *), signedWithTeam() { return SMAppService.agent(plistName: "\(label).plist").status == .enabled }
    return false
}

/// The first time the app is opened (Finder, Spotlight) it also starts at every login, and the login item takes over,
/// mirroring as the user opened the app to.
func startAtLoginOnFirstOpen() {
    let flag = configDir + "/opened"
    guard !isLoginItem, isatty(STDIN_FILENO) == 0, !FileManager.default.fileExists(atPath: flag) else { return }
    FileManager.default.createFile(atPath: flag, contents: nil)
    if enableStartAtLogin(), startsAtLogin() {
        flock(lock, LOCK_UN)  // nothing else has started yet (no menu bar, no mirroring) for prepareToQuit to stop
        FileManager.default.createFile(atPath: resumePath, contents: nil)
        exit(0)
    }
}

/// Removing the login item also stops the process it started, so the running copy hands over: to the login item
/// when turning it on, to a new copy of the app when turning it off.
func setStartAtLogin(_ on: Bool) {
    if on {
        if enableStartAtLogin(), startsAtLogin() { prepareToQuit(); exit(0) }
        return
    }
    // NSWorkspace.openApplication (createsNewApplicationInstance) from here opened no new copy (seen in the system log).
    // A small shell, which outlives this process (AbandonProcessGroup in the login item), opens the app once this
    // copy is gone.
    prepareToQuit()
    FileManager.default.createFile(atPath: handoverPath, contents: nil)
    let reopen = Process()
    reopen.executableURL = URL(fileURLWithPath: "/bin/sh")
    reopen.arguments = ["-c", "while kill -0 \(getpid()) 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$0\"",
                        Bundle.main.bundlePath]
    reopen.standardOutput = FileHandle.nullDevice
    reopen.standardError = FileHandle.nullDevice
    do { try reopen.run() } catch { note("Could not reopen the app: \(error)") }
    uninstall()
    exit(0)
}

/// Before another copy takes over (see setStartAtLogin): it starts mirroring again if this one was, and gets the
/// lock at once.
func prepareToQuit() {
    if Mirroring.shared.isOn { FileManager.default.createFile(atPath: resumePath, contents: nil) }
    Mirroring.shared.stopAndWait()
    if lock >= 0 { flock(lock, LOCK_UN) }
}

func legacyInstall(_ exe: String) -> Bool {
    let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key><array><string>\(exe)</string><string>run</string></array>
            <key>RunAtLoad</key><true/>
            <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
            <key>ProcessType</key><string>Interactive</string>
            <key>AbandonProcessGroup</key><true/>
            <key>StandardErrorPath</key><string>\(logPath)</string>
        </dict>
        </plist>

        """
    do { try plist.write(toFile: plistPath, atomically: true, encoding: .utf8) } catch {
        note("Could not write \(plistPath): \(error)"); return false
    }
    run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
    sleep(2)  // bootstrap right after bootout fails with error 5
    guard run("/bin/launchctl", ["bootstrap", "gui/\(getuid())", plistPath]) == 0 else {
        note("launchctl failed to load \(plistPath)."); return false
    }
    return true
}

func legacyUninstall() {
    guard FileManager.default.fileExists(atPath: plistPath) else { return }
    run("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"])
    try? FileManager.default.removeItem(atPath: plistPath)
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

func unregisterAgent() {
    if #available(macOS 13, *) { try? SMAppService.agent(plistName: "\(label).plist").unregister() }
}

func uninstall() {
    unregisterAgent()
    legacyUninstall()
    print("Removed start at login.")
}

func help() {
    print("""
        mime — shows and controls an Android phone on the Mac, in a window of its own, with scrcpy's server
        (menu bar masks: click for the menu to start or stop; opening Bazuca Mime starts too)

        Commands:
          mime install     start automatically at login (launchd)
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
case "run": runDaemon()
case "install": install()
case "uninstall": uninstall()
case nil, "help", "-h", "--help": help()
default:
    note("Unknown command: \(args[0])\n")
    help()
    exit(1)
}
