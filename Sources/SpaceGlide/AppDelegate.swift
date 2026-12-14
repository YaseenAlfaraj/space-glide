import AppKit
import QuartzCore
import ApplicationServices
import OSLog
import GlideCore

// A released swipe that Space Glide is animating to its neighbor.
struct Landing {
    let source: HIDAccess.FrameSource
    let end: CGEvent
    let start: CFTimeInterval
    let curve: Curve
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let hid = HIDAccess()
    private let spaces = SpaceReader()
    // Read when a swipe begins. The active Space cannot change until release,
    // so this matches a read at release without the WindowServer round trip.
    private var gestureTarget: (layout: SpaceLayout, screen: NSScreen)?
    // SkyLight reports the old Space until the Dock finishes switching, so
    // the layout (and with it the first/last Space check) is stale until then.
    // Swipes that begin before this time are left to the Dock, which knows.
    private var settlingUntil: CFTimeInterval = 0
    private var gestureBeganWhileSettling = false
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
    private let status = NSMenuItem()
    private let counts = NSMenuItem()
    private let lastVelocity = NSMenuItem()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private let logger = Logger(subsystem: AppInfo.logSubsystem, category: "Timing")
    private let timing = NSMenuItem()
    private var pending: (start: ContinuousClock.Instant, boosted: Bool)?
    private var normalTime: Int?
    private var boostedTime: Int?
    private var retryTimer: Timer?
    private var connection = "Starting"
    private var panel: CurvePanel?
    private var menuSlider: NSSlider?
    private var shape = Shape(rawValue: UserDefaults.standard.integer(forKey:"shape")) ?? .apple
    private var savedCurve = Bezier(UserDefaults.standard.array(forKey:"points") as? [Double] ?? [])

    // MARK: Settings

    private static func previousDuration() -> Int {
        let d = UserDefaults.standard
        let old = d.persistentDomain(forName:"local.spaceglide.tunable")
        return min(900,max(180,d.object(forKey:"durationMS") as? Int ?? old?["durationMS"] as? Int ?? 420))
    }

    @objc private func showEditor() {
        if panel == nil {
            let editor = CurvePanel()
            editor.apply = { [weak self] mode, curve, ms in
                guard let self else { return }
                self.shape = mode
                self.savedCurve = curve
                self.appleDuration = ms
                self.menuSlider?.integerValue = ms
                self.durationLabel.stringValue = "\(ms) ms"
                let defaults = UserDefaults.standard
                defaults.set(mode.rawValue,forKey:"shape")
                defaults.set(curve.values,forKey:"points")
                defaults.set(ms,forKey:"durationMS")
                if let entry = self.menu.item(withTag:Self.appleMode) {
                    entry.title = mode.title
                    if self.targetVelocity != Self.appleMode { self.changeSpeed(entry) }
                }
            }
            panel = editor
        }
        panel?.sync(shape,savedCurve,appleDuration)
        NSApp.activate(ignoringOtherApps:true)
        panel?.makeKeyAndOrderFront(nil)
    }

    private var appleDuration = AppDelegate.previousDuration()
    private let durationLabel = NSTextField(labelWithString: "")

    private func addDurationControl() {
        let row = NSMenuItem()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 36))
        let slider = NSSlider(value: Double(appleDuration), minValue: 180, maxValue: 900,
                              target: self, action: #selector(durationChanged(_:)))
        slider.frame = NSRect(x: 20, y: 7, width: 204, height: 22)
        slider.autoresizingMask = [.width]
        menuSlider = slider
        slider.setAccessibilityLabel("Curve duration in milliseconds")
        slider.isContinuous = true
        durationLabel.frame = NSRect(x: 228, y: 9, width: 56, height: 18)
        durationLabel.autoresizingMask = [.minXMargin]
        durationLabel.alignment = .right
        durationLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        durationLabel.stringValue = "\(appleDuration) ms"
        container.addSubview(slider)
        container.addSubview(durationLabel)
        row.view = container
        menu.addItem(row)
    }

    @objc private func durationChanged(_ slider: NSSlider) {
        appleDuration = Int((slider.doubleValue / 10).rounded()) * 10
        durationLabel.stringValue = "\(appleDuration) ms"
        UserDefaults.standard.set(appleDuration, forKey: "durationMS")
        panel?.sync(shape,savedCurve,appleDuration)
        if targetVelocity != Self.appleMode, let entry = menu.item(withTag: Self.appleMode) {
            changeSpeed(entry)
            menuWillOpen(menu)
        }
    }

    // Menu tags double as modes: appleMode uses the curve editor, other
    // negative tags are fixed-duration finishes in ms, 0 only measures, and
    // positive tags rewrite the release velocity.
    private static let appleMode = -1220
    private static let smoothFinish = -280
    private var targetVelocity = UserDefaults.standard.object(forKey: "mode") as? Int ?? AppDelegate.appleMode
    private var releases = 0
    private var edits = 0
    private var missingVelocity = 0
    private var rejectedEdits = 0
    private var previousVelocity: (original: Double, revised: Double)?

    private var trackingPhysicalSwipe = false
    private var fingerSample: CGEvent?
    private var landing: Landing?
    private var displayLink: CADisplayLink?
    private var watchdog: Timer?
    private var activationStart: ContinuousClock.Instant?
    private var activeTime: Int?
    private let activeLine = NSMenuItem()

    // MARK: Measurements

    @objc private func activated() {
        guard let start = activationStart else { return }
        activationStart = nil
        let t = start.duration(to: .now).components
        let ms = Int(t.seconds * 1000 + t.attoseconds / 1_000_000_000_000_000)
        guard (0...1500).contains(ms) else { return }
        activeTime = ms
        logger.notice("App activation after release: \(ms, privacy: .public) ms")
    }

    @objc private func spaceChanged() {
        // The switch is done, so the next layout read is current.
        settlingUntil = 0
        guard let pending else { return }
        self.pending = nil
        let elapsed = pending.start.duration(to: .now)
        guard elapsed > .zero, elapsed < .seconds(2) else { return }
        let parts = elapsed.components
        let milliseconds = Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
        if pending.boosted { boostedTime = milliseconds } else { normalTime = milliseconds }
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
        let releaseSpeed = Double(layout.count) * (targetVelocity == Self.smoothFinish ? 8 : 1500)
        let curve = Curve(start: raw, distance: layout.step, speed: speed, seconds: Double(ms) / 1000, appleStyle: targetVelocity == Self.appleMode && shape == .apple,
                          custom: targetVelocity == Self.appleMode ? shape.bezier(savedCurve) : nil)
        // Test a complete frame before deferring the physical release.
        guard hid.frame(source, magnitude: curve.goal, verify: true) != nil,
              let release = hid.editingRelease(end, to: copysign(min(32000, releaseSpeed), speed)) else { return false }
        release.setIntegerValueField(.eventSourceUserData, value: HIDAccess.tag)
        landing = Landing(source: source, end: release, start: CACurrentMediaTime(), curve: curve)
        settlingUntil = CACurrentMediaTime() + curve.duration + Self.landingSettleMargin
        let link = screen.displayLink(target: self, selector: #selector(tick(_:)))
        let rate = Float(max(30, min(120, screen.maximumFramesPerSecond)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, rate), maximum: rate, preferred: rate)
        displayLink = link
        link.add(to: .main, forMode: .common)
        let timer = Timer(timeInterval: curve.duration + 0.06, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish() }
        }
        watchdog = timer
        RunLoop.main.add(timer, forMode: .common)
        previousVelocity = (speed, copysign(min(32000, releaseSpeed), speed))
        return true
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let landing, link === displayLink else { return }
        let elapsed = CACurrentMediaTime() - landing.start
        guard let frame = hid?.frame(landing.source, magnitude: landing.curve.at(elapsed)) else {
            finish()
            return
        }
        send(frame)
        if elapsed >= landing.curve.duration { finish() }
    }

    private func send(_ event: CGEvent) {
        event.timestamp = DispatchTime.now().uptimeNanoseconds
        event.post(tap: .cgSessionEventTap)
    }

    private func finish(proxy: CGEventTapProxy? = nil) {
        guard let landing else { return }
        self.landing = nil
        watchdog?.invalidate()
        watchdog = nil
        displayLink?.invalidate()
        displayLink = nil
        if let proxy {
            landing.end.timestamp = DispatchTime.now().uptimeNanoseconds
            landing.end.tapPostEvent(proxy)
        } else {
            send(landing.end)
        }
    }

    // MARK: App lifecycle and menu

    func applicationWillTerminate(_ notification: Notification) { finish() }

    func applicationDidFinishLaunching(_ notification: Notification) {
        item.button?.title = AppInfo.menuTitle
        item.menu = menu
        menu.delegate = self
        menu.autoenablesItems = false
        add("Edit Swipe Curve…", action: #selector(showEditor))
        add(shape.title, action: #selector(changeSpeed(_:)), tag: Self.appleMode)
        addDurationControl()
        menu.addItem(.separator())
        for label in [status, counts, lastVelocity, timing, activeLine] {
            label.isEnabled = false
            menu.addItem(label)
        }
        menu.addItem(.separator())
        add("Pause boost", action: #selector(changeSpeed(_:)), tag: 0)
        add("Smooth finish", action: #selector(changeSpeed(_:)), tag: Self.smoothFinish)
        add("Quick finish", action: #selector(changeSpeed(_:)), tag: -220)
        add("Short finish", action: #selector(changeSpeed(_:)), tag: -145)
        menu.addItem(.separator())
        for value in [60, 80, 100, 120, 150, 200, 300, 500, 1000] {
            add("Release speed " + String(value), action: #selector(changeSpeed(_:)), tag: value)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        menu.addItem(.separator())
        add("Set Up Device Control…", action: #selector(requestPermission))
        add("Show This Build in Finder", action: #selector(reveal))
        add("Quit Space Glide", action: #selector(quit))
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(spaceChanged),
            name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        refreshConnection()
        if CommandLine.arguments.contains("--editor") { showEditor() }
        retryTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshConnection() }
        }
    }

    @objc private func reveal() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }

    private func add(_ title: String, action: Selector, tag: Int = -1) {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        entry.tag = tag
        menu.addItem(entry)
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshConnection()
        let normal = normalTime.map { "\($0) ms" } ?? "—"
        let fast = boostedTime.map { "\($0) ms" } ?? "—"
        activeLine.title = "App activation · " + (activeTime.map { "\($0) ms" } ?? "—")
        timing.title = "Last Space change · Normal \(normal) · Boosted \(fast)"
        counts.title = "\(releases) releases · \(edits) verified · \(missingVelocity) missing · \(rejectedEdits) rejected"
        if let velocity = previousVelocity {
            lastVelocity.title = String(format: "Last verified velocity %.2f → %.2f", velocity.original, velocity.revised)
        } else {
            lastVelocity.title = "No release velocity verified yet"
        }
        for entry in menu.items where entry.action == #selector(changeSpeed(_:)) {
            entry.state = entry.tag == targetVelocity ? .on : .off
        }
    }

    @objc private func changeSpeed(_ sender: NSMenuItem) {
        finish()
        targetVelocity = sender.tag
        UserDefaults.standard.set(sender.tag, forKey: "mode")
        refreshConnection()
    }

    @objc private func requestPermission() {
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

    private func setStatus(_ message: String) {
        guard connection != message else { return }
        connection = message
        status.title = message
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
        setStatus(targetVelocity == 0 ? "Measuring normal swipes" : "Listening for Space swipes")
    }

    private func connect() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(1) << DockSwipe.eventType,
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
            if type == .tapDisabledByTimeout, let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return original
        }
        guard type.rawValue == DockSwipe.eventType,
              event.getIntegerValueField(.eventSourceUserData) != HIDAccess.tag else { return original }
        let phase = event.getIntegerValueField(DockSwipe.phase)
        if phase == DockSwipe.began {
            finish(proxy: proxy)
            trackingPhysicalSwipe = DockSwipe.isHorizontal(event)
            fingerSample = nil
            gestureTarget = nil
            gestureBeganWhileSettling = CACurrentMediaTime() < settlingUntil
            // Read after this callback returns, while the finger is still moving.
            if trackingPhysicalSwipe && targetVelocity < 0 && !gestureBeganWhileSettling {
                Task { @MainActor [weak self] in
                    guard let self, self.trackingPhysicalSwipe else { return }
                    self.gestureTarget = self.readTarget()
                }
            }
        }
        // Posted progress and release frames have no begin. Some versions of
        // Quartz strip eventSourceUserData on these private events.
        guard trackingPhysicalSwipe else { return original }
        guard DockSwipe.isHorizontal(event) else { return original }
        if phase == DockSwipe.ended || phase == DockSwipe.cancelled {
            trackingPhysicalSwipe = false
            settlingUntil = CACurrentMediaTime() + Self.nativeSettleTime
        }
        pending = nil
        activationStart = nil
        let sample = fingerSample
        fingerSample = nil
        if phase == DockSwipe.changed && targetVelocity < 0 { fingerSample = event.copy() }
        guard phase == DockSwipe.ended else { return original }
        releases += 1
        let start = ContinuousClock.now
        activationStart = start
        activeTime = nil
        guard targetVelocity != 0, let hid else {
            pending = (start, false)
            return original
        }
        guard let speed = hid.velocity(in: event) else {
            missingVelocity += 1
            return original
        }
        guard speed.isFinite, abs(speed) >= 0.35 else { return original }
        if targetVelocity < 0 {
            if gestureBeganWhileSettling {
                pending = (start, false)
                logger.notice("Kept native release: swipe began while the screen was still moving")
                return original
            }
            if let sample, event.timestamp >= sample.timestamp, event.timestamp - sample.timestamp < 120_000_000,
               beginLanding(end: event, sample: sample, speed: speed, ms: targetVelocity == Self.appleMode ? appleDuration : -targetVelocity) {
                edits += 1
                pending = (start, true)
                logger.notice("Continuing native swipe, mode \(self.targetVelocity, privacy: .public), duration \(self.appleDuration, privacy: .public), curve \(self.shape.title, privacy: .public)")
                return nil
            }
            pending = (start, false)
            logger.notice("Kept native release")
            return original
        }
        guard let adjusted = adjustedVelocity(speed, target: Double(targetVelocity)) else { return original }
        logger.notice("Release speed \(adjusted, privacy: .public)")
        guard let revised = hid.editingRelease(event, to: adjusted) else {
            rejectedEdits += 1
            logger.notice("Release edit failed serialization check")
            return original
        }
        edits += 1
        previousVelocity = (speed, adjusted)
        pending = (start, true)
        return Unmanaged.passRetained(revised)
    }
}
