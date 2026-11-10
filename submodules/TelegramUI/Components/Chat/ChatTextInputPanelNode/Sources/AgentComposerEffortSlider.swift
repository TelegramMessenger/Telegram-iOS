import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ContextUI
import TelegramPresentationData
import AccountContext
import TelegramCore

/// The effort slider at the bottom of the agent composer's menu (Figma "Menu Slider · Effort"): a separator
/// line, "Effort" with the chosen step's title, and a 30 pt track of five steps filled up to its knob.
///
/// The knob is the system slider's, a liquid glass drop while it is dragged. The fill shows the effort: its colors warm
/// from the Figma blue at Low to violet and pink at Max, and above Low particles stream through it towards the knob,
/// faster and denser with every step. Max adds the agent's light: a flowing aurora in the fill, a glow under the track,
/// light spiralling into the knob as into a black hole, and a physical push when the knob gets there.
final class AgentComposerEffortSliderItem: ContextMenuCustomItem {
    /// The separator line over the slider's title, from the item's top. A scrolling list above runs on down to it.
    static let separatorY: CGFloat = 10.0

    private let efforts: [AgentComposerEffort]
    private let effort: AgentComposerEffort
    private let effortChanged: (AgentComposerEffort) -> Void

    init(efforts: [AgentComposerEffort], effort: AgentComposerEffort, effortChanged: @escaping (AgentComposerEffort) -> Void) {
        self.efforts = efforts
        self.effort = effort
        self.effortChanged = effortChanged
    }

    func node(presentationData: PresentationData, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode {
        return AgentComposerEffortSliderNode(presentationData: presentationData, efforts: self.efforts, effort: self.effort, effortChanged: self.effortChanged)
    }
}

/// A step of the effort slider: the agent's effort and its title.
struct AgentComposerEffort: Equatable {
    let effort: EngineAgentEffort
    let title: String

    init(_ effort: EngineAgentEffort, strings: PresentationStrings) {
        self.effort = effort
        switch effort {
        case .fast:
            self.title = strings.Agent_Effort_Fast
        case .medium:
            self.title = strings.Agent_Effort_Medium
        case .expert:
            self.title = strings.Agent_Effort_Expert
        case .ultra:
            self.title = strings.Agent_Effort_Ultra
        }
    }

    /// The slider's steps, lowest first.
    static func all(strings: PresentationStrings) -> [AgentComposerEffort] {
        return EngineAgentEffort.allCases.map { AgentComposerEffort($0, strings: strings) }
    }

    /// The top step, which the slider and the composer's chip light up.
    var isMax: Bool {
        return self.effort == .ultra
    }
}

private let fillColorStops: [(UIColor, UIColor)] = [
    (UIColor(rgb: 0x5cadff), UIColor(rgb: 0x007aff)),
    (UIColor(rgb: 0x52a8ff), UIColor(rgb: 0x0775ff)),
    (UIColor(rgb: 0x48a2ff), UIColor(rgb: 0x076cff)),
    (UIColor(rgb: 0x3e9aff), UIColor(rgb: 0x0862f5)),
    (UIColor(rgb: 0x5b3bff), UIColor(rgb: 0xa855ff))
]

private func interpolateColor(_ from: UIColor, _ to: UIColor, _ fraction: CGFloat) -> UIColor {
    var r1: CGFloat = 0.0, g1: CGFloat = 0.0, b1: CGFloat = 0.0, a1: CGFloat = 0.0
    var r2: CGFloat = 0.0, g2: CGFloat = 0.0, b2: CGFloat = 0.0, a2: CGFloat = 0.0
    from.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
    to.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
    let t = max(0.0, min(1.0, fraction))
    return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
}

/// The fill's two colors at a position on the track, in color stops (0 is the lowest step, 4 the top one): blue up to
/// the step below the top, the steps told apart by their sand; only the top step turns violet.
private func fillColors(position: CGFloat) -> (UIColor, UIColor) {
    let clamped = max(0.0, min(CGFloat(fillColorStops.count - 1), position))
    let index = min(fillColorStops.count - 2, Int(floor(clamped)))
    let fraction = clamped - CGFloat(index)
    return (
        interpolateColor(fillColorStops[index].0, fillColorStops[index + 1].0, fraction),
        interpolateColor(fillColorStops[index].1, fillColorStops[index + 1].1, fraction)
    )
}

/// A soft white glow fading out from its center: the body of every particle. Drawn at the screen's scale, and the
/// emitter cells say so through `contentsScale`, or the particles come out pixelated.
private func generateGlowImage(size: CGSize, coreStops: [(CGFloat, CGFloat)]) -> UIImage? {
    return generateImage(size, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        let colors = coreStops.map { UIColor(white: 1.0, alpha: $0.1).cgColor } as CFArray
        var locations = coreStops.map { $0.0 }
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations) else {
            return
        }
        // An ellipse: the radial gradient is drawn in a circle and stretched to the image's aspect.
        let radius = size.height * 0.5
        context.translateBy(x: size.width * 0.5, y: size.height * 0.5)
        context.scaleBy(x: size.width / size.height, y: 1.0)
        context.drawRadialGradient(gradient, startCenter: CGPoint(), startRadius: 0.0, endCenter: CGPoint(), endRadius: radius, options: [])
    })
}

/// A mote of light: a bright core in a wide soft halo.
private let dustImage = generateGlowImage(size: CGSize(width: 16.0, height: 16.0), coreStops: [(0.0, 1.0), (0.18, 0.85), (0.45, 0.22), (1.0, 0.0)])
/// A grain of sand: a crisp dot with only a thin soft edge.
let agentComposerSandImage = generateGlowImage(size: CGSize(width: 6.0, height: 6.0), coreStops: [(0.0, 1.0), (0.45, 0.9), (1.0, 0.0)])
/// A fast mote as the eye sees it: blurred along its way into a soft streak.
private let streakImage = generateGlowImage(size: CGSize(width: 48.0, height: 8.0), coreStops: [(0.0, 1.0), (0.3, 0.55), (0.7, 0.12), (1.0, 0.0)])

func makeAgentComposerParticleCell(name: String, image: UIImage?) -> CAEmitterCell {
    let cell = CAEmitterCell()
    cell.name = name
    cell.contents = image?.cgImage
    cell.contentsScale = image?.scale ?? UIScreenScale
    cell.emissionLongitude = 0.0
    return cell
}

/// Max: the knob pulls the fill in like a black hole. Motes of light circle it on a disk seen almost edge-on and spiral
/// in, faster the closer they get (Kepler: the angular speed grows as r^-1.5), stretched by their speed, and vanish into
/// the knob. Motes on the near half of the disk pass in front of the knob, those on the far half behind it, so the knob
/// sits inside the disk. A thin lensing ring of light hugs the knob. Driven frame by frame: emitter cells cannot fall
/// towards a point.
private final class AccretionDisk {
    private struct Mote {
        var radius: CGFloat
        var angle: CGFloat
        var size: CGFloat
        var brightness: CGFloat
        let back: CALayer
        let front: CALayer
    }

    static let outerRadius: CGFloat = 40.0
    static let innerRadius: CGFloat = 12.0
    /// How flat the disk looks: the sine of the angle it is seen at.
    static let tilt: CGFloat = 0.4

    /// Under the knob, and over it.
    let backView = UIView()
    let frontView = UIView()
    private let ringLayer = CAShapeLayer()
    private var motes: [Mote] = []

    init(count: Int) {
        let side = Self.outerRadius * 2.0
        for view in [self.backView, self.frontView] {
            view.isUserInteractionEnabled = false
            view.bounds = CGRect(x: -Self.outerRadius, y: -Self.outerRadius, width: side, height: side)
            view.alpha = 0.0
        }

        // The lensing ring: light from behind the knob bent around it, a thin glowing ellipse a little larger than the
        // knob, breathing.
        self.ringLayer.contentsScale = UIScreenScale
        self.ringLayer.path = UIBezierPath(ovalIn: CGRect(x: -24.0, y: -16.0, width: 48.0, height: 32.0)).cgPath
        self.ringLayer.fillColor = nil
        self.ringLayer.strokeColor = UIColor(rgb: 0x9f7bff).cgColor
        self.ringLayer.lineWidth = 1.8
        self.ringLayer.shadowColor = UIColor(rgb: 0x8f6bff).cgColor
        self.ringLayer.shadowRadius = 5.0
        self.ringLayer.shadowOpacity = 1.0
        self.ringLayer.shadowOffset = CGSize()
        self.backView.layer.addSublayer(self.ringLayer)
        let breathe = CABasicAnimation(keyPath: "opacity")
        breathe.fromValue = 0.35
        breathe.toValue = 0.85
        breathe.duration = 0.9
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        self.ringLayer.add(breathe, forKey: "breathe")

        // Violet, lavender and deep blue motes: saturated enough to show on a light menu as well as on the fill.
        let images = [0x7b45ff, 0xb9a2ff, 0x4b2ff0].map { color in dustImage.flatMap { generateTintedImage(image: $0, color: UIColor(rgb: UInt32(color))) }?.cgImage }
        let scale = dustImage?.scale ?? UIScreenScale
        for index in 0 ..< count {
            let back = CALayer()
            let front = CALayer()
            for layer in [back, front] {
                layer.contents = images[index % images.count]
                layer.contentsScale = scale
            }
            self.backView.layer.addSublayer(back)
            self.frontView.layer.addSublayer(front)
            var mote = Mote(radius: 0.0, angle: 0.0, size: 0.0, brightness: 0.0, back: back, front: front)
            Self.respawn(&mote)
            // Spread the first ones over the whole disk so it does not start empty.
            mote.radius = Self.innerRadius + (Self.outerRadius - Self.innerRadius) * CGFloat(index) / CGFloat(count)
            self.motes.append(mote)
        }
    }

    private static func respawn(_ mote: inout Mote) {
        mote.radius = Self.outerRadius * CGFloat.random(in: 0.85 ... 1.0)
        mote.angle = CGFloat.random(in: 0.0 ..< .pi * 2.0)
        mote.size = CGFloat.random(in: 2.5 ... 5.5)
        mote.brightness = CGFloat.random(in: 0.55 ... 1.0)
    }

    func update(center: CGPoint, frontCenter: CGPoint, alpha: CGFloat) {
        self.backView.center = center
        self.frontView.center = frontCenter
        self.backView.alpha = alpha
        self.frontView.alpha = alpha
    }

    func step(dt: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for index in self.motes.indices {
            var mote = self.motes[index]
            let r = mote.radius
            let closeness = 1.0 - (r - Self.innerRadius) / (Self.outerRadius - Self.innerRadius)
            // Clockwise on screen: the near half moves right, with the stream coming in along the track.
            let angularSpeed = -2.2 * pow(Self.outerRadius / max(r, 1.0), 1.5)
            let fallSpeed = 7.0 + 46.0 * closeness * closeness
            mote.angle += angularSpeed * dt
            mote.radius -= fallSpeed * dt
            if mote.radius < Self.innerRadius {
                Self.respawn(&mote)
            }
            self.motes[index] = mote

            let x = cos(mote.angle) * mote.radius
            let y = sin(mote.angle) * mote.radius * Self.tilt
            // Along its way on screen: the tangent of the flattened circle.
            let tangentAngle = atan2(cos(mote.angle) * Self.tilt * angularSpeed, -sin(mote.angle) * angularSpeed)
            let speed = abs(angularSpeed) * mote.radius
            let stretch = 1.0 + min(3.5, speed / 60.0)
            let fadeIn = min(1.0, (Self.outerRadius - mote.radius) / 8.0)
            let fadeOut = min(1.0, (mote.radius - Self.innerRadius) / 6.0)
            let opacity = Float(mote.brightness * fadeIn * fadeOut)
            let isNear = sin(mote.angle) > 0.0

            for (layer, isShown) in [(mote.back, !isNear), (mote.front, isNear)] {
                layer.opacity = isShown ? opacity : 0.0
                if isShown {
                    layer.bounds = CGRect(x: 0.0, y: 0.0, width: mote.size, height: mote.size)
                    layer.position = CGPoint(x: x, y: y)
                    layer.setAffineTransform(CGAffineTransform(rotationAngle: tangentAngle).scaledBy(x: stretch, y: 0.8))
                }
            }
        }
        CATransaction.commit()
    }
}

/// The system slider (iOS 26 and later): its knob turns into a liquid glass drop while it is dragged. Its own track is
/// clear; the fill under it is drawn by the node.
private final class EffortSystemSlider: UISlider {
    /// The finger lifted. On iOS 26 the slider keeps tracking for about 0.4 s after that, while the glass drop settles
    /// back into the knob, and sends its touch-up events only then: a knob moved to its step from there first lands
    /// where the finger let go and then slides over.
    var fingerLifted: (() -> Void)?
    var fingerDown: (() -> Void)?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.fingerDown?()
        super.touchesBegan(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.fingerLifted?()
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        self.fingerLifted?()
        super.touchesCancelled(touches, with: event)
    }

    override func trackRect(forBounds bounds: CGRect) -> CGRect {
        let rect = super.trackRect(forBounds: bounds)
        return CGRect(x: bounds.minX, y: rect.minY, width: bounds.width, height: rect.height)
    }
}

private final class AgentComposerEffortSliderNode: ASDisplayNode, ContextMenuCustomNode, ASGestureRecognizerDelegate {
    private static let width: CGFloat = 300.0
    private static let sideInset: CGFloat = 18.0
    private static let separatorY: CGFloat = AgentComposerEffortSliderItem.separatorY
    private static let titleTop: CGFloat = AgentComposerEffortSliderItem.separatorY + 9.0
    private static let titleHeight: CGFloat = 22.0
    private static let trackTop: CGFloat = titleTop + titleHeight + 14.0
    private static let trackHeight: CGFloat = 30.0
    private static let bottomInset: CGFloat = 21.0

    private var presentationData: PresentationData
    private let efforts: [AgentComposerEffort]
    /// The last step's position: the knob runs from 0 (the lowest effort) to this.
    private let lastStep: CGFloat
    private let effortChanged: (AgentComposerEffort) -> Void

    private let separatorView = UIView()
    private let titleLabel = UILabel()
    private let valueContainer = UIView()
    private var valueView: UIView?

    private let trackView = UIView()
    private let glowView = UIView()
    private let fillView = UIView()
    private let fillGradientLayer = CAGradientLayer()
    private let auroraLayer = CAGradientLayer()
    private let streamLayer = CAEmitterLayer()
    private let neonLayer = CAEmitterLayer()
    /// The particle cells are set up for Max, the full track at full speed; lower steps scale them through the emitter
    /// layers' own birth rate, velocity and lifetime. An emitter whose birth rate has been zero does not start emitting
    /// again (after Low the sand never came back), so a still emitter is hidden instead, and restarted with a fresh
    /// begin time when it shows again.
    private static let maxStreamSpeed: CGFloat = 600.0
    private static let maxStreamDistance: CGFloat = 276.0
    private var dotViews: [UIView] = []
    private let accretionDisk = AccretionDisk(count: 56)
    private var accretionAnimator: ConstantDisplayLinkAnimator?
    private var accretionFrameTime: Double?
    /// Everything that takes the push at Max: the glow, the track, the system slider and the motes in front of it.
    private let stageView = UIView()
    private let burstLayer = CAEmitterLayer()
    /// Reaching Max: a burst of light out of the knob and a soft pressure wave, both light rather than lines.
    private let bloomLayer = CAGradientLayer()
    /// Light running around the track's edge, like the dictation field's glow: blue up to Extra High, violet at Max,
    /// none at Low.
    private let trackGlowView = AgentComposerContourGlowView()
    /// At Max, a ripple of the same light runs around the whole menu.
    private var menuGlowView: AgentComposerContourGlowView?
    /// The system's glass drop while the knob is dragged (`_UILiquidLensView`), drawn larger so the glass bends
    /// what is under it more.
    private weak var dropLensView: UIView?
    private let waveLayer = CAGradientLayer()
    private let flashView = UIView()
    private let slider = EffortSystemSlider()

    private let hapticFeedback = HapticFeedback()
    private var animator: ConstantDisplayLinkAnimator?

    private var effort: AgentComposerEffort
    /// The knob's position in steps, 0 (Low) to 4 (Max). While a finger drags the knob it is the slider's value; from
    /// the moment the finger lifts a spring carries it to `targetKnobPosition`, a step, and the slider's knob with it.
    private var knobPosition: CGFloat
    private var targetKnobPosition: CGFloat
    private var velocity: CGFloat = 0.0
    private var isDragging = false
    private var isFingerLifted = false
    private var lastFrameTime: Double?

    var needsSeparator: Bool {
        return false
    }

    var needsPadding: Bool {
        return false
    }

    init(presentationData: PresentationData, efforts: [AgentComposerEffort], effort: AgentComposerEffort, effortChanged: @escaping (AgentComposerEffort) -> Void) {
        self.presentationData = presentationData
        self.efforts = efforts
        self.lastStep = CGFloat(max(1, efforts.count - 1))
        self.effort = effort
        self.effortChanged = effortChanged
        self.knobPosition = CGFloat(self.efforts.firstIndex(of: effort) ?? 0)
        self.targetKnobPosition = self.knobPosition

        super.init()

        self.trackView.layer.cornerRadius = Self.trackHeight * 0.5

        self.glowView.isUserInteractionEnabled = false
        self.glowView.layer.cornerRadius = Self.trackHeight * 0.5
        self.glowView.layer.shadowRadius = 10.0
        self.glowView.layer.shadowOffset = CGSize()
        self.glowView.layer.shadowOpacity = 0.0

        self.fillView.isUserInteractionEnabled = false
        self.fillView.clipsToBounds = true
        self.fillView.layer.cornerRadius = Self.trackHeight * 0.5
        for layer in [self.fillGradientLayer, self.auroraLayer, self.bloomLayer, self.waveLayer] {
            layer.contentsScale = UIScreenScale
        }
        self.fillGradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.fillGradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.fillView.layer.addSublayer(self.fillGradientLayer)

        // Max: plasma flowing through the fill, one blue-violet family rather than a rainbow. The colors go there and
        // back, and the gradient is twice the track wide with its pattern twice, so sliding it by half its width loops
        // seamlessly.
        let auroraColors = ([0x3a24d9, 0x4b2ff0, 0x5b3bff, 0x6a3dff, 0x7b45ff, 0x6a3dff, 0x5b3bff, 0x4b2ff0, 0x3a24d9] as [UInt32]).map { UIColor(rgb: $0).cgColor }
        self.auroraLayer.colors = auroraColors + auroraColors.dropFirst()
        self.auroraLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        self.auroraLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        self.auroraLayer.opacity = 0.0
        self.fillView.layer.addSublayer(self.auroraLayer)

        // Sand blown through the fill, like dust in the wind: three depths of grains, the far ones finer, dimmer and
        // slower, the near ones bigger and faster, each spread over a wide range of speeds, with a rare glint among
        // them. More and faster with every step; at Low the fill is still.
        let sandFar = makeAgentComposerParticleCell(name: "sandFar", image: agentComposerSandImage)
        sandFar.emissionRange = 0.16
        sandFar.scale = 0.16
        sandFar.scaleRange = 0.06
        sandFar.alphaRange = 0.3
        sandFar.yAcceleration = -6.0
        sandFar.color = UIColor(rgb: 0xcfe0ff, alpha: 0.45).cgColor
        let sandNear = makeAgentComposerParticleCell(name: "sandNear", image: agentComposerSandImage)
        sandNear.emissionRange = 0.1
        sandNear.scale = 0.26
        sandNear.scaleRange = 0.08
        sandNear.alphaRange = 0.35
        sandNear.yAcceleration = 5.0
        sandNear.color = UIColor(rgb: 0xf2f6ff, alpha: 0.75).cgColor
        let glint = makeAgentComposerParticleCell(name: "glint", image: dustImage)
        glint.emissionRange = 0.06
        glint.scale = 0.14
        glint.scaleRange = 0.05
        glint.alphaRange = 0.2
        glint.color = UIColor(white: 1.0, alpha: 0.95).cgColor
        // Max only: neon violet sparks among the sand.
        let neon = makeAgentComposerParticleCell(name: "neon", image: dustImage)
        neon.emissionRange = 0.12
        neon.scale = 0.2
        neon.scaleRange = 0.08
        neon.alphaRange = 0.3
        neon.color = UIColor(rgb: 0xd08cff, alpha: 0.9).cgColor
        for (cell, birthRate, speedFactor) in [(sandFar, 260.0, 0.6), (sandNear, 140.0, 1.0), (glint, 12.0, 1.15), (neon, 36.0, 1.05)] as [(CAEmitterCell, Float, CGFloat)] {
            let velocity = Self.maxStreamSpeed * speedFactor
            let lifetime = Float(Self.maxStreamDistance / velocity)
            cell.birthRate = birthRate
            cell.velocity = velocity
            cell.velocityRange = velocity * 0.4
            cell.lifetime = lifetime
            cell.alphaSpeed = -0.5 / lifetime
        }
        for layer in [self.streamLayer, self.neonLayer] {
            layer.emitterShape = .rectangle
            layer.emitterMode = .surface
            layer.renderMode = .additive
            layer.birthRate = 0.001
            layer.isHidden = true
            self.fillView.layer.addSublayer(layer)
        }
        self.streamLayer.emitterCells = [sandFar, sandNear, glint]
        self.neonLayer.emitterCells = [neon]

        for _ in 0 ..< self.efforts.count {
            let dotView = UIView()
            dotView.isUserInteractionEnabled = false
            dotView.backgroundColor = UIColor(white: 0.0, alpha: 0.3)
            dotView.layer.cornerRadius = 3.0
            dotView.layer.compositingFilter = "overlayBlendMode"
            self.dotViews.append(dotView)
        }


        self.burstLayer.emitterShape = .circle
        self.burstLayer.emitterMode = .outline
        self.burstLayer.emitterSize = CGSize(width: 24.0, height: 24.0)
        self.burstLayer.renderMode = .additive
        self.burstLayer.birthRate = 0.0
        // A puff of sand thrown out by the push: fast at first, then settling like grains under gravity.
        self.burstLayer.emitterCells = ([0xffffff, 0xd9ccff, 0x8f6bff, 0x5b3bff] as [UInt32]).map { color in
            let cell = makeAgentComposerParticleCell(name: "burst", image: agentComposerSandImage)
            cell.birthRate = 260.0
            cell.lifetime = 0.9
            cell.lifetimeRange = 0.4
            cell.velocity = 150.0
            cell.velocityRange = 110.0
            cell.emissionRange = .pi * 2.0
            cell.yAcceleration = 90.0
            cell.scale = 0.3
            cell.scaleRange = 0.15
            cell.scaleSpeed = -0.12
            cell.alphaSpeed = -1.1
            cell.color = UIColor(rgb: color).cgColor
            return cell
        }

        // Reaching Max: a burst of light (a white core in a violet halo, fading out with no edge) and a pressure wave
        // seen as a wide feathered band of light rather than a line, both flattened like the disk, and the fill flashes.
        self.bloomLayer.type = .radial
        self.bloomLayer.colors = [UIColor(white: 1.0, alpha: 0.95).cgColor, UIColor(rgb: 0xe0c8ff, alpha: 0.75).cgColor, UIColor(rgb: 0x9b5cff, alpha: 0.35).cgColor, UIColor(rgb: 0x7b45ff, alpha: 0.0).cgColor]
        self.bloomLayer.locations = [0.0, 0.18, 0.5, 1.0]
        self.waveLayer.type = .radial
        self.waveLayer.colors = [UIColor(rgb: 0x9b5cff, alpha: 0.0).cgColor, UIColor(rgb: 0x9b5cff, alpha: 0.0).cgColor, UIColor(rgb: 0xc9a8ff, alpha: 0.55).cgColor, UIColor(rgb: 0x8f6bff, alpha: 0.25).cgColor, UIColor(rgb: 0x7b45ff, alpha: 0.0).cgColor]
        self.waveLayer.locations = [0.0, 0.52, 0.74, 0.86, 1.0]
        for layer in [self.bloomLayer, self.waveLayer] {
            layer.startPoint = CGPoint(x: 0.5, y: 0.5)
            layer.endPoint = CGPoint(x: 1.0, y: 1.0)
            layer.bounds = CGRect(x: 0.0, y: 0.0, width: 40.0, height: 26.0)
            layer.opacity = 0.0
            layer.compositingFilter = "screenBlendMode"
        }
        self.trackGlowView.addGlint(position: 0.08, speed: 0.16, length: 0.14, intensity: 1.0)
        self.trackGlowView.addGlint(position: 0.58, speed: 0.16, length: 0.11, intensity: 0.8)
        self.trackGlowView.restIntensity = 0.0
        self.trackGlowView.poolStrength = 0.55
        // Inside the fill, which clips it: the light runs only along the colored part of the track.
        self.fillView.addSubview(self.trackGlowView)
        
        self.flashView.isUserInteractionEnabled = false
        self.flashView.backgroundColor = UIColor(rgb: 0xd9ccff)
        self.flashView.alpha = 0.0
        self.fillView.addSubview(self.flashView)
        
        self.slider.minimumValue = 0.0
        self.slider.maximumValue = Float(self.lastStep)
        self.slider.value = Float(self.knobPosition)
        self.slider.minimumTrackTintColor = .clear
        self.slider.maximumTrackTintColor = .clear
        self.slider.addTarget(self, action: #selector(self.sliderValueChanged), for: .valueChanged)
        self.slider.addTarget(self, action: #selector(self.sliderReleased), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        self.slider.fingerDown = { [weak self] in
            self?.isFingerLifted = false
        }
        self.slider.fingerLifted = { [weak self] in
            self?.sliderReleased()
        }

        self.updateColors()
        self.updateValueView(previous: nil)
    }

    deinit {
        self.animator?.invalidate()
        self.accretionAnimator?.invalidate()
    }

    override func didLoad() {
        super.didLoad()

        self.view.disablesInteractiveTransitionGestureRecognizer = true
        self.slider.disablesInteractiveTransitionGestureRecognizer = true
        self.view.addSubview(self.separatorView)
        self.view.addSubview(self.titleLabel)
        self.view.addSubview(self.valueContainer)
        self.view.addSubview(self.stageView)
        self.stageView.addSubview(self.glowView)
        self.stageView.addSubview(self.trackView)
        self.trackView.addSubview(self.fillView)
        for dotView in self.dotViews {
            self.trackView.addSubview(dotView)
        }
        self.trackView.addSubview(self.accretionDisk.backView)
        self.trackView.layer.addSublayer(self.burstLayer)
        self.trackView.layer.addSublayer(self.waveLayer)
        self.trackView.layer.addSublayer(self.bloomLayer)
        self.stageView.addSubview(self.slider)
        self.stageView.addSubview(self.accretionDisk.frontView)

        // A tap on the track away from the knob moves the knob to that step.
        self.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
    }

    private func updateColors() {
        let theme = self.presentationData.theme
        self.separatorView.backgroundColor = theme.contextMenu.itemSeparatorColor
        self.trackView.backgroundColor = UIColor(rgb: 0x787880, alpha: theme.overallDarkAppearance ? 0.32 : 0.16)
        self.titleLabel.attributedText = NSAttributedString(string: self.presentationData.strings.Agent_Effort, font: Font.regular(17.0), textColor: theme.contextMenu.primaryColor)
    }

    func updateTheme(presentationData: PresentationData) {
        self.presentationData = presentationData
        self.updateColors()
        self.updateValueView(previous: nil)
    }

    /// The chosen step's title; "Max" is written in the violet of the Max fill.
    private func makeValueView(effort: AgentComposerEffort) -> UIView {
        if effort.isMax {
            let label = UILabel()
            label.attributedText = NSAttributedString(string: effort.title, font: Font.semibold(17.0), textColor: .white)
            let size = label.sizeThatFits(CGSize(width: 200.0, height: Self.titleHeight))
            let view = UIView(frame: CGRect(origin: CGPoint(), size: CGSize(width: ceil(size.width), height: Self.titleHeight)))
            let gradientLayer = CAGradientLayer()
            gradientLayer.contentsScale = UIScreenScale
            gradientLayer.colors = [UIColor(rgb: 0x5b3bff).cgColor, UIColor(rgb: 0xa855ff).cgColor]
            gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
            gradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
            gradientLayer.frame = view.bounds
            view.layer.addSublayer(gradientLayer)
            label.frame = view.bounds
            view.mask = label
            return view
        } else {
            let label = UILabel()
            label.attributedText = NSAttributedString(string: effort.title, font: Font.regular(17.0), textColor: self.presentationData.theme.contextMenu.primaryColor)
            let size = label.sizeThatFits(CGSize(width: 200.0, height: Self.titleHeight))
            label.frame = CGRect(origin: CGPoint(), size: CGSize(width: ceil(size.width), height: Self.titleHeight))
            return label
        }
    }

    /// Shows the current step's title. With a previous step, the titles roll: the old one leaves upwards (downwards
    /// when the effort goes down) through a blur and the new one comes in from the other side.
    private func updateValueView(previous: AgentComposerEffort?) {
        let newView = self.makeValueView(effort: self.effort)
        let width = self.valueContainer.bounds.width
        newView.frame.origin = CGPoint(x: width - newView.frame.width, y: 0.0)
        self.valueContainer.addSubview(newView)

        let oldView = self.valueView
        self.valueView = newView

        guard let oldView else {
            return
        }
        guard let previous else {
            oldView.removeFromSuperview()
            return
        }
        let cases = self.efforts
        let direction: CGFloat = (cases.firstIndex(of: self.effort) ?? 0) > (cases.firstIndex(of: previous) ?? 0) ? -1.0 : 1.0
        let offset: CGFloat = 12.0
        let duration = 0.28

        oldView.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: offset * direction), duration: duration, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, additive: true)
        oldView.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration * 0.8, removeOnCompletion: false, completion: { [weak oldView] _ in
            oldView?.removeFromSuperview()
        })
        newView.layer.animatePosition(from: CGPoint(x: 0.0, y: -offset * direction), to: CGPoint(), duration: duration, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
        newView.layer.animateAlpha(from: 0.0, to: 1.0, duration: duration * 0.8)
        if let blur = CALayer.blur() {
            blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
            oldView.layer.filters = [blur]
            oldView.layer.animate(from: 0.0 as NSNumber, to: 5.0 as NSNumber, keyPath: "filters.gaussianBlur.inputRadius", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: duration, removeOnCompletion: false)
        }
        if let blur = CALayer.blur() {
            blur.setValue(0.0 as NSNumber, forKey: "inputRadius")
            newView.layer.filters = [blur]
            newView.layer.animate(from: 5.0 as NSNumber, to: 0.0 as NSNumber, keyPath: "filters.gaussianBlur.inputRadius", timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, duration: duration, completion: { [weak newView] _ in
                newView?.layer.filters = nil
            })
        }
    }

    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        let size = CGSize(width: Self.width, height: Self.trackTop + Self.trackHeight + Self.bottomInset)
        return (size, { [weak self] size, _ in
            guard let self else {
                return
            }
            let contentWidth = size.width - Self.sideInset * 2.0
            self.separatorView.frame = CGRect(x: Self.sideInset, y: Self.separatorY, width: contentWidth, height: UIScreenPixel)

            let titleSize = self.titleLabel.sizeThatFits(CGSize(width: contentWidth, height: Self.titleHeight))
            self.titleLabel.frame = CGRect(x: Self.sideInset, y: Self.titleTop, width: titleSize.width, height: Self.titleHeight)
            let valueContainerWidth: CGFloat = 140.0
            self.valueContainer.frame = CGRect(x: size.width - Self.sideInset - valueContainerWidth, y: Self.titleTop, width: valueContainerWidth, height: Self.titleHeight)
            if let valueView = self.valueView {
                valueView.frame.origin = CGPoint(x: valueContainerWidth - valueView.frame.width, y: 0.0)
            }

            self.stageView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            self.stageView.frame = CGRect(origin: CGPoint(), size: size)
            let trackFrame = CGRect(x: Self.sideInset, y: Self.trackTop, width: contentWidth, height: Self.trackHeight)
            self.trackView.frame = trackFrame

            // The slider spans the track, 3 pt in from its ends, so its knob at the end steps keeps the Figma margin.
            self.slider.frame = CGRect(x: trackFrame.minX + 3.0, y: trackFrame.midY - 22.0, width: trackFrame.width - 6.0, height: 44.0)
            self.slider.layoutIfNeeded()
            for (index, dotView) in self.dotViews.enumerated() {
                dotView.frame = CGRect(x: self.knobX(position: CGFloat(index)) - 3.0, y: Self.trackHeight * 0.5 - 3.0, width: 6.0, height: 6.0)
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.auroraLayer.frame = CGRect(x: 0.0, y: 0.0, width: contentWidth * 2.0, height: Self.trackHeight)
            CATransaction.commit()
            if self.auroraLayer.animation(forKey: "flow") == nil {
                let animation = CABasicAnimation(keyPath: "position.x")
                animation.fromValue = contentWidth
                animation.toValue = 0.0
                animation.duration = 2.4
                animation.repeatCount = .infinity
                self.auroraLayer.add(animation, forKey: "flow")
                

            }
            self.applyPosition()
        })
    }

    /// The knob's center on the track for a position, where the system slider puts its knob.
    private func knobX(position: CGFloat) -> CGFloat {
        let bounds = self.slider.bounds
        guard bounds.width > 0.0 else {
            return 0.0
        }
        let thumbRect = self.slider.thumbRect(forBounds: bounds, trackRect: self.slider.trackRect(forBounds: bounds), value: Float(position))
        return self.slider.convert(CGPoint(x: thumbRect.midX, y: 0.0), to: self.trackView).x
    }

    private func knobPosition(location: CGPoint) -> CGFloat {
        let start = self.knobX(position: 0.0)
        let end = self.knobX(position: self.lastStep)
        guard end > start else {
            return 0.0
        }
        return max(0.0, min(self.lastStep, (location.x - start) / (end - start) * self.lastStep))
    }

    /// Lays everything out for the current `knobPosition`: the fill, its colors, the particle stream and the Max magic.
    private func applyPosition() {
        let trackWidth = self.trackView.bounds.width
        guard trackWidth > 0.0 else {
            return
        }
        if !self.isDragging {
            self.slider.value = Float(self.knobPosition)
        }
        let knobX = self.knobX(position: self.knobPosition)
        let knobY = Self.trackHeight * 0.5
        let thumbWidth = self.slider.thumbRect(forBounds: self.slider.bounds, trackRect: self.slider.trackRect(forBounds: self.slider.bounds), value: 0.0).width
        // How much of the Max magic shows: none below Extra High, all of it at Max.
        let maxness = max(0.0, min(1.0, self.knobPosition - (self.lastStep - 1.0)))
        let level = self.knobPosition / self.lastStep

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // The fill ends 3 pt past the knob, so at the first step it is a ring around the knob.
        let fillFrame = CGRect(x: 0.0, y: 0.0, width: min(trackWidth, knobX + thumbWidth * 0.5 + 3.0), height: Self.trackHeight)
        self.fillView.frame = fillFrame
        self.fillGradientLayer.frame = CGRect(origin: CGPoint(), size: fillFrame.size)
        // The color stops span the track whatever its number of steps.
        let (startColor, endColor) = fillColors(position: self.knobPosition / self.lastStep * CGFloat(fillColorStops.count - 1))
        self.fillGradientLayer.colors = [startColor.cgColor, endColor.cgColor]
        self.auroraLayer.opacity = Float(maxness)

        self.glowView.frame = fillFrame.offsetBy(dx: self.trackView.frame.minX, dy: self.trackView.frame.minY)
        self.glowView.backgroundColor = endColor
        self.glowView.layer.shadowColor = endColor.cgColor
        self.glowView.layer.shadowPath = UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: fillFrame.size), cornerRadius: Self.trackHeight * 0.5).cgPath
        self.glowView.layer.shadowOpacity = Float(0.7 * maxness)

        // The particles come in from behind the track's start, so none pops up out of nothing, and fade out as they
        // reach the knob. Their speed and number grow with the effort; at Low there are none.
        let speed = 80.0 + 520.0 * level * level
        let entry: CGFloat = 12.0
        let distance = max(1.0, knobX + entry)
        let speedFactor = speed / Self.maxStreamSpeed
        for (layer, birthRate) in [(self.streamLayer, level * level), (self.neonLayer, maxness)] {
            layer.frame = CGRect(origin: CGPoint(), size: fillFrame.size)
            layer.emitterPosition = CGPoint(x: -entry, y: Self.trackHeight * 0.5)
            layer.emitterSize = CGSize(width: 1.0, height: Self.trackHeight - 6.0)
            let isStill = birthRate < 0.001
            if layer.isHidden && !isStill {
                layer.beginTime = CACurrentMediaTime()
            }
            layer.isHidden = isStill
            layer.birthRate = Float(max(birthRate, 0.001))
            layer.velocity = Float(speedFactor)
            layer.lifetime = Float(distance / Self.maxStreamDistance / speedFactor)
        }

        self.accretionDisk.update(center: CGPoint(x: knobX, y: knobY), frontCenter: CGPoint(x: self.trackView.frame.minX + knobX, y: self.trackView.frame.minY + knobY), alpha: maxness)

        self.burstLayer.emitterPosition = CGPoint(x: knobX, y: knobY)
        // Along the fill's own outline, so it never runs over the gray part of the track.
        self.trackGlowView.frame = CGRect(origin: CGPoint(), size: fillFrame.size)
        self.trackGlowView.update(size: fillFrame.size, cornerRadius: Self.trackHeight * 0.5, inset: 0.8)
        // Blue light up to Extra High, violet at Max; quicker with the effort.
        self.trackGlowView.restIntensity = level > 0.0 ? 0.45 + 0.25 * level + 0.3 * maxness : 0.0
        self.trackGlowView.restSpeedFactor = 0.6 + 1.6 * level
        self.trackGlowView.color = maxness > 0.5 ? UIColor(rgb: 0xa66bff) : UIColor(rgb: 0x7fd4ff)
        self.bloomLayer.position = CGPoint(x: knobX, y: knobY)
        self.waveLayer.position = CGPoint(x: knobX, y: knobY)
        self.flashView.frame = CGRect(origin: CGPoint(), size: fillFrame.size)

        CATransaction.commit()

        self.updateAccretionAnimator(isActive: maxness > 0.0)
    }
    
    private func updateAccretionAnimator(isActive: Bool) {
        if isActive && self.accretionAnimator == nil {
            self.accretionAnimator = ConstantDisplayLinkAnimator(update: { [weak self] in
                guard let self else {
                    return
                }
                let now = CACurrentMediaTime()
                let dt = min(1.0 / 30.0, max(1.0 / 240.0, now - (self.accretionFrameTime ?? (now - 1.0 / 60.0))))
                self.accretionFrameTime = now
                self.accretionDisk.step(dt: CGFloat(dt))
            })
        }
        if let accretionAnimator = self.accretionAnimator, accretionAnimator.isPaused == isActive {
            self.accretionFrameTime = nil
            accretionAnimator.isPaused = !isActive
        }
    }

    /// The wave reaches the menu's edge and runs around it both ways as light, meeting on the far side.
    private func rippleAroundMenu(from stagePoint: CGPoint) {
        var container: UIView? = self.view.superview
        while let view = container {
            if view.clipsToBounds && view.layer.cornerRadius >= 12.0 && view.bounds.width >= Self.width - 1.0 {
                break
            }
            container = view.superview
        }
        guard let container else {
            return
        }
        let glowView: AgentComposerContourGlowView
        if let current = self.menuGlowView, current.superview === container {
            glowView = current
        } else {
            self.menuGlowView?.removeFromSuperview()
            glowView = AgentComposerContourGlowView()
            glowView.color = UIColor(rgb: 0xa66bff)
            self.menuGlowView = glowView
            container.addSubview(glowView)
        }
        glowView.frame = container.bounds
        glowView.update(size: container.bounds.size, cornerRadius: container.layer.cornerRadius, inset: 1.0)
        let point = self.stageView.convert(stagePoint, to: glowView)
        let position = glowView.nearestPosition(to: point)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09, execute: { [weak glowView] in
            // Thrown by the push: fast at first and slowing down as it fades.
            glowView?.ripple(from: position, speed: 1.05, length: 0.07, intensity: 1.0, decay: 0.95, friction: 1.6)
        })
    }
    
    private func startAnimating() {
        if self.animator == nil {
            self.animator = ConstantDisplayLinkAnimator(update: { [weak self] in
                self?.step()
            })
        }
        self.lastFrameTime = nil
        self.animator?.isPaused = false
    }

    /// One frame of the spring that settles the knob on a step after the finger lets go, with a little overshoot.
    private func step() {
        let now = CACurrentMediaTime()
        let dt = min(1.0 / 30.0, max(1.0 / 240.0, now - (self.lastFrameTime ?? (now - 1.0 / 60.0))))
        self.lastFrameTime = now

        let force = (self.targetKnobPosition - self.knobPosition) * 260.0 - self.velocity * 22.0
        self.velocity += force * CGFloat(dt)
        self.knobPosition += self.velocity * CGFloat(dt)

        if abs(self.velocity) < 0.01 && abs(self.targetKnobPosition - self.knobPosition) < 0.002 {
            self.knobPosition = self.targetKnobPosition
            self.velocity = 0.0
            self.animator?.isPaused = true
        }
        self.applyPosition()
    }

    /// Takes the step nearest to `position` as the effort: a tick of haptics, and at Max a stronger one and a burst.
    private func updateEffort(position: CGFloat) {
        let cases = self.efforts
        let effort = cases[max(0, min(cases.count - 1, Int(position.rounded())))]
        guard effort != self.effort else {
            return
        }
        let previous = self.effort
        self.effort = effort
        if effort.isMax {
            self.hapticFeedback.impact(.heavy)
            self.burst()
        } else {
            self.hapticFeedback.tap()
        }
        self.updateValueView(previous: previous)
        self.effortChanged(effort)
    }

    private func settle(on position: CGFloat) {
        self.targetKnobPosition = position.rounded()
        self.updateEffort(position: self.targetKnobPosition)
        self.startAnimating()
    }

    /// The push at Max. Nothing in it is linear: the slider takes a kick from the knob and settles with a damped wobble
    /// (squashed along the track, stretched across it, as a soft material would), a pressure wave and its echo race out
    /// and slow down, the fill flashes and fades, sand puffs out of the knob, and the haptics land with an echo.
    private func burst() {
        let knobPoint = CGPoint(x: self.trackView.frame.minX + self.knobX(position: self.lastStep), y: self.trackView.frame.midY)
        let stageSize = self.stageView.bounds.size
        if stageSize.width > 0.0 && stageSize.height > 0.0 {
            self.stageView.layer.anchorPoint = CGPoint(x: knobPoint.x / stageSize.width, y: knobPoint.y / stageSize.height)
            self.stageView.layer.position = knobPoint
        }
        for (keyPath, from) in [("transform.scale.x", 0.94), ("transform.scale.y", 1.14)] as [(String, CGFloat)] {
            let kick = CASpringAnimation(keyPath: keyPath)
            kick.fromValue = from
            kick.toValue = 1.0
            kick.mass = 1.0
            kick.stiffness = 340.0
            kick.damping = 8.5
            kick.duration = kick.settlingDuration
            self.stageView.layer.add(kick, forKey: keyPath)
        }
        let recoil = CASpringAnimation(keyPath: "transform.translation.x")
        recoil.fromValue = -6.0
        recoil.toValue = 0.0
        recoil.mass = 1.0
        recoil.stiffness = 280.0
        recoil.damping = 9.0
        recoil.duration = recoil.settlingDuration
        self.stageView.layer.add(recoil, forKey: "recoil")
        
        let outExpo = CAMediaTimingFunction(controlPoints: 0.16, 1.0, 0.3, 1.0)
        self.rippleAroundMenu(from: knobPoint)
        
        // The light bursts fast and fades slower; the wave races out, slows down and thins away.
        self.bloomLayer.animateScale(from: 0.4, to: 3.2, duration: 0.7, mediaTimingFunction: outExpo)
        self.bloomLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.85, timingFunction: CAMediaTimingFunctionName.easeIn.rawValue)
        self.waveLayer.animateScale(from: 0.8, to: 7.5, duration: 1.1, mediaTimingFunction: outExpo)
        self.waveLayer.animateAlpha(from: 1.0, to: 0.0, duration: 1.1, timingFunction: CAMediaTimingFunctionName.easeIn.rawValue)
        self.flashView.layer.animateAlpha(from: 0.5, to: 0.0, duration: 0.8, mediaTimingFunction: outExpo)
        
        self.burstLayer.beginTime = CACurrentMediaTime()
        self.burstLayer.birthRate = 1.0
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: { [weak self] in
            self?.burstLayer.birthRate = 0.0
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.11, execute: { [weak self] in
            self?.hapticFeedback.impact(.light)
        })
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22, execute: { [weak self] in
            self?.hapticFeedback.impact(.soft)
        })
    }

    @objc private func sliderValueChanged() {
        // After the finger lifts the slider still tracks for a while and settles the drop back where the finger was;
        // the spring that carries the knob to its step wins.
        if self.isFingerLifted {
            self.slider.value = Float(self.knobPosition)
            return
        }
        guard self.slider.isTracking else {
            return
        }
        self.isDragging = true
        self.updateDropMagnification(isDragging: true)
        self.animator?.isPaused = true
        self.velocity = 0.0
        self.knobPosition = CGFloat(self.slider.value)
        self.targetKnobPosition = self.knobPosition
        self.updateEffort(position: self.knobPosition)
        self.applyPosition()
    }

    private func updateDropMagnification(isDragging: Bool) {
        if isDragging && self.dropLensView == nil {
            func find(_ view: UIView) -> UIView? {
                if String(describing: type(of: view)).contains("LiquidLens") {
                    return view
                }
                for subview in view.subviews {
                    if let result = find(subview) {
                        return result
                    }
                }
                return nil
            }
            self.dropLensView = find(self.slider)
        }
        guard let layer = self.dropLensView?.layer else {
            return
        }
        let scale: CGFloat = isDragging ? 1.28 : 1.0
        let target = CATransform3DMakeScale(scale, scale, 1.0)
        if CATransform3DEqualToTransform(layer.sublayerTransform, target) {
            return
        }
        let animation = CASpringAnimation(keyPath: "sublayerTransform")
        animation.fromValue = NSValue(caTransform3D: layer.presentation()?.sublayerTransform ?? layer.sublayerTransform)
        animation.toValue = NSValue(caTransform3D: target)
        animation.mass = 1.0
        animation.stiffness = 420.0
        animation.damping = 22.0
        animation.duration = animation.settlingDuration
        layer.sublayerTransform = target
        layer.add(animation, forKey: "agentDropScale")
        if !isDragging {
            self.dropLensView = nil
        }
    }
    
    @objc private func sliderReleased() {
        // Comes twice: when the finger lifts and again with the late touch-up.
        guard self.isDragging else {
            self.isFingerLifted = false
            return
        }
        self.isDragging = false
        self.isFingerLifted = self.slider.isTracking
        self.updateDropMagnification(isDragging: false)
        self.knobPosition = CGFloat(self.slider.value)
        self.settle(on: self.knobPosition)
    }

    @objc private func tapGesture(_ gestureRecognizer: UITapGestureRecognizer) {
        self.settle(on: self.knobPosition(location: gestureRecognizer.location(in: self.trackView)))
    }

    func canBeHighlighted() -> Bool {
        return false
    }

    func updateIsHighlighted(isHighlighted: Bool) {
    }

    func performAction() {
    }
}
