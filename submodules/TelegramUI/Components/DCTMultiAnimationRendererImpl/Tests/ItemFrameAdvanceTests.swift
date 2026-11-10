import XCTest
import AnimationCache
@testable import DCTMultiAnimationRendererImpl

final class ItemFrameAdvanceTests: XCTestCase {
    // The cache stores a frame's duration as a Float32.
    private func storedFrameDuration(fps: Double) -> Double {
        return Double(Float32(1.0 / fps))
    }

    // Plays an item whose frames all last `frameDuration` for `seconds` of ticks and returns how many frames it
    // moved on. The item steps through frames as `DCTAnimationCacheItemAccessor.advance` does: `.frames(n)` moves on
    // n frames, `.duration(d)` spends d seconds, starting with what is left of the frame it is on.
    private func playedFrames(frameDuration: Double, tick: Double, seconds: Double) -> Int {
        var playedFrames = 0
        var itemRemainingDuration = frameDuration
        var remainingDuration = frameDuration

        let tickCount = Int((seconds / tick).rounded())
        for _ in 0 ..< tickCount {
            let result = itemFrameAdvance(frameDuration: frameDuration, remainingDuration: remainingDuration, advanceTimestamp: tick)
            remainingDuration = result.remainingDuration
            guard let advance = result.advance else {
                continue
            }
            switch advance {
            case let .frames(count):
                playedFrames += count
                itemRemainingDuration = frameDuration
            case let .duration(duration):
                var overflow = duration
                while true {
                    itemRemainingDuration -= overflow
                    if itemRemainingDuration <= 0.0 {
                        overflow = -itemRemainingDuration
                        playedFrames += 1
                        itemRemainingDuration = frameDuration
                    } else {
                        break
                    }
                }
            }
            // The renderer shows the frame the item returns, from its start.
            remainingDuration = frameDuration
        }
        return playedFrames
    }

    func testPlaysAtTheFrameRateOfTheItem() {
        let seconds = 10.0
        for tick in [1.0 / 60.0, 1.0 / 30.0] {
            for fps in [10.0, 12.0, 15.0, 20.0, 23.0, 24.0, 25.0, 30.0, 60.0] {
                if fps > 1.0 / tick {
                    continue
                }
                let played = Double(self.playedFrames(frameDuration: self.storedFrameDuration(fps: fps), tick: tick, seconds: seconds))
                let rate = played / (seconds * fps)
                XCTAssertEqual(rate, 1.0, accuracy: 0.02, "\(fps) fps on a \(Int((1.0 / tick).rounded())) Hz tick plays at \(rate)x")
            }
        }
    }

    func testFrameThatEndsBetweenTicksAdvancesByTheElapsedTime() {
        // 24 fps on a 60 Hz tick: each frame lasts 2.5 ticks. After two ticks, half a tick of it is left, and the
        // third tick must move on one frame by the 3 ticks that passed, not two frames.
        let tick = 1.0 / 60.0
        let frameDuration = self.storedFrameDuration(fps: 24.0)

        let first = itemFrameAdvance(frameDuration: frameDuration, remainingDuration: frameDuration, advanceTimestamp: tick)
        XCTAssertNil(first.advance)
        let second = itemFrameAdvance(frameDuration: frameDuration, remainingDuration: first.remainingDuration, advanceTimestamp: tick)
        XCTAssertNil(second.advance)
        let third = itemFrameAdvance(frameDuration: frameDuration, remainingDuration: second.remainingDuration, advanceTimestamp: tick)
        guard let advance = third.advance, case let .duration(duration) = advance else {
            XCTFail("expected a duration advance, got \(String(describing: third.advance))")
            return
        }
        XCTAssertEqual(duration, 3.0 * tick, accuracy: 1e-6)
    }

    func testFramesThatAreAWholeNumberOfTicksAdvanceByFrames() {
        // 60 fps on a 30 Hz tick: two frames per tick.
        let sixty = itemFrameAdvance(frameDuration: self.storedFrameDuration(fps: 60.0), remainingDuration: self.storedFrameDuration(fps: 60.0), advanceTimestamp: 1.0 / 30.0)
        guard let sixtyAdvance = sixty.advance, case .frames(2) = sixtyAdvance else {
            XCTFail("expected two frames, got \(String(describing: sixty.advance))")
            return
        }

        // 30 fps on a 60 Hz tick: one frame every second tick, although the stored duration is not exactly 2 ticks.
        let frameDuration = self.storedFrameDuration(fps: 30.0)
        let first = itemFrameAdvance(frameDuration: frameDuration, remainingDuration: frameDuration, advanceTimestamp: 1.0 / 60.0)
        XCTAssertNil(first.advance)
        let second = itemFrameAdvance(frameDuration: frameDuration, remainingDuration: first.remainingDuration, advanceTimestamp: 1.0 / 60.0)
        guard let secondAdvance = second.advance, case .frames(1) = secondAdvance else {
            XCTFail("expected one frame, got \(String(describing: second.advance))")
            return
        }
    }

    func testLongFrameKeepsShowingUntilItEnds() {
        // A frame over 200 ticks long: the tick is under 0.5% of it, which must not round to an advance by zero frames.
        let result = itemFrameAdvance(frameDuration: 5.0, remainingDuration: 5.0, advanceTimestamp: 1.0 / 60.0)
        XCTAssertNil(result.advance)
        XCTAssertEqual(result.remainingDuration, 5.0 - 1.0 / 60.0, accuracy: 1e-9)
    }

    func testOverdueFrameAdvancesForward() {
        // A frame whose load failed stays on screen past its end; the next tick moves on, never by a negative count.
        let tick = 1.0 / 60.0
        let frameDuration = self.storedFrameDuration(fps: 24.0)
        for remainingDuration in [0.0, -0.5 * tick, -tick] {
            let result = itemFrameAdvance(frameDuration: frameDuration, remainingDuration: remainingDuration, advanceTimestamp: tick)
            switch result.advance {
            case let .frames(count)?:
                XCTAssertGreaterThan(count, 0)
            case let .duration(duration)?:
                XCTAssertGreaterThan(duration, 0.0)
            case nil:
                XCTFail("an overdue frame must advance")
            }
        }
    }
}
