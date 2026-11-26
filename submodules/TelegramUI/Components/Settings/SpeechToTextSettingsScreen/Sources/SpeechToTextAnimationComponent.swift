import Foundation
import UIKit
import Display
import ComponentFlow
import AppBundle
import AudioBlob
import ChatTextInputMediaRecordingButton

/// The dictation info sheet's header, after Telegram for Android's: a voice's waveform runs at the microphone from the
/// left and comes out on the right as text, everything moving right at one speed. The bars are alive as a voice's levels
/// are (each pulses, and a ripple runs along them), and they feel the button's gravity: near it they speed up, bow
/// towards it and narrow into a funnel, shivering. Near the microphone each bar falls apart into dust (as a message the
/// Thanos way) that the button sucks in like a black hole: the grains drift out; some peel off up and down and go
/// straight in, the rest join a slow disk circling the button clockwise all round it, then dive in, trailing. The button stays a round, still circle of
/// the accent (it only breathes, and shrinks a little as it takes the dust in), over the chat's own recording blob (the
/// liquid glass one, or the previous one while the server has glass switched off), whose waves swell with the dust.
/// Sparks circle the button like an accretion disk, faster as they spiral in, until it swallows them.
public final class SpeechToTextAnimationComponent: Component {
    public let accentColor: UIColor
    public let isDark: Bool
    /// The chat's liquid glass recording blob (`ChatRecordingBlobView`); otherwise the previous one (`VoiceBlobView`).
    public let usesGlassBlob: Bool
    /// Energy saving: the glass blob keeps only its centre circle, still.
    public let isFlat: Bool
    /// The words that come out of the microphone (a sample dictation), repeated.
    public let text: String

    public init(accentColor: UIColor, isDark: Bool, usesGlassBlob: Bool, isFlat: Bool, text: String) {
        self.accentColor = accentColor
        self.isDark = isDark
        self.usesGlassBlob = usesGlassBlob
        self.isFlat = isFlat
        self.text = text
    }

    public static func ==(lhs: SpeechToTextAnimationComponent, rhs: SpeechToTextAnimationComponent) -> Bool {
        if lhs.accentColor != rhs.accentColor {
            return false
        }
        if lhs.isDark != rhs.isDark {
            return false
        }
        if lhs.usesGlassBlob != rhs.usesGlassBlob {
            return false
        }
        if lhs.isFlat != rhs.isFlat {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        return true
    }

    /// Sizes in points, measured on Android's recording (dp) where they come from it.
    private enum Metrics {
        static let circleDiameter: CGFloat = 72.0
        /// The blob view: its centre circle is 0.45 of it (the glass blob's `centreScale`, the previous blob's least
        /// small blob scale), so 72 points.
        static let blobSide: CGFloat = 160.0
        static let micSize = CGSize(width: 22.0, height: 30.25)
        static let barWidth: CGFloat = 3.0
        static let barStep: CGFloat = 6.0
        static let minBarHeight: CGFloat = 5.0
        static let maxBarHeight: CGFloat = 38.0
        /// Where a bar falls apart, from the centre, before the button's pull (`gravityPull`) draws it in: about 70 points
        /// out, at the blob's waves, as seen.
        static let breakDistance: CGFloat = 86.0
        /// The button's gravity: everything left of it is drawn in by this much at the break, falling off by e every
        /// `gravityReach` points further out (2 points at the waveform's middle, nothing at its left end).
        static let gravityPull: CGFloat = 16.0
        static let gravityReach: CGFloat = 32.0
        /// A grain whirls in to this distance from the centre, fading out from `dustFadeStart` to `dustFadeEnd` as it
        /// goes into the button.
        static let dustTargetRadius: CGFloat = 30.0
        static let dustFadeStart: CGFloat = 44.0
        static let dustFadeEnd: CGFloat = 34.0
        /// The bars break into a grid of cells this big, two across; a grain drawn in a cell is 1 to 2 points.
        static let grainCell: CGFloat = 1.4
        static let grainColumns: Int = 2
        /// Seconds over which a bar's grains come loose, each at its own moment.
        static let detachSpread: Double = 0.18
        /// The grains that go straight in (up or down alike, so the dust by the break is balanced): this long, and up to
        /// `quickFlightRange` more.
        static let quickFlightMin: Double = 0.9
        static let quickFlightRange: Double = 0.5
        /// The rest circle the button about one and a half turns at an even pace (so they ring it evenly), then dive in.
        static let orbitFlightMin: Double = 2.8
        static let orbitFlightRange: Double = 1.2
        static let orbitShare: CGFloat = 0.55
        /// The button's radius: over the blob's own centre circle (36) even at its smallest (`buttonGulpScale` less).
        static let buttonRadius: CGFloat = 38.0
        /// How much the button breathes, and shrinks at most while it takes dust in.
        static let buttonBreath: CGFloat = 0.012
        static let buttonGulpScale: CGFloat = 0.04
        /// Where the text comes out from, from the centre: under the blob's edge.
        static let textStartDistance: CGFloat = 30.0
        /// Points a second, for the bars and the text alike (Android: about 57 dp a second; a little calmer here).
        static let speed: CGFloat = 48.0
        static let fontSize: CGFloat = 20.0
        /// The sparks circling the button: one is born every `sparkInterval` seconds somewhere on a ring between
        /// `sparkRadiusMin` and `sparkRadiusMax`, and spirals in to the button's edge over its life.
        static let sparkInterval: Double = 0.08
        static let sparkLifeMin: Double = 2.8
        static let sparkLifeRange: Double = 1.4
        static let sparkRadiusMin: CGFloat = 56.0
        static let sparkRadiusMax: CGFloat = 96.0
        static let sparkEndRadius: CGFloat = 36.0
        /// Grains over the blob for one unit of its level (which runs to 4): a loud word swells it, a pause lets it
        /// settle near Android's 1.4 times the circle.
        static let arrivingGrainsPerLevel: CGFloat = 60.0
        static let maxBlobLevel: CGFloat = 2.4
    }

    /// A voice's loudness, bar by bar: words of a few syllables with short pauses between them, repeated.
    private static let barLevels: [CGFloat] = {
        var generator = SplitMix64(seed: 0x5eec4)
        var result: [CGFloat] = []
        while result.count < 140 {
            let syllables = 1 + Int(generator.next() % 3)
            let loudness = 0.55 + 0.45 * generator.nextUnit()
            for _ in 0 ..< syllables {
                let length = 3 + Int(generator.next() % 4)
                let peak = loudness * (0.7 + 0.3 * generator.nextUnit())
                for i in 0 ..< length {
                    let shape = pow(sin(CGFloat.pi * (CGFloat(i) + 0.5) / CGFloat(length)), 0.7)
                    let jitter = 0.82 + 0.36 * generator.nextUnit()
                    result.append(max(0.06, min(1.0, peak * shape * jitter)))
                }
            }
            let pause = 1 + Int(generator.next() % 3)
            for _ in 0 ..< pause {
                result.append(0.04 + 0.08 * generator.nextUnit())
            }
        }
        return result
    }()

    public final class View: UIView {
        private let barsContainer = CALayer()
        private let barsMask = CAGradientLayer()
        private let barsLayer = CAShapeLayer()
        /// The dust, over the blob (it goes into the button at its edge): by colour (the accent, and lighter) and by
        /// opacity (a shape layer has one), `dustLayers[colour * 3 + opacity]`.
        private let dustContainer = CALayer()
        private let dustLayers: [CAShapeLayer] = (0 ..< 6).map { _ in CAShapeLayer() }
        private static let dustOpacities: [Float] = [1.0, 0.66, 0.33]

        private let textContainer = CALayer()
        private let textMask = CAGradientLayer()
        private let textLayers: [CALayer] = [CALayer(), CALayer()]
        private var textCycleWidth: CGFloat = 1.0

        private var glassBlobView: ChatRecordingBlobView?
        private var voiceBlobView: VoiceBlobView?
        private let micView = UIImageView()
        /// The sparks, over the blob: dots and four-pointed stars, by opacity (`sparkLayers[shape * 3 + opacity]`).
        private let sparksContainer = CALayer()
        private let sparkLayers: [CAShapeLayer] = (0 ..< 6).map { _ in CAShapeLayer() }

        /// The button over the blob's centre: the accent, with a faint glass rim.
        private let buttonFill = CAShapeLayer()
        private let buttonRim = CAShapeLayer()
        /// How much the button is gulping (0...1), eased towards the dust reaching it.
        private var gulp: CGFloat = 0.0

        private var component: SpeechToTextAnimationComponent?
        private var displayLink: ConstantDisplayLinkAnimator?
        private let startTime = CACurrentMediaTime()

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.isUserInteractionEnabled = false
            self.isAccessibilityElement = false

            self.barsLayer.lineWidth = Metrics.barWidth
            self.barsLayer.lineCap = .round
            self.barsLayer.lineJoin = .round
            self.barsLayer.fillColor = nil
            self.barsContainer.addSublayer(self.barsLayer)
            // The waveform fades in from the left edge.
            self.barsMask.startPoint = CGPoint(x: 0.0, y: 0.5)
            self.barsMask.endPoint = CGPoint(x: 1.0, y: 0.5)
            self.barsMask.colors = [UIColor(white: 0.0, alpha: 0.0).cgColor, UIColor(white: 0.0, alpha: 1.0).cgColor]
            self.barsMask.locations = [0.0, 0.34]
            self.barsContainer.mask = self.barsMask
            self.layer.addSublayer(self.barsContainer)

            for (i, layer) in self.dustLayers.enumerated() {
                layer.lineWidth = 0.0
                layer.opacity = View.dustOpacities[i % 3]
                self.dustContainer.addSublayer(layer)
            }
            self.layer.addSublayer(self.dustContainer)

            // The text comes out from under the blob and fades out at the right edge.
            for layer in self.textLayers {
                layer.contentsGravity = .resize
                self.textContainer.addSublayer(layer)
            }
            self.textMask.startPoint = CGPoint(x: 0.0, y: 0.5)
            self.textMask.endPoint = CGPoint(x: 1.0, y: 0.5)
            self.textMask.colors = [UIColor(white: 0.0, alpha: 0.0).cgColor, UIColor(white: 0.0, alpha: 1.0).cgColor, UIColor(white: 0.0, alpha: 1.0).cgColor, UIColor(white: 0.0, alpha: 0.0).cgColor]
            self.textMask.locations = [0.0, 0.17, 0.62, 1.0]
            self.textContainer.mask = self.textMask
            self.layer.addSublayer(self.textContainer)

            self.micView.contentMode = .scaleToFill

            self.buttonRim.fillColor = UIColor.clear.cgColor
            self.buttonRim.lineWidth = 1.0

            for (i, layer) in self.sparkLayers.enumerated() {
                layer.lineWidth = 0.0
                layer.opacity = View.dustOpacities[i % 3]
                self.sparksContainer.addSublayer(layer)
            }

            self.displayLink = ConstantDisplayLinkAnimator(update: { [weak self] in
                self?.tick()
            })
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.displayLink?.invalidate()
        }

        override public func didMoveToWindow() {
            super.didMoveToWindow()

            self.displayLink?.isPaused = self.window == nil
            if self.window != nil {
                self.tick()
            }
        }

        func update(component: SpeechToTextAnimationComponent, availableSize: CGSize) -> CGSize {
            let previous = self.component
            self.component = component

            if previous?.usesGlassBlob != component.usesGlassBlob {
                self.glassBlobView?.removeFromSuperview()
                self.glassBlobView = nil
                self.voiceBlobView?.removeFromSuperview()
                self.voiceBlobView = nil
                let blobFrame = CGRect(origin: CGPoint(), size: CGSize(width: Metrics.blobSide, height: Metrics.blobSide))
                if component.usesGlassBlob {
                    let blobView = ChatRecordingBlobView(frame: blobFrame)
                    self.glassBlobView = blobView
                    self.addSubview(blobView)
                } else {
                    // As the chat's mic button sets it up.
                    let blobView = VoiceBlobView(frame: blobFrame, maxLevel: 4.0, smallBlobRange: (0.45, 0.55), mediumBlobRange: (0.52, 0.87), bigBlobRange: (0.57, 1.0))
                    self.voiceBlobView = blobView
                    self.addSubview(blobView)
                }
                self.layer.addSublayer(self.buttonFill)
                self.layer.addSublayer(self.buttonRim)
                self.addSubview(self.micView)
                self.layer.addSublayer(self.dustContainer)
                self.layer.addSublayer(self.sparksContainer)
            }
            if previous?.accentColor != component.accentColor || previous?.isDark != component.isDark || previous?.isFlat != component.isFlat || previous?.usesGlassBlob != component.usesGlassBlob {
                if let blobView = self.glassBlobView {
                    blobView.isDarkAppearance = component.isDark
                    blobView.isFlat = component.isFlat
                    blobView.setColor(component.accentColor)
                    blobView.startAnimating()
                }
                if let blobView = self.voiceBlobView {
                    blobView.setColor(component.accentColor)
                    blobView.startAnimating(immediately: true)
                }
                self.barsLayer.strokeColor = component.accentColor.cgColor
                let lightColor = component.accentColor.mixedWith(.white, alpha: 0.45)
                for (i, layer) in self.dustLayers.enumerated() {
                    layer.fillColor = (i < 3 ? component.accentColor : lightColor).cgColor
                }
                // The design's white microphone (Settings ▸ Dictation's icon).
                self.micView.image = UIImage(bundleImageName: "Settings/Dictation/Microphone")
                for layer in self.sparkLayers {
                    layer.fillColor = component.accentColor.cgColor
                }
                self.buttonFill.fillColor = component.accentColor.cgColor
                self.buttonRim.strokeColor = UIColor(white: 1.0, alpha: component.isDark ? 0.16 : 0.26).cgColor
            }
            if previous?.text != component.text || previous?.accentColor != component.accentColor {
                self.updateText(component.text, color: component.accentColor.withMultipliedAlpha(0.85))
            }

            let size = availableSize
            let center = CGPoint(x: floor(size.width * 0.5), y: floor(size.height * 0.5))
            let blobFrame = CGRect(origin: CGPoint(x: center.x - Metrics.blobSide * 0.5, y: center.y - Metrics.blobSide * 0.5), size: CGSize(width: Metrics.blobSide, height: Metrics.blobSide))
            self.glassBlobView?.bounds = CGRect(origin: CGPoint(), size: blobFrame.size)
            self.glassBlobView?.center = center
            self.voiceBlobView?.bounds = CGRect(origin: CGPoint(), size: blobFrame.size)
            self.voiceBlobView?.center = center
            self.micView.bounds = CGRect(origin: CGPoint(), size: Metrics.micSize)
            self.micView.center = center

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let barsFrame = CGRect(x: 0.0, y: 0.0, width: max(1.0, center.x), height: size.height)
            self.barsContainer.frame = barsFrame
            // The waveform fades in over its first 43 points, wherever the button is.
            self.barsMask.locations = [0.0, NSNumber(value: Double(min(1.0, 43.0 / barsFrame.width)))]
            self.barsMask.frame = CGRect(origin: CGPoint(), size: barsFrame.size)
            self.barsLayer.frame = CGRect(origin: CGPoint(), size: barsFrame.size)
            self.dustContainer.frame = CGRect(origin: CGPoint(), size: size)
            for layer in [self.buttonFill, self.buttonRim] {
                layer.frame = CGRect(origin: CGPoint(), size: size)
            }
            for layer in self.dustLayers {
                layer.frame = CGRect(origin: CGPoint(), size: size)
            }
            let textFrame = CGRect(x: center.x + Metrics.textStartDistance, y: 0.0, width: max(1.0, size.width - center.x - Metrics.textStartDistance), height: size.height)
            self.textContainer.frame = textFrame
            self.textMask.frame = CGRect(origin: CGPoint(), size: textFrame.size)
            self.sparksContainer.frame = CGRect(origin: CGPoint(), size: size)
            for layer in self.sparkLayers {
                layer.frame = CGRect(origin: CGPoint(), size: size)
            }
            CATransaction.commit()

            self.tick()

            return size
        }

        private func updateText(_ text: String, color: UIColor) {
            let string = NSAttributedString(string: text + "  ·  ", font: Font.regular(Metrics.fontSize), textColor: color)
            let bounds = string.boundingRect(with: CGSize(width: 10000.0, height: 100.0), options: .usesLineFragmentOrigin, context: nil)
            let imageSize = CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
            let image = generateImage(imageSize, rotatedContext: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                UIGraphicsPushContext(context)
                string.draw(at: CGPoint())
                UIGraphicsPopContext()
            })
            self.textCycleWidth = max(1.0, imageSize.width)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for layer in self.textLayers {
                layer.contents = image?.cgImage
                layer.contentsScale = image?.scale ?? UIScreenScale
                layer.bounds = CGRect(origin: CGPoint(), size: imageSize)
            }
            CATransaction.commit()
        }

        private func tick() {
            let size = self.bounds.size
            guard size.width > 0.0, self.component != nil else {
                return
            }
            let time = CACurrentMediaTime() - self.startTime
            let shift = CGFloat(time) * Metrics.speed
            let centerX = floor(size.width * 0.5)
            let centerY = floor(size.height * 0.5)
            let levels = SpeechToTextAnimationComponent.barLevels

            // Bar `k` stands at `breakX + shift - k * step` and falls apart when it gets to `breakX`, `k * step / speed`
            // seconds in.
            let breakX = centerX - Metrics.breakDistance
            let barsPath = CGMutablePath()
            let dustPaths: [CGMutablePath] = (0 ..< 6).map { _ in CGMutablePath() }
            // A live waveform: each bar breathes at its own unhurried pace around its word's loudness, and a slow ripple
            // runs along them.
            let barHeight: (Int, CGFloat, Double) -> CGFloat = { k, x, at in
                let loudness = levels[((k % levels.count) + levels.count) % levels.count]
                let frequency = 0.6 + 0.7 * Double(hashNoise(k, 0, 20))
                let pulse = CGFloat(0.5 + 0.5 * sin(2.0 * Double.pi * (frequency * at + Double(hashNoise(k, 0, 21)))))
                let ripple = 0.5 + 0.5 * sin(x * 0.04 - CGFloat(at) * 3.0)
                let level = min(1.0, loudness * (0.45 + 0.4 * pulse + 0.25 * ripple))
                return Metrics.minBarHeight + (Metrics.maxBarHeight - Metrics.minBarHeight) * level
            }

            // The button's gravity bends the space left of it: a point is drawn in towards the centre, the more the nearer.
            // A bar's middle is pulled more than its ends, so it bows towards the button and narrows, and it speeds up as
            // it nears; close in it shivers.
            let shiver = CGFloat(time) * 9.0
            let gravity: (CGPoint) -> CGPoint = { point in
                let dx = centerX - point.x
                let dy = centerY - point.y
                let distance = max(1.0, sqrt(dx * dx + dy * dy))
                let pull = min(Metrics.gravityPull * 1.6, Metrics.gravityPull * exp((Metrics.breakDistance - distance) / Metrics.gravityReach))
                let closeness = pull / Metrics.gravityPull
                let factor = min(pull, distance - 24.0) / distance
                // A bar bows towards the button (its middle leads), its ends close in on the middle line, and close in it
                // shivers a little.
                let offset = point.y - centerY
                let bow = 4.5 * closeness * max(0.0, 1.0 - offset * offset / (24.0 * 24.0))
                let squeeze = 0.12 * min(1.0, closeness) * offset
                let wave = 0.5 * closeness * closeness * sin(point.y * 0.18 - shiver)
                return CGPoint(x: point.x + dx * factor + bow + wave, y: point.y + dy * factor - squeeze)
            }

            let firstWhole = Int(floor(shift / Metrics.barStep)) + 1
            let lastBar = Int(floor((breakX + shift + Metrics.barWidth) / Metrics.barStep))
            if firstWhole <= lastBar {
                for k in firstWhole ... lastBar {
                    let x = breakX + shift - CGFloat(k) * Metrics.barStep
                    let height = barHeight(k, x, time)
                    // A line from the top to the bottom of the bar (less the round caps), bent by gravity.
                    let lineX = x + Metrics.barWidth * 0.5
                    let half = max(0.0, (height - Metrics.barWidth) * 0.5)
                    let samples = 7
                    for sample in 0 ..< samples {
                        let y = centerY - half + 2.0 * half * CGFloat(sample) / CGFloat(samples - 1)
                        let point = gravity(CGPoint(x: lineX, y: y))
                        if sample == 0 {
                            barsPath.move(to: point)
                        } else {
                            barsPath.addLine(to: point)
                        }
                    }
                }
            }

            // The bars that fell apart lately, as dust. A grain's path is a function of the time since its bar broke, so
            // frames dropped or late change nothing.
            let cell = Metrics.grainCell
            let lifetime = Metrics.detachSpread + Metrics.orbitFlightMin + Metrics.orbitFlightRange
            let firstBroken = Int(ceil((shift - CGFloat(lifetime) * Metrics.speed) / Metrics.barStep))
            let lastBroken = firstWhole - 1
            var arriving: CGFloat = 0.0
            var swallowing: CGFloat = 0.0
            let addGrain: (CGPoint, CGFloat, CGFloat, Int) -> Void = { position, size, alpha, colorIndex in
                if alpha < 0.08 {
                    return
                }
                let opacityIndex = alpha > 0.83 ? 0 : (alpha > 0.5 ? 1 : 2)
                dustPaths[colorIndex * 3 + opacityIndex].addRect(CGRect(x: position.x - size * 0.5, y: position.y - size * 0.5, width: size, height: size))
            }
            if firstBroken <= lastBroken {
                for k in firstBroken ... lastBroken {
                    let sinceBreak = Double(shift - CGFloat(k) * Metrics.barStep) / Double(Metrics.speed)
                    let height = barHeight(k, breakX, time - sinceBreak)
                    let rows = max(2, Int((height / cell).rounded()))
                    let top = centerY - CGFloat(rows) * cell * 0.5
                    for row in 0 ..< rows {
                        for column in 0 ..< Metrics.grainColumns {
                            let j = row * Metrics.grainColumns + column
                            let detach = Metrics.detachSpread * Double(hashNoise(k, j, 0))
                            let orbits = hashNoise(k, j, 9) < Metrics.orbitShare
                            let flight = orbits ? (Metrics.orbitFlightMin + Metrics.orbitFlightRange * Double(hashNoise(k, j, 1))) : (Metrics.quickFlightMin + Metrics.quickFlightRange * Double(hashNoise(k, j, 1)))
                            let progress = CGFloat((sinceBreak - detach) / flight)
                            if progress >= 1.0 {
                                continue
                            }
                            let gridX = breakX + CGFloat(column) * cell + cell * 0.5
                            let gridY = top + CGFloat(row) * cell + cell * 0.5
                            let grainSize = 1.0 + 1.0 * hashNoise(k, j, 6)
                            if progress < 0.0 {
                                // Not loose yet: still part of the bar, moving with it.
                                addGrain(gravity(CGPoint(x: gridX + CGFloat(sinceBreak) * Metrics.speed, y: gridY)), cell * 1.05, 1.0, 0)
                                continue
                            }
                            // Loose: a drift out of the bar, then either straight in (up or down) or round the button
                            // clockwise with the sparks' disk, at an even pace, diving in at the end.
                            // It comes loose where gravity has drawn it to.
                            let start = gravity(CGPoint(x: gridX + CGFloat(detach) * Metrics.speed, y: gridY))
                            let dx0 = start.x - centerX
                            let dy0 = start.y - centerY
                            let radius0 = sqrt(dx0 * dx0 + dy0 * dy0)
                            let angle0 = atan2(dy0, dx0)
                            let swirl: CGFloat
                            if orbits {
                                swirl = 6.0 + 3.0 * hashNoise(k, j, 3)
                            } else {
                                swirl = (hashNoise(k, j, 2) < 0.5 ? 1.0 : -1.0) * (1.6 + 1.4 * hashNoise(k, j, 3))
                            }
                            let puffAngle = 2.0 * CGFloat.pi * hashNoise(k, j, 7)
                            let puffLength = 5.0 + 11.0 * hashNoise(k, j, 8)
                            let brightness = 0.6 + 0.4 * hashNoise(k, j, 4)
                            let place: (CGFloat) -> (CGPoint, CGFloat) = { p in
                                let pull = orbits ? (0.1 * p + 0.9 * p * p * p) : (0.12 * p + 0.88 * pow(p, 2.2))
                                let turn = orbits ? (0.85 * p + 0.15 * p * p) : pow(p, 1.25)
                                let radius = Metrics.dustTargetRadius + (radius0 - Metrics.dustTargetRadius) * (1.0 - pull)
                                let angle = angle0 + swirl * turn
                                let puff = puffLength * sin(CGFloat.pi * min(1.0, p / 0.35))
                                let point = CGPoint(x: centerX + radius * cos(angle) + puff * cos(puffAngle), y: centerY + radius * sin(angle) + puff * sin(puffAngle))
                                return (point, radius)
                            }
                            let (position, radius) = place(progress)
                            let fade = max(0.0, min(1.0, (radius - Metrics.dustFadeEnd) / (Metrics.dustFadeStart - Metrics.dustFadeEnd)))
                            let size = grainSize * (1.0 - 0.35 * progress * progress)
                            // The accent shows on the blob's light glass; a few lighter grains glint.
                            let colorIndex = hashNoise(k, j, 5) < 0.2 ? 1 : 0
                            addGrain(position, size, brightness * fade, colorIndex)
                            // Grains trail as they dive in.
                            if progress > (orbits ? 0.82 : 0.6) {
                                let (trailPosition, _) = place(progress - (orbits ? 0.015 : 0.035))
                                addGrain(trailPosition, size * 0.8, brightness * fade * 0.45, colorIndex)
                            }
                            if radius < 48.0 {
                                arriving += 1.0
                            }
                            if radius < Metrics.dustFadeStart {
                                swallowing += 1.0
                            }
                        }
                    }
                }
            }

            let textShift = shift.truncatingRemainder(dividingBy: self.textCycleWidth)
            let textY = floor(centerY - (self.textLayers.first?.bounds.height ?? 0.0) * 0.5)

            // The button stays put and round: it only breathes, and shrinks a little while dust goes in.
            self.gulp += (min(1.0, swallowing / 70.0) - self.gulp) * 0.18
            let buttonCenter = CGPoint(x: centerX, y: centerY)
            let buttonScale = 1.0 + Metrics.buttonBreath * sin(2.0 * CGFloat.pi * 0.5 * CGFloat(time)) - Metrics.buttonGulpScale * self.gulp
            let buttonRadius = Metrics.buttonRadius * buttonScale
            let buttonPath = CGPath(ellipseIn: CGRect(x: buttonCenter.x - buttonRadius, y: buttonCenter.y - buttonRadius, width: buttonRadius * 2.0, height: buttonRadius * 2.0), transform: nil)

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.barsLayer.path = barsPath
            for (i, layer) in self.dustLayers.enumerated() {
                layer.path = dustPaths[i]
            }
            for (i, layer) in self.textLayers.enumerated() {
                let x = textShift - self.textCycleWidth * CGFloat(1 - i)
                layer.position = CGPoint(x: x + layer.bounds.width * 0.5, y: textY + layer.bounds.height * 0.5)
            }
            self.buttonFill.path = buttonPath
            self.buttonRim.path = buttonPath
            self.micView.transform = CGAffineTransform(scaleX: buttonScale, y: buttonScale)
            CATransaction.commit()

            // The blob's waves swell with the dust that reaches it, and it throws more sparks.
            let blobLevel = min(Metrics.maxBlobLevel, arriving / Metrics.arrivingGrainsPerLevel)
            self.glassBlobView?.updateLevel(blobLevel)
            self.voiceBlobView?.updateLevel(blobLevel)
            self.updateSparks(time: time, center: CGPoint(x: centerX, y: centerY), level: blobLevel)
        }

        /// The sparks now. Spark `i` is born at `i * sparkInterval` seconds on a ring round the button and circles it
        /// clockwise, faster and faster as it spirals in to the button's edge, where it is swallowed: a function of the
        /// time, so frames dropped or late change nothing. They twinkle, and shine brighter while the blob is swollen.
        private func updateSparks(time: Double, center: CGPoint, level: CGFloat) {
            let paths: [CGMutablePath] = (0 ..< 6).map { _ in CGMutablePath() }
            let lifeMax = Metrics.sparkLifeMin + Metrics.sparkLifeRange
            let first = Int(floor((time - lifeMax) / Metrics.sparkInterval))
            let last = Int(floor(time / Metrics.sparkInterval))
            let shine = 0.75 + 0.25 * min(1.0, level / Metrics.maxBlobLevel)
            if first <= last {
                for i in first ... last {
                    let age = time - Double(i) * Metrics.sparkInterval
                    let life = Metrics.sparkLifeMin + Metrics.sparkLifeRange * Double(hashNoise(i, 0, 30))
                    if age < 0.0 || age >= life {
                        continue
                    }
                    let progress = CGFloat(age / life)
                    let radius0 = Metrics.sparkRadiusMin + (Metrics.sparkRadiusMax - Metrics.sparkRadiusMin) * hashNoise(i, 0, 31)
                    let radius = radius0 - (radius0 - Metrics.sparkEndRadius) * pow(progress, 1.8)
                    let angle = 2.0 * CGFloat.pi * hashNoise(i, 0, 32) + 0.55 * CGFloat(age) + 1.8 * pow(progress, 2.4)
                    // A disk seen a little from above.
                    let position = CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle) * 0.9)
                    let appear = min(1.0, CGFloat(age) / 0.35)
                    let swallow = max(0.0, min(1.0, (radius - Metrics.sparkEndRadius) / 10.0))
                    let twinkle = 0.75 + 0.25 * sin(CGFloat(age) * 9.0 + 6.0 * hashNoise(i, 0, 33))
                    let alpha = appear * swallow * twinkle * shine * (0.7 + 0.3 * hashNoise(i, 0, 34))
                    if alpha < 0.08 {
                        continue
                    }
                    let opacityIndex = alpha > 0.83 ? 0 : (alpha > 0.5 ? 1 : 2)
                    let isStar = hashNoise(i, 0, 35) < 0.3
                    if isStar {
                        // A four-pointed star, turning slowly.
                        let outer = (2.8 + 2.8 * hashNoise(i, 0, 36)) * (1.0 - 0.4 * progress)
                        let inner = outer * 0.2
                        let spin = CGFloat(age) * 1.2
                        let star = CGMutablePath()
                        for corner in 0 ..< 8 {
                            let cornerAngle = spin + CGFloat(corner) * CGFloat.pi / 4.0
                            let cornerRadius = corner % 2 == 0 ? outer : inner
                            let point = CGPoint(x: position.x + cos(cornerAngle) * cornerRadius, y: position.y + sin(cornerAngle) * cornerRadius)
                            if corner == 0 {
                                star.move(to: point)
                            } else {
                                star.addLine(to: point)
                            }
                        }
                        star.closeSubpath()
                        paths[3 + opacityIndex].addPath(star)
                    } else {
                        let size = (1.4 + 1.6 * hashNoise(i, 0, 36)) * (1.0 - 0.35 * progress)
                        paths[opacityIndex].addEllipse(in: CGRect(x: position.x - size * 0.5, y: position.y - size * 0.5, width: size, height: size))
                    }
                }
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (i, layer) in self.sparkLayers.enumerated() {
                layer.path = paths[i]
            }
            CATransaction.commit()
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize)
    }
}

/// A stable pseudo-random value in 0..<1 for its arguments (a dot's scatter keeps while it moves).
private func hashNoise(_ a: Int, _ b: Int, _ c: Int) -> CGFloat {
    var h = UInt64(bitPattern: Int64(a)) &* 0x9E3779B97F4A7C15
    h ^= UInt64(bitPattern: Int64(b)) &* 0xC2B2AE3D27D4EB4F
    h ^= UInt64(bitPattern: Int64(c)) &* 0x165667B19E3779F9
    h ^= h >> 29
    h = h &* 0xBF58476D1CE4E5B9
    h ^= h >> 32
    return CGFloat(h & 0xFFFFFF) / CGFloat(0x1000000)
}

private struct SplitMix64 {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        self.state = self.state &+ 0x9E3779B97F4A7C15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    mutating func nextUnit() -> CGFloat {
        return CGFloat(self.next() >> 11) / CGFloat(1 << 53)
    }
}
