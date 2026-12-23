import XCTest
import UIKit
@testable import CoreListDemo

/// A motion timeline: the vertices of one or more channels (the offset; a non-scroll channel such as the profile's
/// photo `expand`) on one layer-local clock, which followers are baked from.
final class MotionTimelineTests: XCTestCase {
    private func flight(beginTime: CFTimeInterval, shift: CGFloat = 0) -> ScrollFlight {
        var axis = ScrollAxis(offset: 0, min: 0, max: 2000, range: 800, rate: 0.998, scale: 3)
        axis.applyRelease(velocity: 2.5)
        return ScrollFlight(trajectory: Trajectory.build(from: axis), beginTime: beginTime, coordinateShift: shift)
    }

    func testAFlightsTimelineIsItsTrajectoryWithTheShift() {
        let f = flight(beginTime: 10.0, shift: 40)
        let timeline = f.timeline
        XCTAssertEqual(timeline.beginTime, 10.0)
        XCTAssertEqual(timeline.vertices.count, f.trajectory.samples.count)
        for (vertex, sample) in zip(timeline.vertices, f.trajectory.samples) {
            XCTAssertEqual(vertex.t, sample.t)
            XCTAssertEqual(vertex.channels, [sample.offset + 40])
        }
    }

    func testCombiningKeepsEachChannelExactAtItsOwnVertices() {
        let offset = flight(beginTime: 10.0).timeline
        let expand = MotionTimeline.spring(from: 0, velocity: 0, to: 1, spring: ScrollSpring(duration: 0.38, bounce: 0.3),
                                           beginTime: 10.05, landing: 0.0005)
        let combined = MotionTimeline.combine([offset, expand])
        XCTAssertEqual(combined.beginTime, 10.0)
        for vertex in offset.vertices {
            let time = offset.beginTime + vertex.t
            XCTAssertEqual(combined.state(at: time)[0], vertex.channels[0], accuracy: 1e-9)
        }
        for vertex in expand.vertices {
            let time = expand.beginTime + vertex.t
            XCTAssertEqual(combined.state(at: time)[1], vertex.channels[0], accuracy: 1e-9)
        }
        XCTAssertEqual(combined.state(at: 10.02)[1], 0.0, "a channel that has not begun holds its first value")
    }

    func testAnEndedChannelHoldsItsFinalValue() {
        let short = MotionTimeline.spring(from: 0, velocity: 0, to: 1, spring: ScrollSpring(duration: 0.2, bounce: 0),
                                          beginTime: 10.0, landing: 0.0005)
        let long = flight(beginTime: 10.0).timeline
        XCTAssertLessThan(short.duration, long.duration, "non-vacuity")
        let combined = MotionTimeline.combine([long, short])
        XCTAssertEqual(combined.state(at: 10.0 + long.duration - 0.01)[1], 1.0)
        XCTAssertEqual(combined.finalState, [long.finalState[0], 1.0])
    }

    func testTruncatingStopsEveryChannelAtTheCut() {
        let timeline = MotionTimeline.combine([
            flight(beginTime: 10.0).timeline,
            MotionTimeline.spring(from: 0, velocity: 0, to: 1, spring: ScrollSpring(duration: 0.38, bounce: 0),
                                  beginTime: 10.0, landing: 0.0005)
        ])
        let cut = timeline.truncated(at: 10.1)
        XCTAssertEqual(cut.beginTime, timeline.beginTime)
        XCTAssertEqual(cut.duration, 0.1, accuracy: 1e-9)
        XCTAssertEqual(cut.state(at: 10.05), timeline.state(at: 10.05))
        XCTAssertEqual(cut.state(at: 10.3), timeline.state(at: 10.1), "constant after the cut")
    }
}
