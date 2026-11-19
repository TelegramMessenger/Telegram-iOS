import Foundation
import SwiftSignalKit
import AudioFeatureExtraction

/// The player's audio as analysis frames, on demand (the profile's beat analysis; the user's decision of 2026-11-13: the
/// player hands over what it decodes, no second decode of the file). While nobody listens the renderer only reads a flag.
/// While someone does, each decoded frame the renderer takes (44.1 kHz, stereo, 16-bit, `canonicalBasicStreamDescription`)
/// is copied off the renderer's queue to this tap's, where the frames are made, stamped with the stream's time; a jump in
/// the stream (a seek, the start of a listener) starts the extraction over. The frames come ahead of what is heard: the
/// renderer takes them as it fills its buffer.
public final class MediaPlayerAudioFeatureTap {
    private static let sampleRate: Double = 44100.0

    private let listeners = Atomic<Int>(value: 0)
    /// Counts the times listening started (from none): the renderer hands the audio it holds to each new start.
    private let activations = Atomic<Int>(value: 0)
    private let queue = Queue(name: "MediaPlayerAudioFeatureTap", qos: .utility)
    private let pipe = ValuePipe<[AudioFeatureFrame]>()
    /// On `queue`.
    private var extractor: AudioFeatureExtractor?
    private var nextSampleIndex: Int64?

    public init() {
    }

    /// Someone listens: the renderer copies its frames.
    var isActive: Bool {
        return self.listeners.with { $0 > 0 }
    }

    /// The current start of listening (`activations`).
    var activation: Int {
        return self.activations.with { $0 }
    }

    /// From the renderer's queue: a decoded frame's samples (interleaved stereo 16-bit) and its first sample's index.
    /// `restart`: the stream starts here whatever came before (the renderer's held audio at a new start of listening).
    func feed(_ data: Data, sampleIndex: Int64, restart: Bool = false) {
        self.queue.async { [weak self] in
            guard let self, self.isActive else {
                return
            }
            if self.extractor == nil {
                self.extractor = AudioFeatureExtractor(sampleRate: MediaPlayerAudioFeatureTap.sampleRate)
            }
            guard let extractor = self.extractor else {
                return
            }
            // A frame's index is its pts in the container's timebase, rounded to 44.1 kHz: Matroska's 1 ms rounds by up to
            // 22 samples. The stream goes on by the samples fed; only a jump over 20 ms (a seek) starts it over (the live
            // beat review's M1: a 4-sample bound restarted every frame, and nothing came out).
            let start: Int64
            if !restart, let next = self.nextSampleIndex, abs(next - sampleIndex) <= 882 {
                start = next
            } else {
                start = sampleIndex
                extractor.reset(at: Double(sampleIndex) / MediaPlayerAudioFeatureTap.sampleRate)
            }
            self.nextSampleIndex = start + Int64(data.count / 4)
            let frames = data.withUnsafeBytes { raw -> [AudioFeatureFrame] in
                return extractor.append(int16: raw.bindMemory(to: Int16.self), channels: 2)
            }
            if !frames.isEmpty {
                self.pipe.putNext(frames)
            }
        }
    }

    /// The frames while subscribed (the subscription is what turns the copying on).
    public var frames: Signal<[AudioFeatureFrame], NoError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                return EmptyDisposable
            }
            let wasIdle = self.listeners.modify { $0 + 1 } == 1
            if wasIdle {
                let _ = self.activations.modify { $0 + 1 }
            }
            let disposable = self.pipe.signal().startStrict(next: { frames in
                subscriber.putNext(frames)
            })
            return ActionDisposable { [weak self] in
                disposable.dispose()
                guard let self else {
                    return
                }
                // The last listener leaving: the next start begins a new stream (one of several leaving keeps the others'
                // going, the live beat review's M4).
                if self.listeners.modify({ $0 - 1 }) == 0 {
                    self.queue.async {
                        self.nextSampleIndex = nil
                    }
                }
            }
        }
    }
}
