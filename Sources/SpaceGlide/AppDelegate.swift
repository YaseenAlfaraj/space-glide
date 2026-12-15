import AppKit
import SwiftUI
import QuartzCore
import ApplicationServices
import OSLog
import GlideCore

// A released swipe that Space Glide is animating to its neighbor, or back
// to where it began when the user changed their mind.
struct Landing {
    let source: HIDAccess.FrameSource
    /// Posted when the animation ends: the release, or a cancel when returning.
    let end: CGEvent
    let start: CFTimeInterval
    let path: any ProgressPath
    let screen: NSScreen
    let layout: SpaceLayout
    let returning: Bool
    /// Where the pointer was when it started. The Dock switches Spaces on
    /// the display an event's location is on.
    let location: CGPoint
    /// Frames for negative progress: a swipe reversed past where it began
    /// still shows the first direction until it crosses its start.
    var behind: HIDAccess.FrameSource? = nil
    /// Only finger and mouse-drag landings can be handed off at their last posted frame.
    var lastDragProgress: Double?
    /// +1 toward the next Space, -1 the previous one.
    var direction: Int { source.logical > 0 ? 1 : -1 }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let hid = HIDAccess()
    private let spaces = SpaceReader()
    private let indicator = SpaceIndicator()
    private var indicatedProgress: Double?
    private var lastLayouts: [String: SpaceLayout] = [:]

    // Include native switches (Mission Control, system shortcuts, native
    // finishes). Compare displays instead of assuming the pointer moved too.
    private func refreshIndicatorLayouts(showChanges: Bool) {
        guard settings.showSpaceIndicator, let displays = spaces?.snapshot() else { return }
        var layouts: [String: SpaceLayout] = [:]
        let screens = displays.count == 1 ? [NSScreen.underPointer].compactMap { $0 } : NSScreen.screens
        for screen in screens {
            let display = screen.displayUUID
            guard let layout = SpaceLayout.from(displays: displays, display: display) else { continue }
            let key = displays.count == 1 ? "shared" : display ?? ""
            layouts[key] = layout
            if showChanges, let previous = lastLayouts[key], previous.index != layout.index,
               landing == nil, !trackingPhysicalSwipe {
                indicator.update(on: screen, layout: layout)
            }
        }
        lastLayouts = layouts
    }

    @objc private func resetIndicator() {
        indicatedProgress = nil
        indicator.hide()
        lastLayouts.removeAll()
        refreshIndicatorLayouts(showChanges: false)
    }

    // Read when a swipe begins. The active Space cannot change until release,
    // so this matches a read at release without the WindowServer round trip.
    private var gestureTarget: (layout: SpaceLayout, screen: NSScreen)?
    // SkyLight reports the old Space until the Dock finishes switching, so
    // the layout (and with it the first/last Space check) is stale until then.
    // During this window only our own same-display destination is reliable.
    private var settlingUntil: CFTimeInterval = 0
    private var needsNativeRelease = false
    private var gestureBeganAt: UInt64 = 0
    private static let nativeSettleTime = 0.7
    private static let landingSettleMargin = 0.25

    /// The display being swiped (the one under the pointer) and its Spaces.
    private func readTarget() -> (layout: SpaceLayout, screen: NSScreen)? {
        guard let screen = NSScreen.underPointer,
              let layout = spaces?.read(display: screen.displayUUID) else { return nil }
        return (layout, screen)
    }
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let statusLine = NSMenuItem()
    private let enabledItem = NSMenuItem(title: "Enabled", action: nil, keyEquivalent: "")
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "Timing")
    private var pending: (start: ContinuousClock.Instant, boosted: Bool)?
    private var retryTimer: Timer?

    // MARK: Settings

    let settings = GlideSettings()
    let status = GlideStatus()
    private var settingsWindow: NSWindow?

    // Short names for the settings the event path reads.
    private var targetVelocity: Int { settings.activeMode }
    private var shape: CurveShape { settings.shape }
    private var savedCurve: Bezier { settings.curve }
    private var appleDuration: Int { settings.durationMS }
    private var matchSwipeSpeed: Bool { settings.matchSwipeSpeed }
    private static let appleMode = GlideSettings.appleMode

    @objc func showSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, status: status, actions: SettingsActions(
                requestPermission: { [weak self] in self?.requestPermission() },
                revealApp: { [weak self] in self?.reveal() }))
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Space Glide"
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        publishStatus()
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleEnabled() {
        settings.enabled.toggle()
    }

    private var releases = 0 { didSet { status.releases = releases } }
    private var edits = 0 { didSet { status.spedUp = edits } }

    private var trackingPhysicalSwipe = false
    private var fingerSample: CGEvent?
    private var landing: Landing?
    private var displayLink: CADisplayLink?
    private var watchdog: Timer?
    private var activationStart: ContinuousClock.Instant?

    // MARK: Measurements

    @objc private func activated() {
        guard let start = activationStart else { return }
        activationStart = nil
        let t = start.duration(to: .now).components
        let ms = Int(t.seconds * 1000 + t.attoseconds / 1_000_000_000_000_000)
        guard (0...1500).contains(ms) else { return }
        status.activationTime = ms
        logger.notice("App activation after release: \(ms, privacy: .public) ms")
    }

    @objc private func spaceChanged() {
        DispatchQueue.main.async { [weak self] in self?.refreshIndicatorLayouts(showChanges: true) }
        // The switch is done, so the next layout read is current.
        settlingUntil = 0
        if queuedSteps != 0 {
            // Give the Dock a moment to finish before the next switch.
            let timer = Timer(timeInterval: 0.03, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.runQueuedPress() }
            }
            RunLoop.main.add(timer, forMode: .common)
        }
        guard let pending else { return }
        self.pending = nil
        let elapsed = pending.start.duration(to: .now)
        guard elapsed > .zero, elapsed < .seconds(2) else { return }
        let parts = elapsed.components
        let milliseconds = Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
        if pending.boosted { status.boostedTime = milliseconds } else { status.normalTime = milliseconds }
        logger.notice("Space notification after release: \(milliseconds, privacy: .public) ms, boosted: \(pending.boosted, privacy: .public)")
    }

    // MARK: Landing animation

    private func beginLanding(end: CGEvent, sample: CGEvent, speed: Double, ms: Int) -> Bool {
        // Fall back to a direct read only if the begin-time read has not run yet.
        guard let hid, let target = gestureTarget ?? readTarget(),
              let source = hid.frameSource(sample) else {
            logger.notice("No supported layout or progress record")
            return false
        }
        let (layout, screen) = target
        let raw = source.raw
        let logical = source.logical
        logger.notice("Progress \(logical, privacy: .public), raw \(raw, privacy: .public), speed \(speed, privacy: .public), spaces \(layout.count, privacy: .public), index \(layout.index, privacy: .public), display \(screen.localizedName, privacy: .public)")
        guard layout.canFinish(logical), raw * speed > 0 else { return false }
        let base = Double(ms) / 1000
        // Shortcut presses arrive as very short swipes; time them as fast flicks.
        let gestureSeconds = Double(end.timestamp &- gestureBeganAt) / 1e9
        let timingSpeed = AdaptiveTiming.effectiveSpeed(speed, gestureSeconds: gestureSeconds,
                                                         minimum: settings.minimumSpeed)
        let seconds = matchSwipeSpeed ? AdaptiveTiming.duration(base: base, speed: timingSpeed) : base
        // Apple-style already takes off at the finger's speed; Bezier curves
        // get their takeoff reshaped to match.
        var custom = targetVelocity == Self.appleMode ? shape.bezier(savedCurve) : nil
        if matchSwipeSpeed { custom = custom?.adapted(intensity: AdaptiveTiming.intensity(speed: timingSpeed)) }
        logger.notice("Gesture \(Int(gestureSeconds * 1000), privacy: .public) ms, timing speed \(timingSpeed, privacy: .public)")
        let curve = Curve(start: raw, distance: layout.step, speed: AdaptiveTiming.floored(speed, minimum: settings.minimumSpeed), seconds: seconds, appleStyle: targetVelocity == Self.appleMode && shape == .apple,
                          custom: custom)
        // Test a complete frame before deferring the physical release.
        guard hid.frame(source, magnitude: curve.goal, verify: true) != nil,
              let release = hid.editingRelease(end, to: speed) else { return false }
        release.setIntegerValueField(.eventSourceUserData, value: HIDAccess.tag)
        startLanding(source: source, release: release, path: curve, screen: screen, layout: layout)
        landing?.lastDragProgress = abs(raw)
        return true
    }

    /// Animates `source` along `path` on `screen`, then posts `release`.
    private func startLanding(source: HIDAccess.FrameSource, release: CGEvent, path: any ProgressPath,
                              screen: NSScreen, layout: SpaceLayout, returning: Bool = false, location: CGPoint? = nil,
                              behind: HIDAccess.FrameSource? = nil) {
        stopAnimation()
        let now = CACurrentMediaTime()
        landing = Landing(source: source, end: release, start: now, path: path, screen: screen, layout: layout,
                          returning: returning, location: location ?? Self.pointer(), behind: behind)
        settlingUntil = now + path.duration + Self.landingSettleMargin
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        let rate = Float(max(30, min(120, screen.maximumFramesPerSecond)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, rate), maximum: rate, preferred: rate)
        displayLink = link
        link.add(to: .main, forMode: .common)
        let timer = Timer(timeInterval: path.duration + 0.06, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.complete() }
        }
        watchdog = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    // MARK: Mouse

    // Model for swipes started from the mouse: the latest real trackpad
    // swipe, saved so it survives relaunches.
    private var templates: GestureTemplates?
    private var recording: (began: CGEvent?, changed: CGEvent?)
    private var templatesRefreshed = false

    private var mouseMode: MouseMode { settings.mouseMode }
    private var dragButton: Int64 { Int64(settings.dragButton) }
    private var dragDistance: Double { settings.dragDistance }
    private var swapMouseButtons: Bool { settings.swapMouse }
    private var drag: (start: CGPoint, down: CGEvent, triggered: Bool, samples: [MouseDrag.Sample])?
    // Our own synthetic gesture comes back through the tap without its tag
    // (Quartz strips it from begin and progress frames), so ignore Dock
    // events until it is over.
    private var ignoreDockEventsUntil: CFTimeInterval = 0
    // A press while the screen is still moving runs once it lands, when
    // SkyLight reports the new Space.
    private var queuedSteps = 0
    /// A press the other way while a switch slides back: the Space to move
    /// once it is back, signed (+ next).
    private var pendingSteps = 0
    /// The last switch request came from a keyboard shortcut (not a mouse button).
    private var fromShortcut = false
    /// Where our own switches left a display. SkyLight reports the old Space
    /// until the Dock finishes (~0.3–0.7 s), so chained switches use this.
    private var predicted: SpacePrediction?
    private static let predictionLifetime = 1.0
    private var queueTimer: Timer?
    /// When we last posted a swipe start; its echo comes back within a few ms.
    private var syntheticBeganAt: CFTimeInterval = 0
    /// Back (3) goes right and forward (4) left, matching LinearMouse's setup.
    private static let mouseButtonDirections: [Int64: Int] = [3: 1, 4: -1]

    /// Remembers the parts of a real horizontal swipe as the model.
    private func recordTemplate(_ event: CGEvent, phase: Int64) {
        guard !templatesRefreshed, let hid else { return }
        switch phase {
        case DockSwipe.began: recording = (event.copy(), nil)
        case DockSwipe.changed where recording.changed == nil && recording.began != nil:
            if let raw = hid.progressOf(event), abs(raw) > 0.001 { recording.changed = event.copy() }
        case DockSwipe.ended:
            if let began = recording.began, let changed = recording.changed, let ended = event.copy(),
               let recorded = GestureTemplates(began: began, changed: changed, ended: ended, hid: hid) {
                templates = recorded
                recorded.save()
                templatesRefreshed = true
                status.hasSwipeModel = true
                logger.notice("Recorded swipe model for the mouse")
            }
            recording = (nil, nil)
        default: break
        }
    }

    private static let downTypes: Set<CGEventType> = [.rightMouseDown, .otherMouseDown]
    private static let upTypes: Set<CGEventType> = [.rightMouseUp, .otherMouseUp]
    private static let dragTypes: Set<CGEventType> = [.rightMouseDragged, .otherMouseDragged]

    /// Mouse events in the tap. Returns nil to swallow.
    private func handleMouse(_ type: CGEventType, event: CGEvent, proxy: CGEventTapProxy) -> Unmanaged<CGEvent>? {
        let original = Unmanaged.passUnretained(event)
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        guard mouseMode != .off, targetVelocity != 0, templates != nil else { return original }
        switch mouseMode {
        case .off:
            return original
        case .click:
            // The matching up is swallowed too, so apps don't see a stray Back/Forward.
            guard let direction = Self.mouseButtonDirections[button],
                  Self.downTypes.contains(type) || Self.upTypes.contains(type) else { return original }
            if Self.downTypes.contains(type) {
                fromShortcut = false
                requestSwitch(swapMouseButtons ? -direction : direction)
            }
            return nil
        case .drag:
            guard button == dragButton else { return original }
            if Self.downTypes.contains(type) {
                guard let down = event.copy() else { return original }
                drag = (event.location, down, false, [Self.sample(event)])
                return nil
            }
            guard var current = drag else { return original }
            if Self.dragTypes.contains(type) {
                // Keep only what the speed window needs.
                let sample = Self.sample(event)
                current.samples.removeAll { sample.time - $0.time > MouseDrag.sampleWindow * 2 }
                current.samples.append(sample)
                if current.triggered {
                    moveMouseSwipe(to: event.location.x)
                } else if let direction = MouseDrag.direction(
                    dx: event.location.x - current.start.x, dy: event.location.y - current.start.y, distance: dragDistance) {
                    // Past the distance: the "finger" touches down here.
                    current.triggered = true
                    beginMouseSwipe(direction, pressedAt: current.start.x)
                }
                drag = current
                return nil
            }
            if Self.upTypes.contains(type) {
                drag = nil
                if current.triggered {
                    // The mouse sends nothing while it rests, so the release
                    // itself shows whether it stopped before letting go.
                    endMouseSwipe(samples: current.samples + [Self.sample(event)])
                    return nil
                }
                // No gesture: replay the click so the button still works.
                let now = DispatchTime.now().uptimeNanoseconds
                current.down.timestamp = now
                current.down.tapPostEvent(proxy)
                if let up = event.copy() {
                    up.timestamp = now
                    up.tapPostEvent(proxy)
                }
                return nil
            }
            return original
        }
    }

    // MARK: Keyboard shortcuts

    /// The key of a matched shortcut, so its key up is swallowed too.
    /// Shortcut keys whose key down was swallowed; their key ups are too.
    /// Several can be down at once when presses roll into each other.
    private var heldShortcutKeys: Set<Int> = []

    /// Switches on a matching shortcut, like a Back/Forward click, and keeps
    /// the key from the frontmost app. Held keys don't repeat the switch.
    private func handleKey(_ type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let original = Unmanaged.passUnretained(event)
        let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp {
            return heldShortcutKeys.remove(keyCode) != nil ? nil : original
        }
        guard !settings.isRecordingShortcut, targetVelocity != 0, templates != nil else { return original }
        let flags = event.flags.rawValue
        let direction: Int
        if settings.nextShortcut?.matches(keyCode: keyCode, flags: flags) == true {
            direction = 1
        } else if settings.previousShortcut?.matches(keyCode: keyCode, flags: flags) == true {
            direction = -1
        } else {
            return original
        }
        heldShortcutKeys.insert(keyCode)
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
            fromShortcut = true
            requestSwitch(direction)
        }
        return nil
    }

    /// Recreates the event tap, whose event list depends on the settings.
    private func restartTap() {
        if let tap {
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(tap)
            self.tap = nil
            source = nil
        }
        refreshConnection()
    }

    // MARK: Mouse drag as a finger

    /// A swipe driven by a held mouse button. It is the recorded trackpad
    /// swipe replayed with the mouse's progress, and goes through the same
    /// `trackSwipe` as a real finger, so release, landing and the first/last
    /// Space checks behave the same. Like a finger it can move both ways.
    private struct MouseSwipe {
        /// Where the button went down, and the start distance around it.
        let pressX: Double
        let deadZone: Double
        /// +1 when dragging left heads to the next Space (Swap Directions: -1).
        let leftToNext: Double
        /// Frame sources toward the next (+1) and previous (-1) Space.
        let next: HIDAccess.FrameSource
        let previous: HIDAccess.FrameSource
        let step: Double
        /// The pointer when the drag started, so every event targets its display.
        let location: CGPoint
        /// Signed: positive toward the next Space.
        var progress = 0.0
    }
    private var mouseSwipe: MouseSwipe?

    /// `dragDirection` is +1 for a leftward drag (before Swap Directions).
    private func beginMouseSwipe(_ dragDirection: Int, pressedAt x: Double) {
        guard let hid, let templates else { return }
        let leftToNext = swapMouseButtons ? -1.0 : 1.0
        let direction = Double(dragDirection) * leftToNext
        guard let beganSource = hid.source(from: templates.began, direction: direction, flip: templates.flip),
              let next = hid.source(from: templates.changed, direction: 1, flip: templates.flip),
              let previous = hid.source(from: templates.changed, direction: -1, flip: templates.flip),
              let began = hid.frame(beganSource, magnitude: 0, verify: false),
              hid.frame(next, magnitude: 0.5, verify: true) != nil else {
            logger.notice("Mouse drag: swipe model rejected")
            return
        }
        let target = readTarget()
        let location = Self.pointer()
        mouseSwipe = MouseSwipe(pressX: x, deadZone: dragDistance, leftToNext: leftToNext, next: next, previous: previous,
                                step: target?.layout.step ?? 1, location: location)
        deliverMouseSwipe(began, at: location)
        // Already read, so the release needs no second WindowServer trip.
        // A new drag can interrupt a landing. Its predicted destination takes
        // precedence over the pre-interruption SkyLight read above.
        if trackingPhysicalSwipe && gestureTarget == nil { gestureTarget = target }
    }

    private func mouseFrame(_ swipe: MouseSwipe) -> CGEvent? {
        hid?.frame(swipe.progress >= 0 ? swipe.next : swipe.previous, magnitude: abs(swipe.progress))
    }

    private func moveMouseSwipe(to x: Double) {
        guard var swipe = mouseSwipe else { return }
        let along = MouseDrag.along(offset: (swipe.pressX - x) * swipe.leftToNext, deadZone: swipe.deadZone)
        swipe.progress = MouseDrag.progress(along: along,
                                            pointsPerSpace: settings.dragPerSpace, step: swipe.step)
        mouseSwipe = swipe
        if let frame = mouseFrame(swipe) { deliverMouseSwipe(frame, at: swipe.location) }
    }

    /// Lifts the "finger": a fresh position, then either a release that goes
    /// on to the neighbor or a cancel that slides back, as the trackpad does.
    private func endMouseSwipe(samples: [MouseDrag.Sample]) {
        guard let swipe = mouseSwipe, let hid, let templates else { return }
        mouseSwipe = nil
        // Echoes of these frames may still be on their way back.
        defer { ignoreDockEventsUntil = CACurrentMediaTime() + 0.15 }
        if let frame = mouseFrame(swipe) { deliverMouseSwipe(frame, at: swipe.location) }
        let alongPerSecond = -(MouseDrag.velocity(samples) ?? 0) * swipe.leftToNext
        let direction: Double = swipe.progress >= 0 ? 1 : -1
        let speed = MouseDrag.release(progress: swipe.progress, alongPerSecond: alongPerSecond, step: swipe.step)
        logger.notice("Mouse drag released at progress \(swipe.progress, privacy: .public), \(Int(alongPerSecond), privacy: .public) pt/s, \(speed == nil ? "going back" : "going on", privacy: .public)")
        // Going back is a cancelled release, as when fingers slide back.
        guard let release = hid.syntheticRelease(templates.ended, direction: direction, flip: templates.flip,
                                                 progress: abs(swipe.progress), speed: speed ?? 0,
                                                 cancelled: speed == nil) else {
            logger.notice("Mouse drag: release model rejected")
            return
        }
        deliverMouseSwipe(release, at: swipe.location)
    }

    /// Hands a mouse-made event to the finger logic, then on to the Dock.
    private func deliverMouseSwipe(_ event: CGEvent, at location: CGPoint) {
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        event.location = location
        switch trackSwipe(event, proxy: nil, synthetic: true) {
        case .pass: event.post(tap: .cgSessionEventTap)
        case .swallow: break
        case .replace(let revised): revised.post(tap: .cgSessionEventTap)
        }
    }

    private static func sample(_ event: CGEvent) -> MouseDrag.Sample {
        MouseDrag.Sample(time: Double(event.timestamp) / 1e9, x: event.location.x)
    }

    /// A shortcut or click: switches one Space now, adds to or turns the
    /// running switch, or waits for a switch macOS is still finishing.
    private func requestSwitch(_ direction: Int) {
        // A finger or mouse drag is moving the Space right now; a second
        // gesture on top of it would confuse the Dock.
        guard mouseSwipe == nil, !(trackingPhysicalSwipe && landing == nil),
              let screen = NSScreen.underPointer else { return }
        if let landing {
            if landing.screen == screen {
                addPress(direction, to: landing)
                return
            }
            // Another display: let this one finish where it was heading.
            finish()
        }
        let now = CACurrentMediaTime()
        // Right after our own switch the result is known, so there is no
        // need to wait for SkyLight to catch up.
        if now < settlingUntil, predictedLayout(for: screen) == nil {
            // Presses add up; the timer covers a switch that never reports a new Space.
            queuedSteps = max(-Self.maxQueued, min(Self.maxQueued, queuedSteps + direction))
            queueTimer?.invalidate()
            let timer = Timer(timeInterval: settlingUntil - now + 0.05, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.runQueuedPress() }
            }
            queueTimer = timer
            RunLoop.main.add(timer, forMode: .common)
            return
        }
        switchSpaces(direction, on: screen)
    }

    private static let maxQueued = 16

    /// Presses add up while the screen moves; see SwitchQueue. Going
    /// forward, the extra Spaces are part of one continuous move.
    private func addPress(_ direction: Int, to landing: Landing) {
        let segment = (landing.path as? SegmentPath)?.segment ?? 0
        let spaces = (landing.path as? SegmentPath).map { Int($0.move.target.rounded()) } ?? segment + 1
        let queued = landing.returning ? pendingSteps : (spaces - segment - 1) * landing.direction
        let (turn, pending) = SwitchQueue.press(direction, heading: landing.direction, returning: landing.returning,
                                                pending: queued, layout: landing.layout)
        switch turn {
        case .back: turnLanding(back: true)
        case .onAgain: turnLanding(back: false)
        case .none:
            if landing.returning {
                if pending != queued {
                    pendingSteps = pending
                    carryBack()
                }
            } else if pending != queued {
                carryOn(toSpaces: segment + 1 + pending * landing.direction)
            }
        }
    }

    private func runQueuedPress() {
        guard queuedSteps != 0, CACurrentMediaTime() >= settlingUntil else { return }
        let steps = queuedSteps
        queuedSteps = 0
        queueTimer?.invalidate()
        queueTimer = nil
        guard landing == nil, let screen = NSScreen.underPointer else { return }
        switchSpaces(steps, on: screen)
    }

    /// Moves `steps` Spaces (signed) as one motion, stopping at the edges.
    private func switchSpaces(_ steps: Int, on screen: NSScreen) {
        guard steps != 0 else { return }
        let direction = steps > 0 ? 1 : -1
        switchSpace(direction, on: screen)
        for _ in 1..<abs(steps) {
            guard let landing else { return }
            addPress(direction, to: landing)
        }
    }

    /// The layout our last switch left `screen` in, while SkyLight may still lag.
    private func predictedLayout(for screen: NSScreen?) -> SpaceLayout? {
        guard let predicted, let screen, CACurrentMediaTime() < predicted.until,
              predicted.display == screen.displayUUID else { return nil }
        return predicted.layout
    }

    /// A click or shortcut: starts a swipe from nothing, modeled on the
    /// recorded one, and lands it on the curve, timed as the fastest flick.
    /// Does nothing at the first or last Space.
    private func switchSpace(_ direction: Int, on target: NSScreen? = nil) {
        guard hid != nil, templates != nil, let screen = target ?? NSScreen.underPointer else { return }
        guard let layout = predictedLayout(for: screen) ?? spaces?.read(display: screen.displayUUID) else {
            logger.notice("Mouse button: no supported layout")
            return
        }
        guard let next = layout.neighbor(direction) else {
            logger.notice("Mouse button: no Space in that direction")
            return
        }
        finish()
        let style = quickStyle()
        let curve = Curve(start: 0, distance: layout.step, speed: AdaptiveTiming.fastestSpeed, seconds: style.seconds,
                          appleStyle: style.appleStyle, custom: style.custom)
        guard startSyntheticSwipe(direction, layout: layout, screen: screen, path: curve) else { return }
        edits += 1
        logger.notice("Switching \(direction > 0 ? "right" : "left", privacy: .public) to Space \(next + 1, privacy: .public) of \(layout.count, privacy: .public), \(Int(curve.duration * 1000), privacy: .public) ms")
    }

    /// Posts the start of a swipe one Space in `direction` from `layout`,
    /// modeled on the recorded one, and lands it along `path`.
    @discardableResult
    private func startSyntheticSwipe(_ direction: Int, layout: SpaceLayout, screen: NSScreen,
                                     path: any ProgressPath, location: CGPoint? = nil) -> Bool {
        guard let hid, let templates else { return false }
        let sign = Double(direction)
        let goal = layout.step * 0.999
        guard let beganSource = hid.source(from: templates.began, direction: sign, flip: templates.flip),
              let source = hid.source(from: templates.changed, direction: sign, flip: templates.flip),
              let began = hid.frame(beganSource, magnitude: 0, verify: false),
              hid.frame(source, magnitude: goal, verify: true) != nil,
              let release = hid.syntheticRelease(templates.ended, direction: sign, flip: templates.flip,
                                                 progress: goal, speed: Self.releaseSpeed(layout)) else {
            logger.notice("Synthetic swipe: model rejected")
            return false
        }
        ignoreDockEventsUntil = max(ignoreDockEventsUntil, CACurrentMediaTime() + path.duration + 0.3)
        send(began, at: location)
        syntheticBeganAt = CACurrentMediaTime()
        startLanding(source: source, release: release, path: path, screen: screen, layout: layout, location: location)
        return true
    }

    /// The curve settings for clicks, shortcuts and turnarounds: the same
    /// choice as a trackpad swipe, timed as the fastest flick, unless
    /// shortcuts have their own curve (used exactly as set).
    private func quickStyle() -> (seconds: Double, appleStyle: Bool, custom: Bezier?) {
        if fromShortcut, settings.shortcutOwnCurve {
            let shape = settings.shortcutShape
            return (Double(settings.shortcutDurationMS) / 1000, shape == .apple, shape.bezier(settings.shortcutCurve))
        }
        let base = Double(targetVelocity < 0 && targetVelocity != Self.appleMode ? -targetVelocity : appleDuration) / 1000
        let seconds = matchSwipeSpeed ? AdaptiveTiming.duration(base: base, speed: AdaptiveTiming.fastestSpeed) : base
        var custom = targetVelocity == Self.appleMode ? shape.bezier(savedCurve) : nil
        if matchSwipeSpeed { custom = custom?.adapted(intensity: 1) }
        return (seconds, targetVelocity == Self.appleMode && shape == .apple, custom)
    }

    private static func releaseSpeed(_ layout: SpaceLayout) -> Double {
        min(32000, Double(layout.count) * 1500)
    }

    /// Turns the running landing around: `back` slides it to where it began
    /// and cancels the switch; otherwise a returning landing goes on again.
    @discardableResult
    private func turnLanding(back goingBack: Bool) -> Bool {
        guard let landing, let hid, let templates, goingBack != landing.returning else { return false }
        let now = CACurrentMediaTime()
        let current = landing.path.at(now - landing.start)
        let step = landing.layout.step
        let sign = Double(landing.direction)
        let style = quickStyle()
        let path: any ProgressPath
        let end: CGEvent?
        if goingBack {
            path = ReturnPath(from: current, speed: AdaptiveTiming.fastestSpeed,
                              seconds: remainingSeconds(style.seconds, remaining: current, step: step),
                              appleStyle: style.appleStyle, custom: style.custom)
            // Slid back before lifting, as the trackpad reports it.
            end = hid.syntheticRelease(templates.ended, direction: sign, flip: templates.flip,
                                       progress: 0.001, speed: 0, cancelled: true)
        } else {
            let curve = Curve(start: current, distance: step, speed: AdaptiveTiming.fastestSpeed,
                              seconds: remainingSeconds(style.seconds, remaining: step - current, step: step),
                              appleStyle: style.appleStyle, custom: style.custom)
            path = curve
            end = hid.syntheticRelease(templates.ended, direction: sign, flip: templates.flip,
                                       progress: curve.goal, speed: Self.releaseSpeed(landing.layout))
        }
        guard let end else {
            logger.notice("Turnaround: release model rejected")
            return false
        }
        ignoreDockEventsUntil = max(ignoreDockEventsUntil, now + path.duration + 0.3)
        startLanding(source: landing.source, release: end, path: path, screen: landing.screen,
                     layout: landing.layout, returning: goingBack, location: landing.location, behind: landing.behind)
        logger.notice("Turnaround: \(goingBack ? "back" : "on again", privacy: .public) from progress \(current, privacy: .public), \(Int(path.duration * 1000), privacy: .public) ms")
        return true
    }

    /// More or fewer Spaces to go: re-plans the move as one motion from
    /// where the screen is now, keeping its speed, to stop `spaces` Spaces
    /// from where this move began.
    private func carryOn(toSpaces spaces: Int) {
        guard let landing, !landing.returning else { return }
        let elapsed = CACurrentMediaTime() - landing.start
        let step = landing.layout.step
        let current = landing.path as? SegmentPath
        let segment = current?.segment ?? 0
        let position = Double(segment) + landing.path.at(elapsed) / step
        let velocity = current.map { $0.move.velocity($0.offset + elapsed) }
            ?? (landing.path.at(elapsed + 0.004) - landing.path.at(elapsed)) / 0.004 / step
        let style = quickStyle()
        let move = MomentumPath(start: position, velocity: velocity, target: Double(spaces), seconds: style.seconds,
                                appleStyle: style.appleStyle, custom: style.custom)
        let path = SegmentPath(move: move, offset: 0, segment: segment, step: step)
        ignoreDockEventsUntil = max(ignoreDockEventsUntil, CACurrentMediaTime() + path.duration + 0.3)
        startLanding(source: landing.source, release: landing.end,
                     path: path,
                     screen: landing.screen, layout: landing.layout, location: landing.location, behind: landing.behind)
        logger.notice("Momentum: \(spaces - segment, privacy: .public) Space(s) to go from \(position, privacy: .public) at \(velocity, privacy: .public)/s, \(Int(move.duration * 1000), privacy: .public) ms")
    }

    /// A switch sliding back, with Spaces queued past where it began: the
    /// same swipe carries on through its start into the other direction, as
    /// a finger reversing on the trackpad does, keeping its speed. No cancel
    /// and no new swipe, which the Dock would show from the wrong Space.
    private func carryBack() {
        guard let landing, landing.returning, pendingSteps != 0, let hid, let templates else { return }
        let elapsed = CACurrentMediaTime() - landing.start
        let step = landing.layout.step
        let current = landing.path.at(elapsed)
        let velocity = (current - landing.path.at(elapsed + 0.004)) / 0.004 / step
        let sign = Double(-landing.direction)
        let steps = abs(pendingSteps)
        // A terminal reversal is already at its destination. Extra speed can cause edge bounce.
        let speed = steps == 1 ? 0 : Self.releaseSpeed(landing.layout)
        guard let source = hid.source(from: templates.changed, direction: sign, flip: templates.flip),
              let release = hid.syntheticRelease(templates.ended, direction: sign, flip: templates.flip,
                                                 progress: step * 0.999, speed: speed) else {
            logger.notice("Momentum back: release model rejected")
            return
        }
        let style = quickStyle()
        let move = MomentumPath(start: -current / step, velocity: velocity, target: Double(steps),
                                seconds: style.seconds, appleStyle: style.appleStyle, custom: style.custom)
        let path = SegmentPath(move: move, offset: 0, segment: 0, step: step)
        ignoreDockEventsUntil = max(ignoreDockEventsUntil, CACurrentMediaTime() + move.duration + 0.3)
        pendingSteps = 0
        startLanding(source: source, release: release, path: path, screen: landing.screen,
                     layout: landing.layout, location: landing.location, behind: landing.source)
        logger.notice("Momentum back: \(steps, privacy: .public) Space(s) past the start from \(current / step, privacy: .public) at \(velocity, privacy: .public)/s, \(Int(move.duration * 1000), privacy: .public) ms")
    }

    /// The landing reached its end: post it, then hand the move on to the
    /// next Space's swipe at full speed, or run a press queued while it
    /// slid back.
    private func complete() {
        guard let landing else { return }
        let steps = pendingSteps
        finish()
        if !landing.returning, let segment = landing.path as? SegmentPath,
           Double(segment.segment + 1) < segment.move.target - 0.5 {
            let layout = SpaceLayout(count: landing.layout.count, index: landing.layout.index + landing.direction)
            let moveStart = landing.start - segment.offset
            let next = SegmentPath(move: segment.move, offset: CACurrentMediaTime() - moveStart,
                                   segment: segment.segment + 1, step: segment.step)
            startSyntheticSwipe(landing.direction, layout: layout, screen: landing.screen, path: next,
                                location: landing.location)
            return
        }
        switchSpaces(steps, on: landing.screen)
        if self.landing == nil { checkSettled(on: landing.screen) }
    }

    /// Once the Dock is done, compares the Space it settled on with ours,
    /// and trusts SkyLight again if they differ.
    private func checkSettled(on screen: NSScreen) {
        guard let prediction = predicted, let expected = predictedLayout(for: screen)?.index,
              let display = screen.displayUUID else { return }
        let timer = Timer(timeInterval: 0.9, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.landing == nil, self.predicted?.until == prediction.until,
                      let actual = self.spaces?.read(display: display) else { return }
                self.logger.notice("Settled on Space \(actual.index + 1, privacy: .public) of \(actual.count, privacy: .public), expected \(expected + 1, privacy: .public)")
                if actual.index != expected { self.predicted = nil }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let landing, link === displayLink else { return }
        let elapsed = CACurrentMediaTime() - landing.start
        let value = landing.path.at(elapsed)
        let source = value < 0 ? landing.behind ?? landing.source : landing.source
        guard let frame = hid?.frame(source, magnitude: landing.behind == nil ? max(0, value) : abs(value)) else {
            finish()
            return
        }
        send(frame, at: landing.location)
        if settings.showSpaceIndicator {
            indicator.update(on: landing.screen, layout: landing.layout, progress: Double(landing.direction) * value)
        }
        if landing.lastDragProgress != nil { self.landing?.lastDragProgress = value }
        if elapsed >= landing.path.duration { complete() }
    }

    /// Posts `event` now at `location`, the pointer by default. Events made
    /// from the recorded swipe still carry the pointer position from then.
    private func send(_ event: CGEvent, at location: CGPoint? = nil) {
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        event.location = location ?? Self.pointer()
        event.post(tap: .cgSessionEventTap)
    }

    private static func pointer() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    private func stopAnimation() {
        watchdog?.invalidate()
        watchdog = nil
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Ends the landing now by posting its release (or cancel). Anything
    /// queued after it is dropped; `complete()` keeps it.
    private func finish(proxy: CGEventTapProxy? = nil) {
        guard let landing else { return }
        self.landing = nil
        pendingSteps = 0
        stopAnimation()
        predicted = SpacePrediction(display: landing.screen.displayUUID, from: landing.layout,
                                    direction: landing.direction, returning: landing.returning,
                                    until: CACurrentMediaTime() + Self.predictionLifetime)
        var end = landing.end
        // The saved release still describes finger lift. Keep the next swipe
        // continuous with what the Dock actually saw, even on a delayed tick.
        if let progress = landing.lastDragProgress, let hid,
           let speed = hid.velocity(in: end) {
            let adjusted = handoffSpeed(speed, progress: progress, step: landing.layout.step)
            let position = (raw: copysign(progress, landing.source.raw),
                            logical: copysign(progress, landing.source.logical))
            if let revised = hid.editingRelease(end, to: adjusted, progress: position) {
                revised.setIntegerValueField(.eventSourceUserData, value: HIDAccess.tag)
                end = revised
                logger.notice("Drag release at \(progress / landing.layout.step, privacy: .public), speed \(adjusted, privacy: .public)")
            } else {
                logger.notice("Drag release verification failed; using measured lift speed")
            }
        }
        if let proxy {
            end.timestamp = DispatchTime.now().uptimeNanoseconds
            end.location = landing.location
            end.tapPostEvent(proxy)
        } else {
            send(end, at: landing.location)
        }
        if settings.showSpaceIndicator, let predicted {
            indicator.update(on: landing.screen, layout: predicted.layout)
        }
    }

    // MARK: App lifecycle and menu

    func applicationWillTerminate(_ notification: Notification) { finish() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.title = AppInfo.menuTitle
        item.menu = menu
        menu.delegate = self
        menu.autoenablesItems = false
        statusLine.isEnabled = false
        menu.addItem(statusLine)
        menu.addItem(.separator())
        enabledItem.target = self
        enabledItem.action = #selector(toggleEnabled)
        menu.addItem(enabledItem)
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(showSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())
        add("Quit Space Glide", action: #selector(quit))

        if let hid { templates = GestureTemplates.load(hid: hid) }
        status.hasSwipeModel = templates != nil
        settings.onIndicatorChange = { [weak self] in self?.resetIndicator() }
        NotificationCenter.default.addObserver(self, selector: #selector(resetIndicator),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        resetIndicator()
        settings.onBehaviorChange = { [weak self] in
            guard let self else { return }
            finish()
            refreshConnection()
        }
        settings.onShortcutsChange = { [weak self] in self?.restartTap() }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        refreshConnection()
        if CommandLine.arguments.contains("--settings") { showSettings() }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshConnection() }
        }
    }

    // Reopening the app from Finder or Spotlight shows Settings.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showSettings()
        return false
    }

    @objc func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private func add(_ title: String, action: Selector) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshConnection()
        enabledItem.state = settings.enabled ? .on : .off
    }

    /// Writes only changes: each write redraws an open Settings window.
    private func publishStatus() {
        let connected = tap != nil && settings.enabled
        if status.connected != connected { status.connected = connected }
        if status.hasSwipeModel != (templates != nil) { status.hasSwipeModel = templates != nil }
    }

    @objc func requestPermission() {
        guard tap == nil else { return }
        if !CGPreflightPostEventAccess() {
            _ = CGRequestPostEventAccess()
        }
        refreshConnection()
        if tap == nil, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func quit() { NSApp.terminate(nil) }

    // MARK: Event tap

    /// Diagnostics: `defaults write local.spaceglide.editor recordEvents -bool true`,
    /// relaunch, then `make logs` shows every Dock gesture event.
    private static let recordEvents = UserDefaults.standard.bool(forKey: "recordEvents")

    private func record(_ event: CGEvent) {
        let raw = hid?.progressOf(event)
        let velocity = hid?.velocity(in: event)
        logger.notice("""
            Event phase \(event.getIntegerValueField(DockSwipe.phase), privacy: .public) \
            hid \(event.getIntegerValueField(DockSwipe.hidType), privacy: .public) \
            axis \(event.getIntegerValueField(DockSwipe.axis), privacy: .public) \
            progress \(event.getDoubleValueField(DockSwipe.progress), privacy: .public) \
            raw \(raw.map { String($0) } ?? "nil", privacy: .public) \
            velocity \(velocity.map { String($0) } ?? "nil", privacy: .public) \
            legacyVelocity \(event.getDoubleValueField(DockSwipe.velocityX), privacy: .public) \
            pid \(event.getIntegerValueField(.eventSourceUnixProcessID), privacy: .public) \
            tagged \(event.getIntegerValueField(.eventSourceUserData) == HIDAccess.tag, privacy: .public) \
            tracking \(self.trackingPhysicalSwipe, privacy: .public)
            """)
        // Full bytes of releases, to compare finished and cancelled swipes.
        let phase = event.getIntegerValueField(DockSwipe.phase)
        if phase == DockSwipe.ended || phase == DockSwipe.cancelled, let data = event.data as Data? {
            logger.notice("Event bytes phase \(phase, privacy: .public): \(data.map { String(format: "%02x", $0) }.joined(), privacy: .public)")
        }
    }

    private func setStatus(_ message: String) {
        publishStatus()
        guard status.connection != message else { return }
        status.connection = message
        statusLine.title = message
        item.button?.title = tap == nil ? AppInfo.menuTitle + " !" : AppInfo.menuTitle
        logger.notice("Connection: \(message, privacy: .public)")
    }

    private func refreshConnection() {
        guard hid != nil else {
            setStatus("Gesture API unavailable")
            return
        }
        if let tap, !CFMachPortIsValid(tap) || !CGEvent.tapIsEnabled(tap: tap) {
            if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
            CFMachPortInvalidate(tap)
            self.tap = nil
            source = nil
            pending = nil
        }
        if tap == nil {
            guard CGPreflightPostEventAccess() || AXIsProcessTrusted() else {
                setStatus("Allow Space Glide in Privacy & Security → Accessibility")
                return
            }
            connect()
        }
        guard let tap, CGEvent.tapIsEnabled(tap: tap) else {
            setStatus("Access detected · Couldn’t attach swipe listener")
            return
        }
        setStatus(settings.enabled ? "Listening for Space swipes" : "Paused · measuring normal swipes")
    }

    private func connect() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << DockSwipe.eventType
                // Keys only while a shortcut is set, so typing never passes through otherwise.
                | ([CGEventType.rightMouseDown, .rightMouseUp, .rightMouseDragged,
                    .otherMouseDown, .otherMouseUp, .otherMouseDragged]
                   + (settings.hasShortcuts ? [.keyDown, .keyUp] : []))
                    .reduce(CGEventMask(0)) { $0 | CGEventMask(1) << $1.rawValue },
            callback: { proxy, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let appAddress = UInt(bitPattern: context)
                let eventAddress = UInt(bitPattern: Unmanaged.passUnretained(event).toOpaque())
                // The callback is installed on the main run loop and the event stays
                // alive until this synchronous callback returns.
                let proxyAddress = UInt(bitPattern: proxy)
                let result = MainActor.assumeIsolated {
                    let app = Unmanaged<AppDelegate>.fromOpaque(UnsafeRawPointer(bitPattern: appAddress)!)
                        .takeUnretainedValue()
                    let input = Unmanaged<CGEvent>.fromOpaque(UnsafeRawPointer(bitPattern: eventAddress)!)
                        .takeUnretainedValue()
                    guard let output = app.handle(type, event: input, proxy: CGEventTapProxy(bitPattern: proxyAddress)!) else { return UInt(0) }
                    return UInt(bitPattern: output.toOpaque())
                }
                guard let pointer = UnsafeRawPointer(bitPattern: result) else { return nil }
                return Unmanaged<CGEvent>.fromOpaque(pointer)
            },
            userInfo: context
        ), let runLoopSource = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            return
        }
        tap = port
        source = runLoopSource
        CFRunLoopAddSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func handle(_ type: CGEventType, event: CGEvent, proxy: CGEventTapProxy) -> Unmanaged<CGEvent>? {
        let original = Unmanaged.passUnretained(event)
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            finish()
            trackingPhysicalSwipe = false
            fingerSample = nil
            pending = nil
            mouseSwipe = nil
            drag = nil
            queuedSteps = 0
            heldShortcutKeys = []
            if type == .tapDisabledByTimeout, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return original
        }
        if type == .keyDown || type == .keyUp { return handleKey(type, event: event) }
        if Self.downTypes.contains(type) || Self.upTypes.contains(type) || Self.dragTypes.contains(type) {
            return handleMouse(type, event: event, proxy: proxy)
        }
        if Self.recordEvents, type.rawValue == DockSwipe.eventType { record(event) }
        guard type.rawValue == DockSwipe.eventType,
              event.getIntegerValueField(.eventSourceUserData) != HIDAccess.tag else { return original }
        // Our own synthetic swipe passing back through the tap. A start long
        // after ours is a real finger on the trackpad: it takes over.
        let now = CACurrentMediaTime()
        if now < ignoreDockEventsUntil, mouseSwipe == nil,
           event.getIntegerValueField(DockSwipe.phase) == DockSwipe.began, now - syntheticBeganAt > 0.15 {
            ignoreDockEventsUntil = 0
            queuedSteps = 0
        }
        if now < ignoreDockEventsUntil || mouseSwipe != nil { return original }
        switch trackSwipe(event, proxy: proxy) {
        case .pass: return original
        case .swallow: return nil
        case .replace(let revised): return Unmanaged.passRetained(revised)
        }
    }

    private enum SwipeResult { case pass, swallow, replace(CGEvent) }

    /// Follows one horizontal swipe, from the trackpad or from a mouse drag
    /// (`synthetic`), and decides what happens to each event. A release may
    /// be held back (`swallow`) while the landing animation finishes it.
    private func trackSwipe(_ event: CGEvent, proxy: CGEventTapProxy?, synthetic: Bool = false) -> SwipeResult {
        let phase = event.getIntegerValueField(DockSwipe.phase)
        if phase == DockSwipe.began {
            // finish posts the previous release before this begin and records its destination.
            let interrupted = landing != nil
            let horizontal = DockSwipe.isHorizontal(event)
            finish(proxy: proxy)
            trackingPhysicalSwipe = horizontal
            gestureBeganAt = event.timestamp
            fingerSample = nil
            gestureTarget = nil
            indicatedProgress = nil
            needsNativeRelease = false
            if trackingPhysicalSwipe && (targetVelocity < 0 || settings.showSpaceIndicator) {
                let now = CACurrentMediaTime()
                if interrupted || now < settlingUntil {
                    if let screen = NSScreen.underPointer,
                       let layout = predicted?.continuation(on: screen.displayUUID, now: now) {
                        gestureTarget = (layout, screen)
                    } else {
                        needsNativeRelease = true
                    }
                } else if !synthetic {
                    // Read off the tap callback, and never overwrite a newer swipe.
                    let began = gestureBeganAt
                    Task { @MainActor [weak self] in
                        guard let self, self.trackingPhysicalSwipe, self.gestureBeganAt == began,
                              self.gestureTarget == nil else { return }
                        self.gestureTarget = self.readTarget()
                    }
                }
            }
            // The new gesture may move again. Only its own finish can predict that result.
            predicted = nil
        }
        // Posted progress and release frames have no begin. Some versions of
        // Quartz strip eventSourceUserData on these private events.
        guard trackingPhysicalSwipe else { return .pass }
        guard DockSwipe.isHorizontal(event) else { return .pass }
        if !synthetic { recordTemplate(event, phase: phase) }
        if settings.showSpaceIndicator, phase == DockSwipe.changed, let (layout, screen) = gestureTarget {
            let progress = event.getDoubleValueField(DockSwipe.progress)
            // Ignore outward rubber-banding, but follow an existing peek back to zero.
            if indicatedProgress != nil || abs(layout.position(at: progress) - Double(layout.index)) > 0.005 {
                indicatedProgress = progress
                indicator.update(on: screen, layout: layout, progress: progress)
            }
        }
        defer {
            // A native finish has no display-link frames. Snap to the nearest
            // dot until the Space notification supplies the actual destination.
            if phase == DockSwipe.ended || phase == DockSwipe.cancelled,
               let progress = indicatedProgress, landing == nil, let (layout, screen) = gestureTarget {
                let index = phase == DockSwipe.cancelled ? layout.index : Int(layout.position(at: progress).rounded())
                indicator.update(on: screen, layout: SpaceLayout(count: layout.count, index: index))
            }
        }
        if phase == DockSwipe.ended || phase == DockSwipe.cancelled {
            trackingPhysicalSwipe = false
            settlingUntil = CACurrentMediaTime() + Self.nativeSettleTime
        }
        pending = nil
        activationStart = nil
        let sample = fingerSample
        fingerSample = nil
        if phase == DockSwipe.changed && targetVelocity < 0 { fingerSample = event.copy() }
        guard phase == DockSwipe.ended else { return .pass }
        releases += 1
        let start = ContinuousClock.now
        activationStart = start
        status.activationTime = nil
        guard targetVelocity != 0, let hid else {
            pending = (start, false)
            return .pass
        }
        guard let speed = hid.velocity(in: event) else {
            return .pass
        }
        guard speed.isFinite, abs(speed) >= 0.35 else { return .pass }
        if targetVelocity < 0 {
            if needsNativeRelease {
                pending = (start, false)
                logger.notice("Kept native release: no reliable destination while settling")
                return .pass
            }
            if let sample, event.timestamp >= sample.timestamp, event.timestamp - sample.timestamp < 120_000_000,
               beginLanding(end: event, sample: sample, speed: speed, ms: targetVelocity == Self.appleMode ? appleDuration : -targetVelocity) {
                edits += 1
                pending = (start, true)
                let landingMS = Int((landing?.path.duration ?? 0) * 1000)
                logger.notice("Continuing native swipe, mode \(self.targetVelocity, privacy: .public), duration \(landingMS, privacy: .public) ms, match speed \(self.matchSwipeSpeed, privacy: .public), curve \(self.shape.title, privacy: .public)")
                return .swallow
            }
            pending = (start, false)
            logger.notice("Kept native release")
            return .pass
        }
        guard let adjusted = adjustedVelocity(speed, target: Double(targetVelocity)) else { return .pass }
        logger.notice("Release speed \(adjusted, privacy: .public)")
        guard let revised = hid.editingRelease(event, to: adjusted) else {
            logger.notice("Release edit failed serialization check")
            return .pass
        }
        edits += 1
        pending = (start, true)
        return .replace(revised)
    }
}
