import Foundation

/// The release speed to write for the "Release speed" modes, or nil to keep
/// the native release (too slow to be a swipe, or already faster than target).
package func adjustedVelocity(_ speed: Double, target: Double) -> Double? {
    guard speed.isFinite, abs(speed) >= 0.35, abs(speed) < target else { return nil }
    return speed < 0 ? -target : target
}

/// Scales the landing time by how fast the finger was moving at release.
///
/// A swipe at `referenceSpeed` (a typical relaxed swipe, in the Dock's
/// velocity units) takes `base` seconds. Faster flicks land sooner and slower
/// swipes land more gently, following the square root of the speed ratio so
/// the change feels gradual. The scale stays within `scaleRange`.
package enum AdaptiveTiming {
    package static let referenceSpeed = 3.0
    package static let scaleRange = 0.55...1.35
    /// The default slowest release a landing starts from. Slower swipes are
    /// treated as this speed, so a lazy swipe never crawls away. 0 is off.
    package static let minimumSpeed = 2.0
    /// The settings slider range for the minimum speed.
    package static let minimumSpeedRange = 0.0...referenceSpeed

    /// `speed` raised to at least `minimum`, keeping its direction.
    package static func floored(_ speed: Double, minimum: Double = minimumSpeed) -> Double {
        guard speed.isFinite, speed != 0, minimum.isFinite else { return speed }
        return copysign(max(abs(speed), minimum), speed)
    }

    package static func duration(base: Double, speed: Double) -> Double {
        guard base.isFinite, base > 0 else { return base }
        return base * scale(speed: speed)
    }

    /// Gestures shorter than this are button presses: mouse tools and
    /// shortcuts post a quick synthetic swipe (about 70 ms) at a medium speed.
    package static let instantGesture = 0.12
    /// The slowest speed that already gets the shortest landing.
    package static var fastestSpeed: Double {
        referenceSpeed / (scaleRange.lowerBound * scaleRange.lowerBound)
    }

    /// The speed timing should react to. An instant gesture counts as the
    /// fastest flick, keeping its direction.
    package static func effectiveSpeed(_ speed: Double, gestureSeconds: Double,
                                       minimum: Double = minimumSpeed) -> Double {
        guard speed.isFinite, gestureSeconds.isFinite, gestureSeconds >= 0,
              gestureSeconds < instantGesture else { return floored(speed, minimum: minimum) }
        return copysign(max(abs(speed), fastestSpeed), speed)
    }

    /// The factor applied to the duration, within `scaleRange`.
    package static func scale(speed: Double) -> Double {
        guard speed.isFinite, speed != 0 else { return 1 }
        let raw = (referenceSpeed / abs(speed)).squareRoot()
        return min(scaleRange.upperBound, max(scaleRange.lowerBound, raw))
    }

    /// How fast the swipe was on a -1...1 scale: -1 is the slowest swipe the
    /// timing reacts to, 0 a reference swipe, 1 the fastest.
    package static func intensity(speed: Double) -> Double {
        let s = scale(speed: speed)
        return s < 1
            ? (1 - s) / (1 - scaleRange.lowerBound)
            : -(s - 1) / (scaleRange.upperBound - 1)
    }
}

/// Hold-a-button-and-drag Space switching, driven like a finger on the trackpad.
package enum MouseDrag {
    /// The Space direction (+1 next, -1 previous) once a drag of (dx, dy)
    /// points has gone `distance` mostly sideways, else nil. Dragging left
    /// moves to the next Space, like pushing the current one away.
    package static func direction(dx: Double, dy: Double, distance: Double) -> Int? {
        guard dx.isFinite, dy.isFinite, abs(dx) >= max(1, distance), abs(dx) > abs(dy) else { return nil }
        return dx < 0 ? 1 : -1
    }

    /// A drag at this many points per second times like a relaxed trackpad
    /// swipe (`AdaptiveTiming.referenceSpeed`). About 3× this is the fastest
    /// flick; about half of it the slowest swipe the timing reacts to.
    package static let referenceSpeed = 700.0
    /// How far back the drag speed is measured, in seconds.
    package static let sampleWindow = 0.06

    /// A drag position at a moment in time (seconds, points).
    package struct Sample: Equatable {
        package let time: Double
        package let x: Double
        package init(time: Double, x: Double) { self.time = time; self.x = x }
    }

    /// Sideways velocity in points per second (negative is leftward) over
    /// the last `sampleWindow`, from samples in time order. Uses the oldest
    /// sample if the drag is shorter than the window. Nil with fewer than two
    /// usable moments.
    package static func velocity(_ samples: [Sample]) -> Double? {
        guard let last = samples.last else { return nil }
        let first = samples.first { last.time - $0.time <= sampleWindow } ?? samples.first!
        let start = first.time < last.time ? first : samples.last { $0.time < last.time }
        guard let start, last.time > start.time else { return nil }
        let speed = (last.x - start.x) / (last.time - start.time)
        return speed.isFinite ? speed : nil
    }

    /// The Dock progress for a drag of `along` points toward the next Space
    /// (negative toward the previous one), where `pointsPerSpace` moves one
    /// whole Space (`step`). Stays short of either neighbor, as a finger does.
    package static func progress(along: Double, pointsPerSpace: Double, step: Double) -> Double {
        guard along.isFinite, pointsPerSpace > 0, step.isFinite, step > 0 else { return 0 }
        let limit = step * 0.98
        return min(limit, max(-limit, along / pointsPerSpace * step))
    }

    /// How far a drag has gone past the dead zone around where the button was
    /// pressed, keeping its sign. Back inside the dead zone is 0, so
    /// returning to the press point is a full return.
    package static func along(offset: Double, deadZone: Double) -> Double {
        guard offset.isFinite else { return 0 }
        return copysign(max(0, abs(offset) - max(0, deadZone)), offset)
    }

    /// How a released drag ends, like lifting fingers off the trackpad.
    /// Returns the release speed (positive, Dock units) to go on to the
    /// neighbor `progress` points at, or nil to go back to where it started.
    /// Moving toward the neighbor goes on and moving back goes back; held
    /// still, it goes on past halfway.
    package static func release(progress: Double, alongPerSecond: Double, step: Double) -> Double? {
        guard progress.isFinite, progress != 0, alongPerSecond.isFinite else { return nil }
        let toward = progress > 0 ? alongPerSecond : -alongPerSecond
        if abs(toward) >= stillSpeed {
            return toward > 0 ? swipeSpeed(pointsPerSecond: toward) : nil
        }
        return abs(progress) >= step / 2 ? AdaptiveTiming.referenceSpeed : nil
    }

    /// Slower than this, in points per second, a drag counts as held still.
    package static let stillSpeed = 40.0

    /// The trackpad-equivalent swipe speed for a drag speed, for `AdaptiveTiming`.
    package static func swipeSpeed(pointsPerSecond: Double) -> Double {
        guard pointsPerSecond.isFinite, pointsPerSecond > 0 else { return AdaptiveTiming.referenceSpeed }
        return AdaptiveTiming.referenceSpeed * pointsPerSecond / referenceSpeed
    }
}

extension Bezier {
    /// The strongest pull speed has on the takeoff handle.
    package static let maxSpeedInfluence = 0.5

    /// Reshapes the takeoff to match the swipe. A fast swipe pulls the first
    /// handle toward a steep start (0, 1), so the Space leaves at the finger's
    /// pace. A slow swipe flattens it toward (x₁, 0), so it eases away. The
    /// landing handle is left as designed. `intensity` comes from
    /// `AdaptiveTiming.intensity(speed:)`.
    package func adapted(intensity: Double) -> Bezier {
        let k = min(1, max(-1, intensity.isFinite ? intensity : 0)) * Self.maxSpeedInfluence
        var v = values
        if k > 0 {
            v[0] *= 1 - k
            v[1] += (1 - v[1]) * k
        } else if k < 0 {
            v[1] *= 1 + k
        }
        return Bezier(v)
    }
}
