import AppKit
import GlideCore

/// A stationary, click-through page control. Only the latest sample in a
/// run-loop turn is rendered. Window work never runs inside the event tap.
@MainActor
final class SpaceIndicator {
    private struct Sample {
        let screen: NSScreen
        let count: Int
        let position: Double
    }

    private var pending: Sample?
    private var current: Sample?
    private var expiry: TimeInterval = 0
    private var timer: Timer?
    private var fading = false
    private let dots = SpaceDots()
    private lazy var overlay = IndicatorLayer()
    private lazy var panel: NSPanel = {
        let window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                             backing: .buffered, defer: true)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .statusBar
        window.collectionBehavior = [.stationary, .fullScreenAuxiliary, .ignoresCycle]
        if overlay == nil { window.collectionBehavior.insert(.canJoinAllSpaces) }
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        window.isExcludedFromWindowsMenu = true
        window.animationBehavior = .none
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = 17
        glass.contentView = dots
        dots.autoresizingMask = [.width, .height]
        window.contentView = glass
        return window
    }()

    func update(on screen: NSScreen, layout: SpaceLayout, progress: Double = 0) {
        guard layout.count > 1 else { return }
        let sample = Sample(screen: screen, count: layout.count, position: layout.position(at: progress))
        if pending == nil {
            DispatchQueue.main.async { [weak self] in self?.render() }
        }
        pending = sample
    }

    private func render() {
        guard let sample = pending else { return }
        pending = nil
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if current?.screen !== sample.screen || current?.count != sample.count {
            let frame = sample.screen.visibleFrame
            let width = min(frame.width - 32, 44 + 16 * CGFloat(sample.count - 1))
            panel.setFrame(NSRect(x: (frame.midX - width/2).rounded(), y: frame.minY + 22,
                                  width: width, height: 34), display: false)
            dots.frame = CGRect(x: 0, y: 0, width: width, height: 34)
            dots.count = sample.count
        }
        dots.position = reduced ? sample.position.rounded() : sample.position
        if current == nil || fading {
            if current == nil {
                panel.alphaValue = 0
                panel.orderFrontRegardless()
                overlay?.pin(panel)
            }
            fading = false
            NSAnimationContext.runAnimationGroup { context in
                context.duration = reduced ? 0 : 0.09
                panel.animator().alphaValue = 1
            }
        }
        current = sample
        expiry = CACurrentMediaTime() + 0.48
        if timer == nil { scheduleExpiry() }
    }

    // Don't create a timer for every progress frame. A new swipe can
    // extend the deadline or interrupt a fade without flashing the panel.
    private func scheduleExpiry() {
        let delay = max(0, expiry - CACurrentMediaTime())
        let next = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.expire() }
        }
        timer = next
        RunLoop.main.add(next, forMode: .common)
    }

    private func expire() {
        timer = nil
        if CACurrentMediaTime() < expiry {
            scheduleExpiry()
        } else if fading || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            hide()
        } else {
            fading = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.16
                panel.animator().alphaValue = 0
            }
            expiry = CACurrentMediaTime() + 0.17
            scheduleExpiry()
        }
    }

    func hide() {
        pending = nil
        timer?.invalidate()
        timer = nil
        if current != nil { panel.orderOut(nil) }
        current = nil
        fading = false
    }
}

private final class SpaceDots: NSView {
    var count = 0
    var position = 0.0 { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard count > 1 else { return }
        let pitch = (bounds.width - 44) / CGFloat(count - 1)
        let radius = min(3, pitch * 0.25)
        func dot(_ index: Double, radius: CGFloat) {
            NSBezierPath(ovalIn: CGRect(x: 22 + pitch * index - radius, y: bounds.midY - radius,
                                        width: 2 * radius, height: 2 * radius)).fill()
        }
        NSColor.labelColor.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.56 : 0.27).setFill()
        for index in 0..<count { dot(Double(index), radius: radius) }
        NSColor.labelColor.setFill()
        dot(position, radius: radius * 1.5)
    }
}

/// AppKit's .stationary governs Exposé. A Dock swipe can still translate
/// the whole desktop with the panel inside it. Keep only this panel in a
/// process-owned overlay space, independent of the user's managed desktops.
/// The main connection owns the space for the lifetime of the app.
@MainActor
private struct IndicatorLayer {
    private typealias Attach = @convention(c) (Int32, UInt64, CFArray, UInt32) -> Void
    private let connection: Int32
    private let space: UInt64
    private let attach: Attach

    init?() {
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let main = dlsym(sky, "SLSMainConnectionID"),
              let create = dlsym(sky, "SLSSpaceCreate"),
              let level = dlsym(sky, "SLSSpaceSetAbsoluteLevel"),
              let show = dlsym(sky, "SLSShowSpaces"),
              let add = dlsym(sky, "SLSSpaceAddWindowsAndRemoveFromSpaces") else { return nil }
        connection = unsafeBitCast(main, to: (@convention(c) () -> Int32).self)()
        guard connection != 0 else { return nil }
        let make = unsafeBitCast(create, to: (@convention(c) (Int32, Int32, UInt64) -> UInt64).self)
        space = make(connection, 1, 0) // Application overlay, not a Mission Control desktop.
        guard space != 0 else { return nil }
        attach = unsafeBitCast(add, to: Attach.self)
        let setLevel = unsafeBitCast(level, to: (@convention(c) (Int32, UInt64, Int32) -> Void).self)
        let showSpaces = unsafeBitCast(show, to: (@convention(c) (Int32, CFArray) -> Void).self)
        setLevel(connection, space, 0)
        showSpaces(connection, [NSNumber(value: space)] as CFArray)
    }

    func pin(_ panel: NSPanel) {
        guard panel.windowNumber > 0 else { return }
        // Remove ordinary Space memberships so the compositor never slides
        // a second copy away with the outgoing desktop.
        attach(connection, space, [NSNumber(value: panel.windowNumber)] as CFArray, 0x7)
    }
}
