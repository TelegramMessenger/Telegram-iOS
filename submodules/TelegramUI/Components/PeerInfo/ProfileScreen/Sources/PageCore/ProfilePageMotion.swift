import Foundation
import UIKit
import CoreList

/// A page flight as the bake reads it: CoreList's `ScrollFlight.timeline` and `stopArrival?.velocity`.
struct ProfilePageFlight {
    var timeline: MotionTimeline
    var arrivalVelocity: CGFloat?

    init(timeline: MotionTimeline, arrivalVelocity: CGFloat?) {
        self.timeline = timeline
        self.arrivalVelocity = arrivalVelocity
    }
}

/// The photo's expansion spring (`ProfileMotion`'s `.expand` channel). `spring`'s bounce is already 0 under Reduce Motion.
protocol ProfilePageExpandChannel: AnyObject {
    var isRunning: Bool { get }
    var value: CGFloat { get }
    var velocity: CGFloat { get }
    var target: CGFloat { get }
    var spring: ScrollSpring? { get }
}

/// The page as the bake reads it (`ProfilePageScroller`).
protocol ProfilePageMotionSurface: AnyObject {
    var offset: CGFloat { get }
    var isDragging: Bool { get }
    /// The content layer's time now (`contentView.layer.convertTime(CACurrentMediaTime(), from: nil)`).
    func layerNow() -> CFTimeInterval
    /// The layer whose local time the page's flights and `layerNow()` are in (the engine's content host); nil for media
    /// time. The header's recording gives each layer it plays on the begin time in that layer's own time.
    var clockLayer: CALayer? { get }
}

/// The page's motion baked into the header (plan 3, ProfileScreen/CLAUDE.md "The header baked on the page's motion"): what
/// moves now (the page's flight, the photo's spring, or both as one timeline) is recorded through the header's pass and
/// installed on the render server; a brake cuts it, a layout records it again, a drag or a landing ends it. Moved out of
/// the profile's screen view for the page core (Settings v2 plan 1), on synthetic inputs so its tests need no engine.
final class ProfilePageMotion {
    private let surface: ProfilePageMotionSurface
    private let expand: ProfilePageExpandChannel
    private let pass: (ProfileMotionState, ProfileMotionWriter, _ afterLayout: Bool) -> Void

    /// Lent to the chat's expansion: the header's views are the expansion's, and nothing bakes.
    var isHeld: () -> Bool = { false }
    /// After every install, in its transaction (the gifts' drops' `installMotion`).
    var onInstall: (() -> Void)?
    /// The bake was removed or left to finish (the drops' `endMotion`).
    var onRemove: ((_ isLeftToFinish: Bool) -> Void)?
    /// A flight ran to its rest (no catch, no halt): the hand-off to a pinned tab, with the flight's arrival speed.
    var onLanded: ((_ arrivalVelocity: CGFloat?) -> Void)?
    /// A flight started where none ran (DEBUG hooks).
    var onFlightStarted: (() -> Void)?
    /// The drops' share of a bake's main-thread time, for the `TG_PROFILE_BAKE_LOG` line.
    var debugExtraMilliseconds: (() -> Double)?
    /// The pass's functions or inputs changed (a layout, an input outside one), before anything records or applies with
    /// them: the cards' resample cache is cleared then, so no recording leaves out a card on stale colours.
    var onPassInputsChanged: (() -> Void)?

    /// The header's pass recorded on each flight of the page and each run of the photo's spring.
    private(set) lazy var headerBake: ProfileHeaderBake = {
        let bake = ProfileHeaderBake(pass: { [weak self] state, writer in
            self?.pass(state, writer, false)
        })
        // The gifts' drops, recorded by the same pass, install and end with the header (the gifts' baked motion).
        bake.onInstall = { [weak self] _ in
            self?.onInstall?()
        }
        bake.onRemove = { [weak self] isLeftToFinish in
            self?.onRemove?(isLeftToFinish)
        }
        return bake
    }()
    /// The page's running flight (`.keyframe`), and whether a touch braked it.
    private var flight: ProfilePageFlight?
    private var flightWasBraked = false
    /// The photo's spring as baked, while it runs (kept across the flight's re-bakes so they share its vertices).
    private var bakedExpand: MotionTimeline?
    /// The offset held by a bake of the photo's spring alone.
    private var bakedOffset: CGFloat?

    init(surface: ProfilePageMotionSurface, expand: ProfilePageExpandChannel, pass: @escaping (ProfileMotionState, ProfileMotionWriter, _ afterLayout: Bool) -> Void) {
        self.surface = surface
        self.expand = expand
        self.pass = pass
    }

    var isBaked: Bool {
        return self.headerBake.isBaked
    }

    /// A flight of the page runs.
    var hasFlight: Bool {
        return self.flight != nil
    }

    /// The page's motion state now: its offset and the photo's expansion (plan 3).
    var state: ProfileMotionState {
        return ProfileMotionState(offset: self.surface.offset, expand: self.expand.value)
    }

    /// The pass at the state now: through the running bake's events, or at once. A drag ends the bake (a finger owns the
    /// page), an offset moved at once under a baked photo motion re-bakes, and a layout records the running timeline again.
    func apply(afterLayout: Bool) {
        if afterLayout {
            self.onPassInputsChanged?()
        }
        let state = self.state
        if self.headerBake.isBaked {
            if self.surface.isDragging {
                // A finger owns the page: a drag applies per frame.
                self.endBake()
            } else if self.flight == nil, let offset = self.bakedOffset, abs(offset - state.offset) > 0.01 {
                // The page moved at once under a baked photo motion: the offset held at its new value.
                self.bake(heldFlight: nil)
            } else if afterLayout {
                // A layout changed the pass's functions: the running timeline recorded again.
                self.headerBake.rebake()
            }
        }
        self.pass(state, ProfileMotionWriter(self.headerBake.isBaked ? .events : .apply), afterLayout)
    }

    /// An input of the header's pass changed outside a layout (the open tab's status, the story viewer's avatar): a bake
    /// records the running motion again with it, or its events alone would leave the old values playing.
    func inputsChanged() {
        self.onPassInputsChanged?()
        if self.headerBake.isBaked, !self.surface.isDragging, !self.isHeld() {
            self.headerBake.rebake()
        }
        self.apply(afterLayout: false)
    }

    /// The photo's spring from now, while it runs (its channel's value, velocity, target and spring).
    private func expandTimeline(beginTime: CFTimeInterval) -> MotionTimeline? {
        guard self.expand.isRunning, let spring = self.expand.spring else {
            return nil
        }
        return MotionTimeline.spring(from: self.expand.value, velocity: self.expand.velocity, to: self.expand.target, spring: spring, beginTime: beginTime, landing: 0.0005)
    }

    /// Bakes the header on what moves now: the page's flight, the photo's spring, or both as one timeline.
    /// `heldFlight`: the page's last flight (a brake's cut, whose last frames the content still plays) in place of an
    /// offset held where it rests.
    func bake(heldFlight: MotionTimeline?) {
        // Lent to the chat's expansion, the header's views are the expansion's (the pass records nothing then).
        guard !self.isHeld() else {
            return
        }
        let now = self.surface.layerNow()
        if self.expand.isRunning {
            if self.bakedExpand == nil {
                self.bakedExpand = self.expandTimeline(beginTime: now)
            }
        } else {
            self.bakedExpand = nil
        }
        let offsetTimeline: MotionTimeline
        if let flight = self.flight {
            offsetTimeline = flight.timeline
            self.bakedOffset = nil
        } else if let heldFlight, let rest = heldFlight.finalState.first {
            offsetTimeline = heldFlight
            self.bakedOffset = rest
        } else {
            offsetTimeline = MotionTimeline.constant(self.surface.offset, beginTime: now)
            self.bakedOffset = self.surface.offset
        }
        let expandTimeline = self.bakedExpand ?? MotionTimeline.constant(self.expand.value, beginTime: now)
        let timeline = MotionTimeline.combine([offsetTimeline, expandTimeline])
        if timeline.vertices.count < 2 {
            self.endBake()
        } else {
            #if DEBUG
            let bakeStart = CACurrentMediaTime()
            #endif
            self.headerBake.bake(timeline, clock: self.surface.clockLayer)
            #if DEBUG
            if ProfilePageMotion.debugLogsBakes {
                NSLog("PROFILE-BAKE vertices=%ld duration=%.3f ms=%.2f drops_ms=%.2f", timeline.vertices.count, timeline.duration, (CACurrentMediaTime() - bakeStart) * 1000.0, self.debugExtraMilliseconds?() ?? 0.0)
            }
            #endif
        }
    }

    #if DEBUG
    /// The bake's cost (plan 3's review I2): `TG_PROFILE_BAKE_LOG=1` logs each bake's vertices and main-thread time, and
    /// the gifts' drops' share of it (`drops_ms`).
    static let debugLogsBakes = ProcessInfo.processInfo.environment["TG_PROFILE_BAKE_LOG"] == "1"
    #endif

    func endBake() {
        self.bakedExpand = nil
        self.bakedOffset = nil
        self.headerBake.end(at: self.state)
    }

    func flightChanged(_ flight: ProfilePageFlight?) {
        if let flight {
            if self.flight == nil {
                self.flightWasBraked = false
                self.onFlightStarted?()
            }
            self.flight = flight
            self.bake(heldFlight: nil)
            return
        }
        let ended = self.flight
        let wasBraked = self.flightWasBraked
        self.flight = nil
        self.flightWasBraked = false
        if self.expand.isRunning, !self.surface.isDragging {
            // A touch does not stop the photo's spring: it plays on with the page held where it rests, after a brake on
            // the braked flight's last frames.
            self.bake(heldFlight: wasBraked ? ended?.timeline : nil)
        } else if self.headerBake.isBaked {
            // A brake's cut plays on to the stop with the content (removed, the screen-fixed header would be at the stop a
            // frame early: tens of points off a fast fling); a halt in place removes the bake.
            self.bakedExpand = nil
            self.bakedOffset = nil
            self.headerBake.settle(at: self.state)
        }
        // A flight that ran to its end (no catch, no halt) ends the page's motion: the hand-off to a pinned tab.
        if let ended, !wasBraked, let rest = ended.timeline.finalState.first, abs(self.surface.offset - rest) < 0.5 {
            self.onLanded?(ended.arrivalVelocity)
        }
    }

    func flightBraked(_ braked: ProfilePageFlight) {
        self.flightWasBraked = true
        self.flight = braked
        let expandTimeline = self.bakedExpand ?? MotionTimeline.constant(self.expand.value, beginTime: braked.timeline.beginTime)
        self.headerBake.brake(to: MotionTimeline.combine([braked.timeline, expandTimeline]), clock: self.surface.clockLayer)
    }

    /// The photo's spring started, was re-aimed or was set: re-baked on it (under a finger the drag applies per frame).
    func photoMotionChanged() {
        self.bakedExpand = nil
        guard !self.surface.isDragging else {
            return
        }
        if self.expand.isRunning || self.headerBake.isBaked {
            self.bake(heldFlight: nil)
        }
    }

    /// A step of the motion clock (the photo's spring, stepped on the main thread for reads and the drag).
    func frame() {
        if self.headerBake.isBaked, self.flight == nil, !self.expand.isRunning {
            // The photo's spring landed with nothing else moving: the bake ends at the rest.
            self.endBake()
            return
        }
        self.apply(afterLayout: false)
    }
}
