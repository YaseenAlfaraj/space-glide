// The Spaces on the one supported display and which one is active.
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
}
