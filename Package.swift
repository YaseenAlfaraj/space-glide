// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SpaceGlide",
    platforms: [.macOS("27.0")],
    targets: [
        // Pure math and layout rules. No private APIs, so it is fully unit-tested.
        .target(name: "GlideCore"),
        // The menu bar app: event tap, private HID/SkyLight calls and UI.
        .executableTarget(name: "SpaceGlide", dependencies: ["GlideCore"]),
        .testTarget(name: "GlideCoreTests", dependencies: ["GlideCore"]),
    ],
    swiftLanguageModes: [.v6]
)
