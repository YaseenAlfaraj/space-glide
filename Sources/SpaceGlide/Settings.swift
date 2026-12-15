import Foundation
import Observation
import GlideCore

/// Every user setting, saved to UserDefaults as it changes. The app and the
/// Settings window share one instance. Keys match earlier versions, so
/// existing preferences carry over.
@MainActor @Observable
final class GlideSettings {
    // `mode` encodes the finish: appleMode follows the curve, other negative
    // values are fixed finishes in ms, positive values rewrite the release
    // velocity. 0 (measure only) is now expressed by `enabled == false`.
    static let appleMode = -1220
    static let smoothFinish = -280
    static let quickFinish = -220
    static let shortFinish = -145
    static let releaseSpeeds = [60, 80, 100, 120, 150, 200, 300, 500, 1000]

    @ObservationIgnored private let defaults = UserDefaults.standard
    /// Called when anything that affects a running animation changes.
    @ObservationIgnored var onBehaviorChange: (() -> Void)?
    /// Called when shortcuts are set or cleared: the event tap listens to
    /// the keyboard only while one exists.
    @ObservationIgnored var onShortcutsChange: (() -> Void)?

    @ObservationIgnored var onIndicatorChange: (() -> Void)?
    var showSpaceIndicator: Bool {
        didSet {
            defaults.set(showSpaceIndicator, forKey: "showSpaceIndicator")
            onIndicatorChange?()
        }
    }
    var enabled: Bool { didSet { defaults.set(enabled, forKey: "enabled"); onBehaviorChange?() } }
    var mode: Int { didSet { defaults.set(mode, forKey: "mode"); onBehaviorChange?() } }
    var durationMS: Int { didSet { defaults.set(durationMS, forKey: "durationMS") } }
    var shape: CurveShape { didSet { defaults.set(shape.rawValue, forKey: "shape") } }
    var curve: Bezier { didSet { defaults.set(curve.values, forKey: "points") } }
    var matchSwipeSpeed: Bool { didSet { defaults.set(matchSwipeSpeed, forKey: "matchSwipeSpeed") } }
    /// Slower swipes start their landing as if released at this speed (Dock units, 0 is off).
    var minimumSpeed: Double { didSet { defaults.set(minimumSpeed, forKey: "minimumSpeed") } }
    var mouseMode: MouseMode { didSet { defaults.set(mouseMode.rawValue, forKey: "mouseMode") } }
    var dragButton: Int { didSet { defaults.set(dragButton, forKey: "dragButton") } }
    var dragDistance: Double { didSet { defaults.set(dragDistance, forKey: "dragDistance") } }
    /// How far to drag for one whole Space while the Space follows the mouse.
    var dragPerSpace: Double { didSet { defaults.set(dragPerSpace, forKey: "dragPerSpace") } }
    var swapMouse: Bool { didSet { defaults.set(swapMouse, forKey: "swapMouseButtons") } }
    var previousShortcut: KeyShortcut? {
        didSet { Self.save(previousShortcut, "shortcutPrevious"); if previousShortcut != nil && previousShortcut == nextShortcut { nextShortcut = nil }; onShortcutsChange?() }
    }
    var nextShortcut: KeyShortcut? {
        didSet { Self.save(nextShortcut, "shortcutNext"); if nextShortcut != nil && nextShortcut == previousShortcut { previousShortcut = nil }; onShortcutsChange?() }
    }
    /// Keyboard shortcuts can have their own curve and time instead of the
    /// swipe's (Finish, Curve tab).
    var shortcutOwnCurve: Bool { didSet { defaults.set(shortcutOwnCurve, forKey: "shortcutOwnCurve") } }
    var shortcutShape: CurveShape { didSet { defaults.set(shortcutShape.rawValue, forKey: "shortcutShape") } }
    var shortcutCurve: Bezier { didSet { defaults.set(shortcutCurve.values, forKey: "shortcutPoints") } }
    var shortcutDurationMS: Int { didSet { defaults.set(shortcutDurationMS, forKey: "shortcutDurationMS") } }
    /// While a shortcut field is recording, keys go to it, not to switching.
    @ObservationIgnored var isRecordingShortcut = false

    init() {
        let d = UserDefaults.standard
        let savedMode = d.object(forKey: "mode") as? Int ?? Self.appleMode
        showSpaceIndicator = d.object(forKey: "showSpaceIndicator") as? Bool ?? true
        enabled = d.object(forKey: "enabled") as? Bool ?? (savedMode != 0)
        mode = savedMode == 0 ? Self.appleMode : savedMode
        let legacy = d.persistentDomain(forName: "local.spaceglide.tunable")?["durationMS"] as? Int
        durationMS = min(900, max(180, d.object(forKey: "durationMS") as? Int ?? legacy ?? 420))
        shape = CurveShape(rawValue: d.integer(forKey: "shape")) ?? .apple
        curve = Bezier(d.array(forKey: "points") as? [Double] ?? [])
        matchSwipeSpeed = d.object(forKey: "matchSwipeSpeed") as? Bool ?? true
        let range = AdaptiveTiming.minimumSpeedRange
        minimumSpeed = min(range.upperBound, max(range.lowerBound,
            d.object(forKey: "minimumSpeed") as? Double ?? AdaptiveTiming.minimumSpeed))
        mouseMode = MouseMode(rawValue: d.string(forKey: "mouseMode") ?? "")
            ?? (d.bool(forKey: "mouseButtons") ? .click : .off)
        dragButton = d.object(forKey: "dragButton") as? Int ?? 1
        dragDistance = d.object(forKey: "dragDistance") as? Double ?? 20
        dragPerSpace = d.object(forKey: "dragPerSpace") as? Double ?? 400
        swapMouse = d.bool(forKey: "swapMouseButtons")
        previousShortcut = Self.load("shortcutPrevious")
        nextShortcut = Self.load("shortcutNext")
        shortcutOwnCurve = d.bool(forKey: "shortcutOwnCurve")
        shortcutShape = CurveShape(rawValue: d.object(forKey: "shortcutShape") as? Int ?? CurveShape.custom.rawValue) ?? .custom
        shortcutCurve = Bezier(d.array(forKey: "shortcutPoints") as? [Double] ?? [])
        shortcutDurationMS = min(900, max(120, d.object(forKey: "shortcutDurationMS") as? Int ?? 300))
    }

    var hasShortcuts: Bool { previousShortcut != nil || nextShortcut != nil }

    private static func load(_ key: String) -> KeyShortcut? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(KeyShortcut.self, from: $0) }
    }

    private static func save(_ shortcut: KeyShortcut?, _ key: String) {
        if let shortcut, let data = try? JSONEncoder().encode(shortcut) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }

    /// The mode the event tap acts on: 0 when paused.
    var activeMode: Int { enabled ? mode : 0 }

    /// The curve the editor shows and the landing uses (nil for Apple-style).
    var activeBezier: Bezier? { shape.bezier(curve) }
}

/// Mouse Space switching: off, back/forward clicks, or hold a button and drag.
enum MouseMode: String, CaseIterable, Identifiable {
    case off, click, drag
    var id: Self { self }
    var title: String {
        switch self {
        case .off: "Off"
        case .click: "Back and Forward buttons"
        case .drag: "Hold a button and drag"
        }
    }
}

/// Live numbers for the Status tab and the menu, published by the app.
@MainActor @Observable
final class GlideStatus {
    var connection = "Starting"
    var connected = false
    var releases = 0
    var spedUp = 0
    var normalTime: Int?
    var boostedTime: Int?
    var activationTime: Int?
    var hasSwipeModel = false
}
