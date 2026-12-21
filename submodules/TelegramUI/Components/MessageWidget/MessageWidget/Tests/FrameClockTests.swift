import XCTest
@testable import MessageWidget

/// The display link outlives a frame by a few idle ticks (`MessageWidgetFrameClock`): re-created for every frame, a
/// widget whose snapshots main applied after their tick (a demoted one's) got its next tick at the display's next
/// refresh, 120 Hz on a ProMotion iPhone, and the others at the link's own 60 (the stress kit on an iPhone Air).
final class FrameClockTests: XCTestCase {
    func testARequestedFrameRunsOnTheTick() {
        var clock = MessageWidgetFrameClock()
        XCTAssertEqual(clock.tick(frameRequested: true, frameInFlight: false), .frame)
    }

    func testTheLinkStaysForItsIdleTicksThenStops() {
        var clock = MessageWidgetFrameClock()
        XCTAssertEqual(clock.tick(frameRequested: true, frameInFlight: false), .frame)
        for _ in 1 ..< MessageWidgetFrameClock.idleTicks {
            XCTAssertEqual(clock.tick(frameRequested: false, frameInFlight: false), .idle)
        }
        XCTAssertEqual(clock.tick(frameRequested: false, frameInFlight: false), .stop)
    }

    /// A widget that asks for its next frame within the idle ticks keeps its link, however long it goes on.
    func testARequestWithinTheIdleTicksKeepsTheLink() {
        var clock = MessageWidgetFrameClock()
        for _ in 0 ..< 10 {
            for _ in 1 ..< MessageWidgetFrameClock.idleTicks {
                XCTAssertEqual(clock.tick(frameRequested: false, frameInFlight: false), .idle)
            }
            XCTAssertEqual(clock.tick(frameRequested: true, frameInFlight: false), .frame)
        }
    }

    /// While a frame task is in flight its snapshot decides whether another frame follows, so its ticks are not idle;
    /// a frame requested meanwhile waits for it (one frame task at a time).
    func testTicksWhileAFrameIsInFlightAreNotIdle() {
        var clock = MessageWidgetFrameClock()
        XCTAssertEqual(clock.tick(frameRequested: true, frameInFlight: false), .frame)
        for _ in 0 ..< MessageWidgetFrameClock.idleTicks * 4 {
            XCTAssertEqual(clock.tick(frameRequested: false, frameInFlight: true), .idle)
            XCTAssertEqual(clock.tick(frameRequested: true, frameInFlight: true), .idle)
        }
        XCTAssertEqual(clock.tick(frameRequested: true, frameInFlight: false), .frame)
        for _ in 1 ..< MessageWidgetFrameClock.idleTicks {
            XCTAssertEqual(clock.tick(frameRequested: false, frameInFlight: false), .idle)
        }
        XCTAssertEqual(clock.tick(frameRequested: false, frameInFlight: false), .stop)
    }
}
