import Foundation
import UIKit
import MetalEngine
import Display
import CompanionRenderer

extension CompanionRenderer: CompanionPuppet {
    public func companionPlayOnce(_ clip: String) -> Double {
        return Double(self.playOnce(clip))
    }

    public func companionPlayEffect(_ item: String, clip: String) {
        try? self.playEffect(item, clip: clip)
    }

    public var companionIsPlayingOnce: Bool {
        return self.isPlayingOnce
    }

    public func companionSetExpression(_ morph: String, node: String, weight: Float, speed: Float) {
        self.setExpression(morph, node: node, weight: weight, speed: speed)
    }

    public func companionPulseExpression(_ morph: String, node: String, peak: Float, duration: Float) {
        self.pulseExpression(morph, node: node, peak: peak, duration: duration)
    }

    public func companionSetLook(yaw: Float, pitch: Float, weight: Float) {
        self.setLookYaw(yaw, pitch: pitch, weight: weight)
    }

    public func companionSetIdleMotion(_ amount: Float) {
        self.setIdleMotion(amount)
    }
}

private final class CompanionDisplayLinkTarget: NSObject {
    weak var view: ChatCompanionView?

    @objc func tick(_ link: CADisplayLink) {
        self.view?.tick(link)
    }
}

/// The chat companion: Utyan, alive in a corner of the chat.
///
/// The parent sets the frame (the touch area). The character renders into a larger layer around it, so a
/// reaction's effects (the kiss's hearts) are not cut at the frame. Swiping it off its edge tucks it away
/// with a part still showing; a tap brings it back.
public final class ChatCompanionView: UIView {
    /// How much wider the render layer is than the frame: room for the kiss's hearts, which float out to the left.
    private static let overflow: CGFloat = 2.0
    /// The character's size against the frame, as the render camera's zoom factor times `overflow`: the camera frames
    /// the character, effects excluded, smaller than the layer, so the wings stay inside the frame.
    private static let characterScale: CGFloat = 2.0
    /// The share of the width that stays on screen while tucked away.
    private static let tuckedVisibleFraction: CGFloat = 0.3

    public enum Edge {
        case left
        case right
    }

    /// `chat`: the companion in a chat. `showcase`: on the look screen: touches work as in a chat, but it does not
    /// sleep, tuck away or open the look screen.
    public enum Mode {
        case chat
        case showcase
    }

    public let mode: Mode
    /// The drawn figure's width against the regular duck's (1 for it): a wider figure needs room beside the frame.
    public private(set) var characterWidthScale: CGFloat = 1.0
    /// Called when `characterWidthScale` changes, so the parent can move the frame (animated, or at once).
    public var characterWidthScaleUpdated: ((Bool) -> Void)?
    private static var regularCharacterWidth: CGFloat?
    /// The look asked for; the one on screen changes once it is loaded.
    public private(set) var look: CompanionLook?
    private var lookGeneration = 0
    /// A first load before the stored look is known keeps the character hidden until it is (no default-duck flash).
    private var isWaitingForLook = false

    private let characterView = UIView()
    private let character = CompanionLayer()
    private var renderer: CompanionRenderer?
    private var behavior: CompanionBehavior?
    private var displayLink: CADisplayLink?
    private var previousTimestamp: CFTimeInterval = 0
    private var isVisible = false
    private var hasAppeared = false
    private var isLoading = false

    public var edge: Edge = .right
    public private(set) var isTucked = false
    /// Set while the view flies between the chat and the look screen: its parent leaves its frame alone then.
    public var isFlying = false
    /// A long press on the character, held still (the look screen opens from it).
    public var longPressed: (() -> Void)?

    private var pettingDistance: CGFloat = 0
    private var pettingDirection: CGFloat = 0
    private var pettingReversals = 0
    /// A stroke ticks a faint haptic every `strokeTickDistance` of travel, at most every `strokeTickInterval`.
    private static let strokeTickDistance: CGFloat = 5.0
    private static let strokeTickInterval: Double = 0.02
    private var strokeTickTravel: CGFloat = 0
    private var lastStrokeTick: Double = 0
    private var isPetting = false
    private var userTypingTarget: CGPoint?
    /// Where the composer's caret is now, in this view's coordinates; nil while the composer is not focused. Read on
    /// every frame, as an editor lays out a typed character after the change that reports it.
    public var userTypingTargetProvider: (() -> CGPoint?)?
    private var peerTypingTarget: CGPoint?

    public convenience override init(frame: CGRect) {
        self.init(frame: frame, mode: .chat, look: nil)
    }

    public init(frame: CGRect, mode: Mode, look: CompanionLook?) {
        self.mode = mode
        self.look = look
        super.init(frame: frame)

        self.characterView.isUserInteractionEnabled = false
        self.characterView.alpha = 0
        self.characterView.layer.addSublayer(self.character)
        self.addSubview(self.characterView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        self.addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        self.addGestureRecognizer(pan)
        // A long press held still opens the look screen. A tap waits for it to fail (a lift before it fires); moving
        // the finger fails it, so a stroke or a tuck swipe is unchanged.
        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(self.longPressGesture(_:)))
        longPress.minimumPressDuration = ChatCompanionView.holdStartDelay
        longPress.allowableMovement = ChatCompanionView.holdAllowableMovement
        longPress.delegate = self
        self.addGestureRecognizer(longPress)
        self.holdRecognizer = longPress
        tap.require(toFail: longPress)

        NotificationCenter.default.addObserver(self, selector: #selector(self.applicationStateChanged), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(self.applicationStateChanged), name: UIApplication.didBecomeActiveNotification, object: nil)

        if mode == .chat {
            self.load()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
        NotificationCenter.default.removeObserver(self)
        if let renderer = self.renderer, ChatCompanionView.spareRenderer == nil {
            // Kept for the next chat, which then shows its character from the first frame of its opening. The
            // greeting is read again off the main thread first, in case a reaction's clips pushed it out.
            self.character.renderer = nil
            renderer.clearExpressions()
            renderer.setLookYaw(0, pitch: 0, weight: 0)
            ChatCompanionView.loadQueue.async {
                renderer.preloadClip(CompanionBehavior.Rig.wave)
                DispatchQueue.main.async {
                    if ChatCompanionView.spareRenderer == nil {
                        ChatCompanionView.spareRenderer = renderer
                    }
                }
            }
        }
    }

    // MARK: Lifecycle

    /// Starts rendering while the chat is on screen; stops and frees the surface otherwise.
    public func setIsVisible(_ isVisible: Bool) {
        guard isVisible != self.isVisible else { return }
        self.isVisible = isVisible
        self.updateRendering()
    }

    private func updateRendering() {
        if self.isVisible, let renderer = self.renderer {
            self.character.renderer = renderer
            self.character.active = true
            if self.displayLink == nil {
                let target = CompanionDisplayLinkTarget()
                target.view = self
                let link = CADisplayLink(target: target, selector: #selector(CompanionDisplayLinkTarget.tick(_:)))
                // 60 fps; a finger moving over the character gets 120, so the head follows it without lag.
                link.preferredFrameRateRange = ChatCompanionView.restFrameRate
                self.isSmooth = false
                link.add(to: .main, forMode: .common)
                self.displayLink = link
            }
            self.applicationStateChanged()
            self.character.setNeedsUpdate()
            if !self.hasAppeared {
                self.hasAppeared = true
                self.behavior?.handle(.appeared)
            }
        } else {
            self.character.active = false
            self.displayLink?.invalidate()
            self.displayLink = nil
            self.character.releaseSurface()
        }
    }

    private static let loadQueue = DispatchQueue(label: "org.telegram.companion.load", qos: .userInitiated)
    /// A loaded renderer left by a closed chat; main thread only.
    private static var spareRenderer: CompanionRenderer?

    private func updateCharacterWidthScale(using renderer: CompanionRenderer? = nil, animated: Bool = true) {
        guard let renderer = renderer ?? self.renderer, let regular = ChatCompanionView.regularCharacterWidth, regular > 0 else { return }
        let scale = renderer.characterSize.width / regular
        if abs(scale - self.characterWidthScale) > 0.001 {
            self.characterWidthScale = scale
            self.characterWidthScaleUpdated?(animated)
        }
    }

    /// Lays this view out, at once, for the figure `view` is drawing now: a character flying back from the look
    /// screen in a wider or narrower figure lands where this view will stand, not where it stood.
    public func adoptWidth(of view: ChatCompanionView) {
        self.updateCharacterWidthScale(using: view.renderer, animated: false)
    }

    private func attach(_ renderer: CompanionRenderer) {
        self.renderer = renderer
        let isShowcase = self.mode == .showcase
        self.behavior = CompanionBehavior(puppet: renderer, allowsSleep: !isShowcase)
        self.applyTypingTargets()
        self.updateRendering()
    }

    /// Loads the character off the main thread (shaders, the model, the greeting), so it never holds up the
    /// chat it opens with; the character fades in once it is ready.
    private func load() {
        guard self.renderer == nil, !self.isLoading else { return }
        if let renderer = ChatCompanionView.spareRenderer {
            ChatCompanionView.spareRenderer = nil
            self.attach(renderer)
            // A spare wears the look of the chat that left it: shown at once only in this chat's look; otherwise
            // hidden until this one's is worn (or known, if the chat's look is not known yet), then faded in.
            if let look = self.look, renderer.figure == look.figure, renderer.hair == look.hair {
                self.characterView.alpha = 1
            } else {
                self.characterView.alpha = 0
                self.isWaitingForLook = true
                if self.look == nil {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        // Still not known: shown as it is. A look known by now reveals once it is worn.
                        guard let self, self.look == nil else { return }
                        self.revealIfWaiting()
                    }
                }
            }
            self.updateCharacterWidthScale()
            self.loadLookIfNeeded()
            return
        }
        guard let directory = ChatCompanionView.resourceDirectory else {
            return
        }
        self.isLoading = true
        let device = MetalEngine.shared.device
        let look = self.look
        ChatCompanionView.loadQueue.async { [weak self] in
            var loaded: CompanionRenderer?
            if let renderer = try? CompanionRenderer(device: device, resourceDirectory: directory), (try? renderer.loadDefault()) != nil {
                let regularWidth = renderer.characterSize.width
                DispatchQueue.main.async {
                    if ChatCompanionView.regularCharacterWidth == nil {
                        ChatCompanionView.regularCharacterWidth = regularWidth
                    }
                }
                // Not shared with the main thread yet, so the stored look is put on here.
                if let look, renderer.figure != look.figure || renderer.hair != look.hair,
                   let prepared = try? CompanionRenderer.prepareLook(figure: look.figure, hair: look.hair, resourceDirectory: directory) {
                    try? renderer.applyLook(prepared)
                }
                renderer.zoom(by: Float(ChatCompanionView.characterScale / ChatCompanionView.overflow))
                renderer.preloadClip(CompanionBehavior.Rig.wave)
                CompanionLayer.prepare(device: device)
                loaded = renderer
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.isLoading = false
                guard let renderer = loaded else { return }
                self.attach(renderer)
                self.updateCharacterWidthScale()
                if self.look == nil {
                    self.isWaitingForLook = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                        // Still not known: shown as it is. A look known by now reveals once it is worn.
                        guard let self, self.look == nil else { return }
                        self.revealIfWaiting()
                    }
                } else {
                    self.reveal()
                }
                self.loadLookIfNeeded()
            }
        }
    }

    /// Shown at once while the chat is not on screen yet; faded in when it is.
    private func reveal() {
        self.isWaitingForLook = false
        guard self.characterView.alpha < 1 else { return }
        if self.window != nil && self.isVisible {
            UIView.animate(withDuration: 0.2, animations: {
                self.characterView.alpha = 1
            })
        } else {
            self.characterView.alpha = 1
        }
    }

    private func revealIfWaiting() {
        if self.isWaitingForLook {
            self.reveal()
        }
    }

    static var resourceDirectory: String? {
        let bundle = Bundle(for: CompanionRenderer.self)
        guard let path = bundle.path(forResource: "CompanionResources", ofType: "bundle") else {
            return nil
        }
        return Bundle(path: path)?.resourcePath
    }

    /// Wears `look` once it is loaded off the main thread; until then the current one stays. Only the latest
    /// request applies, however the loads finish.
    /// Animated, the duck changes into the look as in a cartoon: a new figure spins in (twice, fast, motion-blurred
    /// and squashed at full speed, the look worn from the middle of the spin); a new hairstyle alone shrinks the old
    /// one into the head and pops the new one out with a bounce.
    public func setLook(_ look: CompanionLook, animated: Bool = false) {
        guard look != self.look else { return }
        self.look = look
        self.spinsIntoNextLook = animated
        // A new figure starts spinning at once rather than after its load; the load is worn when it lands (at the
        // middle of the spin if it is there by then).
        if animated, self.window != nil, let renderer = self.renderer, look.figure != renderer.figure, self.lookAtMidSpin == nil, !renderer.isSpinning {
            if self.hairChange != nil {
                self.hairChange = nil
                renderer.setItemScale(1.0, socket: "hair")
            }
            renderer.spin(turns: ChatCompanionView.spinTurns, duration: ChatCompanionView.spinDuration)
        }
        self.loadLookIfNeeded()
    }

    private static let hairShrinkDuration: Double = 0.14
    private static let hairPopDuration: Double = 0.5
    /// A hairstyle change under way: shrinking the old one (waiting to wear `look`), or popping the new one out.
    private var hairChange: (look: CompanionPreparedLook?, elapsed: Double)?

    private func updateHairChange(_ delta: Double) {
        guard var change = self.hairChange, let renderer = self.renderer else { return }
        change.elapsed += delta
        if let prepared = change.look {
            let t = min(change.elapsed / ChatCompanionView.hairShrinkDuration, 1.0)
            renderer.setItemScale(Float(1.0 - t * t), socket: "hair")
            if t >= 1.0 {
                self.wear(prepared)
                change = (nil, 0.0)
            }
        } else {
            // A damped spring from 0 to 1, overshooting once.
            let t = min(change.elapsed / ChatCompanionView.hairPopDuration, 1.0)
            let scale = t >= 1.0 ? 1.0 : 1.0 - exp(-7.0 * t) * cos(9.0 * t)
            renderer.setItemScale(Float(scale), socket: "hair")
            if t >= 1.0 {
                self.hairChange = nil
                return
            }
        }
        self.hairChange = change
    }

    /// The chat's history hit an edge with momentum: the duck is knocked along the hit (`velocity` in points per
    /// second, positive downward) and springs back in place; a sleeping one wakes.
    public func bump(velocity: CGFloat) {
        guard self.mode == .chat, !self.isTucked, self.renderer != nil else { return }
        let kick = max(-ChatCompanionView.bumpMaxKick, min(ChatCompanionView.bumpMaxKick, velocity * ChatCompanionView.bumpKickShare))
        guard abs(kick) > 20.0 else { return }
        self.bumpVelocity += kick
        self.behavior?.handle(.bumped)
    }

    /// A lightly damped spring: about 3 Hz, so a bump overshoots a couple of times and settles in under a second.
    private static let bumpStiffness: CGFloat = 360.0
    private static let bumpDamping: CGFloat = 9.0
    /// The share of the list's speed the duck takes, and the most it takes (a 1600 pt/s hit moves it ~13pt).
    private static let bumpKickShare: CGFloat = 0.18
    private static let bumpMaxKick: CGFloat = 420.0
    private var bumpOffset: CGFloat = 0
    private var bumpVelocity: CGFloat = 0

    private func updateBump(_ delta: Double) {
        guard self.bumpOffset != 0 || self.bumpVelocity != 0 else { return }
        let steps = max(1, Int(ceil(delta / (1.0 / 240.0))))
        let dt = CGFloat(delta) / CGFloat(steps)
        for _ in 0 ..< steps {
            let acceleration = -ChatCompanionView.bumpStiffness * self.bumpOffset - ChatCompanionView.bumpDamping * self.bumpVelocity
            self.bumpVelocity += acceleration * dt
            self.bumpOffset += self.bumpVelocity * dt
        }
        if abs(self.bumpOffset) < 0.05 && abs(self.bumpVelocity) < 2.0 {
            self.bumpOffset = 0
            self.bumpVelocity = 0
        }
    }

    /// The chat's scroll sway at a time (`ChatHistoryListViewBackend.scrollSway`, downward positive): the duck is
    /// carried a little along with the scrolling content and springs back, as if by inertia.
    public var scrollSwayProvider: ((CFTimeInterval) -> Float?)?
    /// Points of shift for a full sway (the sway saturates near 0.5, so at most about 7pt).
    private static let scrollSwayDistance: CGFloat = 14.0
    private var scrollSwayOffset: CGFloat = 0

    private func updateScrollSway(_ timestamp: CFTimeInterval) {
        guard self.mode == .chat, !self.isTucked, let sway = self.scrollSwayProvider?(timestamp) else {
            self.scrollSwayOffset = 0
            return
        }
        self.scrollSwayOffset = CGFloat(sway) * ChatCompanionView.scrollSwayDistance
    }

    /// Petted, the duck grows by this much, easing in and out.
    private static let pettedScale: CGFloat = 1.61
    private var petScale: CGFloat = 1.0

    private func updatePetScale(_ delta: Double) {
        // As soon as a finger moves over the duck in a chat (not on the look screen), and not while it is angry.
        let stroking = self.isPanning && self.mode == .chat && !(self.behavior?.isAngry ?? false) && !self.isTucked
        let target: CGFloat = stroking ? ChatCompanionView.pettedScale : 1.0
        let step = CGFloat(1.0 - exp(-10.0 * delta))
        self.petScale += (target - self.petScale) * step
        if abs(self.petScale - target) < 0.002 {
            self.petScale = target
        }
    }

    private static let spinTurns: Float = 2.0
    private static let spinDuration: Float = 0.55
    private var spinsIntoNextLook = false
    /// A look waiting for the middle of the spin.
    private var lookAtMidSpin: CompanionPreparedLook?

    private func wear(_ prepared: CompanionPreparedLook) {
        guard let renderer = self.renderer else { return }
        try? renderer.applyLook(prepared)
        self.updateCharacterWidthScale()
        self.revealIfWaiting()
    }

    /// Runs on every frame of a spin: the look changes at its middle, and the duck squashes with the speed.
    private func updateSpin() {
        guard let renderer = self.renderer else { return }
        let progress = CGFloat(renderer.spinProgress)
        if let prepared = self.lookAtMidSpin, progress >= 0.5 || !renderer.isSpinning {
            self.lookAtMidSpin = nil
            self.wear(prepared)
        }
        // The eased spin's speed is a bump peaking midway; the smear follows it.
        let speed = renderer.isSpinning ? sin(progress * .pi) : 0.0
        let pet = self.petScale
        // The duck grows from near its top right, so it grows left and down and stays on screen in its corner.
        let anchor = CGPoint(x: self.bounds.width * 0.35, y: -self.bounds.height * 0.3)
        let transform = CGAffineTransform(translationX: anchor.x * (1.0 - pet), y: anchor.y * (1.0 - pet) + self.bumpOffset + self.scrollSwayOffset)
            .scaledBy(x: pet * (1.0 - 0.28 * speed), y: pet * (1.0 + 0.1 * speed))
        if self.characterView.transform != transform {
            self.characterView.transform = transform
        }
    }

    private func loadLookIfNeeded() {
        guard let renderer = self.renderer, let look = self.look, let directory = ChatCompanionView.resourceDirectory else { return }
        self.lookGeneration += 1
        let generation = self.lookGeneration
        guard renderer.figure != look.figure || renderer.hair != look.hair else {
            self.revealIfWaiting()
            return
        }
        ChatCompanionView.loadQueue.async { [weak self] in
            let prepared = try? CompanionRenderer.prepareLook(figure: look.figure, hair: look.hair, resourceDirectory: directory)
            DispatchQueue.main.async {
                guard let self, let prepared, generation == self.lookGeneration, let renderer = self.renderer else { return }
                if self.spinsIntoNextLook && self.window != nil && prepared.figure == renderer.figure && self.lookAtMidSpin == nil && !renderer.isSpinning {
                    // Only the hairstyle changes: it pops instead of a spin.
                    self.spinsIntoNextLook = false
                    if let change = self.hairChange, change.look != nil {
                        self.hairChange = (prepared, change.elapsed)
                    } else {
                        self.hairChange = (prepared, 0.0)
                    }
                } else if self.spinsIntoNextLook && self.window != nil {
                    self.spinsIntoNextLook = false
                    if self.hairChange != nil {
                        self.hairChange = nil
                        renderer.setItemScale(1.0, socket: "hair")
                    }
                    if self.lookAtMidSpin == nil && !renderer.isSpinning {
                        renderer.spin(turns: ChatCompanionView.spinTurns, duration: ChatCompanionView.spinDuration)
                    }
                    // A newer pick during a spin replaces the one waiting; after the middle it applies at once.
                    if renderer.isSpinning && renderer.spinProgress < 0.5 {
                        self.lookAtMidSpin = prepared
                    } else {
                        self.wear(prepared)
                    }
                } else {
                    self.wear(prepared)
                }
            }
        }
    }

    @objc private func applicationStateChanged() {
        self.displayLink?.isPaused = UIApplication.shared.applicationState == .background
        self.previousTimestamp = 0
    }

    fileprivate func tick(_ link: CADisplayLink) {
        let delta = self.previousTimestamp == 0 ? 0 : min(0.1, link.timestamp - self.previousTimestamp)
        self.previousTimestamp = link.timestamp
        if let provider = self.userTypingTargetProvider {
            let target = provider()
            if target != self.userTypingTarget {
                self.setUserTypingTarget(target)
            }
        }
        self.behavior?.tick(delta)
        // A view that handed its character over only redraws it as it is (`takeCharacterBack(from:)`).
        self.character.deltaTime = self.renderer == nil ? 0 : Float(delta)
        self.character.setNeedsUpdate()
        self.updatePetScale(delta)
        self.updateBump(delta)
        self.updateScrollSway(link.timestamp)
        self.updateSpin()
        self.updateHairChange(delta)
        let smooth = self.isPanning
        if smooth != self.isSmooth {
            self.isSmooth = smooth
            link.preferredFrameRateRange = smooth ? ChatCompanionView.smoothFrameRate : ChatCompanionView.restFrameRate
        }
    }

    private static let restFrameRate = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
    private static let smoothFrameRate = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
    /// A finger is moving over the character (a stroke or a swipe under way).
    private var isPanning = false
    private var isSmooth = false

    // MARK: Events

    public func handle(_ event: CompanionEvent) {
        if self.isTucked {
            // Tucked away it only follows what the user does to it.
            switch event {
            case .peerTyping, .userTyping:
                break
            default:
                return
            }
        }
        self.behavior?.handle(event)
    }

    // MARK: Layout

    public override func layoutSubviews() {
        super.layoutSubviews()
        let size = self.bounds.size
        let renderSize = CGSize(width: size.width * ChatCompanionView.overflow, height: size.height * ChatCompanionView.overflow)
        let renderFrame = CGRect(origin: CGPoint(x: (size.width - renderSize.width) / 2.0, y: (size.height - renderSize.height) / 2.0), size: renderSize)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.characterView.bounds = CGRect(origin: .zero, size: renderFrame.size)
        self.characterView.center = CGPoint(x: renderFrame.midX + self.tuckOffset, y: renderFrame.midY)
        self.character.frame = CGRect(origin: .zero, size: renderFrame.size)
        CATransaction.commit()
    }

    private var tuckOffset: CGFloat {
        guard self.isTucked else { return 0 }
        let hidden = self.bounds.width * (1.0 - ChatCompanionView.tuckedVisibleFraction)
        return self.edge == .right ? hidden : -hidden
    }

    private func setTucked(_ tucked: Bool) {
        guard tucked != self.isTucked else { return }
        self.isTucked = tucked
        let from = self.characterView.center
        self.setNeedsLayout()
        self.layoutIfNeeded()
        let to = self.characterView.center
        let animation = CASpringAnimation(keyPath: "position")
        animation.fromValue = NSValue(cgPoint: from)
        animation.toValue = NSValue(cgPoint: to)
        animation.damping = 18
        animation.stiffness = 220
        animation.mass = 1
        animation.duration = animation.settlingDuration
        self.characterView.layer.add(animation, forKey: "tuck")
        if !tucked {
            self.behavior?.handle(.tap(.head))
        }
    }

    // MARK: Touch

    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if self.isTucked {
            let visibleWidth = self.bounds.width * ChatCompanionView.tuckedVisibleFraction
            let visible = self.edge == .right
                ? CGRect(x: self.bounds.width - visibleWidth, y: 0, width: visibleWidth, height: self.bounds.height)
                : CGRect(x: 0, y: 0, width: visibleWidth, height: self.bounds.height)
            return visible.contains(point)
        }
        // Only the character itself takes touches; the rest of the frame passes them to the chat.
        return self.part(at: point) != nil
    }

    private func part(at point: CGPoint) -> CompanionPart? {
        guard let renderer = self.renderer else { return nil }
        let inRender = self.convert(point, to: self.characterView)
        switch renderer.part(at: inRender, size: self.characterView.bounds.size) {
        case "head":
            return .head
        case "body":
            return .body
        default:
            return nil
        }
    }

    @objc private func tapGesture(_ gesture: UITapGestureRecognizer) {
        self.tap(at: gesture.location(in: self))
    }

    private let haptic = HapticFeedback()

    private func tap(at location: CGPoint) {
        if self.isTucked {
            self.setTucked(false)
            return
        }
        guard let part = self.part(at: location), let behavior = self.behavior, !behavior.isAngry else { return }
        behavior.handle(.tap(part))
        // A soft touch for a tap; a harder one when it is the tap that makes the duck angry.
        if behavior.isAngry {
            self.haptic.impact(.heavy)
        } else {
            self.haptic.impact(.soft)
        }
    }

    /// Depths a target on the screen is looked at from, per axis.
    private static let screenTargetYawDepth: CGFloat = 350.0
    private static let screenTargetMaxYaw: Float = 0.45
    private static let screenTargetPitchDepth: CGFloat = 450.0
    /// Where along the composer the head faces straight down, left of the head: a caret left of it turns the head
    /// left (about 0.36 rad at the composer's left end), one right of it turns the head right (about 0.19 at its
    /// right end), so the head follows a line of text from one side to the other.
    private static let caretFacingOffset: CGFloat = -137.0
    /// How far the head tilts toward a target: a moderate look down at the caret (a deeper one bows the head), less far
    /// up. A head turned to the side tilts less (`screenTargetTiltPerTurn` of it per radian of turn), as at a farther
    /// target.
    private static let screenTargetMaxPitchDown: Float = 0.4
    private static let screenTargetMaxPitchUp: Float = 0.45
    /// The look up at the header's typing status: steeper (a shallower depth), with no easing off for the turn and
    /// up to the renderer's limit, so the duck plainly looks up at it.
    private static let peerTypingPitchDepth: CGFloat = 180.0
    private static let peerTypingMaxPitch: Float = 0.65
    private static let screenTargetTiltPerTurn: Float = 0.6

    /// The look toward a point of this view (the caret, the header's status), from the character's head; `facingX`
    /// is the horizontal offset from the head the head faces straight at.
    private func screenLook(toward point: CGPoint, facingX: CGFloat = 0.0) -> (yaw: Float, pitch: Float) {
        let dx = point.x - (self.bounds.midX + facingX)
        let dy = point.y - self.bounds.height * 0.35
        let maxYaw = ChatCompanionView.screenTargetMaxYaw
        let yaw = max(-maxYaw, min(maxYaw, Float(atan(dx / ChatCompanionView.screenTargetYawDepth))))
        var pitch = Float(atan(-dy / ChatCompanionView.screenTargetPitchDepth))
        pitch = max(-ChatCompanionView.screenTargetMaxPitchDown, min(ChatCompanionView.screenTargetMaxPitchUp, pitch))
        pitch *= max(0, 1 - ChatCompanionView.screenTargetTiltPerTurn * abs(yaw))
        return (yaw, pitch)
    }

    /// Where the composer's caret is, in this view's coordinates, looked at while the user types; nil when unknown.
    public func setUserTypingTarget(_ point: CGPoint?) {
        self.userTypingTarget = point
        self.applyTypingTargets()
    }

    /// Where the header shows the peer typing, in this view's coordinates; nil when unknown.
    public func setPeerTypingTarget(_ point: CGPoint?) {
        self.peerTypingTarget = point
        self.applyTypingTargets()
    }

    private func applyTypingTargets() {
        guard let behavior = self.behavior else { return }
        if let point = self.userTypingTarget {
            let look = self.screenLook(toward: point, facingX: ChatCompanionView.caretFacingOffset)
            behavior.setUserTypingLook(yaw: look.yaw, pitch: look.pitch)
        } else {
            behavior.clearUserTypingLook()
        }
        if let point = self.peerTypingTarget {
            let look = self.screenLook(toward: point)
            let dy = point.y - self.bounds.height * 0.35
            let up = min(ChatCompanionView.peerTypingMaxPitch, max(0, Float(atan(-dy / ChatCompanionView.peerTypingPitchDepth))))
            behavior.setPeerTypingLook(yaw: look.yaw, pitch: max(look.pitch, up))
        } else {
            behavior.clearPeerTypingLook()
        }
    }

    /// A look toward a point of this view, from the character's head.
    private func look(toward point: CGPoint) {
        let size = max(self.bounds.width, 1)
        let dx = point.x - self.bounds.midX
        let dy = point.y - self.bounds.height * 0.35
        self.behavior?.setTouchLook(yaw: Float(atan(dx / (size * 0.9))), pitch: Float(atan(-dy / (size * 0.9))))
    }

    /// A finger held still this long starts the hold; the look screen opens `holdDuration` later, while a haptic
    /// grows in strength over `holdHapticDuration` (as a reaction's long press does), so the sheet opens near its
    /// peak. Lifting or moving the finger before that cancels it.
    private static let holdStartDelay: Double = 0.15
    private static let holdDuration: Double = 0.35
    private static let holdHapticDuration: Double = 0.45
    private static let holdAllowableMovement: CGFloat = 8.0
    private weak var holdRecognizer: UILongPressGestureRecognizer?
    private var holdHaptic: Any?
    private var holdTimer: Foundation.Timer?
    private var holdStart: CGPoint?

    private func cancelHold() {
        self.holdTimer?.invalidate()
        self.holdTimer = nil
        self.holdHaptic = nil
        self.holdStart = nil
    }

    @objc private func longPressGesture(_ gesture: UILongPressGestureRecognizer) {
        let location = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard !self.isTucked, self.longPressed != nil, !(self.behavior?.isAngry ?? false) else { return }
            self.holdStart = location
            if #available(iOS 13.0, *) {
                self.holdHaptic = try? ContinuousHaptic(duration: ChatCompanionView.holdHapticDuration)
            }
            self.holdTimer = Foundation.Timer.scheduledTimer(withTimeInterval: ChatCompanionView.holdDuration, repeats: false, block: { [weak self] _ in
                guard let self else { return }
                self.cancelHold()
                self.haptic.impact(.medium)
                self.longPressed?()
                self.holdRecognizer?.isEnabled = false
                self.holdRecognizer?.isEnabled = true
            })
        case .changed:
            if let start = self.holdStart, hypot(location.x - start.x, location.y - start.y) > ChatCompanionView.holdAllowableMovement {
                self.cancelHold()
            }
        case .ended:
            // Lifted before the look screen opened (or with no hold to make): a tap after all.
            self.cancelHold()
            self.tap(at: location)
        case .cancelled, .failed:
            self.cancelHold()
        default:
            break
        }
    }

    /// Hands this view's character (renderer and behavior, the pose and face it has now) to `view`, which shows it
    /// from its next frame; this view shows nothing until it takes the character back.
    public func lendCharacter(to view: ChatCompanionView) {
        guard let renderer = self.renderer, let behavior = self.behavior else { return }
        self.renderer = nil
        self.behavior = nil
        // The last frame stays on until the borrower draws its own; the caller hides this view then.
        self.stopRendering(keepingLastFrame: true)
        behavior.allowsSleep = view.mode != .showcase
        view.borrowed = (renderer, behavior)
        view.renderer = renderer
        view.behavior = behavior
        view.look = CompanionLook.toKeep(borrowerRequested: nil, ownerRequested: self.look, wearing: renderer.wornLook)
        view.characterView.alpha = 1
        view.updateRendering()
        view.loadLookIfNeeded()
    }

    /// Takes back a character lent with `lendCharacter(to:)`, in the look the borrower left it in.
    public func takeCharacterBack(from view: ChatCompanionView) {
        guard let (renderer, behavior) = view.borrowed else { return }
        view.borrowed = nil
        view.renderer = nil
        view.behavior = nil
        // The borrower goes on drawing the character as it is, without moving it, until `releaseLastFrame()`: this
        // view draws its first frame a frame or two later, and the duck must not blink out in between.
        self.renderer = renderer
        self.behavior = behavior
        behavior.allowsSleep = self.mode != .showcase
        self.look = CompanionLook.toKeep(borrowerRequested: view.look, ownerRequested: self.look, wearing: renderer.wornLook)
        self.characterView.alpha = 1
        self.applyTypingTargets()
        self.updateCharacterWidthScale()
        self.updateRendering()
        self.loadLookIfNeeded()
    }

    private var borrowed: (CompanionRenderer, CompanionBehavior)?

    /// How long a view handing its character over keeps showing its last frame: until the other view has drawn.
    public static let handOffOverlap: Double = 0.12

    private func stopRendering(keepingLastFrame: Bool) {
        self.character.active = false
        self.displayLink?.invalidate()
        self.displayLink = nil
        if !keepingLastFrame {
            self.character.releaseSurface()
        }
    }

    /// Stops a view that handed its character over: it no longer draws, and its surface is freed.
    public func releaseLastFrame() {
        guard self.renderer == nil else { return }
        self.character.renderer = nil
        self.stopRendering(keepingLastFrame: false)
    }

    @objc private func panGesture(_ gesture: UIPanGestureRecognizer) {
        let location = gesture.location(in: self)
        switch gesture.state {
        case .began:
            self.isPanning = true
            self.pettingDistance = 0
            self.pettingDirection = 0
            self.pettingReversals = 0
            self.strokeTickTravel = 0
            self.look(toward: location)
        case .changed:
            let delta = gesture.translation(in: self)
            gesture.setTranslation(.zero, in: self)
            self.look(toward: location)
            // Petting is a back-and-forth stroke over the character.
            if abs(delta.x) + abs(delta.y) > 0.5 {
                let direction: CGFloat = abs(delta.x) >= abs(delta.y) ? (delta.x > 0 ? 1 : -1) : (delta.y > 0 ? 2 : -2)
                if self.pettingDirection != 0 && direction == -self.pettingDirection {
                    self.pettingReversals += 1
                }
                self.pettingDirection = direction
                self.pettingDistance += abs(delta.x) + abs(delta.y)
            }
            self.strokeTickTravel += hypot(delta.x, delta.y)
            let now = CACurrentMediaTime()
            if self.strokeTickTravel >= ChatCompanionView.strokeTickDistance && now - self.lastStrokeTick >= ChatCompanionView.strokeTickInterval {
                self.strokeTickTravel = 0
                self.lastStrokeTick = now
                if !self.isTucked && !(self.behavior?.isAngry ?? false) {
                    self.haptic.impact(.soft, intensity: 0.05)
                }
            }
            if !self.isPetting && (self.pettingReversals >= 2 || self.pettingDistance > self.bounds.width * 1.5) {
                self.isPetting = true
                self.behavior?.handle(.petting(true))
            }
        case .ended, .cancelled, .failed:
            self.isPanning = false
            let velocity = gesture.velocity(in: self)
            let towardEdge = self.edge == .right ? velocity.x > 900 : velocity.x < -900
            // The look screen's duck stays where it is.
            if self.mode == .chat && gesture.state == .ended && !self.isPetting && !(self.behavior?.isAngry ?? false) && towardEdge && abs(velocity.x) > abs(velocity.y) {
                self.setTucked(true)
            }
            if self.isPetting {
                self.isPetting = false
                self.behavior?.handle(.petting(false))
            }
            self.behavior?.clearTouchLook()
        default:
            break
        }
    }
}

extension CompanionLookCatalog {
    private static var bundledCatalog: CompanionLookCatalog?

    /// The catalog of the bundled companion resources; read once, on the main thread.
    public static func bundled() -> CompanionLookCatalog? {
        if let catalog = CompanionLookCatalog.bundledCatalog {
            return catalog
        }
        guard let directory = ChatCompanionView.resourceDirectory,
              let data = FileManager.default.contents(atPath: directory + "/utyan_looks.json") else {
            return nil
        }
        CompanionLookCatalog.bundledCatalog = try? CompanionLookCatalog(manifest: data, resourceDirectory: directory)
        return CompanionLookCatalog.bundledCatalog
    }
}

private extension CompanionRenderer {
    var wornLook: CompanionLook? {
        guard let figure = self.figure, let hair = self.hair else { return nil }
        return CompanionLook(figure: figure, hair: hair)
    }
}

extension ChatCompanionView: UIGestureRecognizerDelegate {
    /// A finger that lands on the character strokes it: a scroll view it sits in (the look sheet's, which also
    /// drags the sheet down) waits for the stroke to fail first.
    /// The hold and a stroke both start from a finger on the duck; a stroke that moves cancels the hold.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return gestureRecognizer.view === self && otherGestureRecognizer.view === self
            && (gestureRecognizer is UILongPressGestureRecognizer || otherGestureRecognizer is UILongPressGestureRecognizer)
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer is UIPanGestureRecognizer, let scrollView = otherGestureRecognizer.view as? UIScrollView else {
            return false
        }
        return self.isDescendant(of: scrollView)
    }
}
