import Foundation
import QuartzCore

extension MotionTimeline {
    /// This timeline's vertices up to the first one at or after layer-local `time` (all of them when none is), on its
    /// begin time: an exact prefix, which plays what this timeline plays until that vertex and rests there.
    public func prefix(reaching time: CFTimeInterval) -> MotionTimeline {
        let t = time - beginTime
        guard let index = vertices.firstIndex(where: { $0.t >= t - 1e-9 }), index < vertices.count - 1 else {
            return self
        }
        return MotionTimeline(beginTime: beginTime, vertices: Array(vertices[0 ... index]))
    }
}

/// Records a motion that starts now in two turns: its head in the turn that launches it, the whole timeline after that
/// turn's commit (the jump at a fling's lift, 2026-11-21).
///
/// A flight's `beginTime` is explicit, stamped at the top of the release turn (`PhysicsScrollEngine.launchFlight`), so
/// the first frame shows the path at that frame's time whenever the turn commits: every frame the turn overruns is a
/// frame of travel the content jumps at the lift. Recording a header on the whole flight runs its pass at every vertex
/// (hundreds on a fling); measured on the simulator in Settings v2, that turn committed 35–65 ms after the launch,
/// where chat history (nothing recorded) committed in about 1 ms. The head is the prefix up to `horizon` past now: a few
/// dozen vertices. The whole recording replaces it on the same begin time and shares its vertices, so the swap is exact
/// as long as it lands before the head runs out; the tail turn took up to 70 ms there, inside the 250 ms horizon.
///
/// Only a launch is split: a timeline that began within `launchWindow` of now. A splice's republication, a layout's
/// re-record and a brake come while the content already moves, and a head there would replace a whole recording with a
/// shorter one.
public final class MotionBakeStaging {
    /// How far past now the head reaches: past the tail's landing (the release turn, then the whole recording's turn and
    /// commit), with room for a slower device.
    public static let horizon: TimeInterval = 0.25
    /// A timeline that began at most this long before now is a launch.
    public static let launchWindow: TimeInterval = 0.05
    /// Set on the transaction a tail runs in.
    public static let tailTransactionKey = "MotionBakeStaging.tail"

    private let now: () -> CFTimeInterval
    private let scheduleAfterCommit: (@escaping () -> Void) -> Void
    private var generation = 0
    /// A head is installed and the whole recording is still to come.
    public private(set) var isTailPending = false

    /// `now`: the clock the timelines are on (layer-local time equals media time unless a layer's speed changed).
    /// `scheduleAfterCommit`: runs a block in a turn after the current one's commit (`afterCommit`; tests run it by hand).
    public init(now: @escaping () -> CFTimeInterval = { CACurrentMediaTime() },
                scheduleAfterCommit: @escaping (@escaping () -> Void) -> Void = MotionBakeStaging.afterCommit) {
        self.now = now
        self.scheduleAfterCommit = scheduleAfterCommit
    }

    /// What to record of `timeline` now. A launch running past `now + horizon` gives its head, and `tail` (which records
    /// the whole timeline) is scheduled after this turn's commit; anything else gives `timeline` itself. An earlier
    /// pending tail is dropped either way.
    public func stage(_ timeline: MotionTimeline, tail: @escaping () -> Void) -> MotionTimeline {
        self.cancel()
        let now = self.now()
        guard now - timeline.beginTime <= Self.launchWindow else {
            return timeline
        }
        let head = timeline.prefix(reaching: max(now, timeline.beginTime) + Self.horizon)
        guard head.vertices.count < timeline.vertices.count else {
            return timeline
        }
        let generation = self.generation
        self.isTailPending = true
        self.scheduleAfterCommit { [weak self] in
            guard let self, self.generation == generation, self.isTailPending else {
                return
            }
            self.isTailPending = false
            // One transaction for the whole tail, as the release turn's implicit one was for the head: a pass that opens
            // its own at every vertex would otherwise commit to the render server at each (Settings v2: 12% of a tail).
            CATransaction.begin()
            CATransaction.setValue(true, forKey: Self.tailTransactionKey)
            tail()
            CATransaction.commit()
        }
        return head
    }

    /// Drops a pending tail (the bake ended, settled, braked or was replaced).
    public func cancel() {
        self.generation &+= 1
        self.isTailPending = false
    }

    /// Runs `block` on the main thread in a turn after the current turn's Core Animation commit. A block queued straight
    /// to the main queue from a touch's turn can run before that turn's commit (the run loop drains the main queue
    /// before its before-waiting observers, which commit), and would hold it: so the queueing happens from a one-shot
    /// before-waiting observer ordered after Core Animation's commit.
    public static func afterCommit(_ block: @escaping () -> Void) {
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, false, CFIndex.max) { _, _ in
            DispatchQueue.main.async(execute: block)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    }
}
