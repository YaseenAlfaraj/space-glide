import CoreGraphics
import Foundation

// A recorded trackpad swipe used as the model for swipes Space Glide starts
// itself (from a mouse button). Copying real events keeps every private field
// the Dock expects, device and scrolling convention included; only progress,
// velocity, phase-specific values and timestamps are rewritten.
struct GestureTemplates {
    let began: CGEvent
    let changed: CGEvent
    let ended: CGEvent
    /// Sign relating the raw HID progress to the logical progress field.
    /// They are opposite with natural scrolling.
    let flip: Double

    private static let keys = ["templateBegan", "templateChanged", "templateEnded"]

    init?(began: CGEvent, changed: CGEvent, ended: CGEvent, hid: HIDAccess) {
        guard DockSwipe.isHorizontal(began), DockSwipe.isHorizontal(changed), DockSwipe.isHorizontal(ended),
              began.getIntegerValueField(DockSwipe.phase) == DockSwipe.began,
              changed.getIntegerValueField(DockSwipe.phase) == DockSwipe.changed,
              ended.getIntegerValueField(DockSwipe.phase) == DockSwipe.ended,
              hid.progressOf(began) != nil,
              let raw = hid.progressOf(changed),
              hid.velocity(in: ended) != nil else { return nil }
        let logical = changed.getDoubleValueField(DockSwipe.progress)
        guard abs(raw) > 0.001, abs(logical) > 0.001 else { return nil }
        self.began = began
        self.changed = changed
        self.ended = ended
        flip = (raw > 0) == (logical > 0) ? 1 : -1
    }

    static func load(hid: HIDAccess) -> GestureTemplates? {
        let defaults = UserDefaults.standard
        let events = keys.compactMap { key -> CGEvent? in
            guard let data = defaults.data(forKey: key) else { return nil }
            return CGEvent(withDataAllocator: nil, data: data as CFData)
        }
        guard events.count == 3 else { return nil }
        return GestureTemplates(began: events[0], changed: events[1], ended: events[2], hid: hid)
    }

    func save() {
        for (key, event) in zip(Self.keys, [began, changed, ended]) {
            if let data = event.data { UserDefaults.standard.set(data as Data, forKey: key) }
        }
    }
}

extension HIDAccess {
    /// A frame source for a synthetic swipe in `direction` (+1 next Space,
    /// -1 previous). Only the signs of raw and logical matter to `frame`.
    func source(from template: CGEvent, direction: Double, flip: Double) -> FrameSource? {
        guard let root = copy(template)?.takeRetainedValue(), kind(root) == Self.dockSwipeKind else { return nil }
        return FrameSource(event: template, root: root, raw: direction * flip, logical: direction)
    }

    /// A release for a synthetic swipe at `progress`, moving at `speed`
    /// (positive toward the target Space, negative back, 0 held still).
    /// Checked by a Quartz round trip.
    ///
    /// With `cancelled`, it is marked the way the trackpad marks a swipe
    /// slid back before lifting: the phase in both event fields and in the
    /// HID payload, and the release flags cleared. The Dock then returns.
    func syntheticRelease(_ template: CGEvent, direction: Double, flip: Double, progress: Double, speed: Double,
                          cancelled: Bool = false) -> CGEvent? {
        guard template.getIntegerValueField(DockSwipe.phase) == DockSwipe.ended,
              let payload = copy(template)?.takeRetainedValue(),
              let updated = copyHID(nil, payload)?.takeRetainedValue(),
              let record = velocityRecord(in: updated),
              let revised = template.copy() else { return nil }
        // The HID record stores 32-bit floats; round so the check below matches.
        let rawSpeed = Double(Float(direction * flip * speed))
        revised.setDoubleValueField(DockSwipe.progress, value: direction * abs(progress))
        revised.setDoubleValueField(DockSwipe.velocityX, value: direction * speed)
        if kind(updated) == Self.dockSwipeKind { setFloat(updated, Self.progress, direction * flip * abs(progress)) }
        setFloat(record, Self.velocityX, rawSpeed)
        let phase = cancelled ? DockSwipe.cancelled : DockSwipe.ended
        if cancelled {
            guard let setPhase else { return nil }
            setPhase(updated, UInt16(phase))
            revised.setIntegerValueField(DockSwipe.releaseFlags, value: 0)
        }
        revised.setIntegerValueField(DockSwipe.phase, value: phase)
        revised.setIntegerValueField(DockSwipe.phaseCopy, value: phase)
        set(revised, updated)
        revised.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        guard let bytes = revised.data, let check = CGEvent(withDataAllocator: nil, data: bytes),
              DockSwipe.isHorizontal(check),
              check.getIntegerValueField(DockSwipe.phase) == phase,
              check.getIntegerValueField(DockSwipe.phaseCopy) == phase,
              let decoded = velocity(in: check), abs(decoded - rawSpeed) < 0.001 else { return nil }
        return revised
    }
}
