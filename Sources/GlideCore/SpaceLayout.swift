import Foundation

// The Spaces on the display being swiped and which one is active.
package struct SpaceLayout: Equatable {
    package let count: Int
    package let index: Int

    package init(count: Int, index: Int) {
        self.count = count
        self.index = index
    }

    /// The Dock's progress distance between neighboring Spaces.
    package var step: Double { Double(count) / Double(count - 1) }

    /// Whether a swipe released at `progress` has a neighbor to land on and
    /// has not already reached it. Anything else stays with the Dock.
    package func canFinish(_ progress: Double) -> Bool {
        guard abs(progress) > 0.005, abs(progress) < step * 0.998 else { return false }
        return progress > 0 ? index + 1 < count : index > 0
    }

    /// Picks one display from `SLSCopyManagedDisplaySpaces` output.
    ///
    /// With "Displays have separate Spaces" off there is a single entry, which
    /// is used as is. Otherwise each display has its own entry, and only the
    /// one whose "Display Identifier" matches `display` (a CGDisplay UUID
    /// string) is used. An unknown display or active Space returns nil.
    package static func from(displays: [[String: Any]], display: String?) -> SpaceLayout? {
        let entry: [String: Any]
        if displays.count == 1 {
            entry = displays[0]
        } else {
            guard let display, let match = displays.first(where: {
                ($0["Display Identifier"] as? String)?.caseInsensitiveCompare(display) == .orderedSame
            }) else { return nil }
            entry = match
        }
        guard let spaces = entry["Spaces"] as? [[String: Any]], spaces.count > 1,
              let active = entry["Current Space"] as? [String: Any],
              let id = active["ManagedSpaceID"] as? NSNumber,
              let index = spaces.firstIndex(where: { ($0["ManagedSpaceID"] as? NSNumber) == id }) else { return nil }
        return SpaceLayout(count: spaces.count, index: index)
    }
}
