// swift-tools-version: 5.9
import PackageDescription

// Built into "Bazuca Mime.app" by the Makefile (`make`), not run with `swift run`.
let package = Package(
    name: "BazucaMime",
    platforms: [.macOS(.v12)],
    dependencies: [
        // The updater shared by the Bazuca apps (its design system isn't used here).
        .package(url: "https://github.com/BazucaSoft/bazuca-kit.git", from: "1.0.1"),
    ],
    targets: [
        .executableTarget(
            name: "BazucaMime",
            dependencies: [.product(name: "BazucaUpdate", package: "bazuca-kit")],
            path: "Sources"
        ),
    ]
)
