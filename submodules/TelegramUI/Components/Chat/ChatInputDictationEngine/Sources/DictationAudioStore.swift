import Foundation

/// A dictation's audio, 16 kHz mono floats, addressed by absolute sample index from the start of the recording. Keeps
/// at most `capacitySeconds`; past that the oldest goes, and `droppedSampleCount` says how much did.
public struct DictationAudioStore {
    public static let sampleRate = 16000

    private let capacity: Int
    private var samples: [Float] = []
    /// The index in `samples` of `startIndex`.
    private var offset = 0

    /// The absolute index of the oldest kept sample.
    public private(set) var startIndex = 0
    /// The absolute index after the newest.
    public private(set) var endIndex = 0
    /// Samples the capacity dropped (never those `discard` let go).
    public private(set) var droppedSampleCount = 0

    public init(capacitySeconds: Double) {
        self.capacity = max(1, Int(capacitySeconds * Double(DictationAudioStore.sampleRate)))
    }

    public mutating func append(_ samples: [Float]) {
        self.samples.append(contentsOf: samples)
        self.endIndex += samples.count
        let kept = self.endIndex - self.startIndex
        if kept > self.capacity {
            let excess = kept - self.capacity
            self.droppedSampleCount += excess
            self.drop(excess)
        }
    }

    /// The kept samples in `from ..< to`, clamped to what is kept.
    public func samples(from: Int, to: Int) -> [Float] {
        let lower = max(from, self.startIndex)
        let upper = min(to, self.endIndex)
        guard lower < upper else {
            return []
        }
        let base = self.offset - self.startIndex
        return Array(self.samples[(lower + base) ..< (upper + base)])
    }

    /// Lets go of everything before `index`.
    public mutating func discard(before index: Int) {
        let target = min(index, self.endIndex)
        guard target > self.startIndex else {
            return
        }
        self.drop(target - self.startIndex)
    }

    private mutating func drop(_ count: Int) {
        self.startIndex += count
        self.offset += count
        // Compact now and then rather than on every chunk.
        if self.offset > self.capacity / 4 || self.offset == self.samples.count {
            self.samples.removeFirst(self.offset)
            self.offset = 0
        }
    }
}
