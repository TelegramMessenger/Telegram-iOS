import UIKit
import AppBundle
import DualRoundVideoModel

/// The screen's colours by day (the Figma's) and at night (the app's dark theme's), as the view showing them is light or
/// dark (`DualVideoMessageCameraController.isNight`).
@available(iOS 17.0, *)
enum DualVideoMessageColors {
    private static let nightAccent = UIColor(red: 62.0 / 255.0, green: 136.0 / 255.0, blue: 247.0 / 255.0, alpha: 1.0)

    static let accent = UIColor.themed(day: UIColor(red: 0.0, green: 122.0 / 255.0, blue: 1.0, alpha: 1.0), night: nightAccent)
    /// Icons and words on the panels.
    static let primaryText = UIColor.themed(day: UIColor(white: 0x40 / 255.0, alpha: 1.0), night: .white)
    /// Figma "Rec" dot (#FF2D55; #EB5545 at night).
    static let recordDot = UIColor.themed(day: UIColor(red: 1.0, green: 45.0 / 255.0, blue: 85.0 / 255.0, alpha: 1.0), night: UIColor(red: 235.0 / 255.0, green: 85.0 / 255.0, blue: 69.0 / 255.0, alpha: 1.0))
    /// Record button halo blobs (#0A84FF at 20%; at night the accent's).
    static let halo = UIColor.themed(day: UIColor(red: 10.0 / 255.0, green: 132.0 / 255.0, blue: 1.0, alpha: 1.0), night: nightAccent)
    /// Tooltip bubble (rgba(29, 29, 29, 0.74)) and its NEW badge (#0078FD).
    static let tooltip = UIColor(red: 29.0 / 255.0, green: 29.0 / 255.0, blue: 29.0 / 255.0, alpha: 0.74)
    static let badge = UIColor(red: 0.0, green: 120.0 / 255.0, blue: 253.0 / 255.0, alpha: 1.0)
    /// The circle's own controls (the zoom's lenses, the masks, reactions): white icons, the current one (or one
    /// that is on) yellow — softer than the Camera app's, over a picture — on a dark glass disc.
    static let dialWhite = UIColor(white: 1.0, alpha: 0.9)
    static let dialCurrent = UIColor(red: 1.0, green: 0.86, blue: 0.32, alpha: 1.0)
    static let dialGlass = UIColor(white: 0.0, alpha: 0.42)
}

extension UIColor {
    /// One colour for the day theme and one for the night theme, as the view showing it is light or dark.
    static func themed(day: UIColor, night: UIColor) -> UIColor {
        return UIColor { traits in
            return traits.isNight ? night : day
        }
    }
}

extension UITraitCollection {
    var isNight: Bool {
        return self.userInterfaceStyle == .dark
    }
}

@available(iOS 17.0, *)
extension UIView {
    /// `color` as this view shows it now. Layers take plain colours: what is put on them is put again when the view turns
    /// light or dark (`themeTraits`).
    func themed(_ color: UIColor) -> CGColor {
        return color.resolvedColor(with: self.traitCollection).cgColor
    }

    /// The traits a view watches to colour again what it has put on layers or drawn into pictures.
    static let themeTraits: [UITrait] = [UITraitUserInterfaceStyle.self]
}

/// Vector glyphs from the Figma file, as paths (crisp at any scale, tintable).
@available(iOS 17.0, *)
enum DualVideoMessageIcons {
    /// SF Symbols in the camera screen's one icon style: lines of ~1.6 pt, as the Telegram icons (flip, dual,
    /// continue, lock: 30 pt, 1.66 pt lines) have — regular at 20 pt (measured: 1.6 pt).
    static let symbolConfiguration = UIImage.SymbolConfiguration(pointSize: 20.0, weight: .regular)
    /// The same lines for outlines drawn by hand (the shapes).
    static let lineWidth: CGFloat = 1.66

    /// One of the prototype's glyphs (VideoMessage, FlipCamera, Unlocked, ChevronLeft, ChevronSmall), from the app's
    /// asset catalog (`TelegramUI/Images.xcassets/Camera/DualVideoMessage`); the module's own bundle has none.
    static func glyph(_ name: String) -> UIImage? {
        return UIImage(bundleImageName: "Camera/DualVideoMessage/\(name)")
    }

    /// The stop: a square rounded softly, more than the SF symbol's (a template image).
    static func stopSquare() -> UIImage {
        let side: CGFloat = 18.0
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { _ in
            UIBezierPath(roundedRect: CGRect(x: 0.0, y: 0.0, width: side, height: side), cornerRadius: 4.5).fill()
        }.withRenderingMode(.alwaysTemplate)
    }

    /// The record button's two halo blobs (Figma "Vector", 102.6 × 108.9 and 101.7 × 107.1).
    static func haloBlob(_ index: Int) -> UIBezierPath {
        let path = UIBezierPath()
        if index == 0 {
            path.move(to: CGPoint(x: 87.7976, y: 11.4416))
            path.addCurve(to: CGPoint(x: 102.149, y: 47.9396), controlPoint1: CGPoint(x: 96.9988, y: 20.3084), controlPoint2: CGPoint(x: 100.844, y: 34.3302))
            path.addCurve(to: CGPoint(x: 96.0375, y: 84.85), controlPoint1: CGPoint(x: 103.453, y: 61.549), controlPoint2: CGPoint(x: 102.08, y: 74.6773))
            path.addCurve(to: CGPoint(x: 67.4038, y: 106.02), controlPoint1: CGPoint(x: 89.9262, y: 95.0228), controlPoint2: CGPoint(x: 79.077, y: 102.309))
            path.addCurve(to: CGPoint(x: 31.7661, y: 106.158), controlPoint1: CGPoint(x: 55.6619, y: 109.732), controlPoint2: CGPoint(x: 43.1647, y: 109.938))
            path.addCurve(to: CGPoint(x: 4.64304, y: 84.5751), controlPoint1: CGPoint(x: 20.2989, y: 102.446), controlPoint2: CGPoint(x: 9.99898, y: 94.7478))
            path.addCurve(to: CGPoint(x: 1.34707, y: 49.7955), controlPoint1: CGPoint(x: -0.644246, y: 74.4024), controlPoint2: CGPoint(x: -0.918907, y: 61.824))
            path.addCurve(to: CGPoint(x: 16.8656, y: 17.284), controlPoint1: CGPoint(x: 3.61305, y: 37.7669), controlPoint2: CGPoint(x: 8.41967, y: 26.2883))
            path.addCurve(to: CGPoint(x: 50.7866, y: 0.306629), controlPoint1: CGPoint(x: 25.3115, y: 8.27983), controlPoint2: CGPoint(x: 37.4654, y: 1.75005))
            path.addCurve(to: CGPoint(x: 87.7976, y: 11.4416), controlPoint1: CGPoint(x: 64.0391, y: -1.1368), controlPoint2: CGPoint(x: 78.5963, y: 2.50613))
        } else {
            path.move(to: CGPoint(x: 82.4463, y: 12.9378))
            path.addCurve(to: CGPoint(x: 101.37, y: 43.1014), controlPoint1: CGPoint(x: 92.1931, y: 20.7955), controlPoint2: CGPoint(x: 99.7248, y: 31.5682))
            path.addCurve(to: CGPoint(x: 92.5096, y: 78.5245), controlPoint1: CGPoint(x: 102.953, y: 54.6345), controlPoint2: CGPoint(x: 98.6489, y: 66.8647))
            path.addCurve(to: CGPoint(x: 67.7627, y: 105.203), controlPoint1: CGPoint(x: 86.3703, y: 90.121), controlPoint2: CGPoint(x: 78.3956, y: 101.211))
            path.addCurve(to: CGPoint(x: 31.56, y: 101.274), controlPoint1: CGPoint(x: 57.0664, y: 109.258), controlPoint2: CGPoint(x: 43.7752, y: 106.28))
            path.addCurve(to: CGPoint(x: 3.45859, y: 79.5384), controlPoint1: CGPoint(x: 19.408, y: 96.3312), controlPoint2: CGPoint(x: 8.39532, y: 89.3606))
            path.addCurve(to: CGPoint(x: 2.00289, y: 44.6222), controlPoint1: CGPoint(x: -1.47814, y: 69.7163), controlPoint2: CGPoint(x: -0.338896, y: 56.9791))
            path.addCurve(to: CGPoint(x: 15.9903, y: 12.1774), controlPoint1: CGPoint(x: 4.40796, y: 32.2653), controlPoint2: CGPoint(x: 8.01557, y: 20.352))
            path.addCurve(to: CGPoint(x: 48.5221, y: 0.0105778), controlPoint1: CGPoint(x: 23.965, y: 4.06618), controlPoint2: CGPoint(x: 36.3701, y: -0.242897))
            path.addCurve(to: CGPoint(x: 82.4463, y: 12.9378), controlPoint1: CGPoint(x: 60.7373, y: 0.264053), controlPoint2: CGPoint(x: 72.6994, y: 5.14345))
        }
        path.close()
        return path
    }

    static func image(_ path: UIBezierPath, size: CGSize, color: UIColor, traitCollection: UITraitCollection) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = traitCollection.displayScale
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            color.resolvedColor(with: traitCollection).setFill()
            path.fill()
        }
    }
}

@available(iOS 17.0, *)
class HighlightableButton: UIButton {
    /// Pressed: this much smaller and dimmer (a glass button leaves it to its glass, which answers the touch).
    var pressedScale: CGFloat = 0.86
    var pressedAlpha: CGFloat = 0.7

    override var isHighlighted: Bool {
        didSet {
            guard self.pressedScale != 1.0 || self.pressedAlpha != 1.0 else {
                return
            }
            // Interruptible: rapid taps must never be swallowed by a running animation.
            UIView.animate(springDuration: self.isHighlighted ? 0.16 : 0.3, bounce: self.isHighlighted ? 0.0 : 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.transform = self.isHighlighted ? CGAffineTransform(scaleX: self.pressedScale, y: self.pressedScale) : .identity
                self.alpha = self.isHighlighted ? self.pressedAlpha : 1.0
            }
        }
    }

    convenience init(image: String, tint: UIColor = DualVideoMessageColors.primaryText) {
        self.init(type: .custom)
        self.setImage(DualVideoMessageIcons.glyph(image)?.withRenderingMode(.alwaysTemplate), for: .normal)
        self.tintColor = tint
    }
}

// MARK: - Record button

/// Big blue 90pt button from Figma (40pt layout slot), with Telegram's two slowly turning halo blobs behind it.
/// After recording it condenses into the 37 × 33 send capsule with the paper plane.
/// A nudge: struck from rest, a layer swings out to `peak` (in its key path's units: radians, scale…) and springs
/// back, settled in ~0.5 s — the motion of a tap or a snap. Not a jump to an offset and a spring back from it: it
/// starts where the layer is, moving. Additive: it adds to whatever else the layer does, and nudges in a row add up.
@available(iOS 17.0, *)
enum Nudge {
    static func add(_ keyPath: String, peak: CGFloat, to layer: CALayer, stiffness: Double = 320.0, damping: Double = 22.0, delay: Double = 0.0) {
        // e^(−decay·t)·sin(damped·t), scaled so that its first peak is `peak`.
        let decay = damping / 2.0
        let damped = (stiffness - decay * decay).squareRoot()
        let peakTime = atan(damped / decay) / damped
        let unit = exp(-decay * peakTime) * sin(damped * peakTime)
        let duration = log(250.0) / decay
        let steps = Int(duration * 120.0)
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = (0 ... steps).map { step -> Double in
            let t = duration * Double(step) / Double(steps)
            return step == steps ? 0.0 : Double(peak) * exp(-decay * t) * sin(damped * t) / unit
        }
        animation.duration = duration
        animation.isAdditive = true
        if delay > 0.0 {
            // (It starts from nothing: nothing shows before it begins.)
            animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        }
        layer.add(animation, forKey: nil)
    }

    /// The same for a view with live Liquid Glass in it, on UIKit's springs (Core Animation's additive nudge on glass, or
    /// on what holds it, turns the glass flat grey while it runs): out to `scale` and `rotation` on its transform as it
    /// is, at once, and back with a little give.
    static func glass(_ view: UIView, scale: CGFloat = 0.0, rotation: CGFloat = 0.0, bounce: CGFloat = 0.4) {
        let base = view.transform
        let options: UIView.AnimationOptions = [.allowUserInteraction, .beginFromCurrentState]
        UIView.animate(springDuration: 0.12, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: options) {
            view.transform = base.scaledBy(x: 1.0 + scale, y: 1.0 + scale).rotated(by: rotation)
        } completion: { _ in
            UIView.animate(springDuration: 0.45, bounce: bounce, initialSpringVelocity: 0.0, delay: 0.0, options: options) {
                view.transform = base
            }
        }
    }
}

@available(iOS 17.0, *)
final class RecordButtonView: UIView {
    private let haloView = UIView()
    private let blobs = [CAShapeLayer(), CAShapeLayer()]
    private let circleView = UIView()
    private let iconView = UIImageView()
    /// While the recording is locked: the paper plane, turning into three wave lines while you speak and back (the
    /// send button's face from the Speech To Text project).
    private var face: SendWaveView?
    private var isSendIcon = false
    private var isSendButton = false

    /// Size of the send capsule (Figma: 34 × 30 frame, drawn 37 × 33).
    static let sendSize = CGSize(width: 37.0, height: 33.0)
    /// The plane on the big button (as in Speech To Text), and on the small capsule: the same glyph, there as large as
    /// on Telegram's own send button in the composer.
    private static let faceScale: CGFloat = 1.4
    static let capsulePlaneScale: CGFloat = 1.0
    private static let faceSide: CGFloat = 72.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false

        self.addSubview(self.haloView)
        for (index, blob) in self.blobs.enumerated() {
            blob.path = DualVideoMessageIcons.haloBlob(index).cgPath
            blob.bounds = index == 0 ? CGRect(x: 0.0, y: 0.0, width: 102.6, height: 108.9) : CGRect(x: 0.0, y: 0.0, width: 101.7, height: 107.1)
            self.haloView.layer.addSublayer(blob)
        }
        self.updateHaloColor()
        self.registerForTraitChanges(UIView.themeTraits) { (self: RecordButtonView, _) in
            self.updateHaloColor()
        }

        self.circleView.backgroundColor = DualVideoMessageColors.accent
        self.circleView.layer.cornerCurve = .continuous
        self.addSubview(self.circleView)

        self.iconView.image = DualVideoMessageIcons.glyph("VideoMessage")?.withRenderingMode(.alwaysTemplate)
        self.iconView.tintColor = .white
        self.iconView.contentMode = .center
        self.addSubview(self.iconView)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    private func updateHaloColor() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for blob in self.blobs {
            blob.fillColor = self.themed(DualVideoMessageColors.halo.withAlphaComponent(0.2))
        }
        CATransaction.commit()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        // Figma: the 90pt circle sits at (-25, -25) in the 40pt slot; the blobs overhang it a little,
        // the first one turned upside down.
        self.haloView.bounds = CGRect(x: 0.0, y: 0.0, width: 90.0, height: 90.0)
        self.haloView.center = center
        self.blobs[0].position = CGPoint(x: -6.3 + 51.3, y: -9.0 + 54.45)
        self.blobs[0].setAffineTransform(CGAffineTransform(rotationAngle: .pi))
        self.blobs[1].position = CGPoint(x: -6.3 + 50.85, y: -8.1 + 53.55)
        if !self.isSendButton {
            self.circleView.bounds = CGRect(x: 0.0, y: 0.0, width: 90.0, height: 90.0)
            self.circleView.layer.cornerRadius = 45.0
        }
        self.circleView.center = center
        self.iconView.bounds = CGRect(x: 0.0, y: 0.0, width: 37.0, height: 33.0)
        self.iconView.center = center
        if let face = self.face {
            face.bounds = CGRect(x: 0.0, y: 0.0, width: Self.faceSide, height: Self.faceSide)
            face.center = center
        }
    }

    /// The face comes onto the button resting on the plane, growing in; the lines come out of it once a voice is heard.
    /// `scale`: it takes over from the plane on the button at that size (the same picture) and grows from there.
    private func installFace(growingFrom scale: CGFloat? = nil) {
        let face = SendWaveView(frame: CGRect(x: 0.0, y: 0.0, width: Self.faceSide, height: Self.faceSide), scale: Self.faceScale)
        face.update(size: face.bounds.size, color: .white, icon: PaperPlane.image(scale: Self.faceScale, color: .white), iconCenter: CGPoint(x: Self.faceSide / 2.0, y: Self.faceSide / 2.0))
        face.startOnGlyph()
        self.face?.removeFromSuperview()
        self.face = face
        self.addSubview(face)
        self.setNeedsLayout()
        self.layoutIfNeeded()
        if let scale {
            // (No crossfade between two planes of different sizes: it is the one shown, from the same size.)
            face.transform = CGAffineTransform(scaleX: scale, y: scale)
            self.iconView.alpha = 0.0
            UIView.animate(springDuration: 0.38, bounce: 0.1, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
                face.transform = .identity
            }
            return
        }
        face.alpha = 0.0
        face.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
        UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
            face.alpha = 1.0
            self.iconView.alpha = 0.0
        }
        UIView.animate(springDuration: 0.5, bounce: 0.12, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
            face.transform = .identity
        }
    }

    /// The halo blobs turn slowly against each other and breathe (render-server driven, no main-thread work).
    /// A real audio level would modulate them the way Telegram's record button blobs follow the voice.
    func startBreathing() {
        guard self.blobs[0].animation(forKey: "turn") == nil else {
            return
        }
        for (index, blob) in self.blobs.enumerated() {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.byValue = (index == 0 ? 1.0 : -1.0) * 2.0 * CGFloat.pi
            turn.duration = index == 0 ? 7.0 : 9.0
            turn.repeatCount = .infinity
            turn.isAdditive = true
            blob.add(turn, forKey: "turn")
        }
        // (On top of its scale, not instead of it: the voice swells the halo too, see `setLevel`.)
        let breathe = CABasicAnimation(keyPath: "transform.scale")
        breathe.fromValue = 0.0
        breathe.toValue = 0.06
        breathe.isAdditive = true
        breathe.duration = 0.9
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        self.haloView.layer.add(breathe, forKey: "breathing")
    }

    func stopBreathing() {
        self.haloView.layer.removeAnimation(forKey: "breathing")
        for blob in self.blobs {
            blob.removeAnimation(forKey: "turn")
        }
    }

    /// The voice's loudness (0…1): the plane turns into wave lines that follow it, and the halo breathes with it, as
    /// Telegram's record button blobs follow the voice.
    func setLevel(_ level: CGFloat) {
        self.face?.setLevel(level)
        let scale = 1.0 + 0.12 * max(0.0, min(1.0, level))
        UIView.animate(springDuration: 0.25, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.haloView.transform = CGAffineTransform(scaleX: scale, y: scale)
        }
    }

    /// After recording: the big button falls into the send capsule — shrinking with its momentum, landing with a
    /// careful bounce, squashing a touch as it lands — its plane (the lines settling into it first) shrinking with it
    /// into the capsule's, the same glyph half as large. (The caller moves it into place.)
    func morphToSendButton() {
        self.isSendIcon = true
        self.isSendButton = true
        let plane = PaperPlane.image(scale: Self.capsulePlaneScale, color: .white)
        if let face = self.face {
            face.setListening(false)
            UIView.animate(springDuration: 0.44, bounce: 0.22, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                let scale = Self.capsulePlaneScale / Self.faceScale
                face.transform = CGAffineTransform(scaleX: scale, y: scale)
            } completion: { _ in
                // Settled: the capsule's own plane (the same picture) takes over.
                self.iconView.image = plane
                self.iconView.alpha = 1.0
                if self.face === face {
                    self.face = nil
                }
                face.removeFromSuperview()
            }
        } else {
            UIView.transition(with: self.iconView, duration: 0.16, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                self.iconView.image = plane
                self.iconView.alpha = 1.0
            }
        }
        UIView.animate(springDuration: 0.44, bounce: 0.22, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.circleView.bounds = CGRect(origin: .zero, size: Self.sendSize)
            self.circleView.layer.cornerRadius = Self.sendSize.height / 2.0
            self.haloView.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
            self.haloView.alpha = 0.0
        } completion: { _ in
            // (Gone by now: stopped while it still showed, its blobs would snap back to their resting angles.)
            if self.isSendButton {
                self.stopBreathing()
            }
        }
        // Landing: a touch wider and lower for a moment, and back.
        UIView.animate(withDuration: 0.08, delay: 0.16, options: [.curveEaseOut, .allowUserInteraction]) {
            self.circleView.transform = CGAffineTransform(scaleX: 1.07, y: 0.92)
        } completion: { _ in
            UIView.animate(springDuration: 0.32, bounce: 0.3, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.circleView.transform = .identity
            }
        }
    }

    /// Recording on after a stop: the send capsule grows back into the big button, with the arrow it has while the
    /// recording is locked, and its halo comes back.
    func morphToRecordButton() {
        self.isSendIcon = true
        // (The face is laid out while the circle is still the capsule's size: laid out as the record button's, the
        // circle would be full size at once, with nothing left for the spring.) Its plane grows from the capsule's.
        self.installFace(growingFrom: Self.capsulePlaneScale / Self.faceScale)
        self.isSendButton = false
        UIView.animate(springDuration: 0.38, bounce: 0.1, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.circleView.bounds = CGRect(x: 0.0, y: 0.0, width: 90.0, height: 90.0)
            self.circleView.layer.cornerRadius = 45.0
            self.haloView.transform = .identity
            self.haloView.alpha = 1.0
        }
        self.startBreathing()
    }

    /// Closing: it takes the circle back, collapsing in step with it as the circle goes down the funnel — down to the
    /// chat's own button's size (the size it bloomed from), fading into that button as it gets there.
    func collapse(duration: Double) {
        // (Its content shrinks, not the view: the view's own motion goes on — still blooming as it was let go, or back
        // from under a finger that slid it — and the circle pours into it wherever it is.)
        let collapse = CABasicAnimation(keyPath: "sublayerTransform.scale")
        collapse.fromValue = 1.0
        collapse.toValue = 0.44
        collapse.duration = duration
        collapse.timingFunction = CAMediaTimingFunction(name: .easeIn)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.layer.sublayerTransform = CATransform3DMakeScale(0.44, 0.44, 1.0)
        CATransaction.commit()
        self.layer.add(collapse, forKey: "collapse")
        UIView.animate(withDuration: duration * 0.4, delay: duration * 0.6, options: [.curveEaseIn]) {
            self.alpha = 0.0
        }
    }

    /// Short squash on tap (send).
    func bump() {
        Nudge.add("transform.scale", peak: -0.12, to: self.circleView.layer)
    }

    /// Locked: the video glyph gives way to the send face — the paper plane, which turns into wave lines while you speak.
    func setSendIcon(_ send: Bool) {
        guard send != self.isSendIcon else {
            return
        }
        self.isSendIcon = send
        if send {
            self.installFace()
            return
        }
        self.face?.removeFromSuperview()
        self.face = nil
        self.iconView.image = DualVideoMessageIcons.glyph("VideoMessage")?.withRenderingMode(.alwaysTemplate)
        self.iconView.alpha = 1.0
    }
}

// MARK: - Recording progress arc

/// Recording progress: an arc under the circle, concentric with it, so it follows the circle's bottom curve.
/// It fills from the left; when the message is sent it spirals around the flying circle into the bubble's
/// upload ring. Angles are y-down radians; every arc runs counterclockwise from `start` (left to right at the
/// bottom, the same way the upload ring then fills from the top).
@available(iOS 17.0, *)
final class RecordingProgressArcView: UIView {
    struct Arc {
        var center: CGPoint
        /// The arc's centre line where the circle's edge is `circleRadius` from the centre: with a shape, the
        /// arc keeps that distance from the outline instead (`radius - circleRadius`, along the rays).
        var radius: CGFloat
        var start: CGFloat
        var trackSweep: CGFloat
        var fillSweep: CGFloat
        var lineWidth: CGFloat
        var shape: DualRoundVideoShapeProfile = .circle
        var circleRadius: CGFloat = 0.0

        /// The same bar as `other`'s, however far each is filled.
        func hasTrack(of other: Arc) -> Bool {
            return self.center == other.center && self.radius == other.radius && self.start == other.start && self.trackSweep == other.trackSweep && self.lineWidth == other.lineWidth && self.circleRadius == other.circleRadius && self.shape == other.shape
        }
    }

    static let lineWidth: CGFloat = 4.0
    /// What `setArc` changes, 30 times a second while it fills, is drawn at once, without a transaction of its own (one
    /// opened first in a pass commits apart from the run loop's: a message of its own to the render server each time).
    private static let changesAtOnce: [String: CAAction] = ["path": NSNull(), "hidden": NSNull(), "lineWidth": NSNull()]
    /// From the circle's edge to the arc's centre line.
    static let gap: CGFloat = 20.0
    /// Length along the arc (Figma: the 120pt bar).
    static let length: CGFloat = 120.0

    private let track = CAShapeLayer()
    private let fill = CAShapeLayer()
    /// While a finger scrubs the playback (chat): the handle at the end of the fill (Telegram's is 16 pt).
    private let knob = UIView()
    private static let knobSide: CGFloat = 16.0
    /// The arc on screen now.
    private var arc: Arc?
    private(set) var progress: CGFloat = 0.0
    private var circleFrame: CGRect = .zero
    private var flight: CADisplayLink?
    private var flightUpdate: (() -> Bool)?
    /// The outline of the circle above (it morphs between shapes).
    private var shape: DualRoundVideoShapeProfile = .circle
    private var shapeLink: CADisplayLink?
    private var shapeProvider: ((Double) -> (profile: DualRoundVideoShapeProfile, isMoving: Bool))?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        for (layer, color) in [(self.track, UIColor(white: 1.0, alpha: 0.45)), (self.fill, UIColor.white)] {
            layer.fillColor = nil
            layer.strokeColor = color.cgColor
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.lineWidth = Self.lineWidth
            layer.actions = Self.changesAtOnce
            self.layer.addSublayer(layer)
        }
        self.knob.bounds = CGRect(x: 0.0, y: 0.0, width: Self.knobSide, height: Self.knobSide)
        self.knob.backgroundColor = .white
        self.knob.layer.cornerRadius = Self.knobSide / 2.0
        self.knob.layer.shadowColor = UIColor.black.cgColor
        self.knob.layer.shadowOpacity = 0.2
        self.knob.layer.shadowRadius = 3.0
        self.knob.layer.shadowOffset = CGSize(width: 0.0, height: 1.0)
        self.knob.layer.shadowPath = UIBezierPath(ovalIn: self.knob.bounds).cgPath
        self.knob.alpha = 0.0
        self.addSubview(self.knob)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.flight?.invalidate()
        self.shapeLink?.invalidate()
    }

    /// The handle pops out (a short spring) while a finger holds the bar, and shrinks away when it lets go.
    func setKnobShown(_ shown: Bool) {
        if shown, self.knob.alpha < 0.01 {
            self.knob.transform = CGAffineTransform(scaleX: 0.3, y: 0.3)
        }
        UIView.animate(springDuration: shown ? 0.32 : 0.22, bounce: shown ? 0.2 : 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.knob.transform = shown ? .identity : CGAffineTransform(scaleX: 0.3, y: 0.3)
            self.knob.alpha = shown ? 1.0 : 0.0
        }
    }

    /// How far along the bar (0…1) a finger at some x points — straight above or below it, or the nearer end — as
    /// the bar lies now. (Kept for a whole drag: under the finger the bar may morph with the message's shapes.)
    func progressAlongX() -> (CGFloat) -> CGFloat {
        guard let arc = self.arc, arc.trackSweep > 0.0 else {
            return { _ in 0.0 }
        }
        let steps = 48
        let xs = Self.points(arc, angles: (0 ... steps).map { Double(arc.start - arc.trackSweep * CGFloat($0) / CGFloat(steps)) }).map(\.x)
        return { x in
            guard x > xs[0] else {
                return 0.0
            }
            for k in 0 ..< steps where x <= xs[k + 1] {
                let span = xs[k + 1] - xs[k]
                return (CGFloat(k) + (span > 0.0 ? (x - xs[k]) / span : 0.0)) / CGFloat(steps)
            }
            return 1.0
        }
    }

    /// A finger on the bar: near it (a target much bigger than the line), not on the message above it.
    func isNearBar(_ point: CGPoint) -> Bool {
        guard let arc = self.arc, let track = self.track.path, arc.circleRadius > 0.0 else {
            return false
        }
        guard track.boundingBoxOfPath.inset(by: UIEdgeInsets(top: -18.0, left: -24.0, bottom: -22.0, right: -24.0)).contains(point) else {
            return false
        }
        let dx = point.x - arc.center.x
        let dy = point.y - arc.center.y
        return hypot(dx, dy) > arc.circleRadius * arc.shape.radius(at: atan2(dy, dx))
    }

    /// The resting arc under a circle (in this view's coordinates).
    func restingArc(around circleFrame: CGRect) -> Arc {
        let radius = circleFrame.width / 2.0 + Self.gap
        let half = Self.length / 2.0 / radius
        return Arc(center: CGPoint(x: circleFrame.midX, y: circleFrame.midY), radius: radius, start: .pi / 2.0 + half, trackSweep: 2.0 * half, fillSweep: 2.0 * half * self.progress, lineWidth: Self.lineWidth, shape: self.shape, circleRadius: circleFrame.width / 2.0)
    }

    /// Follows the circle's outline every frame while it morphs (`provider`: the outline at a display time).
    func followShape(_ provider: @escaping (Double) -> (profile: DualRoundVideoShapeProfile, isMoving: Bool)) {
        self.shapeProvider = provider
        guard self.shapeLink == nil else {
            return
        }
        let link = CADisplayLink(target: ArcFlightTarget(self), selector: #selector(ArcFlightTarget.shapeTick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.shapeLink = link
    }

    /// (Driven by a display link of its own, a morph or a flight changes the arc in a transaction of its own, committed at
    /// once, as it always was: in the frame of the circle it follows. A tick of the timer or a layout changes it in the
    /// pass's own transaction instead: `changesAtOnce`.)
    fileprivate func shapeTick(_ link: CADisplayLink) {
        CATransaction.begin()
        defer {
            CATransaction.commit()
        }
        guard let provider = self.shapeProvider else {
            link.invalidate()
            self.shapeLink = nil
            return
        }
        let shape = provider(link.targetTimestamp)
        // (Most frames of a preview the outline is as it was: nothing to redraw.)
        if shape.profile != self.shape {
            self.shape = shape.profile
            if self.flight == nil, self.circleFrame.width > 0.0 {
                self.setArc(self.restingArc(around: self.circleFrame))
            }
        }
        if !shape.isMoving {
            link.invalidate()
            self.shapeLink = nil
            self.shapeProvider = nil
        }
    }

    /// The outline of the circle above, as it is now (for callers that follow it themselves).
    func setShape(_ shape: DualRoundVideoShapeProfile) {
        // (Asked for on every frame while a message plays: the outline is built again only when it changes.)
        guard shape != self.shape else {
            return
        }
        self.shape = shape
        if self.flight == nil, self.circleFrame.width > 0.0 {
            self.setArc(self.restingArc(around: self.circleFrame))
        }
    }

    func layout(around circleFrame: CGRect) {
        self.circleFrame = circleFrame
        guard self.flight == nil else {
            return
        }
        self.setArc(self.restingArc(around: circleFrame))
    }

    /// The bar's two ends (left, right) as it lies now (this view's coordinates): things beside it line up with them.
    var ends: (left: CGPoint, right: CGPoint)? {
        guard let arc = self.arc, arc.trackSweep > 0.0 else {
            return nil
        }
        let points = Self.points(arc, angles: [Double(arc.start), Double(arc.start - arc.trackSweep)])
        return points[0].x <= points[1].x ? (points[0], points[1]) : (points[1], points[0])
    }

    func setProgress(_ value: CGFloat) {
        let value = max(0.0, min(1.0, value))
        guard value != self.progress else {
            return
        }
        self.progress = value
        if self.flight == nil, self.circleFrame.width > 0.0 {
            self.setArc(self.restingArc(around: self.circleFrame))
        }
    }

    /// While it is being drawn out: the part of it there is so far.
    private var revealMask: CAShapeLayer?

    /// Drawn out from its middle to both ends — as the circle above it settles into place, so it never shows an
    /// outline the circle doesn't have yet.
    func reveal(duration: Double = 0.38) {
        let mask = CAShapeLayer()
        mask.frame = self.bounds
        mask.fillColor = nil
        mask.strokeColor = UIColor.black.cgColor
        mask.lineCap = .round
        mask.lineWidth = Self.lineWidth + 8.0
        mask.path = self.track.path
        mask.actions = Self.changesAtOnce
        self.layer.mask = mask
        self.revealMask = mask
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak mask] in
            if let self, let mask, self.revealMask === mask {
                self.layer.mask = nil
                self.revealMask = nil
            }
        }
        for (key, from, to) in [("strokeStart", 0.5, 0.0), ("strokeEnd", 0.5, 1.0)] {
            let grow = CABasicAnimation(keyPath: key)
            grow.fromValue = from
            grow.toValue = to
            grow.duration = duration
            grow.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.0, 0.0, 1.0)
            mask.add(grow, forKey: key)
        }
        CATransaction.commit()
    }

    func setArc(_ arc: Arc) {
        // (While it fills, 30 times a second, the bar it fills stays where it is: its path is kept.)
        let keepsTrack = self.arc.map { arc.hasTrack(of: $0) } ?? false
        self.arc = arc
        let fill = Self.path(arc, sweep: arc.fillSweep)
        if !keepsTrack || self.track.path == nil {
            self.track.path = Self.path(arc, sweep: arc.trackSweep)
            self.revealMask?.path = self.track.path
        }
        self.fill.path = fill
        self.fill.isHidden = arc.fillSweep < 0.001
        self.track.lineWidth = arc.lineWidth
        self.fill.lineWidth = arc.lineWidth
        UIView.performWithoutAnimation {
            self.knob.center = fill.currentPoint
        }
    }

    private static func path(_ arc: Arc, sweep: CGFloat) -> CGPath {
        let sweep = min(max(sweep, 0.0), 2.0 * .pi)
        if arc.circleRadius > 0.0, !arc.shape.isCircle {
            return arc.shape.outlinePath(center: arc.center, radius: arc.circleRadius, offset: arc.radius - arc.circleRadius, start: arc.start, sweep: sweep)
        }
        return UIBezierPath(arcCenter: arc.center, radius: max(arc.radius, 0.5), startAngle: arc.start, endAngle: arc.start - sweep, clockwise: false).cgPath
    }

    /// Points of the arc (as `path` draws it) at these screen angles.
    private static func points(_ arc: Arc, angles: [Double]) -> [CGPoint] {
        if arc.circleRadius > 0.0, !arc.shape.isCircle {
            return arc.shape.outlinePoints(center: arc.center, radius: arc.circleRadius, offset: arc.radius - arc.circleRadius, angles: angles)
        }
        let radius = Double(max(arc.radius, 0.5))
        return angles.map { CGPoint(x: arc.center.x + CGFloat(radius * cos($0)), y: arc.center.y + CGFloat(radius * sin($0))) }
    }

    /// Runs `update` every frame until it returns false (then `completion`).
    func runFlight(_ update: @escaping () -> Bool) {
        self.flight?.invalidate()
        self.flightUpdate = update
        let link = CADisplayLink(target: ArcFlightTarget(self), selector: #selector(ArcFlightTarget.tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
        link.add(to: .main, forMode: .common)
        self.flight = link
        _ = update()
    }

    fileprivate func tick() {
        // (In a transaction of its own: `shapeTick`.)
        CATransaction.begin()
        defer {
            CATransaction.commit()
        }
        if self.flightUpdate?() != true {
            self.flight?.invalidate()
            self.flight = nil
            self.flightUpdate = nil
        }
    }
}

@available(iOS 17.0, *)
private final class ArcFlightTarget {
    weak var view: RecordingProgressArcView?

    init(_ view: RecordingProgressArcView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        if let view = self.view {
            view.tick()
        } else {
            link.invalidate()
        }
    }

    @objc func shapeTick(_ link: CADisplayLink) {
        if let view = self.view {
            view.shapeTick(link)
        } else {
            link.invalidate()
        }
    }
}

// MARK: - Shape picker

/// The message's shape in the camera buttons' row, as they are: a big glass circle with the chosen shape's outline.
/// A tap opens it to the right into all the shapes (the others come out from behind the chosen one, which is filled
/// blue); a tap on one chooses it, and it stays open a while to try another. Or hold it: it opens under the finger,
/// the shape the finger slides onto lights up, and letting go there chooses it.
@available(iOS 17.0, *)
final class ShapePickerView: UIView {
    var onSelect: ((DualRoundVideoShape) -> Void)?
    /// It opened (a hint in its way should go).
    var onExpand: (() -> Void)?
    /// It opened or closed: the row it sits in makes room for it, or closes up again. Its owner lays the row out —
    /// this view's size with it — on springs if `animated`.
    var onExpandedChange: ((_ animated: Bool) -> Void)?
    private(set) var selected: DualRoundVideoShape = .circle
    private(set) var isExpanded = false
    /// Its shapes go down it, not across: it stands in a column of buttons and opens up along it (its owner sizes it).
    var isVertical = false {
        didSet {
            if self.isVertical != oldValue {
                self.setNeedsLayout()
            }
        }
    }
    /// The recording stopped: it stays as it is (open, say) — no closing by itself — until its owner pours the row away
    /// from where it is and sets it straight.
    var holdsStill = false {
        didSet {
            if self.holdsStill {
                self.closing?.cancel()
                self.closing = nil
            }
        }
    }

    private let island = UIView()
    /// Live glass: it answers the finger; the island's own gestures read where it is.
    private let background = GlassBackgroundView(interactive: true)
    private let tap = UITapGestureRecognizer()
    private var buttons: [HighlightableButton] = []
    /// Held: the shape under the finger (lit up, chosen when it lets go).
    private let hold = UILongPressGestureRecognizer()
    private var hovered: Int?
    /// Held: where the finger went down (on screen), and whether it has slid off there since. Until it has, the chosen
    /// shape stays lit, wherever the opening island has carried the others under it.
    private var holdStart: CGPoint = .zero
    private var holdSlid = false
    private let hoverFeedback = UISelectionFeedbackGenerator()
    private var glyphs: [CAShapeLayer] = []
    private var closing: DispatchWorkItem?
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    /// Shapes behind Premium (`setLocked`): open, each carries a small lock; closed, the island a lock of its own.
    private var lockedShapes: Set<DualRoundVideoShape> = []
    private var shapeLocks: [PremiumLockBadgeView?] = Array(repeating: nil, count: DualRoundVideoShape.allCases.count)
    private let lockedValue: String
    /// The closed island's lock (in a holder on the island, which it comes and goes with; it is tucked away while the
    /// island is open, and opens when the shapes are unlocked).
    private let islandLockHolder = UIView()
    private let islandLock = PremiumLockBadgeView(side: ShapePickerView.islandLockSide)
    /// The locks' sizes: the closed island's, as the camera buttons' (on the same 52 pt glass); the shapes', on their cells.
    private static let islandLockSide: CGFloat = 24.0
    private static let shapeLockSide: CGFloat = 18.0
    /// A locked shape tapped (or a hold let go on one): not chosen — its owner opens the paywall.
    var onLockedShape: ((DualRoundVideoShape) -> Void)?

    /// As the camera buttons.
    static let side = CameraButtonsPanelView.side
    /// Open, the island's width (whatever its owner gives it) is shared out evenly between the shapes, short of this at
    /// either end; each shape's button is a square this big in the middle of its share.
    private static let inset: CGFloat = 6.0
    private static let buttonSide: CGFloat = 40.0
    private static let glyphSize: CGFloat = 20.0
    /// Open, the least it can be along its length: each shape's button with no room between them.
    static let minimumLength = CGFloat(DualRoundVideoShape.allCases.count) * buttonSide + 2.0 * inset

    init(strings: DualVideoMessageStrings) {
        self.lockedValue = strings.premiumRequired
        super.init(frame: .zero)
        self.island.addSubview(self.background)
        for shape in DualRoundVideoShape.allCases {
            let button = HighlightableButton(type: .custom)
            button.accessibilityLabel = strings.shapeNames[shape]
            let glyph = CAShapeLayer()
            glyph.path = shape.profile.path(center: CGPoint(x: Self.glyphSize / 2.0, y: Self.glyphSize / 2.0), radius: Self.glyphSize / 2.0 / 1.1, pointsPerTurn: DualRoundVideoShapeProfile.glyphPointsPerTurn)
            glyph.lineJoin = .round
            button.layer.addSublayer(glyph)
            button.isUserInteractionEnabled = false
            // (In the glass: the shapes swell with it under the finger.)
            self.background.contentView.addSubview(button)
            self.buttons.append(button)
            self.glyphs.append(glyph)
        }
        self.addSubview(self.island)
        self.islandLock.setLocked(false, animated: false)
        self.islandLockHolder.isUserInteractionEnabled = false
        self.islandLockHolder.addSubview(self.islandLock)
        // (On the island, over its glass: it comes in and goes with it.)
        self.island.addSubview(self.islandLockHolder)
        self.background.onMaterialize = { [weak self] materialized in
            guard let self else {
                return
            }
            self.islandLock.setHostShown(materialized)
            for lock in self.shapeLocks {
                lock?.setHostShown(materialized)
            }
        }
        // (The shapes' lines are put on their layers in the layout.)
        self.registerForTraitChanges(UIView.themeTraits) { (self: ShapePickerView, _) in
            self.setNeedsLayout()
        }
        self.hold.minimumPressDuration = 0.25
        self.hold.allowableMovement = .greatestFiniteMagnitude
        self.hold.addTarget(self, action: #selector(self.held(_:)))
        self.island.addGestureRecognizer(self.hold)
        self.tap.addTarget(self, action: #selector(self.islandTapped(_:)))
        self.tap.cancelsTouchesInView = false
        self.island.addGestureRecognizer(self.tap)
        self.setSelected(.circle, animated: false)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The island is the whole view: round while closed, wide while open — its owner sizes it, with the row round it.
        // (Bounds and centre: it may be mid-animation with a transform.)
        self.island.bounds = CGRect(origin: .zero, size: self.bounds.size)
        self.island.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        self.background.frame = self.island.bounds
        let selectedIndex = DualRoundVideoShape.allCases.firstIndex(of: self.selected) ?? 0
        for (index, button) in self.buttons.enumerated() {
            let frame = self.slotFrame(index)
            button.bounds = CGRect(origin: .zero, size: frame.size)
            button.center = CGPoint(x: frame.midX, y: frame.midY)
            // Closed, the others wait unseen behind the chosen one, to come out from there. (On the buttons, not on
            // their glyph layers: so they move on the island's spring, not on a layer's own short ease.)
            let isShown = self.isExpanded || index == selectedIndex
            let scale: CGFloat = !isShown ? 0.4 : index == self.hovered ? 1.2 : 1.0
            button.alpha = isShown ? 1.0 : 0.0
            button.transform = CGAffineTransform(scaleX: scale, y: scale)
            let glyph = self.glyphs[index]
            glyph.bounds = CGRect(x: 0.0, y: 0.0, width: Self.glyphSize, height: Self.glyphSize)
            glyph.position = CGPoint(x: Self.buttonSide / 2.0, y: Self.buttonSide / 2.0)
            // Outlines in the icons' own colour, like the other buttons' — open, the chosen one (or, held, the one under
            // the finger) filled blue, and a touch bigger while the finger is on it.
            let isFilled = self.isExpanded && index == (self.hovered ?? selectedIndex)
            glyph.fillColor = isFilled ? self.themed(DualVideoMessageColors.accent) : UIColor.clear.cgColor
            glyph.strokeColor = isFilled ? UIColor.clear.cgColor : self.themed(DualVideoMessageColors.primaryText)
            glyph.lineWidth = isFilled ? 0.0 : DualVideoMessageIcons.lineWidth
            // A locked shape's lock at its glyph's top right.
            if let lock = self.shapeLocks[index] {
                lock.bounds = CGRect(x: 0.0, y: 0.0, width: Self.shapeLockSide, height: Self.shapeLockSide)
                lock.center = CGPoint(x: Self.buttonSide / 2.0 + 11.0, y: Self.buttonSide / 2.0 - 11.0)
            }
        }
        // The closed island's lock on its edge, at the top right (where it rests closed: it fades as it opens).
        let closed = CGRect(x: self.bounds.midX - Self.side / 2.0, y: self.bounds.midY - Self.side / 2.0, width: Self.side, height: Self.side)
        self.islandLockHolder.bounds = CGRect(x: 0.0, y: 0.0, width: Self.islandLockSide, height: Self.islandLockSide)
        self.islandLockHolder.center = PremiumLockBadgeView.center(on: closed)
        // (Bounds and centre: it may be mid-animation with a transform.)
        self.islandLock.bounds = self.islandLockHolder.bounds
        self.islandLock.center = CGPoint(x: Self.islandLockSide / 2.0, y: Self.islandLockSide / 2.0)
    }

    /// Without Premium every shape but `free` is locked. Open, each locked one carries a small lock, and a tap on it (or a
    /// hold let go on it) is not a choice: it goes to the owner (`onLockedShape`), for the paywall. Closed, the island
    /// carries a lock of its own. Unlocked, the locks open and go.
    func setLocked(_ locked: Bool, except free: DualRoundVideoShape, animated: Bool) {
        self.lockedShapes = locked ? Set(DualRoundVideoShape.allCases.filter { $0 != free }) : []
        for (index, shape) in DualRoundVideoShape.allCases.enumerated() {
            let isLocked = self.lockedShapes.contains(shape)
            if isLocked, self.shapeLocks[index] == nil {
                let lock = PremiumLockBadgeView(side: Self.shapeLockSide)
                // (Closed, the shapes are away: their locks with them. On the island's glass, as it is.)
                lock.setTucked(!self.isExpanded, animated: false)
                lock.setHostShown(self.background.isMaterialized)
                self.buttons[index].addSubview(lock)
                self.shapeLocks[index] = lock
            }
            self.shapeLocks[index]?.setLocked(isLocked, animated: animated)
            self.buttons[index].accessibilityValue = isLocked ? self.lockedValue : nil
        }
        self.islandLock.setLocked(locked, animated: animated)
        self.updateIslandLock(animated: animated)
        self.setNeedsLayout()
    }

    /// The island's own lock shows while it is closed; open, the shapes show theirs, popping on as they come out. (Tucked
    /// and back, not faded: they are glass.)
    private func updateIslandLock(animated: Bool) {
        let expanded = self.isExpanded
        // (The island's own as it comes round again; the shapes' with them, as they fan out.)
        self.islandLock.setTucked(expanded, animated: animated, delay: expanded ? 0.0 : 0.06)
        for lock in self.shapeLocks {
            lock?.setTucked(!expanded, animated: animated)
        }
    }

    /// The locked shape: it shakes its lock (and the owner shows the paywall).
    private func lockedShapeChosen(_ shape: DualRoundVideoShape) {
        if let index = DualRoundVideoShape.allCases.firstIndex(of: shape) {
            self.shapeLocks[index]?.nudge()
        }
        self.closing?.cancel()
        self.closing = nil
        self.onLockedShape?(shape)
    }

    /// A tap: closed, it opens; open, the shape there.
    @objc private func islandTapped(_ recognizer: UITapGestureRecognizer) {
        guard self.isExpanded else {
            self.setExpanded(true)
            return
        }
        let index = self.slotIndex(at: recognizer.location(in: self.island))
        self.tapped(DualRoundVideoShape.allCases[min(max(index, 0), DualRoundVideoShape.allCases.count - 1)])
    }

    /// A hold or a tap under way comes to nothing (the recording stopped under the finger: a shape let go on after
    /// that would show on the island without being the message's).
    func cancelTouches() {
        for recognizer in [self.hold, self.tap] as [UIGestureRecognizer] where recognizer.isEnabled {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
    }

    /// Held: opens under the finger; once the finger slides, the shape it is on lights up; let go on one, it is chosen.
    /// (Let go where it went down, nothing changes and the island stays open, as after a tap: it opens round its middle,
    /// so by then another shape may be under the finger.)
    @objc private func held(_ recognizer: UILongPressGestureRecognizer) {
        let point = recognizer.location(in: self.island)
        // The slot under the finger (a little to either side of the island counts too).
        let across = self.isVertical ? abs(point.x - self.island.bounds.midX) : abs(point.y - self.island.bounds.midY)
        let index: Int? = across < Self.side ? self.slotIndex(at: point) : nil
        let slot = index.flatMap { (0 ..< self.buttons.count).contains($0) ? $0 : nil }
        let onScreen = recognizer.location(in: nil)
        switch recognizer.state {
        case .began:
            self.hoverFeedback.prepare()
            self.holdStart = onScreen
            self.holdSlid = false
            self.setExpanded(true)
            self.closing?.cancel()
            self.setHovered(DualRoundVideoShape.allCases.firstIndex(of: self.selected))
        case .changed:
            if !self.holdSlid {
                self.holdSlid = hypot(onScreen.x - self.holdStart.x, onScreen.y - self.holdStart.y) > 10.0
            }
            if self.holdSlid {
                self.setHovered(slot)
            }
        case .ended:
            let chosen = self.holdSlid ? slot : nil
            self.setHovered(nil)
            if let chosen {
                let shape = DualRoundVideoShape.allCases[chosen]
                if self.lockedShapes.contains(shape) {
                    self.lockedShapeChosen(shape)
                    return
                }
                if shape != self.selected {
                    self.setSelected(shape, animated: true)
                    self.onSelect?(shape)
                }
                self.closeLater(after: 0.5)
            } else {
                self.closeLater(after: 3.0)
            }
        default:
            self.setHovered(nil)
            self.closeLater(after: 3.0)
        }
    }

    private func setHovered(_ index: Int?) {
        guard index != self.hovered else {
            return
        }
        self.hovered = index
        if index != nil {
            self.hoverFeedback.selectionChanged()
        }
        self.setNeedsLayout()
        UIView.animate(springDuration: 0.25, bounce: 0.12, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.layoutIfNeeded()
        }
    }

    /// The island takes touches a little past its edge.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        return self.bounds.insetBy(dx: -4.0, dy: -4.0).contains(point)
    }

    /// Each shape's share of the open island (along it: across a row, down a column).
    private var slotLength: CGFloat {
        let length = self.isVertical ? self.island.bounds.height : self.island.bounds.width
        return max(1.0, (length - 2.0 * Self.inset) / CGFloat(self.buttons.count))
    }

    /// A shape's button in the island: each in the middle of its share when it is open, all in its middle when closed.
    private func slotFrame(_ index: Int) -> CGRect {
        let bounds = self.island.bounds
        let along = Self.inset + self.slotLength * (CGFloat(index) + 0.5)
        let x = self.isExpanded && !self.isVertical ? along : bounds.midX
        let y = self.isExpanded && self.isVertical ? along : bounds.midY
        return CGRect(x: x - Self.buttonSide / 2.0, y: y - Self.buttonSide / 2.0, width: Self.buttonSide, height: Self.buttonSide)
    }

    /// The share at `point` in the open island.
    private func slotIndex(at point: CGPoint) -> Int {
        return Int(floor(((self.isVertical ? point.y : point.x) - Self.inset) / self.slotLength))
    }

    private func tapped(_ shape: DualRoundVideoShape) {
        guard self.isExpanded else {
            self.setExpanded(true)
            return
        }
        if self.lockedShapes.contains(shape) {
            self.lockedShapeChosen(shape)
            return
        }
        guard shape != self.selected else {
            self.setExpanded(false)
            return
        }
        self.setSelected(shape, animated: true)
        self.onSelect?(shape)
        // It stays open a while to try another (a tap anywhere else closes it at once).
        self.closeLater(after: 3.0)
    }

    /// Opens (or closes) the island. Its owner lays the row out round it (`onExpandedChange`): the island unfolds from
    /// its middle, or folds back into it, on a spring with some weight, and the shapes come out from behind the chosen one
    /// with it (or go back behind it). Open, it closes by itself after a few idle seconds.
    func setExpanded(_ expanded: Bool, animated: Bool = true) {
        self.closing?.cancel()
        self.closing = nil
        guard expanded != self.isExpanded else {
            return
        }
        self.isExpanded = expanded
        if expanded {
            self.closeLater(after: 4.0)
            self.onExpand?()
        }
        self.updateIslandLock(animated: animated)
        self.setNeedsLayout()
        let animated = animated && self.window != nil
        if animated {
            self.feedback.impactOccurred(intensity: expanded ? 0.55 : 0.35)
        }
        self.onExpandedChange?(animated)
    }

    private func closeLater(after delay: Double) {
        self.closing?.cancel()
        guard !self.holdsStill else {
            return
        }
        let work = DispatchWorkItem { [weak self] in
            self?.setExpanded(false)
        }
        self.closing = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func setSelected(_ shape: DualRoundVideoShape, animated: Bool) {
        self.selected = shape
        self.setNeedsLayout()
        guard animated, self.window != nil else {
            return
        }
        if let index = DualRoundVideoShape.allCases.firstIndex(of: shape) {
            Nudge.add("transform.scale", peak: 0.16, to: self.glyphs[index])
        }
        // The fill moves over to the new shape.
        UIView.animate(springDuration: 0.3, bounce: 0.08, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.layoutIfNeeded()
        }
    }

    /// What it shows on its glass (closed: the chosen shape).
    var iconContent: UIView {
        return self.background.contentView
    }

    /// The locks it shows now, where they are on its content (`iconContent`, as a picture of it has it): closed, the
    /// island's own; open, the shapes'. A pour carries them with the island.
    var shownLocks: [(center: CGPoint, side: CGFloat)] {
        let content = self.background.contentView
        var locks: [(center: CGPoint, side: CGFloat)] = []
        if self.islandLock.isShown {
            locks.append((self.island.convert(self.islandLockHolder.center, to: content), Self.islandLockSide))
        }
        for (index, lock) in self.shapeLocks.enumerated() {
            guard let lock, lock.isShown else {
                continue
            }
            locks.append((self.buttons[index].convert(lock.center, to: content), Self.shapeLockSide))
        }
        return locks
    }

    /// The island appears with the camera buttons' cascade.
    func animateIn(delay: Double) {
        self.island.alpha = 0.0
        self.island.transform = CGAffineTransform(translationX: 0.0, y: 10.0).scaledBy(x: 0.92, y: 0.92)
        UIView.animate(springDuration: 0.4, bounce: 0.08, initialSpringVelocity: 0.0, delay: delay, options: [.allowUserInteraction]) {
            self.island.alpha = 1.0
            self.island.transform = .identity
        }
    }

    func animateOut() {
        self.setExpanded(false)
        UIView.animate(springDuration: 0.26, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.island.alpha = 0.0
            self.island.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        }
    }

    /// Goes as the glass does — its glass thinning to nothing, its shapes fading with it — inside the caller's animation,
    /// as it is (open, say), with the other islands.
    func dematerialize() {
        self.closing?.cancel()
        self.closing = nil
        self.background.setMaterialized(false)
        self.background.contentView.alpha = 0.0
    }
}

// MARK: - Timer / slide to cancel panel

@available(iOS 17.0, *)
final class RecordingTimerPanelView: UIView {
    let background = GlassBackgroundView()
    private let dotView = UIView()
    /// Paused, the blinking dot turns into a still pause sign (two red bars): the timer stands.
    private let pauseGlyph = UIView()
    private(set) var isPaused = false
    private let timeLabel = RecordingTimerTextView()
    private let slideContainer = UIView()
    private let chevronView = UIImageView(image: DualVideoMessageIcons.glyph("ChevronLeft")?.withRenderingMode(.alwaysTemplate))
    private let slideLabel = DualVideoMessageTextView()
    let cancelButton = UIButton(type: .system)
    private(set) var isLocked = false
    /// Content opacity (it fades out while the panel flows into the preview's timeline).
    private var contentAlpha: CGFloat = 1.0
    var slideOffset: CGFloat = 0.0 {
        didSet {
            self.setNeedsLayout()
        }
    }

    init(strings: DualVideoMessageStrings) {
        super.init(frame: .zero)
        self.addSubview(self.background)
        self.clipsToBounds = false

        self.dotView.backgroundColor = DualVideoMessageColors.recordDot
        self.dotView.layer.cornerRadius = 5.0
        self.addSubview(self.dotView)
        for x in [0.0, 6.0] as [CGFloat] {
            let bar = UIView(frame: CGRect(x: x, y: 0.0, width: 4.0, height: 11.0))
            bar.backgroundColor = DualVideoMessageColors.recordDot
            bar.layer.cornerRadius = 1.6
            bar.layer.cornerCurve = .continuous
            self.pauseGlyph.addSubview(bar)
        }
        self.pauseGlyph.alpha = 0.0
        self.pauseGlyph.isUserInteractionEnabled = false
        self.addSubview(self.pauseGlyph)

        self.timeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 15.0, weight: .regular)
        self.timeLabel.textColor = DualVideoMessageColors.primaryText
        self.timeLabel.text = "0:00,00"
        self.addSubview(self.timeLabel)

        self.chevronView.tintColor = DualVideoMessageColors.primaryText
        self.slideLabel.text = strings.slideToCancel
        self.slideLabel.font = UIFont.systemFont(ofSize: 15.0)
        self.slideLabel.textColor = DualVideoMessageColors.primaryText
        self.slideContainer.alpha = 0.6
        self.slideContainer.addSubview(self.chevronView)
        self.slideContainer.addSubview(self.slideLabel)
        self.addSubview(self.slideContainer)

        self.cancelButton.setTitle(strings.cancel, for: .normal)
        self.cancelButton.titleLabel?.font = UIFont.systemFont(ofSize: 15.0, weight: .semibold)
        self.cancelButton.tintColor = DualVideoMessageColors.accent
        self.cancelButton.alpha = 0.0
        self.addSubview(self.cancelButton)

        self.startBlinking()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// (On top of its opacity, not instead of it: faded out with the rest of the content, it stays out.)
    private func startBlinking() {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0.0
        animation.toValue = -0.85
        animation.isAdditive = true
        animation.duration = 0.6
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        self.dotView.layer.add(animation, forKey: "blink")
    }

    func setDuration(_ duration: Double) {
        self.timeLabel.text = Self.text(forDuration: duration)
    }

    /// The timer's text, "m:ss,cc", put together from its numbers: through `String(format:)` it took 3.4 ms a second of
    /// the XS's main thread, at 30 ticks a second. It reads as that format did (a negative duration still goes through it).
    static func text(forDuration duration: Double) -> String {
        let totalCentiseconds = Int(duration * 100.0)
        let minutes = totalCentiseconds / 6000
        let seconds = (totalCentiseconds / 100) % 60
        let centiseconds = totalCentiseconds % 100
        guard totalCentiseconds >= 0 else {
            return String(format: "%d:%02d,%02d", minutes, seconds, centiseconds)
        }
        let twoDigits = { (value: Int) -> String in
            return value < 10 ? "0\(value)" : "\(value)"
        }
        return "\(minutes):" + twoDigits(seconds) + "," + twoDigits(centiseconds)
    }

    /// Paused: the dot stops blinking and turns away shrinking as the pause sign turns in growing out of it; going on,
    /// back, and it blinks again.
    func setPaused(_ paused: Bool, animated: Bool = true) {
        guard paused != self.isPaused else {
            return
        }
        self.isPaused = paused
        if paused {
            self.dotView.layer.removeAnimation(forKey: "blink")
        }
        let small = CGAffineTransform(rotationAngle: -.pi / 2.0).scaledBy(x: 0.3, y: 0.3)
        let update = {
            self.dotView.alpha = paused ? 0.0 : self.contentAlpha
            self.dotView.transform = paused ? CGAffineTransform(rotationAngle: .pi / 2.0).scaledBy(x: 0.3, y: 0.3) : .identity
            self.pauseGlyph.alpha = paused ? self.contentAlpha : 0.0
            self.pauseGlyph.transform = paused ? .identity : small
        }
        if animated {
            if paused {
                self.pauseGlyph.transform = small
            }
            UIView.animate(springDuration: 0.44, bounce: 0.25, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState], animations: update)
        } else {
            update()
        }
        if !paused {
            self.startBlinking()
        }
    }

    /// Fades the panel's content (used when it morphs into the preview's duration pill).
    func setContentAlpha(_ alpha: CGFloat) {
        self.contentAlpha = alpha
        for view in [self.dotView, self.timeLabel, self.slideContainer, self.cancelButton] as [UIView] {
            view.alpha = view === self.slideContainer && self.isLocked ? 0.0 : (view === self.cancelButton && !self.isLocked ? 0.0 : alpha)
        }
        self.dotView.alpha = self.isPaused ? 0.0 : alpha
        self.pauseGlyph.alpha = self.isPaused ? alpha : 0.0
        if !self.isLocked {
            self.slideContainer.alpha = self.slideAlpha
        }
    }

    private var slideAlpha: CGFloat {
        return self.isLocked ? 0.0 : max(0.0, 0.6 * (1.0 - abs(self.slideOffset) / 140.0)) * self.contentAlpha
    }

    func setLocked(_ locked: Bool) {
        guard locked != self.isLocked else {
            return
        }
        self.isLocked = locked
        self.slideOffset = 0.0
        UIView.animate(springDuration: 0.3, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
            self.slideContainer.alpha = 0.0
            self.slideContainer.transform = CGAffineTransform(translationX: 0.0, y: -12.0)
            self.cancelButton.alpha = 1.0
            self.layoutIfNeeded()
        }
        self.cancelButton.transform = CGAffineTransform(translationX: 0.0, y: 8.0)
        UIView.animate(springDuration: 0.3, bounce: 0.08, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
            self.cancelButton.transform = .identity
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.background.frame = self.bounds
        let midY = self.bounds.height / 2.0
        self.dotView.bounds = CGRect(x: 0.0, y: 0.0, width: 10.0, height: 10.0)
        self.dotView.center = CGPoint(x: 21.0, y: midY)
        self.pauseGlyph.bounds = CGRect(x: 0.0, y: 0.0, width: 10.0, height: 11.0)
        self.pauseGlyph.center = CGPoint(x: 21.0, y: midY)
        self.timeLabel.sizeToFit()
        self.timeLabel.frame.origin = CGPoint(x: 34.0, y: midY - self.timeLabel.bounds.height / 2.0)

        self.slideLabel.sizeToFit()
        self.chevronView.frame = CGRect(x: 0.0, y: (20.0 - 13.33) / 2.0, width: 7.33, height: 13.33)
        self.slideLabel.frame.origin = CGPoint(x: 13.33, y: (20.0 - self.slideLabel.bounds.height) / 2.0)
        let slideWidth = self.slideLabel.frame.maxX
        let available = self.bounds.width - 117.0 - 8.0
        let slideAlpha = self.slideAlpha
        self.slideContainer.bounds = CGRect(x: 0.0, y: 0.0, width: slideWidth, height: 20.0)
        self.slideContainer.center = CGPoint(x: 117.0 + min(available, slideWidth) / 2.0 + self.slideOffset, y: midY)
        if !self.isLocked {
            self.slideContainer.alpha = slideAlpha
        }

        self.cancelButton.sizeToFit()
        // Under the middle of the screen, as Telegram has it (just after the timer it looked pushed to the left) — of
        // the chat's pane, beside a chat list.
        let half = self.cancelButton.bounds.width / 2.0
        var cancelX = 117.0 + min(available, self.cancelButton.bounds.width) / 2.0 + 10.0
        if let anchor = self.cancelAnchorX, let superview = self.superview {
            cancelX = min(max(self.convert(CGPoint(x: anchor, y: 0.0), from: superview).x, 117.0 + half), self.bounds.width - 8.0 - half)
        } else if let window = self.window {
            cancelX = min(max(self.convert(CGPoint(x: window.bounds.midX, y: 0.0), from: window).x, 117.0 + half), self.bounds.width - 8.0 - half)
        }
        self.cancelButton.center = CGPoint(x: cancelX, y: midY)
    }

    /// What "Cancel" stands under (an x in the superview): the middle of the chat's pane; nil, the screen's.
    var cancelAnchorX: CGFloat? {
        didSet {
            if self.cancelAnchorX != oldValue {
                self.setNeedsLayout()
            }
        }
    }
}

// MARK: - Lock panel

@available(iOS 17.0, *)
final class RecordingLockPanelView: UIView {
    /// Live glass (it answers the finger). A tap on it locks a take another finger holds (`onLockTap`); once locked, it
    /// is the stop.
    let background = GlassBackgroundView(interactive: true)
    /// Tapped while unlocked: the owner locks the take if a finger still holds the record button.
    var onLockTap: (() -> Void)?
    private let lockIcon = UIImageView(image: DualVideoMessageIcons.glyph("Unlocked")?.withRenderingMode(.alwaysTemplate))
    private let chevron = UIImageView(image: DualVideoMessageIcons.glyph("ChevronSmall")?.withRenderingMode(.alwaysTemplate))
    let stopButton = HighlightableButton(type: .custom)
    /// "Continue recording", which the stop turns into (in the same glass) as the preview takes over.
    private let resumeGlyph = UIImageView(image: DualVideoMessageIcons.glyph("VideoMessage")?.withRenderingMode(.alwaysTemplate))
    private(set) var isLocked = false

    /// 0...1 progress of the upward drag towards locking.
    var lockProgress: CGFloat = 0.0 {
        didSet {
            self.setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.background)
        // (All of it in the glass: it swells with it under the finger.)
        let content = self.background.contentView
        self.lockIcon.tintColor = DualVideoMessageColors.primaryText
        self.lockIcon.contentMode = .center
        content.addSubview(self.lockIcon)
        self.chevron.tintColor = DualVideoMessageColors.primaryText
        self.chevron.transform = CGAffineTransform(rotationAngle: .pi / 2.0)
        content.addSubview(self.chevron)

        self.stopButton.setImage(DualVideoMessageIcons.stopSquare(), for: .normal)
        self.stopButton.tintColor = DualVideoMessageColors.recordDot
        self.stopButton.alpha = 0.0
        self.stopButton.isUserInteractionEnabled = false
        content.addSubview(self.stopButton)
        self.resumeGlyph.tintColor = DualVideoMessageColors.primaryText
        self.resumeGlyph.contentMode = .center
        self.resumeGlyph.alpha = 0.0
        content.addSubview(self.resumeGlyph)
        let tap = UITapGestureRecognizer(target: self, action: #selector(self.tapped))
        tap.cancelsTouchesInView = false
        self.addGestureRecognizer(tap)
        self.startChevronAnimation()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    @objc func tapped() {
        if self.isLocked {
            self.stopButton.sendActions(for: .touchUpInside)
        } else {
            self.onLockTap?()
        }
    }

    private func startChevronAnimation() {
        self.chevron.layer.add(Self.chevronHint(), forKey: "hint")
    }

    /// The chevron's bob, 3 pt up from its place and back. Additive, so its values are offsets on the model value: from
    /// 0 to -3, not `byValue` alone, which starts from the property's current value and added it again (the chevron
    /// was drawn a whole position lower, below the pill).
    static func chevronHint() -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = 0.0
        animation.toValue = -3.0
        animation.duration = 0.7
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.isAdditive = true
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return animation
    }

    func setLocked(_ locked: Bool) {
        guard locked != self.isLocked else {
            return
        }
        self.isLocked = locked
        self.stopButton.isUserInteractionEnabled = false
        // Unlocked → closed lock (snap) → stop button.
        UIView.transition(with: self.lockIcon, duration: 0.1, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.lockIcon.image = UIImage(systemName: "lock", withConfiguration: DualVideoMessageIcons.symbolConfiguration)
        }
        Nudge.add("transform.scale", peak: 0.12, to: self.lockIcon.layer)
        UIView.animate(springDuration: 0.28, bounce: 0.15, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
            self.lockIcon.transform = .identity
            self.chevron.alpha = 0.0
            self.lockProgress = 0.0
            self.layoutIfNeeded()
        }
        UIView.animate(springDuration: 0.32, bounce: 0.05, initialSpringVelocity: 0.0, delay: 0.18, options: [.allowUserInteraction]) {
            self.lockIcon.alpha = 0.0
            self.lockIcon.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
            self.stopButton.alpha = 1.0
            self.bounds.size.height = Self.lockedHeight
            self.layoutIfNeeded()
        }
    }

    /// Stopped while still unlocked (held, then let go): it becomes the locked stop at once — its padlock and the
    /// chevron fading away quickly — so it turns into "continue recording" and back as a locked one does, and the
    /// recording that goes on from there can be stopped with it.
    func settleLocked() {
        guard !self.isLocked else {
            return
        }
        self.isLocked = true
        self.stopButton.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
            self.lockIcon.alpha = 0.0
            self.chevron.alpha = 0.0
        }
    }

    /// The stop becomes "continue recording" (and back): the red square turns away shrinking, the round video's glyph
    /// turns in growing out of it — in the same glass, which meanwhile moves and shrinks into the new button's place
    /// (the caller moves it).
    func setResume(_ resume: Bool, animated: Bool) {
        let update = {
            self.stopButton.alpha = resume ? 0.0 : 1.0
            self.stopButton.transform = resume ? CGAffineTransform(rotationAngle: .pi / 2.0).scaledBy(x: 0.3, y: 0.3) : .identity
            // (Full ink, as every icon on the screen.)
            self.resumeGlyph.alpha = resume ? 1.0 : 0.0
            self.resumeGlyph.transform = resume ? .identity : CGAffineTransform(rotationAngle: -.pi / 2.0).scaledBy(x: 0.3, y: 0.3)
        }
        guard animated else {
            update()
            return
        }
        UIView.animate(springDuration: 0.44, bounce: 0.22, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState], animations: update)
    }

    /// Fades the panel's content (used when it drops into the preview's "continue recording" button).
    func setContentAlpha(_ alpha: CGFloat) {
        self.stopButton.alpha = self.isLocked ? alpha : 0.0
        self.lockIcon.alpha = self.isLocked ? 0.0 : alpha
        self.chevron.isHidden = alpha < 0.5
    }

    /// As big as the camera buttons: a 52pt circle at a take's start, in line with them (the padlock alone), which
    /// stretches into a capsule with room to slide up (`unlockedHeight`, the chevron in it) as the finger slides up;
    /// a 52pt circle again once locked (the stop).
    static let width: CGFloat = 52.0
    static let unlockedHeight: CGFloat = 72.0
    static let lockedHeight: CGFloat = 52.0

    /// How far it has stretched from the circle into the capsule, 0...1: all the way a third of the slide to the lock.
    static func stretch(lockProgress: CGFloat) -> CGFloat {
        return smoothstep(0.0, 0.35, lockProgress)
    }

    /// Its height, unlocked, at a point of the slide up.
    static func height(lockProgress: CGFloat) -> CGFloat {
        return Self.lockedHeight + (Self.unlockedHeight - Self.lockedHeight) * Self.stretch(lockProgress: lockProgress)
    }

    /// The chevron's alpha, unlocked: none in the circle, fading in only once the capsule has room for it under the
    /// padlock (from 64 pt, 60 % of the stretch; shorter, it would touch it), fading out again towards the lock.
    static func chevronAlpha(lockProgress: CGFloat) -> CGFloat {
        return 0.8 * smoothstep(0.6, 1.0, Self.stretch(lockProgress: lockProgress)) * (1.0 - lockProgress)
    }

    /// Its height now, which the screen gives it (around its middle: the slide lifts it besides).
    var preferredHeight: CGFloat {
        return self.isLocked ? Self.lockedHeight : Self.height(lockProgress: self.lockProgress)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.background.frame = self.bounds
        self.lockIcon.bounds = CGRect(x: 0.0, y: 0.0, width: 30.0, height: 30.0)
        // (In the circle, its middle; in the capsule, its top end.)
        self.lockIcon.center = CGPoint(x: self.bounds.midX, y: self.isLocked ? self.bounds.midY : 26.0 - self.lockProgress * 3.0)
        self.chevron.bounds = CGRect(x: 0.0, y: 0.0, width: 7.66, height: 13.66)
        self.chevron.center = CGPoint(x: self.bounds.midX, y: self.bounds.height - 20.0)
        self.chevron.alpha = self.isLocked ? 0.0 : Self.chevronAlpha(lockProgress: self.lockProgress)
        // (Bounds and centres: they turn as one becomes the other.)
        for view in [self.stopButton, self.resumeGlyph] as [UIView] {
            view.bounds = CGRect(origin: .zero, size: self.bounds.size)
            view.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        }
    }
}

// MARK: - Camera buttons (flip + dual)

/// Flip and Dual as two big glass circles, the way the Camera app has its switches — easy to hit mid-recording.
/// Dual on: its glass fills with the accent colour, the icon white. As the preview takes over, they pour into its
/// trash (in a column, into "play once"; see the camera screen).
@available(iOS 17.0, *)
final class CameraButtonsPanelView: UIView {
    let flipButton = GlassIconButton(glyph: DualVideoMessageIcons.glyph("FlipCamera"))
    let dualButton = GlassIconButton(glyph: nil)
    /// Its icon, drawn live: the big circle takes the message's shape.
    private let dualIcon = DualShapeIconView()

    static let side: CGFloat = 52.0

    init(strings: DualVideoMessageStrings) {
        super.init(frame: .zero)
        for button in [self.flipButton, self.dualButton] {
            button.glyphView.alpha = 1.0
            self.addSubview(button)
        }
        self.dualButton.glass.contentView.addSubview(self.dualIcon)
        self.flipButton.accessibilityLabel = strings.switchCamera
        self.dualButton.accessibilityLabel = strings.dualCamera
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// (Not one gone under an island open over it in a column: a touch there is the island's.)
    private var visibleButtons: [GlassIconButton] {
        return [self.flipButton, self.dualButton].filter { !$0.isHidden && $0.alpha > 0.01 }
    }

    /// Only its buttons take touches, not the room between them: the row's other islands lie in it (the shapes' island
    /// opens into it).
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        return self.visibleButtons.contains { $0.frame.insetBy(dx: -4.0, dy: -4.0).contains(point) }
    }

    /// Puts one of its buttons at `frame` (in this view). The row is laid out as a whole by its owner, each island on a
    /// spring of its own: inside an animation, the button's glass and icon go with it. (Bounds and centre: a pressed
    /// button scales.)
    func place(_ button: GlassIconButton, at frame: CGRect) {
        button.bounds = CGRect(origin: .zero, size: frame.size)
        button.center = CGPoint(x: frame.midX, y: frame.midY)
        button.layoutIfNeeded()
        if button === self.dualButton {
            self.layoutDualIcon()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.layoutDualIcon()
    }

    /// The Dual icon in the middle of its button, at its own size: squeezed in the row, the button keeps it; shrinking
    /// further (into the trash, or "play once"), the icon goes with it.
    private func layoutDualIcon() {
        let scale = min(self.dualButton.bounds.width / 44.0, 1.0)
        self.dualIcon.bounds = CGRect(x: 0.0, y: 0.0, width: DualShapeIconView.side, height: DualShapeIconView.side)
        self.dualIcon.center = CGPoint(x: self.dualButton.bounds.midX, y: self.dualButton.bounds.midY)
        self.dualIcon.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    /// The Dual icon's big circle morphs into the message's shape.
    func setShape(_ shape: DualRoundVideoShape, animated: Bool) {
        self.dualIcon.setShape(shape, animated: animated)
    }

    /// The Dual icon's small circle to the corner the PiP is in — or will come out into, while Dual is off.
    func setPipCorner(_ corner: DualRoundVideoCorner, animated: Bool) {
        self.dualIcon.setCorner(corner, animated: animated)
    }

    func setMaterialized(_ materialized: Bool) {
        for button in [self.flipButton, self.dualButton] {
            button.glass.setMaterialized(materialized)
        }
    }

    func setContentAlpha(_ alpha: CGFloat) {
        self.flipButton.glyphView.alpha = alpha
        self.dualIcon.alpha = alpha
    }

    var dualButtonCenter: CGPoint {
        return self.dualButton.center
    }

    /// The Dual button's glass now (nil: plain; blue while Dual is on).
    private(set) var dualTint: UIColor?

    func setDualEnabled(_ enabled: Bool, animated: Bool) {
        self.dualTint = enabled ? DualVideoMessageColors.accent.withAlphaComponent(0.9) : nil
        let update = {
            self.dualButton.glass.setTint(self.dualTint)
        }
        self.dualIcon.setColor(enabled ? .white : DualVideoMessageColors.primaryText, animated: animated)
        guard animated else {
            update()
            return
        }
        let icon = self.dualIcon.layer
        UIView.animate(withDuration: 0.22, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState], animations: update)
        // A twist (additive: taps in a row add up into one smooth motion instead of snapping back to the start).
        Nudge.add("transform.rotation.z", peak: enabled ? 0.4 : -0.4, to: icon)
    }

    func spinFlipIcon() {
        // (Additive, from half a turn back: a tap mid-turn adds another half turn instead of jumping back to the start.)
        let animation = CABasicAnimation(keyPath: "transform.rotation.z")
        animation.fromValue = -CGFloat.pi
        animation.toValue = 0.0
        animation.isAdditive = true
        animation.duration = 0.36
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 0.0, 0.2, 1.0)
        self.flipButton.glyphView.layer.add(animation, forKey: nil)
    }
}

// MARK: - Tooltip

/// The Dual icon (Telegram's: a big circle with a gap where the small one sits, 1.66 pt lines), drawn live.
/// - The big circle takes the message's shape, morphing as the circle does when it changes.
/// - The small one sits in the corner the picture-in-picture circle is in, or will come out into while Dual is off.
///   When the PiP is dragged to another corner, it flies round the big one to that corner on a spring, the gap going
///   round with it.
@available(iOS 17.0, *)
final class DualShapeIconView: UIView {
    static let side: CGFloat = 30.0
    private static let middle = CGPoint(x: 15.0, y: 15.0)
    private static let radius: CGFloat = 8.75
    /// The small circle's radius, and how far its middle is from the big one's (Telegram's lower-right one: at 21, 21).
    private static let pipRadius: CGFloat = 4.0
    private static let pipDistance: CGFloat = 6.0 * 2.0.squareRoot()
    /// The outline a morph comes from, sampled round its middle (the shapes are all radii round it).
    private static let samples = 180

    private let outline = CAShapeLayer()
    private let pip = CAShapeLayer()

    /// The big circle: morphing from `fromRadii` (the outline as it was when the shape changed, maybe mid-morph itself)
    /// to the shape's own, `morph` of the way there.
    private var fromRadii: [CGFloat]
    private var toProfile: DualRoundVideoShapeProfile
    private var morph = IconSpring(value: 1.0, stiffness: 260.0, damping: 18.0)
    /// Where the small circle is: its angle round the big one's middle (y down — π/4 its lower right, 3π/4 lower left,
    /// 5π/4 upper left, 7π/4 upper right). The gap is centred on it.
    private var angle = IconSpring(value: 7.0 * .pi / 4.0, stiffness: 250.0, damping: 25.0)
    private var link: CADisplayLink?
    private var lastTick: CFTimeInterval = 0.0

    override init(frame: CGRect) {
        self.fromRadii = Array(repeating: 1.0, count: Self.samples)
        self.toProfile = DualRoundVideoShape.circle.profile
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        for layer in [self.outline, self.pip] {
            layer.fillColor = nil
            layer.lineWidth = DualVideoMessageIcons.lineWidth
            layer.lineCap = .round
            layer.lineJoin = .round
            self.layer.addSublayer(layer)
        }
        self.applyInk(animated: false)
        self.registerForTraitChanges(UIView.themeTraits) { (self: DualShapeIconView, _) in
            self.applyInk(animated: false)
        }
        let side = 2.0 * Self.pipRadius
        self.pip.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        self.pip.path = CGPath(ellipseIn: self.pip.bounds, transform: nil)
        self.redraw()
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.link?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.outline.frame = self.bounds
    }

    /// The big circle's radius at `angle` as it is now (as a fraction of its own).
    private func currentRadius(at angle: CGFloat) -> CGFloat {
        let to = self.toProfile.radius(at: angle)
        let t = self.morph.value
        guard t != 1.0 else {
            return to
        }
        let turns = angle / (2.0 * .pi)
        let position = (turns - floor(turns)) * CGFloat(Self.samples)
        let index = Int(position) % Self.samples
        let fraction = position - floor(position)
        let from = self.fromRadii[index] + (self.fromRadii[(index + 1) % Self.samples] - self.fromRadii[index]) * fraction
        return from + (to - from) * t
    }

    /// Three quarters of the outline, round from the gap's one side to its other (always the same number of points),
    /// and the small circle in the gap.
    private func redraw() {
        let start = self.angle.value + .pi / 4.0
        let count = 90
        let points = (0 ... count).map { step -> CGPoint in
            let angle = start + CGFloat(step) / CGFloat(count) * 1.5 * .pi
            let r = Self.radius * self.currentRadius(at: angle)
            return CGPoint(x: Self.middle.x + r * cos(angle), y: Self.middle.y + r * sin(angle))
        }
        let path = CGMutablePath()
        path.addLines(between: points)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.outline.path = path
        self.pip.position = CGPoint(x: Self.middle.x + Self.pipDistance * cos(self.angle.value), y: Self.middle.y + Self.pipDistance * sin(self.angle.value))
        CATransaction.commit()
    }

    func setShape(_ shape: DualRoundVideoShape, animated: Bool) {
        // (From the outline as it shows now: mid-morph too.)
        self.fromRadii = (0 ..< Self.samples).map { self.currentRadius(at: 2.0 * .pi * CGFloat($0) / CGFloat(Self.samples)) }
        self.toProfile = shape.profile
        guard animated, self.window != nil else {
            self.morph.settle(at: 1.0)
            self.redraw()
            return
        }
        self.morph.value = 0.0
        self.morph.velocity = 0.0
        self.morph.target = 1.0
        self.run()
    }

    /// The small circle to `corner`'s side of the big one: round it the shorter way (half a turn away: clockwise).
    func setCorner(_ corner: DualRoundVideoCorner, animated: Bool) {
        var target: CGFloat
        switch corner {
        case .bottomRight:
            target = 0.25 * .pi
        case .bottomLeft:
            target = 0.75 * .pi
        case .topLeft:
            target = 1.25 * .pi
        case .topRight:
            target = 1.75 * .pi
        }
        let from = self.angle.value
        while target - from > .pi + 0.001 {
            target -= 2.0 * .pi
        }
        while target - from <= -.pi + 0.001 {
            target += 2.0 * .pi
        }
        guard abs(target - self.angle.target) > 0.001 else {
            return
        }
        guard animated, self.window != nil else {
            self.angle.settle(at: target)
            self.redraw()
            return
        }
        self.angle.target = target
        self.run()
    }

    private func run() {
        guard self.link == nil else {
            return
        }
        let link = CADisplayLink(target: IconLinkTarget(self), selector: #selector(IconLinkTarget.tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        self.lastTick = CACurrentMediaTime()
    }

    fileprivate func tick() {
        let now = CACurrentMediaTime()
        let dt = min(max(CGFloat(now - self.lastTick), 0.0), 1.0 / 30.0)
        self.lastTick = now
        self.morph.step(dt)
        self.angle.step(dt)
        self.redraw()
        if self.morph.isSettled, self.angle.isSettled {
            self.link?.invalidate()
            self.link = nil
        }
    }

    /// The lines' colour (white on Dual's blue glass, else the panels' ink).
    private var ink = DualVideoMessageColors.primaryText

    func setColor(_ color: UIColor, animated: Bool) {
        self.ink = color
        self.applyInk(animated: animated)
    }

    private func applyInk(animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        CATransaction.setAnimationDuration(0.22)
        self.outline.strokeColor = self.themed(self.ink)
        self.pip.strokeColor = self.themed(self.ink)
        CATransaction.commit()
    }
}

/// A damped spring for the Dual icon's morph and turn, stepped frame by frame (in small steps: steady at any frame rate).
@available(iOS 17.0, *)
private struct IconSpring {
    var value: CGFloat
    var target: CGFloat
    var velocity: CGFloat = 0.0
    let stiffness: CGFloat
    let damping: CGFloat

    init(value: CGFloat, stiffness: CGFloat, damping: CGFloat) {
        self.value = value
        self.target = value
        self.stiffness = stiffness
        self.damping = damping
    }

    var isSettled: Bool {
        return self.value == self.target && self.velocity == 0.0
    }

    mutating func settle(at value: CGFloat) {
        self.value = value
        self.target = value
        self.velocity = 0.0
    }

    mutating func step(_ dt: CGFloat) {
        var left = dt
        while left > 0.0 {
            let h = min(left, 1.0 / 240.0)
            self.velocity += (-self.stiffness * (self.value - self.target) - self.damping * self.velocity) * h
            self.value += self.velocity * h
            left -= h
        }
        // At rest: exactly there, so it stops changing.
        if abs(self.value - self.target) < 0.0005, abs(self.velocity) < 0.005 {
            self.settle(at: self.target)
        }
    }
}

/// The Dual icon's display link target (weak: the link would keep the icon alive).
@available(iOS 17.0, *)
private final class IconLinkTarget: NSObject {
    private weak var icon: DualShapeIconView?

    init(_ icon: DualShapeIconView) {
        self.icon = icon
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let icon = self.icon else {
            link.invalidate()
            return
        }
        icon.tick()
    }
}

// MARK: - Preview timeline (Figma DualVideoMessage_3)

/// The recorded message on a glass pill: a strip of its frames between two trim handles, the length kept in a
/// small frosted pill in the middle. The send button sits on the pill's right end (it is the record button,
/// condensed). A handle dragged in trims the message: the strip keeps only the part between the handles — one
/// block, its ends rounded as the strip's are — and what the handle cuts off turns to dust. Telegram counterpart:
/// the video message preview's scrubber (`MediaScrubberComponent`, trimming).
@available(iOS 17.0, *)
final class PreviewTimelineView: UIView, UIGestureRecognizerDelegate {
    enum Handle {
        case start
        case end
    }

    /// Live glass: it answers the finger (the frames over it let touches through; the handles' pan is this view's).
    let background = GlassBackgroundView(interactive: true)
    /// A handle grabbed or moved (the part kept, as fractions of the message, and the handle), or let go (nil).
    var onTrim: ((_ kept: ClosedRange<CGFloat>, _ moving: Handle?) -> Void)?
    /// The shortest the message can be trimmed to (seconds).
    var minimumDuration: Double = 1.0
    private(set) var kept: ClosedRange<CGFloat> = 0.0 ... 1.0
    private var duration: Double = 0.0

    private let content = UIView()
    private let strip = UIView()
    /// The frames, shown only where they are kept.
    private let frames = UIView()
    private let framesMask = CAShapeLayer()
    private var frameViews: [UIImageView] = []
    private let leftShade = CAGradientLayer()
    private let rightShade = CAGradientLayer()
    private let leftHandle = UIView()
    private let rightHandle = UIView()
    private let durationPill = UIView()
    /// The length (with the play glyph) on a glass island of its own, over the frames.
    private let durationGlass = GlassBackgroundView()
    private let playIcon = UIImageView()
    private let durationLabel = DualVideoMessageTextView()
    /// The send button on the island's right end, in its glass: the record button condenses into it and hands
    /// over to it (the same look, the same place), so it swells with the island under a finger.
    private let sendCapsule = UIView()
    /// The cut-off dust: made at the first trim (its shader is compiled in the background ahead of it, never on
    /// the way into the camera).
    private var dust: TrimDustView?
    private let pan = UIPanGestureRecognizer()
    private var grabbed: (handle: Handle, x: CGFloat)?
    private var isAtLimit = false
    private let feedback = UIImpactFeedbackGenerator(style: .light)
    /// The strip comes in once: when the island is up (`showContent`) and the frames are there, whichever is last.
    private var canShowContent = false
    private var hasFrames = false
    private var isContentShown = false

    /// Figma (286pt pill): a 232 × 36 strip, 2pt from the pill's left end and 52pt from its right end (room
    /// for the send button); on narrower phones the strip gives way.
    static let stripHeight: CGFloat = 36.0
    static let stripInsets = (left: CGFloat(2.0), right: CGFloat(52.0))
    /// The strip's frames are about square: 6 on a phone's row, more on a wider one (a big screen's), never stretched
    /// into slivers of the picture.
    static let minFrameCount = 6
    var frameCount: Int {
        let width = max(0.0, self.bounds.width - Self.stripInsets.left - Self.stripInsets.right)
        return max(Self.minFrameCount, Int((width / Self.stripHeight).rounded()))
    }
    /// A handle's bar is this far in from its end of the kept block (and 3pt wide).
    private static let handleInset: CGFloat = 10.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.background)
        self.content.isUserInteractionEnabled = false
        // In the glass: the frames, the handles, the length and the send button swell with it under a finger.
        self.background.contentView.addSubview(self.content)

        self.content.addSubview(self.strip)
        self.frames.layer.mask = self.framesMask
        self.strip.addSubview(self.frames)
        // (Shown and hidden as one: the strip, not its frames one by one.)
        self.frames.alpha = 0.0
        self.setFrameViewCount(Self.minFrameCount)
        for (shade, flipped) in [(self.leftShade, false), (self.rightShade, true)] {
            shade.opacity = 0.0
            shade.colors = [UIColor(white: 0.0, alpha: 0.1).cgColor, UIColor(white: 0.0, alpha: 0.0).cgColor]
            shade.startPoint = CGPoint(x: flipped ? 1.0 : 0.0, y: 0.5)
            shade.endPoint = CGPoint(x: flipped ? 0.0 : 1.0, y: 0.5)
            self.frames.layer.addSublayer(shade)
        }
        for handle in [self.leftHandle, self.rightHandle] {
            handle.backgroundColor = .white
            handle.layer.cornerRadius = 1.5
            handle.alpha = 0.0
            self.strip.addSubview(handle)
        }

        self.durationPill.alpha = 0.0
        self.durationGlass.isUserInteractionEnabled = false
        self.durationPill.addSubview(self.durationGlass)
        self.strip.addSubview(self.durationPill)
        self.updatePlayIcon()
        self.registerForTraitChanges([UITraitDisplayScale.self, UITraitUserInterfaceStyle.self]) { (self: PreviewTimelineView, _) in
            self.updatePlayIcon()
        }
        self.playIcon.alpha = 0.85
        self.durationPill.addSubview(self.playIcon)
        self.durationLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .semibold)
        self.durationLabel.textColor = DualVideoMessageColors.primaryText.withAlphaComponent(0.85)
        self.durationPill.addSubview(self.durationLabel)

        self.sendCapsule.backgroundColor = DualVideoMessageColors.accent
        self.sendCapsule.layer.cornerRadius = RecordButtonView.sendSize.height / 2.0
        self.sendCapsule.layer.cornerCurve = .continuous
        self.sendCapsule.alpha = 0.0
        let plane = UIImageView(image: PaperPlane.image(scale: RecordButtonView.capsulePlaneScale, color: .white))
        plane.contentMode = .center
        plane.frame = CGRect(origin: .zero, size: RecordButtonView.sendSize)
        self.sendCapsule.addSubview(plane)
        self.content.addSubview(self.sendCapsule)

        self.pan.addTarget(self, action: #selector(self.panned(_:)))
        self.pan.delegate = self
        self.addGestureRecognizer(self.pan)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    /// The whole message's length (the pill shows the part kept).
    func setDuration(_ duration: Double) {
        self.duration = duration
        self.updateDurationLabel()
    }

    private func updateDurationLabel() {
        let seconds = Int((self.duration * Double(self.kept.upperBound - self.kept.lowerBound)).rounded())
        self.durationLabel.attributedText = NSAttributedString(string: String(format: "%d:%02d", seconds / 60, seconds % 60), attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 13.0, weight: .semibold),
            .kern: -0.078,
            .foregroundColor: DualVideoMessageColors.primaryText.withAlphaComponent(0.85)
        ])
        self.setNeedsLayout()
    }

    /// Frames of the message, left to right. The first ones come in with the strip (see `showContent`); later ones (the
    /// message changed) dissolve into the ones there.
    func setFrames(_ images: [UIImage]) {
        guard !images.isEmpty else {
            return
        }
        self.frameImages = images
        for (index, view) in self.frameViews.enumerated() {
            let image = images[min(images.count - 1, index * images.count / self.frameViews.count)]
            if self.isContentShown {
                UIView.transition(with: view, duration: 0.2, options: [.transitionCrossDissolve, .allowUserInteraction]) {
                    view.image = image
                }
            } else {
                view.image = image
            }
        }
        self.hasFrames = true
        self.showContentIfReady()
    }

    /// The frames last given, for cells that come or go with a new width.
    private var frameImages: [UIImage] = []

    /// As many cells as there are frames for this width, the pictures there spread over them again (at once).
    private func setFrameViewCount(_ count: Int) {
        while self.frameViews.count < count {
            let view = UIImageView()
            view.contentMode = .scaleAspectFill
            view.clipsToBounds = true
            self.frames.addSubview(view)
            self.frameViews.append(view)
        }
        while self.frameViews.count > count {
            self.frameViews.removeLast().removeFromSuperview()
        }
        let images = self.frameImages
        guard !images.isEmpty else {
            return
        }
        for (index, view) in self.frameViews.enumerated() {
            view.image = images[min(images.count - 1, index * images.count / self.frameViews.count)]
        }
    }

    /// The island is up (it has taken over from the timer): its strip comes in as soon as it has its frames.
    func showContent() {
        self.canShowContent = true
        self.showContentIfReady()
    }

    /// The strip comes in as one, all of it at once: into focus out of a soft blur, settling from a hair small, the
    /// handles with it, the length popping up over it a beat later. (Frame by frame, sliding in one after another, it
    /// read as blocks.) Never a grey strip before the frames.
    private func showContentIfReady() {
        guard self.canShowContent, self.hasFrames, !self.isContentShown else {
            return
        }
        self.isContentShown = true
        let frames = self.frames
        frames.alpha = 0.0
        frames.transform = CGAffineTransform(scaleX: 0.97, y: 0.97)
        UIView.animate(withDuration: 0.22, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
            frames.alpha = 1.0
            self.leftHandle.alpha = 1.0
            self.rightHandle.alpha = 1.0
        }
        UIView.animate(springDuration: 0.4, bounce: 0.12, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction]) {
            frames.transform = .identity
        }
        Self.focus(frames.layer, from: 7.0, duration: 0.3)
        for shade in [self.leftShade, self.rightShade] {
            shade.opacity = 1.0
        }
        let pill = self.durationPill
        pill.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        UIView.animate(withDuration: 0.16, delay: 0.08, options: [.curveEaseOut, .allowUserInteraction]) {
            pill.alpha = 1.0
        }
        UIView.animate(springDuration: 0.42, bounce: 0.3, initialSpringVelocity: 0.0, delay: 0.08, options: [.allowUserInteraction]) {
            pill.transform = .identity
        }
    }

    /// A layer coming into focus: Core Animation's own Gaussian blur (as Telegram's `CALayer.blur()`), from `radius` to
    /// none, then off it.
    private static func focus(_ layer: CALayer, from radius: CGFloat, duration: Double) {
        guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type, filterClass.responds(to: NSSelectorFromString("filterWithName:")), let blur = filterClass.perform(NSSelectorFromString("filterWithName:"), with: "gaussianBlur")?.takeUnretainedValue() as? NSObject else {
            return
        }
        blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
        layer.filters = [blur]
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak layer] in
            layer?.filters = nil
        }
        let animation = CABasicAnimation(keyPath: "filters.gaussianBlur.inputRadius")
        animation.fromValue = radius
        animation.toValue = 0.0
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.0, 0.2, 1.0)
        layer.add(animation, forKey: "focus")
        CATransaction.commit()
    }

    func setContentAlpha(_ alpha: CGFloat) {
        self.content.alpha = alpha
    }

    /// The send button is the island's from now on (the record button, condensed into it, hands over), or no
    /// longer (it goes back to being the record button).
    func setSendShown(_ shown: Bool) {
        self.sendCapsule.alpha = shown ? 1.0 : 0.0
    }

    /// The send button, where the chat's send menu opens.
    var sendButtonView: UIView {
        return self.sendCapsule
    }

    /// Short squash on tap (send).
    func bumpSend() {
        Nudge.add("transform.scale", peak: -0.12, to: self.sendCapsule.layer)
    }

    /// The length pill's play glyph, drawn for this screen's scale and theme (again when either changes).
    private func updatePlayIcon() {
        let play = UIBezierPath()
        play.move(to: CGPoint(x: 0.0, y: 9.5995))
        play.addLine(to: CGPoint(x: 0.0, y: 0.8346))
        play.addCurve(to: CGPoint(x: 1.2532, y: 0.1148), controlPoint1: CGPoint(x: 0.0, y: 0.1914), controlPoint2: CGPoint(x: 0.6977, y: -0.2093))
        play.addLine(to: CGPoint(x: 8.766, y: 4.4972))
        play.addCurve(to: CGPoint(x: 8.766, y: 5.9369), controlPoint1: CGPoint(x: 9.3173, y: 4.8188), controlPoint2: CGPoint(x: 9.3173, y: 5.6153))
        play.addLine(to: CGPoint(x: 1.2532, y: 10.3193))
        play.addCurve(to: CGPoint(x: 0.0, y: 9.5995), controlPoint1: CGPoint(x: 0.6977, y: 10.6434), controlPoint2: CGPoint(x: 0.0, y: 10.2427))
        play.close()
        self.playIcon.image = DualVideoMessageIcons.image(play, size: CGSize(width: 9.18, height: 10.43), color: DualVideoMessageColors.primaryText, traitCollection: self.traitCollection)
    }

    /// For the next take (the recording went on): all of it kept again, no frames until they come.
    func reset() {
        self.grabbed = nil
        self.kept = 0.0 ... 1.0
        self.leftHandle.transform = .identity
        self.rightHandle.transform = .identity
        self.dust?.removeFromSuperview()
        self.dust = nil
        self.canShowContent = false
        self.hasFrames = false
        self.isContentShown = false
        self.frames.layer.removeAllAnimations()
        self.frames.layer.filters = nil
        self.frames.alpha = 0.0
        self.frames.transform = .identity
        self.frameImages = []
        for view in self.frameViews {
            view.layer.removeAllAnimations()
            view.image = nil
        }
        for view in [self.leftHandle, self.rightHandle, self.durationPill] {
            view.layer.removeAllAnimations()
            view.alpha = 0.0
        }
        self.durationPill.transform = .identity
        for shade in [self.leftShade, self.rightShade] {
            shade.opacity = 0.0
        }
        self.updateDurationLabel()
        self.layoutTrim()
    }

    /// Content grows in from a little smaller (after the timer panel has flowed into this pill).
    func setContentScale(_ scale: CGFloat) {
        self.content.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    // MARK: Trimming

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === self.pan else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        let velocity = self.pan.velocity(in: self)
        return abs(velocity.x) > abs(velocity.y) && self.handle(at: self.pan.location(in: self.strip)) != nil
    }

    /// The handle a finger is for: the nearer one, if it is near (on either side of it).
    private func handle(at point: CGPoint) -> Handle? {
        let width = self.strip.bounds.width
        guard self.isContentShown, width > 0.0, point.y > -24.0, point.y < Self.stripHeight + 24.0 else {
            return nil
        }
        let start = abs(point.x - (self.kept.lowerBound * width + Self.handleInset + 1.5))
        let end = abs(point.x - (self.kept.upperBound * width - Self.handleInset - 1.5))
        guard min(start, end) < 36.0 else {
            return nil
        }
        return start <= end ? .start : .end
    }

    @objc private func panned(_ recognizer: UIPanGestureRecognizer) {
        switch recognizer.state {
        case .began:
            // (Where the finger came down, not where it is once the pan has begun.)
            let point = recognizer.location(in: self.strip)
            let translation = recognizer.translation(in: self.strip)
            guard let handle = self.handle(at: CGPoint(x: point.x - translation.x, y: point.y - translation.y)) ?? self.handle(at: point) else {
                return
            }
            self.grab(handle)
            self.moveGrabbed(by: translation.x)
        case .changed:
            self.moveGrabbed(by: recognizer.translation(in: self.strip).x)
        default:
            self.letGo()
        }
    }

    private func grab(_ handle: Handle) {
        self.grabbed = (handle, (handle == .start ? self.kept.lowerBound : self.kept.upperBound) * self.strip.bounds.width)
        self.isAtLimit = false
        self.feedback.impactOccurred(intensity: 0.5)
        self.prepareDust()
        self.setGrabbed(handle, true)
        self.onTrim?(self.kept, handle)
    }

    private func letGo() {
        guard let grabbed = self.grabbed else {
            return
        }
        self.grabbed = nil
        self.setGrabbed(grabbed.handle, false)
        self.onTrim?(self.kept, nil)
    }

    #if DEBUG
    /// Debug scripts: a finger on `handle`, dragging it to `fraction` of the strip; nil lets go.
    func debugDrag(_ handle: Handle, to fraction: CGFloat?) {
        guard let fraction else {
            self.letGo()
            return
        }
        if self.grabbed == nil {
            self.grab(handle)
        }
        if let grabbed = self.grabbed {
            self.moveGrabbed(by: fraction * self.strip.bounds.width - grabbed.x)
        }
    }
    #endif

    private func moveGrabbed(by translation: CGFloat) {
        let width = self.strip.bounds.width
        guard let grabbed = self.grabbed, width > 0.0 else {
            return
        }
        // At least the shortest message, and room for both handles.
        let minimum = min(max(CGFloat(self.minimumDuration / max(self.duration, 0.001)) * width, 2.0 * Self.handleInset + 24.0), width)
        let x = grabbed.x + translation
        let limited: CGFloat
        var kept = self.kept
        switch grabbed.handle {
        case .start:
            limited = min(max(x, 0.0), self.kept.upperBound * width - minimum)
            kept = max(limited / width, 0.0) ... self.kept.upperBound
        case .end:
            limited = max(min(x, width), self.kept.lowerBound * width + minimum)
            kept = self.kept.lowerBound ... min(limited / width, 1.0)
        }
        // A firmer click as it reaches the end, or the shortest the message can be.
        let isAtLimit = abs(limited - x) > 0.5
        if isAtLimit, !self.isAtLimit {
            self.feedback.impactOccurred(intensity: 0.9)
        }
        self.isAtLimit = isAtLimit
        guard kept != self.kept else {
            return
        }
        self.kept = kept
        self.updateDurationLabel()
        self.layoutTrim()
        self.dust?.setKept(self.dustRange)
        self.onTrim?(kept, grabbed.handle)
    }

    /// The grabbed handle's bar grows a little under the finger.
    private func setGrabbed(_ handle: Handle, _ grabbed: Bool) {
        let view = handle == .start ? self.leftHandle : self.rightHandle
        UIView.animate(springDuration: 0.3, bounce: 0.3, initialSpringVelocity: 0.0, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            view.transform = grabbed ? CGAffineTransform(scaleX: 1.2, y: 1.5) : .identity
        }
    }

    /// The kept block in the dust's coordinates.
    private var dustRange: ClosedRange<CGFloat> {
        guard let dust = self.dust else {
            return 0.0 ... 0.0
        }
        let origin = self.frames.convert(CGPoint.zero, to: dust).x
        let width = self.frames.bounds.width
        return origin + self.kept.lowerBound * width ... origin + self.kept.upperBound * width
    }

    /// The whole strip (its frames, rounded ends clear), for the dust to break off from.
    private func prepareDust() {
        if self.dust == nil, let dust = TrimDustView.make() {
            // Over everything around the pill: the dust flies up and out of it.
            self.addSubview(dust)
            self.dust = dust
        }
        guard let dust = self.dust, self.frames.bounds.width > 0.0 else {
            return
        }
        dust.frame = self.bounds.insetBy(dx: -90.0, dy: -160.0)
        dust.layoutIfNeeded()
        let size = self.frames.bounds.size
        let image = UIGraphicsImageRenderer(size: size).image { context in
            UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: Self.stripHeight / 2.0).addClip()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let mask = self.frames.layer.mask
            self.frames.layer.mask = nil
            self.frames.layer.render(in: context.cgContext)
            self.frames.layer.mask = mask
            CATransaction.commit()
        }
        guard let picture = image.cgImage else {
            return
        }
        dust.setPicture(picture, rect: self.frames.convert(self.frames.bounds, to: dust), kept: self.dustRange)
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        self.background.frame = self.bounds
        self.content.bounds = self.bounds
        self.content.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        let stripSize = CGSize(width: max(0.0, self.bounds.width - Self.stripInsets.left - Self.stripInsets.right), height: Self.stripHeight)
        self.strip.frame = CGRect(x: Self.stripInsets.left, y: (self.bounds.height - stripSize.height) / 2.0, width: stripSize.width, height: stripSize.height)
        // (Bounds and centre: it comes in with a transform.)
        self.frames.bounds = CGRect(origin: .zero, size: self.strip.bounds.size)
        self.frames.center = CGPoint(x: self.strip.bounds.midX, y: self.strip.bounds.midY)
        if self.frameViews.count != self.frameCount {
            UIView.performWithoutAnimation {
                self.setFrameViewCount(self.frameCount)
            }
        }
        let cell = stripSize.width / CGFloat(self.frameViews.count)
        for (index, view) in self.frameViews.enumerated() {
            // (Bounds and centre: they unroll in with a transform.)
            view.bounds = CGRect(x: 0.0, y: 0.0, width: cell + 0.5, height: stripSize.height)
            view.center = CGPoint(x: (CGFloat(index) + 0.5) * cell + 0.25, y: stripSize.height / 2.0)
        }
        self.durationLabel.sizeToFit()
        let pillSize = CGSize(width: 23.0 + ceil(self.durationLabel.bounds.width) + 9.0, height: 22.0)
        self.durationPill.bounds = CGRect(origin: .zero, size: pillSize)
        self.durationGlass.frame = self.durationPill.bounds
        self.playIcon.frame = CGRect(x: 10.0, y: (pillSize.height - 10.43) / 2.0, width: 9.18, height: 10.43)
        let scale = max(self.traitCollection.displayScale, 1.0)
        self.durationLabel.frame.origin = CGPoint(x: 23.0, y: ((pillSize.height - self.durationLabel.bounds.height) / 2.0 * scale).rounded() / scale)
        // (Where the camera screen puts the record button's send capsule: 5pt in from the end, its centre 17pt in.)
        self.sendCapsule.bounds = CGRect(origin: .zero, size: RecordButtonView.sendSize)
        self.sendCapsule.center = CGPoint(x: self.bounds.width - 5.0 - 17.0, y: self.bounds.midY)
        self.layoutTrim()
    }

    /// The kept block: the frames' mask, the shades and handles at its ends, the length in its middle.
    private func layoutTrim() {
        let size = self.strip.bounds.size
        let low = self.kept.lowerBound * size.width
        let high = self.kept.upperBound * size.width
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.framesMask.frame = self.frames.bounds
        let block = CGRect(x: low, y: 0.0, width: high - low, height: size.height)
        self.framesMask.path = UIBezierPath(roundedRect: block, cornerRadius: min(Self.stripHeight / 2.0, block.width / 2.0)).cgPath
        self.leftShade.frame = CGRect(x: low, y: 0.0, width: 24.0, height: size.height)
        self.rightShade.frame = CGRect(x: high - 24.0, y: 0.0, width: 24.0, height: size.height)
        CATransaction.commit()
        // (Bounds and centre: the bars grow under a finger.)
        self.leftHandle.bounds = CGRect(x: 0.0, y: 0.0, width: 3.0, height: 12.0)
        self.leftHandle.center = CGPoint(x: low + Self.handleInset + 1.5, y: size.height / 2.0)
        self.rightHandle.bounds = CGRect(x: 0.0, y: 0.0, width: 3.0, height: 12.0)
        self.rightHandle.center = CGPoint(x: high - Self.handleInset - 1.5, y: size.height / 2.0)
        let pillWidth = self.durationPill.bounds.width
        let middle = min(max((low + high) / 2.0 + 0.5, pillWidth / 2.0 + 2.0), size.width - pillWidth / 2.0 - 2.0)
        // (Its left edge on a whole point, its text with it.)
        self.durationPill.center = CGPoint(x: (middle - pillWidth / 2.0).rounded() + pillWidth / 2.0, y: size.height / 2.0)
    }
}

// MARK: - Glass circle button

/// 40pt glass button with a 30pt glyph (Figma "Button": trash, "continue recording").
@available(iOS 17.0, *)
final class GlassIconButton: HighlightableButton {
    /// Live glass (iOS 26+): it answers a touch itself, as the system's glass buttons do — lights up and swells
    /// under the finger — while the touch goes on to the button.
    let glass = GlassBackgroundView(interactive: true)
    /// The icon, in the glass: it swells with it.
    let glyphView = UIImageView()
    /// Stretched taller than wide, the icon stays where a round island's is, at its bottom (else: in the middle) — or,
    /// stretched down rather than up, at its top.
    var keepsGlyphAtBottom = false
    var keepsGlyphAtTop = false

    convenience init(glyph: UIImage?) {
        self.init(type: .custom)
        self.insertSubview(self.glass, at: 0)
        self.glyphView.contentMode = .center
        self.glass.contentView.addSubview(self.glyphView)
        if #available(iOS 26.0, *) {
            // The glass takes the touch (to answer it); a tap on it is still the button's.
            self.pressedScale = 1.0
            self.pressedAlpha = 1.0
            let tap = UITapGestureRecognizer(target: self, action: #selector(self.glassTapped))
            tap.cancelsTouchesInView = false
            self.addGestureRecognizer(tap)
        } else {
            self.glass.isUserInteractionEnabled = false
        }
        self.setGlyph(glyph)
        self.tintColor = DualVideoMessageColors.primaryText
        // Full ink, as every icon on the screen ("continue recording"'s, dimmer, looked lighter than its neighbours').
        self.glyphView.alpha = 1.0
    }

    func setGlyph(_ glyph: UIImage?) {
        self.glyphView.image = glyph?.withRenderingMode(.alwaysTemplate)
    }

    /// A Premium lock on its edge, at the top right (nil: none yet).
    private(set) var lockBadge: PremiumLockBadgeView?
    /// The lock's size (smaller on a smaller button).
    var lockBadgeSide: CGFloat = 24.0

    /// Locked: a Premium lock sits on its edge — the button still takes taps (its owner opens the paywall). Unlocked,
    /// the lock opens and goes.
    func setLocked(_ locked: Bool, animated: Bool) {
        if locked, self.lockBadge == nil {
            let badge = PremiumLockBadgeView(side: self.lockBadgeSide)
            badge.setLocked(false, animated: false)
            // Part of the island: it comes and goes with its glass.
            badge.setHostShown(self.glass.isMaterialized)
            self.glass.onMaterialize = { [weak badge] materialized in
                badge?.setHostShown(materialized)
            }
            self.addSubview(badge)
            self.lockBadge = badge
            self.setNeedsLayout()
            self.layoutIfNeeded()
        }
        self.lockBadge?.setLocked(locked, animated: animated)
    }

    /// The lock it shows now, where it is on its glass's content (`glass.contentView`, as a picture of it has it): a
    /// pour carries it with the island.
    var shownLocks: [(center: CGPoint, side: CGFloat)] {
        guard let badge = self.lockBadge, badge.isShown else {
            return []
        }
        return [(self.convert(badge.center, to: self.glass.contentView), self.lockBadgeSide)]
    }

    override func tintColorDidChange() {
        super.tintColorDidChange()
        self.glyphView.tintColor = self.tintColor
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.glass.frame = self.bounds
        self.sendSubviewToBack(self.glass)
        if let badge = self.lockBadge {
            badge.bounds = CGRect(x: 0.0, y: 0.0, width: self.lockBadgeSide, height: self.lockBadgeSide)
            badge.center = PremiumLockBadgeView.center(on: self.bounds)
            self.bringSubviewToFront(badge)
        }
        // (Bounds and centre: the icon gets transforms as it animates.)
        if self.keepsGlyphAtBottom || self.keepsGlyphAtTop {
            let side = self.bounds.width
            self.glyphView.bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
            self.glyphView.center = CGPoint(x: self.bounds.midX, y: self.keepsGlyphAtTop ? side / 2.0 : self.bounds.height - side / 2.0)
        } else {
            self.glyphView.bounds = CGRect(origin: .zero, size: self.bounds.size)
            self.glyphView.center = CGPoint(x: self.bounds.midX, y: self.bounds.midY)
        }
    }

    @objc private func glassTapped() {
        if self.isEnabled {
            self.sendActions(for: .touchUpInside)
        }
    }
}

// MARK: - Trash icon

/// The SF "trash" glyph cut into its lid and its bin, so the lid can swing open while the dust pours in
/// and slam shut with a gulp at the end. Telegram counterpart: the animated trash of message deletion.
@available(iOS 17.0, *)
final class TrashIconView: UIView {
    private let lidView = UIImageView()
    private let binView = UIImageView()
    private var glyphSize: CGSize = .zero
    private var lidHeight: CGFloat = 0.0
    private var pixelScale: CGFloat = 3.0
    /// The lid's hinge (left end of its bar), in the lid image's unit coordinates.
    private var hinge = CGPoint(x: 0.08, y: 0.86)
    private var laidOutSize: CGSize = .zero

    init(pointSize: CGFloat = 17.0) {
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false
        self.addSubview(self.binView)
        self.addSubview(self.lidView)
        self.makeGlyph(pointSize: pointSize)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    private var binHeight: CGFloat {
        return self.glyphSize.height - self.lidHeight
    }

    private func makeGlyph(pointSize: CGFloat) {
        let configuration = UIImage.SymbolConfiguration(pointSize: pointSize, weight: .regular)
        guard let symbol = UIImage(systemName: "trash", withConfiguration: configuration) else {
            return
        }
        let format = UIGraphicsImageRendererFormat.preferred()
        let scale = format.scale
        let rendered = UIGraphicsImageRenderer(size: symbol.size, format: format).image { _ in
            symbol.withTintColor(.black, renderingMode: .alwaysOriginal).draw(at: .zero)
        }
        guard let image = rendered.cgImage else {
            return
        }
        let width = image.width
        let height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else {
            return
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else {
            return
        }
        let rowBytes = context.bytesPerRow
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        let alpha = { (index: Int) -> UInt8 in pixels[(index / width) * rowBytes + index % width] }
        // Rows top-down. The lid's bar is the heaviest row of the upper half; the lid ends where it thins out.
        let sums = (0 ..< height).map { y in (0 ..< width).reduce(0) { $0 + Int(alpha(y * width + $1)) } }
        guard let bar = (0 ..< height / 2).max(by: { sums[$0] < sums[$1] }) else {
            return
        }
        var split = bar
        while split < height - 1, sums[split] * 5 >= sums[bar] * 2 {
            split += 1
        }
        var left = 0
        while left < width - 1, alpha(bar * width + left) < 128 {
            left += 1
        }
        guard split > 0, split < height,
              let lid = image.cropping(to: CGRect(x: 0, y: 0, width: width, height: split)),
              let bin = image.cropping(to: CGRect(x: 0, y: split, width: width, height: height - split)) else {
            return
        }
        self.lidView.image = UIImage(cgImage: lid, scale: scale, orientation: .up).withRenderingMode(.alwaysTemplate)
        self.binView.image = UIImage(cgImage: bin, scale: scale, orientation: .up).withRenderingMode(.alwaysTemplate)
        self.pixelScale = scale
        self.glyphSize = CGSize(width: CGFloat(width) / scale, height: CGFloat(height) / scale)
        self.lidHeight = CGFloat(split) / scale
        self.hinge = CGPoint(x: (CGFloat(left) + 2.0) / CGFloat(width), y: (CGFloat(bar) + 0.5) / CGFloat(split))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard self.bounds.size != self.laidOutSize, self.glyphSize != .zero else {
            return
        }
        self.laidOutSize = self.bounds.size
        let round = { (value: CGFloat) in (value * self.pixelScale).rounded() / self.pixelScale }
        let origin = CGPoint(x: round((self.bounds.width - self.glyphSize.width) / 2.0), y: round((self.bounds.height - self.glyphSize.height) / 2.0))
        // The bin squashes from its bottom; the lid turns around its hinge.
        self.binView.layer.anchorPoint = CGPoint(x: 0.5, y: 1.0)
        self.binView.bounds = CGRect(x: 0.0, y: 0.0, width: self.glyphSize.width, height: self.binHeight)
        self.binView.center = CGPoint(x: origin.x + self.glyphSize.width / 2.0, y: origin.y + self.glyphSize.height)
        self.lidView.layer.anchorPoint = self.hinge
        self.lidView.bounds = CGRect(x: 0.0, y: 0.0, width: self.glyphSize.width, height: self.lidHeight)
        self.lidView.center = CGPoint(x: origin.x + self.hinge.x * self.glyphSize.width, y: origin.y + self.hinge.y * self.lidHeight)
    }

    /// The lid swings open on its hinge (towards the incoming dust) and rattles in the draught.
    func openLid(delay: Double = 0.0) {
        UIView.animate(springDuration: 0.34, bounce: 0.35, initialSpringVelocity: 0.0, delay: delay, options: [.beginFromCurrentState], animations: {
            self.lidView.transform = CGAffineTransform(translationX: 0.0, y: -1.5).rotated(by: -0.62)
            self.binView.transform = CGAffineTransform(scaleX: 1.05, y: 1.07)
        })
        let rattle = CABasicAnimation(keyPath: "transform.rotation.z")
        rattle.fromValue = -0.07
        rattle.toValue = 0.07
        rattle.isAdditive = true
        rattle.autoreverses = true
        rattle.duration = 0.045
        rattle.repeatCount = .infinity
        rattle.beginTime = self.lidView.layer.convertTime(CACurrentMediaTime(), from: nil) + delay + 0.3
        self.lidView.layer.add(rattle, forKey: "rattle")
    }

    /// The lid slams shut; the bin squashes under it and springs back.
    func gulp() {
        self.lidView.layer.removeAnimation(forKey: "rattle")
        let drop = self.binHeight * 0.2
        UIView.animate(springDuration: 0.12, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState], animations: {
            self.lidView.transform = CGAffineTransform(translationX: 0.0, y: drop)
            self.binView.transform = CGAffineTransform(scaleX: 1.16, y: 0.8)
        }, completion: { _ in
            UIView.animate(springDuration: 0.5, bounce: 0.5, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState], animations: {
                self.lidView.transform = .identity
                self.binView.transform = .identity
            })
        })
    }
}

@available(iOS 17.0, *)
extension UIView {
    /// A ring in a round island's shape goes out from its edge, from under its glass, thinning and fading.
    func emitIslandHalo(color: UIColor, grow: CGFloat, width: CGFloat) {
        guard self.window != nil, self.bounds.width > 0.0 else {
            return
        }
        let halo = UIView(frame: self.bounds)
        halo.isUserInteractionEnabled = false
        halo.autoresizingMask = [.flexibleTopMargin, .flexibleBottomMargin, .flexibleLeftMargin, .flexibleRightMargin]
        let ring = CAShapeLayer()
        ring.fillColor = nil
        ring.strokeColor = self.themed(color)
        let bounds = self.bounds
        let from = UIBezierPath(roundedRect: bounds.insetBy(dx: 1.0, dy: 1.0), cornerRadius: bounds.width / 2.0 - 1.0).cgPath
        let to = UIBezierPath(roundedRect: bounds.insetBy(dx: -grow, dy: -grow), cornerRadius: bounds.width / 2.0 + grow).cgPath
        ring.path = to
        ring.lineWidth = 0.5
        ring.opacity = 0.0
        halo.layer.addSublayer(ring)
        self.insertSubview(halo, at: 0)
        let path = CABasicAnimation(keyPath: "path")
        path.fromValue = from
        path.toValue = to
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = [0.0, 1.0, 0.0]
        fade.keyTimes = [0.0, 0.12, 1.0]
        let thin = CABasicAnimation(keyPath: "lineWidth")
        thin.fromValue = width
        thin.toValue = 0.5
        let group = CAAnimationGroup()
        group.animations = [path, fade, thin]
        group.duration = 0.6
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.15, 0.6, 0.3, 1.0)
        CATransaction.begin()
        CATransaction.setCompletionBlock {
            halo.removeFromSuperview()
        }
        ring.add(group, forKey: "halo")
        CATransaction.commit()
    }
}
