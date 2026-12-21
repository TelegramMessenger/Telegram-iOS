import Foundation
import UIKit
import Display
import AccountContext
import TelegramCore
import TelegramStringFormatting
import TelegramPresentationData
import ProfileModel
import ProfileMotion
import CoreList

#if DEBUG
/// `TG_PROFILE_GIFTS_LOG=1` (DEBUG): the gifts' intro logs (arrival, landing, warm-up, first ticks), read once.
let profileGiftsLogEnabled: Bool = ProcessInfo.processInfo.environment["TG_PROFILE_GIFTS_LOG"] == "1"
#endif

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
    /// The gifts' intro (`ProfileOrbitIntro`): held (their drops made ready, hidden, nothing drawn), baked with the open
    /// (drawn once, springing in as render-server keyframes, nothing ticking), live once the open looks landed.
    private var intro = ProfileOrbitIntro()
    /// Whether the open's bake waits for the next main-thread turn.
    private var isBakeScheduled = false
    /// The drops' motion baked on the render server (`DropBake`), while it plays: the open's, or a page motion's.
    private var dropBake: DropBake?
    private var drops: [String: ProfileGiftDropView] = [:]
    /// The avatar's rim light and the buttons' glints (Task 6), under the front drops.
    private let rimLayer = ProfileGiftLightLayer()
    private var glintLayers: [ProfileGiftLightLayer] = []
    /// Each drop's snow globe (F §6.5).
    private var sparkles: [String: ProfileGiftSparkles] = [:]
    /// The liquid's flow phase, accumulated so a change of speed does not jerk it (`FlowClock`).
    private var flowPhase: Double = 0.0
    /// Each drop's flight away from the avatar (`profileGiftDropPlacement`).
    private var flights: [String: ProfileGiftFlight] = [:]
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
        self.rimLayer.isHidden = true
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

    /// The gifts, whether they may join their orbit yet (`intro`), and the page's inputs this pass. The drops are laid out
    /// at once (without a step when the clock is still).
    func update(gifts: [Gift], intro: ProfileOrbitIntro, inputs: Inputs, dateTimeFormat: PresentationDateTimeFormat) {
        // One transaction for the whole update. The hand-off removes the bake's keyframes, which leaves the drops' models
        // parked at the bake's end (half a second further round), and the live layout then writes where they are. In a
        // turn with no transaction open yet (the landing's timer), the first explicit transaction is the outermost one
        // and commits to the render server at once: the parked models showed for a frame or two before the live layout's
        // commit (Simulator B, 2026-11-18: in 3 of 4 chat-title expansions).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }
        self.dateTimeFormat = dateTimeFormat
        if gifts != self.gifts || intro != self.intro {
            let previousPhase = self.intro.phase
            #if DEBUG
            if profileGiftsLogEnabled {
                NSLog("PROFILE-GIFTS orbits phase=%@ gifts=%d bake=%d t=%.3f", "\(intro.phase)", gifts.count, self.dropBake != nil ? 1 : 0, CACurrentMediaTime())
            }
            #endif
            self.gifts = gifts
            self.intro = intro
            switch intro.phase {
            case .held:
                self.orbit.setIds([])
                self.prepareDrops()
            case .baked:
                self.prepareDrops()
                if let dropBake = self.dropBake, dropBake.isOpen {
                    // Gifts known mid-open: the formation and the crowd change from now, the others keep their motion.
                    dropBake.bake.resimulate(from: CACurrentMediaTime() - dropBake.begin, ids: gifts.map(\.id))
                    self.installDropBake(dropBake)
                } else {
                    self.scheduleBake()
                }
            case .live:
                if case .baked = previousPhase {
                    self.handOff()
                } else if let dropBake = self.dropBake, !dropBake.isOpen {
                    // Gifts arriving or leaving during a page motion: its bake goes on from now with the new set (the
                    // spec's "as a layout re-bakes the header").
                    self.prepareDrops()
                    for drop in self.drops.values {
                        drop.suppressesLens = false
                    }
                    dropBake.bake.resimulate(from: CACurrentMediaTime() - dropBake.begin, ids: gifts.map(\.id))
                    self.installDropBake(dropBake)
                } else {
                    // Held until now (no open ran, Reduce Motion) or live already: today's spring-in.
                    self.orbit.setIds(gifts.map(\.id))
                    for drop in self.drops.values {
                        drop.suppressesLens = false
                    }
                }
            }
        }
        if inputs.expand != self.lastExpand {
            self.expandIsRising = inputs.expand > self.lastExpand
            self.lastExpand = inputs.expand
        }
        let gates = profileGiftOrbitsGates(isEditing: inputs.isHidden, isSearching: false, isSelecting: false, expand: inputs.expand, expandIsRising: self.expandIsRising, suction: inputs.suction, scroll: inputs.scroll)
        if profileGiftOrbitsPostsLayoutChange(hasGifts: !gifts.isEmpty, wasInteractive: self.gates.isInteractive, isInteractive: gates.isInteractive) {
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
        if self.ticker == nil && !gifts.isEmpty && intro.phase == .live {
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
        // No gifts and no drops (a kind that shows orbits makes its containers before any gift is known): nothing to
        // draw or light.
        if gifts.isEmpty && self.drops.isEmpty {
            return
        }
        // The drops' motion plays on the render server: no live layout until it ends. A page motion's tick (the header's
        // `.events` pass) draws the surfaces and arranges the drops from the bake.
        if let dropBake = self.dropBake {
            if !dropBake.isOpen {
                self.tickMotion(dropBake)
            }
            return
        }
        // The scene moved without the clock (a scroll, the pull): the drops follow without a physics step.
        if self.moments.isEmpty || !self.isTicking {
            self.moments = self.orbit.step(dt: 0.0, now: self.time, pulse: self.pulse)
        }
        self.layoutDrops(dt: 0.0)
    }

    /// The gifts and the intro on the inputs of the page's last pass, without laying the page out. False before any pass.
    @discardableResult
    func update(gifts: [Gift], intro: ProfileOrbitIntro) -> Bool {
        guard let inputs = self.inputs, let dateTimeFormat = self.dateTimeFormat else {
            return false
        }
        self.update(gifts: gifts, intro: intro, inputs: inputs, dateTimeFormat: dateTimeFormat)
        return true
    }

    /// The gifts' drops before the live orbit: each starts loading its sticker's first frame and its pattern's atlas, with
    /// no lens. Hidden and in no container until a bake shows them.
    private func prepareDrops() {
        for (index, gift) in self.gifts.enumerated() where self.drops[gift.id] == nil {
            let drop = ProfileGiftDropView(context: self.context, gift: gift, surface: profileGiftDropSurface(ringIndex: ProfileOrbitRing.ringIndex(forGift: index)))
            drop.suppressesLens = true
            drop.isHidden = true
            self.drops[gift.id] = drop
        }
    }

    /// The bake runs in the next main-thread turn, never in the one that starts the open (its first draws would hold
    /// that turn's commit, and the open's start with it).
    private func scheduleBake() {
        if self.isBakeScheduled {
            return
        }
        self.isBakeScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.bake()
        }
    }

    /// The open runs (ProfileScreen/CLAUDE.md, "Gifts on open"): the drops orbit and spring in on the render server from
    /// the open's spring origin (`profileGiftBakeOrigin`) to past the expected hand-off (`profileGiftOpenBakeEnd`), their
    /// surfaces drawn once with the time frozen, no lens and no lights. Nothing ticks until the hand-off.
    private func bake() {
        self.isBakeScheduled = false
        // No gifts yet, no bake: gifts known later in the open bake their own spring from nothing (the `.baked` update).
        // An empty open bake took them by re-simulating instead, and, since the landing does not reach an orbits view
        // without gifts, an empty bake whose gifts never came extended itself every half second while the profile stayed
        // open.
        guard case let .baked(springStart, handOff) = self.intro.phase, let inputs = self.inputs, self.dropBake == nil, !self.gifts.isEmpty else {
            return
        }
        let now = CACurrentMediaTime()
        let origin = profileGiftBakeOrigin(springStart: springStart, bakeTime: now)
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS bake springStart=%.3f origin=%.3f handOff=%.3f t=%.3f", springStart, origin, handOff, now)
        }
        #endif
        // Every gift springs in from nothing, at its size for how many there are (the crowd's scale settled at once).
        self.orbit.setIds(self.gifts.map(\.id))
        self.orbit.settleCrowd()
        let start = DropBake.Start(orbit: self.orbit.snapshot(), flights: self.flights, orbitTime: self.time)
        let bake = ProfileGiftOrbitBake(orbit: start.orbit, flights: start.flights, orbitTime: start.orbitTime, pulse: self.pulse)
        let bakeInputs = self.bakeInputs(inputs)
        let duration = max(profileGiftOpenBakeEnd(handOff: handOff), now + profileGiftOpenBakeMargin) - origin
        ProfileGiftOrbitsView.appendOpenVertices(to: bake, from: 0.0, through: duration, inputs: bakeInputs)
        let dropBake = DropBake(bake: bake, begin: origin, isOpen: true, start: start, expandIsRising: self.expandIsRising)
        self.dropBake = dropBake
        self.installDropBake(dropBake)
        self.scheduleOpenExtension(dropBake)
    }

    /// The open's vertices every `ProfileGiftOrbitBake.keyframeSpacing` from `start` (exclusive unless the bake is empty) to
    /// `end`, `end` included.
    private static func appendOpenVertices(to bake: ProfileGiftOrbitBake, from start: Double, through end: Double, inputs: ProfileGiftBakeInputs) {
        var t = start
        if bake.vertices.isEmpty {
            bake.append(t: t, inputs: inputs)
        }
        while t + ProfileGiftOrbitBake.keyframeSpacing < end - 1e-6 {
            t += ProfileGiftOrbitBake.keyframeSpacing
            bake.append(t: t, inputs: inputs)
        }
        bake.append(t: end, inputs: inputs)
    }

    /// A swipe back can hold the open's landing past the bake: shortly before its end, a bake still running goes on for
    /// another margin, so the drops never freeze at its last frame.
    private func scheduleOpenExtension(_ dropBake: DropBake) {
        guard let last = dropBake.bake.vertices.last else {
            return
        }
        let delay = max(0.0, dropBake.begin + last.t - 0.15 - CACurrentMediaTime())
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: { [weak self, weak dropBake] in
            guard let self, let dropBake, self.dropBake === dropBake, !self.intro.hasLanded, let last = dropBake.bake.vertices.last else {
                return
            }
            ProfileGiftOrbitsView.appendOpenVertices(to: dropBake.bake, from: last.t, through: last.t + profileGiftOpenBakeMargin, inputs: last.inputs)
            self.installDropBake(dropBake)
            self.scheduleOpenExtension(dropBake)
        })
    }

    /// The open looks landed: the live orbit takes over from where the render server is, a frame ahead (the live orbit's
    /// frames reach the screen a frame after they are computed); the lens and the lights fade in. Gifts known after the
    /// open spring in live from nothing. The moments are stepped here, so the hand-off's own frame draws the handed state.
    private func handOff() {
        let now = CACurrentMediaTime()
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS handOff bake=%d t=%.3f", self.dropBake != nil ? 1 : 0, now)
        }
        #endif
        let frameInterval = 1.0 / Double(max(60, UIScreen.main.maximumFramesPerSecond))
        if let dropBake = self.dropBake {
            self.takeState(of: dropBake, at: now + frameInterval)
        }
        self.orbit.setIds(self.gifts.map(\.id))
        self.moments = self.orbit.step(dt: 0.0, now: self.time, pulse: self.pulse)
        // Making the lenses is cheap (under 0.1 ms each on Simulator B); the hand-off's cost is its commit, the drops' Metal
        // passes at their handed size.
        for drop in self.drops.values {
            drop.suppressesLens = false
            drop.fadeInLens(duration: 0.2)
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0.0 as NSNumber
        fade.duration = 0.2
        for layer in [self.rimLayer] + self.glintLayers {
            layer.add(fade, forKey: "profileGiftLightsFade")
        }
    }

    // MARK: - The baked motion (the gifts' baked motion, 2026-11-18)

    /// The drops' motion as it plays on the render server: the simulation (`ProfileGiftOrbitBake`), its time 0 (CA time),
    /// the vertices its keyframes are on (about 20 Hz) and their recording.
    private final class DropBake {
        struct Start {
            var orbit: ProfileOrbitState
            var flights: [String: ProfileGiftFlight]
            var orbitTime: Double
        }

        let bake: ProfileGiftOrbitBake
        let begin: Double
        let isOpen: Bool
        let start: Start
        var keyframes: [Int] = []
        var recording: MotionRecording?
        /// A page motion's recording: the photo's `expand` at the last vertex and whether it was rising (the gates' rule).
        var recordedExpand: CGFloat?
        var recordedExpandIsRising: Bool
        /// A page motion's last tick (CA time).
        var lastTick: Double?

        init(bake: ProfileGiftOrbitBake, begin: Double, isOpen: Bool, start: Start, expandIsRising: Bool) {
            self.bake = bake
            self.begin = begin
            self.isOpen = isOpen
            self.start = start
            self.recordedExpandIsRising = expandIsRising
        }
    }

    /// A page motion's bake being recorded (`recordMotion`), until the header installs it (`installMotion`).
    private var recordingMotion: DropBake?

    /// The header records the page's motion (the pass's `.record` mode): the drops are simulated on the same vertices, in
    /// order (ProfileScreen/CLAUDE.md, "The gifts' baked motion"). Vertex 0 starts a bake: from the running page bake's
    /// first state when it re-records the same timeline (a layout), else from the running bake's state at the new begin
    /// time, else from the live orbit. A later vertex first (a brake: the vertices the cut shares are kept) truncates the
    /// running bake there. Nothing is recorded while the drops are not live or not shown, and nothing for a motion that
    /// began before the live orbit's state (a grab ended the drops' bake mid-flight: they stay live until it ends).
    /// `clock`: the layer whose local time `timeline` is on (the page's content host; nil: media time).
    func recordMotion(vertex index: Int, of timeline: MotionTimeline, clock: CALayer?, inputs: Inputs) {
        #if DEBUG
        let debugStart = CACurrentMediaTime()
        defer {
            self.debugMotionMilliseconds += (CACurrentMediaTime() - debugStart) * 1000.0
        }
        #endif
        guard index < timeline.vertices.count else {
            return
        }
        let t = timeline.vertices[index].t
        let target: DropBake
        if index == 0 {
            self.recordingMotion = nil
            let gates = profileGiftOrbitsGates(isEditing: inputs.isHidden, isSearching: false, isSelecting: false, expand: inputs.expand, expandIsRising: self.expandIsRising, suction: inputs.suction, scroll: inputs.scroll)
            guard self.intro.hasLanded, !self.gifts.isEmpty || !self.orbit.satellites.isEmpty, gates.shown > 0.0 || self.shownFade > 0.0 else {
                if let dropBake = self.dropBake, !dropBake.isOpen {
                    self.endMotion(isLeftToFinish: false)
                }
                return
            }
            let now = CACurrentMediaTime()
            // The drops' bakes are on media time (`DropBake.begin`), the page's motion on its content host's.
            let begin = clock?.convertTime(timeline.beginTime, to: nil) ?? timeline.beginTime
            let start: DropBake.Start
            // The gifts' changes the running bake applied go on in the new one (the gifts' review I1: a re-record lost
            // them, and the live orbit restored from it kept the old set).
            let idsChanges: [ProfileGiftIdsChange]
            if let running = self.dropBake, !running.isOpen, abs(running.begin - begin) < 1e-6 {
                start = running.start
                idsChanges = running.bake.idsChanges
            } else if let running = self.dropBake {
                let state = running.bake.state(at: begin - running.begin)
                start = DropBake.Start(orbit: state.orbit, flights: state.flights, orbitTime: state.orbitTime)
                idsChanges = running.bake.idsChanges(after: begin - running.begin)
            } else if begin < now - 0.05 {
                return
            } else {
                start = DropBake.Start(orbit: self.orbit.snapshot(), flights: self.flights, orbitTime: self.time)
                idsChanges = []
            }
            target = DropBake(bake: ProfileGiftOrbitBake(orbit: start.orbit, flights: start.flights, orbitTime: start.orbitTime, pulse: self.pulse, idsChanges: idsChanges), begin: begin, isOpen: false, start: start, expandIsRising: self.expandIsRising)
            self.recordingMotion = target
        } else if let recording = self.recordingMotion {
            target = recording
        } else if let running = self.dropBake, !running.isOpen, running.bake.vertices.count >= index {
            running.bake.truncate(to: index)
            if let last = running.bake.vertices.last {
                running.recordedExpand = last.inputs.placement.expand
                running.recordedExpandIsRising = last.inputs.placement.expandIsRising
            }
            target = running
            self.recordingMotion = running
        } else {
            return
        }
        if let previous = target.recordedExpand, inputs.expand != previous {
            target.recordedExpandIsRising = inputs.expand > previous
        }
        target.recordedExpand = inputs.expand
        target.bake.append(t: t, inputs: self.bakeInputs(inputs, expandIsRising: target.recordedExpandIsRising))
    }

    /// The header installed the motion it recorded (`ProfileHeaderBake.onInstall`, in its transaction): the drops' keyframes
    /// with it, in place of the running bake's.
    func installMotion() {
        #if DEBUG
        let debugStart = CACurrentMediaTime()
        defer {
            self.debugMotionMilliseconds += (CACurrentMediaTime() - debugStart) * 1000.0
        }
        #endif
        guard let dropBake = self.recordingMotion else {
            return
        }
        self.recordingMotion = nil
        if let running = self.dropBake, running !== dropBake {
            running.recording?.remove()
        }
        self.dropBake = dropBake
        self.installDropBake(dropBake)
    }

    /// The header's bake is over (`ProfileHeaderBake.onRemove`) or a finger took the drops: the live orbit takes the bake's
    /// state now and goes on per tick. Left to finish (the motion ends where its bake does), the keyframes play their last
    /// frames over models parked at the last vertex; otherwise they come off.
    func endMotion(isLeftToFinish: Bool) {
        self.recordingMotion = nil
        guard let dropBake = self.dropBake, !dropBake.isOpen else {
            return
        }
        let state = dropBake.bake.state(at: CACurrentMediaTime() - dropBake.begin)
        self.orbit.restore(state.orbit)
        // The bake's set is the gifts' as the bake knew them; the shown gifts are the truth (a change the bake missed
        // springs in or out live from here).
        self.orbit.setIds(self.gifts.map(\.id))
        self.flights = state.flights
        self.time = state.orbitTime
        self.dropBake = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !isLeftToFinish {
            dropBake.recording?.remove()
        }
        for view in self.drops.values where view.isBaked {
            view.isBaked = false
        }
        CATransaction.commit()
        self.moments = self.orbit.step(dt: 0.0, now: self.time, pulse: self.pulse)
        self.wakeTicker()
    }

    /// A tick of a baked page motion: the drops' surfaces with the live beat, their stars, the lights, the containers and
    /// the depth order, from the bake's sample now. Nothing moves a drop: its position, scale and opacity are keyframes. A
    /// drop gone to nothing hides (and drops its lens) and comes back with the keyframes.
    private func tickMotion(_ dropBake: DropBake) {
        guard let inputs = self.inputs else {
            return
        }
        let now = CACurrentMediaTime()
        let dt = dropBake.lastTick.map { min(max(0.0, now - $0), 1.0 / 30.0) } ?? 0.0
        dropBake.lastTick = now
        let t = now - dropBake.begin
        self.time = dropBake.start.orbitTime + max(0.0, t)
        self.flowPhase += dt * 0.9
        let pulse = self.pulse
        var lights: [Light] = []
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for drop in dropBake.bake.drops(at: t, among: dropBake.keyframes) {
            guard let view = self.drops[drop.moment.id] else {
                continue
            }
            let isGone = drop.placement.alpha < 0.01 || drop.placement.radius < 0.5
            if view.isHidden != isGone {
                view.isHidden = isGone
            }
            if isGone {
                continue
            }
            let position = drop.placement.position
            let beat = profileGiftLiveBeat(pulse: pulse, distanceFromCenter: hypot(position.x - inputs.center.x, position.y - inputs.center.y))
            self.drawBakedSurface(view, drop: drop, dt: dt, beat: beat)
            var red: CGFloat = 1.0
            var green: CGFloat = 1.0
            var blue: CGFloat = 1.0
            _ = view.gift.color.getRed(&red, green: &green, blue: &blue, alpha: nil)
            lights.append(Light(position: position, radius: drop.placement.radius, color: (Float(red), Float(green), Float(blue)), isFront: drop.moment.z > 0.0, alpha: drop.placement.alpha, glow: CGFloat(drop.moment.glow)))
        }
        self.arrangeBakedDrops(at: now)
        self.layoutLights(lights, inputs: inputs)
        var clubLights: [Float] = []
        for light in lights where light.alpha > 0.01 && light.radius > 0.5 {
            clubLights.append(contentsOf: [Float(light.position.x), Float(light.position.y), Float(light.radius * light.alpha), light.color.0, light.color.1, light.color.2, Float(light.glow)])
        }
        self.clubLights = clubLights
        CATransaction.commit()
    }

    private func bakeInputs(_ inputs: Inputs) -> ProfileGiftBakeInputs {
        return ProfileGiftBakeInputs(placement: ProfileGiftPlacementInputs(center: inputs.center, suckCenter: inputs.suckCenter, stretch: inputs.stretch, expand: inputs.expand, expandIsRising: self.expandIsRising, gates: self.gates, shownFade: self.shownFade, reduceMotion: UIAccessibility.isReduceMotionEnabled), avatarRadius: inputs.avatarRadius, bounds: inputs.bounds)
    }

    /// A page motion's vertex: the gates from that vertex's page (the suck-in follows the suction along the motion, the
    /// scatter the photo), the fade as it is now.
    private func bakeInputs(_ inputs: Inputs, expandIsRising: Bool) -> ProfileGiftBakeInputs {
        let gates = profileGiftOrbitsGates(isEditing: inputs.isHidden, isSearching: false, isSelecting: false, expand: inputs.expand, expandIsRising: expandIsRising, suction: inputs.suction, scroll: inputs.scroll)
        return ProfileGiftBakeInputs(placement: ProfileGiftPlacementInputs(center: inputs.center, suckCenter: inputs.suckCenter, stretch: inputs.stretch, expand: inputs.expand, expandIsRising: expandIsRising, gates: gates, shownFade: self.shownFade, reduceMotion: UIAccessibility.isReduceMotionEnabled), avatarRadius: inputs.avatarRadius, bounds: inputs.bounds)
    }

    /// Records the bake's drops on its keyframes (position, scale over the drop's surface, opacity) and installs them in place
    /// of the bake's earlier recording; the containers arranged for now and at each change ahead.
    private func installDropBake(_ dropBake: DropBake) {
        let bake = dropBake.bake
        guard !bake.vertices.isEmpty else {
            return
        }
        let keyframes = bake.keyframeIndices(spacing: ProfileGiftOrbitBake.keyframeSpacing)
        dropBake.keyframes = keyframes
        // Each drop's first appearance, for the keyframes before it.
        var ids: [String] = []
        var first: [String: ProfileGiftBakeDrop] = [:]
        for vertex in bake.vertices {
            for drop in vertex.drops where first[drop.moment.id] == nil {
                first[drop.moment.id] = drop
                ids.append(drop.moment.id)
                if let view = self.drops[drop.moment.id] {
                    ProfileGiftOrbitsView.keepSurface(of: view, ringIndex: drop.moment.ringIndex)
                }
            }
        }
        // On media time, as `DropBake.begin`: each drop's layer gets it in its own time.
        let timeline = MotionTimeline(beginTime: dropBake.begin, vertices: keyframes.map { MotionTimeline.Vertex(t: bake.vertices[$0].t, channels: []) })
        let recording = MotionRecording(timeline: timeline, clock: nil)
        var last: [String: (position: CGPoint, scale: CGFloat, alpha: CGFloat)] = [:]
        for id in ids {
            if let drop = first[id], let view = self.drops[id] {
                last[id] = (drop.placement.position, drop.placement.radius / view.surface.radius, 0.0)
            }
        }
        for (index, vertexIndex) in keyframes.enumerated() {
            let byId = Dictionary(bake.vertices[vertexIndex].drops.map { ($0.moment.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
            for id in ids {
                guard let view = self.drops[id] else {
                    continue
                }
                if let drop = byId[id] {
                    last[id] = (drop.placement.position, drop.placement.radius / view.surface.radius, drop.placement.alpha)
                }
                guard let value = last[id] else {
                    continue
                }
                recording.record(view.layer, keyPath: "position", .point(value.position), at: index)
                recording.record(view.layer, keyPath: "transform", .transform(CATransform3DMakeScale(value.scale, value.scale, 1.0)), at: index)
                recording.record(view.layer, keyPath: "opacity", .scalar(value.alpha), at: index)
            }
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropBake.recording?.remove()
        let now = CACurrentMediaTime()
        let shown = Dictionary(bake.drops(at: now - dropBake.begin, among: keyframes).map { ($0.moment.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        for id in ids {
            guard let view = self.drops[id], let drop = shown[id] ?? first[id] else {
                continue
            }
            let wasBaked = view.isBaked
            view.isBaked = true
            // The open's drops spring in from nothing; a page motion's drop already drawn in stays hidden, with no lens,
            // until its keyframes bring it back (`tickMotion`).
            view.isHidden = !dropBake.isOpen && (drop.placement.alpha < 0.01 || drop.placement.radius < 0.5)
            if !wasBaked || dropBake.isOpen {
                // The open's surface: drawn once, the time frozen. A page motion's goes on per tick (`tickMotion`).
                self.drawBakedSurface(view, drop: drop, dt: 0.0, beat: nil)
            }
            // Every drop the keyframes move is in a container as they install, in the container it first shows in (the
            // arrangement moves it from there): a drop the bake shows only later (a gift arriving mid-open or during a
            // page motion) stayed out of the tree until the arrangement's timer put it in, and by then its keyframes
            // were gone. It showed its model, parked at the bake's end, until the hand-off, whose live orbit then sprang
            // it in a second time (the Duo, 2026-12-02). Its keyframes hold it at no opacity until it first shows.
            if view.superview == nil, let firstDrop = first[id] {
                view.prepareForMove()
                (firstDrop.placement.isFront ? self.frontContainer : self.backContainer).addSubview(view)
            }
        }
        recording.install()
        dropBake.recording = recording
        self.arrangeBakedDrops(at: now)
        CATransaction.commit()
        for change in bake.arrangementChanges() where dropBake.begin + change > now {
            DispatchQueue.main.asyncAfter(deadline: .now() + (dropBake.begin + change - now), execute: { [weak self, weak dropBake] in
                guard let self, let dropBake, self.dropBake === dropBake else {
                    return
                }
                self.arrangeBakedDrops(at: CACurrentMediaTime())
            })
        }
    }

    /// The drops' containers and depth order from the bake at `time` (CA time): behind the avatar under the header, in
    /// front over the page.
    private func arrangeBakedDrops(at time: Double) {
        guard let dropBake = self.dropBake else {
            return
        }
        var front: [ProfileGiftDropView] = []
        var back: [ProfileGiftDropView] = []
        for drop in dropBake.bake.drops(at: time - dropBake.begin, among: dropBake.keyframes) {
            guard let view = self.drops[drop.moment.id] else {
                continue
            }
            if drop.placement.isFront {
                front.append(view)
            } else {
                back.append(view)
            }
        }
        self.arrange(back, in: self.backContainer)
        self.arrange(front, in: self.frontContainer)
    }

    /// The live orbit takes the bake's state at `time` (CA time) and the bake ends: its keyframes come off and the drops leave
    /// baked mode. The caller lays the drops out in the same turn (their position, scale and opacity; the surfaces keep
    /// their size, so nothing is redrawn larger or smaller at the hand-off).
    private func takeState(of dropBake: DropBake, at time: Double) {
        let state = dropBake.bake.state(at: time - dropBake.begin)
        self.orbit.restore(state.orbit)
        self.flights = state.flights
        self.time = state.orbitTime
        self.endDropBake()
    }

    private func endDropBake() {
        guard let dropBake = self.dropBake else {
            return
        }
        self.dropBake = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dropBake.recording?.remove()
        for view in self.drops.values where view.isBaked {
            view.isBaked = false
        }
        CATransaction.commit()
    }

    /// The drop draws at its ring's surface; a gift back on another ring (rare) has its surface remade once.
    private static func keepSurface(of view: ProfileGiftDropView, ringIndex: Int) {
        let surface = profileGiftDropSurface(ringIndex: ringIndex)
        if view.surface != surface {
            view.surface = surface
        }
    }

    /// A baked drop's surface: its liquid, its stars, the music's beat when `beat` is given (`profileGiftLiveBeat`: glow,
    /// liquid and the radius's ripple inside the layer).
    private func drawBakedSurface(_ view: ProfileGiftDropView, drop: ProfileGiftBakeDrop, dt: Double, beat: (glow: Double, liquid: Double, radiusFactor: CGFloat)?) {
        let m = drop.moment
        let grow = CGFloat(min(max(m.grow, 0.0), 1.0))
        let radius = view.surface.radius * (beat?.radiusFactor ?? 1.0)
        let pull = profileGiftDropSurfacePull(m.pull, radius: drop.placement.radius, renderRadius: view.surface.radius)
        let globe = self.sparkles[m.id] ?? ProfileGiftSparkles()
        self.sparkles[m.id] = globe
        globe.step(dt: dt, center: drop.placement.position, radius: drop.placement.radius, grow: Double(grow), kick: 0.0)
        view.update(ProfileGiftDropView.Parameters(
            radius: radius,
            grow: grow,
            time: self.time,
            flow: self.flowPhase,
            wobble: 1.05 * (1.0 - 0.45 * grow) * CGFloat(beat?.liquid ?? m.liquid),
            dim: 0.08 * min(max(-m.z / 100.0, 0.0), 1.0),
            fill: 1.0 + CGFloat(min(max(m.grow, 0.0), 1.2)),
            glow: profileClubNeonGlow(glow: CGFloat(min(beat?.glow ?? m.glow, 1.4)), night: self.night),
            pull: pull,
            squash: m.squash,
            alpha: drop.placement.alpha,
            isPlaying: false,
            stars: globe.packed(radius: radius, time: self.time, grow: Double(grow), beat: m.beat)
        ))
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
            if abs(flight.spreadVelocity) > 0.5 || abs(flight.scatterVelocity) > 0.005 || flight.vanish > flight.fading + 0.001 {
                return true
            }
            if abs(flight.spread - flight.spreadTarget) > 0.5 || abs(flight.scatter - flight.scatterTarget) > 0.005 {
                return true
            }
        }
        return false
    }

    private func tick(_ dt: Double) -> Bool {
        guard self.inputs != nil else {
            return false
        }
        // A baked page motion ticks with the header (`tickMotion`); `endMotion` wakes the live orbit.
        if let dropBake = self.dropBake, !dropBake.isOpen {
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
        #if DEBUG
        let tickStart = CACurrentMediaTime()
        #endif
        self.moments = self.orbit.step(dt: dt, now: self.time, pulse: self.pulse)
        self.layoutDrops(dt: dt)
        #if DEBUG
        // The first ticks after the gifts join their orbit (the spring-in): each tick's own main-thread time, and the
        // time since the previous tick. On Simulator B the first two or three cost 10–33 ms: the drops' first Metal renders
        // (their surfaces), in the tick's CATransaction commit; then 3–5 ms.
        if profileGiftsLogEnabled, self.debugTickCount < 30 {
            self.debugTickCount += 1
            let now = CACurrentMediaTime()
            NSLog("PROFILE-GIFTS tick=%d ms=%.1f since=%.1f", self.debugTickCount, (now - tickStart) * 1000.0, (now - (self.debugLastTick ?? now)) * 1000.0)
            self.debugLastTick = now
        }
        #endif
        return self.needsFrames
    }
    #if DEBUG
    private var debugTickCount = 0
    private var debugLastTick: Double?
    /// The drops' share of the header's bakes (`TG_PROFILE_BAKE_LOG`): main-thread time in `recordMotion` and
    /// `installMotion` since the last `debugTakeMotionMilliseconds`.
    private var debugMotionMilliseconds: Double = 0.0

    func debugTakeMotionMilliseconds() -> Double {
        defer {
            self.debugMotionMilliseconds = 0.0
        }
        return self.debugMotionMilliseconds
    }
    #endif


    // MARK: - Layout

    private func layoutDrops(dt: Double) {
        guard let inputs = self.inputs, self.dropBake == nil else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let giftsById = Dictionary(self.gifts.map { ($0.id, $0) }, uniquingKeysWith: { lhs, _ in lhs })
        // The held gifts' drops are kept, ready for their spring (`prepareDrops`).
        var validIds = Set<String>(self.intro.hasLanded ? [] : self.gifts.map(\.id))
        let gates = self.gates
        var frontOrder: [ProfileGiftDropView] = []
        var backOrder: [ProfileGiftDropView] = []
        var lights: [Light] = []
        for m in self.moments {
            validIds.insert(m.id)
            // Where the drop is drawn: the pull's spread, the photo's scatter, the scroll's suck-in spiral and the melt, the
            // math the gifts' baked motion runs too (`profileGiftDropPlacement`).
            let placed = profileGiftDropPlacement(moment: m, flight: self.flights[m.id], inputs: ProfileGiftPlacementInputs(center: inputs.center, suckCenter: inputs.suckCenter, stretch: inputs.stretch, expand: inputs.expand, expandIsRising: self.expandIsRising, gates: gates, shownFade: self.shownFade, reduceMotion: UIAccessibility.isReduceMotionEnabled), dt: dt, isClockRunning: self.isTicking)
            self.flights[m.id] = placed.flight
            let position = placed.placement.position
            let alpha = placed.placement.alpha
            let radius = placed.placement.radius
            let grow = CGFloat(min(max(m.grow, 0.0), 1.0))
            let globe = self.sparkles[m.id] ?? ProfileGiftSparkles()
            self.sparkles[m.id] = globe
            globe.step(dt: dt, center: position, radius: radius, grow: Double(grow), kick: 0.0)

            // A removed gift's drop shrinks out with what it had (8a review I1): the gift is needed only to make a drop.
            let drop: ProfileGiftDropView
            if let current = self.drops[m.id] {
                drop = current
                ProfileGiftOrbitsView.keepSurface(of: drop, ringIndex: m.ringIndex)
            } else if let gift = giftsById[m.id] {
                drop = ProfileGiftDropView(context: self.context, gift: gift, surface: profileGiftDropSurface(ringIndex: m.ringIndex))
                self.drops[m.id] = drop
            } else {
                continue
            }
            // A melted or drawn-in drop keeps its last frame: no Metal passes for nothing (`GiftsLayer.swift:196-205`).
            if alpha < 0.01 || radius < 0.5 {
                drop.isHidden = true
                continue
            }
            // The drop draws at its surface's size and is shown at its own through the layer's scale (MetalEngine/CLAUDE.md):
            // its liquid (the pull on a rubber band of 0.55 radii, the edge's wobble quieter when held, the shade behind the
            // avatar, the haze thicker when held: `GiftsLayer.swift:200-230`, `Gift.swift:200-207`) in the surface's points.
            let surface = drop.surface
            drop.update(ProfileGiftDropView.Parameters(
                radius: surface.radius,
                grow: grow,
                time: self.time,
                flow: self.flowPhase,
                wobble: 1.05 * (1.0 - 0.45 * grow) * CGFloat(m.liquid),
                dim: 0.08 * min(max(-m.z / 100.0, 0.0), 1.0),
                fill: 1.0 + CGFloat(min(max(m.grow, 0.0), 1.2)),
                glow: profileClubNeonGlow(glow: CGFloat(min(m.glow, 1.4)), night: self.night),
                pull: profileGiftDropSurfacePull(m.pull, radius: radius, renderRadius: surface.radius),
                squash: m.squash,
                alpha: alpha,
                isPlaying: m.isPlaying,
                stars: globe.packed(radius: surface.radius, time: self.time, grow: Double(grow), beat: m.beat)
            ))
            let scale = radius / surface.radius
            drop.center = position
            drop.layer.transform = CATransform3DMakeScale(scale, scale, 1.0)
            drop.isHidden = false
            var red: CGFloat = 1.0
            var green: CGFloat = 1.0
            var blue: CGFloat = 1.0
            _ = drop.gift.color.getRed(&red, green: &green, blue: &blue, alpha: nil)
            lights.append(Light(position: position, radius: radius, color: (Float(red), Float(green), Float(blue)), isFront: m.z > 0.0, alpha: alpha, glow: CGFloat(m.glow)))
            // Behind the avatar: under the header; in front: over the page (F §2.8).
            if placed.placement.isFront {
                frontOrder.append(drop)
            } else {
                backOrder.append(drop)
            }
        }
        // The moments come sorted by depth: each container keeps that order, touched only when it changed (a layer put
        // back into the tree restarts the sticker's animation, 8a review I5).
        self.arrange(backOrder, in: self.backContainer)
        self.arrange(frontOrder, in: self.frontContainer)
        // No rim or glints until the live orbit takes over (they would light up before the drops grow in).
        self.layoutLights(self.intro.phase == .live ? lights : [], inputs: inputs)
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

        // The glints: a drop within 130 pt of a button lights its edge on its side. Made once there are lights (most
        // profiles show no gifts).
        while !lights.isEmpty && self.glintLayers.count < inputs.glassSpots.count {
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
        if let dropBake = self.dropBake, !dropBake.isOpen {
            // The keyframes' removal and the live layout commit together (the gifts' review I2): in a touch's turn no
            // transaction is open, so `endMotion`'s own would commit alone and show the drops' models, parked at the
            // bake's end, for a frame or two before the live layout.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.endMotion(isLeftToFinish: false)
            self.layoutDrops(dt: 0.0)
            CATransaction.commit()
        }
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
        var baked: [String: ProfileGiftDropPlacement] = [:]
        if let dropBake = self.dropBake {
            for drop in dropBake.bake.drops(at: CACurrentMediaTime() - dropBake.begin, among: dropBake.keyframes) {
                baked[drop.moment.id] = drop.placement
            }
        }
        for gift in self.gifts {
            guard let drop = self.drops[gift.id], !drop.isHidden, let superview = drop.superview else {
                continue
            }
            let placement = baked[gift.id]
            // A drop a bake does not show yet sits in its container at no opacity (`installDropBake`), its model parked
            // at the bake's end.
            if self.dropBake != nil && placement == nil {
                continue
            }
            if (placement?.alpha ?? drop.alpha) <= 0.01 {
                continue
            }
            let element = self.elements[gift.id] ?? GiftElement(accessibilityContainer: self.frontContainer)
            self.elements[gift.id] = element
            element.accessibilityLabel = "\(gift.title) #\(formatCollectibleNumber(gift.number, dateTimeFormat: dateTimeFormat))"
            element.accessibilityTraits = .button
            let radius = placement?.radius ?? drop.dropRadius
            let center = placement?.position ?? drop.center
            let frame = superview.convert(CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2.0, height: radius * 2.0), to: self.frontContainer)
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
