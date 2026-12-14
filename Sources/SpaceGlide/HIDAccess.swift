import CoreGraphics
import Darwin

// Resolve the private entry points at launch so a missing symbol leaves the gesture alone.
struct HIDAccess {
    typealias Copy = @convention(c) (CGEvent) -> Unmanaged<CFTypeRef>?
    typealias CopyHID = @convention(c) (CFAllocator?, CFTypeRef) -> Unmanaged<CFTypeRef>?
    typealias Set = @convention(c) (CGEvent, CFTypeRef) -> Void
    typealias Children = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    typealias Kind = @convention(c) (CFTypeRef) -> UInt32
    typealias GetFloat = @convention(c) (CFTypeRef, UInt32) -> Double
    typealias SetFloat = @convention(c) (CFTypeRef, UInt32, Double) -> Void
    typealias SetPhase = @convention(c) (CFTypeRef, UInt16) -> Void

    let copy: Copy
    let copyHID: CopyHID
    let set: Set
    let children: Children
    let kind: Kind
    let getFloat: GetFloat
    let setFloat: SetFloat
    /// Optional: only cancelling a mouse swipe needs it.
    let setPhase: SetPhase?

    static let velocityKind: UInt32 = 9
    static let velocityX = velocityKind << 16
    static let dockSwipeKind: UInt32 = 23
    static let progress = (dockSwipeKind << 16) + 2
    /// Marks events Space Glide posts, so its own event tap ignores them.
    static let tag: Int64 = 0x474C494445

    init?() {
        guard let graphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let ioKit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY),
              let copyAddress = dlsym(graphics, "CGEventCopyIOHIDEvent"),
              let copyHIDAddress = dlsym(ioKit, "IOHIDEventCreateCopy"),
              let setAddress = dlsym(skyLight, "SLEventSetIOHIDEvent"),
              let childrenAddress = dlsym(ioKit, "IOHIDEventGetChildren"),
              let kindAddress = dlsym(ioKit, "IOHIDEventGetType"),
              let getAddress = dlsym(ioKit, "IOHIDEventGetFloatValue"),
              let setFloatAddress = dlsym(ioKit, "IOHIDEventSetFloatValue") else { return nil }

        copy = unsafeBitCast(copyAddress, to: Copy.self)
        copyHID = unsafeBitCast(copyHIDAddress, to: CopyHID.self)
        set = unsafeBitCast(setAddress, to: Set.self)
        children = unsafeBitCast(childrenAddress, to: Children.self)
        kind = unsafeBitCast(kindAddress, to: Kind.self)
        getFloat = unsafeBitCast(getAddress, to: GetFloat.self)
        setFloat = unsafeBitCast(setFloatAddress, to: SetFloat.self)
        setPhase = dlsym(ioKit, "IOHIDEventSetPhase").map { unsafeBitCast($0, to: SetPhase.self) }
    }

    func velocity(in event: CGEvent) -> Double? {
        guard let payload = copy(event)?.takeRetainedValue(),
              let record = velocityRecord(in: payload) else { return nil }
        return getFloat(record, Self.velocityX)
    }

    // Round-trip through Quartz before returning the edit. A read from the
    // in-memory HID object alone cannot detect dropped data on serialization.
    func editingRelease(_ event: CGEvent, to newSpeed: Double,
                        progress: (raw: Double, logical: Double)? = nil) -> CGEvent? {
        guard DockSwipe.isHorizontal(event),
              event.getIntegerValueField(DockSwipe.phase) == DockSwipe.ended,
              let payload = copy(event)?.takeRetainedValue(),
              let updated = copyHID(nil, payload)?.takeRetainedValue(),
              let record = velocityRecord(in: updated),
              let revised = event.copy() else { return nil }
        let legacy = event.getDoubleValueField(DockSwipe.velocityX)
        // The two encodings can use opposite directions with natural scrolling.
        if legacy.isFinite && legacy != 0 {
            revised.setDoubleValueField(DockSwipe.velocityX, value: copysign(abs(newSpeed), legacy))
        }
        if let progress {
            guard kind(updated) == Self.dockSwipeKind else { return nil }
            setFloat(updated, Self.progress, progress.raw)
            revised.setDoubleValueField(DockSwipe.progress, value: progress.logical)
        }
        setFloat(record, Self.velocityX, newSpeed)
        set(revised, updated)
        guard let bytes = revised.data, let check = CGEvent(withDataAllocator: nil, data: bytes),
              DockSwipe.isHorizontal(check),
              check.getIntegerValueField(DockSwipe.phase) == DockSwipe.ended,
              let decoded = velocity(in: check), abs(decoded - Double(Float(newSpeed))) < 0.001 else { return nil }
        if let progress {
            guard let raw = progressOf(check), abs(raw - progress.raw) < 0.00003,
                  abs(check.getDoubleValueField(DockSwipe.progress) - progress.logical) < 0.00003 else { return nil }
        }
        return revised
    }

    func progressOf(_ event: CGEvent) -> Double? {
        guard let root = copy(event)?.takeRetainedValue(), kind(root) == Self.dockSwipeKind else { return nil }
        return getFloat(root, Self.progress)
    }

    // A finger sample checked once per landing. The HID root is a private copy
    // that is never mutated, so every frame can clone it without re-reading.
    struct FrameSource {
        let event: CGEvent
        let root: CFTypeRef
        let raw: Double
        let logical: Double
    }

    // Continue only an existing horizontal gesture, using its own direction,
    // phase, device and scrolling convention. Never create a new swipe.
    func frameSource(_ source: CGEvent) -> FrameSource? {
        guard DockSwipe.isHorizontal(source),
              source.getIntegerValueField(DockSwipe.phase) == DockSwipe.changed,
              let root = copy(source)?.takeRetainedValue(), kind(root) == Self.dockSwipeKind else { return nil }
        let raw = getFloat(root, Self.progress)
        let logical = source.getDoubleValueField(DockSwipe.progress)
        guard abs(raw) > 0.001, abs(abs(raw) - abs(logical)) < 0.001 else { return nil }
        return FrameSource(event: source, root: root, raw: raw, logical: logical)
    }

    // Verify once per landing. Later frames differ only in magnitude, so the
    // serialization round trip is skipped on the per-frame path.
    func frame(_ source: FrameSource, magnitude: Double, verify: Bool = false) -> CGEvent? {
        guard (0...2).contains(magnitude),
              let payload = copyHID(nil, source.root)?.takeRetainedValue(),
              let event = source.event.copy() else { return nil }
        let value = copysign(magnitude, source.raw)
        setFloat(payload, Self.progress, value)
        event.setDoubleValueField(DockSwipe.progress, value: copysign(magnitude, source.logical))
        set(event, payload)
        event.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        guard verify else { return event }
        guard let bytes = event.data, let decoded = CGEvent(withDataAllocator: nil, data: bytes),
              let decodedValue = progressOf(decoded), abs(decodedValue - value) < 0.00003,
              decoded.getIntegerValueField(DockSwipe.phase) == DockSwipe.changed else { return nil }
        return event
    }

    func velocityRecord(in event: CFTypeRef) -> CFTypeRef? {
        guard let records = children(event)?.takeUnretainedValue() else { return nil }
        for index in 0..<CFArrayGetCount(records) {
            guard let pointer = CFArrayGetValueAtIndex(records, index) else { continue }
            let record = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            if kind(record) == Self.velocityKind { return record }
        }
        return nil
    }
}
