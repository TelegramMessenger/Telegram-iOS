import XCTest
import CoreGraphics
import DualRoundVideoModel

/// Every item's centre, scale, stretch, alpha and rotation, the sticker flip's progress and the shape's radii within
/// `accuracy` (of the square's side); stacking orders exactly.
func assertLayoutsEqual(_ a: DualRoundVideoLayout, _ b: DualRoundVideoLayout, accuracy: CGFloat, _ message: @autoclosure () -> String = "", file: StaticString = #filePath, line: UInt = #line) {
    func items(_ x: DualRoundVideoItemLayout, _ y: DualRoundVideoItemLayout, _ name: String) {
        XCTAssertEqual(x.center.x, y.center.x, accuracy: accuracy, "\(name) center.x \(message())", file: file, line: line)
        XCTAssertEqual(x.center.y, y.center.y, accuracy: accuracy, "\(name) center.y \(message())", file: file, line: line)
        XCTAssertEqual(x.scale, y.scale, accuracy: accuracy, "\(name) scale \(message())", file: file, line: line)
        XCTAssertEqual(x.stretch, y.stretch, accuracy: accuracy, "\(name) stretch \(message())", file: file, line: line)
        XCTAssertEqual(x.alpha, y.alpha, accuracy: accuracy, "\(name) alpha \(message())", file: file, line: line)
        XCTAssertEqual(x.rotationY, y.rotationY, accuracy: accuracy, "\(name) rotationY \(message())", file: file, line: line)
        XCTAssertEqual(x.zIndex, y.zIndex, "\(name) zIndex \(message())", file: file, line: line)
    }
    items(a.back, b.back, "back")
    items(a.front, b.front, "front")
    items(a.ring, b.ring, "ring")
    XCTAssertEqual(a.stickerFlip == nil, b.stickerFlip == nil, "stickerFlip presence \(message())", file: file, line: line)
    if let x = a.stickerFlip, let y = b.stickerFlip {
        XCTAssertEqual(x.progress, y.progress, accuracy: accuracy, "stickerFlip progress \(message())", file: file, line: line)
        XCTAssertEqual(x.oldFace, y.oldFace, "stickerFlip oldFace \(message())", file: file, line: line)
        XCTAssertEqual(x.direction.x, y.direction.x, accuracy: accuracy, "stickerFlip direction \(message())", file: file, line: line)
        XCTAssertEqual(x.direction.y, y.direction.y, accuracy: accuracy, "stickerFlip direction \(message())", file: file, line: line)
    }
    XCTAssertEqual(a.shape.radii.count, b.shape.radii.count, "shape samples \(message())", file: file, line: line)
    let worst = zip(a.shape.radii, b.shape.radii).map { abs($0 - $1) }.max() ?? 0.0
    XCTAssertLessThanOrEqual(CGFloat(worst), accuracy, "shape radii \(message())", file: file, line: line)
}

/// A recorded session: a live animator driven at host times, sampled every 1/240 s as it runs (it prunes its
/// history, so it cannot be asked about the past afterwards), its inputs logged by a recorder.
private final class LiveSession {
    let animator: DualRoundVideoLayoutAnimator
    let recorder: DualRoundVideoInputRecorder
    var state: DualRoundVideoState
    /// Host time → the live layout then.
    var samples: [(host: Double, layout: DualRoundVideoLayout)] = []
    private var nextSample: Int
    private let sampleOrigin: Double
    private(set) var now: Double
    var sampling = true

    init(state: DualRoundVideoState, start: Double) {
        self.state = state
        self.animator = DualRoundVideoLayoutAnimator(state: state)
        self.recorder = DualRoundVideoInputRecorder(initialState: state)
        self.sampleOrigin = start
        self.nextSample = 0
        self.now = start
        let recorder = self.recorder
        self.animator.inputObserver = { input, time in
            recorder.record(input, at: time)
        }
    }

    /// Samples every grid time before `time`, then moves the clock there (inputs at `time` come after).
    func advance(to time: Double) {
        while true {
            let t = self.sampleOrigin + Double(self.nextSample) / 240.0
            if t >= time {
                break
            }
            if self.sampling {
                self.samples.append((t, self.animator.layout(at: t)))
            }
            self.nextSample += 1
        }
        self.now = time
    }

    /// One random user action at the current time: dual on/off, a swap or a button flip, a swipe flip, a shape
    /// pick, or a PiP drag with 60 Hz moves and a throw.
    func randomAction(using rng: inout SeededGenerator) {
        switch Int.random(in: 0 ..< 6, using: &rng) {
        case 0:
            self.state.isDualEnabled.toggle()
            _ = self.animator.setState(self.state, animated: true, at: self.now)
        case 1:
            self.state.mainCamera = self.state.mainCamera.other
            _ = self.animator.setState(self.state, animated: true, at: self.now)
        case 2:
            self.state.mainCamera = self.state.mainCamera.other
            let angle = Double.random(in: 0.0 ..< 2.0 * .pi, using: &rng)
            _ = self.animator.setState(self.state, animated: true, flipDirection: CGPoint(x: cos(angle), y: sin(angle)), at: self.now)
        case 3:
            let shape = DualRoundVideoShape.allCases[Int.random(in: 0 ..< DualRoundVideoShape.allCases.count, using: &rng)]
            self.animator.setShape(shape, animated: true, at: self.now)
        default:
            if self.animator.beginPipDrag(at: self.now) != nil {
                for _ in 0 ..< Int.random(in: 3 ... 20, using: &rng) {
                    self.advance(to: self.now + 1.0 / 60.0)
                    self.animator.updatePipDrag(center: CGPoint(x: CGFloat.random(in: -0.1 ... 1.1, using: &rng), y: CGFloat.random(in: -0.1 ... 1.1, using: &rng)), at: self.now)
                }
                self.advance(to: self.now + 1.0 / 60.0)
                self.animator.endPipDrag(velocity: CGPoint(x: CGFloat.random(in: -6 ... 6, using: &rng), y: CGFloat.random(in: -6 ... 6, using: &rng)), at: self.now)
            }
        }
    }
}

final class DualRoundVideoReplayTests: XCTestCase {
    func testReplayMatchesLiveAnimatorAtEveryFrame() {
        var rng = SeededGenerator(state: 7)
        for run in 0 ..< 6 {
            let session = LiveSession(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: run % 2 == 0), start: 100.0)
            session.recorder.beginSegment(at: 100.0, fileOffset: 0.0)
            for _ in 0 ..< 14 {
                session.advance(to: session.now + Double.random(in: 0.03 ... 0.4, using: &rng))
                session.randomAction(using: &rng)
            }
            session.advance(to: session.now + 1.5)
            session.recorder.endSegment(at: session.now)

            let replay = DualRoundVideoLayoutReplay(initialState: session.recorder.initialState, inputs: session.recorder.inputs)
            for sample in session.samples {
                let fileTime = sample.host - 100.0
                assertLayoutsEqual(replay.layout(at: fileTime), sample.layout, accuracy: 1e-6, "run \(run) at \(fileTime)")
            }
        }
    }

    func testBackwardSeekMatchesFreshReplay() {
        var rng = SeededGenerator(state: 11)
        let session = LiveSession(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), start: 50.0)
        session.recorder.beginSegment(at: 50.0, fileOffset: 0.0)
        for _ in 0 ..< 20 {
            session.advance(to: session.now + Double.random(in: 0.1 ... 0.4, using: &rng))
            session.randomAction(using: &rng)
        }
        session.recorder.endSegment(at: session.now)

        let replay = DualRoundVideoLayoutReplay(initialState: session.recorder.initialState, inputs: session.recorder.inputs)
        _ = replay.layout(at: 5.0)
        XCTAssertEqual(replay.layout(at: 1.0), DualRoundVideoLayoutReplay(initialState: session.recorder.initialState, inputs: session.recorder.inputs).layout(at: 1.0))
    }

    func testInputsBeforeFirstSegmentHaveNegativeTimes() {
        let recorder = DualRoundVideoInputRecorder(initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        recorder.record(.setShape(.heart, animated: true), at: 9.0)
        recorder.beginSegment(at: 10.0, fileOffset: 0.0)
        XCTAssertEqual(recorder.inputs.count, 1)
        XCTAssertEqual(recorder.inputs.first?.time ?? 0.0, -1.0, accuracy: 1e-12)
        XCTAssertEqual(recorder.inputs.first?.input, .setShape(.heart, animated: true))
    }

    func testGapInputsAreStampedAtNextSegmentStart() {
        let recorder = DualRoundVideoInputRecorder(initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        recorder.beginSegment(at: 10.0, fileOffset: 0.0)
        recorder.record(.setShape(.hexagon, animated: true), at: 11.0)
        recorder.endSegment(at: 12.0)
        recorder.record(.setShape(.heart, animated: true), at: 13.0)
        recorder.record(.setShape(.squircle, animated: true), at: 14.0)
        recorder.beginSegment(at: 15.0, fileOffset: 2.0)
        recorder.record(.setShape(.circle, animated: true), at: 15.5)
        XCTAssertEqual(recorder.inputs.map { $0.time }, [1.0, 2.0, 2.0, 2.5])
        XCTAssertEqual(recorder.inputs.map { $0.input }, [.setShape(.hexagon, animated: true), .setShape(.heart, animated: true), .setShape(.squircle, animated: true), .setShape(.circle, animated: true)])
    }

    func testInputsAfterLastSegmentAreDropped() {
        let recorder = DualRoundVideoInputRecorder(initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: false))
        recorder.beginSegment(at: 10.0, fileOffset: 0.0)
        recorder.endSegment(at: 12.0)
        recorder.record(.setShape(.heart, animated: true), at: 13.0)
        XCTAssertTrue(recorder.inputs.isEmpty)
    }

    func testSegmentsWithResetReplayLive() {
        var rng = SeededGenerator(state: 3)
        let session = LiveSession(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), start: 100.0)
        // Segment 1: 100…102 → file 0…2, with a swap started 0.1 s before it stops.
        session.recorder.beginSegment(at: 100.0, fileOffset: 0.0)
        for _ in 0 ..< 6 {
            session.advance(to: session.now + Double.random(in: 0.05 ... 0.2, using: &rng))
            session.randomAction(using: &rng)
        }
        XCTAssertLessThan(session.now, 101.9)
        session.advance(to: 101.9)
        session.state = DualRoundVideoState(mainCamera: session.state.mainCamera.other, isDualEnabled: true)
        _ = session.animator.setState(session.state, animated: true, at: 101.9)
        session.advance(to: 102.0)
        session.recorder.endSegment(at: 102.0)
        let firstSegment = session.samples

        // The gap: the live animator runs on, nothing is written.
        session.sampling = false
        session.advance(to: 105.0)
        session.sampling = true
        session.samples = []

        // Segment 2: 105… → file 2…, starting from rest.
        session.recorder.beginSegment(at: 105.0, fileOffset: 2.0)
        session.animator.reset(to: session.animator.currentState, shape: session.animator.currentShape, corner: session.animator.pipCorner, at: 105.0)
        for _ in 0 ..< 6 {
            session.advance(to: session.now + Double.random(in: 0.05 ... 0.3, using: &rng))
            session.randomAction(using: &rng)
        }
        session.advance(to: session.now + 1.0)
        session.recorder.endSegment(at: session.now)

        let replay = DualRoundVideoLayoutReplay(initialState: session.recorder.initialState, inputs: session.recorder.inputs)
        for sample in firstSegment {
            assertLayoutsEqual(replay.layout(at: sample.host - 100.0), sample.layout, accuracy: 1e-6, "segment 1 at \(sample.host)")
        }
        for sample in session.samples {
            assertLayoutsEqual(replay.layout(at: sample.host - 105.0 + 2.0), sample.layout, accuracy: 1e-6, "segment 2 at \(sample.host)")
        }
    }
}
