import XCTest
import CoreGraphics
import DualRoundVideoModel

/// The side-by-side file's geometry and the side track's timeline: which camera is on the left at a frame's time.
final class DualRoundVideoSideTimelineTests: XCTestCase {
    func testStandardGeometry() throws {
        let geometry = DualRoundVideoFrameGeometry.standard
        XCTAssertEqual(geometry.width, 848)
        XCTAssertEqual(geometry.height, 848, "square: the server keeps round_message only for a square video")
        XCTAssertEqual(geometry.rect(of: .main), CGRect(x: 0, y: 0, width: 576, height: 576))
        XCTAssertEqual(geometry.rect(of: .secondary), CGRect(x: 576, y: 0, width: 272, height: 272))
        XCTAssertEqual(DualRoundVideoFrameGeometry.secondarySide, 272)
        Self.assertEqual(geometry.contentsRect(of: .main), CGRect(x: 0, y: 0, width: 576.0 / 848.0, height: 576.0 / 848.0))
        Self.assertEqual(geometry.contentsRect(of: .secondary), CGRect(x: 576.0 / 848.0, y: 0, width: 272.0 / 848.0, height: 272.0 / 848.0))
        let decoded = try JSONDecoder().decode(DualRoundVideoFrameGeometry.self, from: JSONEncoder().encode(geometry))
        XCTAssertEqual(decoded, geometry)
    }

    func testLeftIsLastSampleAtOrBefore() {
        let timeline = DualRoundVideoSideTimeline(samples: [.init(time: 0, left: .front), .init(time: 1.0, left: .back)])
        XCTAssertEqual(timeline.left(at: 0.99), .front)
        XCTAssertEqual(timeline.left(at: 1.0), .back)
        XCTAssertEqual(timeline.left(at: 0.997), .back, "within the timescale rounding tolerance")
        XCTAssertEqual(timeline.left(at: 5), .back)
    }

    func testBeforeFirstSampleIsFirst() {
        let timeline = DualRoundVideoSideTimeline(samples: [.init(time: 0.0333, left: .back)])
        XCTAssertEqual(timeline.left(at: 0), .back)
        XCTAssertNil(DualRoundVideoSideTimeline(samples: []).left(at: 0))
    }

    func testPayloadRoundTrip() {
        for camera in DualCameraPosition.allCases {
            XCTAssertEqual(DualRoundVideoSideTimeline.decode(DualRoundVideoSideTimeline.encode(camera)), camera)
        }
        XCTAssertEqual(DualRoundVideoSideTimeline.encode(.front), "front")
        XCTAssertEqual(DualRoundVideoSideTimeline.encode(.back), "back")
        XCTAssertNil(DualRoundVideoSideTimeline.decode("x"))
    }

    private static func assertEqual(_ lhs: CGRect, _ rhs: CGRect, file: StaticString = #filePath, line: UInt = #line) {
        let accuracy: CGFloat = 1e-9
        XCTAssertEqual(lhs.minX, rhs.minX, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(lhs.minY, rhs.minY, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(lhs.width, rhs.width, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(lhs.height, rhs.height, accuracy: accuracy, file: file, line: line)
    }
}
