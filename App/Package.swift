// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DoReMi",
    platforms: [.macOS(.v15)],
    targets: [
        // Hearing notes, reading sheet music and judging pitch. No screen or sound, so it can all be tested.
        .target(name: "SingCore"),
        // The app itself: microphone, piano and screen.
        .executableTarget(name: "DoReMi", dependencies: ["SingCore"]),
        .testTarget(name: "SingCoreTests", dependencies: ["SingCore"]),
    ],
    swiftLanguageModes: [.v5]
)
