import Foundation
import UIKit
import CoreList

/// What the header's pass is a function of while the page moves: the page's offset and the photo's expansion (the only
/// live motion values, plan 3's inventory §"The state"). A timeline's channels: the offset first, `expand` second.
struct ProfileMotionState: Equatable {
    var offset: CGFloat
    var expand: CGFloat

    init(offset: CGFloat, expand: CGFloat) {
        self.offset = offset
        self.expand = expand
    }

    init(channels: [CGFloat]) {
        self.offset = channels.first ?? 0.0
        self.expand = channels.count > 1 ? channels[1] : 0.0
    }
}

/// The profile header baked on the page's motion (plan 3): the header's pass, recorded at every vertex of the motion's
/// timeline (`MotionRecording`), plays on the render server in phase with the content's flight. A brake keeps the
/// recorded vertices it shares and records the stop; a layout re-records the running timeline with the new pass; the
/// motion's end applies the pass where the page rests, leaving the bake to finish if it ends there too (`settle`) and
/// removing it otherwise.
final class ProfileHeaderBake {
    private let pass: (ProfileMotionState, ProfileMotionWriter) -> Void
    private var recording: MotionRecording?
    /// After every install (a bake, a brake, a re-bake), in its transaction: the gifts' drops, recorded by the same pass
    /// into their own recording, install theirs with it (the gifts' baked motion, 2026-11-18).
    var onInstall: ((MotionRecording) -> Void)?
    /// The bake is over: removed (`end`; false) or left to finish where the motion ends too (`settle`; true), its models
    /// parked where it ends. Before the pass applies.
    var onRemove: ((_ isLeftToFinish: Bool) -> Void)?

    init(pass: @escaping (ProfileMotionState, ProfileMotionWriter) -> Void) {
        self.pass = pass
    }

    var isBaked: Bool {
        return self.recording != nil
    }

    /// The timeline being played, while baked.
    var timeline: MotionTimeline? {
        return self.recording?.timeline
    }

    /// Records the pass at every vertex of `timeline` and installs it in place of a previous bake (whose keys the new
    /// pass does not write stop playing). A timeline of one vertex is no motion: the pass applies at that state.
    func bake(_ timeline: MotionTimeline) {
        guard timeline.vertices.count > 1 else {
            self.end(at: ProfileMotionState(channels: timeline.finalState))
            return
        }
        let recording = MotionRecording(timeline: timeline)
        for (index, vertex) in timeline.vertices.enumerated() {
            self.pass(ProfileMotionState(channels: vertex.channels), ProfileMotionWriter(.record(recording, vertex: index)))
        }
        self.install(recording)
    }

    /// A brake: the bake cut to `braked` (its timeline truncated at the stop), recording only the vertices it does not
    /// share with the running one.
    func brake(to braked: MotionTimeline) {
        guard let running = self.recording else {
            self.bake(braked)
            return
        }
        guard braked.vertices.count > 1 else {
            self.end(at: ProfileMotionState(channels: braked.finalState))
            return
        }
        let cut = running.truncated(to: braked)
        let shared = zip(running.timeline.vertices, braked.vertices).prefix { abs($0.t - $1.t) < 1e-9 && $0.channels == $1.channels }.count
        for index in shared ..< braked.vertices.count {
            self.pass(ProfileMotionState(channels: braked.vertices[index].channels), ProfileMotionWriter(.record(cut, vertex: index)))
        }
        self.install(cut)
    }

    /// The pass's functions changed (a layout, data): the running timeline recorded again and re-installed.
    func rebake() {
        guard let timeline = self.recording?.timeline else {
            return
        }
        self.bake(timeline)
    }

    /// The motion ended: where the bake ends too (a brake's cut, whose last frames the content still plays; a flight that
    /// ran to its end), the bake is left to finish there, its models already parked at `state`; elsewhere (a halt in
    /// place) it is removed. The pass applies at `state` either way, its events included.
    func settle(at state: ProfileMotionState) {
        guard let recording = self.recording else {
            self.pass(state, ProfileMotionWriter(.apply))
            return
        }
        let final = ProfileMotionState(channels: recording.timeline.finalState)
        guard abs(final.offset - state.offset) < 1e-6, abs(final.expand - state.expand) < 1e-6 else {
            self.end(at: state)
            return
        }
        self.recording = nil
        self.onRemove?(true)
        self.pass(state, ProfileMotionWriter(.apply))
    }

    /// The motion ended or was halted: the bake removed, the pass applied at `state`.
    func end(at state: ProfileMotionState) {
        let wasBaked = self.recording != nil
        self.recording?.remove()
        self.recording = nil
        if wasBaked {
            self.onRemove?(false)
        }
        self.pass(state, ProfileMotionWriter(.apply))
    }

    private func install(_ recording: MotionRecording) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.recording?.remove()
        recording.install()
        self.onInstall?(recording)
        CATransaction.commit()
        self.recording = recording
    }
}
