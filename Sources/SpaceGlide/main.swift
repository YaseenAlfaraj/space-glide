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
    for screen in NSScreen.screens {
        let layout = spaces.read(display: screen.displayUUID)
        print("\(screen.localizedName): \(layout.map { "\($0.count) Spaces, active \($0.index + 1)" } ?? "unsupported")")
    }
    print("Gesture entry points resolved.")
} else {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
}
