import AppKit
import GlideCore

// Resolve SkyLight once. Reading the layout is a WindowServer round trip,
// so callers should do it off the release path.
struct SpaceReader {
    private let connection: @convention(c) () -> Int32
    private let spaces: @convention(c) (Int32) -> Unmanaged<CFArray>?

    init?() {
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let getConnection = dlsym(sky, "SLSMainConnectionID"),
              let copySpaces = dlsym(sky, "SLSCopyManagedDisplaySpaces") else { return nil }
        connection = unsafeBitCast(getConnection, to: (@convention(c) () -> Int32).self)
        spaces = unsafeBitCast(copySpaces, to: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self)
    }

    func snapshot() -> [[String: Any]]? {
        spaces(connection())?.takeRetainedValue() as? [[String: Any]]
    }

    /// The Spaces of one display, identified by its UUID. A stale layout or
    /// an unknown display returns nil, which leaves the swipe with the Dock.
    func read(display: String?) -> SpaceLayout? {
        guard let displays = snapshot() else { return nil }
        return SpaceLayout.from(displays: displays, display: display)
    }
}

extension NSScreen {
    /// The UUID SkyLight uses as "Display Identifier" for this screen.
    var displayUUID: String? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(nil, uuid) as String?
    }

    /// A trackpad swipe switches Spaces on the display under the pointer.
    @MainActor static var underPointer: NSScreen? {
        let point = NSEvent.mouseLocation
        return screens.first(where: { NSMouseInRect(point, $0.frame, false) }) ?? main
    }
}
