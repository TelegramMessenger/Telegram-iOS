import XCTest
import SwiftSignalKit
import AudioFeatureExtraction
@testable import UniversalMediaPlayer

/// The player's on-demand analysis tap (the profile's beat analysis): continuity across the decoder's frames, and across
/// listeners coming and going.
final class MediaPlayerAudioFeatureTapTests: XCTestCase {
    /// `frames` decoder frames of `samples` stereo samples each: a tone, 16-bit interleaved.
    private func pcm(samples: Int) -> Data {
        var values = [Int16](repeating: 0, count: samples * 2)
        for i in 0 ..< samples {
            let v = Int16(8000.0 * sin(Double(i) * 0.05))
            values[i * 2] = v
            values[i * 2 + 1] = v
        }
        return values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// Waits for the tap's queue: frames come out asynchronously.
    private func collect(_ tap: MediaPlayerAudioFeatureTap, feed: () -> Void, count: Int) -> [AudioFeatureFrame] {
        var frames: [AudioFeatureFrame] = []
        let done = self.expectation(description: "frames")
        done.assertForOverFulfill = false
        let disposable = tap.frames.startStrict(next: { batch in
            frames.append(contentsOf: batch)
            if frames.count >= count {
                done.fulfill()
            }
        })
        feed()
        self.wait(for: [done], timeout: 5.0)
        disposable.dispose()
        return frames
    }

    /// A container's coarse timebase (Matroska's 1 ms) rounds each frame's index by up to 22 samples: that is the same
    /// stream, not a jump, so the frames flow (the live beat review's M1: they never filled a window).
    func testJitteredIndicesAreOneStream() {
        let tap = MediaPlayerAudioFeatureTap()
        let frameSamples = 1152
        let frameCount = 40
        let jitter: [Int64] = [0, 21, -18, 9, -22, 15]
        let frames = self.collect(tap, feed: {
            for k in 0 ..< frameCount {
                let index = Int64(k * frameSamples) + jitter[k % jitter.count]
                tap.feed(self.pcm(samples: frameSamples), sampleIndex: index)
            }
        }, count: 80)
        // 46080 samples make (46080 − 2048) / 512 + 1 = 86 frames when nothing restarts.
        XCTAssertGreaterThanOrEqual(frames.count, 80)
        for (a, b) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(b.time - a.time, 512.0 / 44100.0, accuracy: 1e-6)
        }
    }

    /// One listener leaving does not restart the stream for another still listening (the live beat review's M4).
    func testOneListenerLeavingKeepsTheOthersStream() {
        let tap = MediaPlayerAudioFeatureTap()
        let frameSamples = 4096
        var frames: [AudioFeatureFrame] = []
        let done = self.expectation(description: "frames")
        done.assertForOverFulfill = false
        let staying = tap.frames.startStrict(next: { batch in
            frames.append(contentsOf: batch)
            if frames.count >= 60 {
                done.fulfill()
            }
        })
        let leaving = tap.frames.startStrict(next: { _ in })
        for k in 0 ..< 4 {
            tap.feed(self.pcm(samples: frameSamples), sampleIndex: Int64(k * frameSamples))
        }
        leaving.dispose()
        for k in 4 ..< 10 {
            tap.feed(self.pcm(samples: frameSamples), sampleIndex: Int64(k * frameSamples))
        }
        self.wait(for: [done], timeout: 5.0)
        staying.dispose()
        for (a, b) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(b.time - a.time, 512.0 / 44100.0, accuracy: 1e-6, "the stream restarted at \(b.time)")
        }
    }

    /// A real jump (a seek: more than 20 ms) starts the stream over at the new place.
    func testJumpStartsOver() {
        let tap = MediaPlayerAudioFeatureTap()
        let frameSamples = 4096
        let frames = self.collect(tap, feed: {
            for k in 0 ..< 4 {
                tap.feed(self.pcm(samples: frameSamples), sampleIndex: Int64(k * frameSamples))
            }
            for k in 0 ..< 4 {
                tap.feed(self.pcm(samples: frameSamples), sampleIndex: 441000 + Int64(k * frameSamples))
            }
        }, count: 50)
        XCTAssertTrue(frames.contains(where: { abs($0.time - 10.0) < 1e-6 }), "no frame at the seek's place")
    }
}
