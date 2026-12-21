import Foundation
import UIKit
import CoreList

/// A layer subtree recorded onto a scroll motion (`ProfileHeaderBake`'s shape; it began as chat list v2's header recording,
/// its design section 9). The host's pass runs once per vertex of a flight's timeline in `.record` mode and the subtree is
/// captured (`MotionBakeLayerRecorder`); the poses play as keyframe animations on the flight's vertices and begin time, in
/// phase with the content on the render server whatever the main thread does. The begin time is on the content's clock
/// (a CoreList flight's is its scroll host layer's), which each `bake` names, and every recorded layer gets it in its
/// own time. The timeline gets a vertex where the content crosses a kink of the pose, so the linear keyframes stay on
/// it. A flight whose whole path gives the pass one input records nothing.
public final class MotionBake {
    public enum PassMode {
        /// Write the header at the offset (a drag, a layout, a motion's end).
        case apply
        /// Write the header at one vertex of a recording.
        case record
        /// A tick of a recorded motion: update state only, write no geometry.
        case events
    }

    /// What a recording captures beyond geometry, opacity, visibility and corner radius.
    public struct Captures: OptionSet {
        public let rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        /// The private `cornerRadii` (`CACornerRadii`), where native glass keeps its shape (`UIView.cornerConfiguration`):
        /// keyframes on it drive the glass and its container's merge on the render server.
        public static let cornerRadii = Captures(rawValue: 1 << 0)
        /// `contents`, played discrete (a sticker's frames).
        public static let contents = Captures(rawValue: 1 << 1)
        /// Every layer's `mask` with its subtree, as layers of the recording (a sticker drawn through a mask, the legacy
        /// glass's rim).
        public static let masks = Captures(rawValue: 1 << 2)
    }

    /// The layers recorded, asked once per recording: each with its subtree.
    private let roots: () -> [CALayer]
    private let captures: Captures
    private let inputKey: (CGFloat) -> CGFloat
    private let kinks: () -> [CGFloat]
    /// Layers whose descendants a recording skips (their own pose is still recorded): subtrees the pass cannot change
    /// over the motion about to be recorded, asked once per recording.
    private let excludedSubtrees: () -> [CALayer]
    /// The header's pass; false when it declined to apply (it defers scroll application), so nothing is recorded.
    private let pass: (CGFloat, PassMode) -> Bool
    private var recording: MotionBakeRecording?
    /// A launch's recording is made in two turns: its head now, the whole after the commit (`MotionBakeStaging`).
    private let staging: MotionBakeStaging
    /// The motion being recorded, whole: what `rebake`, `tick` and `settle` read while only its head is installed.
    private var motion: MotionTimeline?
    /// The layer whose local time the motion is on (`bake(_:clock:)`).
    private let clock: MotionClock
    /// The calling thread's CPU time in nanoseconds, which the recording's cost is measured in.
    private let threadCPUTime: () -> UInt64

    /// The last recording's keyframes (kinks included, a run of equal inputs by its ends), passes run, wall time and the main thread's own CPU time (the
    /// budget's measure: wall time also counts whatever else the machine runs).
    public private(set) var lastCost: (vertices: Int, passes: Int, milliseconds: Double, cpuMilliseconds: Double)?
    /// The last recording's main-thread CPU time by part: the header's passes, the layer captures, building and
    /// installing the animations.
    public private(set) var lastCostBreakdown: (pass: Double, capture: Double, install: Double)?

    /// `staging`: by default on the clock of the motion being recorded. `threadCPUTime`: the calling thread's CPU clock.
    public init(roots: @escaping () -> [CALayer], captures: Captures = [], inputKey: @escaping (CGFloat) -> CGFloat, kinks: @escaping () -> [CGFloat], excludedSubtrees: @escaping () -> [CALayer] = { [] }, staging: MotionBakeStaging? = nil, threadCPUTime: @escaping () -> UInt64 = { clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) }, pass: @escaping (CGFloat, PassMode) -> Bool) {
        let clock = MotionClock()
        self.clock = clock
        self.staging = staging ?? MotionBakeStaging(now: {
            return clock.now()
        })
        self.roots = roots
        self.captures = captures
        self.inputKey = inputKey
        self.kinks = kinks
        self.excludedSubtrees = excludedSubtrees
        self.threadCPUTime = threadCPUTime
        self.pass = pass
    }

    public var isBaked: Bool {
        return self.recording != nil || self.staging.isTailPending
    }

    /// The timeline being played (kink vertices included, a run of equal inputs by its ends), while baked.
    public var timeline: MotionTimeline? {
        return self.recording?.timeline
    }

    /// Records the header over `timeline` (reference offsets in channel 0) in place of any earlier recording. A launch
    /// running past `MotionBakeStaging.horizon` records its head now and the whole timeline after this turn's commit, so
    /// the turn that starts the content's flight commits in time for its first frame.
    ///
    /// `clock`: the layer whose local time `timeline` is on, as `tick(at:)`'s times are (a CoreList flight's:
    /// `CoreListView.scrollGestureHostView`'s layer); nil for media time, as in `CALayer.convertTime(_:from:)`.
    public func bake(_ timeline: MotionTimeline, clock: CALayer?) {
        self.clock.layer = clock
        self.bakeOnCurrentClock(timeline)
    }

    private func bakeOnCurrentClock(_ timeline: MotionTimeline) {
        self.motion = timeline
        let now = self.staging.stage(timeline, tail: { [weak self] in
            self?.record(timeline)
        })
        self.record(now)
    }

    private func record(_ timeline: MotionTimeline) {
        guard let last = timeline.vertices.last else {
            return
        }
        let finalOffset = last.channels.first ?? 0.0
        guard timeline.vertices.count > 1 else {
            self.removeRecording(applyingAt: finalOffset)
            return
        }
        let start = CACurrentMediaTime()
        let startCPU = self.threadCPUTime()
        let path = motionBakeInsertingKinkVertices(timeline.vertices.map { MotionBakeVertex(t: $0.t, offset: $0.channels.first ?? 0.0) }, kinks: self.kinks())
        let pathKeys = path.map { self.inputKey($0.offset) }
        if let firstKey = pathKeys.first, pathKeys.allSatisfy({ $0 == firstKey }) {
            // The header holds one pose over the whole path.
            self.removeRecording(applyingAt: finalOffset)
            return
        }
        // A run of equal inputs holds one pose, so only its ends are recorded: the keyframes between them would
        // interpolate that pose anyway. A fling past the fold is mostly such a run (the cost of a fling's header,
        // 2026-11-21: capturing and installing every vertex was most of chat list v2's recording).
        let kept = path.indices.filter { index in
            index == 0 || index == path.count - 1 || pathKeys[index] != pathKeys[index - 1] || pathKeys[index] != pathKeys[index + 1]
        }
        let vertices = kept.map { path[$0] }
        let keys = kept.map { pathKeys[$0] }
        let expanded = MotionTimeline(beginTime: timeline.beginTime, vertices: vertices.map { MotionTimeline.Vertex(t: $0.t, channels: [$0.offset]) })
        let recorder = MotionBakeLayerRecorder(roots: self.roots(), captures: self.captures, vertexCount: vertices.count, excludedSubtrees: self.excludedSubtrees())
        var passes = 0
        var passNanoseconds: UInt64 = 0
        var captureNanoseconds: UInt64 = 0
        for index in 0 ..< vertices.count {
            // A run of equal inputs shares its first vertex's pass. Only consecutive ones: a layer created between two
            // equal inputs would be copied wrong.
            if index > 0 && keys[index] == keys[index - 1] {
                recorder.copy(vertex: index, from: index - 1)
                continue
            }
            let passStart = self.threadCPUTime()
            if !self.pass(vertices[index].offset, .record) {
                self.recording?.remove()
                self.recording = nil
                return
            }
            let captureStart = self.threadCPUTime()
            recorder.capture(vertex: index)
            let captureEnd = self.threadCPUTime()
            passNanoseconds += MotionBake.cpuNanoseconds(from: passStart, to: captureStart)
            captureNanoseconds += MotionBake.cpuNanoseconds(from: captureStart, to: captureEnd)
            passes += 1
        }
        let installStart = self.threadCPUTime()
        self.install(recorder.recording(on: expanded))
        let installNanoseconds = MotionBake.cpuNanoseconds(from: installStart, to: self.threadCPUTime())
        self.lastCostBreakdown = (Double(passNanoseconds) / 1_000_000.0, Double(captureNanoseconds) / 1_000_000.0, Double(installNanoseconds) / 1_000_000.0)
        let cpuMilliseconds = Double(MotionBake.cpuNanoseconds(from: startCPU, to: self.threadCPUTime())) / 1_000_000.0
        self.lastCost = (vertices.count, passes, (CACurrentMediaTime() - start) * 1000.0, cpuMilliseconds)
    }

    /// The thread's CPU time from `start` to `end`, none where the second read is the lower: the clock is not monotonic
    /// on every device (an iPhone 11 on iOS 17.5.1 read it lower after a capture than before it, and the unsigned
    /// difference trapped on a pull to the top of chat list v2, #344).
    private static func cpuNanoseconds(from start: UInt64, to end: UInt64) -> UInt64 {
        return end >= start ? end - start : 0
    }

    /// A touch braked the flight: the braked timeline (on `clock`, as `bake(_:clock:)`) recorded in place of the running
    /// one.
    public func brake(to braked: MotionTimeline, clock: CALayer?) {
        self.bake(braked, clock: clock)
    }

    /// The pass's functions changed (a layout, the header's content): the running timeline recorded again.
    public func rebake() {
        guard self.isBaked, let timeline = self.motion else {
            return
        }
        self.bakeOnCurrentClock(timeline)
    }

    /// A tick of the running recording: the pass's events at the timeline's state.
    public func tick(at time: CFTimeInterval) {
        guard self.isBaked, let timeline = self.motion, let offset = timeline.state(at: time).first else {
            return
        }
        let _ = self.pass(offset, .events)
    }

    /// The motion ended at `offset`. Where the recording ends there too (a flight's end, a brake's stop), it is left to
    /// finish its last frames, its models already parked there; elsewhere (a halt) it is removed. Either way the pass
    /// applies at `offset`.
    public func settle(at offset: CGFloat) {
        if self.staging.isTailPending {
            // Only the head is installed, its models parked at its last pose rather than where the motion ends.
            self.end(at: offset)
            return
        }
        self.motion = nil
        guard let recording = self.recording else {
            let _ = self.pass(offset, .apply)
            return
        }
        let finalOffset = recording.timeline.finalState.first ?? 0.0
        if abs(finalOffset - offset) > 0.5 {
            self.end(at: offset)
            return
        }
        self.recording = nil
        let _ = self.pass(offset, .apply)
    }

    /// Removes any recording and applies the pass at `offset`.
    public func end(at offset: CGFloat) {
        self.staging.cancel()
        self.motion = nil
        self.removeRecording(applyingAt: offset)
    }

    private func removeRecording(applyingAt offset: CGFloat) {
        self.recording?.remove()
        self.recording = nil
        let _ = self.pass(offset, .apply)
    }

    private func install(_ recording: MotionBakeRecording) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.recording?.remove()
        recording.install(clock: self.clock.layer)
        CATransaction.commit()
        self.recording = recording
    }
}
