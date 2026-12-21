import XCTest
import CoreGraphics
@testable import DualRoundVideoModel

/// A recording's layout as the server's display metadata events (layer 239): the design's "What the events mean" and
/// "Sending" (`docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`).
final class DualRoundVideoDisplayEncodingTests: XCTestCase {
    private typealias Event = DualRoundVideoDisplayEvent
    private typealias Rect = DualRoundVideoDisplayRect

    private let main = DualRoundVideoDisplayRect(x: 480, y: 480, w: 4800, h: 4800)
    private let secondary = DualRoundVideoDisplayRect(x: 5987, y: 227, w: 2267, h: 2267)

    private func metadata(initial: DualRoundVideoState, hadDual: Bool, duration: Double = 6.0, inputs: [DualRoundVideoTimedInput], flips: [ClosedRange<Double>] = []) -> DualRoundVideoMetadata {
        return DualRoundVideoMetadata(hadDual: hadDual, frame: .standard, duration: duration, initialState: initial, inputs: inputs, reactions: [], flips: flips)
    }

    private func sides(_ samples: [(Double, DualCameraPosition)]) -> DualRoundVideoSideTimeline {
        return DualRoundVideoSideTimeline(samples: samples.map { DualRoundVideoSideTimeline.Sample(time: $0.0, left: $0.1) })
    }

    /// A drag of the small circle from where it rests along `path` (finger positions, square fractions), one move every
    /// `1 / rate` s from `start`, let go with `velocity` (or not let go at all).
    private func drag(from start: Double, duration: Double, rate: Double, velocity: CGPoint?, path: (Double) -> CGPoint) -> [DualRoundVideoTimedInput] {
        var inputs: [DualRoundVideoTimedInput] = [DualRoundVideoTimedInput(time: start, input: .beginPipDrag)]
        let count = Int((duration * rate).rounded())
        for k in 0 ... count {
            let p = Double(k) / Double(count)
            inputs.append(DualRoundVideoTimedInput(time: start + duration * p, input: .updatePipDrag(center: path(p))))
        }
        if let velocity {
            inputs.append(DualRoundVideoTimedInput(time: start + duration, input: .endPipDrag(velocity: velocity)))
        }
        return inputs
    }

    private func isMove(_ event: Event) -> Bool {
        if case .pipMove = event.data {
            return true
        }
        return false
    }

    private func isTrackMap(_ event: Event) -> Bool {
        if case .trackMap = event.data {
            return true
        }
        return false
    }

    private func pts(_ seconds: Double) -> Int64 {
        return Int64((seconds * 600.0).rounded())
    }

    private var rest: CGPoint {
        return DualRoundVideoLayout.pipCenter
    }

    /// The small circle's resting place in tenths of a pixel of the main rect.
    private var restMove: Event.Data {
        return .pipMove(x: Int32((480.0 + self.rest.x * 4800.0).rounded()), y: Int32((480.0 + self.rest.y * 4800.0).rounded()))
    }

    // MARK: - The design's worked example

    func testWorkedExample() throws {
        let rest = self.rest
        var inputs: [DualRoundVideoTimedInput] = [
            DualRoundVideoTimedInput(time: 2.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 3.0, input: .setShape(.heart, animated: true))
        ]
        inputs += self.drag(from: 4.0, duration: 0.5, rate: 60.0, velocity: CGPoint(x: -0.5, y: 0.5)) { p in
            CGPoint(x: rest.x + (0.2 - rest.x) * p, y: rest.y + (0.8 - rest.y) * p)
        }
        let metadata = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, inputs: inputs)
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: self.sides([(0.0, .front), (2.1333, .back)]), timescale: 600))

        XCTAssertEqual(Array(events.prefix(4)), [
            Event(pts: 0, isInstant: true, data: .trackMap(primary: self.main, secondary: self.secondary)),
            Event(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true)),
            Event(pts: 0, isInstant: true, data: .shape(.circle)),
            Event(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false))
        ])
        let later = Array(events.dropFirst(4))
        XCTAssertEqual(later[0], Event(pts: 1200, isInstant: false, data: .layout(swapped: true, pip: true)))
        XCTAssertEqual(later[1], Event(pts: 1280, isInstant: true, data: .trackMap(primary: self.secondary, secondary: self.main)))
        XCTAssertEqual(later[2], Event(pts: 1800, isInstant: false, data: .shape(.heart)))
        let moves = later.filter(self.isMove)
        XCTAssertEqual(moves.first, Event(pts: 2400, isInstant: false, data: self.restMove))
        XCTAssertEqual(moves.last?.pts, 2700)
        XCTAssertEqual(later.last, Event(pts: 2700, isInstant: false, data: .pipCorner(left: true, bottom: true)))
        XCTAssertEqual(later.count, 3 + moves.count + 1)
        XCTAssertEqual(events.map(\.pts), events.map(\.pts).sorted())
        for move in moves {
            guard case let .pipMove(x, y) = move.data else {
                continue
            }
            XCTAssertTrue((480 ... 5280).contains(x) && (480 ... 5280).contains(y), "\(move)")
        }
    }

    func testRects() {
        let rects = DualRoundVideoDisplayEncoding.rects(of: .standard)
        XCTAssertEqual(rects.main, self.main)
        XCTAssertEqual(rects.secondary, self.secondary)
    }

    func testShownAndDragTargetInvert() {
        let pip = DualRoundVideoLayout.pipCenter
        var limit: CGFloat = 0.0
        for i in -30 ... 30 {
            for j in -30 ... 30 {
                let target = CGPoint(x: 0.5 + (pip.x - 0.5) * CGFloat(i) * 0.05, y: 0.5 + (pip.y - 0.5) * CGFloat(j) * 0.05)
                let shown = DualRoundVideoLayoutAnimator.shownPipCenter(dragTarget: target)
                let back = DualRoundVideoLayoutAnimator.dragTarget(shownPipCenter: shown)
                XCTAssertEqual(back.x, target.x, accuracy: 1e-6, "\(target)")
                XCTAssertEqual(back.y, target.y, accuracy: 1e-6, "\(target)")
                limit = max(limit, abs((shown.x - 0.5) / (pip.x - 0.5)), abs((shown.y - 0.5) / (pip.y - 0.5)))
            }
        }
        // The rubber band: a corner, and at most a little past it.
        XCTAssertLessThan(limit, 1.14)
        XCTAssertGreaterThan(limit, 1.0)
    }

    func testBeforeStartFolds() throws {
        let metadata = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), hadDual: true, inputs: [
            DualRoundVideoTimedInput(time: -0.4, input: .setShape(.hexagon, animated: true)),
            DualRoundVideoTimedInput(time: -0.2, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil))
        ])
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: self.sides([(0.0, .front)]), timescale: 600))
        XCTAssertEqual(events, [
            Event(pts: 0, isInstant: true, data: .trackMap(primary: self.main, secondary: self.secondary)),
            Event(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true)),
            Event(pts: 0, isInstant: true, data: .shape(.hexagon)),
            Event(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false))
        ])
    }

    /// The start cut away: what was picked before the cut is the state at 0, and the trades are the trimmed file's.
    func testTrimmedStart() throws {
        let recorded = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, inputs: [
            DualRoundVideoTimedInput(time: 0.5, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)),
            DualRoundVideoTimedInput(time: 3.0, input: .setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: true, flipDirection: nil))
        ])
        let trimmed = recorded.trimmed(to: 1.0 ... 5.0)
        // The trimmed file: the back camera on its main side from its first frame, the front one from 2.1333 s.
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: trimmed, sides: self.sides([(0.0, .back), (2.1333, .front)]), timescale: 600))
        XCTAssertEqual(Array(events.prefix(2)), [
            Event(pts: 0, isInstant: true, data: .trackMap(primary: self.main, secondary: self.secondary)),
            Event(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true))
        ])
        XCTAssertFalse(events.contains(where: { $0.pts < 0 }))
        XCTAssertEqual(events.filter(self.isTrackMap).dropFirst().first, Event(pts: 1280, isInstant: true, data: .trackMap(primary: self.secondary, secondary: self.main)))
        XCTAssertTrue(events.contains(Event(pts: self.pts(2.0), isInstant: false, data: .layout(swapped: true, pip: true))))
    }

    /// A drag that a swap ends (no `endPipDrag`): the animator puts the small circle into the nearest corner itself, and
    /// the events must say so before the swap.
    func testDragEndedBySwap() throws {
        let rest = self.rest
        var inputs = self.drag(from: 1.0, duration: 0.3, rate: 60.0, velocity: nil) { p in
            CGPoint(x: rest.x + (0.25 - rest.x) * p, y: rest.y + (0.25 - rest.y) * p)
        }
        inputs.append(DualRoundVideoTimedInput(time: 1.3, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil)))
        let metadata = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, inputs: inputs)
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: self.sides([(0.0, .front)]), timescale: 600))
        let at = events.filter { $0.pts == self.pts(1.3) && !self.isMove($0) }
        XCTAssertEqual(at, [
            Event(pts: self.pts(1.3), isInstant: false, data: .pipCorner(left: true, bottom: false)),
            Event(pts: self.pts(1.3), isInstant: false, data: .layout(swapped: true, pip: true))
        ])
    }

    // MARK: - Thinning and the budget

    func testThinningTolerance() throws {
        let path: (Double) -> CGPoint = { p in
            CGPoint(x: 0.82 - 0.6 * p, y: 0.5 + 0.3 * sin(p * 2.0 * .pi * 1.5))
        }
        let metadata = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, inputs: self.drag(from: 1.0, duration: 3.0, rate: 60.0, velocity: .zero, path: path))
        let sides = self.sides([(0.0, .front)])
        let all = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: sides, timescale: 600, thinningTolerance: 0)).filter(self.isMove)
        let kept = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: sides, timescale: 600)).filter(self.isMove)
        // The drag's 181 touches, less those that lie exactly on the line between their neighbours once in tenths
        // (tolerance 0 drops only those: 167).
        XCTAssertGreaterThan(all.count, 160)
        XCTAssertLessThan(kept.count, 180)
        XCTAssertLessThan(kept.count, all.count)
        XCTAssertEqual(kept.first, all.first)
        XCTAssertEqual(kept.last, all.last)
        func point(_ event: Event) -> (Double, Double) {
            guard case let .pipMove(x, y) = event.data else {
                return (0.0, 0.0)
            }
            return (Double(x), Double(y))
        }
        for event in all where !kept.contains(event) {
            guard let before = kept.last(where: { $0.pts <= event.pts }), let after = kept.first(where: { $0.pts >= event.pts }), after.pts > before.pts else {
                return XCTFail("no kept neighbours around \(event)")
            }
            let f = Double(event.pts - before.pts) / Double(after.pts - before.pts)
            let a = point(before)
            let b = point(after)
            let p = point(event)
            let distance = hypot(a.0 + (b.0 - a.0) * f - p.0, a.1 + (b.1 - a.1) * f - p.1)
            XCTAssertLessThanOrEqual(distance, Double(DualRoundVideoDisplayEncoding.thinningTolerance), "\(event)")
        }
    }

    func testBudget() throws {
        var inputs: [DualRoundVideoTimedInput] = []
        for k in 0 ..< 10 {
            let corner = k % 2 == 0 ? CGPoint(x: 0.82, y: 0.18) : CGPoint(x: 0.18, y: 0.18)
            inputs += self.drag(from: Double(k) * 6.0 + 0.1, duration: 5.6, rate: 120.0, velocity: CGPoint(x: k % 2 == 0 ? -2.0 : 2.0, y: 0.0)) { p in
                CGPoint(x: corner.x + (0.5 - corner.x) * sin(p * .pi), y: 0.5 + 0.35 * sin(p * 2.0 * .pi * 7.0))
            }
        }
        let trades: [(Double, DualCameraPosition)] = [(0.0, .front), (10.0, .back), (20.0, .front), (30.0, .back)]
        let metadata = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, duration: 60.0, inputs: inputs)
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: self.sides(trades), timescale: 600))
        XCTAssertLessThanOrEqual(events.count, DualRoundVideoDisplayEncoding.maxEvents)
        XCTAssertEqual(events.filter(self.isTrackMap).count, 4)
        XCTAssertGreaterThan(events.filter(self.isMove).count, 100)
    }

    func test2000Swaps() throws {
        var inputs: [DualRoundVideoTimedInput] = []
        var main: DualCameraPosition = .front
        for k in 0 ..< 2000 {
            main = main.other
            inputs.append(DualRoundVideoTimedInput(time: 0.1 + Double(k) * 0.025, input: .setState(DualRoundVideoState(mainCamera: main, isDualEnabled: true), animated: true, flipDirection: nil)))
        }
        var trades: [(Double, DualCameraPosition)] = [(0.0, .front)]
        for k in 1 ... 40 {
            trades.append((Double(k) * 1.2, k % 2 == 1 ? .back : .front))
        }
        let metadata = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, duration: 55.0, inputs: inputs)
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: self.sides(trades), timescale: 600))
        XCTAssertLessThanOrEqual(events.count, DualRoundVideoDisplayEncoding.maxEvents)
        XCTAssertEqual(events.filter(self.isTrackMap).count, 41)
        let lastLayout = events.last(where: { if case .layout = $0.data { return true } else { return false } })
        XCTAssertEqual(lastLayout?.data, .layout(swapped: main != .front, pip: true))
    }

    // MARK: - The check

    func testCheckFallback() throws {
        var broken = DualRoundVideoFrameGeometry.standard
        broken.width = 500
        broken.height = 500
        let outside = DualRoundVideoMetadata(hadDual: true, frame: broken, duration: 6.0, initialState: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), inputs: [], reactions: [], flips: [])
        XCTAssertNil(DualRoundVideoDisplayEncoding.events(of: outside, sides: self.sides([(0.0, .front)]), timescale: 600))

        let inputs: [DualRoundVideoTimedInput] = [
            DualRoundVideoTimedInput(time: 1.0, input: .setShape(.heart, animated: true)),
            DualRoundVideoTimedInput(time: 2.0, input: .setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, flipDirection: nil))
        ]
        let metadata = self.metadata(initial: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), hadDual: true, inputs: inputs)
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: metadata, sides: self.sides([(0.0, .front), (2.1333, .back)]), timescale: 600))
        // A bug made an event go back in time: the check fails, and the message keeps which camera is where.
        let bad = events + [Event(pts: 10, isInstant: false, data: .shape(.squircle))]
        XCTAssertFalse(DualRoundVideoDisplayEncoding.isValid(bad, frameWidth: 848, frameHeight: 848))
        let fallback = try XCTUnwrap(DualRoundVideoDisplayEncoding.finish(bad, frameWidth: 848, frameHeight: 848))
        XCTAssertEqual(fallback, Array(events.prefix(4)) + [
            Event(pts: 1280, isInstant: true, data: .trackMap(primary: self.secondary, secondary: self.main)),
            Event(pts: 1280, isInstant: true, data: .layout(swapped: true, pip: true))
        ])
    }
}
