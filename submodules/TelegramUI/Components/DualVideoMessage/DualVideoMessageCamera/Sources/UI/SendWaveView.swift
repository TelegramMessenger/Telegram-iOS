import UIKit

// From the Speech To Text project (Telegram-iOS, ChatInputDictation): the composer's send glyph, a paper plane, and
// the send button's face while dictating — three wave lines that follow the voice, turning into the plane through a
// blur when the voice falls silent and back when it returns. Telegram's Display helpers (SimpleLayer, SimpleShapeLayer,
// SharedDisplayLinkDriver, CALayer.blur()) are replaced by their plain UIKit / Core Animation counterparts here.

@available(iOS 17.0, *)
enum PaperPlane {
    /// The composer's send glyph (`Chat/Input/Text/SendIcon`, a paper plane) as a path in that asset's 30 × 30 box, from
    /// its PDF, so that it can be drawn at any size.
    static let path: CGPath = {
        // The PDF's points, y up, moved by its (4, 6.437256) translation; flipped into the box, y down.
        let transform = CGAffineTransform(a: 1.0, b: 0.0, c: 0.0, d: -1.0, tx: 4.0, ty: 30.0 - 6.437256)
        let path = CGMutablePath()
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            return CGPoint(x: x, y: y).applying(transform)
        }
        path.move(to: p(1.374896, 9.472263))
        let curves: [(CGFloat, CGFloat, CGFloat, CGFloat, CGFloat, CGFloat)] = [
            (1.374896, 9.472263, 9.427943, 12.958834, 12.114815, 14.069384),
            (17.229191, 16.183283, 18.291916, 16.550489, 18.984585, 16.562614),
            (19.136930, 16.565281, 19.477566, 16.527763, 19.698214, 16.349846),
            (19.884525, 16.199615, 19.935787, 15.996675, 19.960318, 15.854240),
            (19.984848, 15.711806, 20.015392, 15.387336, 19.991110, 15.133804),
            (19.713961, 12.240038, 18.514738, 5.217632, 17.904642, 1.976564),
            (17.646488, 0.605147, 17.138172, 0.145317, 16.646065, 0.100317),
            (15.576601, 0.002522, 14.764499, 0.802658, 13.728671, 1.477396),
            (12.107805, 2.533228, 11.192119, 3.190486, 9.618788, 4.220782),
            (7.800531, 5.411469, 8.979231, 6.065889, 10.015450, 7.135397),
            (10.286633, 7.415293, 14.998713, 11.674402, 15.089916, 12.060770),
            (15.101322, 12.109092, 15.111909, 12.289213, 15.004227, 12.384323),
            (14.896544, 12.479433, 14.737615, 12.446909, 14.622927, 12.421043),
            (14.379076, 12.366045, 6.854864, 7.318857, 6.854864, 7.318857),
            (6.854864, 7.318857, 5.752395, 6.566566, 4.857699, 6.585774),
            (4.200145, 6.599892, 2.935277, 6.955233, 1.994976, 7.258969),
            (0.841660, 7.631515, -0.074973, 7.828483, 0.004845, 8.461180),
            (0.067207, 8.955502, 1.374896, 9.472263, 1.374896, 9.472263)
        ]
        for (x1, y1, x2, y2, x, y) in curves {
            path.addCurve(to: p(x, y), control1: p(x1, y1), control2: p(x2, y2))
        }
        path.closeSubpath()
        return path
    }()

    /// The plane, `scale` times as large as on the composer's send button, on a canvas as much larger than that
    /// button's image (34 × 34, the glyph's box in its middle).
    static func image(scale: CGFloat, color: UIColor) -> UIImage {
        let side = ceil(34.0 * scale)
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { context in
            let cg = context.cgContext
            cg.translateBy(x: (side - 30.0 * scale) * 0.5, y: (side - 30.0 * scale) * 0.5)
            cg.scaleBy(x: scale, y: scale)
            cg.addPath(Self.path)
            cg.setFillColor(color.cgColor)
            cg.fillPath(using: .evenOdd)
        }
    }
}

/// The send button's face while recording: three wave lines that follow the voice while the user speaks, and the send
/// glyph once they fall silent. The two replace each other through a blur, the way symbols do on iOS: the lines draw
/// together into one soft drop as they go out of focus, and the paper plane comes into focus out of it, settling with
/// a touch of overshoot; when the voice returns the plane melts back into the drop and the lines spread out of it.
@available(iOS 17.0, *)
final class SendWaveView: UIView {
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
    private let barsLayer = CALayer()
    private let barLayers: [CAShapeLayer]
    private let iconView = UIImageView()

    private var displayLink: CADisplayLink?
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
    /// The lines grow in once the button has landed.
    private var appearance: CGFloat = 0.0
    private var appearanceStart: Double

    private var settleCompletion: (() -> Void)?
    private var barsBlurRadius: CGFloat = 0.0
    private var iconBlurRadius: CGFloat = 0.0
    /// How much larger than in the composer's send button it is drawn.
    private let scale: CGFloat

    init(frame: CGRect = .zero, scale: CGFloat) {
        self.scale = scale
        var barLayers: [CAShapeLayer] = []
        for _ in 0 ..< Self.barCount {
            let layer = CAShapeLayer()
            layer.fillColor = nil
            layer.lineCap = .round
            layer.lineJoin = .round
            barLayers.append(layer)
        }
        self.barLayers = barLayers
        self.barHeights = Array(repeating: Self.minBarHeight * scale, count: Self.barCount)
        self.barVelocities = Array(repeating: 0.0, count: Self.barCount)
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

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.displayLink?.invalidate()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        // Off screen there is nothing to settle.
        if self.window == nil, let settleCompletion = self.settleCompletion {
            self.settleCompletion = nil
            settleCompletion()
        }
        self.updateDisplayLink()
    }

    /// `icon` is the button's own glyph, drawn centered at `iconCenter`; the lines take `color`.
    func update(size: CGSize, color: UIColor, icon: UIImage?, iconCenter: CGPoint) {
        for layer in self.barLayers {
            layer.strokeColor = color.cgColor
        }
        if self.iconView.image !== icon {
            self.iconView.image = icon
        }
        if let icon {
            self.iconView.bounds = CGRect(origin: .zero, size: icon.size)
        }
        self.iconView.center = iconCenter
        self.iconCenter = iconCenter
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.barsLayer.frame = CGRect(origin: .zero, size: size)
        CATransaction.commit()
        self.updateGeometry()
    }

    /// The voice level, 0…1.
    func setLevel(_ level: CGFloat) {
        self.level = max(0.0, min(1.0, level))
        if self.isListening && self.level > Self.speechLevel {
            self.lastVoiceTimestamp = CACurrentMediaTime()
        }
        self.updateDisplayLink()
    }

    /// Once it stops listening the button keeps its glyph.
    func setListening(_ isListening: Bool) {
        if self.isListening != isListening {
            self.isListening = isListening
            self.updateDisplayLink()
        }
    }

    /// It starts out resting on the glyph, as if the voice had just fallen silent: the lines come out of it once the
    /// voice is heard.
    func startOnGlyph() {
        self.morph = 1.0
        self.appearance = 1.0
        self.lastVoiceTimestamp = CACurrentMediaTime() - Self.silenceHold - 1.0
        self.updateGeometry()
        self.updateDisplayLink()
    }

    /// Goes to the glyph, if it is not there yet, and calls back once it rests on it.
    func settle(completion: @escaping () -> Void) {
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
        return CACurrentMediaTime() - self.lastVoiceTimestamp > Self.silenceHold ? 1.0 : 0.0
    }

    private var isAtRest: Bool {
        return self.targetMorph == 1.0 && self.morph >= 1.0 && self.appearance >= 1.0
    }

    private func updateDisplayLink() {
        if self.window != nil && (!self.isAtRest || self.settleCompletion != nil) {
            if self.displayLink == nil {
                self.lastTimestamp = nil
                let link = CADisplayLink(target: SendWaveTarget(self), selector: #selector(SendWaveTarget.tick))
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)
                link.add(to: .main, forMode: .common)
                self.displayLink = link
            }
        } else if let displayLink = self.displayLink {
            self.displayLink = nil
            displayLink.invalidate()
        }
    }

    fileprivate func tick() {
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
        let minBarHeight = Self.minBarHeight * self.scale
        let maxBarHeight = Self.maxBarHeight * self.scale
        for i in 0 ..< self.barHeights.count {
            let sway = 0.5 + 0.5 * sin(self.phase * Self.barSpeeds[i] + CGFloat(i) * 2.1)
            let idle = 0.06 + 0.05 * sin(self.phase * 0.8 + CGFloat(i) * 1.6)
            let value = max(idle, voice * Self.barWeights[i] * (0.45 + 0.55 * sway))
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
        let middle = CGFloat(Self.barCount - 1) * 0.5

        // The lines gather into a short, round drop while they go out of focus and fade.
        let sizeScale = self.scale
        let gather = smoothstep(0.0, 0.55, m)
        let barsAlpha = (1.0 - smoothstep(0.38, 0.68, m)) * self.appearance
        let barsBlur = 4.5 * sizeScale * smoothstep(0.05, 0.5, m)
        let minBarHeight = Self.minBarHeight * sizeScale
        let barWidth = Self.barWidth * sizeScale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (i, layer) in self.barLayers.enumerated() {
            let voiceHeight = minBarHeight + (self.barHeights[i] - minBarHeight) * self.appearance
            let height = voiceHeight + (7.0 * sizeScale - voiceHeight) * gather
            let x = center.x + (CGFloat(i) - middle) * Self.barStep * sizeScale * (1.0 - gather)
            let path = CGMutablePath()
            let halfLine = max(0.0, (height - barWidth) * 0.5)
            path.move(to: CGPoint(x: x, y: center.y - halfLine))
            path.addLine(to: CGPoint(x: x, y: center.y + halfLine))
            layer.path = path
            layer.lineWidth = barWidth + 2.5 * sizeScale * gather
        }
        self.barsLayer.opacity = Float(barsAlpha)
        Self.setBlur(layer: self.barsLayer, radius: barsBlur, current: &self.barsBlurRadius)
        CATransaction.commit()

        // The plane comes into focus out of the drop, growing and turning into place.
        let focus = smoothstep(0.3, 1.0, m)
        self.iconView.alpha = smoothstep(0.3, 0.7, m)
        let scale = 0.55 + 0.45 * easeOutBack(focus)
        var transform = CGAffineTransform(rotationAngle: -0.25 * (1.0 - focus))
        transform = transform.scaledBy(x: scale, y: scale)
        self.iconView.transform = transform
        Self.setBlur(layer: self.iconView.layer, radius: 5.0 * sizeScale * (1.0 - smoothstep(0.3, 0.92, m)), current: &self.iconBlurRadius)
    }

    /// A Gaussian blur on a layer, as Telegram's `CALayer.blur()` makes it (Core Animation's own filter).
    private static func setBlur(layer: CALayer, radius: CGFloat, current: inout CGFloat) {
        if radius < 0.05 {
            if current != 0.0 {
                current = 0.0
                layer.filters = nil
            }
            return
        }
        if current == 0.0 {
            guard let blur = self.makeBlur() else {
                return
            }
            blur.setValue(radius as NSNumber, forKey: "inputRadius")
            layer.filters = [blur]
        } else {
            layer.setValue(radius as NSNumber, forKeyPath: "filters.gaussianBlur.inputRadius")
        }
        current = radius
    }

    private static func makeBlur() -> NSObject? {
        guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type else {
            return nil
        }
        let selector = NSSelectorFromString("filterWithName:")
        guard filterClass.responds(to: selector) else {
            return nil
        }
        return filterClass.perform(selector, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject
    }
}

@available(iOS 17.0, *)
private final class SendWaveTarget {
    weak var view: SendWaveView?

    init(_ view: SendWaveView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        if let view = self.view {
            view.tick()
        } else {
            link.invalidate()
        }
    }
}

/// 0…1 with an overshoot of about 6% on the way.
@available(iOS 17.0, *)
private func easeOutBack(_ t: CGFloat) -> CGFloat {
    let c1: CGFloat = 1.2
    let c3 = c1 + 1.0
    let u = t - 1.0
    return 1.0 + c3 * u * u * u + c1 * u * u
}
