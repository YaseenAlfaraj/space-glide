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

package enum Shape: Int, CaseIterable {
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

// The path a released swipe follows from the finger's position to the
// neighboring Space, in the Dock's own progress units.
package struct Curve {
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
