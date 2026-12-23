import Foundation
import UIKit
import Display
import AppBundle
import LegacyComponents
import TelegramPresentationData
import GlassBackgroundComponent
import ComponentFlow

/// The "convert to text" target shown up and to the left of the microphone while a voice message is being recorded.
/// It is the lock above the microphone laid along the way to drag (here the diagonal): the lock's glass capsule and
/// arrow, with the voice-to-text glyph of a voice message's transcription button (an arrow into an A) at the far end.
/// They move as the lock's do (LockWait and Lock.json, frame for frame): at rest the arrow bobs towards the glyph and
/// the glyph's own arrow nudges into the A; as the finger heads that way the capsule travels with it and closes up
/// into a circle, the arrow slides into the glyph, and the glyph turns into the stop square the way the lock turns
/// into its stop button. When the drag reaches it the circle drops into the field as its stop button
/// (`ChatTextInputDictationDropIsland`).
///
/// A glass hint beside it says what it does while the microphone is held. Once the recording is locked the capsule
/// closes up into a round button with the glyph in it, and a tap on it turns the recording into dictation the same way.
final class ChatTextInputDictationTargetView: UIView, TGModernConversationInputMicButtonLock {
    /// The lock's capsule.
    private static let capsuleSize = CGSize(width: 40.0, height: 72.0)
    /// Up and to the left: the capsule's far end points along the drag.
    private static let angle: CGFloat = -.pi * 0.25
    /// The lock's line.
    private static let lineWidth: CGFloat = 1.33

    /// Capsule space: the long axis is vertical, its far end at the top.
    private let rotator: UIView
    private let background: GlassBackgroundView
    private let arrowLayer: SimpleShapeLayer
    /// Upright whatever the capsule's tilt, centered on the glyph.
    private let glyphView: UIView
    private let textGlyph: ChatTextInputDictationTextGlyph
    private let stopLayer: SimpleShapeLayer
    private let hintView: ChatTextInputDictationHintView

    private var theme: PresentationTheme
    private var progress: CGFloat = -1.0
    /// When the idle motion began, shared with the lock's so the two bob together.
    private var idleEpoch: Double = 0.0
    private var isIdleAnimating = false
    private var stopBlurRadius: CGFloat = 0.0
    /// The hint goes at the first move towards the target and does not come back until the next recording.
    private var isHintDismissed = false

    /// The recording is locked: the capsule has closed up into a round button.
    private(set) var isButton = false
    private var buttonAnimator: DisplayLinkAnimator?
    private var isButtonHighlighted = false
    /// A tap on the round button.
    var buttonAction: (() -> Void)?

    init(theme: PresentationTheme, strings: PresentationStrings) {
        self.theme = theme

        self.rotator = UIView()
        self.rotator.isUserInteractionEnabled = false
        self.background = GlassBackgroundView()
        self.arrowLayer = SimpleShapeLayer()
        self.glyphView = UIView()
        self.glyphView.isUserInteractionEnabled = false
        self.textGlyph = ChatTextInputDictationTextGlyph()
        self.stopLayer = SimpleShapeLayer()
        self.hintView = ChatTextInputDictationHintView(text: strings.Chat_Dictation_Hint)

        let side: CGFloat = 100.0
        super.init(frame: CGRect(origin: CGPoint(), size: CGSize(width: side, height: side)))

        self.isUserInteractionEnabled = false

        let capsuleSize = ChatTextInputDictationTargetView.capsuleSize
        self.rotator.bounds = CGRect(origin: CGPoint(), size: capsuleSize)
        self.rotator.center = CGPoint(x: side * 0.5, y: side * 0.5)
        self.rotator.transform = CGAffineTransform(rotationAngle: ChatTextInputDictationTargetView.angle)
        self.addSubview(self.rotator)

        self.rotator.addSubview(self.background)

        self.arrowLayer.fillColor = nil
        self.arrowLayer.lineWidth = ChatTextInputDictationTargetView.lineWidth
        self.arrowLayer.lineCap = .round
        self.arrowLayer.lineJoin = .round
        self.arrowLayer.bounds = CGRect(origin: CGPoint(x: -10.0, y: -5.0), size: CGSize(width: 20.0, height: 10.0))
        self.rotator.layer.addSublayer(self.arrowLayer)

        // Glyph space: the glyph's center is the origin.
        let glyphBounds = CGRect(origin: CGPoint(x: -20.0, y: -20.0), size: CGSize(width: 40.0, height: 40.0))
        self.glyphView.bounds = glyphBounds
        self.glyphView.transform = CGAffineTransform(rotationAngle: -ChatTextInputDictationTargetView.angle)
        self.rotator.addSubview(self.glyphView)
        self.textGlyph.position = CGPoint()
        self.glyphView.layer.addSublayer(self.textGlyph)
        let stopSide = ChatTextInputDictationDropIsland.stopSide
        self.stopLayer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: stopSide, height: stopSide))
        self.stopLayer.path = UIBezierPath(roundedRect: self.stopLayer.bounds, cornerRadius: ChatTextInputDictationDropIsland.stopCornerRadius).cgPath
        self.stopLayer.position = CGPoint()
        self.glyphView.layer.addSublayer(self.stopLayer)

        self.addSubview(self.hintView)

        self.updateTheme(theme)
        self.reset()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateTheme(_ theme: PresentationTheme) {
        self.theme = theme
        // As the lock: everything in the panel's control color.
        let color = theme.chat.inputPanel.panelControlColor
        self.arrowLayer.strokeColor = color.cgColor
        self.textGlyph.color = color
        self.stopLayer.fillColor = color.cgColor
        self.hintView.update(theme: theme)
        self.layoutHint()
        if self.isButton {
            self.apply(progress: 1.0, glyphArrowShift: 0.0, replace: 0.0)
        } else {
            let progress = self.progress
            self.progress = -1.0
            self.updateLockness(max(0.0, progress))
        }
    }

    /// Back to the resting look for a new recording. The idle motion starts over now, as the lock's does.
    func reset() {
        self.layer.removeAllAnimations()
        self.alpha = 1.0
        self.buttonAnimator?.invalidate()
        self.buttonAnimator = nil
        self.isButton = false
        self.isUserInteractionEnabled = false
        self.setButtonHighlighted(false)
        self.idleEpoch = CACurrentMediaTime()
        self.stopIdleAnimations()
        self.progress = -1.0
        self.updateLockness(0.0)

        // The hint comes in once the target has grown out of the button.
        self.isHintDismissed = false
        self.hintView.layer.removeAllAnimations()
        self.layoutHint()
        self.hintView.animateIn(delay: 0.32)
    }

    private func layoutHint() {
        // Left of the glyph at the capsule's far end, level with it.
        let glyphCenter = self.rotator.convert(CGPoint(x: ChatTextInputDictationTargetView.capsuleSize.width * 0.5, y: 26.0), to: self)
        let size = self.hintView.measure(maxWidth: 196.0)
        self.hintView.bounds = CGRect(origin: CGPoint(), size: size)
        // The tail's tip well clear of the capsule's glass.
        self.hintView.center = CGPoint(x: glyphCenter.x - 36.0 - size.width * 0.5, y: glyphCenter.y)
    }

    /// The recording UI is going: the hint goes with it.
    func recordingWillEnd() {
        self.dismissHint()
    }

    private func dismissHint() {
        if self.isHintDismissed {
            return
        }
        self.isHintDismissed = true
        self.hintView.animateOut()
    }

    /// The circle the capsule closes up into, in this view: where it stands once the drag has reached it.
    var closedCircleFrame: CGRect {
        let center = self.rotator.convert(CGPoint(x: ChatTextInputDictationTargetView.capsuleSize.width * 0.5, y: 60.0), to: self)
        let side = ChatTextInputDictationTargetView.capsuleSize.width
        return CGRect(x: center.x - side * 0.5, y: center.y - side * 0.5, width: side, height: side)
    }

    func updateLockness(_ lockness: CGFloat) {
        if self.isButton {
            return
        }
        let progress = max(0.0, min(1.0, lockness))
        if self.progress == progress {
            return
        }
        self.progress = progress
        if progress > 0.0 {
            self.dismissHint()
        }

        let t = progress * 30.0
        // The glyph's own arrow goes into the A, and the glyph turns into the stop square through a blur, in the
        // frames the lock's body takes to fill in.
        let glyphArrowShift = 3.9 * chatTextInputLockKeyframes(t, [(0.0, 0.0), (12.0, 1.0)], ease: (0.333, 0.0, 0.667, 1.0))
        let replace = chatTextInputLockKeyframes(t, [(10.0, 0.0), (22.0, 1.0)], ease: (0.333, 0.0, 0.667, 1.0))
        self.apply(progress: progress, glyphArrowShift: glyphArrowShift, replace: replace)

        // The idle motion runs only at rest, as the lock's does.
        if progress > 0.0 {
            self.stopIdleAnimations()
        } else {
            self.startIdleAnimations()
        }
    }

    /// The capsule closed up as far as `progress`, the glyph's arrow `glyphArrowShift` into the A and the glyph
    /// `replace` of the way into the stop square.
    private func apply(progress: CGFloat, glyphArrowShift: CGFloat, replace: CGFloat) {
        // As the lock, which plays Lock.json's 30 frames over its lockness.
        let t = progress * 30.0

        // The capsule closes up the way the lock's does: the far end comes down 40 pt, the near end goes 8.
        let capsuleSize = ChatTextInputDictationTargetView.capsuleSize
        let capsuleFrame = CGRect(x: 0.0, y: 40.0 * progress, width: capsuleSize.width, height: capsuleSize.height - 32.0 * progress)
        self.background.frame = capsuleFrame
        self.background.update(size: capsuleFrame.size, cornerRadius: capsuleSize.width * 0.5, isDark: self.theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: .immediate)

        // Where the lock's body is: its animation is laid out in a 40x60 view centered in the capsule that rises
        // 16 pt as it closes, and the body dips and settles in the middle as the shackle drops into it.
        let bodyY = 6.0 + 24.0 * progress + chatTextInputLockKeyframes(t, [(0.0, 25.0), (13.0, 33.333), (23.0, 30.0)], ease: (0.333, 0.0, 0.667, 1.0))
        // The shackle's drop, which carries the glyph from where the lock's glyph sits to the middle of the circle.
        let drop = chatTextInputLockEase(max(0.0, min(1.0, t / 15.0)), (1.0, 0.0, 0.667, 1.0))
        let glyphCenter = CGPoint(x: capsuleSize.width * 0.5, y: bodyY - 5.0 * (1.0 - drop))

        // The arrow slides up into the glyph, narrowing to a stroke and drawing in from both ends.
        let arrowOffset = chatTextInputLockKeyframes(t, [(0.0, 22.0), (16.0, 1.34)], ease: (0.921, 0.0, 0.498, 1.0))
        let arrowHalfWidth = chatTextInputLockKeyframes(t, [(0.0, 8.0), (12.0, 0.753)], ease: (1.0, 0.0, 0.667, 1.0))
        let arrowTrim = chatTextInputLockKeyframes(t, [(5.0, 0.0), (12.0, 0.5)], ease: (0.333, 0.0, 0.833, 0.833))

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let arrowPath = UIBezierPath()
        arrowPath.move(to: CGPoint(x: -arrowHalfWidth, y: 3.0))
        arrowPath.addLine(to: CGPoint(x: 0.0, y: -3.0))
        arrowPath.addLine(to: CGPoint(x: arrowHalfWidth, y: 3.0))
        self.arrowLayer.path = arrowPath.cgPath
        self.arrowLayer.position = CGPoint(x: capsuleSize.width * 0.5, y: bodyY + arrowOffset)
        self.arrowLayer.strokeStart = arrowTrim
        self.arrowLayer.strokeEnd = 1.0 - arrowTrim
        self.arrowLayer.isHidden = arrowTrim >= 0.499

        self.textGlyph.arrowShift = glyphArrowShift
        self.textGlyph.setReplaced(replace)
        let stopIn = chatTextInputLockEase(max(0.0, min(1.0, (replace - 0.2) / 0.8)), (0.333, 0.0, 0.667, 1.0))
        self.stopLayer.opacity = Float(stopIn)
        let stopScale = 0.6 + 0.4 * stopIn
        self.stopLayer.transform = CATransform3DMakeScale(stopScale, stopScale, 1.0)
        chatTextInputSetBlur(layer: self.stopLayer, radius: 3.0 * (1.0 - stopIn), current: &self.stopBlurRadius)

        CATransaction.commit()

        self.glyphView.center = glyphCenter
    }

    // MARK: - The round button

    /// The recording was locked: the capsule closes up the way it does when the drag reaches it, but the glyph stays,
    /// and the circle can be tapped.
    func turnIntoButton() {
        if self.isButton {
            return
        }
        self.isButton = true
        self.dismissHint()
        self.stopIdleAnimations()
        self.isUserInteractionEnabled = true

        let from = max(0.0, self.progress)
        self.progress = 1.0
        self.buttonAnimator?.invalidate()
        self.buttonAnimator = DisplayLinkAnimator(duration: 0.36, from: 0.0, to: 1.0, update: { [weak self] value in
            let eased = 1.0 - (1.0 - value) * (1.0 - value)
            self?.apply(progress: from + (1.0 - from) * eased, glyphArrowShift: 0.0, replace: 0.0)
        }, completion: { [weak self] in
            self?.buttonAnimator = nil
        })
    }

    /// The recording was locked and its words are written out live over the chat instead: the target is not needed
    /// any more and goes.
    func fadeAway() {
        self.dismissHint()
        self.stopIdleAnimations()
        self.isUserInteractionEnabled = false
        UIView.animate(withDuration: 0.22, delay: 0.0, options: [.curveEaseIn], animations: {
            self.alpha = 0.0
        })
    }

    /// The tap: the glyph turns into the stop square, as the drag turns it, then the circle is taken over.
    private func buttonTapped() {
        guard self.isButton, self.isUserInteractionEnabled else {
            return
        }
        self.isUserInteractionEnabled = false
        self.buttonAnimator?.invalidate()
        self.buttonAnimator = DisplayLinkAnimator(duration: 0.16, from: 0.0, to: 1.0, update: { [weak self] value in
            self?.apply(progress: 1.0, glyphArrowShift: 3.9 * value, replace: value)
        }, completion: { [weak self] in
            guard let self else {
                return
            }
            self.buttonAnimator = nil
            self.buttonAction?()
        })
    }

    private func setButtonHighlighted(_ highlighted: Bool) {
        if self.isButtonHighlighted == highlighted {
            return
        }
        self.isButtonHighlighted = highlighted
        // The rotator's own transform holds the tilt: the press shrinks the circle around its center through the
        // glass and glyph instead.
        let scale: CGFloat = highlighted ? 0.88 : 1.0
        let circleCenter = CGPoint(x: ChatTextInputDictationTargetView.capsuleSize.width * 0.5, y: 60.0)
        let capsuleCenter = CGPoint(x: ChatTextInputDictationTargetView.capsuleSize.width * 0.5, y: ChatTextInputDictationTargetView.capsuleSize.height * 0.5)
        var transform = CATransform3DMakeTranslation(circleCenter.x - capsuleCenter.x, circleCenter.y - capsuleCenter.y, 0.0)
        transform = CATransform3DScale(transform, scale, scale, 1.0)
        transform = CATransform3DTranslate(transform, capsuleCenter.x - circleCenter.x, capsuleCenter.y - circleCenter.y, 0.0)
        let previous = self.rotator.layer.presentation()?.sublayerTransform ?? self.rotator.layer.sublayerTransform
        self.rotator.layer.sublayerTransform = transform
        let animation = CASpringAnimation(keyPath: "sublayerTransform")
        animation.fromValue = NSValue(caTransform3D: previous)
        animation.toValue = NSValue(caTransform3D: transform)
        animation.mass = 1.0
        animation.stiffness = highlighted ? 900.0 : 500.0
        animation.damping = highlighted ? 60.0 : 22.0
        animation.duration = animation.settlingDuration
        self.rotator.layer.add(animation, forKey: "press")
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard self.isButton else {
            return false
        }
        return self.closedCircleFrame.insetBy(dx: -8.0, dy: -8.0).contains(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.setButtonHighlighted(true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            self.setButtonHighlighted(self.closedCircleFrame.insetBy(dx: -24.0, dy: -24.0).contains(touch.location(in: self)))
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let wasHighlighted = self.isButtonHighlighted
        self.setButtonHighlighted(false)
        if wasHighlighted {
            self.buttonTapped()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.setButtonHighlighted(false)
    }

    /// LockWait: over two seconds, there and back, the arrow rises towards the glyph with a second small beat at the
    /// top, and the glyph's arrow nudges into the A in time with it, as the shackle nods into the lock's body.
    private func startIdleAnimations() {
        if self.isIdleAnimating {
            return
        }
        self.isIdleAnimating = true
        let timing = CAMediaTimingFunction(controlPoints: 0.333, 0.0, 0.667, 1.0)
        func bob(_ layer: CALayer, keyPath: String, values: [CGFloat], keyTimes: [Double]) {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = values.map { $0 as NSNumber }
            animation.keyTimes = keyTimes.map { $0 as NSNumber }
            animation.timingFunctions = Array(repeating: timing, count: values.count - 1)
            animation.duration = 2.0
            animation.autoreverses = true
            animation.repeatCount = .infinity
            animation.isAdditive = true
            animation.beginTime = layer.convertTime(self.idleEpoch, from: nil)
            layer.add(animation, forKey: "idle")
        }
        bob(self.arrowLayer, keyPath: "position.y", values: [0.0, -1.667, -0.833, -1.667, 0.0], keyTimes: [0.0, 45.0 / 120.0, 59.0 / 120.0, 75.0 / 120.0, 1.0])
        bob(self.textGlyph.arrowLayer, keyPath: "position.x", values: [0.0, 2.0, 1.0, 2.0, 0.0], keyTimes: [0.0, 45.0 / 120.0, 60.0 / 120.0, 75.0 / 120.0, 1.0])
    }

    private func stopIdleAnimations() {
        if !self.isIdleAnimating {
            return
        }
        self.isIdleAnimating = false
        self.arrowLayer.removeAnimation(forKey: "idle")
        self.textGlyph.arrowLayer.removeAnimation(forKey: "idle")
    }
}

/// What the target does, in a glass tooltip beside it while the microphone is held, its tail pointing at the target.
/// Glass is only drawn in rounded rectangles, so the tooltip is a plain glass rectangle masked to the tooltip's outline
/// with a light rim drawn along it. The glass comes and goes the way glass does (materializing, not by opacity, which
/// it does not follow), and the text and the rim fade on the same curve.
private final class ChatTextInputDictationHintView: UIView {
    private static let font = Font.regular(14.0)
    private static let insets = UIEdgeInsets(top: 8.0, left: 13.0, bottom: 8.0, right: 13.0)
    /// From the plate's edge to the tail's tip.
    static let tailLength: CGFloat = 8.0
    private static let tailBase: CGFloat = 20.0

    private let glass: GlassBackgroundView
    private let maskShape: SimpleShapeLayer
    private let outlineMaskView: UIView
    private let rimLayer: SimpleShapeLayer
    private let label: UILabel
    private var theme: PresentationTheme?
    private var size = CGSize()
    private var isShown = false
    private var showGeneration = 0

    init(text: String) {
        self.glass = GlassBackgroundView()
        self.outlineMaskView = UIView()
        self.maskShape = SimpleShapeLayer()
        self.maskShape.fillColor = UIColor.white.cgColor
        self.outlineMaskView.layer.addSublayer(self.maskShape)
        self.rimLayer = SimpleShapeLayer()
        self.rimLayer.fillColor = nil
        self.rimLayer.lineWidth = 1.0
        self.rimLayer.opacity = 0.0
        self.label = UILabel()
        self.label.text = text
        self.label.font = ChatTextInputDictationHintView.font
        self.label.numberOfLines = 2
        self.label.textAlignment = .center
        self.label.alpha = 0.0

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        self.addSubview(self.glass)
        self.glass.mask = self.outlineMaskView
        self.layer.addSublayer(self.rimLayer)
        self.addSubview(self.label)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(theme: PresentationTheme) {
        self.theme = theme
        self.label.textColor = theme.chat.inputPanel.primaryTextColor
        self.rimLayer.strokeColor = UIColor(white: 1.0, alpha: theme.overallDarkAppearance ? 0.22 : 0.7).cgColor
        self.layoutGlass(transition: .immediate)
    }

    /// The tooltip's size, tail included.
    func measure(maxWidth: CGFloat) -> CGSize {
        let insets = ChatTextInputDictationHintView.insets
        let tail = ChatTextInputDictationHintView.tailLength
        let textSize = self.label.sizeThatFits(CGSize(width: maxWidth - tail - insets.left - insets.right, height: .greatestFiniteMagnitude))
        let size = CGSize(width: ceil(textSize.width) + insets.left + insets.right + tail, height: ceil(textSize.height) + insets.top + insets.bottom)
        if self.size != size {
            self.size = size
            self.layoutGlass(transition: .immediate)
        }
        return size
    }

    /// The plate with its tail on the right edge, pointing right: soft shoulders and a rounded tip.
    private func outline(size: CGSize) -> CGPath {
        let tail = ChatTextInputDictationHintView.tailLength
        let body = CGRect(x: 0.0, y: 0.0, width: size.width - tail, height: size.height)
        let radius = min(body.height * 0.5, 16.0)
        let halfBase = ChatTextInputDictationHintView.tailBase * 0.5
        let midY = body.midY
        let path = UIBezierPath()
        path.move(to: CGPoint(x: body.minX + radius, y: body.minY))
        path.addLine(to: CGPoint(x: body.maxX - radius, y: body.minY))
        path.addArc(withCenter: CGPoint(x: body.maxX - radius, y: body.minY + radius), radius: radius, startAngle: -.pi * 0.5, endAngle: 0.0, clockwise: true)
        path.addLine(to: CGPoint(x: body.maxX, y: midY - halfBase))
        path.addCurve(to: CGPoint(x: body.maxX + tail - 0.8, y: midY - 1.2), controlPoint1: CGPoint(x: body.maxX, y: midY - halfBase * 0.45), controlPoint2: CGPoint(x: body.maxX + tail * 0.55, y: midY - 2.6))
        path.addQuadCurve(to: CGPoint(x: body.maxX + tail - 0.8, y: midY + 1.2), controlPoint: CGPoint(x: body.maxX + tail + 0.6, y: midY))
        path.addCurve(to: CGPoint(x: body.maxX, y: midY + halfBase), controlPoint1: CGPoint(x: body.maxX + tail * 0.55, y: midY + 2.6), controlPoint2: CGPoint(x: body.maxX, y: midY + halfBase * 0.45))
        path.addLine(to: CGPoint(x: body.maxX, y: body.maxY - radius))
        path.addArc(withCenter: CGPoint(x: body.maxX - radius, y: body.maxY - radius), radius: radius, startAngle: 0.0, endAngle: .pi * 0.5, clockwise: true)
        path.addLine(to: CGPoint(x: body.minX + radius, y: body.maxY))
        path.addArc(withCenter: CGPoint(x: body.minX + radius, y: body.maxY - radius), radius: radius, startAngle: .pi * 0.5, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: body.minX, y: body.minY + radius))
        path.addArc(withCenter: CGPoint(x: body.minX + radius, y: body.minY + radius), radius: radius, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
        path.close()
        return path.cgPath
    }

    private func layoutGlass(transition: ComponentTransition) {
        guard let theme = self.theme, self.size.width > 0.0 else {
            return
        }
        let size = self.size
        let bounds = CGRect(origin: CGPoint(), size: size)
        let path = self.outline(size: size)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.outlineMaskView.frame = bounds
        self.maskShape.frame = bounds
        self.maskShape.path = path
        self.rimLayer.frame = bounds
        self.rimLayer.path = path
        CATransaction.commit()
        self.glass.frame = bounds
        self.glass.update(size: size, cornerRadius: 0.0, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), isVisible: self.isShown, transition: transition)
        let body = CGRect(x: 0.0, y: 0.0, width: size.width - ChatTextInputDictationHintView.tailLength, height: size.height)
        self.label.frame = body.inset(by: ChatTextInputDictationHintView.insets)
    }

    /// The glass materializes as the tooltip grows out of its tip, and the text and rim come in with it.
    func animateIn(delay: Double) {
        self.showGeneration += 1
        let generation = self.showGeneration
        self.isShown = false
        self.label.layer.removeAllAnimations()
        self.label.alpha = 0.0
        self.rimLayer.removeAllAnimations()
        self.rimLayer.opacity = 0.0
        self.layoutGlass(transition: .immediate)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: { [weak self] in
            guard let self, self.showGeneration == generation else {
                return
            }
            self.isShown = true
            let duration = 0.36
            self.layoutGlass(transition: ComponentTransition(animation: .curve(duration: duration, curve: .spring)))
            UIView.animate(withDuration: duration * 0.7, delay: 0.0, options: [.curveEaseOut], animations: {
                self.label.alpha = 1.0
            })
            self.rimLayer.opacity = 1.0
            self.rimLayer.animateAlpha(from: 0.0, to: 1.0, duration: duration * 0.7)
            self.layer.animateSpring(from: 0.6 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 80.0)
            // Scaling about the center, the tip would travel: the offset keeps it in place.
            let tipOffset = self.bounds.width * 0.5 * 0.4
            self.layer.animateSpring(from: NSValue(cgPoint: CGPoint(x: tipOffset, y: 0.0)), to: NSValue(cgPoint: CGPoint()), keyPath: "position", duration: 0.5, damping: 80.0, additive: true)
        })
    }

    /// The glass dematerializes, and the text and rim fade with it, on one curve.
    func animateOut() {
        self.showGeneration += 1
        guard self.isShown else {
            self.label.alpha = 0.0
            self.rimLayer.opacity = 0.0
            return
        }
        self.isShown = false
        let duration = 0.24
        self.layoutGlass(transition: ComponentTransition(animation: .curve(duration: duration, curve: .easeInOut)))
        UIView.animate(withDuration: duration, delay: 0.0, options: [.curveEaseInOut, .beginFromCurrentState], animations: {
            self.label.alpha = 0.0
        })
        let rimAlpha = CGFloat(self.rimLayer.presentation()?.opacity ?? self.rimLayer.opacity)
        self.rimLayer.opacity = 0.0
        self.rimLayer.animateAlpha(from: rimAlpha, to: 0.0, duration: duration)
        self.layer.animateScale(from: 1.0, to: 0.9, duration: duration, removeOnCompletion: true)
    }
}

/// The voice-to-text glyph of a voice message's transcription button (voiceToText.json's first frame): an arrow into
/// an A, about as large as the lock's glyph and in its line. Its center is the layer's position.
final class ChatTextInputDictationTextGlyph: SimpleLayer {
    let arrowLayer: SimpleShapeLayer
    private let letterLayer: SimpleShapeLayer
    private var blurRadius: CGFloat = 0.0

    var color: UIColor = .black {
        didSet {
            self.arrowLayer.strokeColor = self.color.cgColor
            self.letterLayer.strokeColor = self.color.cgColor
        }
    }

    /// How far the arrow has gone into the A.
    var arrowShift: CGFloat = 0.0 {
        didSet {
            if self.arrowShift != oldValue {
                self.updateArrow()
            }
        }
    }

    override init() {
        self.arrowLayer = SimpleShapeLayer()
        self.letterLayer = SimpleShapeLayer()

        super.init()

        self.bounds = CGRect(origin: CGPoint(x: -19.0, y: -13.0), size: CGSize(width: 38.0, height: 26.0))
        for layer in [self.arrowLayer, self.letterLayer] {
            layer.fillColor = nil
            layer.lineWidth = 1.66
            layer.lineCap = .round
            layer.lineJoin = .round
            layer.bounds = self.bounds
            layer.position = CGPoint()
            self.addSublayer(layer)
        }

        // voiceToText.json at 1.56x its 30 pt, centered: the A and its bar.
        let letter = UIBezierPath()
        letter.move(to: CGPoint(x: 2.34, y: 7.02))
        letter.addLine(to: CGPoint(x: 8.06, y: -7.02))
        letter.addLine(to: CGPoint(x: 13.26, y: 7.02))
        letter.move(to: CGPoint(x: 4.42, y: 2.03))
        letter.addLine(to: CGPoint(x: 11.18, y: 2.03))
        self.letterLayer.path = letter.cgPath
        self.updateArrow()
    }

    override init(layer: Any) {
        self.arrowLayer = SimpleShapeLayer()
        self.letterLayer = SimpleShapeLayer()
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func updateArrow() {
        // The shaft shortens as the arrow goes in, its head keeps its shape.
        let shift = self.arrowShift
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: -13.26 + shift * 1.6, y: 0.0))
        arrow.addLine(to: CGPoint(x: -2.86 + shift, y: 0.0))
        arrow.move(to: CGPoint(x: -7.8 + shift, y: 5.46))
        arrow.addLine(to: CGPoint(x: -2.34 + shift, y: 0.0))
        arrow.addLine(to: CGPoint(x: -7.8 + shift, y: -5.46))
        self.arrowLayer.path = arrow.cgPath
    }

    /// 0: the glyph, 1: gone, shrunk and out of focus, for whatever replaces it.
    func setReplaced(_ value: CGFloat) {
        let out = chatTextInputLockEase(max(0.0, min(1.0, value / 0.7)), (0.333, 0.0, 0.667, 1.0))
        self.opacity = Float(1.0 - out)
        let scale = 1.0 - 0.3 * out
        self.transform = CATransform3DMakeScale(scale, scale, 1.0)
        chatTextInputSetBlur(layer: self, radius: 3.0 * out, current: &self.blurRadius)
    }
}

/// A Lottie keyframe track: `keys` are (frame, value), held before the first and after the last, each segment eased
/// with the cubic bezier `ease` (its two control points).
func chatTextInputLockKeyframes(_ t: CGFloat, _ keys: [(CGFloat, CGFloat)], ease: (CGFloat, CGFloat, CGFloat, CGFloat)) -> CGFloat {
    guard let first = keys.first, let last = keys.last else {
        return 0.0
    }
    if t <= first.0 {
        return first.1
    }
    if t >= last.0 {
        return last.1
    }
    for i in 0 ..< keys.count - 1 {
        let (t0, v0) = keys[i]
        let (t1, v1) = keys[i + 1]
        if t >= t0 && t <= t1 {
            let u = t1 > t0 ? (t - t0) / (t1 - t0) : 1.0
            return v0 + (v1 - v0) * chatTextInputLockEase(u, ease)
        }
    }
    return last.1
}

/// Cubic bezier easing from (0, 0) to (1, 1) through the control points `(x1, y1)` and `(x2, y2)`, as Lottie and CSS
/// define it: y for the given x.
func chatTextInputLockEase(_ x: CGFloat, _ ease: (CGFloat, CGFloat, CGFloat, CGFloat)) -> CGFloat {
    return bezierPoint(ease.0, ease.1, ease.2, ease.3, max(0.0, min(1.0, x)))
}

/// A gaussian blur on `layer`, removed below a twentieth of a point; `current` keeps the radius set.
func chatTextInputSetBlur(layer: CALayer, radius: CGFloat, current: inout CGFloat) {
    if radius < 0.05 {
        if current != 0.0 {
            current = 0.0
            layer.filters = nil
        }
        return
    }
    if current == 0.0 {
        guard let blur = CALayer.blur() else {
            return
        }
        blur.setValue(radius as NSNumber, forKey: "inputRadius")
        layer.filters = [blur]
    } else {
        layer.setValue(radius as NSNumber, forKeyPath: "filters.gaussianBlur.inputRadius")
    }
    current = radius
}
