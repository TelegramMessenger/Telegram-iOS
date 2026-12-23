import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import GlassBackgroundComponent

/// The "record more" button over a voice draft, as the composer's (a glass circle), its microphone with a plus. Its glyph
/// is also the locked recording's pause button (`ChatInputDictationRecordMoreGlyphView`), so that the one turns into the
/// other as the recording pauses and goes on, on its way between their places.
final class ChatInputDictationRecordMoreButton: UIView {
    static let size = CGSize(width: 44.0, height: 44.0)
    private static let glassSide: CGFloat = 40.0

    var action: (() -> Void)?

    private let glass: GlassBackgroundView
    let glyph: ChatInputDictationRecordMoreGlyphView
    private let button: HighlightTrackingButton
    private var theme: PresentationTheme?
    /// Glass goes out of sight its own way (it does not fade with its view).
    private var isGlassVisible = true

    override init(frame: CGRect) {
        self.glass = GlassBackgroundView()
        self.glass.isUserInteractionEnabled = false
        self.glyph = ChatInputDictationRecordMoreGlyphView()
        self.glyph.isUserInteractionEnabled = false
        self.button = HighlightTrackingButton()

        super.init(frame: frame)

        self.addSubview(self.glass)
        self.addSubview(self.glyph)
        self.addSubview(self.button)
        self.button.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        // It gives under the finger and springs back, as the composer's does.
        self.button.highligthedChanged = { [weak self] highlighted in
            guard let self, self.bounds.width > 0.0 else {
                return
            }
            let topScale: CGFloat = (self.bounds.width - 8.0) / self.bounds.width
            let maxScale: CGFloat = (self.bounds.width + 2.0) / self.bounds.width
            if highlighted {
                self.layer.removeAnimation(forKey: "sublayerTransform")
                ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateSublayerTransformScale(layer: self.layer, scale: CGPoint(x: topScale, y: topScale))
            } else {
                ContainedViewLayoutTransition.immediate.updateSublayerTransformScale(layer: self.layer, scale: CGPoint(x: 1.0, y: 1.0))
                self.layer.animate(from: topScale as NSNumber, to: maxScale as NSNumber, keyPath: "sublayerTransform.scale", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: 0.13, removeOnCompletion: false, completion: { [weak self] _ in
                    self?.layer.animate(from: maxScale as NSNumber, to: 1.0 as NSNumber, keyPath: "sublayerTransform.scale", timingFunction: CAMediaTimingFunctionName.easeIn.rawValue, duration: 0.1)
                })
            }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.isUserInteractionEnabled, self.bounds.contains(point) else {
            return nil
        }
        return self.button
    }

    func update(theme: PresentationTheme) -> CGSize {
        let size = ChatInputDictationRecordMoreButton.size
        let side = ChatInputDictationRecordMoreButton.glassSide
        let glassFrame = CGRect(x: floor((size.width - side) * 0.5), y: floor((size.height - side) * 0.5), width: side, height: side)
        if self.theme !== theme {
            self.theme = theme
            self.glyph.color = theme.chat.inputPanel.panelControlColor
        }
        self.glass.frame = glassFrame
        self.glass.update(size: glassFrame.size, cornerRadius: side * 0.5, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), isVisible: self.isGlassVisible, transition: .immediate)
        self.glyph.frame = glassFrame
        self.button.frame = CGRect(origin: CGPoint(), size: size)
        return size
    }

    /// VoiceOver's name for it (the composer's own: "Record More").
    var accessibilityText: String? {
        get {
            return self.button.accessibilityLabel
        }
        set {
            self.button.accessibilityLabel = newValue
        }
    }

    @objc private func pressed() {
        self.action?()
    }

    /// A drop of glass is bringing it: its own glass and its glyph are out of sight until it is there.
    func prepareForEmergence() {
        self.setGlassVisible(false, transition: .immediate)
        self.glyph.layer.removeAllAnimations()
        self.glyph.alpha = 0.0
    }

    /// Its glyph comes into focus (over the drop that brings it, as it rounds into the button).
    func revealGlyph() {
        guard self.glyph.alpha < 1.0 else {
            return
        }
        let layer = self.glyph.layer
        layer.removeAllAnimations()
        self.glyph.alpha = 1.0
        layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        layer.animateSpring(from: 0.5 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.45, damping: 88.0)
        chatInputDictationAnimateBlur(layer: layer, from: 5.0, to: 0.0, duration: 0.26)
    }

    /// The drop that brought it is where its glass is: its own glass takes over.
    func showGlass() {
        self.setGlassVisible(true, transition: .immediate)
    }

    /// It goes: its glass the way glass goes, its glyph out of focus as it fades.
    func disappear(transition: ContainedViewLayoutTransition) {
        self.setGlassVisible(false, transition: ComponentTransition(transition))
        let layer = self.glyph.layer
        layer.animateAlpha(from: CGFloat(layer.presentation()?.opacity ?? 1.0), to: 0.0, duration: 0.18, removeOnCompletion: false)
        chatInputDictationAnimateBlur(layer: layer, from: 0.0, to: 4.0, duration: 0.18)
    }

    /// Back as it was after `disappear` (hidden by its owner first).
    func resetAppearance() {
        self.glyph.layer.removeAllAnimations()
        self.glyph.layer.filters = nil
        self.glyph.alpha = 1.0
        self.setGlassVisible(true, transition: .immediate)
    }

    private func setGlassVisible(_ isVisible: Bool, transition: ComponentTransition) {
        guard self.isGlassVisible != isVisible, let theme = self.theme else {
            self.isGlassVisible = isVisible
            return
        }
        self.isGlassVisible = isVisible
        let side = ChatInputDictationRecordMoreButton.glassSide
        self.glass.update(size: CGSize(width: side, height: side), cornerRadius: side * 0.5, isDark: theme.overallDarkAppearance, tintColor: .init(kind: .panel), isVisible: isVisible, transition: transition)
    }
}

/// The record-more button's glyph (`progress` 1): a microphone, as the composer's, with a plus at its top trailing side.
/// At 0 it is the pause button of a locked recording, the two bars of `LockPause`'s last frame (6 points wide, 11.5
/// apart, 17.5 long with their round ends), in its 40-point circle. In between the bars round off into the microphone's
/// head as they thin (they are its two sides, the caps closing over the top and the bottom), its stand draws out of the
/// bottom and the plus springs in.
final class ChatInputDictationRecordMoreGlyphView: UIView {
    var color: UIColor = .white {
        didSet {
            self.updateColors()
        }
    }
    private(set) var progress: CGFloat = 1.0

    /// The strokes overlap where they meet: drawn opaque, the colour's alpha on the whole.
    private let container: SimpleLayer
    private let headLayers: [SimpleShapeLayer]
    private let standLayers: [SimpleShapeLayer]
    private let stemLayer: SimpleShapeLayer
    private let plusLayer: SimpleShapeLayer

    private var animation: (from: CGFloat, to: CGFloat, start: Double, duration: Double)?
    private var displayLink: SharedDisplayLinkDriver.Link?

    override init(frame: CGRect) {
        self.container = SimpleLayer()
        func makeLayer() -> SimpleShapeLayer {
            let layer = SimpleShapeLayer()
            layer.fillColor = nil
            layer.lineCap = .round
            layer.lineJoin = .round
            return layer
        }
        self.headLayers = [makeLayer(), makeLayer()]
        self.standLayers = [makeLayer(), makeLayer()]
        self.stemLayer = makeLayer()
        self.plusLayer = makeLayer()

        super.init(frame: frame)

        self.layer.addSublayer(self.container)
        for layer in self.headLayers + self.standLayers + [self.stemLayer, self.plusLayer] {
            self.container.addSublayer(layer)
        }
        self.updateColors()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        self.container.frame = self.bounds
        self.updateGeometry()
    }

    func setProgress(_ progress: CGFloat) {
        self.animation = nil
        self.updateDisplayLink()
        self.progress = progress
        self.updateGeometry()
    }

    /// From where it is to `progress` (0: the pause button, 1: the microphone) over `duration`.
    func animate(to progress: CGFloat, duration: Double) {
        guard self.window != nil, duration > 0.0 else {
            self.setProgress(progress)
            return
        }
        self.animation = (self.progress, progress, CACurrentMediaTime(), duration)
        self.updateDisplayLink()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window == nil, let animation = self.animation {
            self.setProgress(animation.to)
        }
        self.updateDisplayLink()
    }

    private func updateDisplayLink() {
        if self.animation != nil && self.window != nil {
            if self.displayLink == nil {
                self.displayLink = SharedDisplayLinkDriver.shared.add { [weak self] _ in
                    self?.tick()
                }
            }
        } else if let displayLink = self.displayLink {
            self.displayLink = nil
            displayLink.invalidate()
        }
    }

    private func tick() {
        guard let animation = self.animation else {
            self.updateDisplayLink()
            return
        }
        let t = min(1.0, max(0.0, (CACurrentMediaTime() - animation.start) / animation.duration))
        self.progress = animation.from + (animation.to - animation.from) * CGFloat(t)
        self.updateGeometry()
        if t >= 1.0 {
            self.animation = nil
            self.updateDisplayLink()
        }
    }

    private func updateColors() {
        var alpha: CGFloat = 1.0
        self.color.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        let opaque = self.color.withAlphaComponent(1.0).cgColor
        for layer in self.headLayers + self.standLayers + [self.stemLayer, self.plusLayer] {
            layer.strokeColor = opaque
        }
        self.container.opacity = Float(alpha)
    }

    private func updateGeometry() {
        let bounds = self.bounds
        guard bounds.width > 0.0 else {
            return
        }
        let t = max(0.0, min(1.0, self.progress))
        // The circle's centre; the microphone's own shapes as the composer's 30-point icon draws them there, moved
        // 2.5 points to the leading side to make room for the plus.
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let shape = smoothstep(0.0, 1.0, t)
        let thinning = smoothstep(0.0, 0.7, t)
        let closing = smoothstep(0.1, 0.8, t)

        let axisX = center.x + (-2.5) * shape
        let headY = center.y + (-3.67) * shape
        let halfWidth = 5.75 + (4.17 - 5.75) * shape
        let halfSide = 5.75 + (3.33 - 5.75) * shape
        let lineWidth = 6.0 + (1.67 - 6.0) * thinning

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // The head: two halves of a capsule, top centre to bottom centre round either side; the bars are their straight
        // sides, the rest of each half grows out of their ends.
        let arc = CGFloat.pi * 0.5 * halfWidth
        let length = arc * 2.0 + halfSide * 2.0
        let hidden = (1.0 - closing) * arc / max(0.001, length)
        for (index, layer) in self.headLayers.enumerated() {
            let side: CGFloat = index == 0 ? -1.0 : 1.0
            let path = UIBezierPath()
            path.move(to: CGPoint(x: axisX, y: headY - halfSide - halfWidth))
            path.addArc(withCenter: CGPoint(x: axisX, y: headY - halfSide), radius: halfWidth, startAngle: -CGFloat.pi * 0.5, endAngle: side > 0.0 ? 0.0 : -CGFloat.pi, clockwise: side > 0.0)
            path.addLine(to: CGPoint(x: axisX + side * halfWidth, y: headY + halfSide))
            path.addArc(withCenter: CGPoint(x: axisX, y: headY + halfSide), radius: halfWidth, startAngle: side > 0.0 ? 0.0 : CGFloat.pi, endAngle: CGFloat.pi * 0.5, clockwise: side > 0.0)
            layer.path = path.cgPath
            layer.lineWidth = lineWidth
            layer.strokeStart = hidden
            layer.strokeEnd = 1.0 - hidden
        }

        // The stand draws out of its lowest point round to the head's sides, the stem down from there.
        let standRadius: CGFloat = 8.33
        let standCenter = CGPoint(x: axisX, y: headY + 3.5)
        let standProgress = smoothstep(0.4, 0.95, t)
        for (index, layer) in self.standLayers.enumerated() {
            let side: CGFloat = index == 0 ? -1.0 : 1.0
            let path = UIBezierPath(arcCenter: standCenter, radius: standRadius, startAngle: CGFloat.pi * 0.5, endAngle: side > 0.0 ? 0.0 : CGFloat.pi, clockwise: side < 0.0)
            layer.path = path.cgPath
            layer.lineWidth = 1.67
            layer.strokeEnd = standProgress
            layer.opacity = standProgress > 0.01 ? 1.0 : 0.0
        }
        let stemProgress = smoothstep(0.55, 1.0, t)
        let stemPath = UIBezierPath()
        stemPath.move(to: CGPoint(x: axisX, y: standCenter.y + standRadius))
        stemPath.addLine(to: CGPoint(x: axisX, y: standCenter.y + standRadius + 4.0))
        self.stemLayer.path = stemPath.cgPath
        self.stemLayer.lineWidth = 1.67
        self.stemLayer.strokeEnd = stemProgress
        self.stemLayer.opacity = stemProgress > 0.01 ? 1.0 : 0.0

        // The plus springs in at the head's top trailing side, turning into place.
        let plusProgress = max(0.0, min(1.0, (t - 0.6) / 0.4))
        let plusCenter = CGPoint(x: axisX + 11.0, y: headY - 5.33)
        let arm: CGFloat = 3.0
        let plusPath = UIBezierPath()
        plusPath.move(to: CGPoint(x: -arm, y: 0.0))
        plusPath.addLine(to: CGPoint(x: arm, y: 0.0))
        plusPath.move(to: CGPoint(x: 0.0, y: -arm))
        plusPath.addLine(to: CGPoint(x: 0.0, y: arm))
        self.plusLayer.bounds = CGRect(x: -arm * 2.0, y: -arm * 2.0, width: arm * 4.0, height: arm * 4.0)
        self.plusLayer.position = plusCenter
        self.plusLayer.path = plusPath.cgPath
        self.plusLayer.lineWidth = 1.67
        let plusScale = 0.2 + 0.8 * easeOutBack(plusProgress)
        var plusTransform = CATransform3DMakeRotation(-CGFloat.pi * 0.5 * (1.0 - plusProgress), 0.0, 0.0, 1.0)
        plusTransform = CATransform3DScale(plusTransform, plusScale, plusScale, 1.0)
        self.plusLayer.transform = plusTransform
        self.plusLayer.opacity = Float(smoothstep(0.0, 0.35, plusProgress))

        CATransaction.commit()
    }
}

private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
}

/// 0…1 with an overshoot of about 6% on the way.
private func easeOutBack(_ t: CGFloat) -> CGFloat {
    let c1: CGFloat = 1.2
    let c3 = c1 + 1.0
    let u = t - 1.0
    return 1.0 + c3 * u * u * u + c1 * u * u
}
