import AppKit
import BazucaUpdate
import Combine

/// Bazuca Mime's own updates (scrcpy's are the Installer's), from its latest GitHub release with bazuca-kit's
/// Updater, shown in the SheetWindow. It looks once a day; a new version found by itself is offered when the window
/// is free (not pairing, not mirroring), and otherwise waits in the menu bar menu.
@MainActor
final class Updates {
    private static let shared = Updates()

    // The rest of the app runs on the main thread without saying so to Swift; the Updater is on the main actor.
    nonisolated static func start() { MainActor.assumeIsolated { shared.start() } }
    nonisolated static func check() { MainActor.assumeIsolated { shared.check() } }
    nonisolated static var available: String? { MainActor.assumeIsolated { shared.available } }
    nonisolated static var isIdle: Bool { MainActor.assumeIsolated { shared.isIdle } }

    private let updater = Updater(repository: "BazucaSoft/bazuca-mime", assetName: "Bazuca-Mime.zip")
    private let sheet = SheetWindow.shared
    private var watching: AnyCancellable?
    /// The check was asked for (the menu): every answer is shown, "up to date" and failures too.
    private var asked = false
    private var logged: String?  // the new version, once it's in the log

    /// A new version found and not installed yet.
    var available: String? {
        if case let .available(release) = updater.state { return release.version }
        return nil
    }

    /// Not downloading or installing: the window is free for other messages.
    var isIdle: Bool {
        switch updater.state {
        case .downloading, .installing: return false
        default: return true
        }
    }

    func start() {
        // $state sends the new state before it's set: shown on the next turn, when the Updater has it.
        watching = updater.$state.receive(on: RunLoop.main).sink { [weak self] _ in self?.show() }
        updater.checkInBackground()
    }

    /// From the menus: checks, or offers the version already found.
    func check() {
        asked = true
        if available != nil { return show() }
        Task { await updater.check(userInitiated: true) }
    }

    private func show() {
        switch updater.state {
        case .idle:
            break
        case .checking:
            guard asked else { return }
            sheet.show(Sheet(art: .download, title: "Checking for updates…",
                             message: "Asking Bazuca Mime's GitHub page for the latest version.", progress: .busy,
                             secondary: .init(title: "Cancel") { self.later() }))
            sheet.bringToFront()
        case .upToDate:
            guard asked else { return }
            sheet.show(Sheet(art: .success, title: "You're up to date",
                             message: "Bazuca Mime \(updater.currentVersion) is the latest version.",
                             primary: .init(title: "OK") { self.later() }))
        case let .available(release):
            if logged != release.version { note("Bazuca Mime \(release.version) is available."); logged = release.version }
            // Found by itself: not over a pairing or a download, nor in front of the phone while mirroring.
            guard asked || !(sheet.isVisible || Mirroring.shared.isOn) else { return menuBar.update() }
            sheet.show(Sheet(art: .download, title: "Bazuca Mime \(release.version) is available",
                             message: "You have version \(updater.currentVersion). It updates in place and opens "
                                + "again by itself.",
                             note: "See what's new.", link: ("what's new", release.notesURL),
                             primary: .init(title: "Update") { self.install(release) },
                             secondary: .init(title: "Not Now") { self.later() }))
            sheet.bringToFront()
        case let .downloading(release, fraction):
            sheet.show(Sheet(art: .download, title: "Updating Bazuca Mime to \(release.version)",
                             message: "Straight from Bazuca Mime's GitHub page.", progress: .fraction(fraction),
                             detail: "\(Int((fraction * 100).rounded()))%"))
        case let .installing(release):
            sheet.show(Sheet(art: .download, title: "Installing \(release.version)…",
                             message: "Bazuca Mime opens again by itself.", progress: .busy, detail: " "))
        case let .failed(message):
            note(message)
            sheet.show(Sheet(art: .problem, title: "The update didn't work", message: message,
                             primary: .init(title: "Try Again") { self.check() },
                             secondary: .init(title: "OK") { self.later() }))
            sheet.bringToFront()
        }
        menuBar.update()
    }

    private func later() {
        asked = false
        updater.dismissed = true
        sheet.close()
    }

    /// The new copy opens without mirroring unless this one was (see openedQuietly); mirroring stops as the app
    /// quits (see AppDelegate).
    private func install(_ release: Updater.Release) {
        if !Mirroring.shared.isOn { FileManager.default.createFile(atPath: quietPath, contents: nil) }
        Task {
            await updater.install(release)
            try? FileManager.default.removeItem(atPath: quietPath)  // still here: it didn't install
        }
    }
}
