import XCTest
import AVFoundation
import SwiftSignalKit
import AccountContext
@testable import ChatInputDictation

/// A recorder whose audio the test pushes: 16-bit mono at 16 kHz (the tap keeps that rate, so nothing is resampled and
/// every sample can be checked).
private final class FakeRecorder: ManagedAudioRecorder {
    let beginWithTone = false
    var micLevel: Signal<Float, NoError> {
        return .never()
    }
    var recordingState: Signal<AudioRecordingState, NoError> {
        return .never()
    }

    private let lock = NSLock()
    private var taps: [Int: (UnsafeBufferPointer<Int16>, Double) -> Void] = [:]
    private var nextTap = 0

    func start() {
    }

    func pause() {
    }

    func resume() {
    }

    func stop() {
    }

    func takenRecordedData() -> Signal<RecordedAudioData?, NoError> {
        return .single(nil)
    }

    func updateTrimRange(start: Double, end: Double, updatedEnd: Bool, apply: Bool) {
    }

    func addSampleTap(_ tap: @escaping (UnsafeBufferPointer<Int16>, Double) -> Void) -> Disposable {
        self.lock.lock()
        let id = self.nextTap
        self.nextTap += 1
        self.taps[id] = tap
        self.lock.unlock()
        return ActionDisposable { [weak self] in
            guard let self else {
                return
            }
            self.lock.lock()
            self.taps[id] = nil
            self.lock.unlock()
        }
    }

    /// Hands `samples` to every tap, as the recorder does from its queue.
    func push(_ samples: [Int16]) {
        self.lock.lock()
        let taps = Array(self.taps.values)
        self.lock.unlock()
        samples.withUnsafeBufferPointer { pointer in
            for tap in taps {
                tap(pointer, 16000.0)
            }
        }
    }
}

/// What a consumer got: the samples replayed from what was kept, and the live ones after.
private final class Collector: @unchecked Sendable {
    private let lock = NSLock()
    private var _replayed: [Int16] = []
    private var _live: [Int16] = []

    var replayed: [Int16] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self._replayed
    }

    var live: [Int16] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self._live
    }

    func consume(_ buffer: AVAudioPCMBuffer, _ isLive: Bool) {
        guard let channel = buffer.floatChannelData?[0] else {
            return
        }
        let samples = (0 ..< Int(buffer.frameLength)).map { Int16((channel[$0] * 32768.0).rounded()) }
        self.lock.lock()
        if isLive {
            self._live += samples
        } else {
            // Nothing is replayed after the first live buffer.
            XCTAssertTrue(self._live.isEmpty)
            self._replayed += samples
        }
        self.lock.unlock()
    }
}

/// `ChatInputDictationRecordingTap`: the voice recording's audio kept from its first moment, handed to a dictation on
/// the tap itself (the field's dictation) or on forks of it (the live card's, one per language it is heard in).
final class ChatInputDictationRecordingTapTests: XCTestCase {
    private static let rate = 16000

    /// Samples `start ..< start + count` of a recording: one value per 10 ms, so a sample tells where it was.
    private static func samples(_ start: Int, _ count: Int) -> [Int16] {
        return (start ..< start + count).map { Int16($0 / 160) }
    }

    private static func seconds(_ value: Double) -> Int {
        return Int(value * Double(ChatInputDictationRecordingTapTests.rate))
    }

    /// Pushes the recording's samples `start ..< start + count` in pieces of `pieceSize` samples (100 ms).
    private func push(_ recorder: FakeRecorder, from start: Int, count: Int, pieceSize: Int = 1600) {
        var offset = start
        while offset < start + count {
            let piece = min(pieceSize, start + count - offset)
            recorder.push(ChatInputDictationRecordingTapTests.samples(offset, piece))
            offset += piece
        }
    }

    /// Waits until the tap's queue has done everything asked of it so far.
    private func flush(_ tap: ChatInputDictationRecordingTap) {
        let done = self.expectation(description: "flushed")
        tap.fork().detach(completion: {
            done.fulfill()
        })
        self.wait(for: [done], timeout: 10.0)
    }

    private func attach(_ source: ChatInputDictationAudioSource, flushing tap: ChatInputDictationRecordingTap) -> Collector {
        let collector = Collector()
        source.attach { buffer, isLive in
            collector.consume(buffer, isLive)
        }
        self.flush(tap)
        return collector
    }

    private func detach(_ source: ChatInputDictationAudioSource) {
        let done = self.expectation(description: "detached")
        source.detach(completion: {
            done.fulfill()
        })
        self.wait(for: [done], timeout: 10.0)
    }

    func testAForkHearsWhatWasKeptThenTheLiveAudio() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        self.push(recorder, from: 0, count: 16000)
        let fork = tap.fork()
        let first = self.attach(fork, flushing: tap)
        self.push(recorder, from: 16000, count: 8000)
        self.flush(tap)
        XCTAssertEqual(first.replayed, ChatInputDictationRecordingTapTests.samples(0, 16000))
        XCTAssertEqual(first.live, ChatInputDictationRecordingTapTests.samples(16000, 8000))
        XCTAssertEqual(fork.handedOverStart, 0.0)
        // The tap goes on keeping: a later fork (another language) hears it all from the start.
        let second = self.attach(tap.fork(), flushing: tap)
        XCTAssertEqual(second.replayed, ChatInputDictationRecordingTapTests.samples(0, 24000))
        XCTAssertEqual(second.live, [])
    }

    func testAForksStopAndDetachAffectOnlyThatFork() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        self.push(recorder, from: 0, count: 16000)
        let detached = tap.fork()
        let stopped = tap.fork()
        let other = tap.fork()
        let detachedCollector = self.attach(detached, flushing: tap)
        let stoppedCollector = self.attach(stopped, flushing: tap)
        let otherCollector = self.attach(other, flushing: tap)
        self.detach(detached)
        stopped.stopListening()
        self.push(recorder, from: 16000, count: 16000)
        self.flush(tap)
        XCTAssertEqual(detachedCollector.live, [])
        XCTAssertEqual(stoppedCollector.live, [])
        XCTAssertEqual(otherCollector.live, ChatInputDictationRecordingTapTests.samples(16000, 16000))
        // The tap itself still keeps everything.
        let later = self.attach(tap.fork(), flushing: tap)
        XCTAssertEqual(later.replayed, ChatInputDictationRecordingTapTests.samples(0, 32000))
        // A stopped fork's detach still tells when its consumer has had everything.
        self.detach(stopped)
    }

    /// The session stops before its models are in (`stopListening` before `attach`): it still gets what was recorded
    /// up to then, and nothing after.
    func testAForkStoppedBeforeItIsAttachedGetsWhatWasKeptUntilThen() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        self.push(recorder, from: 0, count: 16000)
        let fork = tap.fork()
        fork.stopListening()
        self.push(recorder, from: 16000, count: 16000)
        let collector = self.attach(fork, flushing: tap)
        self.push(recorder, from: 32000, count: 8000)
        self.flush(tap)
        XCTAssertEqual(collector.replayed, ChatInputDictationRecordingTapTests.samples(0, 16000))
        XCTAssertEqual(collector.live, [])
        self.detach(fork)
    }

    /// The field's dictation attaches to the tap itself, as before forks: what was kept, then live, and the tap stops
    /// keeping. A fork made after that hears only what follows, with its time where that was.
    func testTheTapsOwnAttachIsAsBefore() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        self.push(recorder, from: 0, count: 16000)
        let collector = self.attach(tap, flushing: tap)
        self.push(recorder, from: 16000, count: 8000)
        self.flush(tap)
        XCTAssertEqual(collector.replayed, ChatInputDictationRecordingTapTests.samples(0, 16000))
        XCTAssertEqual(collector.live, ChatInputDictationRecordingTapTests.samples(16000, 8000))
        XCTAssertEqual(tap.handedOverStart, 0.0)
        let fork = tap.fork()
        let late = self.attach(fork, flushing: tap)
        XCTAssertEqual(late.replayed, [])
        XCTAssertEqual(fork.handedOverStart, 1.5)
        self.push(recorder, from: 24000, count: 1600)
        self.flush(tap)
        XCTAssertEqual(late.live, ChatInputDictationRecordingTapTests.samples(24000, 1600))
        self.detach(tap)
    }

    /// A paused recording resumed after its end was trimmed (`ManagedAudioRecorder.resume` trims the draft to the
    /// handles first): the tap keeps the same part, and the audio heard after the pause stays after it, also when it
    /// came in before the cut did.
    func testCutKeepsTheTrimmedPartAndWhatWasHeardAfterThePause() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        self.push(recorder, from: 0, count: 32000)
        tap.setPaused(true)
        self.push(recorder, from: 32000, count: 8000)
        tap.cut(keeping: 0.5 ..< 1.5)
        tap.setPaused(false)
        self.push(recorder, from: 40000, count: 8000)
        let fork = tap.fork()
        let collector = self.attach(fork, flushing: tap)
        XCTAssertEqual(collector.replayed, ChatInputDictationRecordingTapTests.samples(8000, 16000) + ChatInputDictationRecordingTapTests.samples(32000, 16000))
        XCTAssertEqual(fork.handedOverStart, 0.0)
    }

    func testCutWithoutAPauseCutsEverythingKept() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        self.push(recorder, from: 0, count: 32000)
        tap.cut(keeping: 0.5 ..< 1.5)
        let collector = self.attach(tap.fork(), flushing: tap)
        XCTAssertEqual(collector.replayed, ChatInputDictationRecordingTapTests.samples(8000, 16000))
    }

    /// The voice draft goes on in a recorder made from it: its tap starts with what the draft holds, trimmed as the
    /// recorder trims it, then hears the new recorder.
    func testASeedCarriesTheDraftIntoANewRecordersTap() {
        let first = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: first)
        self.push(first, from: 0, count: 32000)
        self.flush(tap)
        let trimmed = tap.seed(keeping: 0.5 ..< 1.5)
        let whole = tap.seed(keeping: nil)

        let second = FakeRecorder()
        let resumed = ChatInputDictationRecordingTap(recorder: second, seed: trimmed)
        second.push(ChatInputDictationRecordingTapTests.samples(90000, 1600))
        let fork = resumed.fork()
        let collector = self.attach(fork, flushing: resumed)
        XCTAssertEqual(collector.replayed, ChatInputDictationRecordingTapTests.samples(8000, 16000) + ChatInputDictationRecordingTapTests.samples(90000, 1600))
        XCTAssertEqual(fork.handedOverStart, 0.0)

        let third = ChatInputDictationRecordingTap(recorder: FakeRecorder(), seed: whole)
        let all = self.attach(third.fork(), flushing: third)
        XCTAssertEqual(all.replayed, ChatInputDictationRecordingTapTests.samples(0, 32000))
    }

    /// Past `maximumDuration` the oldest audio goes: a fork's first sample is then that far into the recording
    /// (`handedOverStart`, which the session adds to the words' times), and cut and seed ranges stay the recording's.
    func testPastTheWindowTimesStayTheRecordings() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        let total = ChatInputDictationRecordingTapTests.seconds(ChatInputDictationRecordingTap.maximumDuration + 1.0)
        self.push(recorder, from: 0, count: total)
        let fork = tap.fork()
        let collector = self.attach(fork, flushing: tap)
        let window = ChatInputDictationRecordingTapTests.seconds(ChatInputDictationRecordingTap.maximumDuration)
        XCTAssertEqual(fork.handedOverStart, 1.0)
        XCTAssertEqual(collector.replayed.count, window)
        XCTAssertEqual(collector.replayed.first, ChatInputDictationRecordingTapTests.samples(total - window, 1).first)

        // A range that starts before what is kept: the new recording's start is before the first sample kept.
        let seed = tap.seed(keeping: 0.5 ..< 100.0)
        let seeded = ChatInputDictationRecordingTap(recorder: FakeRecorder(), seed: seed)
        let seededFork = seeded.fork()
        let seededCollector = self.attach(seededFork, flushing: seeded)
        XCTAssertEqual(seededFork.handedOverStart, 0.5)
        XCTAssertEqual(seededCollector.replayed, ChatInputDictationRecordingTapTests.samples(16000, ChatInputDictationRecordingTapTests.seconds(99.0)))

        // A range inside what is kept: the trimmed recording starts at its lower bound.
        tap.cut(keeping: 100.0 ..< 140.0)
        let cutFork = tap.fork()
        let cutCollector = self.attach(cutFork, flushing: tap)
        XCTAssertEqual(cutFork.handedOverStart, 0.0)
        XCTAssertEqual(cutCollector.replayed, ChatInputDictationRecordingTapTests.samples(ChatInputDictationRecordingTapTests.seconds(100.0), ChatInputDictationRecordingTapTests.seconds(40.0)))
    }

    // MARK: - The hand-over on the recognizers' frames

    /// 40 ms, tinyasr's frame, in samples.
    private static let frame = 640

    /// Pushes `count` samples of the recording from `start`, in pieces of an odd size (a 48 kHz recorder's resampled
    /// pieces are not 100 ms either), then attaches a fork: the fork, and what it got.
    private func forkAfterPushing(_ recorder: FakeRecorder, tap: ChatInputDictationRecordingTap, from start: Int, count: Int) -> (fork: ChatInputDictationRecordingTap.Fork, collector: Collector) {
        self.push(recorder, from: start, count: count, pieceSize: 1234)
        let fork = tap.fork()
        return (fork, self.attach(fork, flushing: tap))
    }

    /// Past `maximumDuration` the oldest audio goes in whole 40 ms frames counted from the recording's start: a
    /// recognizer started over on a long recording hears its frames where the one before it heard them, so that the two
    /// time the words they both wrote of the same sound alike (the live card's seam,
    /// `chatInputDictationLiveJoinedTranscript`). What is kept is at most a frame longer than the window, never shorter.
    func testPastTheWindowTheHandOverIsOnTheFrames() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        let window = ChatInputDictationRecordingTapTests.seconds(ChatInputDictationRecordingTap.maximumDuration)
        let frame = ChatInputDictationRecordingTapTests.frame
        // 151.01 s: the window's start, 1.01 s, is a quarter of a frame past one.
        let first = self.forkAfterPushing(recorder, tap: tap, from: 0, count: window + 16160)
        XCTAssertEqual(first.fork.handedOverStart, 1.0)
        XCTAssertEqual(first.collector.replayed.count, window + 160)
        XCTAssertEqual(first.collector.replayed.first, ChatInputDictationRecordingTapTests.samples(16000, 1).first)
        // And wherever the recording is when a recognizer starts over.
        var recorded = window + 16160
        for more in [333, 7777, 640 * 3 + 1, 12345] {
            let next = self.forkAfterPushing(recorder, tap: tap, from: recorded, count: more)
            recorded += more
            let start = Int((next.fork.handedOverStart * 16000.0).rounded())
            XCTAssertEqual(start % frame, 0, "hand-over at sample \(start)")
            XCTAssertEqual(start + next.collector.replayed.count, recorded)
            XCTAssertGreaterThanOrEqual(next.collector.replayed.count, window)
            XCTAssertLessThan(next.collector.replayed.count, window + frame)
        }
    }

    /// A paused recording cut to a range that starts off the frames, before the oldest audio kept, then going on past the
    /// window: the hand-over stays on the frames of the recording before the cut, which is where the words written before
    /// it were heard (the card moves their times by the cut's start, `chatInputDictationLiveTranscript(_:keeping:)`).
    func testACutBeforeWhatIsKeptKeepsTheFramesTheWordsWereHeardOn() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        let window = ChatInputDictationRecordingTapTests.seconds(ChatInputDictationRecordingTap.maximumDuration)
        self.push(recorder, from: 0, count: window + 16160, pieceSize: 1234)
        tap.setPaused(true)
        // 0.515625 s: 8250 samples, 570 past a frame.
        tap.cut(keeping: 0.515625 ..< 200.0)
        tap.setPaused(false)
        let resumed = self.forkAfterPushing(recorder, tap: tap, from: window + 16160, count: 16208)
        // 1.484375 s in the cut recording: 2.0 s, 50 frames, in the recording before the cut.
        XCTAssertEqual(resumed.fork.handedOverStart, 1.484375)
        XCTAssertEqual(resumed.collector.replayed.count, window + 368)
        XCTAssertEqual(resumed.collector.replayed.first, ChatInputDictationRecordingTapTests.samples(32000, 1).first)
    }

    /// A cut inside what is kept, its start off the frames: the cut recording is kept from its start, which the next
    /// recognizer hears first, and past the window the hand-over is on that recognizer's frames, from the cut's start.
    func testACutInsideWhatIsKeptStartsTheFramesAtTheCut() {
        let recorder = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: recorder)
        let window = ChatInputDictationRecordingTapTests.seconds(ChatInputDictationRecordingTap.maximumDuration)
        self.push(recorder, from: 0, count: window + 16160, pieceSize: 1234)
        tap.setPaused(true)
        // 100.015625 s: 1600250 samples, past the oldest kept (16000).
        tap.cut(keeping: 100.015625 ..< 200.0)
        tap.setPaused(false)
        let atCut = tap.fork()
        let atCutCollector = self.attach(atCut, flushing: tap)
        XCTAssertEqual(atCut.handedOverStart, 0.0)
        XCTAssertEqual(atCutCollector.replayed.first, ChatInputDictationRecordingTapTests.samples(1600250, 1).first)
        self.detach(atCut)
        let later = self.forkAfterPushing(recorder, tap: tap, from: window + 16160, count: 1600208)
        XCTAssertEqual(later.fork.handedOverStart, 1.0)
        XCTAssertEqual(later.collector.replayed.count, window + 118)
    }

    /// A voice draft going on in a recorder made from it, its trim's start off the frames and before the oldest audio
    /// kept: the new tap hands over on the frames the draft's words were heard on, as a cut does.
    func testASeedKeepsTheFramesTheWordsWereHeardOn() {
        let first = FakeRecorder()
        let tap = ChatInputDictationRecordingTap(recorder: first)
        let window = ChatInputDictationRecordingTapTests.seconds(ChatInputDictationRecordingTap.maximumDuration)
        self.push(first, from: 0, count: window + 16160, pieceSize: 1234)
        self.flush(tap)
        let seed = tap.seed(keeping: 0.515625 ..< 200.0)
        let second = FakeRecorder()
        let resumed = ChatInputDictationRecordingTap(recorder: second, seed: seed)
        let next = self.forkAfterPushing(second, tap: resumed, from: window + 16160, count: 16208)
        XCTAssertEqual(next.fork.handedOverStart, 1.484375)
        XCTAssertEqual(next.collector.replayed.count, window + 368)
        XCTAssertEqual(next.collector.replayed.first, ChatInputDictationRecordingTapTests.samples(32000, 1).first)
    }
}
