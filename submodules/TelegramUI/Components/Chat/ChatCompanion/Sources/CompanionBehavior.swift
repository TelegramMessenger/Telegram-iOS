import Foundation

/// What the behavior drives. `CompanionRenderer` is one; tests use a recorder.
public protocol CompanionPuppet: AnyObject {
    /// Plays a clip once and returns to the loop. Returns the clip's duration, 0 when it could not play.
    @discardableResult func companionPlayOnce(_ clip: String) -> Double
    func companionPlayEffect(_ item: String, clip: String)
    var companionIsPlayingOnce: Bool { get }
    func companionSetExpression(_ morph: String, node: String, weight: Float, speed: Float)
    func companionPulseExpression(_ morph: String, node: String, peak: Float, duration: Float)
    func companionSetLook(yaw: Float, pitch: Float, weight: Float)
    func companionSetIdleMotion(_ amount: Float)
}

public enum CompanionPart: Equatable {
    case head
    case body
}

public enum CompanionEvent: Equatable {
    /// The chat opened with the companion on screen.
    case appeared
    case incomingMessage(isSticker: Bool)
    case outgoingMessage(isSticker: Bool)
    case peerTyping(Bool)
    case userTyping(Bool)
    /// A reaction set on a message in this chat, by either side.
    case reaction(String)
    case tap(CompanionPart)
    case petting(Bool)
    /// The user picked a new look for the companion (the view spins it into the look).
    case lookChanged
    /// The chat's history hit its newest or oldest edge with momentum (the view springs the duck in place).
    case bumped
}

/// The feeling a reaction emoji maps to.
public enum CompanionFeeling: Equatable {
    case love
    case laugh
    case cheer
    case sad
    case surprise
    case angry
    case other

    public init(emoji: String) {
        let value = emoji.unicodeScalars.filter { $0.value != 0xFE0F }.map(String.init).joined()
        func contains(_ list: String) -> Bool {
            return list.split(separator: " ").contains { $0.unicodeScalars.filter { $0.value != 0xFE0F }.map(String.init).joined() == value }
        }
        if contains("❤ ❤️ 😍 🥰 😘 💋 💕 💖 💘 💗 💞 ♥ 🫶 😻 💌") {
            self = .love
        } else if contains("😂 🤣 😆 😁 😹 😄 😃 😅") {
            self = .laugh
        } else if contains("👍 🔥 🎉 👏 💯 🙌 ⚡ 🏆 🤩 👌 😎 🥳 🤝 ✌ 🤗 🍾") {
            self = .cheer
        } else if contains("😢 😭 💔 😞 😔 🥺 😿") {
            self = .sad
        } else if contains("😮 😱 🤯 😳 😲 🙀 😨 🤔") {
            self = .surprise
        } else if contains("😡 🤬 👎 💩 🤮 😤 🖕") {
            self = .angry
        } else {
            self = .other
        }
    }
}

/// The companion's behavior: idle life (blinks, glances, sleep), reactions to chat events and to touch.
///
/// Time only moves through `tick(_:)`, so the behavior is deterministic for a given random source.
public final class CompanionBehavior {
    public enum Mood: Equatable {
        case awake
        case asleep
    }

    /// Model nodes and morphs of the Utyan rig.
    enum Rig {
        static let eyes = ["mesh/eye.L", "mesh/eye.R"]
        static let beak = ["mesh/beak", "mesh/beak.mouth"]
        static let wave = "utyan_hey"
        static let kiss = "utyan_kiss"
        static let hearts = ("utyan_hearts", "utyan_hearts_kiss")
    }

    struct Look: Equatable {
        var yaw: Float
        var pitch: Float
        var weight: Float = 1.0
    }

    private struct Timer {
        let id: Int
        var remaining: Double
        let action: () -> Void
    }

    public static let sleepDelay: Double = 30.0
    /// How long smooth motion lasts after the last thing that needed it, so a head easing back stays smooth.
    public static let smoothMotionTail: Double = 0.6
    /// How long the angry reaction (three taps) plays; nothing else starts until it ends.
    public static let angryDuration: Double = 1.4
    /// A yawn comes before sleep: the beak opens wide with the eyes nearly shut and the head lifted, then closes.
    public static let yawnDuration: Double = 2.4
    static let reactionSpacing: Double = 1.0

    private let puppet: CompanionPuppet
    private let random: () -> Double
    /// Off while the duck is shown on the look screen; a sleeping duck wakes when it is turned off.
    public var allowsSleep: Bool {
        didSet {
            if !self.allowsSleep && self.mood == .asleep {
                self.wake()
            }
        }
    }
    private let reactsToTouch: Bool
    private var timers: [Timer] = []
    private var nextTimerId = 0

    public private(set) var mood: Mood = .awake
    private var idleTime: Double = 0
    private var nextBlink: Double = 0
    private var nextGlance: Double = 0
    private var sinceReaction: Double = .infinity

    private var face: [String: Float] = [:]
    private var faceToken = 0
    private var isYawning = false
    private var angryRemaining: Double = 0
    /// The angry reaction is playing: nothing else starts (the view does not tuck the duck away either).
    public var isAngry: Bool {
        return self.angryRemaining > 0
    }
    private var sinceActivity: Double = .infinity

    private var transientLook: (look: Look, remaining: Double)?
    private var touchLook: Look?
    private var glance: (look: Look, remaining: Double)?
    private var peerTyping = false
    private var userTyping = false
    /// Where the caret is and where the header shows the peer typing, as looks; the defaults when unknown.
    private var userTypingLook: Look?
    private var peerTypingLook: Look?
    private var petting = false
    private var appliedLook: Look?
    private var recentTaps: [Double] = []
    private var clock: Double = 0

    /// `allowsSleep` and `reactsToTouch` are off for a showcase (the look screen), where the duck only lives.
    public init(puppet: CompanionPuppet, random: @escaping () -> Double = { Double.random(in: 0 ..< 1) }, allowsSleep: Bool = true, reactsToTouch: Bool = true) {
        self.puppet = puppet
        self.random = random
        self.allowsSleep = allowsSleep
        self.reactsToTouch = reactsToTouch
        self.nextBlink = self.uniform(2.5, 5.0)
        self.nextGlance = self.uniform(6.0, 12.0)
        self.puppet.companionSetIdleMotion(1.0)
    }

    // MARK: Input

    /// Whether the duck moves fast enough now to be drawn at a higher frame rate: a clip, a reaction, a yawn, a finger
    /// on it, and a moment after. Breathing, blinks, glances and following the caret look fine at the rest rate.
    public var wantsSmoothMotion: Bool {
        return self.puppet.companionIsPlayingOnce || self.isYawning || self.touchLook != nil || self.petting
            || self.sinceActivity < CompanionBehavior.smoothMotionTail
    }

    private func noteActivity() {
        self.sinceActivity = 0
    }

    public func handle(_ event: CompanionEvent) {
        switch event {
        case .peerTyping, .userTyping:
            break
        default:
            self.noteActivity()
        }
        if self.angryRemaining > 0 {
            // Only what the duck must keep knowing gets through; nothing it would react to.
            switch event {
            case let .peerTyping(value):
                self.peerTyping = value
            case let .userTyping(value):
                self.userTyping = value
            case .petting(false):
                self.petting = false
            default:
                break
            }
            return
        }
        if !self.reactsToTouch {
            switch event {
            case .tap, .petting:
                return
            default:
                break
            }
        }
        self.idleTime = 0
        if self.isYawning {
            // Anything interrupts the yawn; it stays awake and reacts as usual.
            self.isYawning = false
            self.faceToken += 1
            self.transientLook = nil
            self.setFace([:], beak: [:], speed: 5)
        }
        if self.mood == .asleep {
            self.wake()
            // Waking is the reaction; only what the user does directly still gets its own.
            switch event {
            case .tap, .petting(true):
                break
            case let .peerTyping(value):
                self.peerTyping = value
                return
            case let .userTyping(value):
                self.userTyping = value
                return
            default:
                return
            }
        }
        switch event {
        case .appeared:
            self.after(0.5) { [weak self] in self?.playClip(Rig.wave) }
        case let .incomingMessage(isSticker):
            self.lookBriefly(Look(yaw: -0.35, pitch: 0.3), for: 1.6)
            if isSticker {
                self.react(.surprise, force: false)
            } else {
                self.pulseEyes("open", peak: 0.7, duration: 0.5)
            }
        case let .outgoingMessage(isSticker):
            self.lookBriefly(Look(yaw: -0.15, pitch: 0.4), for: 0.9)
            if isSticker {
                self.react(.laugh, force: false)
            } else {
                self.pulseEyes("closed_h", peak: 0.8, duration: 0.45)
            }
        case let .peerTyping(value):
            self.peerTyping = value
        case let .userTyping(value):
            self.userTyping = value
        case let .reaction(emoji):
            self.react(CompanionFeeling(emoji: emoji), force: false)
        case let .tap(part):
            self.tap(part)
        case let .petting(value):
            self.setPetting(value)
        case .lookChanged:
            // The look screen spins the duck into its new look; nothing else is played.
            break
        case .bumped:
            // The view springs the duck; a sleeping one wakes (above).
            break
        }
        self.updateLook()
    }

    /// Where a finger is, as a look direction; nil when it lifts.
    public func setTouchLook(yaw: Float, pitch: Float) {
        self.noteActivity()
        self.touchLook = Look(yaw: yaw, pitch: pitch)
        self.idleTime = 0
        self.updateLook()
    }

    public func clearTouchLook() {
        self.touchLook = nil
        self.updateLook()
    }

    /// The look toward the composer's caret, followed while the user types; nil when it is not known.
    public func setUserTypingLook(yaw: Float, pitch: Float) {
        self.userTypingLook = Look(yaw: yaw, pitch: pitch, weight: 1.0)
        self.updateLook()
    }

    public func clearUserTypingLook() {
        self.userTypingLook = nil
        self.updateLook()
    }

    /// The look toward the header's typing status, while the peer types and the user does not.
    public func setPeerTypingLook(yaw: Float, pitch: Float) {
        self.peerTypingLook = Look(yaw: yaw, pitch: pitch, weight: 1.0)
        self.updateLook()
    }

    public func clearPeerTypingLook() {
        self.peerTypingLook = nil
        self.updateLook()
    }

    public func tick(_ dt: Double) {
        guard dt > 0 else { return }
        self.clock += dt
        self.idleTime += dt
        self.angryRemaining = max(0, self.angryRemaining - dt)
        if self.puppet.companionIsPlayingOnce || self.isYawning || self.touchLook != nil || self.petting {
            self.sinceActivity = 0
        } else {
            self.sinceActivity += dt
        }
        self.sinceReaction += dt

        var index = 0
        var due: [() -> Void] = []
        while index < self.timers.count {
            self.timers[index].remaining -= dt
            if self.timers[index].remaining <= 0 {
                due.append(self.timers[index].action)
                self.timers.remove(at: index)
            } else {
                index += 1
            }
        }
        due.forEach { $0() }

        if let transient = self.transientLook {
            self.transientLook = transient.remaining - dt > 0 ? (transient.look, transient.remaining - dt) : nil
        }
        if let glance = self.glance {
            self.glance = glance.remaining - dt > 0 ? (glance.look, glance.remaining - dt) : nil
        }

        if self.mood == .awake && !self.isYawning {
            self.nextBlink -= dt
            if self.nextBlink <= 0 {
                self.blink()
                if self.random() < 0.15 {
                    self.after(0.28) { [weak self] in self?.blink() }
                }
                self.nextBlink = self.uniform(2.5, 6.0)
            }
            self.nextGlance -= dt
            if self.nextGlance <= 0 {
                self.nextGlance = self.uniform(7.0, 15.0)
                if !self.isAttending {
                    let yaw = Float(self.uniform(-0.4, 0.4))
                    let pitch = Float(self.uniform(-0.1, 0.25))
                    self.glance = (Look(yaw: yaw, pitch: pitch, weight: 0.8), self.uniform(1.2, 2.2))
                }
            }
            if self.allowsSleep && self.idleTime >= CompanionBehavior.sleepDelay && !self.isAttending && !self.puppet.companionIsPlayingOnce {
                self.yawn()
            }
        }
        self.updateLook()
    }

    // MARK: Reactions

    private var isAttending: Bool {
        return self.peerTyping || self.userTyping || self.touchLook != nil || self.petting
    }

    func react(_ feeling: CompanionFeeling, force: Bool) {
        if !force && self.sinceReaction < CompanionBehavior.reactionSpacing {
            return
        }
        self.sinceReaction = 0
        switch feeling {
        case .love:
            if self.playClip(Rig.kiss) {
                self.puppet.companionPlayEffect(Rig.hearts.0, clip: Rig.hearts.1)
            } else {
                self.showFace(["closed_h": 1.0], beak: ["u": 1.0], for: 1.4)
            }
        case .cheer:
            if !self.playClip(Rig.wave) {
                self.showFace(["closed_h": 1.0], beak: ["loool": 0.6], for: 1.2)
            }
        case .laugh:
            self.showFace(["closed_h": 1.0], beak: ["loool": 1.0], for: 1.5)
            for k in 0 ..< 5 {
                self.after(Double(k) * 0.2) { [weak self] in
                    self?.lookBriefly(Look(yaw: 0.0, pitch: k % 2 == 0 ? 0.18 : -0.04), for: 0.2)
                }
            }
        case .sad:
            self.showFace(["closed_t": 0.55], beak: ["oops": 0.6], for: 2.2)
            self.lookBriefly(Look(yaw: 0.1, pitch: -0.35), for: 2.2)
        case .surprise:
            self.showFace(["shoke": 1.0], beak: ["shoke": 1.0], for: 1.2)
            self.lookBriefly(Look(yaw: 0.0, pitch: 0.12), for: 1.2)
        case .angry:
            self.angryRemaining = CompanionBehavior.angryDuration
            self.showFace(["closed_t": 0.4], beak: ["oops": 1.0], for: CompanionBehavior.angryDuration)
            for k in 0 ..< 4 {
                self.after(Double(k) * 0.22) { [weak self] in
                    self?.lookBriefly(Look(yaw: k % 2 == 0 ? 0.3 : -0.3, pitch: -0.05), for: 0.22)
                }
            }
        case .other:
            self.showFace(["closed_h": 0.9], beak: [:], for: 0.9)
        }
    }

    private func tap(_ part: CompanionPart) {
        self.recentTaps = self.recentTaps.filter { self.clock - $0 < 2.5 } + [self.clock]
        if self.recentTaps.count >= 3 {
            self.recentTaps.removeAll()
            self.react(.angry, force: true)
            return
        }
        switch part {
        case .head:
            self.blink()
            self.showFace(["open": 0.8], beak: ["oops": 0.7], for: 0.6)
            self.sinceReaction = 0
        case .body:
            self.react(.laugh, force: true)
        }
    }

    private func setPetting(_ value: Bool) {
        guard value != self.petting else { return }
        self.petting = value
        if value {
            self.faceToken += 1
            self.setFace(["closed_h": 1.0], beak: ["closed": 1.0], speed: 6)
            self.puppet.companionSetIdleMotion(1.0)
        } else {
            self.setFace([:], beak: [:], speed: 4)
            self.after(0.3) { [weak self] in self?.blink() }
        }
    }

    private func yawn() {
        self.isYawning = true
        self.glance = nil
        self.faceToken += 1
        let token = self.faceToken
        self.lookBriefly(Look(yaw: 0.0, pitch: 0.25, weight: 0.8), for: 1.9)
        self.setFace(["closed_t": 0.85], beak: ["shoke": 1.0], speed: 2.5)
        self.after(1.6) { [weak self] in
            guard let self, self.faceToken == token else { return }
            self.setFace(["closed_t": 0.7], beak: [:], speed: 3)
        }
        self.after(CompanionBehavior.yawnDuration) { [weak self] in
            guard let self, self.faceToken == token else { return }
            self.isYawning = false
            self.sleep()
        }
    }

    private func sleep() {
        self.mood = .asleep
        self.glance = nil
        self.faceToken += 1
        self.setFace(["closed_t": 1.0], beak: ["closed": 1.0], speed: 1.2)
        self.puppet.companionSetIdleMotion(0.45)
    }

    private func wake() {
        self.mood = .awake
        self.faceToken += 1
        self.setFace([:], beak: [:], speed: 5)
        self.puppet.companionSetIdleMotion(1.0)
        self.after(0.25) { [weak self] in self?.blink() }
        self.after(0.55) { [weak self] in self?.blink() }
        self.nextBlink = self.uniform(2.5, 5.0)
        self.idleTime = 0
    }

    // MARK: Primitives

    @discardableResult private func playClip(_ clip: String) -> Bool {
        if self.puppet.companionIsPlayingOnce {
            return false
        }
        return self.puppet.companionPlayOnce(clip) > 0
    }

    private func blink() {
        for eye in Rig.eyes {
            self.puppet.companionPulseExpression("closed_t", node: eye, peak: 1.0, duration: 0.16)
        }
    }

    private func pulseEyes(_ morph: String, peak: Float, duration: Float) {
        for eye in Rig.eyes {
            self.puppet.companionPulseExpression(morph, node: eye, peak: peak, duration: duration)
        }
    }

    /// Holds a face for `duration`, then releases it unless something newer took the face.
    private func showFace(_ eyes: [String: Float], beak: [String: Float], for duration: Double) {
        self.faceToken += 1
        let token = self.faceToken
        self.setFace(eyes, beak: beak, speed: 10)
        self.after(duration) { [weak self] in
            guard let self, self.faceToken == token else { return }
            self.setFace(self.mood == .asleep ? ["closed_t": 1.0] : [:], beak: [:], speed: 6)
        }
    }

    private func setFace(_ eyes: [String: Float], beak: [String: Float], speed: Float) {
        var next: [String: Float] = [:]
        for (morph, weight) in eyes {
            for node in Rig.eyes { next["\(node)|\(morph)"] = weight }
        }
        for (morph, weight) in beak {
            for node in Rig.beak { next["\(node)|\(morph)"] = weight }
        }
        for key in Set(self.face.keys).union(next.keys) {
            let weight = next[key] ?? 0
            if self.face[key] == weight { continue }
            let parts = key.split(separator: "|").map(String.init)
            self.puppet.companionSetExpression(parts[1], node: parts[0], weight: weight, speed: speed)
        }
        self.face = next.filter { $0.value > 0 }
    }

    private func lookBriefly(_ look: Look, for duration: Double) {
        self.transientLook = (look, duration)
        self.updateLook()
    }

    /// The look in effect, by priority: a brief look, the finger, petting, typing, a glance, sleep, none.
    var currentLook: Look? {
        if let transient = self.transientLook { return transient.look }
        if let touch = self.touchLook { return touch }
        if self.petting { return Look(yaw: 0.0, pitch: 0.12, weight: 0.8) }
        if self.userTyping { return self.userTypingLook ?? Look(yaw: -0.25, pitch: -0.35, weight: 0.8) }
        if self.peerTyping { return self.peerTypingLook ?? Look(yaw: -0.2, pitch: 0.55, weight: 1.0) }
        if self.mood == .asleep { return Look(yaw: 0.0, pitch: -0.3, weight: 0.6) }
        if let glance = self.glance { return glance.look }
        return nil
    }

    private func updateLook() {
        let look = self.currentLook ?? Look(yaw: 0.0, pitch: 0.0, weight: 0.0)
        if look != self.appliedLook {
            self.appliedLook = look
            self.puppet.companionSetLook(yaw: look.yaw, pitch: look.pitch, weight: look.weight)
        }
    }

    private func after(_ delay: Double, _ action: @escaping () -> Void) {
        self.nextTimerId += 1
        self.timers.append(Timer(id: self.nextTimerId, remaining: delay, action: action))
    }

    private func uniform(_ low: Double, _ high: Double) -> Double {
        return low + (high - low) * self.random()
    }
}
