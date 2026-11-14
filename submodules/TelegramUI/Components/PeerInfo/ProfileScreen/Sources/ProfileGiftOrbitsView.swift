import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import TelegramStringFormatting
import TelegramPresentationData
import ProfileModel
import ProfileMotion

/// The gifts on orbits around the avatar (slice 8a, F §2.8): two containers, one under the header (the drops behind the
/// avatar) and one over the page (those in front); each frame a drop goes to the one its depth calls for. The orbits step
/// on the page's motion clock; the page feeds the avatar, the scroll, the pull, the photo and the gates.
final class ProfileGiftOrbitsView {
    /// A gift on the orbits: today's cover's (P §1.1, §1.3).
    struct Gift: Equatable {
        /// The collectible's slug.
        let id: String
        let title: String
        let number: Int32
        let model: TelegramMediaFile
        let pattern: TelegramMediaFile?
        /// The backdrop's inner colour.
        let color: UIColor

        static func == (lhs: Gift, rhs: Gift) -> Bool {
            return lhs.id == rhs.id && lhs.title == rhs.title && lhs.number == rhs.number && lhs.model.fileId == rhs.model.fileId && lhs.pattern?.fileId == rhs.pattern?.fileId && lhs.color == rhs.color
        }
    }

    /// The page's inputs, in the containers' coordinates (the screen's: the containers ride the scroll).
    struct Inputs: Equatable {
        /// The avatar at rest: the orbits' centre.
        var center: CGPoint
        var avatarRadius: CGFloat
        /// The avatar now: where the suction draws the drops.
        var suckCenter: CGPoint
        /// Where a held drop may go.
        var bounds: CGRect
        var stretch: CGFloat
        var expand: CGFloat
        /// Edit mode, search or selection.
        var isHidden: Bool
        var suction: CGFloat
        var scroll: CGFloat
        /// The round avatar now (nil while the photo is not a circle): the drops light its rim.
        var avatarCircle: CGRect?
        /// The glass buttons the drops glint on (the action buttons), with their corner radii.
        var glassSpots: [GlassSpot]
    }

    struct GlassSpot: Equatable {
        var rect: CGRect
        var corner: CGFloat
    }

    /// A drop's light this frame, for the rim and the glints.
    private struct Light {
        var position: CGPoint
        var radius: CGFloat
        var color: (Float, Float, Float)
        var isFront: Bool
        var alpha: CGFloat
        var glow: CGFloat
    }

    /// A container of drops: it renders nothing of its own and takes no touches (the page's recognizer does, Task 4).
    final class ContainerView: UIView {
        var accessibilityProvider: (() -> [Any])?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.isUserInteractionEnabled = false
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override var accessibilityElements: [Any]? {
            get {
                return self.accessibilityProvider?()
            }
            set {
            }
        }
    }

    /// VoiceOver: a gift is a button named as today's cover names it, "Title #number".
    private final class GiftElement: UIAccessibilityElement {
        var activate: (() -> Void)?

        override func accessibilityActivate() -> Bool {
            self.activate?()
            return true
        }
    }

    /// The flight away from the avatar: the pull's spread and the photo's scatter, one spring each (`GiftsLayer.swift:40-47`).
    private struct Flight {
        var spread: (value: CGFloat, velocity: CGFloat)
        var scatter: (value: CGFloat, velocity: CGFloat)
        var vanish: CGFloat = 0.0
        /// The melt's target last pass: a melted drop recovers towards it over frames.
        var fading: CGFloat = 0.0
        /// The springs' targets last pass: a flight off them still needs frames.
        var spreadTarget: CGFloat = 0.0
        var scatterTarget: CGFloat = 0.0
    }

    private static let flight: CGFloat = 300.0

    let backContainer = ContainerView()
    let frontContainer = ContainerView()
    /// A drop's VoiceOver activation, and its tap.
    var onTap: ((String) -> Void)?
    /// Where a horizontal drag spins the rings (the header above the action buttons), in the containers' coordinates.
    var spinArea = CGRect()
    private let hapticFeedback = HapticFeedback()
    /// The gesture's touch is the orbits' current one: a touch the page cancelled starts nothing until the next gesture.
    private var isTouching = false
    private var touchStart = CGPoint()

    private let context: AccountContext
    private let orbit = ProfileOrbit(ids: [])
    private let motion: ProfileMotion
    private var ticker: ProfileMotionTicker?
    private var gifts: [Gift] = []
    private var drops: [String: ProfileGiftDropView] = [:]
    /// The avatar's rim light and the buttons' glints (Task 6), under the front drops.
    private let rimLayer = ProfileGiftLightLayer()
    private var glintLayers: [ProfileGiftLightLayer] = []
    /// Each drop's snow globe (F §6.5).
    private var sparkles: [String: ProfileGiftSparkles] = [:]
    /// The liquid's flow phase, accumulated so a change of speed does not jerk it (`FlowClock`).
    private var flowPhase: Double = 0.0
    private var flights: [String: Flight] = [:]
    private var elements: [String: GiftElement] = [:]
    private var inputs: Inputs?
    private var gates = ProfileGiftOrbitsGates(shown: 1.0, scatterTarget: 0.0, suck: 0.0, isInteractive: false, isGone: false)
    private var lastExpand: CGFloat = 0.0
    private var expandIsRising = true
    private var shownFade: CGFloat = 1.0
    private var time: Double = 0.0
    private var lastStepTime: Double?
    private var moments: [ProfileOrbitMoment] = []
    private var dateTimeFormat: PresentationDateTimeFormat?
    /// The page is on screen and the app is active: the orbits move only then.
    var isPageVisible = true {
        didSet {
            if self.isPageVisible != oldValue && self.isPageVisible {
                self.wakeTicker()
            }
        }
    }
    private var observers: [NSObjectProtocol] = []
    private var isAppActive = true
    /// The orbits' own ticker asks for frames (the page's springs may run while it does not, 8a review I2).
    private var isTicking = false
    /// This peer's music this frame (slice 8c): the formation speeds up with the energy and pulses on the beat.
    var pulseProvider: (() -> ProfileOrbitPulse)?
    /// How much the profile is in the night club: the drops glow neon (F §2.7). With the orbits' clock idle (Reduce
    /// Motion: no cruise, a silent pulse) the drops are laid out here, or the neon would hold where it was (8c review M2).
    var night: CGFloat = 0.0 {
        didSet {
            if abs(self.night - oldValue) > 0.001 && !self.isTicking {
                self.layoutDrops(dt: 0.0)
            }
        }
    }
    /// Each shown drop's light for the club, in the containers' coordinates: seven numbers a drop (x, y, radius times
    /// alpha, r, g, b, glow; `Club.swift:61-70`).
    private(set) var clubLights: [Float] = []

    private var pulse: ProfileOrbitPulse {
        return self.pulseProvider?() ?? .silence
    }

    /// The music started or is settling: the orbits take frames for it.
    func wakeForMusic() {
        self.wakeTicker()
    }

    init(context: AccountContext, motion: ProfileMotion) {
        self.context = context
        self.motion = motion
        self.orbit.cruise = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.35
        self.orbit.reduceMotion = UIAccessibility.isReduceMotionEnabled
        self.frontContainer.accessibilityProvider = { [weak self] in
            return self?.accessibilityElements() ?? []
        }
        self.rimLayer.contentsScale = UIScreenScale
        self.rimLayer.isHidden = true
        self.frontContainer.layer.insertSublayer(self.rimLayer, at: 0)
        // The chat's expansion fades the containers (the pattern's fade): under the drops' lenses a fade has to apply to
        // the group, or the inherited opacity scales their displacement maps and slides what they refract (the 8d
        // wave's review, I1). Offscreen only while one fades.
        self.backContainer.layer.allowsGroupOpacity = true
        self.frontContainer.layer.allowsGroupOpacity = true
        let center = NotificationCenter.default
        self.observers.append(center.addObserver(forName: UIAccessibility.reduceMotionStatusDidChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
            guard let self else {
                return
            }
            self.orbit.cruise = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.35
            self.orbit.reduceMotion = UIAccessibility.isReduceMotionEnabled
            self.wakeTicker()
        }))
        self.observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.isAppActive = false
        }))
        self.observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main, using: { [weak self] _ in
            guard let self else {
                return
            }
            self.isAppActive = true
            self.wakeTicker()
        }))
    }

    deinit {
        self.ticker?.invalidate()
        for observer in self.observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// The gifts, and the page's inputs this pass. The drops are laid out at once (without a step when the clock is still).
    func update(gifts: [Gift], inputs: Inputs, dateTimeFormat: PresentationDateTimeFormat) {
        self.dateTimeFormat = dateTimeFormat
        if gifts != self.gifts {
            self.gifts = gifts
            self.orbit.setIds(gifts.map(\.id))
        }
        if inputs.expand != self.lastExpand {
            self.expandIsRising = inputs.expand > self.lastExpand
            self.lastExpand = inputs.expand
        }
        let gates = profileGiftOrbitsGates(isEditing: inputs.isHidden, isSearching: false, isSelecting: false, expand: inputs.expand, expandIsRising: self.expandIsRising, suction: inputs.suction, scroll: inputs.scroll)
        if gates.isInteractive != self.gates.isInteractive {
            UIAccessibility.post(notification: .layoutChanged, argument: nil)
        }
        // The pull or the photo moved the flights' targets, or a drop is still melted: the flights travel on the orbits'
        // own frames (under Reduce Motion the ticker is otherwise idle, 8a review I2).
        let targetsMoved = inputs.stretch != self.inputs?.stretch || gates.scatterTarget != self.gates.scatterTarget || self.flights.values.contains(where: { $0.vanish > 0.001 })
        self.gates = gates
        self.inputs = inputs
        self.orbit.center = inputs.center
        self.orbit.avatarRadius = inputs.avatarRadius
        self.orbit.bounds = inputs.bounds
        if !gates.isInteractive {
            self.orbit.cancelTouch()
            self.isTouching = false
        }
        if self.ticker == nil && !gifts.isEmpty {
            self.isTicking = true
            self.ticker = self.motion.addTicker { [weak self] dt in
                guard let self else {
                    return false
                }
                let needsFrames = self.tick(dt)
                self.isTicking = needsFrames
                return needsFrames
            }
        } else if self.needsFrames || targetsMoved {
            self.wakeTicker()
        }
        // The scene moved without the clock (a scroll, the pull): the drops follow without a physics step.
        if self.moments.isEmpty || !self.isTicking {
            self.moments = self.orbit.step(dt: 0.0, now: self.time, pulse: self.pulse)
        }
        self.layoutDrops(dt: 0.0)
    }

    /// Asks for frames, when the orbits may move at all (on screen, active, not drawn in or scattered).
    private func wakeTicker() {
        guard let ticker = self.ticker, self.isPageVisible, self.isAppActive, !self.gates.isGone else {
            return
        }
        self.isTicking = true
        ticker.wake()
    }

    /// Whether the clock should keep stepping the orbits.
    private var needsFrames: Bool {
        guard self.inputs != nil, !self.gifts.isEmpty || !self.orbit.satellites.isEmpty else {
            return false
        }
        if !self.isPageVisible || !self.isAppActive || self.gates.isGone {
            return false
        }
        if abs(self.shownFade - self.gates.shown) > 0.001 {
            return true
        }
        if self.gates.shown <= 0.0 {
            return false
        }
        return self.orbit.isMoving || self.flightsMoving || self.pulse.on > 0.001
    }

    private var flightsMoving: Bool {
        for flight in self.flights.values {
            if abs(flight.spread.velocity) > 0.5 || abs(flight.scatter.velocity) > 0.005 || flight.vanish > flight.fading + 0.001 {
                return true
            }
            if abs(flight.spread.value - flight.spreadTarget) > 0.5 || abs(flight.scatter.value - flight.scatterTarget) > 0.005 {
                return true
            }
        }
        return false
    }

    private func tick(_ dt: Double) -> Bool {
        guard self.inputs != nil else {
            return false
        }
        let gates = self.gates
        self.time += dt
        self.lastStepTime = self.time
        // Edit mode, search and selection fade the drops over 0.2 s (today's hides the cover).
        let fadeStep = CGFloat(dt / 0.2)
        if self.shownFade < gates.shown {
            self.shownFade = min(gates.shown, self.shownFade + fadeStep)
        } else if self.shownFade > gates.shown {
            self.shownFade = max(gates.shown, self.shownFade - fadeStep)
        }
        self.flowPhase += dt * 0.9
        self.moments = self.orbit.step(dt: dt, now: self.time, pulse: self.pulse)
        self.layoutDrops(dt: dt)
        return self.needsFrames
    }


    // MARK: - Layout

    private func layoutDrops(dt: Double) {
        guard let inputs = self.inputs else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let giftsById = Dictionary(self.gifts.map { ($0.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        var validIds = Set<String>()
        let gates = self.gates
        let scatterTarget = gates.scatterTarget
        var frontOrder: [ProfileGiftDropView] = []
        var backOrder: [ProfileGiftDropView] = []
        var lights: [Light] = []
        for m in self.moments {
            validIds.insert(m.id)
            let ring = CGFloat(m.ringIndex)
            // The pull spreads the drops from the avatar, outer rings further and a little later; the photo throws them past
            // the screen's edges and back (`GiftsLayer.swift:136-150`).
            let spreadTarget = max(inputs.stretch, 0.0) * (0.45 + 0.12 * ring)
            var flight = self.flights[m.id] ?? Flight(spread: (spreadTarget, 0.0), scatter: (scatterTarget, 0.0))
            if dt > 0.0 {
                flight.spread = self.spring(flight.spread, to: spreadTarget, duration: 0.34 + 0.04 * ring, bounce: 0.18, dt: dt)
                if scatterTarget > 0.5 {
                    flight.scatter = self.spring(flight.scatter, to: scatterTarget, duration: 0.3 + 0.03 * ring, bounce: 0.0, dt: dt)
                } else {
                    flight.scatter = self.spring(flight.scatter, to: scatterTarget, duration: 0.6 + 0.07 * ring, bounce: 0.3, dt: dt)
                }
            } else if !self.isTicking {
                // The orbits' clock is still (drawn in, scattered, off screen): the flights stand at their targets.
                flight.spread = (spreadTarget, 0.0)
                flight.scatter = (scatterTarget, 0.0)
            }
            flight.spreadTarget = spreadTarget
            flight.scatterTarget = scatterTarget

            let dx = m.position.x - inputs.center.x
            let dy = m.position.y - inputs.center.y
            let r = max(hypot(dx, dy), 1.0)
            let push = flight.spread.value + ProfileGiftOrbitsView.flight * flight.scatter.value
            var position = CGPoint(x: m.position.x + dx / r * push, y: m.position.y + dy / r * push + inputs.stretch * 0.6)
            let out = min(max(flight.scatter.value, 0.0), 1.0)
            // The scroll draws a drop behind the avatar on a spiral, nearer ones first (`GiftsLayer.swift:156-171`).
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
            // Flying off, a drop melts; it comes back no faster than in about 0.17 s (`GiftsLayer.swift:172-185`).
            let gone = ProfileCurve.smooth(ProfileCurve.ramp(out, 0.25, 0.7))
            let fading = self.expandIsRising ? max(ProfileCurve.smooth(ProfileCurve.ramp(inputs.expand, 0.02, 0.2)), gone) : gone
            var vanish = max(fading, flight.vanish - CGFloat(dt) * 6.0)
            if dt == 0.0 && !self.isTicking {
                // The orbits' clock is still: the melt stands at its target too.
                vanish = fading
            }
            flight.vanish = vanish
            flight.fading = fading
            self.flights[m.id] = flight
            let alpha = (1.0 - vanish) * (1.0 - ProfileCurve.smooth(ProfileCurve.ramp(sucked, 0.8, 1.0))) * self.shownFade
            let radius = m.radius * (1.0 - 0.2 * out) * (1.0 - 0.7 * sucked)
            let grow = CGFloat(min(max(m.grow, 0.0), 1.0))
            // The drop's liquid: its pull on a rubber band of 0.55 radii, the edge's wobble quieter when held, the shade
            // behind the avatar, the haze thicker when held (`GiftsLayer.swift:200-230`, `Gift.swift:200-207`).
            let pull = ProfileGiftOrbitsView.rubber(m.pull, limit: max(radius, 1.0) * 0.55)
            let ringSize = ProfileOrbitRing.all[m.ringIndex].size
            let maximumSide = (ringSize * 3.3 * 1.75).rounded(.up) * 2.0
            let reach = m.radius * 2.0 + 48.0 + max(abs(pull.width), abs(pull.height)) * 2.0
            let side = m.grow > 0.01 ? maximumSide : min(max((reach / 16.0).rounded(.up) * 16.0, 32.0), maximumSide)
            let globe = self.sparkles[m.id] ?? ProfileGiftSparkles()
            self.sparkles[m.id] = globe
            globe.step(dt: dt, center: position, radius: radius, grow: Double(grow), kick: 0.0)
            let scale = UIScreenScale
            let snapped = CGPoint(x: (position.x * scale).rounded() / scale, y: (position.y * scale).rounded() / scale)

            // A removed gift's drop shrinks out with what it had (8a review I1): the gift is needed only to make a drop.
            let drop: ProfileGiftDropView
            if let current = self.drops[m.id] {
                drop = current
            } else if let gift = giftsById[m.id] {
                drop = ProfileGiftDropView(context: self.context, gift: gift)
                self.drops[m.id] = drop
            } else {
                continue
            }
            // A melted or drawn-in drop keeps its last frame: no Metal passes for nothing (`GiftsLayer.swift:196-205`).
            if alpha < 0.01 || radius < 0.5 {
                drop.isHidden = true
                continue
            }
            drop.update(ProfileGiftDropView.Parameters(
                radius: radius,
                side: side,
                frac: CGPoint(x: position.x - snapped.x, y: position.y - snapped.y),
                grow: grow,
                time: self.time,
                flow: self.flowPhase,
                wobble: 1.05 * (1.0 - 0.45 * grow) * CGFloat(m.liquid),
                dim: 0.08 * min(max(-m.z / 100.0, 0.0), 1.0),
                fill: 1.0 + CGFloat(min(max(m.grow, 0.0), 1.2)),
                glow: profileClubNeonGlow(glow: CGFloat(min(m.glow, 1.4)), night: self.night),
                pull: pull,
                squash: m.squash,
                alpha: alpha,
                isPlaying: m.isPlaying,
                stars: globe.packed(radius: radius, time: self.time, grow: Double(grow), beat: m.beat)
            ))
            drop.center = snapped
            drop.isHidden = false
            var red: CGFloat = 1.0
            var green: CGFloat = 1.0
            var blue: CGFloat = 1.0
            _ = drop.gift.color.getRed(&red, green: &green, blue: &blue, alpha: nil)
            lights.append(Light(position: position, radius: radius, color: (Float(red), Float(green), Float(blue)), isFront: m.z > 0.0, alpha: alpha, glow: CGFloat(m.glow)))
            // Behind the avatar: under the header; in front: over the page (F §2.8).
            if m.z < 0.0 {
                backOrder.append(drop)
            } else {
                frontOrder.append(drop)
            }
        }
        // The moments come sorted by depth: each container keeps that order, touched only when it changed (a layer put
        // back into the tree restarts the sticker's animation, 8a review I5).
        self.arrange(backOrder, in: self.backContainer)
        self.arrange(frontOrder, in: self.frontContainer)
        self.layoutLights(lights, inputs: inputs)
        var clubLights: [Float] = []
        for light in lights where light.alpha > 0.01 && light.radius > 0.5 {
            clubLights.append(contentsOf: [Float(light.position.x), Float(light.position.y), Float(light.radius * light.alpha), light.color.0, light.color.1, light.color.2, Float(light.glow)])
        }
        self.clubLights = clubLights
        for (id, drop) in self.drops where !validIds.contains(id) {
            drop.removeFromSuperview()
            self.drops[id] = nil
            self.flights[id] = nil
            self.elements[id] = nil
            self.sparkles[id] = nil
        }
        CATransaction.commit()
    }

    private func arrange(_ order: [ProfileGiftDropView], in container: UIView) {
        let current = container.subviews.compactMap { $0 as? ProfileGiftDropView }.filter { view in order.contains(where: { $0 === view }) }
        if current.count == order.count && zip(current, order).allSatisfy({ $0 === $1 }) {
            return
        }
        for drop in order {
            if drop.superview !== container {
                drop.prepareForMove()
                container.addSubview(drop)
            } else {
                container.bringSubviewToFront(drop)
            }
        }
    }

    /// The drops' light on the round avatar's rim and on the glass buttons (F §2.8; `GiftsLayer.swift:582-605`,
    /// `Glints.swift`): drops behind the avatar light at 0.55, melting ones fade.
    private func layoutLights(_ lights: [Light], inputs: Inputs) {
        // The rim: only while the photo is a circle, fading as the photo opens and the suction draws the drops in.
        let rimAlpha = (1.0 - ProfileCurve.smooth(ProfileCurve.ramp(inputs.expand, 0.0, 0.1))) * (1.0 - self.gates.suck) * self.shownFade
        if let avatar = inputs.avatarCircle, rimAlpha > 0.01, !lights.isEmpty {
            let side = (avatar.width * 1.04 + 8.0).rounded(.up)
            let origin = CGPoint(x: avatar.midX - side * 0.5, y: avatar.midY - side * 0.5)
            let frame = CGRect(origin: origin, size: CGSize(width: side, height: side))
            if self.rimLayer.frame != frame {
                self.rimLayer.frame = frame
            }
            let radius = avatar.width * 0.5
            self.rimLayer.params = ProfileGiftLightLayer.Params(shape: SIMD4<Float>(Float(side * 0.5), Float(side * 0.5), Float(radius), Float(radius)), extra: SIMD4<Float>(Float(UIScreenScale), 1.0, Float(radius), 0.0))
            var data: [Float] = []
            for light in lights {
                data += [Float(light.position.x - origin.x), Float(light.position.y - origin.y), Float(light.radius), light.color.0, light.color.1, light.color.2, Float((light.isFront ? 1.0 : 0.55) * light.alpha)]
            }
            self.rimLayer.drops = data
            self.rimLayer.opacity = Float(rimAlpha)
            self.rimLayer.isHidden = false
        } else {
            self.rimLayer.isHidden = true
        }

        // The glints: a drop within 130 pt of a button lights its edge on its side.
        while self.glintLayers.count < inputs.glassSpots.count {
            let layer = ProfileGiftLightLayer()
            layer.contentsScale = UIScreenScale
            self.frontContainer.layer.insertSublayer(layer, above: self.rimLayer)
            self.glintLayers.append(layer)
        }
        for (index, layer) in self.glintLayers.enumerated() {
            guard index < inputs.glassSpots.count, self.shownFade > 0.01 else {
                layer.isHidden = true
                continue
            }
            let spot = inputs.glassSpots[index]
            let box = spot.rect.insetBy(dx: -3.0, dy: -3.0)
            var data: [Float] = []
            for light in lights where light.alpha > 0.01 && light.radius > 0.5 {
                let dx = max(spot.rect.minX - light.position.x, 0.0, light.position.x - spot.rect.maxX)
                let dy = max(spot.rect.minY - light.position.y, 0.0, light.position.y - spot.rect.maxY)
                guard hypot(dx, dy) - light.radius < 130.0 else {
                    continue
                }
                let strength = light.alpha * (light.isFront ? 1.0 : 0.55) * (0.5 + 0.6 * light.glow)
                data += [Float(light.position.x - box.minX), Float(light.position.y - box.minY), Float(light.radius), light.color.0, light.color.1, light.color.2, Float(strength)]
            }
            if data.isEmpty {
                layer.isHidden = true
                continue
            }
            if layer.frame != box {
                layer.frame = box
            }
            layer.params = ProfileGiftLightLayer.Params(shape: SIMD4<Float>(Float(box.width * 0.5), Float(box.height * 0.5), Float(spot.rect.width * 0.5), Float(spot.rect.height * 0.5)), extra: SIMD4<Float>(Float(UIScreenScale), 0.0, Float(spot.corner), 0.0))
            layer.drops = data
            layer.opacity = Float(self.shownFade)
            layer.isHidden = false
        }
    }

    /// The rubber band the liquid's pull is held on (`Jelly.rubber`): nearly level at first, never past `limit`.
    private static func rubber(_ v: CGSize, limit: CGFloat) -> CGSize {
        let length = hypot(v.width, v.height)
        guard length > 0.01 else {
            return .zero
        }
        let k = limit * tanh(length / limit) / length
        return CGSize(width: v.width * k, height: v.height * k)
    }

    /// The prototype's `Spring1D` (`GiftsSupport.swift:46-70`), on Display's closed-form spring.
    private func spring(_ state: (value: CGFloat, velocity: CGFloat), to target: CGFloat, duration: CGFloat, bounce: CGFloat, dt: Double) -> (value: CGFloat, velocity: CGFloat) {
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        let result = NavigationTransitionSpring(duration: duration, bounce: reduceMotion ? 0.0 : bounce).advance(value: state.value, velocity: state.velocity, target: target, time: CGFloat(dt))
        return (result.value, result.velocity)
    }

    // MARK: - The finger (F §4.3)

    /// A drop is under the point, and the drops take touches now.
    func canGrab(at point: CGPoint) -> Bool {
        guard self.gates.isInteractive, self.shownFade > 0.99 else {
            return false
        }
        return self.orbit.hitTest(point) != nil
    }

    func isInSpinArea(_ point: CGPoint) -> Bool {
        return self.gates.isInteractive && self.shownFade > 0.99 && !self.gifts.isEmpty && self.spinArea.contains(point)
    }

    func beginTouch(at point: CGPoint) {
        self.isTouching = true
        self.touchStart = point
        self.handle(self.orbit.drag(translation: .zero, from: point, now: self.time))
        self.wakeTicker()
    }

    func moveTouch(translation: CGSize) {
        guard self.isTouching, self.orbit.hasTouch else {
            return
        }
        _ = self.orbit.drag(translation: translation, from: self.touchStart, now: self.time)
    }

    func endTouch(translation: CGSize, velocity: CGSize) {
        guard self.isTouching, self.orbit.hasTouch else {
            self.isTouching = false
            return
        }
        self.isTouching = false
        self.handle(self.orbit.release(translation: translation, velocity: velocity, now: self.time))
        self.wakeTicker()
    }

    func cancelTouch() {
        self.isTouching = false
        self.orbit.cancelTouch()
        self.wakeTicker()
    }

    /// The haptics (F §4.4) and a tap's gift.
    private func handle(_ event: ProfileOrbitTouchEvent?) {
        guard let event else {
            return
        }
        switch event {
        case .grabbed:
            self.hapticFeedback.impact(.soft, intensity: 1.0)
        case .spinStarted:
            self.hapticFeedback.impact(.light, intensity: 0.3)
        case .released:
            self.hapticFeedback.impact(.light, intensity: 0.5)
        case let .tapped(id):
            self.hapticFeedback.impact(.light, intensity: 0.5)
            self.onTap?(id)
        case let .spinReleased(fast):
            if fast {
                self.hapticFeedback.impact(.light, intensity: 0.5)
            }
        }
    }

    // MARK: - VoiceOver

    private func accessibilityElements() -> [Any] {
        guard self.gates.isInteractive, let dateTimeFormat = self.dateTimeFormat else {
            return []
        }
        var result: [(frame: CGRect, element: GiftElement)] = []
        for gift in self.gifts {
            guard let drop = self.drops[gift.id], !drop.isHidden, drop.alpha > 0.01, let superview = drop.superview else {
                continue
            }
            let element = self.elements[gift.id] ?? GiftElement(accessibilityContainer: self.frontContainer)
            self.elements[gift.id] = element
            element.accessibilityLabel = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
            element.accessibilityTraits = .button
            let radius = drop.dropRadius
            let frame = superview.convert(CGRect(x: drop.center.x - radius, y: drop.center.y - radius, width: radius * 2.0, height: radius * 2.0), to: self.frontContainer)
            element.accessibilityFrameInContainerSpace = frame
            let id = gift.id
            element.activate = { [weak self] in
                self?.onTap?(id)
            }
            result.append((frame, element))
        }
        // Top to bottom, left to right, as today's cover.
        result.sort { lhs, rhs in
            if abs(lhs.frame.minY - rhs.frame.minY) > 1.0 {
                return lhs.frame.minY < rhs.frame.minY
            }
            return lhs.frame.minX < rhs.frame.minX
        }
        return result.map(\.element)
    }
}
