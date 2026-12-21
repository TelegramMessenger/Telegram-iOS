import Foundation

/// The layout of a recorded message at any time of its file: its logged inputs applied in order to a fresh
/// animator, each at its own time, up to the time asked for. Asked for a time before an input it already applied
/// (playback looped, or was seeked back), it starts over: the animator keeps no history to go back to.
public final class DualRoundVideoLayoutReplay {
    private let initialState: DualRoundVideoState
    private let inputs: [DualRoundVideoTimedInput]
    private let lock = NSLock()
    private var animator: DualRoundVideoLayoutAnimator
    private var applied = 0

    public init(initialState: DualRoundVideoState, inputs: [DualRoundVideoTimedInput]) {
        self.initialState = initialState
        self.inputs = inputs
        self.animator = DualRoundVideoLayoutAnimator(state: initialState)
    }

    public func layout(at time: Double) -> DualRoundVideoLayout {
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.applied > 0, self.inputs[self.applied - 1].time > time {
            self.animator = DualRoundVideoLayoutAnimator(state: self.initialState)
            self.applied = 0
        }
        while self.applied < self.inputs.count, self.inputs[self.applied].time <= time {
            let input = self.inputs[self.applied]
            self.animator.apply(input.input, at: input.time)
            self.applied += 1
        }
        return self.animator.layout(at: time)
    }
}
