import UIKit

/// The screen's brightness, raised to light a face for the front camera and given back after — eased there over a
/// moment, never jumped (Telegram's `updateScreenBrightness`: 0.2 s, back on a stop, a cancel, a flip to the back).
@available(iOS 17.0, *)
final class ScreenBrightness {
    private static let duration = 0.25

    /// What it was before it was raised (nil: not raised).
    private var original: CGFloat?
    private var run: (start: CFTimeInterval, from: CGFloat, to: CGFloat)?
    private var link: CADisplayLink?
    private weak var screen: UIScreen?

    deinit {
        self.link?.invalidate()
        // (Gone without being given back: at once.)
        if let original = self.original {
            self.screen?.brightness = original
        }
    }

    /// Up to `level`, remembering what it was the first time.
    func raise(to level: CGFloat, on screen: UIScreen) {
        if self.original == nil {
            self.original = screen.brightness
        }
        self.screen = screen
        self.animate(to: level)
    }

    /// Back to what it was, if it was raised.
    func restore() {
        guard let original = self.original else {
            return
        }
        self.original = nil
        self.animate(to: original)
    }

    private func animate(to level: CGFloat) {
        guard let screen = self.screen, abs(screen.brightness - level) > 0.001 else {
            return
        }
        self.run = (CACurrentMediaTime(), screen.brightness, level)
        if self.link == nil {
            let link = CADisplayLink(target: ScreenBrightnessTarget(self), selector: #selector(ScreenBrightnessTarget.tick))
            link.add(to: .main, forMode: .common)
            self.link = link
        }
    }

    fileprivate func tick() {
        guard let run = self.run, let screen = self.screen else {
            self.link?.invalidate()
            self.link = nil
            return
        }
        let t = min(max((CACurrentMediaTime() - run.start) / Self.duration, 0.0), 1.0)
        let eased = t * t * (3.0 - 2.0 * t)
        screen.brightness = run.from + (run.to - run.from) * CGFloat(eased)
        if t >= 1.0 {
            self.run = nil
            self.link?.invalidate()
            self.link = nil
        }
    }
}

@available(iOS 17.0, *)
private final class ScreenBrightnessTarget {
    weak var brightness: ScreenBrightness?

    init(_ brightness: ScreenBrightness) {
        self.brightness = brightness
    }

    @objc func tick(_ link: CADisplayLink) {
        if let brightness = self.brightness {
            brightness.tick()
        } else {
            link.invalidate()
        }
    }
}

/// The front camera's light: the screen itself lights the face, as Telegram's front flash does — white all round the
/// circle (a touch warm, kind to skin), softer right round it, so the circle sits in a glow. It blooms out from under the
/// circle and draws back into it; how strong it is follows the flash's level.
@available(iOS 17.0, *)
final class FrontLightView: UIView {
    private let light = CAGradientLayer()
    /// The light's reach: a soft-edged disc round the circle, grown out to the screen's corners (its mask).
    private let reach = CAGradientLayer()
    private static let color = UIColor(red: 1.0, green: 0.975, blue: 0.93, alpha: 1.0)

    /// The circle it is round, in this view.
    var circle: CGRect = .zero {
        didSet {
            self.setNeedsLayout()
        }
    }
    private(set) var isShown = false
    private var level: CGFloat = 1.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.light.type = .radial
        self.light.opacity = 0.0
        self.layer.addSublayer(self.light)
        self.reach.type = .radial
        self.reach.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        self.reach.locations = [0.0, 0.84, 1.0]
        self.reach.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.reach.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.light.mask = self.reach
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// From the circle's middle to the farthest corner, and a little more (the reach's soft edge).
    private var radius: CGFloat {
        let center = CGPoint(x: self.circle.midX, y: self.circle.midY)
        let corners = [CGPoint.zero, CGPoint(x: self.bounds.width, y: 0.0), CGPoint(x: 0.0, y: self.bounds.height), CGPoint(x: self.bounds.width, y: self.bounds.height)]
        return (corners.map { hypot($0.x - center.x, $0.y - center.y) }.max() ?? 1.0) * 1.08
    }

    /// The reach's scale that keeps the light just round the circle (folded away).
    private var foldedScale: CGFloat {
        return max(self.circle.width / 2.0 * 0.96 / self.radius, 0.01)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        guard bounds.width > 0.0, self.circle.width > 0.0 else {
            return
        }
        let center = CGPoint(x: self.circle.midX, y: self.circle.midY)
        let radius = self.radius
        let circleRadius = self.circle.width / 2.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.light.frame = bounds
        // Round (a radial gradient's ends are per axis): from the circle's middle out to `radius` either way.
        self.light.startPoint = CGPoint(x: center.x / bounds.width, y: center.y / bounds.height)
        self.light.endPoint = CGPoint(x: (center.x + radius) / bounds.width, y: (center.y + radius) / bounds.height)
        self.updateColors(circleRadius: circleRadius, radius: radius)
        self.reach.bounds = CGRect(x: 0.0, y: 0.0, width: radius * 2.0, height: radius * 2.0)
        self.reach.position = center
        if self.reach.animation(forKey: "transform") == nil {
            let scale = self.isShown ? 1.0 : self.foldedScale
            self.reach.transform = CATransform3DMakeScale(scale, scale, 1.0)
        }
        CATransaction.commit()
    }

    /// Softer right round the circle (a glow it sits in), full white further out; all of it as strong as the level.
    private func updateColors(circleRadius: CGFloat, radius: CGFloat) {
        let soft = 0.45 + 0.25 * self.level
        self.light.colors = [Self.color.withAlphaComponent(soft).cgColor, Self.color.withAlphaComponent(soft).cgColor, Self.color.cgColor, Self.color.cgColor]
        self.light.locations = [0.0, NSNumber(value: Double(circleRadius / radius)), NSNumber(value: Double(min(circleRadius * 1.6 / radius, 0.95))), 1.0]
    }

    /// Out from under the circle (a bloom with a soft edge, quick and easing out), or back into it.
    func setShown(_ shown: Bool, animated: Bool) {
        guard shown != self.isShown else {
            return
        }
        self.isShown = shown
        let to = shown ? 1.0 : self.foldedScale
        let opacity = shown ? Float(self.opacity(for: self.level)) : 0.0
        guard animated else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.reach.transform = CATransform3DMakeScale(to, to, 1.0)
            self.light.opacity = opacity
            CATransaction.commit()
            return
        }
        let shownScale = (self.reach.presentation()?.value(forKeyPath: "transform.scale.x") as? CGFloat) ?? (shown ? self.foldedScale : 1.0)
        let shownOpacity = self.light.presentation()?.opacity ?? self.light.opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.reach.transform = CATransform3DMakeScale(to, to, 1.0)
        self.light.opacity = opacity
        CATransaction.commit()
        let grow = CASpringAnimation(perceptualDuration: shown ? 0.55 : 0.4, bounce: 0.0)
        grow.keyPath = "transform.scale"
        grow.fromValue = shownScale
        grow.toValue = to
        grow.duration = grow.settlingDuration
        self.reach.add(grow, forKey: "transform")
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = shownOpacity
        fade.toValue = opacity
        // In quickly as it blooms; out once it has nearly drawn back in.
        fade.duration = shown ? 0.18 : 0.34
        fade.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeIn)
        self.light.add(fade, forKey: "opacity")
    }

    /// How strong: the light's opacity and its glow round the circle (live, as a finger sets it).
    func setLevel(_ level: CGFloat) {
        self.level = min(max(level, 0.0), 1.0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if self.isShown {
            self.light.opacity = Float(self.opacity(for: self.level))
        }
        if self.circle.width > 0.0 {
            self.updateColors(circleRadius: self.circle.width / 2.0, radius: self.radius)
        }
        CATransaction.commit()
    }

    private func opacity(for level: CGFloat) -> CGFloat {
        return 0.4 + 0.6 * level
    }
}

/// How strong the flash is, set as the iPhone's flashlight is in Control Center: held, the flash's island stretches up
/// into a tall capsule — the same glass — and this is the light in it, under its bolt, filled from its bottom up to the
/// level. A finger slides the level from where it took it (it never jumps to the finger); let go, the island settles
/// back round.
@available(iOS 17.0, *)
final class FlashLevelFill: UIView {
    /// The light: white up top, a touch warmer low down (a view: its frame goes with the island's spring).
    private let light = FlashGradientView()
    /// `minimum`…1 (off is the island's tap, not this).
    private(set) var level: CGFloat
    /// The light in it up to the level, or none (drained to its bottom): set inside an animation, it pours in or drains
    /// with it.
    var isFilled = false {
        didSet {
            self.setNeedsLayout()
        }
    }
    private var tickedStep: Int
    private let feedback = UISelectionFeedbackGenerator()
    static let minimum: CGFloat = 0.12
    /// The island's height while it is stretched.
    static let height: CGFloat = 160.0
    /// Glass between the light and the island's edge.
    static let inset: CGFloat = 3.0

    init(level: CGFloat) {
        self.level = min(max(level, Self.minimum), 1.0)
        self.tickedStep = Int((self.level * 10.0).rounded())
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.clipsToBounds = true
        self.light.gradient.colors = [UIColor(red: 1.0, green: 1.0, blue: 0.97, alpha: 0.96).cgColor, UIColor(red: 1.0, green: 0.95, blue: 0.78, alpha: 0.96).cgColor]
        self.addSubview(self.light)
        self.feedback.prepare()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.layer.cornerRadius = self.bounds.width / 2.0
        self.layoutLight()
    }

    private func layoutLight() {
        let size = self.bounds.size
        // At the least, the island's round end; full, all of it.
        let height = self.isFilled ? min(size.width + max(size.height - size.width, 0.0) * self.level, size.height) : 0.0
        self.light.frame = CGRect(x: 0.0, y: size.height - height, width: size.width, height: height)
    }

    /// To `level` (held within its range), the light following at once; a light tick at each tenth.
    func setLevel(_ level: CGFloat) {
        let level = min(max(level, Self.minimum), 1.0)
        guard abs(level - self.level) > 0.0005 else {
            return
        }
        self.level = level
        UIView.performWithoutAnimation {
            self.layoutLight()
        }
        let step = Int((level * 10.0).rounded())
        if step != self.tickedStep {
            self.tickedStep = step
            self.feedback.selectionChanged()
        }
    }
}

@available(iOS 17.0, *)
private final class FlashGradientView: UIView {
    override class var layerClass: AnyClass {
        return CAGradientLayer.self
    }

    var gradient: CAGradientLayer {
        return self.layer as! CAGradientLayer
    }
}
