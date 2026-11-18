import Foundation
import UIKit
import Metal
import Display
import AccountContext
import TelegramCore
import EmojiTextAttachmentView
import TextFormat
import ProfileModel
import ProfileMotion

/// One gift on the orbits (slice 8a, F §2.8, §6.2): the Metal body (haze, shade, glow, halo, the stars behind the gift),
/// today's sticker of the gift's model, the Metal front (the stars before it, the glass). The page centres the view on the
/// drop and sizes it with its layer's scale: the drop draws at one size, its `surface` (`profileGiftDropSurface`), and lays
/// its layers out around its own middle.
final class ProfileGiftDropView: UIView {
    /// The drop's state this frame, in the surface's points.
    struct Parameters: Equatable {
        /// The shader's radius: the surface's, or a baked motion's beat ripple about it.
        var radius: CGFloat
        var grow: CGFloat
        var time: Double
        var flow: Double
        var wobble: CGFloat
        var dim: CGFloat
        var fill: CGFloat
        var glow: CGFloat
        /// The liquid's pull, held on its rubber band (`profileGiftDropSurfacePull`).
        var pull: CGSize
        var squash: CGSize
        var alpha: CGFloat
        var isPlaying: Bool
        var stars: [Float]
    }

    let gift: ProfileGiftOrbitsView.Gift
    /// The size the drop draws at for its life (MetalEngine/CLAUDE.md: a subject layer's new size reallocates its surface).
    /// Changes only when the drop's gift comes back on another ring.
    var surface: ProfileGiftDropSurface {
        didSet {
            if self.surface != oldValue {
                self.applySurface()
            }
        }
    }
    /// The backdrop refracted through the drop, under its body (slice 8d); nil without the filters or under Reduce
    /// Transparency.
    private var lens: ProfileGiftLensLayers?
    /// The lens's inputs as the drop was last laid out, for a lens made after it.
    private struct LensInputs {
        var center: CGPoint
        var radius: CGFloat
        var bodyFrame: CGRect
        var params: ProfileGiftDropShaderParams
        var alpha: CGFloat
    }
    private var lensInputs: LensInputs?
    private var reduceTransparencyObserver: NSObjectProtocol?
    private let bodyLayer = ProfileGiftDropMetalLayer(kind: .body)
    private let stickerLayer: InlineStickerItemLayer
    private let frontLayer = ProfileGiftDropMetalLayer(kind: .front)
    private var parameters: Parameters?
    private var isPlaying = false
    /// When the finger let go: the sticker finishes its loop, then stops being animated (8a review I5).
    private var releasedAt: Double?
    /// The drop's radius on screen as last laid out (VoiceOver's frame): the shader's, at the layer's scale.
    var dropRadius: CGFloat {
        return (self.parameters?.radius ?? 0.0) * self.layer.transform.m11
    }
    private var hasIcon = false

    init(context: AccountContext, gift: ProfileGiftOrbitsView.Gift, surface: ProfileGiftDropSurface) {
        self.gift = gift
        self.surface = surface
        let emoji = ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: gift.model.fileId.id, file: gift.model)
        // Today's cover's sticker (`GiftIconLayer`): the model's still, played once a loop while held.
        self.stickerLayer = InlineStickerItemLayer(
            context: .account(context),
            userLocation: .other,
            attemptSynchronousLoad: false,
            emoji: emoji,
            file: gift.model,
            cache: context.animationCache,
            renderer: context.animationRenderer,
            unique: true,
            placeholderColor: UIColor.white.withAlphaComponent(0.2),
            pointSize: CGSize(width: 128.0, height: 128.0),
            loopCount: 1
        )
        super.init(frame: CGRect())
        self.isUserInteractionEnabled = false
        // The drop fades as a whole (`alpha`): a backdrop and its displacement map under a fading layer need the fade
        // applied to the group, or the inherited opacity scales the map (the blob's lesson; 8d review I4).
        self.layer.allowsGroupOpacity = true
        // A new drop starts hidden, so its lens is made when the orbit first shows it, not here and dropped again at the
        // first layout (a drop springs in from radius 0, and the profile prepares drops before its open lands).
        self.isHidden = true
        self.reduceTransparencyObserver = NotificationCenter.default.addObserver(forName: UIAccessibility.reduceTransparencyStatusDidChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateLensPresence()
        })
        self.bodyLayer.contentsScale = UIScreenScale
        self.frontLayer.contentsScale = UIScreenScale
        self.layer.addSublayer(self.bodyLayer)
        self.layer.addSublayer(self.stickerLayer)
        self.layer.addSublayer(self.frontLayer)
        self.applySurface()
        if let pattern = gift.pattern {
            ProfileGiftSymbolAtlas.texture(context: context, file: pattern, completion: { [weak self] texture in
                guard let self, let texture else {
                    return
                }
                self.hasIcon = true
                self.bodyLayer.icon = texture
                self.frontLayer.icon = texture
                if let parameters = self.parameters {
                    self.parameters = nil
                    self.update(parameters)
                }
            })
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let reduceTransparencyObserver = self.reduceTransparencyObserver {
            NotificationCenter.default.removeObserver(reduceTransparencyObserver)
        }
    }

    private func applySurface() {
        let bounds = CGRect(x: 0.0, y: 0.0, width: self.surface.side, height: self.surface.side)
        self.bounds = bounds
        self.bodyLayer.frame = bounds
        self.frontLayer.frame = bounds
        if let parameters = self.parameters {
            self.parameters = nil
            self.update(parameters)
        }
    }

    /// A hidden drop (melted, drawn in) keeps no lens: its backdrop and the map's and the mask's surfaces go with it, and
    /// come back with the drop (8d review).
    override var isHidden: Bool {
        didSet {
            if self.isHidden != oldValue {
                self.updateLensPresence()
            }
        }
    }

    /// No lens while the profile's open runs (its backdrop would be redrawn on every frame of the open, on the render
    /// server the open runs on): it fades in when the live orbit takes over (`fadeInLens`).
    var suppressesLens = false {
        didSet {
            if self.suppressesLens != oldValue {
                self.updateLensPresence()
            }
        }
    }

    /// The drop's motion plays on the render server (the gifts' baked motion, 2026-11-18): its position, scale and opacity
    /// are keyframes, so `update` does not write its `alpha`.
    var isBaked = false

    /// The lens comes in over `duration` (the hand-off from the baked spring).
    func fadeInLens(duration: Double) {
        guard let lens = self.lens else {
            return
        }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0.0 as NSNumber
        animation.duration = duration
        lens.containerLayer.add(animation, forKey: "profileGiftLensFade")
    }

    /// The lens while the drop shows, the open is not running and Reduce Transparency is off, followed as any of them
    /// changes (8d review: the setting was read once, when the drop was made). A lens made later starts from the drop's
    /// last layout.
    private func updateLensPresence() {
        let wantsLens = !self.isHidden && !self.suppressesLens && !UIAccessibility.isReduceTransparencyEnabled
        if wantsLens, self.lens == nil, let lens = ProfileGiftLensLayers() {
            self.lens = lens
            // Under the body, the sticker and the front, as it was made first.
            self.layer.insertSublayer(lens.containerLayer, at: 0)
            self.applyLensInputs()
        } else if !wantsLens, let lens = self.lens {
            lens.containerLayer.removeFromSuperlayer()
            self.lens = nil
        }
    }

    private func applyLensInputs() {
        guard let lens = self.lens, let inputs = self.lensInputs else {
            return
        }
        lens.containerLayer.isHidden = inputs.radius < 0.5 || inputs.alpha <= 0.01
        if !lens.containerLayer.isHidden {
            lens.update(center: inputs.center, radius: inputs.radius, bodyFrame: inputs.bodyFrame, params: inputs.params)
        }
    }

    func update(_ parameters: Parameters) {
        if self.parameters == parameters {
            return
        }
        self.parameters = parameters
        let radius = max(parameters.radius, 0.0)
        let bounds = self.bounds
        if !self.isBaked {
            self.alpha = parameters.alpha
        }

        // The middle of the surface: the layer is scaled, so it is resampled anyway (no pixel fraction).
        let center = CGPoint(x: bounds.width * 0.5, y: bounds.height * 0.5)
        var color = SIMD4<Float>(1.0, 1.0, 1.0, 1.0)
        var r: CGFloat = 0.0
        var g: CGFloat = 0.0
        var b: CGFloat = 0.0
        if self.gift.color.getRed(&r, green: &g, blue: &b, alpha: nil) {
            color = SIMD4<Float>(Float(r), Float(g), Float(b), Float(parameters.fill))
        }
        let params = ProfileGiftDropShaderParams(
            geometry: SIMD4<Float>(Float(center.x), Float(center.y), Float(max(radius, 0.5)), Float(UIScreenScale)),
            motion: SIMD4<Float>(Float(parameters.time.truncatingRemainder(dividingBy: 3600.0)), Float(parameters.flow.truncatingRemainder(dividingBy: 3600.0)), Float(parameters.wobble), Float(parameters.dim)),
            pullSquash: SIMD4<Float>(Float(parameters.pull.width), Float(parameters.pull.height), Float(parameters.squash.width), Float(parameters.squash.height)),
            tint: color,
            extra: SIMD4<Float>(Float(parameters.glow), self.hasIcon ? 1.0 : 0.0, 0.0, 0.0)
        )
        self.bodyLayer.stars = parameters.stars
        self.frontLayer.stars = parameters.stars
        self.bodyLayer.params = params
        self.frontLayer.params = params

        // The lens, hidden while the drop is all but gone.
        self.lensInputs = LensInputs(center: center, radius: radius, bodyFrame: bounds, params: params, alpha: parameters.alpha)
        self.applyLensInputs()

        // The gift floats in the liquid as its middle does (0.45 of the pull): about its width, a fifth larger held, swaying
        // ±5° (`Gift.swift:233-236`).
        let t = parameters.time
        let shown = radius * 0.95 * (1.0 + 0.2 * parameters.grow)
        let angle = 5.0 * .pi / 180.0 * sin(t * 0.5)
        let shift = CGPoint(x: radius * 0.07 * CGFloat(sin(t * 0.43)), y: radius * CGFloat(0.06 * sin(t * 0.61 + 1.0) + 0.03 * sin(t * 1.1)))
        self.stickerLayer.bounds = CGRect(x: 0.0, y: 0.0, width: shown, height: shown)
        self.stickerLayer.position = CGPoint(x: center.x + parameters.pull.width * 0.45 + shift.x, y: center.y + parameters.pull.height * 0.45 + shift.y)
        self.stickerLayer.transform = CATransform3DMakeRotation(CGFloat(angle), 0.0, 0.0, 1.0)

        // Held, it plays; let go, it finishes its loop and stops on the first frame (F §4.3). A gift's loop is about 3 s:
        // 4 s after the release it is no longer animated, so a move to the other container does not replay it.
        if parameters.isPlaying {
            if !self.isPlaying {
                self.stickerLayer.isVisibleForAnimations = true
            }
            self.stickerLayer.playOnce()
            self.releasedAt = nil
        } else if self.isPlaying {
            self.releasedAt = parameters.time
        } else if let releasedAt = self.releasedAt, parameters.time - releasedAt > 4.0 {
            self.releasedAt = nil
            self.stickerLayer.isVisibleForAnimations = false
        }
        self.isPlaying = parameters.isPlaying
    }

    /// The drop is about to move to the other container: a sticker not held stops being animated first, or entering the
    /// tree again would play it (8a review I5).
    func prepareForMove() {
        if !self.isPlaying {
            self.releasedAt = nil
            self.stickerLayer.isVisibleForAnimations = false
        }
    }
}
