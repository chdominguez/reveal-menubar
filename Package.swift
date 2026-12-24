// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Reveal",
    platforms: [.macOS(.v15)],
    targets: [
        .executableTarget(name: "Reveal", path: "Sources/Reveal", swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "RevealTests", dependencies: ["Reveal"], path: "Tests/RevealTests",
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
