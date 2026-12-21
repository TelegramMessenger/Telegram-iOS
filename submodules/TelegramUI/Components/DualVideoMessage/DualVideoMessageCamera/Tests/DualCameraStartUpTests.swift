import XCTest
@testable import DualVideoMessageCamera

final class DualCameraStartUpTests: XCTestCase {
    /// The frames a camera gives at 30 a second, each with its brightness: the time of the first one taken (nil: none).
    private func firstTaken(_ brightnesses: [Int?]) -> Double? {
        var startUp = DualCameraStartUp()
        for (index, brightness) in brightnesses.enumerated() {
            let time = 10.0 + Double(index) / 30.0
            if !startUp.isStartingUp(brightness: brightness, at: time) {
                return time - 10.0
            }
        }
        return nil
    }

    func testInALitRoomItWaitsUntilItsPicturesStopBrightening() throws {
        // A fifth as bright at first, then brighter as the exposure settles: taken at 104, not before.
        let taken = try XCTUnwrap(self.firstTaken([20, 45, 80, 100, 104, 105, 105]))
        XCTAssertEqual(taken, 4.0 / 30.0, accuracy: 0.001)
    }

    func testItsBlackFirstFramesAreNeverShown() throws {
        // Black before the exposure starts to move, then climbing: the black ones are skipped, and the climb too.
        let taken = try XCTUnwrap(self.firstTaken([2, 3, 30, 70, 95, 100, 101]))
        XCTAssertEqual(taken, 5.0 / 30.0, accuracy: 0.001)
    }

    func testInADarkRoomItIsTakenOnceItsPicturesStopBrightening() throws {
        // The exposure has done what it can: the dark is the room's. Three frames that no longer brighten, not half a
        // second.
        let taken = try XCTUnwrap(self.firstTaken([3, 5, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6, 6]))
        XCTAssertEqual(taken, 3.0 / 30.0, accuracy: 0.001)
    }

    func testInADarkRoomAJumpStartsTheCountAgain() throws {
        // Dark: steady, then a jump (9 after 2), then steady. Three steady ones in a row after the jump, not three in all.
        let taken = try XCTUnwrap(self.firstTaken([1, 2, 9, 10, 10, 10, 10, 10]))
        XCTAssertEqual(taken, 5.0 / 30.0, accuracy: 0.001)
    }

    func testNoCameraIsHeldUpLongerThanHalfASecond() throws {
        // Brightening fast all the time: taken at the first frame half a second after its first.
        var brightness = 2
        var frames: [Int?] = []
        for _ in 0 ..< 30 {
            frames.append(brightness)
            brightness += brightness / 5 + 8
        }
        let taken = try XCTUnwrap(self.firstTaken(frames))
        XCTAssertEqual(taken, 15.0 / 30.0, accuracy: 0.001)
    }

    func testAFrameWhoseBrightnessCannotBeReadIsTaken() {
        XCTAssertEqual(self.firstTaken([nil]), 0.0)
    }
}
