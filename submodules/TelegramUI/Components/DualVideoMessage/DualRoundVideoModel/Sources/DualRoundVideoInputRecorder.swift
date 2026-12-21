import Foundation

/// Logs the layout animator's inputs (`DualRoundVideoLayoutAnimator.inputObserver`) on the host clock and maps them
/// onto the file's time, part by part: a recording is one or more parts (segments), joined with no time between
/// them.
///
/// - Before the first part: negative times, so the replay starts in what was picked before recording began.
/// - Inside part k: the part's offset in the file plus the time since it began.
/// - Between parts: held, then put at the start of the next part, in order.
/// - After the last part ended, with none to follow: never in `inputs`.
public final class DualRoundVideoInputRecorder {
    public let initialState: DualRoundVideoState

    private let lock = NSLock()
    private var stamped: [DualRoundVideoTimedInput] = []
    private var held: [(input: DualRoundVideoLayoutInput, hostTime: Double)] = []
    private var segment: (hostStart: Double, fileOffset: Double)?
    private var hadSegment = false

    public init(initialState: DualRoundVideoState) {
        self.initialState = initialState
    }

    public func record(_ input: DualRoundVideoLayoutInput, at hostTime: Double) {
        self.lock.lock()
        defer { self.lock.unlock() }
        if let segment = self.segment {
            self.stamped.append(DualRoundVideoTimedInput(time: segment.fileOffset + (hostTime - segment.hostStart), input: input))
        } else {
            self.held.append((input, hostTime))
        }
    }

    /// A part of the file begins at `hostTime`, `fileOffset` seconds into the file.
    public func beginSegment(at hostTime: Double, fileOffset: Double) {
        self.lock.lock()
        defer { self.lock.unlock() }
        for item in self.held {
            let time = self.hadSegment ? fileOffset : fileOffset + (item.hostTime - hostTime)
            self.stamped.append(DualRoundVideoTimedInput(time: time, input: item.input))
        }
        self.held = []
        self.segment = (hostTime, fileOffset)
        self.hadSegment = true
    }

    public func endSegment(at hostTime: Double) {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.segment = nil
    }

    /// Every input so far, in file time.
    public var inputs: [DualRoundVideoTimedInput] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.stamped
    }
}
