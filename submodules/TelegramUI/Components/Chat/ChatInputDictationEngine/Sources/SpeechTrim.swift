import Foundation

/// The speech in a recording, by energy (the integration guide, §5): the audio in 30 ms frames, each frame's energy in
/// dB, kept when above the 10th-percentile frame energy + 12 dB (at least −55 dB), with 200 ms (7 frames) of margin on
/// each side; the kept frames joined are the speech tinylid hears, and their length is the "speech seconds" every rule
/// counts in. Incremental over one recording (16 kHz mono): the threshold is recomputed over all frames so far at
/// every query, and a partial trailing frame waits for its rest. Values only.
public struct SpeechTrim {
    public static let frameSamples = 480
    public static let marginFrames = 7
    public static let percentile = 0.10
    public static let aboveQuiet = 12.0
    public static let floorDecibels = -55.0

    /// Each full frame's energy, dB.
    public private(set) var energies: [Double] = []
    private var pending: [Float] = []

    public init() {
    }

    public mutating func append(_ samples: [Float]) {
        guard !samples.isEmpty else {
            return
        }
        self.pending += samples
        let frame = SpeechTrim.frameSamples
        var offset = 0
        while self.pending.count - offset >= frame {
            self.energies.append(SpeechTrim.energy(self.pending[offset ..< offset + frame]))
            offset += frame
        }
        if offset > 0 {
            self.pending.removeFirst(offset)
        }
    }

    /// The kept audio as sample ranges in order, cut at `limitSamples` of kept audio.
    public func keptRanges(limitSamples: Int? = nil) -> [Range<Int>] {
        return SpeechTrim.ranges(self.energies, limitSamples: limitSamples)
    }

    /// The kept audio's length.
    public var speechSeconds: Double {
        let samples = self.keptRanges().reduce(0) { $0 + $1.count }
        return Double(samples) / Double(DictationAudioStore.sampleRate)
    }

    /// The time since the last kept frame ended (its margin included); nil before any speech.
    public var silenceAfterSpeechSeconds: Double? {
        guard let last = self.keptRanges().last else {
            return nil
        }
        let end = self.energies.count * SpeechTrim.frameSamples
        return Double(end - last.upperBound) / Double(DictationAudioStore.sampleRate)
    }

    /// The kept ranges of a whole recording (its full frames).
    public static func keptRanges(of samples: [Float], limitSamples: Int? = nil) -> [Range<Int>] {
        let frame = SpeechTrim.frameSamples
        var energies: [Double] = []
        energies.reserveCapacity(samples.count / frame)
        var offset = 0
        while samples.count - offset >= frame {
            energies.append(SpeechTrim.energy(samples[offset ..< offset + frame]))
            offset += frame
        }
        return SpeechTrim.ranges(energies, limitSamples: limitSamples)
    }

    private static func energy(_ frame: ArraySlice<Float>) -> Double {
        var sum: Double = 0.0
        for sample in frame {
            sum += Double(sample) * Double(sample)
        }
        return 10.0 * log10(sum / Double(frame.count) + 1e-12)
    }

    private static func ranges(_ energies: [Double], limitSamples: Int?) -> [Range<Int>] {
        guard !energies.isEmpty else {
            return []
        }
        let sorted = energies.sorted()
        let quiet = sorted[Int(Double(sorted.count - 1) * SpeechTrim.percentile)]
        let threshold = max(quiet + SpeechTrim.aboveQuiet, SpeechTrim.floorDecibels)
        var kept = [Bool](repeating: false, count: energies.count)
        for index in energies.indices where energies[index] > threshold {
            let from = max(0, index - SpeechTrim.marginFrames)
            let to = min(energies.count - 1, index + SpeechTrim.marginFrames)
            for marked in from ... to {
                kept[marked] = true
            }
        }
        var result: [Range<Int>] = []
        // Nil: no limit.
        var remaining = limitSamples
        var start: Int?
        for index in 0 ... energies.count {
            let isKept = index < energies.count && kept[index]
            if isKept, start == nil {
                start = index
            } else if !isKept, let first = start {
                start = nil
                let lower = first * SpeechTrim.frameSamples
                var upper = index * SpeechTrim.frameSamples
                if let left = remaining {
                    upper = min(upper, lower + left)
                }
                if upper > lower {
                    result.append(lower ..< upper)
                    remaining = remaining.map { $0 - (upper - lower) }
                }
                if let left = remaining, left <= 0 {
                    break
                }
            }
        }
        return result
    }
}
