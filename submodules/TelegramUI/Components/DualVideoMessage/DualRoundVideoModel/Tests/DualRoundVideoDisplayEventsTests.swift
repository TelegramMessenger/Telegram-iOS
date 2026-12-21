import XCTest
import CoreGraphics
@testable import DualRoundVideoModel

/// Received display metadata (layer 239) back into the playback model: the design's "Receiving"
/// (`docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`).
final class DualRoundVideoDisplayEventsTests: XCTestCase {
    private typealias Event = DualRoundVideoDisplayEvent
    private typealias Rect = DualRoundVideoDisplayRect

    private let main = Rect(x: 480, y: 480, w: 4800, h: 4800)
    private let secondary = Rect(x: 5987, y: 227, w: 2267, h: 2267)

    private struct Fixture {
        var name: String
        var metadata: DualRoundVideoMetadata
        var sides: DualRoundVideoSideTimeline
    }

    private static func sides(_ samples: [(Double, DualCameraPosition)]) -> DualRoundVideoSideTimeline {
        return DualRoundVideoSideTimeline(samples: samples.map { DualRoundVideoSideTimeline.Sample(time: $0.0, left: $0.1) })
    }

    /// The flips an animator plays for `inputs`, as the recorder logs them.
    private static func flips(initial: DualRoundVideoState, inputs: [DualRoundVideoTimedInput]) -> [ClosedRange<Double>] {
        let animator = DualRoundVideoLayoutAnimator(state: initial)
        var flips: [ClosedRange<Double>] = []
        for item in inputs.sorted(by: { $0.time < $1.time }) {
            if case let .setState(state, animated, direction) = item.input {
                if let transition = animator.setState(state, animated: animated, flipDirection: direction, at: item.time), transition.kind == .flip {
                    let start = item.time + transition.startDelay
                    flips.append(start ... start + DualRoundVideoLayoutAnimator.flipDuration)
                }
            } else {
                animator.apply(item.input, at: item.time)
            }
        }
        return flips
    }

    private static func metadata(initial: DualRoundVideoState, hadDual: Bool, duration: Double, inputs: [DualRoundVideoTimedInput]) -> DualRoundVideoMetadata {
        return DualRoundVideoMetadata(hadDual: hadDual, frame: .standard, duration: duration, initialState: initial, inputs: inputs, reactions: [], flips: self.flips(initial: initial, inputs: inputs))
    }

    /// A drag of the small circle along `path` (finger positions, square fractions), 60 moves a second from `start`,
    /// let go with `velocity`.
    private static func drag(from start: Double, duration: Double, velocity: CGPoint, path: (Double) -> CGPoint) -> [DualRoundVideoTimedInput] {
        var inputs: [DualRoundVideoTimedInput] = [DualRoundVideoTimedInput(time: start, input: .beginPipDrag)]
        let count = Int((duration * 60.0).rounded())
        for k in 0 ... count {
            let p = Double(k) / Double(count)
            inputs.append(DualRoundVideoTimedInput(time: start + duration * p, input: .updatePipDrag(center: path(p))))
        }
        inputs.append(DualRoundVideoTimedInput(time: start + duration, input: .endPipDrag(velocity: velocity)))
        return inputs
    }

    /// The design's worked example: the front camera big with the back one small, a swap at 2.0 (the file trades its
    /// sides at 2.1333), the heart at 3.0, a drag to the bottom left from 4.0 to 4.5, let go at the line's own speed.
    private static var workedExample: Fixture {
        let rest = DualRoundVideoLayout.pipCenter
        let target = CGPoint(x: 0.2, y: 0.8)
        var inputs: [DualRoundVideoTimedInput] = [
            DualRoundVideoTimedInput(time: 2.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 3.0, input: .setShape(.heart, animated: true))
        ]
        let velocity = CGPoint(x: (target.x - rest.x) / 0.5, y: (target.y - rest.y) / 0.5)
        inputs += self.drag(from: 4.0, duration: 0.5, velocity: velocity) { p in
            CGPoint(x: rest.x + (target.x - rest.x) * p, y: rest.y + (target.y - rest.y) * p)
        }
        return Fixture(name: "worked example", metadata: self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, duration: 6.0, inputs: inputs), sides: self.sides([(0.0, .front), (2.1333, .back)]))
    }

    /// One camera at a time, turned over twice.
    private static var flipsFixture: Fixture {
        let inputs: [DualRoundVideoTimedInput] = [
            DualRoundVideoTimedInput(time: 1.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 2.5, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: false), animated: true, flipDirection: nil))
        ]
        return Fixture(name: "flips", metadata: self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), hadDual: false, duration: 4.0, inputs: inputs), sides: self.sides([(0.0, .front), (1.2, .back), (2.7, .front)]))
    }

    /// A recording continued after a stop: the heart picked long before it began, a hexagon, then at the join (2.0)
    /// everything at rest in other places, then the small circle hidden.
    private static var continuedTake: Fixture {
        let inputs: [DualRoundVideoTimedInput] = [
            DualRoundVideoTimedInput(time: -2.0, input: .setShape(.heart, animated: true)),
            DualRoundVideoTimedInput(time: 1.0, input: .setShape(.hexagon, animated: true)),
            DualRoundVideoTimedInput(time: 2.0, input: .reset(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), shape: .squircle, corner: .bottomLeft)),
            DualRoundVideoTimedInput(time: 3.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: true, flipDirection: nil))
        ]
        return Fixture(name: "continued take", metadata: self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, duration: 4.0, inputs: inputs), sides: self.sides([(0.0, .front), (2.0, .back)]))
    }

    private func events(of fixture: Fixture) throws -> DualRoundVideoDisplayEvents {
        let list = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: fixture.metadata, sides: fixture.sides, timescale: 600), fixture.name)
        return DualRoundVideoDisplayEvents(events: list, frameWidth: fixture.metadata.frame.width, frameHeight: fixture.metadata.frame.height, duration: fixture.metadata.duration)
    }

    /// The decoded message names the camera big at the start `.back` (primary) and the other `.front`.
    private func relabel(_ camera: DualCameraPosition, startMain: DualCameraPosition) -> DualCameraPosition {
        return camera == startMain ? .back : .front
    }

    private func differences(_ a: DualRoundVideoLayout, _ b: DualRoundVideoLayout, startMain: DualCameraPosition) -> [String: CGFloat] {
        var result: [String: CGFloat] = [:]
        for camera in DualCameraPosition.allCases {
            let x = a[camera]
            let y = b[self.relabel(camera, startMain: startMain)]
            result["\(camera).x"] = abs(x.center.x - y.center.x)
            result["\(camera).y"] = abs(x.center.y - y.center.y)
            result["\(camera).scale"] = abs(x.scale - y.scale)
            result["\(camera).alpha"] = abs(x.alpha - y.alpha)
        }
        var shape: CGFloat = 0.0
        for (r, s) in zip(a.shape.radii, b.shape.radii) {
            shape = max(shape, CGFloat(abs(r - s)))
        }
        result["shape"] = shape
        result["flip"] = abs((a.stickerFlip?.progress ?? 0.0) - (b.stickerFlip?.progress ?? 0.0))
        return result
    }

    // MARK: - Round trips

    func testRoundTripLayouts() throws {
        for fixture in [Self.workedExample, Self.flipsFixture, Self.continuedTake] {
            let decoded = try XCTUnwrap(self.events(of: fixture).metadata(timescale: 600), fixture.name)
            let original = fixture.metadata.makeReplay()
            let replay = decoded.makeReplay()
            let startMain = original.layout(at: 0.0).back.scale > original.layout(at: 0.0).front.scale ? DualCameraPosition.back : .front
            let frame = 1.0 / 60.0
            var t = 0.0
            while t <= fixture.metadata.duration {
                let a = original.layout(at: t)
                let b = replay.layout(at: t)
                // What the original itself moves in a frame: a tick's rounding and a drag's one-frame lag stay within it.
                let motion = self.differences(original.layout(at: max(0.0, t - frame)), original.layout(at: t + frame), startMain: startMain).merging(self.differences(a, original.layout(at: t + frame), startMain: startMain), uniquingKeysWith: max)
                for (key, difference) in self.differences(a, b, startMain: startMain) {
                    let tolerance = 0.002 + 5.0 / 4800.0 + (motion[key] ?? 0.0) * 1.5
                    XCTAssertLessThanOrEqual(difference, tolerance, "\(fixture.name) at \(t): \(key)")
                }
                if let flip = a.stickerFlip, let other = b.stickerFlip {
                    XCTAssertEqual(self.relabel(flip.oldFace, startMain: startMain), other.oldFace, "\(fixture.name) at \(t)")
                    XCTAssertEqual(self.relabel(flip.newFace, startMain: startMain), other.newFace, "\(fixture.name) at \(t)")
                }
                t += 1.0 / 30.0
            }
        }
    }

    func testFlipsRebuilt() throws {
        for fixture in [Self.workedExample, Self.flipsFixture, Self.continuedTake] {
            let decoded = try XCTUnwrap(self.events(of: fixture).metadata(timescale: 600), fixture.name)
            XCTAssertEqual(decoded.flips.count, fixture.metadata.flips.count, fixture.name)
            for (a, b) in zip(fixture.metadata.flips, decoded.flips) {
                XCTAssertEqual(a.lowerBound, b.lowerBound, accuracy: 0.001, fixture.name)
                XCTAssertEqual(a.upperBound, b.upperBound, accuracy: 0.001, fixture.name)
            }
        }
        XCTAssertEqual(Self.flipsFixture.metadata.flips.count, 2)
    }

    func testSidesFromTrackMaps() throws {
        for fixture in [Self.workedExample, Self.flipsFixture, Self.continuedTake] {
            let startMain = fixture.metadata.initialState.mainCamera
            let decoded = try XCTUnwrap(self.events(of: fixture).sides(timescale: 600), fixture.name)
            XCTAssertEqual(decoded.samples.map(\.left), fixture.sides.samples.map { self.relabel($0.left, startMain: startMain) }, fixture.name)
            for (a, b) in zip(fixture.sides.samples, decoded.samples) {
                XCTAssertEqual(a.time, b.time, accuracy: 1.0 / 600.0, fixture.name)
            }
        }
    }

    /// Review Focus 2: a continued take's join is one reset, not changes that animate.
    func testMidResetIsOneReset() throws {
        let decoded = try XCTUnwrap(self.events(of: Self.continuedTake).metadata(timescale: 600))
        let atJoin = decoded.inputs.filter { abs($0.time - 2.0) < 0.002 }
        XCTAssertEqual(atJoin.count, 1, "\(atJoin)")
        guard case let .reset(state, shape, corner)? = atJoin.first?.input else {
            return XCTFail("\(atJoin)")
        }
        // The back camera of the recording is the one not big at the start: `.front` in the decoded message.
        XCTAssertEqual(state, DualRoundVideoState(mainCamera: .front, isDualEnabled: true))
        XCTAssertEqual(shape, .squircle)
        XCTAssertEqual(corner, .bottomLeft)
        let laterResets = decoded.inputs.filter { item in
            if case .reset = item.input {
                return item.time > 0.0
            }
            return false
        }
        XCTAssertEqual(laterResets.count, 1)
    }

    func testNoSigns() throws {
        var fixture = Self.workedExample
        fixture.metadata.reactions = [DualRoundVideoReaction(kind: .like, time: 1.0, position: CGPoint(x: 0.5, y: 0.5))]
        let decoded = try XCTUnwrap(self.events(of: fixture).metadata(timescale: 600))
        XCTAssertTrue(decoded.reactions.isEmpty)
    }

    func testStateAtStart() throws {
        let decoded = try XCTUnwrap(self.events(of: Self.continuedTake).metadata(timescale: 600))
        XCTAssertTrue(decoded.hadDual)
        XCTAssertEqual(decoded.frame, .standard)
        XCTAssertEqual(decoded.duration, 4.0)
        XCTAssertEqual(decoded.initialState, DualRoundVideoState(mainCamera: .back, isDualEnabled: true))
        XCTAssertEqual(decoded.makeReplay().layout(at: 0.0).shape, DualRoundVideoShape.heart.profile)
        let flips = try XCTUnwrap(self.events(of: Self.flipsFixture).metadata(timescale: 600))
        XCTAssertFalse(flips.hadDual)
    }

    // MARK: - The check

    func testCheckAcceptsOursWithItsFrame() throws {
        let events = try self.events(of: Self.workedExample)
        XCTAssertEqual(events.check(), .valid(.standard))
        XCTAssertEqual(events.plainRect, CGRect(x: 48.0, y: 48.0, width: 480.0, height: 480.0))
    }

    func testCheckRejects() throws {
        let valid = try self.events(of: Self.workedExample)
        func rejects(_ name: String, _ change: (inout DualRoundVideoDisplayEvents) -> Void) {
            var events = valid
            change(&events)
            if case .valid = events.check() {
                XCTFail("accepted: \(name)")
            }
            XCTAssertNil(events.metadata(timescale: 600), name)
        }
        rejects("no events") { $0.events = [] }
        rejects("no TrackMap first") { $0.events.removeFirst() }
        rejects("pts going back") { $0.events.append(Event(pts: 10, isInstant: false, data: .shape(.circle))) }
        rejects("a negative pts") { events in
            events.events.insert(Event(pts: -1, isInstant: true, data: .shape(.circle)), at: 1)
        }
        rejects("a rect outside the frame") { events in
            events.events[0] = Event(pts: 0, isInstant: true, data: .trackMap(primary: Rect(x: 8000, y: 480, w: 4800, h: 4800), secondary: self.secondary))
        }
        rejects("a rect with no size") { events in
            events.events[0] = Event(pts: 0, isInstant: true, data: .trackMap(primary: Rect(x: 480, y: 480, w: 0, h: 4800), secondary: self.secondary))
        }
        rejects("a PipMove far outside the reference rect") { events in
            events.events.append(Event(pts: 3600, isInstant: false, data: .pipMove(x: 20000, y: 0)))
        }
        rejects("1025 events") { events in
            let last = events.events.last?.pts ?? 0
            while events.events.count < 1025 {
                events.events.append(Event(pts: last, isInstant: false, data: .shape(.circle)))
            }
        }
        // The server's own example: a 640 px round video whose rect is the whole frame, no room around it.
        rejects("no room around the rect") { events in
            events.frameWidth = 640
            events.frameHeight = 640
            events.events = [
                Event(pts: 0, isInstant: true, data: .trackMap(primary: Rect(x: 0, y: 0, w: 6400, h: 6400), secondary: nil))
            ]
        }
    }

    /// Received times are untrusted, and so is the length the attribute gives. An event past the message's length, or
    /// past ten minutes whatever length it claims, leaves no timed layout (the message plays plain). Decoding, done for
    /// any caller, follows a drag a bounded number of times.
    func testFarTimesPlayPlain() throws {
        let start: [Event] = [
            Event(pts: 0, isInstant: true, data: .trackMap(primary: self.main, secondary: self.secondary)),
            Event(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true)),
            Event(pts: 0, isInstant: true, data: .shape(.circle)),
            Event(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false))
        ]
        func message(_ tail: [Event], duration: Double = 3.0) -> DualRoundVideoDisplayEvents {
            return DualRoundVideoDisplayEvents(events: start + tail, frameWidth: 848, frameHeight: 848, duration: duration)
        }
        func drag(_ from: Int64, _ to: Int64) -> [Event] {
            return [
                Event(pts: from, isInstant: false, data: .pipMove(x: 4000, y: 1500)),
                Event(pts: to, isInstant: false, data: .pipMove(x: 1500, y: 4000))
            ]
        }

        // A drag from 1 s to 2 s of a 3 s message plays.
        let within = message(drag(600, 1200))
        XCTAssertNotNil(within.metadata(timescale: 600))
        XCTAssertNotNil(within.sides(timescale: 600))

        // Its end at 5 s, past the 3 s message (and the second it may run over).
        let pastLength = message(drag(600, 3000))
        XCTAssertEqual(pastLength.check(), .valid(.standard), "the check has no timescale to see times by")
        XCTAssertNil(pastLength.metadata(timescale: 600))
        XCTAssertNil(pastLength.sides(timescale: 600))

        // A message that claims to be a billion seconds long, with a drag ending at 700 s.
        let claimed = message(drag(1, 700), duration: 1e9)
        XCTAssertNil(claimed.metadata(timescale: 1))
        XCTAssertNil(claimed.sides(timescale: 1))

        // Ticks that would overflow a count of drag steps.
        let far = message(drag(1, 9_000_000_000_000_000_000))
        XCTAssertNil(far.metadata(timescale: 30))
        XCTAssertNil(far.sides(timescale: 30))
        let decoded = DualRoundVideoDisplayDecoding.decode(far.events, space: self.main, timescale: 30.0)
        XCTAssertLessThanOrEqual(decoded.inputs.count, DualRoundVideoDisplayDecoding.maxDragSteps + far.events.count)
    }

    func testOneTrackPlaysOneCamera() throws {
        let events = DualRoundVideoDisplayEvents(events: [
            Event(pts: 0, isInstant: true, data: .trackMap(primary: self.main, secondary: nil)),
            Event(pts: 0, isInstant: true, data: .layout(swapped: false, pip: false)),
            Event(pts: 0, isInstant: true, data: .shape(.hexagon)),
            Event(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false))
        ], frameWidth: 848, frameHeight: 848, duration: 3.0)
        guard case let .valid(frame) = events.check() else {
            return XCTFail("\(events.check())")
        }
        XCTAssertEqual(frame.main, CGRect(x: 0.0, y: 0.0, width: 576.0, height: 576.0))
        let metadata = try XCTUnwrap(events.metadata(timescale: 600))
        XCTAssertFalse(metadata.hadDual)
        XCTAssertEqual(metadata.initialState, DualRoundVideoState(mainCamera: .back, isDualEnabled: false))
        XCTAssertEqual(events.sides(timescale: 600)?.samples, [DualRoundVideoSideTimeline.Sample(time: 0.0, left: .back)])
    }
}
