import Foundation

/// A video's audio cut into pieces recognized on their own (the speech guide of 2026-11-24, §8.5): 30 s each, cut at the
/// quietest 100 ms within 2 s of the nominal boundary, recognized with 1.5 s more on both sides, of which only the words
/// whose middle is inside the cuts are kept.
public struct VideoCaptionsChunks: Equatable {
    public static let length: Double = 30.0
    public static let cutSearch: Double = 2.0
    public static let overlap: Double = 1.5
    /// A shorter rest of the video belongs to the chunk before it.
    static let minimumLastLength: Double = 5.0

    public let duration: Double
    public let count: Int

    public init(duration: Double) {
        self.duration = max(0.0, duration)
        self.count = max(1, Int(((self.duration - VideoCaptionsChunks.minimumLastLength) / VideoCaptionsChunks.length).rounded(.up)))
    }

    /// The chunk whose nominal range has `time`.
    public func index(at time: Double) -> Int {
        guard time.isFinite else {
            return 0
        }
        return min(self.count - 1, max(0, Int(time / VideoCaptionsChunks.length)))
    }

    /// The nominal start of chunk `index` (its first boundary); the duration past the last.
    public func boundary(_ index: Int) -> Double {
        if index <= 0 {
            return 0.0
        }
        if index >= self.count {
            return self.duration
        }
        return Double(index) * VideoCaptionsChunks.length
    }

    /// The audio chunk `index` needs: its range, the cuts' search and the overlap.
    public func audioRange(_ index: Int) -> Range<Double> {
        let margin = VideoCaptionsChunks.cutSearch + VideoCaptionsChunks.overlap
        let lower = index <= 0 ? 0.0 : max(0.0, self.boundary(index) - margin)
        let upper = index >= self.count - 1 ? self.duration : min(self.duration, self.boundary(index + 1) + margin)
        return lower ..< max(lower, upper)
    }

    /// The middle of the quietest 100 ms within `cutSearch` of `boundary`, in `samples` (16 kHz) that start at `start`.
    public static func cut(boundary: Double, samples: [Float], start: Double, sampleRate: Double = 16000.0) -> Double {
        let window = Int(0.1 * sampleRate)
        let step = Int(0.01 * sampleRate)
        let first = max(0, Int(((boundary - VideoCaptionsChunks.cutSearch - start) * sampleRate).rounded()))
        let last = min(samples.count, Int(((boundary + VideoCaptionsChunks.cutSearch - start) * sampleRate).rounded()))
        if last - first < window {
            return boundary
        }
        var bestEnergy = Float.greatestFiniteMagnitude
        var bestMiddle = boundary
        samples.withUnsafeBufferPointer { samples in
            var position = first
            while position + window <= last {
                var energy: Float = 0.0
                for index in position ..< (position + window) {
                    energy += samples[index] * samples[index]
                }
                let middle = start + (Double(position) + Double(window) / 2.0) / sampleRate
                // Equally quiet (digital silence): the nearest to the boundary.
                if energy < bestEnergy || (energy == bestEnergy && abs(middle - boundary) < abs(bestMiddle - boundary)) {
                    bestEnergy = energy
                    bestMiddle = middle
                }
                position += step
            }
        }
        return bestMiddle
    }

    /// The part of `samples` (from `start`) recognized for a chunk cut at `cuts`, with where it starts. A nil cut is the
    /// video's own end.
    public static func recognized(samples: [Float], start: Double, lowerCut: Double?, upperCut: Double?, sampleRate: Double = 16000.0) -> (samples: [Float], start: Double) {
        var lower = 0
        if let lowerCut {
            lower = min(samples.count, max(0, Int(((lowerCut - VideoCaptionsChunks.overlap - start) * sampleRate).rounded())))
        }
        var upper = samples.count
        if let upperCut {
            upper = min(samples.count, max(lower, Int(((upperCut + VideoCaptionsChunks.overlap - start) * sampleRate).rounded())))
        }
        return (Array(samples[lower ..< upper]), start + Double(lower) / sampleRate)
    }

    /// The words, at video time, whose middle is inside the cuts.
    public static func kept(_ words: [CaptionWord], lowerCut: Double?, upperCut: Double?) -> [CaptionWord] {
        return words.filter { word in
            let middle = (word.start + word.end) / 2.0
            if let lowerCut, middle < lowerCut {
                return false
            }
            if let upperCut, middle >= upperCut {
                return false
            }
            return true
        }
    }
}
