import XCTest
import CoreGraphics
@testable import DualRoundVideoModel

/// The parts of the file's frame a picture of the whole frame is cut to. The server makes a dual message's thumbnails
/// from its file's first frame (both sides on white), not from the drawn start the sender uploads: a preview of the
/// message at its start is that frame's part whose camera is in the big circle, over the canvas around its circle.
final class DualRoundVideoStartPictureTests: XCTestCase {
    private typealias Event = DualRoundVideoDisplayEvent
    private typealias Rect = DualRoundVideoDisplayRect

    /// The recorder's rects (tenths of a pixel of the 848 frame): the main side's circle and the secondary side's.
    private let main = Rect(x: 480, y: 480, w: 4800, h: 4800)
    private let secondary = Rect(x: 5987, y: 227, w: 2267, h: 2267)

    private func events(primary: Rect, secondary: Rect?, swapped: Bool, tail: [Event] = []) -> DualRoundVideoDisplayEvents {
        return DualRoundVideoDisplayEvents(events: [
            Event(pts: 0, isInstant: true, data: .trackMap(primary: primary, secondary: secondary)),
            Event(pts: 0, isInstant: true, data: .layout(swapped: swapped, pip: secondary != nil)),
            Event(pts: 0, isInstant: true, data: .shape(.heart)),
            Event(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false))
        ] + tail, frameWidth: 848, frameHeight: 848, duration: 3.0)
    }

    private func assertRect(_ rect: CGRect, _ expected: CGRect, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.minX, expected.minX, accuracy: 0.0005, message, file: file, line: line)
        XCTAssertEqual(rect.minY, expected.minY, accuracy: 0.0005, message, file: file, line: line)
        XCTAssertEqual(rect.width, expected.width, accuracy: 0.0005, message, file: file, line: line)
        XCTAssertEqual(rect.height, expected.height, accuracy: 0.0005, message, file: file, line: line)
    }

    private let mainSide = CGRect(x: 0.0, y: 0.0, width: 576.0 / 848.0, height: 576.0 / 848.0)
    private let secondarySide = CGRect(x: 576.0 / 848.0, y: 0.0, width: 272.0 / 848.0, height: 272.0 / 848.0)

    func testTheStartsLargePictureIsTheMainSideOverItsCanvas() {
        let layout = DualRoundVideoMessageLayout.events(self.events(primary: self.main, secondary: self.secondary, swapped: false))
        self.assertRect(layout.startPictureContentsRect, self.mainSide, "the main side, its circle with the margin around it")
        self.assertRect(layout.plainContentsRect, CGRect(x: 48.0 / 848.0, y: 48.0 / 848.0, width: 480.0 / 848.0, height: 480.0 / 848.0), "the circle alone")
    }

    /// Swapped at the start: the secondary camera is in the big circle, and its picture is the secondary side's.
    func testASwappedStartsLargePictureIsTheSecondarySide() {
        let layout = DualRoundVideoMessageLayout.events(self.events(primary: self.main, secondary: self.secondary, swapped: true))
        self.assertRect(layout.startPictureContentsRect, self.secondarySide, "swapped")
    }

    /// The file has traded its sides at the start: the primary camera (in the big circle) is on the secondary side.
    func testATradedStartsLargePictureIsTheSecondarySide() {
        let layout = DualRoundVideoMessageLayout.events(self.events(primary: self.secondary, secondary: self.main, swapped: false))
        self.assertRect(layout.startPictureContentsRect, self.secondarySide, "traded")
        let swapped = DualRoundVideoMessageLayout.events(self.events(primary: self.secondary, secondary: self.main, swapped: true))
        self.assertRect(swapped.startPictureContentsRect, self.mainSide, "traded and swapped")
    }

    func testAnEntrysLargePictureIsItsMainSide() {
        let metadata = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])
        self.assertRect(DualRoundVideoMessageLayout.recorded(metadata).startPictureContentsRect, self.mainSide, "an entry")
    }

    /// The small circle's picture is the other camera's side, wherever the swap and the traded sides put it, over the
    /// circle grown by the margin the side keeps around it.
    func testTheStartsSmallPictureIsTheOtherSideOverItsCircle() throws {
        let cases: [(primary: Rect, secondary: Rect, swapped: Bool, side: CGRect, name: String)] = [
            (self.main, self.secondary, false, self.secondarySide, "as recorded"),
            (self.main, self.secondary, true, self.mainSide, "swapped"),
            (self.secondary, self.main, false, self.mainSide, "traded"),
            (self.secondary, self.main, true, self.secondarySide, "traded and swapped")
        ]
        for value in cases {
            let layout = DualRoundVideoMessageLayout.events(self.events(primary: value.primary, secondary: value.secondary, swapped: value.swapped))
            let small = try XCTUnwrap(layout.startSmallPicture, value.name)
            self.assertRect(small.contentsRect, value.side, value.name)
            let circle = try XCTUnwrap(layout.startSmallOutline(inCanvas: CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)), value.name).boundingBoxOfPath
            self.assertRect(small.canvasRect, circle.insetBy(dx: -circle.width * 0.1, dy: -circle.height * 0.1), "\(value.name): over its circle")
        }
    }

    func testOneCameraHasNoSmallPicture() throws {
        XCTAssertNil(DualRoundVideoMessageLayout.events(self.events(primary: self.main, secondary: nil, swapped: false)).startSmallPicture, "one camera")
        let failed = try XCTUnwrap(DualRoundVideoMessageLayout.failing(self.events(primary: self.main, secondary: self.secondary, swapped: false, tail: [Event(pts: 0, isInstant: false, data: .pipMove(x: 20000, y: 0))])))
        XCTAssertNil(failed.startSmallPicture, "played plain")
    }

    /// Failed events play their first TrackMap's primary rect plain; a preview over the canvas shows that rect's canvas,
    /// only as far as the frame goes.
    func testFailedEventsCutToTheirPrimaryRect() throws {
        let failed = try XCTUnwrap(DualRoundVideoMessageLayout.failing(self.events(primary: self.main, secondary: self.secondary, swapped: false, tail: [Event(pts: 0, isInstant: false, data: .pipMove(x: 20000, y: 0))])))
        XCTAssertTrue(failed.playsPlain)
        self.assertRect(failed.startPictureContentsRect, self.mainSide, "the canvas around the primary rect")
        self.assertRect(failed.plainContentsRect, CGRect(x: 48.0 / 848.0, y: 48.0 / 848.0, width: 480.0 / 848.0, height: 480.0 / 848.0), "the primary rect")

        let atTheEdge = try XCTUnwrap(DualRoundVideoMessageLayout.failing(self.events(primary: Rect(x: 0, y: 0, w: 4800, h: 4800), secondary: nil, swapped: false, tail: [Event(pts: 0, isInstant: false, data: .pipMove(x: 20000, y: 0))])))
        self.assertRect(atTheEdge.startPictureContentsRect, CGRect(x: 0.0, y: 0.0, width: 528.0 / 848.0, height: 528.0 / 848.0), "cut at the frame's edge")
    }
}
