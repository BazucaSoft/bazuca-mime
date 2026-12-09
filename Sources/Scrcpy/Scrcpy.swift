import Foundation

/// The parts of scrcpy the app uses: adb, and the server that runs on the phone (the app is its own scrcpy client).
/// From Homebrew when it's installed there, otherwise the copy the app downloaded (see Installer).
struct Scrcpy {
    let adb: String
    let server: String    // scrcpy-server, pushed to the phone
    let version: String   // the server only talks to a client of its exact version, e.g. "5.0.1"
    let downloaded: Bool  // the app's own copy (updated from the menu), not Homebrew's

    static func find() -> Scrcpy? { homebrew() ?? ownCopy() }

    /// `bin/scrcpy` links to `Cellar/scrcpy/<version>/bin/scrcpy`, next to `share/scrcpy/scrcpy-server`.
    private static func homebrew() -> Scrcpy? {
        let fm = FileManager.default
        for prefix in ["/opt/homebrew", "/usr/local"] {  // Apple silicon, Intel
            guard fm.isExecutableFile(atPath: prefix + "/bin/adb"),
                  let link = try? fm.destinationOfSymbolicLink(atPath: prefix + "/bin/scrcpy") else { continue }
            let keg = URL(fileURLWithPath: link, relativeTo: URL(fileURLWithPath: prefix + "/bin/"))
                .standardizedFileURL.deletingLastPathComponent().deletingLastPathComponent()
            let server = keg.appendingPathComponent("share/scrcpy/scrcpy-server").path
            guard fm.fileExists(atPath: server) else { continue }
            // A rebuilt formula has a revision suffix: 5.0.1_1.
            let version = keg.lastPathComponent.split(separator: "_").first.map(String.init) ?? keg.lastPathComponent
            return Scrcpy(adb: prefix + "/bin/adb", server: server, version: version, downloaded: false)
        }
        return nil
    }

    private static func ownCopy() -> Scrcpy? {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: ownScrcpyDir + "/adb"), fm.fileExists(atPath: ownScrcpyDir + "/scrcpy-server"),
              let tag = ownScrcpyVersion() else { return nil }
        return Scrcpy(adb: ownScrcpyDir + "/adb", server: ownScrcpyDir + "/scrcpy-server",
                      version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, downloaded: true)
    }
}
