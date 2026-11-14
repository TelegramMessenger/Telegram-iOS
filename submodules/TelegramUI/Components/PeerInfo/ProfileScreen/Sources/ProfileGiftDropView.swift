import Foundation
import UIKit
import Metal
import Display
import AccountContext
import TelegramCore
import EmojiTextAttachmentView
import TextFormat
import ProfileModel

/// One gift on the orbits (slice 8a, F §2.8, §6.2): the Metal body (haze, shade, glow, halo, the stars behind the gift),
/// today's sticker of the gift's model, the Metal front (the stars before it, the glass). The page centres the view on the
/// drop; the drop lays its layers out around its own middle.
final class ProfileGiftDropView: UIView {
    /// The drop's state this frame.
    struct Parameters: Equatable {
        var radius: CGFloat
        /// The layers' side: in 16 pt steps, so the surfaces are not remade every frame.
        var side: CGFloat
        /// The centre's fraction of a pixel.
        var frac: CGPoint
        var grow: CGFloat
        var time: Double
        var flow: Double
        var wobble: CGFloat
        var dim: CGFloat
        var fill: CGFloat
        var glow: CGFloat
        var pull: CGSize
        var squash: CGSize
        var alpha: CGFloat
        var isPlaying: Bool
        var stars: [Float]
    }

    let gift: ProfileGiftOrbitsView.Gift
    /// The backdrop refracted through the drop, under its body (slice 8d); nil without the filters or under Reduce
    /// Transparency.
    private let lens: ProfileGiftLensLayers?
    private let bodyLayer = ProfileGiftDropMetalLayer(kind: .body)
    private let stickerLayer: InlineStickerItemLayer
    private let frontLayer = ProfileGiftDropMetalLayer(kind: .front)
    private var parameters: Parameters?
    private var isPlaying = false
    /// When the finger let go: the sticker finishes its loop, then stops being animated (8a review I5).
    private var releasedAt: Double?
    /// The drop's radius as last laid out (VoiceOver's frame).
    var dropRadius: CGFloat {
        return self.parameters?.radius ?? 0.0
    }
    private var hasIcon = false

    init(context: AccountContext, gift: ProfileGiftOrbitsView.Gift) {
        self.gift = gift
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
        self.lens = UIAccessibility.isReduceTransparencyEnabled ? nil : ProfileGiftLensLayers()
        super.init(frame: CGRect())
        self.isUserInteractionEnabled = false
        // The drop fades as a whole (`alpha`): a backdrop and its displacement map under a fading layer need the fade
        // applied to the group, or the inherited opacity scales the map (the blob's lesson; 8d review I4).
        self.layer.allowsGroupOpacity = true
        if let lens = self.lens {
            self.layer.addSublayer(lens.containerLayer)
        }
        self.bodyLayer.contentsScale = UIScreenScale
        self.frontLayer.contentsScale = UIScreenScale
        self.layer.addSublayer(self.bodyLayer)
        self.layer.addSublayer(self.stickerLayer)
        self.layer.addSublayer(self.frontLayer)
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

    func update(_ parameters: Parameters) {
        if self.parameters == parameters {
            return
        }
        self.parameters = parameters
        let radius = max(parameters.radius, 0.0)
        let side = parameters.side
        let bounds = CGRect(x: 0.0, y: 0.0, width: side, height: side)
        if self.bounds != bounds {
            self.bounds = bounds
            self.bodyLayer.frame = bounds
            self.frontLayer.frame = bounds
        }
        self.alpha = parameters.alpha

        let center = CGPoint(x: side * 0.5 + parameters.frac.x, y: side * 0.5 + parameters.frac.y)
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
        if let lens = self.lens {
            lens.containerLayer.isHidden = radius < 0.5 || parameters.alpha <= 0.01
            if !lens.containerLayer.isHidden {
                lens.update(center: center, radius: radius, bodyFrame: bounds, params: params)
            }
        }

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
