import Foundation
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

    // Only handle a single display with a known neighbor. A stale layout,
    // a display change or a boundary gesture should leave control with Dock.
    func read() -> SpaceLayout? {
        guard let screens = spaces(connection())?.takeRetainedValue() as? [[String: Any]], screens.count == 1,
              let entries = screens[0]["Spaces"] as? [[String: Any]], entries.count > 1,
              let active = screens[0]["Current Space"] as? [String: Any],
              let id = active["ManagedSpaceID"] as? NSNumber,
              let index = entries.firstIndex(where: { ($0["ManagedSpaceID"] as? NSNumber) == id }) else { return nil }
        return SpaceLayout(count: entries.count, index: index)
    }
}
