import AppKit
import GlideCore

// `--check` verifies the private entry points resolve on this macOS build
// without installing an event tap. Pure math is covered by `swift test`.
if CommandLine.arguments.contains("--check") {
    guard HIDAccess() != nil else {
        print("Required gesture APIs are unavailable.")
        exit(1)
    }
    guard let spaces = SpaceReader() else {
        print("SkyLight Space APIs are unavailable.")
        exit(1)
    }
    print("Space Glide \(AppInfo.version)")
    print("Space count", spaces.read()?.count as Any)
    print("Gesture entry points resolved.")
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
