import Foundation
import XCTest
import CoreMedia
import ImageIO
import SwiftSignalKit
@testable import TelegramCallsUI

/// Pins `ScreencastSourceArbiter`: of several screen-share sources (the ReplayKit extension's
/// buffer, the in-app ScreenCaptureKit capture) only the first to become active feeds the call,
/// so one screencast never has two producers.
final class ScreencastSourceArbiterTests: XCTestCase {
    func testFirstActiveSourceWins() {
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { _ in })
        let sink = FakeScreencastVideoSink()
        arbiter.attach(sink: sink, audioData: { _ in })
        let recorder = ActiveRecorder(arbiter.isActive)

        a.setActive(true)
        XCTAssertEqual(recorder.last, true)

        b.setActive(true)
        XCTAssertEqual(b.stopCount, 1)
        XCTAssertEqual(recorder.last, true)

        a.deliverFrame()
        b.deliverFrame()
        XCTAssertEqual(sink.frameCount, 1)
    }

    func testActiveEndsWhenWinnerEnds() {
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { _ in })
        let sink = FakeScreencastVideoSink()
        arbiter.attach(sink: sink, audioData: { _ in })
        let recorder = ActiveRecorder(arbiter.isActive)

        a.setActive(true)
        a.setActive(false)
        XCTAssertEqual(recorder.last, false)

        b.setActive(true)
        XCTAssertEqual(recorder.last, true)
        XCTAssertEqual(b.stopCount, 0)
        b.deliverFrame()
        XCTAssertEqual(sink.frameCount, 1)
    }

    func testStopStopsOnlyTheWinner() {
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { _ in })
        let sink = FakeScreencastVideoSink()
        arbiter.attach(sink: sink, audioData: { _ in })

        a.setActive(true)
        arbiter.stop(sink: sink)
        XCTAssertEqual(a.stopCount, 1)
        XCTAssertEqual(b.stopCount, 0)
    }

    func testDetachedSinkGetsNoFrames() {
        let a = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a], log: { _ in })
        let sink = FakeScreencastVideoSink()
        arbiter.attach(sink: sink, audioData: { _ in })

        a.setActive(true)
        a.deliverFrame()
        arbiter.detach(sink: sink)
        a.deliverFrame()
        XCTAssertEqual(sink.frameCount, 1)
    }

    func testDetachingTheSinkDetachesTheArbiterFromItsSources() {
        // A call that goes away must let go of the sources at once (the in-app capture stops or is
        // handed over on that), not whenever the arbiter happens to be freed.
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { _ in })
        let sink = FakeScreencastVideoSink()
        arbiter.attach(sink: sink, audioData: { _ in })
        XCTAssertTrue(a.hasSink)

        arbiter.detach(sink: sink)
        XCTAssertFalse(a.hasSink)
        XCTAssertFalse(b.hasSink)
    }

    func testAttachingAgainReattachesToTheSources() {
        let a = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a], log: { _ in })
        let s1 = FakeScreencastVideoSink()
        let s2 = FakeScreencastVideoSink()
        arbiter.attach(sink: s1, audioData: { _ in })
        arbiter.detach(sink: s1)

        arbiter.attach(sink: s2, audioData: { _ in })
        XCTAssertTrue(a.hasSink)
        a.setActive(true)
        a.deliverFrame()
        XCTAssertEqual(s2.frameCount, 1)
    }

    func testAudioReachesTheSinkOfTheWinnerOnly() {
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { _ in })
        var received: [Data] = []
        arbiter.attach(sink: FakeScreencastVideoSink(), audioData: { received.append($0) })

        a.setActive(true)
        b.setActive(true)
        a.deliverAudio(Data([1]))
        b.deliverAudio(Data([2]))
        XCTAssertEqual(received, [Data([1])])
    }

    func testStaleSinkCannotDetachOrStop() {
        let a = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a], log: { _ in })
        let s1 = FakeScreencastVideoSink()
        let s2 = FakeScreencastVideoSink()
        arbiter.attach(sink: s1, audioData: { _ in })
        a.setActive(true)
        arbiter.attach(sink: s2, audioData: { _ in })

        arbiter.detach(sink: s1)
        arbiter.stop(sink: s1)
        XCTAssertEqual(a.stopCount, 0)
        a.deliverFrame()
        XCTAssertEqual(s1.frameCount, 0)
        XCTAssertEqual(s2.frameCount, 1)

        arbiter.stop(sink: s2)
        XCTAssertEqual(a.stopCount, 1)
    }

    func testALoserThatBecameActiveWhileDetachedIsStoppedOnTheNextAttach() {
        // With no sink the arbiter holds no source, so its stop of a loser does nothing then.
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { _ in })
        let s1 = FakeScreencastVideoSink()
        arbiter.attach(sink: s1, audioData: { _ in })
        a.setActive(true)
        arbiter.detach(sink: s1)

        b.setActive(true)
        XCTAssertEqual(b.stopCount, 0)

        let s2 = FakeScreencastVideoSink()
        arbiter.attach(sink: s2, audioData: { _ in })
        XCTAssertEqual(b.stopCount, 1)
        a.deliverFrame()
        b.deliverFrame()
        XCTAssertEqual(s2.frameCount, 1)
    }

    func testALoserStillActiveWhenTheWinnerEndsTakesOver() {
        // A source whose stop has no effect keeps sharing; once the winner ends it is the share.
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        b.ignoresStop = true
        var logLines: [String] = []
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { logLines.append($0) })
        let sink = FakeScreencastVideoSink()
        var received: [Data] = []
        arbiter.attach(sink: sink, audioData: { received.append($0) })
        let recorder = ActiveRecorder(arbiter.isActive)

        a.setActive(true)
        b.setActive(true)
        XCTAssertEqual(b.stopCount, 1)
        a.setActive(false)

        XCTAssertEqual(recorder.values, [false, true])
        b.deliverFrame()
        b.deliverAudio(Data([2]))
        XCTAssertEqual(sink.frameCount, 1)
        XCTAssertEqual(received, [Data([2])])
        XCTAssertTrue(logLines.contains("frame source 1 takes over the share"))

        arbiter.stop(sink: sink)
        XCTAssertEqual(b.stopCount, 2)
    }

    func testALoserThatStoppedDoesNotTakeOver() {
        let a = FakeScreencastFrameSource()
        let b = FakeScreencastFrameSource()
        let arbiter = ScreencastSourceArbiter(sources: [a, b], log: { _ in })
        let sink = FakeScreencastVideoSink()
        arbiter.attach(sink: sink, audioData: { _ in })
        let recorder = ActiveRecorder(arbiter.isActive)

        a.setActive(true)
        b.setActive(true)
        a.setActive(false)
        XCTAssertEqual(recorder.values, [false, true, false])
    }
}

private final class ActiveRecorder {
    private(set) var values: [Bool] = []
    private var disposable: Disposable?

    var last: Bool? {
        return self.values.last
    }

    init(_ signal: Signal<Bool, NoError>) {
        self.disposable = signal.start(next: { [weak self] value in
            self?.values.append(value)
        })
    }

    deinit {
        self.disposable?.dispose()
    }
}

private func makeEmptySampleBuffer() -> CMSampleBuffer {
    var sampleBuffer: CMSampleBuffer?
    let status = CMSampleBufferCreate(allocator: kCFAllocatorDefault, dataBuffer: nil, dataReady: true, makeDataReadyCallback: nil, refcon: nil, formatDescription: nil, sampleCount: 0, sampleTimingEntryCount: 0, sampleTimingArray: nil, sampleSizeEntryCount: 0, sampleSizeArray: nil, sampleBufferOut: &sampleBuffer)
    precondition(status == noErr)
    return sampleBuffer!
}

private final class FakeScreencastVideoSink: ScreencastVideoSink {
    private(set) var frameCount = 0

    func injectSampleBuffer(_ sampleBuffer: CMSampleBuffer, rotation: CGImagePropertyOrientation, completion: @escaping () -> Void) {
        self.frameCount += 1
        completion()
    }
}

/// Follows the `ScreencastFrameSource` contract: one current sink, compared by identity;
/// `detach`/`stop` from any other sink do nothing.
private final class FakeScreencastFrameSource: ScreencastFrameSource {
    private let isActivePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    var isActive: Signal<Bool, NoError> {
        return self.isActivePromise.get()
    }

    private var currentSink: ScreencastVideoSink?
    private var audioData: ((Data) -> Void)?
    private(set) var stopCount = 0
    /// A source whose share keeps running when told to stop (the stop is still counted).
    var ignoresStop = false

    var hasSink: Bool {
        return self.currentSink != nil
    }

    func setActive(_ value: Bool) {
        self.isActivePromise.set(value)
    }

    func deliverFrame() {
        self.currentSink?.injectSampleBuffer(makeEmptySampleBuffer(), rotation: .up, completion: {})
    }

    func deliverAudio(_ data: Data) {
        self.audioData?(data)
    }

    func attach(sink: ScreencastVideoSink, audioData: @escaping (Data) -> Void) {
        self.currentSink = sink
        self.audioData = audioData
    }

    func detach(sink: ScreencastVideoSink) {
        if self.currentSink === sink {
            self.currentSink = nil
            self.audioData = nil
        }
    }

    func stop(sink: ScreencastVideoSink) {
        if self.currentSink === sink {
            self.stopCount += 1
            if !self.ignoresStop {
                self.setActive(false)
            }
        }
    }
}
