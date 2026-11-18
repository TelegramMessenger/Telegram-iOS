import Foundation
import CoreGraphics

// The gifts' orbits around the avatar (slice 8a, F §2.8, §4.3): the prototype's `Gifts/Orbit.swift` and `Jelly.tether`
// (`Gifts/GiftsSupport.swift:21-26`), ported line for line. Time is the motion clock's seconds; haptics are returned as
// events; the sticker's frames and the sparkles belong to the drop's view; satellites are keyed by gift id.

/// A point of the orbits' space: x, y on the screen, z towards the viewer, in points.
public struct ProfileOrbitPoint: Equatable {
    public var x: CGFloat
    public var y: CGFloat
    public var z: CGFloat

    public init(x: CGFloat, y: CGFloat, z: CGFloat) {
        self.x = x
        self.y = y
        self.z = z
    }

    public static let zero = ProfileOrbitPoint(x: 0.0, y: 0.0, z: 0.0)

    public var flat: CGPoint {
        return CGPoint(x: self.x, y: self.y)
    }

    var length: CGFloat {
        return sqrt(self.x * self.x + self.y * self.y + self.z * self.z)
    }

    static func - (a: ProfileOrbitPoint, b: ProfileOrbitPoint) -> ProfileOrbitPoint {
        return ProfileOrbitPoint(x: a.x - b.x, y: a.y - b.y, z: a.z - b.z)
    }

    static func + (a: ProfileOrbitPoint, b: ProfileOrbitPoint) -> ProfileOrbitPoint {
        return ProfileOrbitPoint(x: a.x + b.x, y: a.y + b.y, z: a.z + b.z)
    }

    static func * (a: ProfileOrbitPoint, k: CGFloat) -> ProfileOrbitPoint {
        return ProfileOrbitPoint(x: a.x * k, y: a.y * k, z: a.z * k)
    }
}

/// A gift's orbit: a ring tilted towards the viewer, an ellipse on the screen. Its near half passes in front of the avatar
/// and below its middle, the far half behind it and above (`Orbit.swift:3-71`).
public struct ProfileOrbitRing: Equatable {
    /// The major semi-axis, points.
    public let radius: CGFloat
    /// The ring's plane against the view ray, degrees: 0 edge-on, 90 face-on.
    public let tilt: Double
    /// The ring's turn in the screen's plane, degrees.
    public let roll: Double
    /// A drop's radius at rest on this ring, points.
    public let size: CGFloat

    /// Inner, middle, outer: they never cross, and their far halves go behind the avatar.
    public static let all: [ProfileOrbitRing] = [
        ProfileOrbitRing(radius: 96.0, tilt: 30.0, roll: 14.0, size: 30.0),
        ProfileOrbitRing(radius: 138.0, tilt: 26.0, roll: -10.0, size: 26.0),
        ProfileOrbitRing(radius: 176.0, tilt: 22.0, roll: 6.0, size: 22.0)
    ]

    /// The ring's index in `all` for a gift: the first on the middle ring, the second inner, the third outer, then around;
    /// gifts three apart share a ring, opposite each other.
    public static func ringIndex(forGift index: Int) -> Int {
        return [1, 0, 2][index % 3]
    }

    public static func forGift(_ index: Int) -> ProfileOrbitRing {
        return ProfileOrbitRing.all[ProfileOrbitRing.ringIndex(forGift: index)]
    }

    /// The ring's point at `angle` around `c`: nearest the viewer at π/2, where the ring is below the middle.
    public func point(_ angle: Double, around c: CGPoint) -> ProfileOrbitPoint {
        let t = self.tilt * .pi / 180.0
        let r = self.roll * .pi / 180.0
        let x = cos(angle) * Double(self.radius)
        let y = sin(angle) * Double(self.radius) * sin(t)
        let z = sin(angle) * Double(self.radius) * cos(t)
        return ProfileOrbitPoint(x: c.x + CGFloat(x * cos(r) - y * sin(r)), y: c.y + CGFloat(x * sin(r) + y * cos(r)), z: CGFloat(z))
    }

    /// The angle on the near half nearest to `p`.
    public func nearestFront(to p: CGPoint, around c: CGPoint) -> Double {
        var best = Double.pi / 2.0
        var bestDistance = CGFloat.infinity
        for step in 0 ... 72 {
            let a = Double.pi * (0.08 + 0.84 * Double(step) / 72.0)
            let q = self.point(a, around: c)
            let distance = hypot(q.x - p.x, q.y - p.y)
            if distance < bestDistance {
                bestDistance = distance
                best = a
            }
        }
        return best
    }

    /// The tangent at `angle`: screen points per radian.
    public func tangent(_ angle: Double, around c: CGPoint) -> CGVector {
        let ahead = self.point(angle + 0.001, around: c)
        let behind = self.point(angle - 0.001, around: c)
        return CGVector(dx: (ahead.x - behind.x) / 0.002, dy: (ahead.y - behind.y) / 0.002)
    }
}

/// The music this frame (8b fills it; silence until then): `Music.Pulse` (`Music.swift:17-57`).
public struct ProfileOrbitPulse: Equatable {
    public struct Hit: Equatable {
        public var since: Double
        public var accent: Double

        public init(since: Double, accent: Double) {
            self.since = since
            self.accent = accent
        }
    }

    public var on: Double
    public var beat: Double
    public var bass: Double
    public var energy: Double
    public var recent: [Hit]

    public init(on: Double = 0.0, beat: Double = 0.0, bass: Double = 0.0, energy: Double = 0.0, recent: [Hit] = []) {
        self.on = on
        self.beat = beat
        self.bass = bass
        self.energy = energy
        self.recent = recent
    }

    public static let silence = ProfileOrbitPulse()

    /// The music with its slow part only (how loud it is, its energy: the groove's speed) and none of its beats: what the
    /// gifts' baked motion steps with, since keyframes cannot follow a live beat; the beats stay live on the drops'
    /// surface (`profileGiftLiveBeat`).
    public var withoutBeats: ProfileOrbitPulse {
        return ProfileOrbitPulse(on: self.on, beat: 0.0, bass: 0.0, energy: self.energy, recent: [])
    }

    /// The beats' springy push arriving `delay` late (a wave from the avatar), summed over the last beats.
    public func ripple(delay: Double) -> Double {
        var sum = 0.0
        for hit in self.recent {
            let lag = hit.since - delay
            guard lag > 0.0, lag < 3.0 else {
                continue
            }
            sum += exp(-lag / 0.32) * sin(lag * 13.0) * hit.accent
        }
        return sum * self.on
    }
}

/// The music's beat on a drop whose motion is baked (`ProfileOrbitPulse.withoutBeats`): its inner glow and its liquid as
/// `ProfileOrbit.step` gives them, from the pulse this frame, and its radius's beat ripple (a wave from the avatar,
/// `distanceFromCenter` points out), which the drop's surface applies as the shader's radius inside its layer.
public func profileGiftLiveBeat(pulse: ProfileOrbitPulse, distanceFromCenter: CGFloat) -> (glow: Double, liquid: Double, radiusFactor: CGFloat) {
    let glow = min(0.25 * pulse.on * pulse.bass + 0.55 * pulse.on * pulse.beat, 1.0)
    let liquid = min(1.0 + 0.4 * pulse.on * pulse.bass, 1.5)
    let ripple = pulse.on > 0.001 ? pulse.ripple(delay: Double(distanceFromCenter) / 650.0) : 0.0
    return (glow, liquid, CGFloat(1.0 + 0.12 * ripple + 0.02 * pulse.on * pulse.bass))
}

/// The orbit's state as a value: everything `ProfileOrbit.step` reads or writes but the finger. The gifts' baked motion
/// steps a copy of the orbit ahead on a motion's vertices and hands the live orbit its state back
/// (ProfileScreen/CLAUDE.md).
public struct ProfileOrbitState: Equatable {
    struct Satellite: Equatable {
        var id: String
        var index: Int
        var ringIndex: Int
        var angle: Double
        var speed: Double
        var offset: ProfileOrbitPoint
        var offsetVelocity: ProfileOrbitPoint
        var grow: Double
        var growVelocity: Double
        var pop: Double?
        var pull: CGVector
        var pullVelocity: CGVector
        var velocity: CGVector
        var lastPosition: CGPoint?
        var squash: CGVector
        var jelly: Double
        var jellyVelocity: Double
        var position: ProfileOrbitPoint
        var radius: CGFloat
        var launched: Bool
        /// Landing after a mouse tap (the centered hold): off its ring's speed, in front, until it settles.
        var landing: Bool
        var presence: Double
        var presenceVelocity: Double
        var leaving: Bool
    }

    var satellites: [Satellite]
    var crowd: Double
    var groove: Double
    var throb: Double
    var direction: Double
    var center: CGPoint
    var avatarRadius: CGFloat
    var bounds: CGRect
    var cruise: Double
    var reduceMotion: Bool
}

/// Smaller drops the more there are (`Orbit.swift:262`): 1 up to three, 0.92 / 0.86 / 0.8 at four / five / six, then on by
/// 0.06 a gift down to 0.5 (spec §6.3).
public func profileOrbitCrowdScale(count: Int) -> CGFloat {
    if count <= 3 {
        return 1.0
    }
    return max(0.5, 0.92 - 0.06 * CGFloat(count - 4))
}

/// The tight tether a held drop follows the finger on: half at first, then a lag of about 55 pt (`Jelly.tether`).
func profileOrbitTether(_ v: CGSize) -> CGSize {
    let length = hypot(v.width, v.height)
    guard length > 0.01 else {
        return .zero
    }
    let k = (length - 55.0 * tanh(length / 110.0)) / length
    return CGSize(width: v.width * k, height: v.height * k)
}

/// One drop's state on its orbit (`Satellite`, `Orbit.swift:87-143`).
public final class ProfileOrbitSatellite {
    public let id: String
    /// Its place in the current list.
    var index: Int
    let ring: ProfileOrbitRing
    let ringIndex: Int
    public internal(set) var angle: Double
    /// Along the ring, radians per second.
    public internal(set) var speed: Double
    /// Away from the ring, and its velocity.
    var offset = ProfileOrbitPoint.zero
    public internal(set) var offsetVelocity = ProfileOrbitPoint.zero
    /// 0 at rest, 1 three times as large: a spring, a little past both.
    var grow = 0.0
    var growVelocity = 0.0
    /// A tap's pop.
    var pop: Double?
    var pull = CGVector.zero
    var pullVelocity = CGVector.zero
    var velocity = CGVector.zero
    var lastPosition: CGPoint?
    var squash = CGVector.zero
    var jelly = 0.0
    var jellyVelocity = 0.0
    var position = ProfileOrbitPoint.zero
    var radius: CGFloat = 0.0
    var held = false
    var landing = false
    /// Thrown and not yet back on its ring: only it can knock others.
    var launched = false
    /// 0 gone, 1 here: a new drop springs in past 1, a removed one shrinks out.
    public internal(set) var presence = 0.0
    var presenceVelocity = 0.0
    var leaving = false

    init(id: String, index: Int, angle: Double, cruise: Double) {
        self.id = id
        self.index = index
        self.ringIndex = ProfileOrbitRing.ringIndex(forGift: index)
        self.ring = ProfileOrbitRing.all[self.ringIndex]
        self.angle = angle
        self.speed = cruise
    }

    /// A satellite as `state` describes it (its ring is the one it was seated on, not its current index's).
    init(state: ProfileOrbitState.Satellite) {
        self.id = state.id
        self.index = state.index
        self.ringIndex = state.ringIndex
        self.ring = ProfileOrbitRing.all[state.ringIndex]
        self.angle = state.angle
        self.speed = state.speed
        self.offset = state.offset
        self.offsetVelocity = state.offsetVelocity
        self.grow = state.grow
        self.growVelocity = state.growVelocity
        self.pop = state.pop
        self.pull = state.pull
        self.pullVelocity = state.pullVelocity
        self.velocity = state.velocity
        self.lastPosition = state.lastPosition
        self.squash = state.squash
        self.jelly = state.jelly
        self.jellyVelocity = state.jellyVelocity
        self.position = state.position
        self.radius = state.radius
        self.launched = state.launched
        self.landing = state.landing
        self.presence = state.presence
        self.presenceVelocity = state.presenceVelocity
        self.leaving = state.leaving
    }

    var state: ProfileOrbitState.Satellite {
        return ProfileOrbitState.Satellite(id: self.id, index: self.index, ringIndex: self.ringIndex, angle: self.angle, speed: self.speed, offset: self.offset, offsetVelocity: self.offsetVelocity, grow: self.grow, growVelocity: self.growVelocity, pop: self.pop, pull: self.pull, pullVelocity: self.pullVelocity, velocity: self.velocity, lastPosition: self.lastPosition, squash: self.squash, jelly: self.jelly, jellyVelocity: self.jellyVelocity, position: self.position, radius: self.radius, launched: self.launched, landing: self.landing, presence: self.presence, presenceVelocity: self.presenceVelocity, leaving: self.leaving)
    }
}

/// A drop this frame (`Orbit.Moment`).
public struct ProfileOrbitMoment: Equatable {
    public var id: String
    public var position: CGPoint
    /// Depth: below 0 behind the avatar. The held drop is 500 in front of everything.
    public var z: CGFloat
    public var radius: CGFloat
    /// The liquid lagging its motion, points.
    public var pull: CGSize
    /// A knock's dent.
    public var squash: CGSize
    /// A tap's pop, −1…1.
    public var pop: Double
    /// Held: its sticker plays.
    public var isPlaying: Bool
    /// 0 at rest, 1 three times as large.
    public var grow: Double
    public var held: Bool
    /// Inner light with the beat, 0…1.
    public var glow: Double
    /// 1 as usual, more with the bass and the beat.
    public var liquid: Double
    public var beat: Double
    public var presence: Double
    public var ringIndex: Int
}

/// What a touch did: the page plays the haptics (F §4.4) and opens a tapped gift.
public enum ProfileOrbitTouchEvent: Equatable {
    case grabbed(String)
    case spinStarted
    case released(String)
    case tapped(String)
    case spinReleased(fast: Bool)
}

/// The satellites together: their motion, the finger, a thrown drop's knocks (`Orbit`, `Orbit.swift:155-615`). The drops
/// keep formation: one speed for all, each its equal share of the circle; one knocked out of place catches up.
public final class ProfileOrbit {
    public var center = CGPoint(x: 201.0, y: 136.0)
    /// The avatar is a body too: a thrown drop goes around it.
    public var avatarRadius: CGFloat = 60.0
    /// Radians per second: a turn in about 18 s. 0 under Reduce Motion.
    public var cruise = 0.35 {
        didSet {
            for s in self.satellites {
                s.speed = self.cruise * self.direction
            }
        }
    }
    /// Where a held drop may go: the header. The page sets it.
    public var bounds = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 402.0)
    /// Reduce Motion: the springs come to rest without overshoot, a tap does not bounce (spec §7).
    public var reduceMotion = false

    private let keepsHeldGiftCentered: Bool
    private var direction = 1.0
    private let maxSpeed = 8.0
    /// The ring a spin is measured on: every ring turns by the same angle.
    private let reference: CGFloat = 138.0
    /// A touch within this many drop radii takes the drop: 1.1 for a touch-down grab (the prototype's 1.5 was for a drag
    /// that recognises at 6 pt; 8a review C1).
    static let reach: CGFloat = 1.1
    /// A release this soon and this still is a tap (it opens the gift, ruling 1): a tap's window, not the prototype's
    /// 0.15 s pop (8a review I6).
    static let tapDuration: Double = 0.5

    public private(set) var satellites: [ProfileOrbitSatellite] = []
    /// The drops' size for how many share the orbits (`profileOrbitCrowdScale`), eased towards it with the clock.
    private(set) var crowd = 1.0
    private var groove = 0.0
    private var throb = 0.0

    private enum Touch {
        case none
        case spin
        case hold(ProfileOrbitSatellite, since: Double, origin: CGPoint?)
    }
    private var touch = Touch.none
    private var translation = CGSize.zero
    private var lastTranslation = CGSize.zero

    public init(ids: [String], keepsHeldGiftCentered: Bool = false) {
        self.keepsHeldGiftCentered = keepsHeldGiftCentered
        self.setIds(ids)
        for s in self.satellites {
            s.presence = 1.0
        }
    }

    /// The arrival spring's stiffness and damping (mass 1): `ProfileOrbitPresenceSpring` is its closed form.
    public static let presenceStiffness: Double = 160.0
    public static let presenceDamping: Double = 9.5

    /// Every present satellite's presence and its velocity: the hand-off from a spring baked on the render server
    /// while the profile opened (ProfileScreen/CLAUDE.md, "Gifts on open").
    public func setPresence(_ value: Double, velocity: Double) {
        for s in self.satellites where !s.leaving {
            s.presence = value
            s.presenceVelocity = velocity
        }
    }

    /// The crowd scale at once at its value for the present satellites: the open's bake steps with the time frozen, so
    /// without it the baked drops kept 1.0 and shrank to their size after the hand-off.
    public func settleCrowd() {
        let members = self.satellites.filter { !$0.leaving }.count
        self.crowd = Double(profileOrbitCrowdScale(count: max(members, 1)))
    }

    /// The open's hand-off to the live orbit: each satellite whose spring-in was baked takes the presence spring at its own
    /// time into it (`springTimes`, by id), its exact value and velocity; any other (its gift known after the open) springs
    /// in live from nothing. Returns the moments at the handed presence, for the hand-off's own frame.
    public func handOff(springTimes: [String: Double], now: Double, pulse: ProfileOrbitPulse) -> [ProfileOrbitMoment] {
        for s in self.satellites where !s.leaving {
            if let t = springTimes[s.id] {
                s.presence = ProfileOrbitPresenceSpring.value(at: t)
                s.presenceVelocity = ProfileOrbitPresenceSpring.velocity(at: t)
            } else {
                s.presence = 0.0
                s.presenceVelocity = 0.0
            }
        }
        return self.step(dt: 0.0, now: now, pulse: pulse)
    }

    /// The gifts on the orbits, in order. Kept ids keep their place; new ones spring in where the prototype seats them
    /// (a third of the circle apart, then opposite their ring's partner); removed ones shrink out.
    public func setIds(_ ids: [String]) {
        var indices: [String: Int] = [:]
        for (index, id) in ids.enumerated() where indices[id] == nil {
            indices[id] = index
        }
        for s in self.satellites {
            if let index = indices[s.id] {
                s.index = index
                s.leaving = false
            } else {
                s.leaving = true
            }
        }
        let base = self.satellites.first(where: { !$0.leaving && $0.index == 0 })?.angle ?? self.satellites.first(where: { !$0.leaving })?.angle ?? 0.6
        for (index, id) in ids.enumerated() where indices[id] == index && !self.satellites.contains(where: { $0.id == id }) {
            let angle: Double
            if let partner = self.satellites.first(where: { !$0.leaving && $0.index == index - 3 }) {
                angle = partner.angle + .pi
            } else {
                angle = base + 2.0 * .pi / 3.0 * Double(index % 3)
            }
            self.satellites.append(ProfileOrbitSatellite(id: id, index: index, angle: angle, cruise: self.cruise * self.direction))
        }
        if case let .hold(held, _, _) = self.touch, held.leaving {
            self.touch = .none
        }
        self.satellites.sort { lhs, rhs in
            if lhs.leaving != rhs.leaving {
                return !lhs.leaving
            }
            return lhs.index < rhs.index
        }
    }

    /// The state `step` works on, as a value (the finger is not part of it).
    public func snapshot() -> ProfileOrbitState {
        return ProfileOrbitState(satellites: self.satellites.map(\.state), crowd: self.crowd, groove: self.groove, throb: self.throb, direction: self.direction, center: self.center, avatarRadius: self.avatarRadius, bounds: self.bounds, cruise: self.cruise, reduceMotion: self.reduceMotion)
    }

    /// The orbit as `snapshot()` took it: its satellites, springs and inputs; a touch in progress ends.
    public func restore(_ state: ProfileOrbitState) {
        self.touch = .none
        self.direction = state.direction
        self.cruise = state.cruise
        self.center = state.center
        self.avatarRadius = state.avatarRadius
        self.bounds = state.bounds
        self.reduceMotion = state.reduceMotion
        self.crowd = state.crowd
        self.groove = state.groove
        self.throb = state.throb
        self.satellites = state.satellites.map { ProfileOrbitSatellite(state: $0) }
    }

    /// For tests: places the satellites.
    func setAngles(_ angles: [String: Double]) {
        for s in self.satellites {
            if let angle = angles[s.id] {
                s.angle = angle
            }
        }
    }

    // MARK: - The frame

    public func step(dt rawDt: Double, now: Double, pulse: ProfileOrbitPulse) -> [ProfileOrbitMoment] {
        // A long pause is no reason to fly half a turn at once.
        let dt = min(max(rawDt, 0.0), 1.0 / 30.0)

        var held: ProfileOrbitSatellite?
        var holdOrigin: CGPoint?
        if case let .hold(s, _, origin) = self.touch {
            held = s
            holdOrigin = origin
        }
        let lag = self.formation()
        let members = self.satellites.filter { !$0.leaving }.count
        let tightness = Double(profileOrbitCrowdScale(count: max(members, 1)))
        self.crowd += (tightness - self.crowd) * (1.0 - exp(-dt / 0.4))
        let grooveTarget = self.cruise * self.direction * pulse.on * 0.35 * pulse.energy
        self.groove += (grooveTarget - self.groove) * (1.0 - exp(-dt / 0.4))
        self.throb += (pulse.on * pulse.beat - self.throb) * (1.0 - exp(-dt / 0.08))

        for s in self.satellites {
            s.held = s === held
            if !s.held && !s.landing {
                if !self.isSpinning {
                    // Back to the common speed, corrected towards its place in the formation; never to a stop.
                    let correction = min(max(-0.6 * (lag[ObjectIdentifier(s)] ?? 0.0), -0.55), 0.55)
                    let target = self.cruise * self.direction * (1.0 + correction * (self.cruise > 0.0 ? 1.0 : 0.0))
                    s.speed += (target - s.speed) * (1.0 - exp(-dt / 0.9))
                }
                s.speed = min(max(s.speed, -self.maxSpeed), self.maxSpeed)
                s.angle += (s.speed + self.groove) * dt
            }

            // Growing overshoots, like jelly; under Reduce Motion no spring overshoots (a little past critical damping).
            let rm = self.reduceMotion
            s.growVelocity += (200.0 * ((s.held ? 1.0 : 0.0) - s.grow) - (rm ? ProfileOrbit.damping(200.0) : 15.0) * s.growVelocity) * dt
            s.grow += s.growVelocity * dt
            // Arriving overshoots, leaving does not.
            s.presenceVelocity += (ProfileOrbit.presenceStiffness * ((s.leaving ? 0.0 : 1.0) - s.presence) - (rm ? ProfileOrbit.damping(ProfileOrbit.presenceStiffness) : (s.leaving ? 14.0 : ProfileOrbit.presenceDamping)) * s.presenceVelocity) * dt
            s.presence += s.presenceVelocity * dt
            if s.leaving {
                s.presence = max(s.presence, 0.0)
            }
            let lift = CGFloat(min(max(s.grow, 0.0), 1.0))

            // The drop follows the pointer or the touch tether, softly held at the header's edges. On release its offset springs back.
            let home = s.ring.point(s.angle, around: self.center)
            var target = ProfileOrbitPoint.zero
            if s.held {
                let margin = s.radius * 0.45
                let p: CGPoint
                if let holdOrigin {
                    let dragged = CGPoint(x: holdOrigin.x + self.translation.width, y: holdOrigin.y + self.translation.height)
                    p = self.soften(dragged, margin: margin, including: holdOrigin)
                } else {
                    let reach = profileOrbitTether(self.translation)
                    p = self.soften(CGPoint(x: home.x + reach.width - 34.0 * lift, y: home.y + reach.height - 46.0 * lift), margin: margin)
                }
                target = ProfileOrbitPoint(x: p.x - home.x, y: p.y - home.y, z: max(0.0, 40.0 - home.z))
            }
            let (k, c): (CGFloat, CGFloat) = s.held ? (260.0, rm ? CGFloat(ProfileOrbit.damping(260.0)) : 26.0) : (90.0, rm ? CGFloat(ProfileOrbit.damping(90.0)) : 9.0)
            let cdt = CGFloat(dt)
            s.offsetVelocity = s.offsetVelocity + (target - s.offset) * (k * cdt) - s.offsetVelocity * (c * cdt)
            s.offset = s.offset + s.offsetVelocity * cdt
            s.position = home + s.offset

            var beatPulse = 0.0
            if !s.held, pulse.on > 0.001 {
                beatPulse = pulse.ripple(delay: Double(hypot(home.x - self.center.x, home.y - self.center.y)) / 650.0)
            }
            let stiffness = 170.0 - 35.0 * Double(s.ringIndex)
            s.jellyVelocity += (stiffness * (self.throb - s.jelly) - (rm ? ProfileOrbit.damping(stiffness) : 12.0) * s.jellyVelocity) * dt
            s.jelly += s.jellyVelocity * dt
            // Back on its ring: it knocks no more.
            if s.launched, s.offset.length < 3.0, s.offsetVelocity.length < 30.0 {
                s.launched = false
            }
            if s.landing, abs(s.grow) < 0.025, abs(s.growVelocity) < 0.3,
               s.offset.length < 3.0, s.offsetVelocity.length < 30.0 {
                s.landing = false
            }

            // Perspective: smaller behind the avatar, larger in front; none on the held drop.
            let depth = home.z / s.ring.radius
            let perspective = 1.0 + 0.32 * depth * (1.0 - lift)
            s.radius = s.ring.size * CGFloat(self.crowd) * (1.0 + 2.0 * lift) * perspective * CGFloat(max(s.presence, 0.0)) * CGFloat(1.0 + 0.12 * beatPulse + 0.02 * pulse.on * pulse.bass)
        }
        self.satellites.removeAll { $0.leaving && $0.presence < 0.02 }

        self.strike(dt: dt)

        var moments: [ProfileOrbitMoment] = []
        for s in self.satellites {
            let position = s.position.flat
            // Screen velocity, smoothed over frames.
            if let lastPosition = s.lastPosition, dt > 0.0 {
                let raw = CGVector(dx: (position.x - lastPosition.x) / CGFloat(dt), dy: (position.y - lastPosition.y) / CGFloat(dt))
                let kv = CGFloat(1.0 - exp(-dt / 0.05))
                s.velocity.dx += (raw.dx - s.velocity.dx) * kv
                s.velocity.dy += (raw.dy - s.velocity.dy) * kv
            }
            s.lastPosition = position

            // The liquid lags: its pull springs towards minus the velocity; a held drop is also stretched home.
            var lag = CGVector(dx: -s.velocity.dx * 0.03, dy: -s.velocity.dy * 0.03)
            if s.held {
                let away = hypot(s.offset.x, s.offset.y)
                if away > 1.0 {
                    let tension = min(away / 220.0, 1.0) * s.radius * 0.4
                    lag.dx -= s.offset.x / away * tension
                    lag.dy -= s.offset.y / away * tension
                }
            }
            let cdt = CGFloat(dt)
            let pullDamping = self.reduceMotion ? CGFloat(ProfileOrbit.damping(170.0)) : 9.0
            s.pullVelocity.dx += (170.0 * (lag.dx - s.pull.dx) - pullDamping * s.pullVelocity.dx) * cdt
            s.pullVelocity.dy += (170.0 * (lag.dy - s.pull.dy) - pullDamping * s.pullVelocity.dy) * cdt
            s.pull.dx += s.pullVelocity.dx * cdt
            s.pull.dy += s.pullVelocity.dy * cdt

            var bounce = 0.0
            if let pop = s.pop {
                let t = now - pop
                bounce = exp(-6.0 * t) * sin(16.0 * t)
                if t > 1.5 {
                    s.pop = nil
                }
            }

            moments.append(ProfileOrbitMoment(
                id: s.id,
                position: position,
                z: s.position.z + (s.held || s.landing ? 500.0 : 0.0),
                radius: s.radius * CGFloat(1.0 + 0.1 * bounce),
                pull: CGSize(width: s.pull.dx, height: s.pull.dy),
                squash: CGSize(width: s.squash.dx, height: s.squash.dy),
                pop: bounce,
                isPlaying: s.held,
                grow: s.grow,
                held: s.held,
                glow: min(0.25 * pulse.on * pulse.bass + 0.55 * self.throb, 1.0),
                liquid: min(1.0 + 0.4 * pulse.on * pulse.bass + 0.5 * abs(s.jelly), 1.5),
                beat: self.throb,
                presence: s.presence,
                ringIndex: s.ringIndex
            ))
        }
        moments.sort { $0.z < $1.z }
        return moments
    }

    /// A little past critical damping for a unit-mass spring of stiffness `k`: no overshoot under Reduce Motion.
    static func damping(_ k: Double) -> Double {
        return 2.2 * sqrt(k)
    }

    /// Whether anything still moves: a touch, a speed, a spring off its rest. With a cruise, always.
    public var isMoving: Bool {
        if case .none = self.touch {
        } else {
            return true
        }
        if self.cruise != 0.0 {
            return !self.satellites.isEmpty
        }
        for s in self.satellites {
            if abs(s.speed) > 1e-3 || s.offset.length > 0.05 || s.offsetVelocity.length > 0.5 || abs(s.grow) > 1e-3 || abs(s.growVelocity) > 1e-2 || abs(s.presence - (s.leaving ? 0.0 : 1.0)) > 1e-3 || abs(s.presenceVelocity) > 1e-2 || hypot(s.pull.dx, s.pull.dy) > 0.05 || hypot(s.pullVelocity.dx, s.pullVelocity.dy) > 0.5 || s.pop != nil || abs(s.jelly) > 1e-3 || hypot(s.squash.dx, s.squash.dy) > 1e-3 {
                return true
            }
        }
        return false
    }

    /// A point in the header, softly held at its edges: no more than about 16 pt past them.
    private func soften(_ p: CGPoint, margin: CGFloat, including origin: CGPoint? = nil) -> CGPoint {
        func axis(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat {
            if v < lo {
                return lo - 16.0 * tanh((lo - v) / 16.0)
            }
            if v > hi {
                return hi + 16.0 * tanh((v - hi) / 16.0)
            }
            return v
        }
        let minX = self.bounds.minX + margin
        let maxX = self.bounds.maxX - margin
        let minY = self.bounds.minY + margin
        let maxY = self.bounds.maxY - margin
        return CGPoint(x: axis(p.x, min(minX, origin?.x ?? minX), max(maxX, origin?.x ?? maxX)),
                       y: axis(p.y, min(minY, origin?.y ?? minY), max(maxY, origin?.y ?? maxY)))
    }

    private var isSpinning: Bool {
        if case .spin = self.touch {
            return true
        }
        return false
    }

    /// How far each drop is from its place in the formation, radians, > 0 ahead along the motion.
    private func formation() -> [ObjectIdentifier: Double] {
        let members = self.satellites.filter { !$0.leaving }
        let n = members.count
        guard n > 1 else {
            return [:]
        }
        let share = 2.0 * Double.pi / Double(n)
        func wrap(_ a: Double) -> Double {
            var x = a.truncatingRemainder(dividingBy: 2.0 * .pi)
            if x > .pi {
                x -= 2.0 * .pi
            }
            if x <= -.pi {
                x += 2.0 * .pi
            }
            return x
        }
        let order = members.sorted { wrap($0.angle) < wrap($1.angle) }
        var sx = 0.0
        var sy = 0.0
        for (k, s) in order.enumerated() {
            sx += cos(s.angle - share * Double(k))
            sy += sin(s.angle - share * Double(k))
        }
        let phase = atan2(sy, sx)
        var lag: [ObjectIdentifier: Double] = [:]
        for (k, s) in order.enumerated() {
            lag[ObjectIdentifier(s)] = wrap(s.angle - phase - share * Double(k)) * self.direction
        }
        return lag
    }

    /// A thrown drop knocks others on its depth with a damped spring, and goes around the avatar.
    private func strike(dt: Double) {
        guard dt > 0.0 else {
            return
        }
        var dents: [ObjectIdentifier: CGVector] = [:]
        for a in self.satellites where a.launched && !a.held {
            for b in self.satellites where b !== a && !b.held {
                let gap = a.radius + b.radius + 4.0
                let depth = 1.0 - min(abs(a.position.z - b.position.z) / (gap * 1.5), 1.0)
                guard depth > 0.0 else {
                    continue
                }
                var dx = b.position.x - a.position.x
                var dy = b.position.y - a.position.y
                var distance = hypot(dx, dy)
                if distance < 0.01 {
                    dx = 1.0
                    dy = 0.0
                    distance = 0.01
                }
                let overlap = gap - distance
                guard overlap > 0.0 else {
                    continue
                }
                let n = CGVector(dx: dx / distance, dy: dy / distance)
                let rel = CGVector(dx: b.offsetVelocity.x - a.offsetVelocity.x, dy: b.offsetVelocity.y - a.offsetVelocity.y)
                let closing = rel.dx * n.dx + rel.dy * n.dy
                let force = (260.0 * overlap - 40.0 * min(closing, 0.0)) * depth
                self.push(a, CGVector(dx: n.dx * -force * 0.5, dy: n.dy * -force * 0.5), dt: dt)
                self.push(b, CGVector(dx: n.dx * force * 0.5, dy: n.dy * force * 0.5), dt: dt)
                let dent = min(overlap / max(min(a.radius, b.radius), 1.0), 0.3)
                let da = dents[ObjectIdentifier(a)] ?? .zero
                dents[ObjectIdentifier(a)] = CGVector(dx: da.dx + n.dx * dent, dy: da.dy + n.dy * dent)
                let db = dents[ObjectIdentifier(b)] ?? .zero
                dents[ObjectIdentifier(b)] = CGVector(dx: db.dx - n.dx * dent, dy: db.dy - n.dy * dent)
            }
            guard abs(a.position.z) < self.avatarRadius else {
                continue
            }
            let dx = a.position.x - self.center.x
            let dy = a.position.y - self.center.y
            let distance = max(hypot(dx, dy), 0.01)
            let overlap = self.avatarRadius + a.radius * 0.7 - distance
            if overlap > 0.0 {
                let n = CGVector(dx: dx / distance, dy: dy / distance)
                let closing = a.offsetVelocity.x * n.dx + a.offsetVelocity.y * n.dy
                let force = 260.0 * overlap - 40.0 * min(closing, 0.0)
                self.push(a, CGVector(dx: n.dx * force, dy: n.dy * force), dt: dt)
            }
        }
        // The dent springs, so it does not flicker at the touching point.
        for s in self.satellites {
            let target = dents[ObjectIdentifier(s)] ?? .zero
            let k = CGFloat(1.0 - exp(-dt / 0.08))
            s.squash.dx += (target.dx - s.squash.dx) * k
            s.squash.dy += (target.dy - s.squash.dy) * k
        }
    }

    /// A knock, pt/s²: half of its part along the ring goes into the drop's speed, the rest into its offset.
    private func push(_ s: ProfileOrbitSatellite, _ force: CGVector, dt: Double) {
        let rate = s.ring.tangent(s.angle, around: self.center)
        let length = max(hypot(rate.dx, rate.dy), 1.0)
        let t = CGVector(dx: rate.dx / length, dy: rate.dy / length)
        let along = force.dx * t.dx + force.dy * t.dy
        s.speed += Double(along / length * 0.5) * dt
        let across = CGVector(dx: force.dx - t.dx * along * 0.5, dy: force.dy - t.dy * along * 0.5)
        s.offsetVelocity = s.offsetVelocity + ProfileOrbitPoint(x: across.dx, y: across.dy, z: 0.0) * CGFloat(dt)
    }

    // MARK: - The finger

    /// The drop a touch at `point` takes: within `reach` radii, the nearest by depth.
    public func hitTest(_ point: CGPoint) -> String? {
        return self.hit(point)?.id
    }

    private func hit(_ point: CGPoint) -> ProfileOrbitSatellite? {
        // The avatar covers the drops behind it: a touch on the avatar never takes one of them (8a review C1).
        let onAvatar = hypot(point.x - self.center.x, point.y - self.center.y) < self.avatarRadius
        return self.satellites
            .filter { !$0.leaving && $0.presence > 0.5 && !(onAvatar && $0.position.z < 0.0) && hypot(point.x - $0.position.x, point.y - $0.position.y) < $0.radius * ProfileOrbit.reach }
            .max { $0.position.z < $1.position.z }
    }

    /// The finger moved: its first call takes a drop or starts a spin (and returns which); later ones carry it.
    public func drag(translation: CGSize, from start: CGPoint, now: Double) -> ProfileOrbitTouchEvent? {
        var event: ProfileOrbitTouchEvent?
        if case .none = self.touch {
            if let hit = self.hit(start) {
                let origin = self.keepsHeldGiftCentered ? hit.position.flat : nil
                self.touch = .hold(hit, since: now, origin: origin)
                if origin != nil {
                    hit.offsetVelocity = .zero
                }
                hit.speed = 0.0
                hit.launched = false
                hit.landing = false
                event = .grabbed(hit.id)
            } else {
                self.touch = .spin
                for s in self.satellites {
                    s.speed = 0.0
                    s.landing = false
                }
                event = .spinStarted
            }
            self.lastTranslation = .zero
        }
        self.translation = translation
        if case .spin = self.touch {
            // The near side follows the finger.
            let turn = Double((translation.width - self.lastTranslation.width) / self.reference)
            for s in self.satellites {
                s.angle -= turn
            }
        }
        self.lastTranslation = translation
        return event
    }

    /// The finger lifted.
    public func release(translation: CGSize, velocity v: CGSize, now: Double, wasDragged: Bool = false) -> ProfileOrbitTouchEvent? {
        defer {
            self.touch = .none
        }
        switch self.touch {
        case let .hold(s, since, origin):
            let tapSized = hypot(translation.width, translation.height) < 8.0
            if origin != nil, !wasDragged, tapSized {
                s.offsetVelocity = self.reduceMotion ? .zero : ProfileOrbitPoint(x: 0, y: 240, z: 0)
                s.landing = true
            } else {
                // Back to the nearest place on the near half, the offset recomputed from it so the drop does not jump.
                let position = s.position
                s.angle = s.ring.nearestFront(to: position.flat, around: self.center)
                let home = s.ring.point(s.angle, around: self.center)
                s.offset = position - home

                // The finger's velocity along the ring becomes the drop's speed; the rest a flight back to it.
                let tangent = s.ring.tangent(s.angle, around: self.center)
                let along = (v.width * tangent.dx + v.height * tangent.dy) / max(tangent.dx * tangent.dx + tangent.dy * tangent.dy, 1.0)
                s.speed = min(max(Double(along), -self.maxSpeed), self.maxSpeed)
                var rest = CGVector(dx: v.width - tangent.dx * along, dy: v.height - tangent.dy * along)
                let restSpeed = hypot(rest.dx, rest.dy)
                if restSpeed > 1500.0 {
                    rest.dx *= 1500.0 / restSpeed
                    rest.dy *= 1500.0 / restSpeed
                }
                s.offsetVelocity = ProfileOrbitPoint(x: rest.dx, y: rest.dy, z: 0.0)
                s.launched = true
            }
            if now - since < ProfileOrbit.tapDuration, tapSized, origin == nil || !wasDragged {
                if !self.reduceMotion {
                    s.pop = now
                }
                return .tapped(s.id)
            }
            return .released(s.id)
        case .spin:
            let speed = min(max(Double(-v.width / self.reference), -self.maxSpeed), self.maxSpeed)
            for s in self.satellites {
                s.speed = speed
            }
            if abs(speed) > 0.25 {
                self.direction = speed > 0.0 ? 1.0 : -1.0
            }
            return .spinReleased(fast: abs(v.width) > 300.0)
        case .none:
            return nil
        }
    }

    /// The gesture ended without a release (the page left, edit mode, the list changed): a held drop goes back to the near
    /// half of its ring as a release sends it, without the finger's speed; a spin keeps its angles.
    public func cancelTouch() {
        if case let .hold(s, _, _) = self.touch {
            let position = s.position
            s.angle = s.ring.nearestFront(to: position.flat, around: self.center)
            s.offset = position - s.ring.point(s.angle, around: self.center)
            s.offsetVelocity = .zero
            s.speed = 0.0
        }
        self.touch = .none
    }

    /// A finger holds a drop or spins the rings.
    public var hasTouch: Bool {
        if case .none = self.touch {
            return false
        }
        return true
    }
}
