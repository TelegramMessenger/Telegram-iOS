import XCTest
@testable import StreamingTextReveal

/// The reveal's pacing, simulated at the display's frame rate on recorded and synthetic streams.
///
/// What it promises: text that arrives starts showing within a few frames; between updates the cursor moves at an even
/// speed and reaches the end of what has arrived about when the next update is due (within 0.3–1 s of its arrival),
/// so it never trails the stream by more than about a second; when the stream ends the rest is shown within 0.35 s,
/// speeding up smoothly.
final class TextRevealControllerTests: XCTestCase {
    private struct Frame {
        var time: Double
        var revealed: Double
        var latest: Int
    }

    private struct Simulation {
        var frames: [Frame] = []
        var arrivals: [(time: Double, length: Int)] = []
        var finalizeTime: Double?
        var completeTime: Double?
    }

    /// A Telegram bot's live draft of 2026-11-05 00:56: rich text, updates about once a second, the final message
    /// adding 69 characters (seconds from the first update, characters so far).
    private let recordedStream: [(Double, Int)] = [
        (0.0, 13), (0.788, 32), (1.773, 305), (2.801, 708), (3.811, 1049), (4.849, 1417),
        (5.851, 1858), (6.959, 2284), (7.869, 2662), (8.892, 2987)
    ]
    private let recordedFinal: (Double, Int) = (9.683, 3056)

    /// Feeds `updates` (seconds, length) and then `final`, ticking at `frameRate` until the reveal completes.
    private func simulate(_ updates: [(Double, Int)], final: (Double, Int)?, unitsPerCharacter: Double = 1.0, scale: Double = 1.0, frameRate: Double = 60.0, tail: Double = 3.0) -> Simulation {
        let start = 1000.0
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0, unitsPerCharacter: unitsPerCharacter)
        var simulation = Simulation()
        var pending = updates.map { (time: start + $0.0, length: Int((Double($0.1) * scale).rounded())) }
        let finalEvent = final.map { (time: start + $0.0, length: Int((Double($0.1) * scale).rounded())) }
        let end = (finalEvent?.time ?? pending.last?.time ?? start) + tail
        let frameDuration = 1.0 / frameRate
        var time = start
        var finalized = false
        while time <= end {
            while let next = pending.first, next.time <= time + 1e-9 {
                pending.removeFirst()
                controller.observeUpdate(latestLength: next.length, at: next.time)
                simulation.arrivals.append((next.time, next.length))
            }
            if !finalized, pending.isEmpty, let finalEvent, finalEvent.time <= time + 1e-9 {
                controller.finalize(finalLength: finalEvent.length)
                simulation.finalizeTime = finalEvent.time
                finalized = true
            }
            let (_, isComplete) = controller.tick(now: time)
            simulation.frames.append(Frame(time: time, revealed: controller.revealedCount, latest: controller.latestLength))
            if isComplete {
                simulation.completeTime = time
                break
            }
            time += frameDuration
        }
        return simulation
    }

    private func speeds(_ simulation: Simulation, from: Double, to: Double) -> [Double] {
        var result: [Double] = []
        for i in 1 ..< simulation.frames.count {
            let a = simulation.frames[i - 1]
            let b = simulation.frames[i]
            if a.time >= from && b.time <= to {
                result.append((b.revealed - a.revealed) / (b.time - a.time))
            }
        }
        return result
    }

    // MARK: - Start

    func testFirstUpdateShowsWithinAFewFrames() {
        for updates in [[(0.0, 13), (0.788, 32)], [(0.0, 365), (1.0, 730)]] {
            let simulation = self.simulate(updates, final: nil)
            let arrival = simulation.arrivals[0].time
            let shown = simulation.frames.first(where: { $0.revealed >= 1.0 })
            XCTAssertNotNil(shown)
            // A few frames: the speed takes a few to build up, and a short update moves at the minimum speed.
            XCTAssertLessThanOrEqual(shown!.time - arrival, 0.1, "first update of \(updates[0].1)")
        }
    }

    func testFirstUpdateIsShownWithinAboutHalfASecondWhenNothingFollows() {
        let simulation = self.simulate([(0.0, 365)], final: nil)
        let arrival = simulation.arrivals[0].time
        let done = simulation.frames.first(where: { $0.revealed >= 365.0 })
        XCTAssertNotNil(done)
        XCTAssertLessThanOrEqual(done!.time - arrival, 0.75)
        // Not at once either: half of it takes a few frames.
        let half = simulation.frames.first(where: { $0.revealed >= 182.0 })!
        XCTAssertGreaterThanOrEqual(half.time - arrival, 0.15)
    }

    // MARK: - Pace

    func testRecordedStreamKeepsUpWithTheStream() {
        let simulation = self.simulate(self.recordedStream, final: self.recordedFinal)
        // Just before each update arrives (from the third on), what came with the previous one has been shown.
        for i in 3 ..< simulation.arrivals.count {
            let arrival = simulation.arrivals[i]
            let previous = simulation.arrivals[i - 1]
            let before = simulation.frames.last(where: { $0.time < arrival.time - 1e-9 })!
            let chunk = Double(previous.length - simulation.arrivals[i - 2].length)
            XCTAssertLessThanOrEqual(Double(previous.length) - before.revealed, chunk * 0.15, "update \(i)")
        }
    }

    func testRecordedStreamMovesAtAnEvenSpeedBetweenUpdates() {
        let simulation = self.simulate(self.recordedStream, final: self.recordedFinal)
        for i in 3 ..< simulation.arrivals.count - 1 {
            let speeds = self.speeds(simulation, from: simulation.arrivals[i].time + 0.25, to: simulation.arrivals[i + 1].time - 0.3)
            guard let low = speeds.min(), let high = speeds.max(), low > 0.0 else {
                XCTFail("no movement after update \(i)")
                continue
            }
            XCTAssertLessThan(high / low, 1.3, "after update \(i)")
        }
    }

    func testNeverTrailsTheStreamByMuchMoreThanASecond() {
        // Slow updates: each one is shown within about a second, then the cursor waits.
        let slow: [(Double, Int)] = (0 ..< 6).map { (Double($0) * 3.0, ($0 + 1) * 200) }
        // Fast small updates.
        let fast: [(Double, Int)] = (0 ..< 60).map { (Double($0) * 0.1, ($0 + 1) * 12) }
        for updates in [slow, fast, self.recordedStream] {
            let simulation = self.simulate(updates, final: nil)
            for arrival in simulation.arrivals {
                let shown = simulation.frames.first(where: { $0.revealed >= Double(arrival.length) - 1e-6 })
                XCTAssertNotNil(shown)
                XCTAssertLessThanOrEqual(shown!.time - arrival.time, 1.15, "update at \(arrival.time - 1000.0) s of \(updates.count)")
            }
        }
    }

    func testAnUpdateThatComesEarlyDoesNotMakeTheCursorJump() {
        let simulation = self.simulate([(0.0, 300), (1.0, 600), (2.0, 900), (2.1, 1300), (3.1, 1600)], final: nil)
        let speeds = self.speeds(simulation, from: 1000.0, to: 1003.0)
        var previous = speeds[0]
        for speed in speeds.dropFirst() {
            // Frame to frame the speed changes gradually, a burst included.
            XCTAssertLessThan(abs(speed - previous), 600.0)
            previous = speed
        }
    }

    func testRichUnitsKeepTheSameTiming() {
        // The rich bubble counts points of ink width (about 6 per character): the same stream in those units is
        // revealed on the same schedule.
        let characters = self.simulate(self.recordedStream, final: self.recordedFinal)
        let points = self.simulate(self.recordedStream, final: self.recordedFinal, unitsPerCharacter: 6.0, scale: 6.0)
        XCTAssertEqual(characters.frames.count, points.frames.count, accuracy: 2)
        for (a, b) in zip(characters.frames, points.frames) where a.latest > 0 {
            XCTAssertEqual(a.revealed / Double(a.latest), b.revealed / Double(b.latest), accuracy: 0.03, "at \(a.time - 1000.0) s")
        }
    }

    // MARK: - Finish

    func testRecordedStreamFinishesQuickly() {
        let simulation = self.simulate(self.recordedStream, final: self.recordedFinal)
        XCTAssertNotNil(simulation.completeTime)
        XCTAssertLessThanOrEqual(simulation.completeTime! - simulation.finalizeTime!, 0.35 + 1.0 / 60.0 + 1e-9)
    }

    func testALargeFinalUpdateIsShownWithinTheFinishDurationAndAnimated() {
        // What #157 reported: most of the message arrives with the final update.
        for added in [1200, 20_000] {
            for frameRate in [60.0, 120.0] {
                let streamed = Array(self.recordedStream.prefix(4))
                let simulation = self.simulate(streamed, final: (streamed.last!.0 + 1.0, streamed.last!.1 + added), frameRate: frameRate)
                let finalizeTime = simulation.finalizeTime!
                XCTAssertNotNil(simulation.completeTime)
                let duration = simulation.completeTime! - finalizeTime
                XCTAssertLessThanOrEqual(duration, 0.35 + 1.0 / frameRate + 1e-9, "added \(added) at \(frameRate) Hz")
                XCTAssertGreaterThanOrEqual(duration, 0.3, "added \(added) at \(frameRate) Hz")
                let atFinalize = simulation.frames.last(where: { $0.time < finalizeTime - 1e-9 })!
                let remaining = Double(simulation.frames.last!.latest) - atFinalize.revealed
                let steps = zip(simulation.frames, simulation.frames.dropFirst()).filter({ $0.0.time >= finalizeTime - 1e-9 }).map({ $0.1.revealed - $0.0.revealed })
                XCTAssertLessThan(steps.max() ?? 0.0, remaining * 0.15, "added \(added) at \(frameRate) Hz")
            }
        }
    }

    func testAShortRemainderKeepsThePace() {
        // When what is left takes less than the finish duration at the current speed, the speed is kept.
        let updates: [(Double, Int)] = (0 ..< 8).map { (Double($0) * 0.5, ($0 + 1) * 150) }
        // The stream ends 0.35 s into the last update's 0.5 s: about 0.15 s of text is left at the current speed.
        let simulation = self.simulate(updates, final: (3.85, 1200))
        let finalizeTime = simulation.finalizeTime!
        let before = self.speeds(simulation, from: finalizeTime - 0.05, to: finalizeTime)
        let after = self.speeds(simulation, from: finalizeTime, to: finalizeTime + 0.05)
        XCTAssertFalse(before.isEmpty)
        XCTAssertFalse(after.isEmpty)
        XCTAssertEqual(after.max()! / before.last!, 1.0, accuracy: 0.25)
    }

    func testAStalledFrameAfterTheFinishStartsDoesNotSkipIt() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        var time = 100.0
        controller.observeUpdate(latestLength: 300, at: time)
        for _ in 0 ..< 30 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        controller.finalize(finalLength: 3000)
        let before = controller.revealedCount
        time += 0.3
        let (_, isComplete) = controller.tick(now: time)
        XCTAssertFalse(isComplete)
        XCTAssertLessThan(controller.revealedCount - before, (3000.0 - before) * 0.5)
    }

    func testFinalizingAgainWithMoreTextKeepsTheSpeedContinuous() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        var time = 100.0
        controller.observeUpdate(latestLength: 400, at: time)
        for _ in 0 ..< 20 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        controller.finalize(finalLength: 2000)
        var last = controller.revealedCount
        var speed = 0.0
        for _ in 0 ..< 6 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
            speed = (controller.revealedCount - last) * 60.0
            last = controller.revealedCount
        }
        controller.finalize(finalLength: 4000)
        time += 1.0 / 60.0
        let _ = controller.tick(now: time)
        let next = (controller.revealedCount - last) * 60.0
        XCTAssertLessThan(abs(next - speed), max(speed, 1.0) * 0.35)
        var complete = false
        for _ in 0 ..< 40 where !complete {
            time += 1.0 / 60.0
            complete = controller.tick(now: time).isComplete
        }
        XCTAssertTrue(complete)
    }

    func testFinishAfterAnIdleStreamStillAnimates() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        var time = 100.0
        controller.observeUpdate(latestLength: 200, at: time)
        for _ in 0 ..< 180 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        XCTAssertEqual(controller.revealedCount, 200.0)
        controller.finalize(finalLength: 2200)
        time += 1.0 / 60.0
        let (_, isComplete) = controller.tick(now: time)
        XCTAssertFalse(isComplete)
        XCTAssertLessThan(controller.revealedCount, 2200.0)
    }

    func testAShortFinalTailAfterTheRevealStoppedStartsWithinAFewFrames() {
        // The cursor caught up and stopped; seconds later the final message adds 20 characters (rich units, 6 per
        // character). The finish starts from rest but, like an arriving update, shows within a few frames, and ends
        // within the finish duration.
        for frameRate in [60.0, 120.0] {
            let simulation = self.simulate([(0.0, 600), (1.0, 1200)], final: (4.0, 1320), unitsPerCharacter: 6.0, frameRate: frameRate)
            let finalizeTime = simulation.finalizeTime!
            let firstCharacter = simulation.frames.first(where: { $0.time >= finalizeTime && $0.revealed >= 1200.0 + 6.0 })
            XCTAssertNotNil(firstCharacter)
            XCTAssertLessThanOrEqual(firstCharacter!.time - finalizeTime, 0.1, "at \(frameRate) Hz")
            XCTAssertNotNil(simulation.completeTime)
            XCTAssertLessThanOrEqual(simulation.completeTime! - finalizeTime, 0.35 + 1.0 / frameRate, "at \(frameRate) Hz")
        }
    }

    func testLessThanOneUnitLeftCompletesAtOnce() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        controller.observeUpdate(latestLength: 100, at: 100.0)
        var time = 100.0
        for _ in 0 ..< 200 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        controller.finalize(finalLength: 100)
        time += 1.0 / 60.0
        XCTAssertTrue(controller.tick(now: time).isComplete)
    }

    // MARK: - A new layout

    func testRebasingMovesTheCursorAndKeepsItsSpeed() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        var time = 100.0
        controller.observeUpdate(latestLength: 1000, at: time)
        for _ in 0 ..< 20 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        let before = controller.revealedCount
        time += 1.0 / 60.0
        let _ = controller.tick(now: time)
        let speed = (controller.revealedCount - before) * 60.0

        controller.rebase(revealedCount: 500, latestLength: 1000)
        XCTAssertEqual(controller.revealedCount, 500.0)
        time += 1.0 / 60.0
        let _ = controller.tick(now: time)
        XCTAssertEqual((controller.revealedCount - 500.0) * 60.0, speed, accuracy: speed * 0.2)
    }

    func testRebasingDuringTheFinishStartsItOverFromThere() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        var time = 100.0
        controller.observeUpdate(latestLength: 300, at: time)
        for _ in 0 ..< 10 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        controller.finalize(finalLength: 3000)
        for _ in 0 ..< 5 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        // The final page laid out differently: the same content is further along in its units.
        let carried = Int(controller.revealedCount) + 400
        controller.rebase(revealedCount: carried, latestLength: 3400)
        time += 1.0 / 60.0
        let _ = controller.tick(now: time)
        XCTAssertGreaterThanOrEqual(controller.revealedCount, Double(carried))
        var complete = false
        var frames = 0
        while !complete && frames < 60 {
            time += 1.0 / 60.0
            complete = controller.tick(now: time).isComplete
            frames += 1
        }
        XCTAssertTrue(complete)
        XCTAssertLessThanOrEqual(Double(frames) / 60.0, 0.35 + 1.0 / 60.0)
        // It finishes at the new layout's end.
        XCTAssertEqual(controller.revealedCount, 3400.0)
    }

    func testRebasingWithoutNewTextKeepsTheDeadline() {
        // The rebuilt page is wider for the same text: 1000 points are 1200 now. The update that brought the rebuild
        // has no new text, so the reveal still ends by the first update's deadline (0.5 s, before an interval is
        // known); counted as new text, it would set a later one.
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        let start = 100.0
        var time = start
        controller.observeUpdate(latestLength: 1000, at: time)
        for _ in 0 ..< 24 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        controller.rebase(revealedCount: Int(controller.revealedCount * 1.2), latestLength: 1200)
        // Counted as new text 0.4 s in, this would set a deadline 0.4 s later, at 0.8 s.
        controller.observeUpdate(latestLength: 1200, at: time)
        while controller.revealedCount < 1200.0 && time < start + 2.0 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        XCTAssertLessThanOrEqual(time - start, 0.65)
    }

    func testAfterRebasingANewUpdateIsMeasuredInTheNewUnits() {
        // The rebuilt page is wider for the same text (bold arrived): the old 1000 points are 1200 now. An update
        // that adds text then counts as new text, and sets a new deadline.
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        var time = 100.0
        controller.observeUpdate(latestLength: 1000, at: time)
        for _ in 0 ..< 30 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        controller.rebase(revealedCount: Int(controller.revealedCount * 1.2), latestLength: 1200)
        let before = controller.revealedCount
        controller.observeUpdate(latestLength: 1500, at: time)
        time += 1.0 / 60.0
        let _ = controller.tick(now: time)
        XCTAssertEqual(controller.latestLength, 1500)
        XCTAssertGreaterThan(controller.revealedCount, before)
    }

    // MARK: - Shrinking text

    func testShorterTextClampsTheCursor() {
        let controller = TextRevealController(initialRevealedCount: 0, initialLength: 0)
        var time = 100.0
        controller.observeUpdate(latestLength: 500, at: time)
        for _ in 0 ..< 60 {
            time += 1.0 / 60.0
            let _ = controller.tick(now: time)
        }
        XCTAssertGreaterThan(controller.revealedCount, 100.0)
        controller.observeUpdate(latestLength: 50, at: time)
        XCTAssertLessThanOrEqual(controller.revealedCount, 50.0)
        time += 1.0 / 60.0
        let _ = controller.tick(now: time)
        XCTAssertLessThanOrEqual(controller.revealedCount, 50.0)
        controller.finalize(finalLength: 20)
        XCTAssertLessThanOrEqual(controller.revealedCount, 20.0)
    }
}
