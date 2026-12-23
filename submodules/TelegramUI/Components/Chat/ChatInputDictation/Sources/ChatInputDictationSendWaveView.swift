import Foundation
import UIKit
import Display

/// The send button's face while dictating: three wave lines that follow the voice while the user speaks, and the send
/// glyph once they fall silent. The two replace each other through a blur, the way symbols do on iOS: the lines draw
/// together into one soft drop as they go out of focus, and the paper plane comes into focus out of it, settling
/// with a touch of overshoot; when the voice returns the plane melts back into the drop and the lines spread out of
/// it. It covers the button's own glyph (the owner hides that one) and draws the very same image in the same place,
/// so it can hand the button back without a seam once it rests on the glyph.
public final class ChatInputDictationSendWaveView: UIView {
    private static let barCount = 3
    private static let barWidth: CGFloat = 3.5
    /// Between the centers of neighbouring lines.
    private static let barStep: CGFloat = 6.5
    /// A dot at rest, nearly the glyph's height at the loudest.
    private static let minBarHeight: CGFloat = 3.5
    private static let maxBarHeight: CGFloat = 22.0
    private static let barWeights: [CGFloat] = [0.78, 1.0, 0.68]
    /// Each line sways at its own pace, so they move apart from each other however steady the voice.
    private static let barSpeeds: [CGFloat] = [1.0, 1.37, 0.83]
    /// The voice level (0…1, -50…-10 dBFS) above which the user is speaking.
    private static let speechLevel: CGFloat = 0.3
    /// This long without speech reads as having fallen silent.
    private static let silenceHold: Double = 0.7

    /// The lines go out of focus together, so they blur into one drop as they gather.
    private let barsLayer: SimpleLayer
    private let barLayers: [SimpleShapeLayer]
    private let iconView: UIImageView

    private var displayLink: SharedDisplayLinkDriver.Link?
    private var lastTimestamp: Double?

    private var level: CGFloat = 0.0
    private var smoothedLevel: CGFloat = 0.0
    private var barHeights: [CGFloat]
    private var barVelocities: [CGFloat]
    private var phase: CGFloat = 0.0
    private var lastVoiceTimestamp: Double
    private var isListening = true
    private var iconCenter = CGPoint()

    /// 0: the lines, 1: the glyph. It runs at a steady pace either way, and turns back from wherever it is when the
    /// voice comes back or stops halfway; the choreography is in `updateGeometry`.
    private var morph: CGFloat = 0.0
    /// The lines grow in once the recording blob has landed in the button.
    private var appearance: CGFloat = 0.0
    private var appearanceStart: Double

    private var settleCompletion: (() -> Void)?
    private var barsBlurRadius: CGFloat = 0.0
    private var iconBlurRadius: CGFloat = 0.0
    /// How much larger than in the composer's send button it is drawn (the lines, their travel and blurs; the glyph is
    /// the owner's image, drawn as large).
    private let scale: CGFloat

    override public convenience init(frame: CGRect) {
        self.init(frame: frame, scale: 1.0)
    }

    public init(frame: CGRect = CGRect(), scale: CGFloat) {
        self.scale = scale
        self.barsLayer = SimpleLayer()
        var barLayers: [SimpleShapeLayer] = []
        for _ in 0 ..< ChatInputDictationSendWaveView.barCount {
            let layer = SimpleShapeLayer()
            layer.fillColor = nil
            layer.lineCap = .round
            layer.lineJoin = .round
            barLayers.append(layer)
        }
        self.barLayers = barLayers
        self.barHeights = Array(repeating: ChatInputDictationSendWaveView.minBarHeight * scale, count: ChatInputDictationSendWaveView.barCount)
        self.barVelocities = Array(repeating: 0.0, count: ChatInputDictationSendWaveView.barCount)
        self.iconView = UIImageView()
        self.iconView.alpha = 0.0
        let timestamp = CACurrentMediaTime()
        self.lastVoiceTimestamp = timestamp
        self.appearanceStart = timestamp + 0.16

        super.init(frame: frame)

        self.isUserInteractionEnabled = false
        self.addSubview(self.iconView)
        self.layer.addSublayer(self.barsLayer)
        for layer in self.barLayers {
            self.barsLayer.addSublayer(layer)
        }
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.displayLink?.invalidate()
    }

    override public func didMoveToWindow() {
        super.didMoveToWindow()
        // Off screen there is nothing to settle.
        if self.window == nil, let settleCompletion = self.settleCompletion {
            self.settleCompletion = nil
            settleCompletion()
        }
        self.updateDisplayLink()
    }

    /// `icon` is the button's own glyph, drawn centered at `iconCenter`; the lines take `color`.
    public func update(size: CGSize, color: UIColor, icon: UIImage?, iconCenter: CGPoint) {
        for layer in self.barLayers {
            layer.strokeColor = color.cgColor
        }
        if self.iconView.image !== icon {
            self.iconView.image = icon
        }
        if let icon {
            self.iconView.bounds = CGRect(origin: CGPoint(), size: icon.size)
        }
        self.iconView.center = iconCenter
        self.iconCenter = iconCenter
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.barsLayer.frame = CGRect(origin: CGPoint(), size: size)
        CATransaction.commit()
        self.updateGeometry()
    }

    /// The voice level, 0…1.
    public func setLevel(_ level: CGFloat) {
        self.level = max(0.0, min(1.0, level))
        if self.isListening && self.level > ChatInputDictationSendWaveView.speechLevel {
            self.lastVoiceTimestamp = CACurrentMediaTime()
        }
        self.updateDisplayLink()
    }

    /// Once the dictation stops listening the button keeps its glyph.
    public func setListening(_ isListening: Bool) {
        if self.isListening != isListening {
            self.isListening = isListening
            self.updateDisplayLink()
        }
    }

    /// It starts out resting on the glyph, as if the voice had just fallen silent: the lines come out of it once the voice
    /// is heard (a button that shows its glyph already takes it on without a change).
    public func startOnGlyph() {
        self.morph = 1.0
        self.appearance = 1.0
        self.lastVoiceTimestamp = CACurrentMediaTime() - ChatInputDictationSendWaveView.silenceHold - 1.0
        self.updateGeometry()
        self.updateDisplayLink()
    }

    /// Goes to the glyph, if it is not there yet, and calls back once it rests on it.
    public func settle(completion: @escaping () -> Void) {
        self.isListening = false
        if self.window == nil || self.isAtRest {
            completion()
            return
        }
        self.settleCompletion = completion
        self.updateDisplayLink()
    }

    private var targetMorph: CGFloat {
        if !self.isListening {
            return 1.0
        }
        return CACurrentMediaTime() - self.lastVoiceTimestamp > ChatInputDictationSendWaveView.silenceHold ? 1.0 : 0.0
    }

    private var isAtRest: Bool {
        return self.targetMorph == 1.0 && self.morph >= 1.0 && self.appearance >= 1.0
    }

    private func updateDisplayLink() {
        if self.window != nil && (!self.isAtRest || self.settleCompletion != nil) {
            if self.displayLink == nil {
                self.lastTimestamp = nil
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
        let timestamp = CACurrentMediaTime()
        let dt = CGFloat(min(1.0 / 30.0, timestamp - (self.lastTimestamp ?? timestamp - 1.0 / 60.0)))
        self.lastTimestamp = timestamp

        if timestamp > self.appearanceStart {
            self.appearance = min(1.0, self.appearance + dt / 0.3)
        }

        let levelRate: CGFloat = self.level > self.smoothedLevel ? 10.0 : 4.0
        self.smoothedLevel += (self.level - self.smoothedLevel) * min(1.0, dt * levelRate)
        self.phase += dt * 5.0

        // The voice drives the lines' height, each swaying at its own pace; a slow wave keeps them alive in short
        // pauses. Each line follows its target on a spring, so it grows and falls back softly, a touch past it.
        let voice = pow(self.smoothedLevel, 0.7)
        let minBarHeight = ChatInputDictationSendWaveView.minBarHeight * self.scale
        let maxBarHeight = ChatInputDictationSendWaveView.maxBarHeight * self.scale
        for i in 0 ..< self.barHeights.count {
            let sway = 0.5 + 0.5 * sin(self.phase * ChatInputDictationSendWaveView.barSpeeds[i] + CGFloat(i) * 2.1)
            let idle = 0.06 + 0.05 * sin(self.phase * 0.8 + CGFloat(i) * 1.6)
            let value = max(idle, voice * ChatInputDictationSendWaveView.barWeights[i] * (0.45 + 0.55 * sway))
            let target = minBarHeight + (maxBarHeight - minBarHeight) * min(1.0, value)
            let acceleration = 260.0 * (target - self.barHeights[i]) - 22.0 * self.barVelocities[i]
            self.barVelocities[i] += acceleration * dt
            self.barHeights[i] = max(minBarHeight * 0.8, self.barHeights[i] + self.barVelocities[i] * dt)
        }

        // Into the glyph in half a second; back out to the lines, when the voice returns, quicker.
        if self.targetMorph > self.morph {
            self.morph = min(1.0, self.morph + dt / 0.5)
        } else if self.targetMorph < self.morph {
            self.morph = max(0.0, self.morph - dt / 0.36)
        }

        self.updateGeometry()

        if self.isAtRest {
            if let settleCompletion = self.settleCompletion {
                self.settleCompletion = nil
                settleCompletion()
            }
            self.updateDisplayLink()
        }
    }

    private func updateGeometry() {
        let center = self.iconCenter
        let m = self.morph
        let middle = CGFloat(ChatInputDictationSendWaveView.barCount - 1) * 0.5

        // The lines gather into a short, round drop while they go out of focus and fade.
        let sizeScale = self.scale
        let gather = smoothstep(0.0, 0.55, m)
        let barsAlpha = (1.0 - smoothstep(0.38, 0.68, m)) * self.appearance
        let barsBlur = 4.5 * sizeScale * smoothstep(0.05, 0.5, m)
        let minBarHeight = ChatInputDictationSendWaveView.minBarHeight * sizeScale
        let barWidth = ChatInputDictationSendWaveView.barWidth * sizeScale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, layer) in self.barLayers.enumerated() {
            let voiceHeight = minBarHeight + (self.barHeights[i] - minBarHeight) * self.appearance
            let height = voiceHeight + (7.0 * sizeScale - voiceHeight) * gather
            let x = center.x + (CGFloat(i) - middle) * ChatInputDictationSendWaveView.barStep * sizeScale * (1.0 - gather)
            let path = CGMutablePath()
            let halfLine = max(0.0, (height - barWidth) * 0.5)
            path.move(to: CGPoint(x: x, y: center.y - halfLine))
            path.addLine(to: CGPoint(x: x, y: center.y + halfLine))
            layer.path = path
            layer.lineWidth = barWidth + 2.5 * sizeScale * gather
        }
        self.barsLayer.opacity = Float(barsAlpha)
        self.setBlur(layer: self.barsLayer, radius: barsBlur, current: &self.barsBlurRadius)
        CATransaction.commit()

        // The plane comes into focus out of the drop, growing and turning into place.
        let focus = smoothstep(0.3, 1.0, m)
        self.iconView.alpha = smoothstep(0.3, 0.7, m)
        let scale = 0.55 + 0.45 * easeOutBack(focus)
        var transform = CGAffineTransform(rotationAngle: -0.25 * (1.0 - focus))
        transform = transform.scaledBy(x: scale, y: scale)
        self.iconView.transform = transform
        self.setBlur(layer: self.iconView.layer, radius: 5.0 * sizeScale * (1.0 - smoothstep(0.3, 0.92, m)), current: &self.iconBlurRadius)
    }

    private func setBlur(layer: CALayer, radius: CGFloat, current: inout CGFloat) {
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
}

/// 0…1 with an overshoot of about 6% on the way.
private func easeOutBack(_ t: CGFloat) -> CGFloat {
    let c1: CGFloat = 1.2
    let c3 = c1 + 1.0
    let u = t - 1.0
    return 1.0 + c3 * u * u * u + c1 * u * u
}

private func smoothstep(_ edge0: CGFloat, _ edge1: CGFloat, _ x: CGFloat) -> CGFloat {
    let t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
}
