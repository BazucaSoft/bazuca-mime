import AppKit
import CryptoKit

/// scrcpy downloaded by the app, for Macs without it from Homebrew: the official build from scrcpy's GitHub
/// releases, which has everything in one folder (scrcpy with FFmpeg and SDL built in, adb, and the server that
/// goes on the phone).
let ownScrcpyDir = home + "/Library/Application Support/Bazuca Mime/scrcpy"
private let versionPath = ownScrcpyDir + "/version"

#if arch(arm64)
private let platform = "macos-aarch64"
#else
private let platform = "macos-x86_64"
#endif

/// The scrcpy version the app downloaded, nil if it didn't.
func ownScrcpyVersion() -> String? {
    (try? String(contentsOfFile: versionPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Finds, downloads and installs scrcpy, showing it all in the SheetWindow.
final class Installer: NSObject, URLSessionDownloadDelegate {
    static let shared = Installer()

    private struct Release {
        var tag: String
        var asset: URL
        var assetName: String
        var size: Int64
        var sums: URL
    }

    private lazy var session = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
    private var task: URLSessionTask?
    private var release: Release?
    private var expectedHash: String?
    private var busy = false
    /// Not downloading or checking: the window is free for other messages.
    var isIdle: Bool { !busy }
    private let sheet = SheetWindow.shared
    private let bytes: ByteCountFormatter = {
        let f = ByteCountFormatter()
        f.countStyle = .file
        return f
    }()

    override init() {
        super.init()
        sheet.onClose = { [weak self] in self?.cancel() }
    }

    // MARK: What the user sees

    /// scrcpy is missing: say that something more is needed and offer to download it (what it is, in small print).
    func offer() {
        guard !busy else { sheet.show(sheetForCurrentStep()); sheet.bringToFront(); return }
        sheet.show(Sheet(
            art: .download,
            title: "Your phone, on your Mac",
            message: "One quick download and you're ready. It's free, and about 13 MB.",
            note: "It's scrcpy, the open source tool by Genymobile, from its official GitHub page.",
            link: ("GitHub page", URL(string: "https://github.com/Genymobile/scrcpy")!),
            primary: .init(title: "Download") { self.start(update: false) },
            secondary: .init(title: "Not Now") { self.sheet.close() }))
    }

    /// From the menu: looks for a newer scrcpy than the one the app downloaded.
    func checkForUpdate() {
        guard !busy else { sheet.show(sheetForCurrentStep()); sheet.bringToFront(); return }
        busy = true
        sheet.show(Sheet(art: .download, title: "Checking for updates…",
                         message: "Asking scrcpy's GitHub page for the latest version.", progress: .busy,
                         secondary: .init(title: "Cancel") { self.cancel() }))
        fetchLatest { [self] result in
            busy = false
            switch result {
            case .failure(let error): failed(error, update: true)
            case .success(let r):
                let current = ownScrcpyVersion() ?? "?"
                if r.tag == current {
                    sheet.show(Sheet(art: .success, title: "You're up to date",
                                     message: "scrcpy \(current) is the latest version.",
                                     primary: .init(title: "OK") { self.sheet.close() }))
                } else {
                    sheet.show(Sheet(art: .download, title: "scrcpy \(r.tag) is available",
                                     message: "You have scrcpy \(current). The update is about \(bytes.string(fromByteCount: r.size)), "
                                         + "and mirroring starts again by itself if it's on.",
                                     primary: .init(title: "Update") { self.start(update: true) },
                                     secondary: .init(title: "Not Now") { self.sheet.close() }))
                }
            }
        }
    }

    private enum Step { case finding, downloading(Int64, Int64), verifying, installing }
    private var step = Step.finding

    private func sheetForCurrentStep() -> Sheet {
        let cancel = Sheet.Button(title: "Cancel") { self.cancel() }
        let tag = release?.tag ?? ""
        switch step {
        case .finding:
            return Sheet(art: .download, title: updating ? "Updating scrcpy" : "Downloading",
                         message: "Finding the latest version…", progress: .busy, detail: " ", secondary: cancel)
        case .downloading(let got, let total):
            let f = total > 0 ? Double(got) / Double(total) : 0
            return Sheet(art: .download, title: updating ? "Updating scrcpy to \(tag)" : "Downloading",
                         message: "Straight from scrcpy's official GitHub page.", progress: .fraction(f),
                         detail: "\(bytes.string(fromByteCount: got)) of \(bytes.string(fromByteCount: total))", secondary: cancel)
        case .verifying:
            return Sheet(art: .download, title: "Checking the download…",
                         message: "Making sure it's exactly the file scrcpy published.", progress: .busy, detail: "SHA-256")
        case .installing:
            return Sheet(art: .download, title: "Installing…", message: "Almost there.", progress: .busy, detail: " ")
        }
    }

    private func show(_ s: Step) {
        step = s
        sheet.show(sheetForCurrentStep())
    }

    private func finished(_ tag: String, update: Bool) {
        busy = false
        note("Installed scrcpy \(tag) in \(ownScrcpyDir).")
        menuBar.update()
        ADB.queue.async { ADB.restartServer() }  // the first adb, or a newer one
        if update { Mirroring.shared.restart() }
        sheet.show(Sheet(
            art: .success, title: "All set!",
            message: update ? "scrcpy \(tag) is installed." : "Now let's find your phone.",
            primary: Mirroring.shared.isOn ? .init(title: "Done") { self.sheet.close() }
                : .init(title: "Start Mirroring") { self.sheet.close(); Mirroring.shared.start() },
            secondary: Mirroring.shared.isOn ? nil : .init(title: "Later") { self.sheet.close() }))
    }

    private func failed(_ error: Error, update: Bool) {
        busy = false
        task = nil
        note("scrcpy download failed: \(error.localizedDescription)")
        sheet.show(Sheet(
            art: .problem, title: "The download didn't work",
            message: error.localizedDescription,
            primary: .init(title: "Try Again") { update ? self.checkForUpdate() : self.start(update: false) },
            secondary: .init(title: "Cancel") { self.sheet.close() }))
    }

    private func cancel() {
        guard busy else { return }
        busy = false
        task?.cancel()
        task = nil
        sheet.close()
        note("scrcpy download cancelled.")
    }

    // MARK: Download and install

    private var updating = false

    private func start(update: Bool) {
        busy = true
        updating = update
        show(.finding)
        fetchLatest { [self] result in
            guard busy else { return }
            switch result {
            case .failure(let error): failed(error, update: update)
            case .success(let r):
                release = r
                fetchHash(r) { [self] result in
                    guard busy else { return }
                    switch result {
                    case .failure(let error): failed(error, update: update)
                    case .success(let hash):
                        expectedHash = hash
                        show(.downloading(0, r.size))
                        let t = session.downloadTask(with: r.asset)
                        task = t
                        t.resume()
                    }
                }
            }
        }
    }

    private func fetchLatest(_ done: @escaping (Result<Release, Error>) -> Void) {
        var req = URLRequest(url: URL(string: "https://api.github.com/repos/Genymobile/scrcpy/releases/latest")!)
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let t = session.dataTask(with: req) { data, response, error in
            DispatchQueue.main.async {
                if let error { return done(.failure(error)) }
                guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let tag = json["tag_name"] as? String,
                      let assets = json["assets"] as? [[String: Any]]
                else { return done(.failure(InstallError("GitHub didn't answer as expected. Please try again in a moment."))) }
                func find(_ name: String) -> (URL, Int64)? {
                    guard let a = assets.first(where: { $0["name"] as? String == name }),
                          let s = a["browser_download_url"] as? String, let url = URL(string: s) else { return nil }
                    return (url, (a["size"] as? NSNumber)?.int64Value ?? 0)
                }
                let name = "scrcpy-\(platform)-\(tag).tar.gz"
                guard let asset = find(name), let sums = find("SHA256SUMS.txt") else {
                    return done(.failure(InstallError("scrcpy \(tag) has no download for this Mac.")))
                }
                done(.success(Release(tag: tag, asset: asset.0, assetName: name, size: asset.1, sums: sums.0)))
            }
        }
        task = t
        t.resume()
    }

    /// The SHA-256 that scrcpy published for the download.
    private func fetchHash(_ r: Release, _ done: @escaping (Result<String, Error>) -> Void) {
        let t = session.dataTask(with: r.sums) { data, _, error in
            DispatchQueue.main.async {
                if let error { return done(.failure(error)) }
                let text = data.map { String(decoding: $0, as: UTF8.self) } ?? ""
                let line = text.split(separator: "\n").first { $0.hasSuffix(" " + r.assetName) }
                guard let hash = line?.split(separator: " ").first.map(String.init), hash.count == 64 else {
                    return done(.failure(InstallError("scrcpy's list of checksums doesn't include this download.")))
                }
                done(.success(hash.lowercased()))
            }
        }
        task = t
        t.resume()
    }

    func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard busy, downloadTask === task else { return }
        let total = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : release?.size ?? 0
        show(.downloading(totalBytesWritten, total))
    }

    /// The file is deleted when this returns, so it is moved first; checking and unpacking then run off the main thread.
    func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard busy, downloadTask === task, let release, let expectedHash else { return }
        if let status = (downloadTask.response as? HTTPURLResponse)?.statusCode, status != 200 {
            return failed(InstallError("GitHub answered with error \(status)."), update: updating)
        }
        let parent = (ownScrcpyDir as NSString).deletingLastPathComponent
        let staging = parent + "/staging"
        let fm = FileManager.default
        try? fm.removeItem(atPath: staging)
        do {
            try fm.createDirectory(atPath: staging, withIntermediateDirectories: true)
            try fm.moveItem(at: location, to: URL(fileURLWithPath: staging + "/download.tar.gz"))
        } catch {
            return failed(error, update: updating)
        }
        task = nil
        show(.verifying)
        let update = updating
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Self.install(staging: staging, hash: expectedHash, tag: release.tag) }
            DispatchQueue.main.async { [self] in
                try? fm.removeItem(atPath: staging)
                guard busy else { return }
                switch result {
                case .success: finished(release.tag, update: update)
                case .failure(let error): failed(error, update: update)
                }
            }
        }
        // The checksum takes a moment; then the step shown changes to installing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            if busy, case .verifying = step { show(.installing) }
        }
    }

    func urlSession(_: URLSession, task t: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, busy, t === task else { return }
        if (error as NSError).code == NSURLErrorCancelled { return }
        failed(error, update: updating)
    }

    /// Checks the download against scrcpy's checksum, unpacks it and puts it in place of the old copy.
    private static func install(staging: String, hash: String, tag: String) throws {
        let archive = staging + "/download.tar.gz"
        let data = try Data(contentsOf: URL(fileURLWithPath: archive), options: .mappedIfSafe)
        let got = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard got == hash else {
            throw InstallError("The download doesn't match the checksum scrcpy published, so it wasn't installed.")
        }
        let tar = Process()
        tar.executableURL = URL(fileURLWithPath: "/usr/bin/tar")
        tar.arguments = ["-xzf", archive, "-C", staging]
        try tar.run()
        tar.waitUntilExit()
        guard tar.terminationStatus == 0 else { throw InstallError("The download couldn't be unpacked.") }

        let fm = FileManager.default
        guard let folder = try fm.contentsOfDirectory(atPath: staging).first(where: { $0.hasPrefix("scrcpy-") && !$0.hasSuffix(".gz") }) else {
            throw InstallError("The download didn't contain scrcpy.")
        }
        let unpacked = staging + "/" + folder
        for exe in ["scrcpy", "adb"] where !fm.isExecutableFile(atPath: unpacked + "/" + exe) {
            throw InstallError("The download didn't contain \(exe).")
        }
        try tag.write(toFile: unpacked + "/version", atomically: true, encoding: .utf8)
        try? fm.removeItem(atPath: ownScrcpyDir)
        try fm.moveItem(atPath: unpacked, toPath: ownScrcpyDir)
    }
}

struct InstallError: LocalizedError {
    var errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
