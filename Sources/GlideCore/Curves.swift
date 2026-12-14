import Foundation

// Interpolate the two decay modes of the reported 120 Hz Dock spring.
// https://bisak.github.io/SpaceSwitchSpeed/high-refresh-rate/
// Compress 110 native steps into the selected time without tying the result to frame rate.
package struct DockSpring {
    private static let rates: (slow: Double, fast: Double) = {
        let retention = 0.695
        let trace = 1 + retention - 2.0 / 120
        let gap = sqrt(trace * trace - 4 * retention)
        return (-110 * log((trace + gap) / 2), -110 * log((trace - gap) / 2))
    }()
    private let slowWeight: Double

    package init(initialSlope: Double) {
        let (slow, fast) = Self.rates
        let slope = min(fast, max(0, initialSlope))
        slowWeight = (fast - slope) / (fast - slow)
    }

    package func progress(_ t: Double) -> Double {
        if t <= 0 { return 0 }
        if t >= 1 { return 1 }
        let (slow, fast) = Self.rates
        let remaining = slowWeight * exp(-slow * t) + (1 - slowWeight) * exp(-fast * t)
        // Taper the last fraction of a percent to zero at the deadline.
        let u = max(0, (t - 0.8) * 5)
        return min(1, max(0, 1 - remaining * (1 - u * u * (3 - 2 * u))))
    }
}

// Control points are restricted to the unit square. The native swipe must
// never reverse direction or move past the neighboring Space.
package struct Bezier: Equatable {
    package static let fallback = [0.22, 0.7, 0.28, 1]
    package let values: [Double]

    package init(_ values: [Double]) {
        self.values = values.count == 4 && values.allSatisfy({ (0...1).contains($0) })
            ? values : Self.fallback
    }

    package func progress(_ time: Double) -> Double {
        if time <= 0 { return 0 }
        if time >= 1 { return 1 }
        func coordinate(_ u: Double, _ i: Int) -> Double {
            let v = 1 - u
            return u * (3 * v * (v * values[i] + u * values[i+2]) + u * u)
        }
        // Invert x(u) so the handles control elapsed time as well as position.
        var low = 0.0, high = 1.0
        for _ in 0..<26 {
            let mid = (low + high) * 0.5
            if coordinate(mid, 0) < time { low = mid } else { high = mid }
        }
        return min(1, max(0, coordinate((low + high) / 2, 1)))
    }
}

package enum CurveShape: Int, CaseIterable {
    case apple, easeOut, easeBoth, linear, custom

    package var title: String { ["Apple-style", "Ease out", "Ease in-out", "Linear", "Custom"][rawValue] }

    package func bezier(_ saved: Bezier) -> Bezier? {
        switch self {
        case .apple: nil
        case .easeOut: Bezier([0.16, 0.78, 0.3, 1])
        case .easeBoth: Bezier([0.42, 0, 0.58, 1])
        case .linear: Bezier([0.33, 0.33, 0.67, 0.67])
        case .custom: saved
        }
    }
}

/// For an interrupted drag, use the measured lift speed, never the artificial
/// shortcut impulse. Past halfway the Dock can settle on position alone.
package func handoffSpeed(_ speed: Double, progress: Double, step: Double) -> Double {
    guard step > 0, progress.isFinite else { return speed }
    let fraction = progress / step
    if fraction >= 0.90 { return 0 }
    let remaining = min(1, (0.90 - fraction) / 0.40)
    let bounded = copysign(min(abs(speed), AdaptiveTiming.fastestSpeed), speed)
    return bounded * min(1, remaining * remaining * (3 - 2 * remaining))
}

/// Progress over time for a landing animation, in the Dock's units.
package protocol ProgressPath: Sendable {
    var duration: Double { get }
    func at(_ elapsed: Double) -> Double
}

/// Scales a landing time to the share of a Space still to travel, so a
/// short trip is quicker. Never below `minimum`.
package func remainingSeconds(_ seconds: Double, remaining: Double, step: Double, minimum: Double = 0.12) -> Double {
    guard seconds.isFinite, step > 0 else { return seconds }
    return max(min(seconds, minimum), seconds * (max(0, min(1, remaining / step))).squareRoot())
}

// The path a released swipe follows from the finger's position to the
// neighboring Space, in the Dock's own progress units.
package struct Curve: ProgressPath {
    private let custom: Bezier?
    private let spring: DockSpring?
    package let start: Double
    package let goal: Double
    package let duration: Double
    package let slope: Double

    package init(start: Double, distance: Double, speed: Double, seconds: Double, appleStyle: Bool = false, custom: Bezier? = nil) {
        self.custom = custom
        self.start = abs(start)
        // Stop just short of the neighbor so the Dock's release completes the switch.
        self.goal = distance * 0.999
        let remaining = max(0.0001, goal - self.start)
        duration = (appleStyle || custom != nil) ? seconds : max(0.075, seconds * sqrt(remaining / distance))
        spring = appleStyle ? DockSpring(initialSlope: abs(speed) * duration / remaining) : nil
        slope = min(2.8, max(1, abs(speed) * duration / remaining))
    }

    package func at(_ elapsed: Double) -> Double {
        if elapsed <= 0 { return start }
        if elapsed >= duration { return goal }
        let t = elapsed / duration
        if let custom { return start + (goal - start) * custom.progress(t) }
        if let spring { return start + (goal - start) * spring.progress(t) }
        // Cubic Hermite: leaves at the finger's speed, lands with zero velocity.
        let fraction = t * (slope + t * ((3 - 2 * slope) + t * (slope - 2)))
        return start + (goal - start) * fraction
    }
}

/// Slides a landing back to where its swipe began (progress 0), on the same
/// curve shape as going forward, mirrored: it leaves quickly and settles.
package struct ReturnPath: ProgressPath {
    private let curve: Curve
    package let from: Double
    /// -1 when sliding back from behind the start (a swipe reversed past it).
    private let sign: Double
    package var duration: Double { curve.duration }

    package init(from: Double, speed: Double, seconds: Double, appleStyle: Bool = false, custom: Bezier? = nil) {
        self.from = abs(from)
        sign = from < 0 ? -1 : 1
        // Curve stops at 99.9% of its distance, so this one stops exactly at `from`.
        curve = Curve(start: 0, distance: max(0.0001, self.from) / 0.999, speed: speed, seconds: seconds,
                      appleStyle: appleStyle, custom: custom)
    }

    package func at(_ elapsed: Double) -> Double {
        sign * max(0, from - curve.at(elapsed))
    }
}

/// One continuous move across several Spaces, in Space units (1 = one
/// Space), like one bigger swipe: the user's curve stretched over the whole
/// trip, leaving at the screen's current speed and settling on `target`.
package struct MomentumPath: Sendable {
    package let start: Double
    package let target: Double
    package let duration: Double
    private let curve: Curve

    /// `velocity` is in Spaces per second toward `target`; `seconds` is a
    /// single switch's time (longer trips take sublinearly longer).
    /// Apple-style and the plain finish leave at `velocity` themselves. A
    /// Bezier keeps its landing; its takeoff handle is set so it leaves at
    /// `velocity`, as speed matching does for trackpad swipes.
    package init(start: Double, velocity: Double, target: Double, seconds: Double,
                 appleStyle: Bool = false, custom: Bezier? = nil) {
        self.start = start
        self.target = max(start + 0.0001, target)
        let distance = self.target - start
        let speed = velocity.isFinite ? max(0, velocity) : 0
        let time = max(0.05, seconds * distance.squareRoot())
        // Curve stops at 99.9% of its distance, so this one stops exactly on target.
        curve = Curve(start: 0, distance: distance / 0.999, speed: speed, seconds: time,
                      appleStyle: appleStyle, custom: custom.map { Self.takingOff($0, slope: speed * time / distance) })
        duration = curve.duration
    }

    /// `curve` with its first handle moved along its own height so the
    /// curve starts at `slope` (progress per unit time). Landing untouched.
    static func takingOff(_ curve: Bezier, slope: Double) -> Bezier {
        var v = curve.values
        guard slope.isFinite, slope > 0 else { return curve }
        if v[0] * slope <= 1 {
            v[1] = v[0] * slope
        } else {
            v[1] = 1
            v[0] = 1 / slope
        }
        return Bezier(v)
    }

    package func position(_ elapsed: Double) -> Double {
        elapsed >= duration ? target : min(target, start + curve.at(elapsed))
    }

    /// Spaces per second, measured over the next fraction of a millisecond.
    package func velocity(_ elapsed: Double) -> Double {
        guard elapsed >= 0, elapsed < duration else { return 0 }
        let dt = min(0.0002, duration - elapsed)
        return dt > 0 ? (position(elapsed + dt) - position(elapsed)) / dt : 0
    }

    /// When the move first reaches `position`.
    package func time(reaching position: Double) -> Double {
        if position <= start { return 0 }
        if position >= target { return duration }
        var low = 0.0, high = duration
        for _ in 0..<40 {
            let mid = (low + high) / 2
            if self.position(mid) < position { low = mid } else { high = mid }
        }
        return high
    }
}

/// The part of a `MomentumPath` inside one Space, as the Dock progress of
/// that Space's own swipe. Starts `offset` seconds into the move. The first
/// one can start behind 0 (negative): a swipe reversed past where it began.
package struct SegmentPath: ProgressPath {
    package let move: MomentumPath
    package let offset: Double
    package let segment: Int
    package let step: Double
    package let duration: Double

    package init(move: MomentumPath, offset: Double, segment: Int, step: Double) {
        self.move = move
        self.offset = offset
        self.segment = segment
        self.step = step
        let isLast = Double(segment + 1) >= move.target - 0.000_001
        let end = isLast ? move.duration : move.time(reaching: Double(segment + 1))
        duration = max(0, end - offset)
    }

    package func at(_ elapsed: Double) -> Double {
        let floor = segment == 0 ? min(0, move.start) : 0
        return min(0.999, max(floor, move.position(offset + elapsed) - Double(segment))) * step
    }
}

