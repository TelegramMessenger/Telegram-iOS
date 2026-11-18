import Foundation
import CoreGraphics
import Display
import ProfileModel

/// A drop's flight away from the avatar: the pull's spread and the photo's scatter, one spring each, and its melt
/// (`GiftsLayer.swift:40-47`).
public struct ProfileGiftFlight: Equatable {
    public var spread: CGFloat
    public var spreadVelocity: CGFloat
    public var scatter: CGFloat
    public var scatterVelocity: CGFloat
    public var vanish: CGFloat
    /// The melt's target last pass: a melted drop recovers towards it over frames.
    public var fading: CGFloat
    /// The springs' targets last pass: a flight off them still needs frames.
    public var spreadTarget: CGFloat
    public var scatterTarget: CGFloat

    /// At rest on `spread` and `scatter`, their targets.
    public init(spread: CGFloat, scatter: CGFloat) {
        self.spread = spread
        self.spreadVelocity = 0.0
        self.scatter = scatter
        self.scatterVelocity = 0.0
        self.vanish = 0.0
        self.fading = 0.0
        self.spreadTarget = spread
        self.scatterTarget = scatter
    }
}

/// What the page gives the drops' placement: the orbits' centre (the avatar at rest), the avatar now (where the suction
/// draws the drops), the pull's stretch, the photo's expansion, the gates and the edit/search fade.
public struct ProfileGiftPlacementInputs: Equatable {
    public var center: CGPoint
    public var suckCenter: CGPoint
    public var stretch: CGFloat
    public var expand: CGFloat
    public var expandIsRising: Bool
    public var gates: ProfileGiftOrbitsGates
    public var shownFade: CGFloat
    public var reduceMotion: Bool

    public init(center: CGPoint, suckCenter: CGPoint, stretch: CGFloat, expand: CGFloat, expandIsRising: Bool, gates: ProfileGiftOrbitsGates, shownFade: CGFloat, reduceMotion: Bool) {
        self.center = center
        self.suckCenter = suckCenter
        self.stretch = stretch
        self.expand = expand
        self.expandIsRising = expandIsRising
        self.gates = gates
        self.shownFade = shownFade
        self.reduceMotion = reduceMotion
    }
}

/// Where a drop is drawn: its centre, radius and opacity, the side of the avatar it is on (front: over the page), how far
/// the photo threw it (0…1) and how far the scroll drew it in (0…1).
public struct ProfileGiftDropPlacement: Equatable {
    public var position: CGPoint
    public var radius: CGFloat
    public var alpha: CGFloat
    public var isFront: Bool
    public var out: CGFloat
    public var sucked: CGFloat

    public init(position: CGPoint, radius: CGFloat, alpha: CGFloat, isFront: Bool, out: CGFloat, sucked: CGFloat) {
        self.position = position
        self.radius = radius
        self.alpha = alpha
        self.isFront = isFront
        self.out = out
        self.sucked = sucked
    }
}

/// The scatter's reach at 1: past the screen's edges.
private let profileGiftScatterReach: CGFloat = 300.0

/// Where the orbit's `moment` is drawn, and the drop's flight after `dt` (`GiftsLayer.swift:136-185`): the pull spreads
/// the drops from the avatar (outer rings further and a little later), the photo throws them past the screen's edges and
/// back, the scroll draws a drop behind the avatar on a spiral (nearer ones first), and flying off a drop melts, coming
/// back no faster than in about 0.17 s. The springs advance only with `dt`; with the orbits' clock still
/// (`isClockRunning` false: drawn in, scattered, off screen) and no `dt`, the flight and the melt stand at their targets.
/// The live orbit and the gifts' baked motion both place their drops here.
public func profileGiftDropPlacement(moment m: ProfileOrbitMoment, flight existing: ProfileGiftFlight?, inputs: ProfileGiftPlacementInputs, dt: Double, isClockRunning: Bool) -> (placement: ProfileGiftDropPlacement, flight: ProfileGiftFlight) {
    let ring = CGFloat(m.ringIndex)
    let gates = inputs.gates
    let scatterTarget = gates.scatterTarget
    let spreadTarget = max(inputs.stretch, 0.0) * (0.45 + 0.12 * ring)
    var flight = existing ?? ProfileGiftFlight(spread: spreadTarget, scatter: scatterTarget)
    func advance(_ value: CGFloat, _ velocity: CGFloat, to target: CGFloat, duration: CGFloat, bounce: CGFloat) -> (CGFloat, CGFloat) {
        let result = NavigationTransitionSpring(duration: duration, bounce: inputs.reduceMotion ? 0.0 : bounce).advance(value: value, velocity: velocity, target: target, time: CGFloat(dt))
        return (result.value, result.velocity)
    }
    if dt > 0.0 {
        (flight.spread, flight.spreadVelocity) = advance(flight.spread, flight.spreadVelocity, to: spreadTarget, duration: 0.34 + 0.04 * ring, bounce: 0.18)
        if scatterTarget > 0.5 {
            (flight.scatter, flight.scatterVelocity) = advance(flight.scatter, flight.scatterVelocity, to: scatterTarget, duration: 0.3 + 0.03 * ring, bounce: 0.0)
        } else {
            (flight.scatter, flight.scatterVelocity) = advance(flight.scatter, flight.scatterVelocity, to: scatterTarget, duration: 0.6 + 0.07 * ring, bounce: 0.3)
        }
    } else if !isClockRunning {
        flight.spread = spreadTarget
        flight.spreadVelocity = 0.0
        flight.scatter = scatterTarget
        flight.scatterVelocity = 0.0
    }
    flight.spreadTarget = spreadTarget
    flight.scatterTarget = scatterTarget

    let dx = m.position.x - inputs.center.x
    let dy = m.position.y - inputs.center.y
    let r = max(hypot(dx, dy), 1.0)
    let push = flight.spread + profileGiftScatterReach * flight.scatter
    var position = CGPoint(x: m.position.x + dx / r * push, y: m.position.y + dy / r * push + inputs.stretch * 0.6)
    let out = min(max(flight.scatter, 0.0), 1.0)
    var sucked: CGFloat = 0.0
    if gates.suck > 0.001 {
        let rel = CGPoint(x: position.x - inputs.center.x, y: position.y - inputs.center.y)
        let delay = 0.3 * min(hypot(rel.x, rel.y) / 250.0, 1.0)
        sucked = min(max((gates.suck - delay) / (1.0 - delay), 0.0), 1.0)
        let e = sucked * sucked
        let turn = 1.3 * e * (rel.x < 0.0 ? -1.0 : 1.0)
        let c = cos(turn)
        let s = sin(turn)
        position = CGPoint(x: inputs.suckCenter.x + (rel.x * c - rel.y * s) * (1.0 - e), y: inputs.suckCenter.y + (rel.x * s + rel.y * c) * (1.0 - e))
    }
    let gone = ProfileCurve.smooth(ProfileCurve.ramp(out, 0.25, 0.7))
    let fading = inputs.expandIsRising ? max(ProfileCurve.smooth(ProfileCurve.ramp(inputs.expand, 0.02, 0.2)), gone) : gone
    var vanish = max(fading, flight.vanish - CGFloat(dt) * 6.0)
    if dt == 0.0 && !isClockRunning {
        vanish = fading
    }
    flight.vanish = vanish
    flight.fading = fading
    let alpha = (1.0 - vanish) * (1.0 - ProfileCurve.smooth(ProfileCurve.ramp(sucked, 0.8, 1.0))) * inputs.shownFade
    let radius = m.radius * (1.0 - 0.2 * out) * (1.0 - 0.7 * sucked)
    return (ProfileGiftDropPlacement(position: position, radius: radius, alpha: alpha, isFront: m.z >= 0.0, out: out, sucked: sucked), flight)
}
