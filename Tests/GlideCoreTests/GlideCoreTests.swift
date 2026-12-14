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

    @Test func refusesTinyOrFinishedProgress() {
        let layout = SpaceLayout(count: 3, index: 1)
        #expect(!layout.canFinish(0.001))
        #expect(!layout.canFinish(layout.step))
    }
}

@Suite struct CurveTests {
    static let shapes: [Shape] = Shape.allCases

    @Test(arguments: shapes)
    func bezierStaysInBoundsAndMonotonic(shape: Shape) {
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
