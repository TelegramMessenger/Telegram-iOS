import UIKit
import Display
import DualRoundVideoModel

// The paywall's pieces, as Telegram draws them (Telegram-iOS master, the Liquid Glass redesign: `PremiumDemoScreen`,
// `PhoneDemoComponent` and its decorations, `PageIndicatorComponent`, `GlassBarButtonComponent`, `ButtonComponent`).

// MARK: - Phone

/// The phone for Premium's demos, where Telegram has its own (`PhoneDemoComponent`), drawn as an iPhone 18 Pro, 262 pt
/// wide as Telegram's — the paywall scales it to its square (s = width / 390): its screen in proportion (402 × 874 pt,
/// corners 62 round, scaled), the 17 Pro's thin even bezels, the smaller Dynamic Island the 18 Pro has (about four
/// fifths as wide, by the press: the simulator's profile is still the 17 Pro's), a dark metal band with the light along
/// its edge, and its buttons standing out of the band — the Action button and the volume on the left, the side button
/// and Camera Control on the right. Its screen is our camera screen sketched (`PaywallCameraMockView`: only the page's
/// feature's controls, the featured one bigger) over the chat blurred under the camera, with our live circle on it;
/// there it plays its page's feature on a loop, the circle and the controls together, as on the camera screen.
@available(iOS 17.0, *)
final class PaywallPhoneView: UIView {
    /// The screen (the camera screen's 402 × 874, scaled), and the band and bezel round it.
    private static let screenSize = CGSize(width: 242.6, height: 242.6 * 874.0 / 402.0)
    private static let screenInset: CGFloat = 9.7
    static let size = CGSize(width: PaywallPhoneView.screenSize.width + 2.0 * PaywallPhoneView.screenInset, height: PaywallPhoneView.screenSize.height + 2.0 * PaywallPhoneView.screenInset)
    /// How much of it shows over the square's bottom edge (from its top).
    static let visibleHeight: CGFloat = 366.0
    /// The metal band round it (the bezel inside it, black, up to the screen).
    private static let bandWidth: CGFloat = 2.4
    private static let screenCornerRadius: CGFloat = 62.0 * 242.6 / 402.0
    /// The island: the 17 Pro's 126 × 37 pt, 11 pt down, four fifths as wide.
    private static let islandFrame: CGRect = {
        let scale = PaywallPhoneView.screenSize.width / 402.0
        let size = CGSize(width: 126.0 * 0.8 * scale, height: 37.3 * scale)
        return CGRect(x: (PaywallPhoneView.size.width - size.width) / 2.0, y: PaywallPhoneView.screenInset + 11.3 * scale, width: size.width, height: size.height)
    }()

    let feature: DualVideoMessageFeature
    /// The shape tapped on the camera, locked (the shapes' page): the page starts from it — the island open on it, as
    /// the camera's was, the circle in it — and its demo goes round the island from it.
    let focusShape: DualRoundVideoShape?
    /// The screen, clipped to the frame's opening: what is on it goes here.
    let screen = UIView()
    let mock: PaywallCameraMockView
    private let wallpaper = UIImageView()
    private let veil = UIView()
    private let statusTime = DualVideoMessageTextView()
    private let statusIcons = UIImageView()
    private var statusIconsCenter: CGPoint = .zero
    /// Light or shade over the screen as the phone turns away with its page.
    private let overlay = UIView()
    private let band = CAGradientLayer()
    private let edge = CAShapeLayer()
    private let bezel = CAShapeLayer()
    private let island = CAShapeLayer()
    private(set) weak var circle: PaywallLiveCircle?
    /// Where the signs' effects burst (nil: the screen): over everything, so they fly out past the phone and the card.
    weak var effectsContainer: UIView?
    /// What its demo did, as it did it (for what is behind the phone to do it too).
    var onDemo: ((PaywallDemoEvent) -> Void)?
    /// The effects' page: signs shown to the cameras are looked for while its demo plays — each (its kind, where in the
    /// live circle's square) to what is given, nil to stop looking.
    var listen: ((((DualRoundVideoReaction.Kind, CGPoint) -> Void)?) -> Void)?

    /// The live circle's middle on the screen, in the phone's own points (unscaled, unturned).
    static func circleCenter(for feature: DualVideoMessageFeature) -> CGPoint {
        let screen = CGRect(origin: .zero, size: Self.size).insetBy(dx: Self.screenInset, dy: Self.screenInset)
        let circle = PaywallCameraMockView.circle(in: screen.size, for: feature)
        return CGPoint(x: screen.minX + circle.midX, y: screen.minY + circle.midY)
    }

    init(feature: DualVideoMessageFeature, focusShape: DualRoundVideoShape?, strings: DualVideoMessageStrings) {
        self.feature = feature
        self.focusShape = feature == .shapes ? focusShape : nil
        self.mock = PaywallCameraMockView(feature: feature, strings: strings)
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        self.isUserInteractionEnabled = false
        let size = Self.size

        let screenRect = CGRect(origin: .zero, size: size).insetBy(dx: Self.screenInset, dy: Self.screenInset)
        self.screen.frame = screenRect
        self.screen.clipsToBounds = true
        self.screen.layer.cornerRadius = Self.screenCornerRadius
        self.screen.layer.cornerCurve = .continuous
        self.wallpaper.contentMode = .scaleAspectFill
        self.wallpaper.frame = self.screen.bounds
        self.screen.addSubview(self.wallpaper)
        self.veil.frame = self.screen.bounds
        self.screen.addSubview(self.veil)
        // The controls (the circle goes under them).
        self.mock.frame = self.screen.bounds
        self.screen.addSubview(self.mock)
        if let focus = self.focusShape {
            self.mock.showShapes(open: true, selected: focus)
        }

        // The status bar, as small as the rest: the time in the left ear, the signal, Wi-Fi and battery in the right.
        let screenWidth = screenRect.width
        let barCenterY = Self.islandFrame.midY - Self.screenInset
        self.statusTime.text = "9:41"
        self.statusTime.font = UIFont.systemFont(ofSize: 10.0, weight: .semibold)
        self.statusTime.sizeToFit()
        self.statusTime.center = CGPoint(x: round(screenWidth * 0.17), y: barCenterY)
        self.screen.addSubview(self.statusTime)
        self.statusIconsCenter = CGPoint(x: round(screenWidth * 0.82), y: barCenterY)
        self.screen.addSubview(self.statusIcons)
        // The screen in the app's own theme: by day, at night.
        self.applyTheme()
        self.registerForTraitChanges(UIView.themeTraits) { (self: PaywallPhoneView, _) in
            self.applyTheme()
        }

        self.overlay.frame = self.screen.bounds
        self.overlay.alpha = 0.0
        self.screen.addSubview(self.overlay)
        self.addSubview(self.screen)

        // The buttons, out of the band (behind it): the Action button and the volume on the left, the side button and
        // Camera Control (a sapphire key, flush and darker) on the right.
        let buttons: [(left: Bool, top: CGFloat, bottom: CGFloat, flush: Bool)] = [
            (true, 95.0, 117.0, false),
            (true, 150.0, 190.0, false),
            (true, 202.0, 242.0, false),
            (false, 165.0, 232.0, false),
            (false, 318.0, 352.0, true)
        ]
        for button in buttons {
            let out: CGFloat = button.flush ? 0.9 : 1.6
            let rect = CGRect(x: button.left ? -out : size.width - 2.0, y: button.top, width: out + 2.0, height: button.bottom - button.top)
            let layer = CAShapeLayer()
            layer.path = UIBezierPath(roundedRect: rect, cornerRadius: min(rect.width, 1.6)).cgPath
            layer.fillColor = (button.flush ? UIColor(red: 0.16, green: 0.16, blue: 0.18, alpha: 1.0) : UIColor(red: 0.36, green: 0.36, blue: 0.39, alpha: 1.0)).cgColor
            self.layer.insertSublayer(layer, at: 0)
        }

        // The frame over the screen: the band (dark metal, lit along its edge), the bezel, the island.
        let outerRadius = Self.screenCornerRadius + Self.screenInset
        let outer = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: outerRadius)
        let bezelOutline = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: Self.bandWidth, dy: Self.bandWidth), cornerRadius: outerRadius - Self.bandWidth)
        let opening = UIBezierPath(roundedRect: screenRect, cornerRadius: Self.screenCornerRadius)
        let bandPath = UIBezierPath()
        bandPath.append(outer)
        bandPath.append(bezelOutline)
        let bandMask = CAShapeLayer()
        bandMask.path = bandPath.cgPath
        bandMask.fillRule = .evenOdd
        self.band.frame = CGRect(origin: .zero, size: size)
        self.band.colors = [
            UIColor(red: 0.62, green: 0.62, blue: 0.65, alpha: 1.0).cgColor,
            UIColor(red: 0.27, green: 0.27, blue: 0.29, alpha: 1.0).cgColor,
            UIColor(red: 0.19, green: 0.19, blue: 0.21, alpha: 1.0).cgColor,
            UIColor(red: 0.33, green: 0.33, blue: 0.36, alpha: 1.0).cgColor,
            UIColor(red: 0.55, green: 0.55, blue: 0.58, alpha: 1.0).cgColor
        ]
        self.band.locations = [0.0, 0.18, 0.5, 0.82, 1.0]
        self.band.startPoint = CGPoint(x: 0.0, y: 0.0)
        self.band.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.band.mask = bandMask
        self.layer.addSublayer(self.band)
        // (Its edge catching the light: a hairline round the outside.)
        self.edge.path = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.35, dy: 0.35), cornerRadius: outerRadius - 0.35).cgPath
        self.edge.fillColor = nil
        self.edge.strokeColor = UIColor(white: 1.0, alpha: 0.3).cgColor
        self.edge.lineWidth = 0.7
        self.layer.addSublayer(self.edge)
        let bezelPath = UIBezierPath()
        bezelPath.append(bezelOutline)
        bezelPath.append(opening)
        self.bezel.path = bezelPath.cgPath
        self.bezel.fillRule = .evenOdd
        self.bezel.fillColor = UIColor.black.cgColor
        self.layer.addSublayer(self.bezel)
        let island = Self.islandFrame
        self.island.path = UIBezierPath(roundedRect: island, cornerRadius: island.height / 2.0).cgPath
        self.island.fillColor = UIColor.black.cgColor
        self.layer.addSublayer(self.island)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.giveLink?.invalidate()
    }

    /// The circle's shape as the page starts: its demo goes round from it, and back to it.
    var startShape: DualRoundVideoShape {
        return self.focusShape ?? .circle
    }

    /// The live circle's canvas on the screen (its coordinates): round the miniature's circle.
    var slot: CGRect {
        return DualRoundVideoLayout.canvas(around: PaywallCameraMockView.circle(in: self.screen.bounds.size, for: self.feature))
    }

    /// The circle coming down onto the screen, still on its way: under the controls, where it is (its hop draws it
    /// here as it was).
    func receive(_ circle: PaywallLiveCircle) {
        guard circle.superview !== self.screen else {
            return
        }
        circle.removeFromSuperview()
        self.screen.insertSubview(circle, belowSubview: self.mock)
        self.circle = circle
        // (Its ring goes out round it in its shape.)
        self.mock.follow(circle.animator)
    }

    /// Takes the live circle onto its screen, in its place (`resolution`: how much the phone is scaled up, to draw it
    /// sharp).
    func adopt(_ circle: PaywallLiveCircle, resolution: CGFloat) {
        let slot = self.slot
        circle.removeFromSuperview()
        circle.transform = .identity
        circle.alpha = 1.0
        circle.layer.shadowOpacity = 0.0
        circle.bounds = CGRect(origin: .zero, size: slot.size)
        circle.center = CGPoint(x: slot.midX, y: slot.midY)
        circle.preview.resolutionScale = resolution
        self.screen.insertSubview(circle, belowSubview: self.mock)
        self.circle = circle
        self.mock.follow(circle.animator)
    }

    /// The circle leaves (flying home): its demo stops where it is.
    func letGo() {
        self.stop()
        self.circle = nil
    }

    /// The circle goes on to another phone (taken along a moment, then up out of this one as the pages turn): its demo
    /// stops, and its controls settle back as the page starts, on their springs — what is on the circle gets out of its
    /// way at once, before it leaps (its 👍, a sign on its way into it), and its progress goes; what is behind the phone
    /// goes back with it.
    func release() {
        self.stop()
        self.circle = nil
        self.mock.settle(shape: self.startShape, open: self.focusShape != nil)
        self.mock.awaitCircle(animated: true, quickly: true)
        self.onDemo?(.settle)
    }

    /// The circle has come down on the screen (`strength`: 1 flown in, less from another phone): the phone gives under it
    /// and springs back; a soft light goes out from under it, and the controls give a little as it reaches them.
    func feelLanding(_ strength: CGFloat) {
        self.give(-0.018 * strength)
        if strength > 0.2 {
            self.mock.feelLanding(strength)
            self.onDemo?(.landed(strength))
        }
    }

    /// The circle leaves the screen (flying home): the phone gives a little as it goes.
    func feelPushOff() {
        self.give(-0.01)
    }

    // MARK: Giving

    /// How much it gives now (of its size: under 0, smaller), springing back. Its page puts it on the phone's transform
    /// each frame: Core Animation's nudge on the phone turned its live glass grey while it ran.
    private(set) var giving: CGFloat = 0.0
    private var givingVelocity: CGFloat = 0.0
    private var giveLink: CADisplayLink?
    private var giveTime: CFTimeInterval?
    /// It gives: its page lays it out again.
    var onGive: (() -> Void)?
    private static let giveStiffness: CGFloat = 380.0
    private static let giveDamping: CGFloat = 22.0

    /// Gives by `peak` (of its size) at once, and springs back.
    private func give(_ peak: CGFloat) {
        // (The push that takes it to `peak` at its first turn: x(t) = v/ω·e^(−dt)·sin(ωt).)
        let decay = Self.giveDamping / 2.0
        let damped = (Self.giveStiffness - decay * decay).squareRoot()
        let peakTime = atan(damped / decay) / damped
        let unit = exp(-decay * peakTime) * sin(damped * peakTime) / damped
        self.givingVelocity += peak / unit
        guard self.giveLink == nil else {
            return
        }
        self.giveTime = nil
        let link = CADisplayLink(target: PaywallPhoneGiveTarget(self), selector: #selector(PaywallPhoneGiveTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.giveLink = link
    }

    fileprivate func stepGive(_ link: CADisplayLink) {
        let time = link.targetTimestamp
        let dt = min(max(time - (self.giveTime ?? time - 1.0 / 120.0), 0.0), 1.0 / 30.0)
        self.giveTime = time
        let steps = 4
        let h = CGFloat(dt) / CGFloat(steps)
        for _ in 0 ..< steps {
            self.givingVelocity += (-Self.giveStiffness * self.giving - Self.giveDamping * self.givingVelocity) * h
            self.giving += self.givingVelocity * h
        }
        if abs(self.giving) < 0.00002, abs(self.givingVelocity) < 0.0004 {
            self.giving = 0.0
            self.givingVelocity = 0.0
            link.invalidate()
            self.giveLink = nil
        }
        self.onGive?()
    }

    /// The camera screen in miniature as the app shows it now, by day or at night — as the real one over the chat:
    /// - by day, a soft light Premium gradient under the camera's light material (lighter);
    /// - at night, Telegram's night gradient (its chat wallpaper's colours, 598bf6 · 7a5eef · d67cff · f38b58) deep in
    ///   the dark, under the dark material — the night chat blurred, still of a piece with the bright square around it;
    /// - the status bar black by day, white at night.
    private func applyTheme() {
        let isNight = self.traitCollection.isNight
        self.screen.backgroundColor = isNight ? UIColor(rgb: 0x16121f) : UIColor(rgb: 0xd9cdf3)
        self.wallpaper.image = isNight ? Self.nightWallpaperImage : Self.wallpaperImage
        // (The camera screen's material over the chat: blurred, and lighter by day, darker at night.)
        self.veil.backgroundColor = isNight ? UIColor(white: 0.0, alpha: 0.22) : UIColor(white: 1.0, alpha: 0.34)
        let ink: UIColor = isNight ? .white : .black
        self.statusTime.textColor = ink
        let icons = Self.statusIconsImage(ink: ink)
        self.statusIcons.image = icons
        self.statusIcons.bounds = CGRect(origin: .zero, size: icons.size)
        self.statusIcons.center = self.statusIconsCenter
    }

    /// The signal, Wi-Fi and the battery in a row, on one line.
    private static func statusIconsImage(ink: UIColor) -> UIImage {
        let gap: CGFloat = 1.5
        let images = ["cellularbars", "wifi", "battery.100percent"].compactMap { symbol -> UIImage? in
            let configuration = UIImage.SymbolConfiguration(pointSize: symbol.hasPrefix("battery") ? 9.0 : 7.5, weight: .semibold)
            return UIImage(systemName: symbol, withConfiguration: configuration)?.withTintColor(ink, renderingMode: .alwaysOriginal)
        }
        let height = images.map(\.size.height).max() ?? 1.0
        let width = images.map(\.size.width).reduce(0.0, +) + gap * CGFloat(max(images.count - 1, 0))
        return UIGraphicsImageRenderer(size: CGSize(width: max(width, 1.0), height: height)).image { _ in
            var x: CGFloat = 0.0
            for image in images {
                image.draw(at: CGPoint(x: x, y: (height - image.size.height) / 2.0))
                x += image.size.width + gap
            }
        }
    }

    /// The phone turned away with its page: > 0, towards the left (lit), < 0 the right (shaded) — Telegram's
    /// `screenRotation`.
    var screenRotation: CGFloat = 0.0 {
        didSet {
            self.overlay.backgroundColor = self.screenRotation > 0.0 ? .white : .black
            self.overlay.alpha = self.screenRotation > 0.0 ? self.screenRotation * 0.5 : -self.screenRotation
        }
    }

    // MARK: Demo

    private var steps: [DispatchWorkItem] = []
    private(set) var isPlaying = false
    /// Played since it was last put back.
    private var isDirty = false

    /// Plays the page's feature on a loop, the finger on the miniature's controls and the live circle answering:
    /// - Dual: Dual tapped, the back camera comes in as the small circle; the flip tapped, the two swap round each other,
    ///   and back; Dual again, and it goes;
    /// - Shapes: the shapes' button tapped, its island opens over the row; a heart, a hexagon, a squircle and the circle
    ///   again picked on it, the live circle turning into each; the island closes;
    /// - Effects: nothing played by itself: the line under the circle asks for a sign, and one shown to the camera
    ///   bursts out of the live circle — out past the phone, the card.
    func play() {
        guard !self.isPlaying, let circle = self.circle else {
            return
        }
        self.isPlaying = true
        self.isDirty = true
        self.mock.setClockRunning(true)
        switch self.feature {
        case .dual:
            self.loopDual(circle)
        case .shapes:
            self.loopShapes()
        case .effects:
            self.loopEffects()
        }
    }

    /// Stops where it is.
    func stop() {
        self.isPlaying = false
        self.steps.forEach { $0.cancel() }
        self.steps = []
        self.mock.setClockRunning(false)
        if let circle = self.circle {
            circle.cancelPipDrag()
            self.mock.liftFinger()
        }
        if self.feature == .effects {
            self.listen?(nil)
        }
    }

    /// Back as it was before its demo, at once (it is out of sight).
    func reset() {
        self.stop()
        guard self.isDirty else {
            return
        }
        self.isDirty = false
        self.mock.reset()
        if let focus = self.focusShape {
            self.mock.showShapes(open: true, selected: focus)
        }
        self.onDemo?(.reset)
        if let circle = self.circle {
            circle.reset(animated: false, shape: self.startShape)
            self.mock.follow(circle.animator)
        }
    }

    /// Runs `actions` at their times from now, then again from the start after `period`, while it plays.
    private func loop(period: Double, _ actions: [(Double, (PaywallPhoneView) -> Void)]) {
        self.sequence(actions, length: period) { phone in
            phone.loop(period: period, actions)
        }
    }

    /// Runs `actions` at their times from now, then `next` after `length`, while it plays.
    private func sequence(_ actions: [(Double, (PaywallPhoneView) -> Void)], length: Double, then next: @escaping (PaywallPhoneView) -> Void) {
        for (time, action) in actions {
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isPlaying else {
                    return
                }
                action(self)
            }
            self.steps.append(work)
            DispatchQueue.main.asyncAfter(deadline: .now() + time, execute: work)
        }
        let after = DispatchWorkItem { [weak self] in
            guard let self, self.isPlaying else {
                return
            }
            self.steps = []
            next(self)
        }
        self.steps.append(after)
        DispatchQueue.main.asyncAfter(deadline: .now() + length, execute: after)
    }

    /// (The circle answers a tap a moment after the finger lands, as the camera's does on its touch up.)
    private static let answer = 0.08

    private func loopDual(_ circle: PaywallLiveCircle) {
        let main = circle.baseState.mainCamera
        let set = { (phone: PaywallPhoneView, camera: DualCameraPosition, dual: Bool) in
            phone.circle?.setState(DualRoundVideoState(mainCamera: camera, isDualEnabled: dual))
        }
        guard circle.isDualSupported else {
            // (One camera at a time on this device: the flip turns it over, and back.)
            self.loop(period: 4.4, [
                (0.8, { $0.mock.tapFlip() }),
                (0.8 + Self.answer, { set($0, main.other, false); $0.onDemo?(.flip) }),
                (2.6, { $0.mock.tapFlip() }),
                (2.6 + Self.answer, { set($0, main, false); $0.onDemo?(.flip) })
            ])
            return
        }
        // (Dual on; the PiP dragged across into the opposite corner; the cameras swapped; back to its corner; swapped
        // back; off.)
        let corner = circle.animator.pipCorner
        self.loop(period: 9.4, [
            (0.8, { $0.mock.tapDual(on: true) }),
            (0.8 + Self.answer, { set($0, main, true); $0.onDemo?(.dual(true)) }),
            (2.1, { $0.dragPip(to: corner.opposite) }),
            (3.6, { $0.mock.tapFlip() }),
            (3.6 + Self.answer, { set($0, main.other, true); $0.onDemo?(.flip) }),
            (4.9, { $0.dragPip(to: corner) }),
            (6.4, { $0.mock.tapFlip() }),
            (6.4 + Self.answer, { set($0, main, true); $0.onDemo?(.flip) }),
            (7.8, { $0.mock.tapDual(on: false) }),
            (7.8 + Self.answer, { set($0, main, false); $0.onDemo?(.dual(false)) })
        ])
    }

    /// The finger drags the PiP across the circle into `corner`; Dual's icon shows where it went.
    private func dragPip(to corner: DualRoundVideoCorner) {
        guard let circle = self.circle else {
            return
        }
        var isDown = false
        circle.dragPip(to: corner, duration: 0.6, onMove: { [weak self] point in
            guard let self else {
                return
            }
            if isDown {
                self.mock.moveFinger(to: point)
            } else {
                isDown = true
                self.mock.pressFinger(at: point)
            }
        }, completion: { [weak self] corner in
            guard let self else {
                return
            }
            self.mock.liftFinger()
            if let corner {
                self.mock.setPipCorner(corner)
                self.onDemo?(.pip)
            }
        })
    }

    /// Round the island in its order from the shape the page starts with (the one tapped on the camera, or the circle)
    /// and back to it; the island opens first (open already as the circle comes — as the camera's was —: the first pick a
    /// moment after it is down), and closes after.
    private func loopShapes() {
        let order = DualRoundVideoShape.allCases
        let from = order.firstIndex(of: self.startShape) ?? 0
        let picks = (1 ... order.count).map { order[(from + $0) % order.count] }
        var actions: [(Double, (PaywallPhoneView) -> Void)] = []
        var time = 1.3
        if !self.mock.isShapesOpen {
            actions.append((0.7, { $0.mock.openShapes() }))
            time = 1.5
        }
        for shape in picks {
            actions.append((time, { phone in
                phone.mock.pick(shape)
                phone.circle?.setShape(shape)
                if let circle = phone.circle {
                    phone.mock.follow(circle.animator)
                }
                phone.onDemo?(.shape(shape))
            }))
            time += 1.4
        }
        let close = time - 0.5
        actions.append((close, { $0.mock.closeShapes() }))
        self.sequence(actions, length: close + 1.4) { phone in
            phone.loopShapes()
        }
    }

    /// The line under the circle rolls through the signs, asking for one; the cameras are watched for them meanwhile.
    private func loopEffects() {
        self.listen?({ [weak self] kind, position in
            self?.signShown(kind, at: position)
        })
    }

    /// A sign shown to the camera: its effect bursts out of the live circle where it was shown, the line under the circle
    /// takes it.
    private func signShown(_ kind: DualRoundVideoReaction.Kind, at position: CGPoint) {
        guard self.isPlaying, self.circle != nil else {
            return
        }
        self.mock.signSeen(kind)
        self.burst(kind, from: position)
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6)
    }

    /// The sign's effect out of the live circle, over everything (the paywall's layer over its card: out past the phone
    /// and the card), bigger than the camera's — the circle is small here.
    private func burst(_ kind: DualRoundVideoReaction.Kind, from position: CGPoint) {
        guard self.isPlaying, let circle = self.circle else {
            return
        }
        let container = self.effectsContainer ?? self.screen
        circle.burst(kind, from: position, in: container, scale: container === self.screen ? ReactionEffects.scale : 2.1)
        self.onDemo?(.sign(kind))
    }

    /// The chat under the camera screen: not the app's green — Telegram's four-colour gradient wallpaper (its points
    /// and falloff, `GradientBackgroundNode`) in Premium's colours made soft and light: a rose top right, lavender, a
    /// periwinkle bottom left, a warm peach bottom right. The square behind the phone runs the same way — pink at its
    /// top right, blue at its bottom left — deep and bright; the screen, pale and warmer, stands apart from it, of a
    /// piece with it. Made once, small: it is all soft.
    private static let wallpaperImage: UIImage? = PaywallPhoneView.gradientImage(points: [
        (0.80, 0.10, 0xf3b5d6),
        (0.35, 0.25, 0xcfc3ff),
        (0.20, 0.90, 0xa9c3ff),
        (0.65, 0.75, 0xffcdb0)
    ], brightness: 1.0)

    /// At night: the same points in Telegram's night colours — pink-violet at the top right, violet, blue at the bottom
    /// left (as the square runs), orange at the bottom right — a fifth as bright, as the night chat shows through the
    /// dark material.
    private static let nightWallpaperImage: UIImage? = PaywallPhoneView.gradientImage(points: [
        (0.80, 0.10, 0xd67cff),
        (0.35, 0.25, 0x7a5eef),
        (0.20, 0.90, 0x598bf6),
        (0.65, 0.75, 0xf38b58)
    ], brightness: 0.2)

    private static func gradientImage(points: [(x: CGFloat, y: CGFloat, rgb: UInt32)], brightness: CGFloat) -> UIImage? {
        let width = 120
        let height = Int((CGFloat(width) * 874.0 / 402.0).rounded())
        let colors = points.map { point -> (CGFloat, CGFloat, CGFloat) in
            (CGFloat((point.rgb >> 16) & 0xff) * brightness, CGFloat((point.rgb >> 8) & 0xff) * brightness, CGFloat(point.rgb & 0xff) * brightness)
        }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for row in 0 ..< height {
            let y = (CGFloat(row) + 0.5) / CGFloat(height)
            for column in 0 ..< width {
                let x = (CGFloat(column) + 0.5) / CGFloat(width)
                var sum: CGFloat = 0.0
                var r: CGFloat = 0.0
                var g: CGFloat = 0.0
                var b: CGFloat = 0.0
                for (index, point) in points.enumerated() {
                    let distance = hypot(x - point.x, y - point.y)
                    let weight = pow(max(0.0, 0.9 - distance), 3.5)
                    sum += weight
                    r += weight * colors[index].0
                    g += weight * colors[index].1
                    b += weight * colors[index].2
                }
                let offset = (row * width + column) * 4
                let scale = sum > 0.0 ? 1.0 / sum : 0.0
                pixels[offset] = UInt8(min(255.0, (r * scale).rounded()))
                pixels[offset + 1] = UInt8(min(255.0, (g * scale).rounded()))
                pixels[offset + 2] = UInt8(min(255.0, (b * scale).rounded()))
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            return nil
        }
        return UIImage(cgImage: image)
    }
}

@available(iOS 17.0, *)
private final class PaywallPhoneGiveTarget {
    private weak var phone: PaywallPhoneView?

    init(_ phone: PaywallPhoneView) {
        self.phone = phone
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let phone = self.phone else {
            link.invalidate()
            return
        }
        phone.stepGive(link)
    }
}

// MARK: - Gradient

/// The square's colours (`PremiumGradientBackgroundComponent`): a radial gradient from the top right corner — pink,
/// violet, blue, deep blue — breathing in and out, 4.5 s each way.
@available(iOS 17.0, *)
final class PaywallGradientView: UIView {
    override class var layerClass: AnyClass {
        return CAGradientLayer.self
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        let gradient = self.layer as! CAGradientLayer
        gradient.type = .radial
        gradient.colors = [UIColor(rgb: 0xe46ace), UIColor(rgb: 0x8878ff), UIColor(rgb: 0x6b93ff), UIColor(rgb: 0x0077ff)].map(\.cgColor)
        gradient.locations = [0.0, 0.3333, 0.6667, 1.0]
        gradient.startPoint = CGPoint(x: 1.0, y: 0.0)
        gradient.endPoint = CGPoint(x: -2.0, y: 3.0)
        let breathe = CABasicAnimation(keyPath: "endPoint")
        breathe.fromValue = NSValue(cgPoint: CGPoint(x: -2.0, y: 3.0))
        breathe.toValue = NSValue(cgPoint: CGPoint(x: -0.5, y: 1.5))
        breathe.duration = 4.5
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .linear)
        gradient.add(breathe, forKey: "breathe")
    }

    required init?(coder: NSCoder) {
        fatalError()
    }
}

// MARK: - Page indicator

/// Which page (`PageIndicatorComponent`): 8 pt dots 18 apart, the current one Premium's violet.
@available(iOS 17.0, *)
final class PaywallPageIndicator: UIView {
    private var dots: [UIView] = []
    private static let active = UIColor(rgb: 0x7169ff)
    private static let inactive = UIColor { traits in
        return traits.userInterfaceStyle == .dark ? UIColor(white: 1.0, alpha: 0.28) : UIColor(rgb: 0xbab9be)
    }
    private(set) var current = 0

    init(count: Int) {
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        for index in 0 ..< count {
            let dot = UIView()
            dot.bounds = CGRect(x: 0.0, y: 0.0, width: 8.0, height: 8.0)
            dot.layer.cornerRadius = 4.0
            dot.backgroundColor = index == 0 ? Self.active : Self.inactive
            self.addSubview(dot)
            self.dots.append(dot)
        }
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override var intrinsicContentSize: CGSize {
        return CGSize(width: 18.0 * CGFloat(self.dots.count), height: 18.0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let total = 18.0 * CGFloat(self.dots.count)
        let left = (self.bounds.width - total) / 2.0
        for (index, dot) in self.dots.enumerated() {
            dot.center = CGPoint(x: left + 9.0 + 18.0 * CGFloat(index), y: self.bounds.midY)
        }
    }

    func setCurrent(_ index: Int, animated: Bool) {
        guard index != self.current else {
            return
        }
        self.current = index
        let apply = {
            for (dotIndex, dot) in self.dots.enumerated() {
                dot.backgroundColor = dotIndex == index ? Self.active : Self.inactive
            }
        }
        if animated {
            UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveLinear, .allowUserInteraction], animations: apply)
        } else {
            apply()
        }
    }
}

// MARK: - Close button

/// The cross (`GlassBarButtonComponent`, `.tintedGlass`): 44 pt of live glass tinted Premium's violet, a white cross on
/// it; it swells under a finger as glass does.
@available(iOS 17.0, *)
final class PaywallCloseButton: UIView {
    private let glass = GlassBackgroundView(tint: UIColor(rgb: 0x7f76f4), interactive: true)
    private let cross = CAShapeLayer()
    var onTap: (() -> Void)?

    init(title: String) {
        super.init(frame: .zero)
        self.overrideUserInterfaceStyle = .light
        self.addSubview(self.glass)
        let path = UIBezierPath()
        let side: CGFloat = 17.0
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: side, y: side))
        path.move(to: CGPoint(x: side, y: 0.0))
        path.addLine(to: CGPoint(x: 0.0, y: side))
        self.cross.path = path.cgPath
        self.cross.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        self.cross.strokeColor = UIColor.white.cgColor
        self.cross.lineWidth = 2.08
        self.cross.lineCap = .round
        self.cross.fillColor = nil
        self.glass.contentView.layer.addSublayer(self.cross)
        self.glass.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
        self.isAccessibilityElement = true
        self.accessibilityLabel = title
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.glass.frame = self.bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.cross.position = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        CATransaction.commit()
    }

    @objc private func tapped() {
        self.onTap?()
    }

    override func accessibilityActivate() -> Bool {
        self.onTap?()
        return true
    }
}

// MARK: - Subscribe button

/// The main button (`ButtonComponent`, `.glass`): a 52 pt capsule of Premium's four colours drifting slowly from side to
/// side, a white shimmer crossing it every 4 s (and along its edge), a fine white rim lighting its top and bottom, a soft
/// shadow under it. Pressed, it swells to 1.05 on a spring and a soft light follows the finger; let go, it springs back
/// with a bounce. Done, its words turn into a tick and what is now so.
@available(iOS 17.0, *)
final class PremiumGlassButton: UIControl {
    private let shadowView = UIView()
    private let capsule = UIView()
    private let strip = CAGradientLayer()
    private let shimmer = CAGradientLayer()
    private let edgeShimmer = CAGradientLayer()
    private let edgeRing = CAShapeLayer()
    private let rimOverlay = CALayer()
    private let rimNormal = CALayer()
    private let highlight = CAGradientLayer()
    private let label = DualVideoMessageTextView()
    private var laidOutSize: CGSize = .zero
    private static let font = UIFont.systemFont(ofSize: 17.0, weight: .semibold)
    /// What is now so, once it is done: a tick and the words.
    private var done: UIView?

    init(title: String) {
        super.init(frame: .zero)
        self.shadowView.isUserInteractionEnabled = false
        self.shadowView.layer.shadowColor = UIColor.black.cgColor
        // (Telegram's: black at 0.18, blurred 64 — as Core Animation blurs, this.)
        self.shadowView.layer.shadowOpacity = 0.12
        self.shadowView.layer.shadowRadius = 22.0
        self.shadowView.layer.shadowOffset = CGSize(width: 0.0, height: 1.0)
        self.addSubview(self.shadowView)

        self.capsule.isUserInteractionEnabled = false
        self.capsule.clipsToBounds = true
        self.capsule.backgroundColor = UIColor(rgb: 0x0077ff)
        self.capsule.layer.borderColor = UIColor(white: 0.0, alpha: 0.1).cgColor
        self.addSubview(self.capsule)

        self.strip.colors = PremiumColors.button.map(\.cgColor)
        self.strip.locations = [0.0, 0.3333, 0.6667, 1.0]
        self.strip.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.strip.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.capsule.layer.addSublayer(self.strip)

        let band = [UIColor(white: 1.0, alpha: 0.0), UIColor(white: 1.0, alpha: 0.5), UIColor(white: 1.0, alpha: 0.0)].map(\.cgColor)
        self.shimmer.colors = band
        self.shimmer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.shimmer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.shimmer.compositingFilter = "overlayBlendMode"
        self.capsule.layer.addSublayer(self.shimmer)
        self.edgeShimmer.colors = [UIColor(white: 1.0, alpha: 0.0), UIColor(white: 1.0, alpha: 0.75), UIColor(white: 1.0, alpha: 0.0)].map(\.cgColor)
        self.edgeShimmer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.edgeShimmer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.edgeRing.fillColor = nil
        self.edgeRing.strokeColor = UIColor.white.cgColor
        self.edgeRing.lineWidth = 2.0
        let edgeHolder = CALayer()
        edgeHolder.mask = self.edgeRing
        edgeHolder.addSublayer(self.edgeShimmer)
        edgeHolder.name = "edge"
        self.capsule.layer.addSublayer(edgeHolder)

        self.rimOverlay.compositingFilter = "overlayBlendMode"
        self.rimOverlay.opacity = 0.75
        self.rimNormal.opacity = 0.17
        self.capsule.layer.addSublayer(self.rimOverlay)
        self.capsule.layer.addSublayer(self.rimNormal)

        self.highlight.type = .radial
        self.highlight.colors = [UIColor(white: 1.0, alpha: 1.0), UIColor(white: 1.0, alpha: 0.0)].map(\.cgColor)
        self.highlight.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.highlight.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.highlight.bounds = CGRect(x: 0.0, y: 0.0, width: 300.0, height: 300.0)
        self.highlight.opacity = 0.0
        self.capsule.layer.addSublayer(self.highlight)

        self.label.text = title
        self.label.font = Self.font
        self.label.textColor = .white
        self.capsule.addSubview(self.label)

        self.isAccessibilityElement = true
        self.accessibilityLabel = title
        self.accessibilityTraits = .button
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        guard bounds.width > 0.0 else {
            return
        }
        let radius = bounds.height / 2.0
        self.shadowView.frame = bounds
        self.shadowView.layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        self.capsule.frame = bounds
        self.capsule.layer.cornerRadius = radius
        self.capsule.layer.borderWidth = 1.0 / max(self.traitCollection.displayScale, 1.0)
        Self.fit(self.label, in: bounds.insetBy(dx: 13.0, dy: 0.0))
        if let done = self.done {
            done.center = CGPoint(x: bounds.midX, y: bounds.midY)
        }
        guard bounds.size != self.laidOutSize else {
            return
        }
        self.laidOutSize = bounds.size
        let width = bounds.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // The colours: a strip 2.4 widths long, its middle drifting between 0.70 and −0.14 of the width.
        self.strip.bounds = CGRect(x: 0.0, y: 0.0, width: width * 2.4, height: bounds.height)
        self.strip.position = CGPoint(x: width * 0.36, y: bounds.midY)
        self.shimmer.bounds = CGRect(x: 0.0, y: 0.0, width: 70.0, height: bounds.height)
        self.shimmer.position = CGPoint(x: -width * 4.0, y: bounds.midY)
        if let edge = self.capsule.layer.sublayers?.first(where: { $0.name == "edge" }) {
            edge.frame = bounds
            self.edgeRing.frame = bounds
            self.edgeRing.path = UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius - 0.5).cgPath
            self.edgeShimmer.bounds = self.shimmer.bounds
            self.edgeShimmer.position = self.shimmer.position
        }
        self.buildRim(in: self.rimOverlay, bounds: bounds)
        self.buildRim(in: self.rimNormal, bounds: bounds)
        CATransaction.commit()

        self.strip.removeAnimation(forKey: "drift")
        let drift = CABasicAnimation(keyPath: "position.x")
        drift.fromValue = width * 0.70
        drift.toValue = -width * 0.14
        drift.duration = 4.5
        drift.autoreverses = true
        drift.repeatCount = .infinity
        drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // (From the middle of its way.)
        drift.timeOffset = 2.25
        self.strip.add(drift, forKey: "drift")
        self.startShimmer()
    }

    /// In the middle of `rect`; words too wide for it are drawn smaller, down to four fifths.
    private static func fit(_ label: DualVideoMessageTextView, in rect: CGRect) {
        let size = label.sizeThatFits(CGSize(width: 10000.0, height: 10000.0))
        let scale = min(1.0, max(0.8, rect.width / max(size.width, 1.0)))
        label.transform = .identity
        label.bounds = CGRect(origin: .zero, size: CGSize(width: min(size.width, rect.width / scale), height: size.height))
        label.center = CGPoint(x: rect.midX, y: rect.midY)
        label.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    /// Fine white lines just inside the edge, fainter the deeper, full along the top and bottom and fading out round the
    /// ends.
    private func buildRim(in holder: CALayer, bounds: CGRect) {
        holder.sublayers?.forEach { $0.removeFromSuperlayer() }
        holder.frame = bounds
        let depths: [CGFloat] = [0.5, 0.83, 1.17, 1.5, 2.0, 3.0, 4.5, 6.0]
        for depth in depths {
            let line = CAShapeLayer()
            let inset = bounds.insetBy(dx: depth, dy: depth)
            line.path = UIBezierPath(roundedRect: inset, cornerRadius: inset.height / 2.0).cgPath
            line.fillColor = nil
            line.strokeColor = UIColor.white.cgColor
            line.lineWidth = 0.42
            let intensity = 0.5 * pow(0.008 / 0.5, (depth - 0.5) / 5.5)
            line.opacity = Float(intensity)
            holder.addSublayer(line)
        }
        let mask = CAGradientLayer()
        mask.frame = bounds
        mask.startPoint = CGPoint(x: 0.0, y: 0.5)
        mask.endPoint = CGPoint(x: 1.0, y: 0.5)
        let cap = bounds.height / 2.0
        var locations: [NSNumber] = []
        var colors: [CGColor] = []
        let steps = 8
        for step in 0 ... steps {
            let x = cap * CGFloat(step) / CGFloat(steps)
            let d = 1.0 - x / cap
            let alpha = pow(max(0.0, 1.0 - d * d).squareRoot(), 3.0)
            locations.append(NSNumber(value: Double(x / bounds.width)))
            colors.append(UIColor(white: 1.0, alpha: alpha).cgColor)
        }
        for step in (0 ... steps).reversed() {
            let x = cap * CGFloat(step) / CGFloat(steps)
            let d = 1.0 - x / cap
            let alpha = pow(max(0.0, 1.0 - d * d).squareRoot(), 3.0)
            locations.append(NSNumber(value: Double((bounds.width - x) / bounds.width)))
            colors.append(UIColor(white: 1.0, alpha: alpha).cgColor)
        }
        mask.locations = locations
        mask.colors = colors
        holder.mask = mask
    }

    /// The shimmer: a soft white band thrown across a track nine widths long every 4 s, easing out — it crosses the
    /// button about 1.2–1.6 s into each run.
    private func startShimmer() {
        let width = self.bounds.width
        for layer in [self.shimmer, self.edgeShimmer] {
            layer.removeAnimation(forKey: "shimmer")
            let run = CABasicAnimation(keyPath: "position.x")
            run.fromValue = -width * 4.0
            run.toValue = width * 5.0
            run.duration = 4.0
            run.repeatCount = .infinity
            run.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(run, forKey: "shimmer")
        }
    }

    // MARK: Touch

    override func beginTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        let point = touch.location(in: self.capsule)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.highlight.position = point
        CATransaction.commit()
        self.fadeHighlight(to: 0.1, duration: 0.12)
        UIView.animate(springDuration: 0.31, bounce: 0.29, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = CGAffineTransform(scaleX: 1.05, y: 1.05)
        }
        return true
    }

    override func continueTracking(_ touch: UITouch, with event: UIEvent?) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.highlight.position = touch.location(in: self.capsule)
        CATransaction.commit()
        return true
    }

    override func endTracking(_ touch: UITouch?, with event: UIEvent?) {
        self.release()
    }

    override func cancelTracking(with event: UIEvent?) {
        self.release()
    }

    private func release() {
        self.fadeHighlight(to: 0.0, duration: 0.22)
        UIView.animate(springDuration: 0.41, bounce: 0.64, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = .identity
        }
    }

    private func fadeHighlight(to opacity: Float, duration: Double) {
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = self.highlight.presentation()?.opacity ?? self.highlight.opacity
        fade.toValue = opacity
        fade.duration = duration
        self.highlight.opacity = opacity
        self.highlight.add(fade, forKey: "fade")
    }

    func setDone(title: String) {
        guard self.done == nil else {
            return
        }
        self.isUserInteractionEnabled = false
        self.accessibilityLabel = title
        let tick = UIImageView(image: UIImage(systemName: "checkmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15.0, weight: .bold)))
        tick.tintColor = .white
        tick.sizeToFit()
        let words = DualVideoMessageTextView()
        words.text = title
        words.font = Self.font
        words.textColor = .white
        words.sizeToFit()
        let gap: CGFloat = 8.0
        let done = UIView()
        done.bounds = CGRect(x: 0.0, y: 0.0, width: tick.bounds.width + gap + words.bounds.width, height: max(tick.bounds.height, words.bounds.height))
        tick.center = CGPoint(x: tick.bounds.width / 2.0, y: done.bounds.midY)
        words.center = CGPoint(x: done.bounds.width - words.bounds.width / 2.0, y: done.bounds.midY)
        done.addSubview(tick)
        done.addSubview(words)
        done.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        let scale = min(1.0, (self.bounds.width - 26.0) / max(done.bounds.width, 1.0))
        done.transform = CGAffineTransform(scaleX: scale, y: scale)
        done.alpha = 0.0
        self.capsule.addSubview(done)
        self.done = done
        UIView.animate(withDuration: 0.22) {
            self.label.alpha = 0.0
            done.alpha = 1.0
        }
        Nudge.add("transform.scale", peak: 0.04, to: self.layer)
    }
}

// MARK: - Hop

/// The live circle's way into the paywall's phone and back, in one motion: from where it is straight on to where it is
/// headed — the camera screen, and the phone's screen deeper in, where it is smaller — shrinking (or growing) all the
/// way, never the other way first: no crouch to push off, no swelling past its size, no drifting out from the screen's
/// middle. Its place and its size go on one spring together (they are where they are at the same moment of the way), a
/// hair past and back as it settles, with the momentum it carries; lifted off the plane on the way — its shadow under
/// it grows and goes as it comes down. Turned back half way, it goes on from where it is, as it moves. Its goal may
/// move (the card rising): it heads for it where it is.
@available(iOS 17.0, *)
final class PaywallHop {
    struct Plane {
        /// The circle's centre (in the reference view).
        var center: CGPoint
        /// Its scale (in the reference view: 1 is its size on the camera screen).
        var scale: CGFloat
    }

    /// Where it is and how it moves, for a hop taking over half way (turned back).
    struct State {
        var center: CGPoint
        var velocity: CGPoint
        /// Its scale (bigger nearer you).
        var height: CGFloat
        var heightVelocity: CGFloat = 0.0
        /// How far off the plane under it it is (0 on it, 1 well up): its shadow.
        var lift: CGFloat = 0.0
    }

    /// The spring its place and size go on: settled in a little over half a second, a hair past and back (~1 %).
    private static let response: CGFloat = 0.52
    private static let damping: CGFloat = 0.82
    /// How far off the plane it gets half way (its shadow).
    private static let peakLift: CGFloat = 0.8

    private weak var view: UIView?
    private weak var reference: UIView?
    private let target: () -> Plane
    private let completion: () -> Void
    /// Touched down (once: all but there, still moving in).
    var onImpact: ((CGFloat) -> Void)?
    /// What it comes down on is where it will stay (the card up): until then it hangs over its place, the phone coming
    /// up under it. (nil: at once.)
    var canTouchDown: (() -> Bool)?

    private var link: CADisplayLink?
    private var lastTime: CFTimeInterval?
    private var elapsed: Double = 0.0
    private var center: CGPoint
    private var velocity: CGPoint = .zero
    private var height: CGFloat
    private var heightVelocity: CGFloat = 0.0
    /// Where it set off from (how far it has come: its shadow, its touchdown).
    private let startCenter: CGPoint
    private let startHeight: CGFloat
    private let startLift: CGFloat
    private var hasTouched = false

    /// - Parameters:
    ///   - view: the circle (its bounds a canvas of its size on the camera screen: its scale is its size).
    ///   - reference: the view its places are in. It may be moved into another view on the way (the phone's screen, as
    ///     it touches down): it is drawn there at the same place.
    ///   - from: where it is.
    ///   - carrying: how it was moving (turned back half way); nil, from rest.
    ///   - target: where it is headed (it may move).
    init(view: UIView, reference: UIView, from: Plane, carrying: State? = nil, target: @escaping () -> Plane, completion: @escaping () -> Void) {
        self.view = view
        self.reference = reference
        self.target = target
        self.completion = completion
        self.center = carrying?.center ?? from.center
        self.height = carrying?.height ?? from.scale
        self.velocity = carrying?.velocity ?? .zero
        self.heightVelocity = carrying?.heightVelocity ?? 0.0
        self.startCenter = self.center
        self.startHeight = self.height
        self.startLift = min(max(carrying?.lift ?? 0.0, 0.0), 1.0)
    }

    deinit {
        self.link?.invalidate()
    }

    /// Where it is now (for a hop that takes over).
    var state: State {
        return State(center: self.center, velocity: self.velocity, height: self.height, heightVelocity: self.heightVelocity, lift: self.lift(self.progress(self.target())))
    }

    func run() {
        self.apply()
        let link = CADisplayLink(target: PaywallHopTarget(self), selector: #selector(PaywallHopTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Stops where it is (without landing).
    func cancel() {
        self.link?.invalidate()
        self.link = nil
    }

    /// How far along its way it is (0 where it set off, 1 there): by its size, or — the two planes about as deep — by
    /// its place.
    private func progress(_ goal: Plane) -> CGFloat {
        let sizeWay = goal.scale - self.startHeight
        if abs(sizeWay) > 0.05 * max(goal.scale, 0.01) {
            return (self.height - self.startHeight) / sizeWay
        }
        let total = hypot(goal.center.x - self.startCenter.x, goal.center.y - self.startCenter.y)
        guard total > 1.0 else {
            return 1.0
        }
        return 1.0 - hypot(goal.center.x - self.center.x, goal.center.y - self.center.y) / total
    }

    /// Off the plane: up as it leaves (or as high as it was carried), most half way, down as it arrives.
    private func lift(_ progress: CGFloat) -> CGFloat {
        let u = min(max(progress, 0.0), 1.0)
        return min(1.0, self.startLift * (1.0 - u) + Self.peakLift * sin(.pi * u))
    }

    fileprivate func tick(_ link: CADisplayLink) {
        guard self.view != nil else {
            self.cancel()
            return
        }
        let time = link.targetTimestamp
        let dt = min(max(time - (self.lastTime ?? time - 1.0 / 120.0), 0.0), 1.0 / 30.0)
        self.lastTime = time
        let steps = 4
        for _ in 0 ..< steps {
            self.step(dt / Double(steps))
        }
        let goal = self.target()
        if !self.hasTouched, self.progress(goal) >= 0.97, self.canTouchDown?() ?? true || self.elapsed > 1.2 {
            self.hasTouched = true
            self.onImpact?(1.0)
        }
        self.apply()
        self.finishIfSettled()
    }

    private func step(_ dt: Double) {
        self.elapsed += dt
        let h = CGFloat(dt)
        let goal = self.target()
        let omega = 2.0 * .pi / Self.response
        let k = omega * omega
        let c = 2.0 * Self.damping * omega
        self.velocity.x += (-k * (self.center.x - goal.center.x) - c * self.velocity.x) * h
        self.velocity.y += (-k * (self.center.y - goal.center.y) - c * self.velocity.y) * h
        self.center.x += self.velocity.x * h
        self.center.y += self.velocity.y * h
        self.heightVelocity += (-k * (self.height - goal.scale) - c * self.heightVelocity) * h
        self.height += self.heightVelocity * h
    }

    private func finishIfSettled() {
        guard self.link != nil else {
            return
        }
        let goal = self.target()
        let distance = hypot(self.center.x - goal.center.x, self.center.y - goal.center.y)
        let speed = hypot(self.velocity.x, self.velocity.y)
        let isStill = distance < 0.4 && speed < 8.0 && abs(self.height - goal.scale) < 0.001 * goal.scale && abs(self.heightVelocity) < 0.01 * goal.scale
        if isStill && (self.canTouchDown?() ?? true) || self.elapsed > 2.0 {
            self.finish()
        }
    }

    private func finish() {
        self.cancel()
        let goal = self.target()
        if !self.hasTouched {
            self.hasTouched = true
            self.onImpact?(1.0)
        }
        self.center = goal.center
        self.velocity = .zero
        self.height = goal.scale
        self.heightVelocity = 0.0
        self.apply()
        self.completion()
    }

    /// The view where it is now, in whichever view it is in, and its shadow on the plane under it.
    private func apply() {
        guard let view = self.view, let reference = self.reference, view.superview != nil else {
            return
        }
        Self.draw(view, reference: reference, center: self.center, scale: self.height, lift: self.lift(self.progress(self.target())))
    }

    /// `view` at `center` (in `reference`), `scale` big — in whichever view it is in (scaled as that one is against the
    /// reference) — `lift` off the plane under it (0 on it, 1 well up): its shadow there, softer and further down the
    /// higher it is. (The carry between phones draws so too.)
    static func draw(_ view: UIView, reference: UIView, center: CGPoint, scale: CGFloat, lift: CGFloat) {
        guard let superview = view.superview else {
            return
        }
        var units: CGFloat = 1.0
        var position = center
        if superview !== reference {
            position = superview.convert(center, from: reference)
            let a = superview.convert(CGPoint.zero, from: reference)
            let b = superview.convert(CGPoint(x: 100.0, y: 0.0), from: reference)
            units = max(hypot(b.x - a.x, b.y - a.y) / 100.0, 0.01)
        }
        let drawn = max(scale * units, 0.01)
        let lift = min(max(lift, 0.0), 1.2)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        view.center = position
        view.transform = CGAffineTransform(scaleX: drawn, y: drawn)
        if lift > 0.001 {
            // (The shadow in its shape as it is now: it morphs on the way.)
            (view as? PaywallLiveCircle)?.updateShadowShape()
        }
        view.layer.shadowOpacity = Float(0.36 * pow(min(lift, 1.0), 0.7))
        // (One blur all the way, in the reference view's points: only its strength and how far down it is change.)
        view.layer.shadowRadius = 14.0 * units / drawn
        // (On the plane under it, a little lower, as the light is from above.)
        view.layer.shadowOffset = CGSize(width: 0.0, height: (3.0 + 16.0 * lift) * units / drawn)
        CATransaction.commit()
    }
}

@available(iOS 17.0, *)
private final class PaywallHopTarget {
    private weak var hop: PaywallHop?

    init(_ hop: PaywallHop) {
        self.hop = hop
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let hop = self.hop else {
            link.invalidate()
            return
        }
        hop.tick(link)
    }
}

/// A small deterministic random source (what is behind the phone comes out the same way each time).
@available(iOS 17.0, *)
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed &+ 0x9e3779b97f4a7c15
    }

    mutating func next() -> UInt64 {
        self.state &+= 0x9e3779b97f4a7c15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}
