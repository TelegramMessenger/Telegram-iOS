import XCTest
import UIKit
import TelegramPresentationData
@testable import MediaScrubberComponent

// Dragging the trimmed selection (the zone between the handles) along the strip. The editor feeds every
// intermediate trim range straight back into the trim view (`trackTrimUpdated` → player state → `update`), so the
// drag must be measured from where the selection was when the finger went down, not from its current position.
final class TrimViewZoneDragTests: XCTestCase {
    // 300 pt between the handles' centres over 30 s: 0.1 s per point.
    private let scrubberSize = CGSize(width: 314.0, height: 39.0)
    private let duration: Double = 30.0

    private final class Harness {
        let trimView = TrimView(frame: .zero)
        let scrubberSize: CGSize
        let duration: Double
        var range: (start: Double, end: Double)
        private(set) var leftHandleFrame: CGRect = .zero

        init(scrubberSize: CGSize, frameWidth: CGFloat? = nil, duration: Double, start: Double, end: Double) {
            self.scrubberSize = scrubberSize
            self.duration = duration
            self.range = (start, end)
            self.trimView.frame = CGRect(origin: .zero, size: CGSize(width: frameWidth ?? scrubberSize.width, height: scrubberSize.height))
            self.trimView.trimUpdated = { [unowned self] start, end, _, _ in
                self.range = (start, end)
                self.layout()
            }
            self.layout()
        }

        func layout() {
            let (leftHandleFrame, _) = self.trimView.update(
                style: .editor,
                theme: defaultDarkColorPresentationTheme,
                visualInsets: .zero,
                scrubberSize: self.scrubberSize,
                duration: self.duration,
                startPosition: self.range.start,
                endPosition: self.range.end,
                position: self.range.start,
                minDuration: 1.0,
                maxDuration: self.duration,
                transition: .immediate
            )
            self.leftHandleFrame = leftHandleFrame
        }

        func drag(from x: CGFloat, through xs: [CGFloat]) {
            self.trimView.handleZoneDrag(state: .began, location: CGPoint(x: x, y: 20.0))
            for x in xs {
                self.trimView.handleZoneDrag(state: .changed, location: CGPoint(x: x, y: 20.0))
            }
        }
    }

    func testSelectionFollowsFingerAcrossSeveralMoves() {
        let harness = Harness(scrubberSize: self.scrubberSize, duration: self.duration, start: 10.0, end: 15.0)
        let initialHandleX = harness.leftHandleFrame.minX

        harness.drag(from: 150.0, through: [160.0, 170.0, 180.0])

        XCTAssertEqual(harness.range.start, 13.0, accuracy: 0.0001)
        XCTAssertEqual(harness.range.end, 18.0, accuracy: 0.0001)
        XCTAssertEqual(harness.leftHandleFrame.minX - initialHandleX, 30.0, accuracy: 1.0)
    }

    func testRepeatedSameLocationDoesNotMoveSelectionFurther() {
        let harness = Harness(scrubberSize: self.scrubberSize, duration: self.duration, start: 10.0, end: 15.0)

        harness.drag(from: 150.0, through: [140.0, 140.0, 140.0, 140.0])

        XCTAssertEqual(harness.range.start, 9.0, accuracy: 0.0001)
        XCTAssertEqual(harness.range.end, 14.0, accuracy: 0.0001)
    }

    func testSelectionIsClampedAtStripEnds() {
        let harness = Harness(scrubberSize: self.scrubberSize, duration: self.duration, start: 10.0, end: 15.0)

        harness.drag(from: 150.0, through: [200.0, 400.0])
        XCTAssertEqual(harness.range.start, 25.0, accuracy: 0.0001)
        XCTAssertEqual(harness.range.end, 30.0, accuracy: 0.0001)

        harness.trimView.handleZoneDrag(state: .changed, location: CGPoint(x: -200.0, y: 20.0))
        XCTAssertEqual(harness.range.start, 0.0, accuracy: 0.0001)
        XCTAssertEqual(harness.range.end, 5.0, accuracy: 0.0001)

        // Coming back from past the end follows the finger again from the same anchor.
        harness.trimView.handleZoneDrag(state: .changed, location: CGPoint(x: 120.0, y: 20.0))
        XCTAssertEqual(harness.range.start, 7.0, accuracy: 0.0001)
        XCTAssertEqual(harness.range.end, 12.0, accuracy: 0.0001)
    }

    // An audio track (or a collage's) lays its handles out over the whole track, wider than the trim view's frame:
    // the drag maps over the same width, so the handles still move with the finger.
    func testSelectionFollowsFingerOnTrackWiderThanFrame() {
        let harness = Harness(scrubberSize: CGSize(width: 614.0, height: 39.0), frameWidth: 314.0, duration: 60.0, start: 10.0, end: 15.0)
        let initialHandleX = harness.leftHandleFrame.minX

        harness.drag(from: 150.0, through: [165.0, 180.0])

        XCTAssertEqual(harness.range.start, 13.0, accuracy: 0.0001)
        XCTAssertEqual(harness.leftHandleFrame.minX - initialHandleX, 30.0, accuracy: 1.0)
    }

    func testEndingTheDragReportsTheFinalRange() {
        let harness = Harness(scrubberSize: self.scrubberSize, duration: self.duration, start: 10.0, end: 15.0)
        var reported: (Double, Double, Bool)?
        harness.trimView.trimUpdated = { [unowned harness] start, end, _, done in
            harness.range = (start, end)
            harness.layout()
            reported = (start, end, done)
        }

        harness.drag(from: 150.0, through: [160.0, 170.0])
        harness.trimView.handleZoneDrag(state: .ended, location: CGPoint(x: 170.0, y: 20.0))

        XCTAssertEqual(reported?.0 ?? -1.0, 12.0, accuracy: 0.0001)
        XCTAssertEqual(reported?.1 ?? -1.0, 17.0, accuracy: 0.0001)
        XCTAssertEqual(reported?.2, true)
    }
}
