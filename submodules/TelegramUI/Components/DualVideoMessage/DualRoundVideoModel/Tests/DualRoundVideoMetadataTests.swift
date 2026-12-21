import XCTest
import CoreGraphics
import DualRoundVideoModel

final class DualRoundVideoMetadataTests: XCTestCase {
    private let initialState = DualRoundVideoState(mainCamera: .front, isDualEnabled: false)

    private func metadata(inputs: [DualRoundVideoTimedInput], reactions: [DualRoundVideoReaction] = [], flips: [ClosedRange<Double>] = [], duration: Double = 4.0) -> DualRoundVideoMetadata {
        return DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: duration, initialState: self.initialState, inputs: inputs, reactions: reactions, flips: flips)
    }

    func testRoundTrip() {
        let original = self.metadata(
            inputs: [
                DualRoundVideoTimedInput(time: -0.25, input: .setShape(.heart, animated: true)),
                DualRoundVideoTimedInput(time: 0.1, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
                DualRoundVideoTimedInput(time: 0.5, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: false), animated: true, flipDirection: CGPoint(x: 0.6, y: -0.8))),
                DualRoundVideoTimedInput(time: 1.0, input: .beginPipDrag),
                DualRoundVideoTimedInput(time: 1.1, input: .updatePipDrag(center: CGPoint(x: 0.25, y: 0.75))),
                DualRoundVideoTimedInput(time: 1.2, input: .endPipDrag(velocity: CGPoint(x: -2.5, y: 3.0))),
                DualRoundVideoTimedInput(time: 2.0, input: .reset(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), shape: .squircle, corner: .bottomLeft)),
                DualRoundVideoTimedInput(time: 2.5, input: .setShape(.hexagon, animated: false))
            ],
            reactions: [DualRoundVideoReaction(kind: DualRoundVideoReaction.Kind.allCases[0], time: 1.5, position: CGPoint(x: 0.3, y: 0.4))],
            flips: [0.5 ... 0.86]
        )
        XCTAssertEqual(DualRoundVideoMetadata.decodeIfSupported(original.encodedData()), original)
    }

    /// The signs the recorder looks for and offers, in the bar's order.
    func testOfferedSigns() {
        XCTAssertEqual(DualRoundVideoReaction.Kind.offered, [.like, .dislike, .peace, .rock, .ok, .wave, .heartHands, .pray, .laugh])
    }

    /// Messages recorded with 🤯 exist: the entry must decode, with its layout.
    func testEntryWithWowStillDecodes() {
        let original = self.metadata(
            inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setShape(.heart, animated: true))],
            reactions: [DualRoundVideoReaction(kind: .wow, time: 1.5, position: CGPoint(x: 0.3, y: 0.4))]
        )
        XCTAssertEqual(DualRoundVideoMetadata.decodeIfSupported(original.encodedData()), original)
    }

    func testDecodeRejectsUnknownVersionAndGarbage() {
        var newer = self.metadata(inputs: [])
        newer.version = 2
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(newer.encodedData()))
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(Data("garbage".utf8)))
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(Data()))
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(Data("{\"version\":1}".utf8)))
    }

    func testTrimShiftsTimesAndDropsPastEnd() {
        let kind = DualRoundVideoReaction.Kind.allCases[0]
        let original = self.metadata(
            inputs: [
                DualRoundVideoTimedInput(time: 0.5, input: .setShape(.heart, animated: true)),
                DualRoundVideoTimedInput(time: 3.0, input: .setShape(.hexagon, animated: true))
            ],
            reactions: [
                DualRoundVideoReaction(kind: kind, time: 0.2, position: CGPoint(x: 0.5, y: 0.5)),
                DualRoundVideoReaction(kind: kind, time: 2.0, position: CGPoint(x: 0.5, y: 0.5))
            ],
            flips: [2.4 ... 2.8]
        )
        let trimmed = original.trimmed(to: 1.0 ... 2.5)
        XCTAssertEqual(trimmed.inputs.map { $0.time }.count, 1)
        XCTAssertEqual(trimmed.inputs[0].time, -0.5, accuracy: 1e-12)
        XCTAssertEqual(trimmed.reactions.count, 1)
        XCTAssertEqual(trimmed.reactions[0].time, 1.0, accuracy: 1e-12)
        XCTAssertEqual(trimmed.flips.count, 1)
        XCTAssertEqual(trimmed.flips[0].lowerBound, 1.4, accuracy: 1e-12)
        XCTAssertEqual(trimmed.flips[0].upperBound, 1.5, accuracy: 1e-12)
        XCTAssertEqual(trimmed.duration, 1.5, accuracy: 1e-12)
    }

    func testTrimKeepsStateBeforeCut() {
        let original = self.metadata(inputs: [
            DualRoundVideoTimedInput(time: 0.2, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 0.8, input: .setShape(.heart, animated: true)),
            DualRoundVideoTimedInput(time: 0.95, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 1.6, input: .setShape(.hexagon, animated: true)),
            DualRoundVideoTimedInput(time: 2.2, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: nil))
        ])
        let trimmed = original.trimmed(to: 1.0 ... 2.5)
        let trimmedReplay = trimmed.makeReplay()
        let originalReplay = original.makeReplay()
        var t = 0.0
        while t < 1.5 {
            assertLayoutsEqual(trimmedReplay.layout(at: t), originalReplay.layout(at: t + 1.0), accuracy: 1e-6, "at \(t)")
            t += 1.0 / 60.0
        }
    }

    /// Parts recorded one after another (recording went on after a stop) joined into one file: each part replays at its
    /// offset as it did alone. A part after the first starts with a reset at its time 0 (the pipeline logs one at its
    /// first frame); its inputs from before that moment wait for it, and a part's inputs past the next part's start go.
    func testJoinPlaysEachPartAtItsOffset() {
        let kind = DualRoundVideoReaction.Kind.allCases[0]
        let part0 = self.metadata(
            inputs: [
                DualRoundVideoTimedInput(time: 0.2, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil)),
                DualRoundVideoTimedInput(time: 0.9, input: .setShape(.heart, animated: true)),
                DualRoundVideoTimedInput(time: 2.07, input: .setShape(.circle, animated: false))
            ],
            reactions: [DualRoundVideoReaction(kind: kind, time: 0.5, position: CGPoint(x: 0.5, y: 0.5))],
            flips: [1.0 ... 1.36],
            duration: 2.0
        )
        let part1 = DualRoundVideoMetadata(hadDual: false, frame: .standard, duration: 1.5, initialState: self.initialState, inputs: [
            DualRoundVideoTimedInput(time: -0.3, input: .setShape(.hexagon, animated: true)),
            DualRoundVideoTimedInput(time: 0.0, input: .reset(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), shape: .squircle, corner: .bottomLeft)),
            DualRoundVideoTimedInput(time: 0.6, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil))
        ], reactions: [DualRoundVideoReaction(kind: kind, time: 0.4, position: CGPoint(x: 0.3, y: 0.3))], flips: [0.1 ... 0.46])

        guard let joined = DualRoundVideoMetadata.joined([part0, part1], offsets: [0.0, 2.05]) else {
            XCTFail("no join")
            return
        }
        XCTAssertEqual(joined.duration, 3.55, accuracy: 1e-12)
        XCTAssertTrue(joined.hadDual)
        XCTAssertEqual(joined.frame, .standard)
        XCTAssertEqual(joined.initialState, self.initialState)
        XCTAssertEqual(joined.reactions.count, 2)
        XCTAssertEqual(joined.reactions[0].time, 0.5, accuracy: 1e-12)
        XCTAssertEqual(joined.reactions[1].time, 2.45, accuracy: 1e-12)
        XCTAssertEqual(joined.flips.count, 2)
        XCTAssertEqual(joined.flips[1].lowerBound, 2.15, accuracy: 1e-12)
        XCTAssertEqual(joined.flips[1].upperBound, 2.51, accuracy: 1e-12)

        let joinedReplay = joined.makeReplay()
        let replay0 = part0.makeReplay()
        let replay1 = part1.makeReplay()
        for i in 0 ..< 123 {
            let t = Double(i) / 60.0
            assertLayoutsEqual(joinedReplay.layout(at: t), replay0.layout(at: t), accuracy: 1e-6, "part 0 at \(t)")
        }
        for i in 0 ..< 90 {
            let t = Double(i) / 60.0
            assertLayoutsEqual(joinedReplay.layout(at: 2.05 + t), replay1.layout(at: t), accuracy: 1e-6, "part 1 at \(t)")
        }
    }

    func testJoinRejectsMismatchedOffsets() {
        XCTAssertNil(DualRoundVideoMetadata.joined([], offsets: []))
        XCTAssertNil(DualRoundVideoMetadata.joined([self.metadata(inputs: [])], offsets: []))
        XCTAssertNotNil(DualRoundVideoMetadata.joined([self.metadata(inputs: [])], offsets: [0.0]))
    }

    func testInitUsesCurrentVersionAndCanvasInset() {
        let metadata = self.metadata(inputs: [])
        XCTAssertEqual(metadata.version, 1)
        XCTAssertEqual(DualRoundVideoMetadata.currentVersion, 1)
        XCTAssertEqual(metadata.canvasInset, 0.1, accuracy: 1e-12)
        XCTAssertEqual(metadata.frame, .standard)
    }

    /// Revision 1 recorded `outputSide` and no frame geometry: such a message plays as a plain round video.
    func testRejectsMetadataWithoutFrameGeometry() throws {
        let current = self.metadata(inputs: [DualRoundVideoTimedInput(time: 0.1, input: .setShape(.heart, animated: true))])
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: current.encodedData()) as? [String: Any])
        XCTAssertNotNil(object["frame"])
        object["frame"] = nil
        object["outputSide"] = 576
        let revision1 = try JSONSerialization.data(withJSONObject: object)
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(revision1))
    }

    func testMetadataCarriesFrameGeometry() throws {
        let original = self.metadata(inputs: [DualRoundVideoTimedInput(time: 0.5, input: .setShape(.heart, animated: true))], flips: [1.0 ... 1.36], duration: 3.0)
        let decoded = try XCTUnwrap(DualRoundVideoMetadata.decodeIfSupported(original.encodedData()))
        XCTAssertEqual(decoded.frame, .standard)
        XCTAssertEqual(original.trimmed(to: 0.5 ... 2.0).frame, .standard)
        XCTAssertEqual(DualRoundVideoMetadata.joined([original, original], offsets: [0.0, 3.0])?.frame, .standard)

        // Another geometry round-trips as it is.
        let other = DualRoundVideoFrameGeometry(width: 640, height: 640, main: CGRect(x: 0, y: 0, width: 432, height: 432), secondary: CGRect(x: 432, y: 0, width: 208, height: 208))
        let custom = DualRoundVideoMetadata(hadDual: true, frame: other, duration: 1.0, initialState: self.initialState, inputs: [], reactions: [], flips: [])
        XCTAssertEqual(DualRoundVideoMetadata.decodeIfSupported(custom.encodedData())?.frame, other)
    }

    private func encoded(version: Int = 1, frame: DualRoundVideoFrameGeometry) -> Data {
        var value = DualRoundVideoMetadata(hadDual: true, frame: frame, duration: 2.0, initialState: self.initialState, inputs: [], reactions: [], flips: [])
        value.version = version
        return value.encodedData()
    }

    func testDecodeKeepsEveryFieldOfAValidEntry() throws {
        var original = self.metadata(
            inputs: [DualRoundVideoTimedInput(time: -0.1, input: .setShape(.heart, animated: true)), DualRoundVideoTimedInput(time: 1.0, input: .beginPipDrag)],
            reactions: [DualRoundVideoReaction(kind: DualRoundVideoReaction.Kind.allCases[0], time: 1.5, position: CGPoint(x: 0.3, y: 0.4))],
            flips: [0.5 ... 0.86],
            duration: 3.25
        )
        original.canvasInset = 12.5
        let data = try JSONEncoder().encode(original)
        let decoded = try XCTUnwrap(DualRoundVideoMetadata.decodeIfSupported(data))
        XCTAssertEqual(decoded.version, 1)
        XCTAssertEqual(decoded.canvasInset, 12.5)
        XCTAssertEqual(decoded.hadDual, true)
        XCTAssertEqual(decoded.frame, original.frame)
        XCTAssertEqual(decoded.duration, 3.25)
        XCTAssertEqual(decoded.initialState, original.initialState)
        XCTAssertEqual(decoded.inputs, original.inputs)
        XCTAssertEqual(decoded.reactions, original.reactions)
        XCTAssertEqual(decoded.flips, original.flips)
        XCTAssertEqual(decoded, original)
    }

    func testAFrameThatIsNotSaneDoesNotDecode() {
        let standard = DualRoundVideoFrameGeometry.standard
        XCTAssertNotNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: standard)))
        // The secondary side touching the right edge is inside.
        XCTAssertEqual(standard.secondary.maxX, CGFloat(standard.width))
        var zeroWidth = standard
        zeroWidth.width = 0
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: zeroWidth)))
        var zeroHeight = standard
        zeroHeight.height = 0
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: zeroHeight)))
        var emptyMain = standard
        emptyMain.main = CGRect(x: 0, y: 0, width: 0, height: 576)
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: emptyMain)))
        var emptySecondary = standard
        emptySecondary.secondary = .zero
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: emptySecondary)))
        var pastTheEdge = standard
        pastTheEdge.secondary = CGRect(x: 577, y: 0, width: 272, height: 272)
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: pastTheEdge)))
        var negative = standard
        negative.main = CGRect(x: -1, y: 0, width: 576, height: 576)
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: negative)))
        var tooTall = standard
        tooTall.main = CGRect(x: 0, y: 0, width: 576, height: 849)
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(frame: tooTall)))
    }

    func testANewerVersionWithASaneFrameDoesNotDecode() {
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(version: 2, frame: .standard)))
        XCTAssertNil(DualRoundVideoMetadata.decodeIfSupported(self.encoded(version: 0, frame: .standard)))
    }
}
