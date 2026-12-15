import Foundation
import Testing
@testable import GlideCore

@Suite struct VelocityTests {
    @Test func boostsSlowReleases() {
        #expect(adjustedVelocity(2, target: 40) == 40)
        #expect(adjustedVelocity(-5, target: 60) == -60)
    }

    @Test func keepsNativeRelease() {
        #expect(adjustedVelocity(0.1, target: 40) == nil)
        #expect(adjustedVelocity(50, target: 40) == nil)
        #expect(adjustedVelocity(.nan, target: 40) == nil)
        #expect(adjustedVelocity(.infinity, target: 40) == nil)
    }
}

@Suite struct AdaptiveTimingTests {
    @Test func referenceSpeedKeepsBase() {
        #expect(AdaptiveTiming.duration(base: 0.52, speed: AdaptiveTiming.referenceSpeed) == 0.52)
    }

    @Test func fasterIsShorterAndSlowerIsLonger() {
        let fast = AdaptiveTiming.duration(base: 0.52, speed: 6.8)
        let slow = AdaptiveTiming.duration(base: 0.52, speed: 1.6)
        #expect(fast < 0.52 && slow > 0.52)
    }

    @Test func directionDoesNotMatter() {
        #expect(AdaptiveTiming.duration(base: 0.5, speed: -5) == AdaptiveTiming.duration(base: 0.5, speed: 5))
    }

    @Test func staysWithinRange() {
        #expect(AdaptiveTiming.duration(base: 1, speed: 1000) == AdaptiveTiming.scaleRange.lowerBound)
        #expect(AdaptiveTiming.duration(base: 1, speed: 0.01) == AdaptiveTiming.scaleRange.upperBound)
    }

    @Test func intensityRunsFromSlowToFast() {
        #expect(AdaptiveTiming.intensity(speed: AdaptiveTiming.referenceSpeed) == 0)
        #expect(AdaptiveTiming.intensity(speed: 1000) == 1)
        #expect(AdaptiveTiming.intensity(speed: 0.01) == -1)
        #expect(AdaptiveTiming.intensity(speed: 6) > 0)
        #expect(AdaptiveTiming.intensity(speed: 2) < 0)
    }

    static func takeoff(_ b: Bezier) -> Double { b.progress(0.05) }

    @Test(arguments: [CurveShape.easeOut, .easeBoth, .linear])
    func fastSwipesLeaveSoonerSlowSwipesLater(shape: CurveShape) throws {
        let curve = try #require(shape.bezier(Bezier([])))
        let fast = curve.adapted(intensity: 1)
        let slow = curve.adapted(intensity: -1)
        #expect(Self.takeoff(fast) > Self.takeoff(curve))
        #expect(Self.takeoff(slow) <= Self.takeoff(curve))
        // Landing handle is untouched.
        #expect(fast.values[2...] == curve.values[2...])
        #expect(slow.values[2...] == curve.values[2...])
    }

    @Test func referenceSwipeKeepsTheDesign() {
        let curve = Bezier([0.16, 0.78, 0.3, 1])
        #expect(curve.adapted(intensity: 0) == curve)
        #expect(curve.adapted(intensity: .nan) == curve)
    }

    @Test(arguments: [-3.0, -1, -0.4, 0.4, 1, 3])
    func adaptedCurvesStayValid(intensity: Double) {
        for values in [[0.0, 0.0, 1.0, 1.0], [1.0, 1.0, 0.0, 0.0], [0.5, 0.2, 0.7, 0.9]] {
            let adapted = Bezier(values).adapted(intensity: intensity)
            #expect(adapted.values.allSatisfy { (0...1).contains($0) })
            #expect(adapted.values != Bezier.fallback || values == Bezier.fallback)
        }
    }

    @Test func shortcutSwipesGetTheShortestLanding() {
        // A 70 ms synthetic swipe from a mouse shortcut, as recorded.
        let speed = AdaptiveTiming.effectiveSpeed(-3.34, gestureSeconds: 0.068)
        #expect(speed < 0)
        #expect(AdaptiveTiming.duration(base: 1, speed: speed) == AdaptiveTiming.scaleRange.lowerBound)
        #expect(AdaptiveTiming.intensity(speed: speed) == 1)
    }

    @Test func realSwipesKeepTheirSpeed() {
        #expect(AdaptiveTiming.effectiveSpeed(3.34, gestureSeconds: 0.23) == 3.34)
        #expect(AdaptiveTiming.effectiveSpeed(15, gestureSeconds: 0.05) == 15)
        #expect(AdaptiveTiming.effectiveSpeed(3, gestureSeconds: .nan) == 3)
    }

    @Test func badSpeedKeepsBase() {
        #expect(AdaptiveTiming.duration(base: 0.4, speed: .nan) == 0.4)
        #expect(AdaptiveTiming.duration(base: 0.4, speed: 0) == 0.4)
        #expect(AdaptiveTiming.duration(base: 0.4, speed: .infinity) == 0.4)
    }
}

@Suite struct MouseDragTests {
    @Test func dragSpeedUsesRecentWindow() throws {
        // Slow start, then 1000 pt/s over the last 60 ms.
        let samples = [MouseDrag.Sample(time: 0, x: 0), .init(time: 0.5, x: 10),
                       .init(time: 0.54, x: 50), .init(time: 0.56, x: 70)]
        let speed = try #require(MouseDrag.velocity(samples))
        #expect(abs(speed - 1000) < 0.001)
    }

    @Test func dragSpeedShortDragUsesFirstSample() throws {
        let samples = [MouseDrag.Sample(time: 1, x: 0), .init(time: 1.02, x: -20)]
        let speed = try #require(MouseDrag.velocity(samples))
        #expect(abs(speed + 1000) < 0.001)
    }

    @Test func dragVelocityKeepsDirection() throws {
        let samples = [MouseDrag.Sample(time: 0, x: 100), .init(time: 0.05, x: 50)]
        #expect(abs(try #require(MouseDrag.velocity(samples)) + 1000) < 0.001)
    }

    @Test func dragProgressFollowsMouseBothWays() {
        #expect(MouseDrag.progress(along: 200, pointsPerSpace: 400, step: 2) == 1)
        #expect(MouseDrag.progress(along: -200, pointsPerSpace: 400, step: 2) == -1)
        #expect(MouseDrag.progress(along: 5000, pointsPerSpace: 400, step: 1.5) == 1.5 * 0.98)
        #expect(MouseDrag.progress(along: -5000, pointsPerSpace: 400, step: 1.5) == -1.5 * 0.98)
        #expect(MouseDrag.progress(along: 100, pointsPerSpace: 0, step: 2) == 0)
    }

    @Test func alongIgnoresDeadZoneAroundPress() {
        #expect(MouseDrag.along(offset: 20, deadZone: 20) == 0)
        #expect(MouseDrag.along(offset: -10, deadZone: 20) == 0)
        #expect(MouseDrag.along(offset: 120, deadZone: 20) == 100)
        #expect(MouseDrag.along(offset: -120, deadZone: 20) == -100)
    }

    @Test func releaseGoesOnOrBackLikeAFinger() {
        let v = MouseDrag.referenceSpeed
        // Moving toward the neighbor goes on, even when barely started.
        #expect(MouseDrag.release(progress: 0.1, alongPerSecond: v, step: 2) == AdaptiveTiming.referenceSpeed)
        #expect(MouseDrag.release(progress: -0.1, alongPerSecond: -v, step: 2) == AdaptiveTiming.referenceSpeed)
        // Moving back goes back, even when nearly there.
        #expect(MouseDrag.release(progress: 1.9, alongPerSecond: -v, step: 2) == nil)
        #expect(MouseDrag.release(progress: -1.9, alongPerSecond: v, step: 2) == nil)
        // Held still: halfway decides.
        #expect(MouseDrag.release(progress: 1.2, alongPerSecond: 5, step: 2) == AdaptiveTiming.referenceSpeed)
        #expect(MouseDrag.release(progress: -0.6, alongPerSecond: 5, step: 2) == nil)
        #expect(MouseDrag.release(progress: 0, alongPerSecond: v, step: 2) == nil)
    }

    @Test func pauseBeforeReleaseCountsAsStill() throws {
        // Fast drag, then rest 300 ms before letting go at the same spot.
        let samples = [MouseDrag.Sample(time: 0, x: 0), .init(time: 0.02, x: -40),
                       .init(time: 0.04, x: -80), .init(time: 0.34, x: -80)]
        let velocity = try #require(MouseDrag.velocity(samples))
        #expect(abs(velocity) < MouseDrag.stillSpeed)
        // A small drag that stopped goes back, as on the trackpad.
        #expect(MouseDrag.release(progress: 0.2, alongPerSecond: -velocity, step: 2) == nil)
    }

    @Test func dragSpeedNeedsTwoMoments() {
        #expect(MouseDrag.velocity([]) == nil)
        #expect(MouseDrag.velocity([.init(time: 1, x: 5)]) == nil)
        #expect(MouseDrag.velocity([.init(time: 1, x: 0), .init(time: 1, x: 5)]) == nil)
    }

    @Test func dragSpeedMapsToSwipeTiming() {
        #expect(MouseDrag.swipeSpeed(pointsPerSecond: MouseDrag.referenceSpeed) == AdaptiveTiming.referenceSpeed)
        let fast = MouseDrag.swipeSpeed(pointsPerSecond: 5000)
        let slow = MouseDrag.swipeSpeed(pointsPerSecond: 150)
        #expect(AdaptiveTiming.scale(speed: fast) == AdaptiveTiming.scaleRange.lowerBound)
        #expect(AdaptiveTiming.scale(speed: slow) == AdaptiveTiming.scaleRange.upperBound)
        #expect(MouseDrag.swipeSpeed(pointsPerSecond: 0) == AdaptiveTiming.referenceSpeed)
    }

    @Test func dragLeftGoesToTheNextSpace() {
        #expect(MouseDrag.direction(dx: -25, dy: 3, distance: 20) == 1)
        #expect(MouseDrag.direction(dx: 25, dy: -3, distance: 20) == -1)
    }

    @Test func waitsForTheDistance() {
        #expect(MouseDrag.direction(dx: -19, dy: 0, distance: 20) == nil)
        #expect(MouseDrag.direction(dx: -20, dy: 0, distance: 20) == 1)
    }

    @Test func ignoresMostlyVerticalDrags() {
        #expect(MouseDrag.direction(dx: 30, dy: 40, distance: 20) == nil)
        #expect(MouseDrag.direction(dx: .nan, dy: 0, distance: 20) == nil)
    }
}

@Suite struct SwipeContinuationTests {
    @Test func interruptionPreservesEarlyCommitAndSoftensBothDirections() {
        for step in [2.0, 1.5, 4.0 / 3.0] {
            for speed in [-7.9, 7.9] {
                #expect(handoffSpeed(speed, progress: step * 0.5, step: step) == speed)
                var previous = abs(speed)
                for i in 0...1000 {
                    let current = handoffSpeed(speed, progress: step * Double(i) / 1000, step: step)
                    #expect(abs(current) <= previous)
                    #expect(current * speed >= 0)
                    previous = abs(current)
                }
                #expect(abs(handoffSpeed(speed, progress: step * 0.999, step: step)) < 0.001)
            }
        }
    }

    @Test func nearCompleteDragsNeverFlingPastTheEdge() {
        for count in [2, 3, 4, 10] {
            let step = SpaceLayout(count: count, index: 0).step
            for speed in [-6000.0, -22.98, 7.94, 6000.0] {
                for fraction in [0.91, 0.946599, 0.982644, 0.999, 1.0] {
                    #expect(handoffSpeed(speed, progress: fraction * step, step: step) == 0)
                }
                let early = handoffSpeed(speed, progress: 0.25 * step, step: step)
                #expect(abs(early) <= AdaptiveTiming.fastestSpeed)
                #expect(early * speed > 0)
            }
        }
    }

    @Test func rapidSwipesAdvanceAndReverseBeforeSystemLayoutUpdates() throws {
        var layout = SpaceLayout(count: 4, index: 0)
        for (direction, expected) in [(1, 1), (1, 2), (1, 3), (-1, 2), (-1, 1), (-1, 0)] {
            let result = SpacePrediction(display: "A", from: layout, direction: direction, returning: false, until: 1)
            layout = try #require(result?.continuation(on: "A", now: 0.2))
            #expect(layout.index == expected)
            #expect(layout.canFinish(0.2) == (expected < 3))
            #expect(layout.canFinish(-0.2) == (expected > 0))
        }
    }

    @Test func interruptedReturnStaysAtOrigin() {
        let origin = SpaceLayout(count: 3, index: 1)
        let result = SpacePrediction(display: "A", from: origin, direction: 1, returning: true, until: 1)
        #expect(result?.continuation(on: "A", now: 0.1) == origin)
    }

    @Test func rejectsExpiredUnknownAndOtherDisplays() {
        let origin = SpaceLayout(count: 3, index: 0)
        let result = SpacePrediction(display: "A", from: origin, direction: 1, returning: false, until: 1)
        #expect(result?.continuation(on: "A", now: 1) == nil)
        #expect(result?.continuation(on: "B", now: 0.2) == nil)
        let unknown = SpacePrediction(display: nil, from: origin, direction: 1, returning: false, until: 1)
        #expect(unknown?.continuation(on: nil, now: 0.2) == nil)
        #expect(SpacePrediction(display: "A", from: origin, direction: -1, returning: false, until: 1) == nil)
    }
}

@Suite struct LayoutTests {
    @Test func stepMatchesDockUnits() {
        #expect(SpaceLayout(count: 4, index: 0).step == 4.0 / 3.0)
    }

    @Test func refusesBoundarySwipes() {
        #expect(!SpaceLayout(count: 4, index: 0).canFinish(-0.5))
        #expect(!SpaceLayout(count: 4, index: 3).canFinish(0.5))
        #expect(SpaceLayout(count: 4, index: 1).canFinish(0.5))
        #expect(SpaceLayout(count: 4, index: 1).canFinish(-0.5))
    }

    static func display(_ id: String, spaces: [Int], current: Int) -> [String: Any] {
        ["Display Identifier": id,
         "Spaces": spaces.map { ["ManagedSpaceID": NSNumber(value: $0)] },
         "Current Space": ["ManagedSpaceID": NSNumber(value: current)]]
    }

    @Test func singleEntryIsUsedForAnyDisplay() {
        let displays = [Self.display("Main", spaces: [1, 2, 3], current: 2)]
        #expect(SpaceLayout.from(displays: displays, display: "ANY-UUID") == SpaceLayout(count: 3, index: 1))
        #expect(SpaceLayout.from(displays: displays, display: nil) == SpaceLayout(count: 3, index: 1))
    }

    @Test func picksTheSwipedDisplay() {
        let displays = [
            Self.display("37D8832A-AAAA", spaces: [1, 7], current: 1),
            Self.display("a7fef19d-bbbb", spaces: [50, 51, 52], current: 52),
            Self.display("883F0730-CCCC", spaces: [77], current: 77),
        ]
        #expect(SpaceLayout.from(displays: displays, display: "37D8832A-AAAA") == SpaceLayout(count: 2, index: 0))
        // UUID case differs between APIs.
        #expect(SpaceLayout.from(displays: displays, display: "A7FEF19D-BBBB") == SpaceLayout(count: 3, index: 2))
        // One Space: nowhere to land.
        #expect(SpaceLayout.from(displays: displays, display: "883F0730-CCCC") == nil)
        #expect(SpaceLayout.from(displays: displays, display: "UNKNOWN") == nil)
        #expect(SpaceLayout.from(displays: displays, display: nil) == nil)
    }

    @Test func unknownActiveSpaceIsRefused() {
        let displays = [Self.display("Main", spaces: [1, 2], current: 9)]
        #expect(SpaceLayout.from(displays: displays, display: nil) == nil)
    }

    @Test func neighborStopsAtTheEdges() {
        let first = SpaceLayout(count: 3, index: 0)
        let last = SpaceLayout(count: 3, index: 2)
        #expect(first.neighbor(1) == 1)
        #expect(first.neighbor(-1) == nil)
        #expect(last.neighbor(1) == nil)
        #expect(last.neighbor(-1) == 1)
        #expect(first.neighbor(0) == nil)
        #expect(first.neighbor(2) == nil)
    }

    @Test func refusesTinyOrFinishedProgress() {
        let layout = SpaceLayout(count: 3, index: 1)
        #expect(!layout.canFinish(0.001))
        #expect(!layout.canFinish(layout.step))
    }
}

@Suite struct CurveTests {
    static let shapes: [CurveShape] = CurveShape.allCases

    @Test(arguments: shapes)
    func bezierStaysInBoundsAndMonotonic(shape: CurveShape) {
        guard let bezier = shape.bezier(Bezier([0.1, 0.9, 0.2, 1])) else { return }
        var last = 0.0
        for i in 0...200 {
            let value = bezier.progress(Double(i) / 200)
            #expect((0...1).contains(value))
            #expect(value >= last - 1e-9)
            last = value
        }
        #expect(bezier.progress(1) == 1)
    }

    @Test func invalidBezierFallsBack() {
        #expect(Bezier([2, 0, 0, 1]).values == Bezier.fallback)
        #expect(Bezier([0.5]).values == Bezier.fallback)
    }

    @Test(arguments: [0.0, 0.5, 1.5, 3.0, 50.0])
    func springLandsExactly(slope: Double) {
        let spring = DockSpring(initialSlope: slope)
        #expect(spring.progress(0) == 0)
        #expect(spring.progress(1) == 1)
        var last = 0.0
        for i in 1...100 {
            let value = spring.progress(Double(i) / 100)
            #expect(value >= last - 1e-9)
            last = value
        }
    }

    @Test(arguments: [false, true])
    func curveStartsAtFingerAndNeverPassesGoal(appleStyle: Bool) {
        let curve = Curve(start: -0.3, distance: 4.0 / 3.0, speed: -2, seconds: 0.42, appleStyle: appleStyle)
        #expect(curve.at(0) == 0.3)
        #expect(curve.at(curve.duration) == curve.goal)
        #expect(curve.goal < 4.0 / 3.0)
        var last = curve.start
        for i in 0...120 {
            let value = curve.at(curve.duration * Double(i) / 120)
            #expect(value <= curve.goal + 1e-9)
            #expect(value >= last - 1e-9)
            last = value
        }
    }
}

@Suite struct KeyShortcutTests {
    let next = KeyShortcut(keyCode: 124, modifiers: KeyShortcut.control | KeyShortcut.option, key: "→")

    @Test func matchesIgnoringFnAndKeypadBits() {
        let fnKeypad: UInt64 = 0x800000 | 0x200000
        #expect(next.matches(keyCode: 124, flags: KeyShortcut.control | KeyShortcut.option | fnKeypad))
    }

    @Test func needsExactModifiersAndKey() {
        #expect(!next.matches(keyCode: 124, flags: KeyShortcut.control))
        #expect(!next.matches(keyCode: 124, flags: KeyShortcut.control | KeyShortcut.option | KeyShortcut.command))
        #expect(!next.matches(keyCode: 123, flags: KeyShortcut.control | KeyShortcut.option))
    }

    @Test func titleUsesAppleOrder() {
        let all = KeyShortcut(keyCode: 40, modifiers: KeyShortcut.relevant | 0x800000, key: "K")
        #expect(all.title == "⌃⌥⇧⌘K")
        #expect(all.modifiers == KeyShortcut.relevant)
        #expect(next.title == "⌃⌥→")
    }

    @Test func roundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(next)
        #expect(try JSONDecoder().decode(KeyShortcut.self, from: data) == next)
    }
}

@Suite struct ReturnPathTests {
    @Test(arguments: [false, true]) func slidesBackToStart(appleStyle: Bool) {
        let path = ReturnPath(from: 0.8, speed: 9, seconds: 0.3, appleStyle: appleStyle)
        #expect(path.at(0) == 0.8)
        #expect(abs(path.at(path.duration)) < 0.000_001)
        var previous = path.at(0)
        for i in 1...60 {
            let value = path.at(path.duration * Double(i) / 60)
            #expect(value <= previous + 1e-9)
            #expect(value >= 0)
            previous = value
        }
    }

    @Test func customCurveIsMirrored() {
        let path = ReturnPath(from: 1, speed: 9, seconds: 0.3, custom: Bezier([0.16, 0.78, 0.3, 1]))
        // Ease out going back: most of the way covered in the first half.
        #expect(path.at(0.15) < 0.25)
    }

    @Test func shortTripsAreQuicker() {
        #expect(remainingSeconds(0.4, remaining: 2, step: 2) == 0.4)
        #expect(abs(remainingSeconds(0.4, remaining: 0.5, step: 2) - 0.2) < 1e-9)
        #expect(remainingSeconds(0.4, remaining: 0.001, step: 2) == 0.12)
        #expect(remainingSeconds(0.1, remaining: 0.001, step: 2) == 0.1)
    }
}

@Suite struct SwitchQueueTests {
    let five = SpaceLayout(count: 5, index: 1)

    @Test func sameWayQueuesUpToTheLastSpace() {
        var pending = 0
        for expected in [1, 2, 2] {  // landing to 3rd; 4th and 5th fit; then the edge
            pending = SwitchQueue.press(1, heading: 1, returning: false, pending: pending, layout: five).pending
            #expect(pending == expected)
        }
    }

    @Test func otherWayTakesBackQueueThenTurns() {
        var result = SwitchQueue.press(-1, heading: 1, returning: false, pending: 2, layout: five)
        #expect(result == (.none, 1))
        result = SwitchQueue.press(-1, heading: 1, returning: false, pending: 1, layout: five)
        #expect(result == (.none, 0))
        result = SwitchQueue.press(-1, heading: 1, returning: false, pending: 0, layout: five)
        #expect(result == (.back, 0))
    }

    @Test func whileReturning() {
        // Original way: on again.
        #expect(SwitchQueue.press(1, heading: 1, returning: true, pending: 0, layout: five) == (.onAgain, 0))
        // Other way: queue the Space past the start (index 0), then the edge.
        #expect(SwitchQueue.press(-1, heading: 1, returning: true, pending: 0, layout: five) == (.none, -1))
        #expect(SwitchQueue.press(-1, heading: 1, returning: true, pending: -1, layout: five) == (.none, -1))
        // Original way with that queued: take it back first.
        #expect(SwitchQueue.press(1, heading: 1, returning: true, pending: -1, layout: five) == (.none, 0))
    }
}

@Suite struct MomentumTests {
    static let shapes: [(apple: Bool, custom: Bezier?)] = [(true, nil), (false, nil), (false, Bezier([0.16, 0.78, 0.3, 1]))]

    @Test(arguments: [0, 1, 2]) func reachesTargetSmoothly(shape: Int) {
        let (apple, custom) = Self.shapes[shape]
        let move = MomentumPath(start: 0.4, velocity: 6, target: 3, seconds: 0.25, appleStyle: apple, custom: custom)
        #expect(move.position(0) == 0.4)
        #expect(move.position(move.duration) == 3)
        var previous = move.position(0)
        for i in 1...200 {
            let value = move.position(move.duration * Double(i) / 200)
            #expect(value >= previous - 1e-9)
            previous = value
        }
    }

    @Test func bezierKeepsLandingAndMatchesTakeoff() {
        let curve = Bezier([0.16, 0.78, 0.3, 1])
        let move = MomentumPath(start: 0.5, velocity: 8, target: 2.5, seconds: 0.25, custom: curve)
        #expect(abs(move.velocity(0) - 8) < 0.3)
        // The landing handle is the user's, so the end eases out the same way.
        let shaped = MomentumPath.takingOff(curve, slope: 2)
        #expect(shaped.values[2] == 0.3 && shaped.values[3] == 1)
        #expect(abs(shaped.values[1] / shaped.values[0] - 2) < 1e-9)
    }

    @Test func appleStyleLeavesAtCurrentSpeed() {
        let move = MomentumPath(start: 0.3, velocity: 6, target: 2, seconds: 0.25, appleStyle: true)
        #expect(abs(move.velocity(0) - 6) < 0.5)
    }

    @Test func findsWhenItCrossesASpace() {
        let move = MomentumPath(start: 0, velocity: 3, target: 2, seconds: 0.3)
        let t = move.time(reaching: 1)
        #expect(abs(move.position(t) - 1) < 1e-6)
    }

    @Test func segmentsHandOffWhileMoving() {
        let move = MomentumPath(start: 0.3, velocity: 4, target: 2, seconds: 0.3, appleStyle: true)
        let first = SegmentPath(move: move, offset: 0, segment: 0, step: 1.25)
        let second = SegmentPath(move: move, offset: first.duration, segment: 1, step: 1.25)
        #expect(abs(first.at(0) - 0.3 * 1.25) < 1e-9)
        #expect(abs(first.at(first.duration) - 0.999 * 1.25) < 1e-6)
        #expect(abs(second.at(0)) < 1e-6)
        #expect(abs(second.at(second.duration) - 0.999 * 1.25) < 1e-9)
        #expect(move.velocity(first.duration) > 1)
        #expect(abs(first.duration + second.duration - move.duration) < 1e-9)
    }
}

@Suite struct ReversalTests {
    @Test func reversedSwipeCrossesItsStartAtSpeed() {
        let step = 1.25
        // At 0.8 of a Space one way, now moving 3 Spaces/s the other way, to one Space past the start.
        let move = MomentumPath(start: -0.8, velocity: 3, target: 1, seconds: 0.3, appleStyle: true)
        let path = SegmentPath(move: move, offset: 0, segment: 0, step: step)
        #expect(abs(path.at(0) + 0.8 * step) < 1e-9)
        let crossing = move.time(reaching: 0)
        #expect(abs(path.at(crossing)) < 1e-6)
        #expect(move.velocity(crossing) > 1)
        #expect(abs(path.at(path.duration) - 0.999 * step) < 1e-9)
    }

    @Test func returnsFromBehindTheStart() {
        let path = ReturnPath(from: -0.5, speed: 6, seconds: 0.3)
        #expect(abs(path.at(0) + 0.5) < 1e-9)
        #expect(path.at(path.duration) == 0)
        #expect(path.at(path.duration / 2) <= 0)
    }
}

@Suite struct SpaceIndicatorTests {
    @Test func followsFingerAndReversals() {
        let layout = SpaceLayout(count: 5, index: 2)
        #expect(layout.position(at: layout.step / 4) == 2.25)
        #expect(layout.position(at: -layout.step / 2) == 1.5)
        #expect(layout.position(at: 0) == 2)
        #expect(layout.position(at: .nan) == 2)
    }

    @Test func respectsEdgesAndSegmentBoundaries() {
        #expect(SpaceLayout(count: 3, index: 0).position(at: -1) == 0)
        #expect(SpaceLayout(count: 3, index: 2).position(at: 1) == 2)
        #expect(SpaceLayout(count: 6, index: 1).position(at: 10) == 2)
        #expect(SpaceLayout(count: 1, index: 0).position(at: 1) == 0)
    }
}

@Suite struct MinimumSpeedTests {
    @Test func slowSwipesStartAtTheMinimum() {
        let min = AdaptiveTiming.minimumSpeed
        #expect(AdaptiveTiming.floored(0.5) == min)
        #expect(AdaptiveTiming.floored(-0.5) == -min)
        #expect(AdaptiveTiming.floored(5) == 5)
        #expect(AdaptiveTiming.effectiveSpeed(0.5, gestureSeconds: 0.4) == min)
        #expect(AdaptiveTiming.floored(0.5, minimum: 0) == 0.5)
        #expect(AdaptiveTiming.effectiveSpeed(-0.5, gestureSeconds: 0.4, minimum: 3) == -3)
    }
}
