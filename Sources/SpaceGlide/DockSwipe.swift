import CoreGraphics

// The Dock's private event fields. Only horizontal Space swipe releases qualify.
enum DockSwipe {
    static let eventType: UInt32 = 30
    static let hidType = CGEventField(rawValue: 110)!
    static let progress = CGEventField(rawValue: 124)!
    static let axis = CGEventField(rawValue: 123)!
    static let velocityX = CGEventField(rawValue: 129)!
    static let phase = CGEventField(rawValue: 132)!
    /// A second copy of the phase that real releases carry.
    static let phaseCopy = CGEventField(rawValue: 134)!
    /// Set on finished releases, clear on cancelled ones.
    static let releaseFlags = CGEventField(rawValue: 59)!
    static let fluidTouch: Int64 = 23

    // Gesture phases as they appear in `phase`.
    static let began: Int64 = 1
    static let changed: Int64 = 2
    static let ended: Int64 = 4
    static let cancelled: Int64 = 8

    static func isHorizontal(_ event: CGEvent) -> Bool {
        event.type.rawValue == eventType &&
        event.getIntegerValueField(hidType) == fluidTouch &&
        event.getIntegerValueField(axis) == 1
    }
}
