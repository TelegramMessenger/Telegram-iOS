import XCTest
import DualVideoMessageCamera

/// The recording screen's trim, as Send and "continue recording" use it: a part cut away never goes, a cut that is no
/// longer wanted is handed back to be removed, and a failure is said for what was tapped.
final class DualVideoMessageTrimTests: XCTestCase {
    private typealias Trim = DualVideoMessageTrim<String>
    private let kept: ClosedRange<Double> = 2.0 ... 6.0

    /// The part kept is cut out and the cut fails.
    private func failCut(_ trim: inout Trim, _ range: ClosedRange<Double>) {
        guard let token = trim.beginCut(range).token else {
            return XCTFail("the cut did not begin")
        }
        XCTAssertTrue(trim.finishCut(token: token, file: nil))
    }

    /// The part is cut out, with `file`.
    private func cut(_ trim: inout Trim, _ range: ClosedRange<Double>, file: String) {
        guard let token = trim.beginCut(range).token else {
            return XCTFail("the cut did not begin")
        }
        XCTAssertTrue(trim.finishCut(token: token, file: file))
    }

    func testUntrimmedIsTheWhole() {
        var trim = Trim()
        XCTAssertTrue(trim.isSettled)
        XCTAssertEqual(trim.take(for: .send), .whole)
        XCTAssertEqual(trim.take(for: .continueRecording), .whole)
    }

    func testTrimmedWaitsForItsCutThenTakesIt() {
        var trim = Trim()
        XCTAssertNil(trim.setRange(self.kept))
        XCTAssertFalse(trim.isSettled)
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept))
        let begun = trim.beginCut(self.kept)
        guard let token = begun.token else {
            return XCTFail("the cut did not begin")
        }
        XCTAssertNil(trim.beginCut(self.kept).token, "the same cut twice")
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept), "under way")
        XCTAssertTrue(trim.finishCut(token: token, file: "kept.mp4"))
        XCTAssertTrue(trim.isSettled)
        XCTAssertEqual(trim.take(for: .send), .trimmed("kept.mp4"))
        XCTAssertEqual(trim.take(for: .continueRecording), .trimmed("kept.mp4"))
    }

    func testAnotherPartReplacesTheCut() throws {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let first = try XCTUnwrap(trim.beginCut(self.kept).token)
        XCTAssertTrue(trim.finishCut(token: first, file: "first.mp4"))
        let other: ClosedRange<Double> = 1.0 ... 5.0
        _ = trim.setRange(other)
        XCTAssertEqual(trim.take(for: .send), .cutFirst(other), "the first part's file went")
        let begun = trim.beginCut(other)
        XCTAssertEqual(begun.replaced, "first.mp4")
        // A cut that ends for a part no longer kept is refused (its file removed by the screen).
        XCTAssertFalse(trim.finishCut(token: first, file: "late.mp4"))
        XCTAssertTrue(trim.finishCut(token: try XCTUnwrap(begun.token), file: "second.mp4"))
        XCTAssertEqual(trim.take(for: .send), .trimmed("second.mp4"))
    }

    func testBackToTheWholeHandsTheCutBack() {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        self.cut(&trim, self.kept, file: "kept.mp4")
        XCTAssertEqual(trim.setRange(nil), "kept.mp4")
        XCTAssertNil(trim.cut)
        XCTAssertEqual(trim.take(for: .send), .whole)
    }

    func testAFailedCutIsTriedAgainThenNothingGoes() {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        self.failCut(&trim, self.kept)
        XCTAssertTrue(trim.isSettled)
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept), "tried again")
        self.failCut(&trim, self.kept)
        XCTAssertEqual(trim.take(for: .send), .failed(.nothingSent))
        // Said once: the next Send tries again.
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept))
    }

    func testContinueRecordingIsNotToldNothingWasSent() {
        // Two failed cuts under "continue recording": nothing was being sent, the recording did not go on.
        var trim = Trim()
        _ = trim.setRange(self.kept)
        self.failCut(&trim, self.kept)
        XCTAssertEqual(trim.take(for: .continueRecording), .cutFirst(self.kept))
        self.failCut(&trim, self.kept)
        XCTAssertEqual(trim.take(for: .continueRecording), .failed(.notContinued))
    }

    func testContinuingForgetsTheFailedCuts() {
        // A cut failed, the recording went on; in the next preview the same seconds are kept and their cut fails once:
        // that is its first failure, tried again — not the second of a recording that is no longer there.
        var trim = Trim()
        _ = trim.setRange(self.kept)
        self.failCut(&trim, self.kept)
        XCTAssertNil(trim.reset())
        XCTAssertNil(trim.range)
        XCTAssertNil(trim.cut)
        _ = trim.setRange(self.kept)
        self.failCut(&trim, self.kept)
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept), "a failed cut of the recording before counted")
    }

    func testResetHandsTheCutBack() {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        self.cut(&trim, self.kept, file: "kept.mp4")
        XCTAssertEqual(trim.reset(), "kept.mp4")
        XCTAssertEqual(trim.take(for: .send), .whole)
    }

    private enum Step: CustomStringConvertible {
        case takeForSend
        case takeForContinuing
        /// The handles let go on another part (never the whole: that one is let go of on purpose).
        case setRange(ClosedRange<Double>)
        case beginCut(ClosedRange<Double>)
        /// The cut begun last (of that range) ends: with its file, or failed.
        case cutSucceeds(ClosedRange<Double>)
        case cutFails(ClosedRange<Double>)

        var description: String {
            switch self {
            case .takeForSend:
                return "send"
            case .takeForContinuing:
                return "continue"
            case let .setRange(range):
                return "range \(range)"
            case let .beginCut(range):
                return "begin \(range)"
            case let .cutSucceeds(range):
                return "cut \(range)"
            case let .cutFails(range):
                return "fail \(range)"
            }
        }
    }

    /// The file a cut of `range` writes, in these tests.
    private static func file(of range: ClosedRange<Double>) -> String {
        return "\(range.lowerBound)-\(range.upperBound).mp4"
    }

    func testATrimmedRecordingNeverGoesWhole() {
        // Every order of four of the steps a preview sees (taps, the handles let go on one part or another, cuts of
        // either begun, done or failed, a cut of a part no longer kept among them), checked after each step: while a
        // part is kept, neither tap takes the whole, nor a cut of another part, nor cuts out another part first.
        let other: ClosedRange<Double> = 3.0 ... 5.0
        var steps: [Step] = [.takeForSend, .takeForContinuing]
        for range in [self.kept, other] {
            steps += [.setRange(range), .beginCut(range), .cutSucceeds(range), .cutFails(range)]
        }
        var sequences: [[Step]] = [[]]
        for _ in 0 ..< 4 {
            sequences = sequences.flatMap { sequence in
                steps.map { sequence + [$0] }
            }
        }
        for sequence in sequences {
            var trim = Trim()
            _ = trim.setRange(self.kept)
            // The tokens of the cuts begun, by range: what a cut's end names.
            var tokens: [ClosedRange<Double>: Trim.CutToken] = [:]
            for (index, step) in sequence.enumerated() {
                switch step {
                case .takeForSend:
                    _ = trim.take(for: .send)
                case .takeForContinuing:
                    _ = trim.take(for: .continueRecording)
                case let .setRange(range):
                    _ = trim.setRange(range)
                case let .beginCut(range):
                    if let token = trim.beginCut(range).token {
                        tokens[range] = token
                    }
                case let .cutSucceeds(range):
                    if let token = tokens[range] {
                        _ = trim.finishCut(token: token, file: Self.file(of: range))
                    }
                case let .cutFails(range):
                    if let token = tokens[range] {
                        _ = trim.finishCut(token: token, file: nil)
                    }
                }
                guard let range = trim.range else {
                    XCTFail("the part kept went: \(sequence.prefix(index + 1))")
                    break
                }
                // (Probed on copies: a take changes the trim.)
                for purpose in [Trim.Purpose.send, .continueRecording] {
                    var probe = trim
                    let at = "\(sequence.prefix(index + 1)), \(purpose)"
                    switch probe.take(for: purpose) {
                    case .whole:
                        XCTFail("the whole: \(at)")
                    case let .trimmed(file):
                        XCTAssertEqual(file, Self.file(of: range), "another part's cut: \(at)")
                    case let .cutFirst(cut):
                        XCTAssertEqual(cut, range, "cuts out another part: \(at)")
                    case .failed:
                        break
                    }
                }
            }
        }
    }

    // MARK: A finished cut is matched by its token

    func testAnEarlierCutOfTheSameRangeIsRefused() throws {
        // A handle stopped at a limit: begin R, begin R2, begin R again. The first R's cut ends late: refused (its file
        // is removed by the screen), and it must not stand for the last R's.
        let second: ClosedRange<Double> = 1.0 ... 5.0
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let first = try XCTUnwrap(trim.beginCut(self.kept).token)
        _ = trim.setRange(second)
        let middle = try XCTUnwrap(trim.beginCut(second).token)
        _ = trim.setRange(self.kept)
        let last = try XCTUnwrap(trim.beginCut(self.kept).token)
        XCTAssertFalse(trim.finishCut(token: first, file: "first.mp4"), "the first cut of R, no longer the one wanted")
        XCTAssertFalse(trim.isSettled, "the last cut is still under way")
        XCTAssertFalse(trim.finishCut(token: middle, file: "middle.mp4"))
        XCTAssertTrue(trim.finishCut(token: last, file: "last.mp4"))
        XCTAssertEqual(trim.take(for: .send), .trimmed("last.mp4"))
    }

    func testACutIsFinishedOnce() throws {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        XCTAssertTrue(trim.finishCut(token: token, file: "kept.mp4"))
        XCTAssertFalse(trim.finishCut(token: token, file: "again.mp4"))
        XCTAssertEqual(trim.take(for: .send), .trimmed("kept.mp4"))
    }

    func testACutOfAPartLetGoOfIsRefused() throws {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        _ = trim.setRange(nil)
        XCTAssertFalse(trim.finishCut(token: token, file: "late.mp4"))
        XCTAssertEqual(trim.take(for: .send), .whole)
    }

    func testACutTriedAgainRefusesTheFailedOnesLateEnd() throws {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        // (A take while the cut was under way does not forget it; one after a failure does.)
        XCTAssertTrue(trim.finishCut(token: token, file: nil))
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept))
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept))
        let retry = try XCTUnwrap(trim.beginCut(self.kept).token)
        XCTAssertFalse(trim.finishCut(token: token, file: "stale.mp4"))
        XCTAssertTrue(trim.finishCut(token: retry, file: "retry.mp4"))
    }

    // MARK: The action waiting for the cut

    /// Counts what runs.
    private final class Runs {
        var count = 0
    }

    func testTheWaitingActionRunsOnceTheCutIsKept() throws {
        let runs = Runs()
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        trim.wait { runs.count += 1 }
        let completion = trim.completeCut(token: token, file: "kept.mp4", isInPreview: true, isHandleHeld: false)
        guard case let .accepted(run) = completion else {
            return XCTFail("refused")
        }
        XCTAssertEqual(runs.count, 0, "handed back, not run by the trim")
        XCTAssertNotNil(run)
        run?()
        XCTAssertEqual(runs.count, 1)
        // Once: another cut's end has nothing to run.
        _ = trim.setRange(2.0 ... 5.0)
        let next = try XCTUnwrap(trim.beginCut(2.0 ... 5.0).token)
        guard case let .accepted(again) = trim.completeCut(token: next, file: "next.mp4", isInPreview: true, isHandleHeld: false) else {
            return XCTFail("refused")
        }
        XCTAssertNil(again)
    }

    func testAHeldHandleKeepsTheWaitingActionForLater() throws {
        let runs = Runs()
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        trim.wait { runs.count += 1 }
        guard case let .accepted(run) = trim.completeCut(token: token, file: "kept.mp4", isInPreview: true, isHandleHeld: true) else {
            return XCTFail("refused")
        }
        XCTAssertNil(run, "a handle is held: it waits")
        XCTAssertTrue(trim.isSettled, "the cut is kept all the same")
        // The handle is let go: the cut is there already, so the action goes now.
        let released = trim.takeWaitingIfSettled()
        XCTAssertNotNil(released)
        released?()
        XCTAssertEqual(runs.count, 1)
        XCTAssertNil(trim.takeWaitingIfSettled(), "once")
    }

    func testARefusedCutRunsNothingAndKeepsTheWaitingAction() throws {
        let runs = Runs()
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        trim.wait { runs.count += 1 }
        // The screen has left its preview: refused, and the cut is not taken.
        guard case .refused = trim.completeCut(token: token, file: "kept.mp4", isInPreview: false, isHandleHeld: false) else {
            return XCTFail("accepted outside the preview")
        }
        XCTAssertFalse(trim.isSettled)
        // An earlier cut's end: refused.
        _ = trim.setRange(2.0 ... 5.0)
        let next = try XCTUnwrap(trim.beginCut(2.0 ... 5.0).token)
        guard case .refused = trim.completeCut(token: token, file: "late.mp4", isInPreview: true, isHandleHeld: false) else {
            return XCTFail("a cut no longer wanted was accepted")
        }
        XCTAssertEqual(runs.count, 0)
        guard case let .accepted(run) = trim.completeCut(token: next, file: "next.mp4", isInPreview: true, isHandleHeld: false) else {
            return XCTFail("refused")
        }
        run?()
        XCTAssertEqual(runs.count, 1, "the action was still waiting")
    }

    func testAFailedCutIsKeptAndRunsTheWaitingActionToTryAgain() throws {
        // (The action is Send again: it takes, and the trim says cut again, or failed.)
        let runs = Runs()
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        trim.wait { runs.count += 1 }
        guard case let .accepted(run) = trim.completeCut(token: token, file: nil, isInPreview: true, isHandleHeld: false) else {
            return XCTFail("refused")
        }
        run?()
        XCTAssertEqual(runs.count, 1)
        XCTAssertEqual(trim.take(for: .send), .cutFirst(self.kept))
    }

    func testTheWaitingActionWaitsWhileTheCutIsUnderWay() {
        let runs = Runs()
        var trim = Trim()
        XCTAssertNil(trim.takeWaitingIfSettled(), "nothing waits")
        _ = trim.setRange(self.kept)
        _ = trim.beginCut(self.kept)
        trim.wait { runs.count += 1 }
        XCTAssertNil(trim.takeWaitingIfSettled(), "the part kept is not cut out yet")
        // Back to the whole: settled, it goes.
        _ = trim.setRange(nil)
        trim.takeWaitingIfSettled()?()
        XCTAssertEqual(runs.count, 1)
    }

    func testALaterWaitingActionReplacesTheEarlier() {
        let runs = Runs()
        var trim = Trim()
        trim.wait { runs.count += 1 }
        trim.wait { runs.count += 10 }
        trim.takeWaitingIfSettled()?()
        XCTAssertEqual(runs.count, 10)
    }

    func testContinuingForgetsTheWaitingAction() throws {
        var trim = Trim()
        _ = trim.setRange(self.kept)
        trim.wait { XCTFail("ran after the trim was over") }
        _ = trim.reset()
        XCTAssertNil(trim.takeWaitingIfSettled())
    }

    // MARK: The files dropped

    private struct File: DualVideoMessageTrimFile {
        let name: String
        var url: URL { return URL(fileURLWithPath: "/tmp/\(self.name)") }
    }

    private func url(_ name: String) -> URL {
        return File(name: name).url
    }

    private func trimmed(cut file: File?) -> DualVideoMessageTrim<File> {
        var trim = DualVideoMessageTrim<File>()
        _ = trim.setRange(self.kept)
        guard let token = trim.beginCut(self.kept).token else {
            XCTFail("the cut did not begin")
            return trim
        }
        _ = trim.finishCut(token: token, file: file)
        return trim
    }

    func testContinuingDropsEverythingButTheBase() {
        let whole = File(name: "whole.mp4")
        let cut = File(name: "cut.mp4")
        // From the part cut out: the whole goes.
        var trim = self.trimmed(cut: cut)
        XCTAssertEqual(trim.continueRecording(whole: whole, base: cut), [self.url("whole.mp4")])
        XCTAssertNil(trim.range)
        XCTAssertNil(trim.cut)
        // From the whole (not trimmed): nothing else exists.
        var untrimmed = DualVideoMessageTrim<File>()
        XCTAssertEqual(untrimmed.continueRecording(whole: whole, base: whole), [])
        // From the whole while a cut exists (a part was kept, then the whole again is not possible: the cut goes).
        var both = self.trimmed(cut: cut)
        XCTAssertEqual(both.continueRecording(whole: whole, base: whole), [self.url("cut.mp4")])
        // No whole there (a joined recording was replaced): only the cut, unless it is the base.
        var noWhole = self.trimmed(cut: cut)
        XCTAssertEqual(noWhole.continueRecording(whole: nil, base: File(name: "other.mp4")), [self.url("cut.mp4")])
        // A failed cut has no file.
        var failed = self.trimmed(cut: nil)
        XCTAssertEqual(failed.continueRecording(whole: whole, base: whole), [])
    }

    func testDeleteDropsTheRecordingAndItsCut() {
        let whole = File(name: "whole.mp4")
        XCTAssertEqual(self.trimmed(cut: File(name: "cut.mp4")).filesToDropOnDelete(whole: whole), [self.url("whole.mp4"), self.url("cut.mp4")])
        XCTAssertEqual(self.trimmed(cut: nil).filesToDropOnDelete(whole: whole), [self.url("whole.mp4")])
        XCTAssertEqual(DualVideoMessageTrim<File>().filesToDropOnDelete(whole: whole), [self.url("whole.mp4")])
        XCTAssertEqual(self.trimmed(cut: File(name: "cut.mp4")).filesToDropOnDelete(whole: nil), [self.url("cut.mp4")])
    }

    /// What Send drops, for what `take(for: .send)` hands back, as the screen asks it.
    private func droppedOnSend(_ trim: inout DualVideoMessageTrim<File>, whole: File) -> [URL] {
        return DualVideoMessageTrim<File>.filesToDropOnSend(taking: trim.take(for: .send), whole: whole)
    }

    func testSendingAPartDropsTheWholeButSendingTheWholeDropsNothing() {
        let whole = File(name: "whole.mp4")
        var part = self.trimmed(cut: File(name: "cut.mp4"))
        XCTAssertEqual(self.droppedOnSend(&part, whole: whole), [self.url("whole.mp4")])
        var untrimmed = DualVideoMessageTrim<File>()
        XCTAssertEqual(self.droppedOnSend(&untrimmed, whole: whole), [], "the whole is what is sent")
        var backToWhole = self.trimmed(cut: File(name: "cut.mp4"))
        _ = backToWhole.setRange(nil)
        XCTAssertEqual(self.droppedOnSend(&backToWhole, whole: whole), [])
    }

    func testACutOfNoPartKeptDropsNothingOnSend() throws {
        // A cut that ended with a file while no part is kept (the handles let go on the whole): the whole is sent, and
        // the cut's file is not what it replaces.
        var trim = DualVideoMessageTrim<File>()
        let token = try XCTUnwrap(trim.beginCut(self.kept).token)
        XCTAssertTrue(trim.finishCut(token: token, file: File(name: "cut.mp4")))
        XCTAssertNil(trim.range)
        XCTAssertEqual(self.droppedOnSend(&trim, whole: File(name: "whole.mp4")), [])
    }

    func testSendingWhileAnotherPartIsBeingCutDropsNothing() throws {
        // Mid-drag: the part kept is R2, the cut done is R's: Send cuts R2 first and sends nothing yet.
        let other: ClosedRange<Double> = 1.0 ... 5.0
        var trim = self.trimmed(cut: File(name: "cut.mp4"))
        _ = trim.setRange(other)
        XCTAssertEqual(self.droppedOnSend(&trim, whole: File(name: "whole.mp4")), [])
    }

    func testAFailedTakeDropsNothingOnSend() {
        var trim = DualVideoMessageTrim<File>()
        _ = trim.setRange(self.kept)
        for _ in 0 ..< 2 {
            let token = trim.beginCut(self.kept).token
            if let token {
                _ = trim.finishCut(token: token, file: nil)
            }
            let dropped = self.droppedOnSend(&trim, whole: File(name: "whole.mp4"))
            XCTAssertEqual(dropped, [])
        }
    }

    // MARK: Tokens across a reset

    func testATokenFromBeforeAResetIsRefusedAfterTheSamePartIsCutAgain() throws {
        // "Continue recording" ends the trim; the next preview of other footage keeps the same seconds and cuts them: the
        // old cut's end must not stand for the new one.
        var trim = Trim()
        _ = trim.setRange(self.kept)
        let old = try XCTUnwrap(trim.beginCut(self.kept).token)
        _ = trim.reset()
        _ = trim.setRange(self.kept)
        let new = try XCTUnwrap(trim.beginCut(self.kept).token)
        XCTAssertFalse(trim.finishCut(token: old, file: "old.mp4"))
        XCTAssertFalse(trim.isSettled)
        XCTAssertTrue(trim.finishCut(token: new, file: "new.mp4"))
        XCTAssertEqual(trim.take(for: .send), .trimmed("new.mp4"))
    }
}
