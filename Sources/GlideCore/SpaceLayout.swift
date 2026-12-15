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

    /// The Space one step in `direction` (+1 next, -1 previous), or nil at the edge.
    package func neighbor(_ direction: Int) -> Int? {
        guard direction == 1 || direction == -1 else { return nil }
        let next = index + direction
        return (0..<count).contains(next) ? next : nil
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

/// The destination of a release Space Glide just posted, before the system layout catches up.
package struct SpacePrediction {
    package let display: String?
    package let layout: SpaceLayout
    package let until: TimeInterval

    package init?(display: String?, from origin: SpaceLayout, direction: Int, returning: Bool, until: TimeInterval) {
        guard let index = returning ? origin.index : origin.neighbor(direction) else { return nil }
        self.display = display
        layout = SpaceLayout(count: origin.count, index: index)
        self.until = until
    }

    /// A physical gesture may inherit a destination only on a positively identified display.
    package func continuation(on screen: String?, now: TimeInterval) -> SpaceLayout? {
        guard let screen, screen == display, now < until else { return nil }
        return layout
    }
}

/// What a Space-switch press does while a switch is animating.
package enum SwitchQueue {
    package enum Turn: Equatable { case none, back, onAgain }

    /// A press in `direction` (+1 next, -1 previous) while a landing heads
    /// one Space in `heading` from `layout.index` (or, if `returning`, slides
    /// back to it). `pending` counts extra Spaces queued after it, signed.
    /// Presses add up: the same way queues another Space (never past the
    /// last one); the other way first takes back a queued Space, and only
    /// then turns the animation around.
    package static func press(_ direction: Int, heading: Int, returning: Bool, pending: Int,
                              layout: SpaceLayout) -> (turn: Turn, pending: Int) {
        guard direction == 1 || direction == -1, heading == 1 || heading == -1 else { return (.none, pending) }
        // Where the screen ends up with nothing more pressed.
        let landing = returning ? layout.index : layout.index + heading
        let target = landing + pending
        if returning, pending == 0, direction == heading { return (.onAgain, 0) }
        if !returning, pending == 0, direction != heading { return (.back, 0) }
        // Adding toward `direction` from the current target, inside the edges.
        let next = target + direction
        guard (0..<layout.count).contains(next) else { return (.none, pending) }
        return (.none, next - landing)
    }
}

extension SpaceLayout {
    /// Continuous, zero-based position of a swipe within one Dock segment.
    /// The Dock can rubber-band beyond either edge of the display.
    package func position(at progress: Double) -> Double {
        guard count > 1, progress.isFinite else { return Double(index) }
        let offset = min(1, max(-1, progress / step))
        return min(Double(count - 1), max(0, Double(index) + offset))
    }
}
