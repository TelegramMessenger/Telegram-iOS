import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import EmojiTextAttachmentView
import LokiRng
import ProfileModel

/// The pattern behind the avatar, as today's cover draws it (`PeerInfoCoverComponent`; the user, 2026-11-16: "ближе к
/// старым профилям по цветам и расстановке"): 5 rings of 6 icons, every other ring turned by half a step, the first 22 pt
/// off the avatar's edge, 28 pt apart, 26 pt icons sized 0.7…1 by today's seeded sequence, at 0.8, under a 380 pt wide
/// radial fade as tall as today's cover (254, or 327 for a collectible with buttons). A collectible status's pattern is
/// drawn in its pattern colour; a profile colour's background emoji is overlaid in black over today's white glow behind
/// the avatar. The motion is the prototype's `PatternRings`.
///
/// Screen-fixed like the gifts' containers, below them, so the drops refract it. The rings follow the avatar: as it is
/// drawn into the island they contract to its moving centre, the inner ring first, turning as they go and shrinking;
/// a pull spreads them, the photo sends them out as it opens; edit mode, search and selection fade them.
final class ProfileHeaderPatternView: UIView {
    struct Pattern: Equatable {
        /// The icon; nil: today's glow alone (a profile colour without a background emoji).
        var fileId: Int64?
        /// A collectible's pattern colour, drawn as it is; nil: a profile colour's emoji, overlaid in black.
        var color: UIColor?
        /// Today's white glow behind the avatar: a profile colour's look (a collectible's has none).
        var hasGlow: Bool
    }

    /// The pattern today's cover would show for the peer (`PeerInfoCoverComponent.Subject`): a collectible status's pattern
    /// in its pattern colour, else the profile colour's background emoji; nil without either. `hidesEmojiStatus`: a
    /// suspicious peer's status is not shown, nor its collectible's look.
    static func pattern(peer: EnginePeer, hidesEmojiStatus: Bool) -> Pattern? {
        if !hidesEmojiStatus, let status = peer.emojiStatus, case let .starGift(_, _, _, _, patternFileId, _, _, patternColor, _) = status.content {
            // The collectible's look wins over the profile colour (the adapters' rule), with its own pattern or none.
            return patternFileId != 0 ? Pattern(fileId: patternFileId, color: UIColor(rgb: UInt32(bitPattern: patternColor)), hasGlow: false) : nil
        }
        if peer.profileColor != nil {
            let fileId = peer.profileBackgroundEmojiId.flatMap { $0 != 0 ? $0 : nil }
            return Pattern(fileId: fileId, color: nil, hasGlow: true)
        }
        return nil
    }

    struct Inputs {
        /// The avatar's resting radius: the first ring lies 22 pt off it.
        var restRadius: CGFloat
        /// The avatar's current centre and radius (`ProfileCollapse`), in this view's coordinates (the screen's).
        var center: CGPoint
        var radius: CGFloat
        /// 0…1: the avatar drawn into the island.
        var suction: CGFloat
        /// The pull's stretch (pt), the photo's expansion 0…1.
        var stretch: CGFloat
        var expand: CGFloat
        var isHidden: Bool
        /// The page has action buttons: a collectible's fade is today's taller cover then.
        var hasButtons: Bool
    }

    private static let ringCount = 5
    private static let iconsPerRing = 6
    /// Today's numbers (`PeerInfoCoverComponent.update`, `PeerInfoHeaderNode`'s `backgroundDefaultHeight`).
    private static let firstRingGap: CGFloat = 22.0
    private static let ringDistance: CGFloat = 28.0
    private static let iconSize: CGFloat = 26.0
    private static let iconAlpha: Float = 0.8
    private static let fadeWidth: CGFloat = 380.0
    private static let fadeHeight: CGFloat = 254.0
    private static let collectibleFadeHeight: CGFloat = 327.0
    /// Today's glow behind the avatar on a profile colour: 300 pt, white at 0.4 falling off as the square of six steps.
    private static let glowSize: CGFloat = 300.0

    private let context: AccountContext
    /// The radial fade, its mask the icons. Every fade of the pattern's own is this layer's opacity: the view's is the
    /// chat-to-profile expansion's (`patternViews`).
    private let contentsLayer: SimpleGradientLayer
    private let maskLayer: SimpleLayer
    private let glowLayer: SimpleGradientLayer
    private var iconLayers: [SimpleLayer] = []
    /// Each icon's size factor, 0.7…1, in today's order from today's seeded sequence (`LokiRng(123, 0, 0)`).
    private static let iconScales: [CGFloat] = {
        let rng = LokiRng(seed0: 123, seed1: 0, seed2: 0)
        return (0 ..< ProfileHeaderPatternView.ringCount * ProfileHeaderPatternView.iconsPerRing).map { _ in
            return 0.7 + CGFloat(rng.next()) * (1.0 - 0.7)
        }
    }()

    private(set) var pattern: Pattern?
    private var fileDisposable: Disposable?
    private var imageDisposable: Disposable?
    private var isShown = true

    init(context: AccountContext) {
        self.context = context
        self.contentsLayer = SimpleGradientLayer()
        self.contentsLayer.type = .radial
        self.contentsLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.contentsLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.maskLayer = SimpleLayer()
        self.glowLayer = SimpleGradientLayer()
        self.glowLayer.type = .radial
        self.glowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.glowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        let steps = 6
        self.glowLayer.colors = (0 ..< steps).map { i in
            let step = 1.0 - CGFloat(i) / CGFloat(steps - 1)
            return UIColor(white: 1.0, alpha: 0.4 * step * step).cgColor
        }

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        // The expansion fades this view: per layer, so the overlay keeps blending with the backdrop under it rather
        // than with a transparent group.
        self.layer.allowsGroupOpacity = false
        self.contentsLayer.mask = self.maskLayer
        // Today's order: the glow under the pattern.
        self.layer.addSublayer(self.glowLayer)
        self.layer.addSublayer(self.contentsLayer)

        for _ in 0 ..< ProfileHeaderPatternView.ringCount * ProfileHeaderPatternView.iconsPerRing {
            let iconLayer = SimpleLayer()
            self.maskLayer.addSublayer(iconLayer)
            self.iconLayers.append(iconLayer)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.fileDisposable?.dispose()
        self.imageDisposable?.dispose()
    }

    func setPattern(_ pattern: Pattern?) {
        if pattern == self.pattern {
            return
        }
        let fileChanged = pattern?.fileId != self.pattern?.fileId
        self.pattern = pattern

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let color = pattern?.color {
            self.contentsLayer.compositingFilter = nil
            self.contentsLayer.colors = [color.withAlphaComponent(0.6).cgColor, color.withAlphaComponent(0.0).cgColor]
        } else {
            self.contentsLayer.compositingFilter = "overlayBlendMode"
            self.contentsLayer.colors = [UIColor(white: 0.0, alpha: 0.6).cgColor, UIColor(white: 0.0, alpha: 0.0).cgColor]
        }
        CATransaction.commit()

        guard fileChanged else {
            return
        }
        self.fileDisposable?.dispose()
        self.fileDisposable = nil
        self.imageDisposable?.dispose()
        self.imageDisposable = nil
        self.setImage(nil, animated: false)
        guard let fileId = pattern?.fileId else {
            return
        }
        self.fileDisposable = (self.context.engine.stickers.resolveInlineStickers(fileIds: [fileId])
        |> deliverOnMainQueue).startStrict(next: { [weak self] files in
            guard let self, let file = files[fileId] else {
                return
            }
            self.load(file: file, fileId: fileId)
        })
    }

    /// The first frame, white, as today's cover loads it (96 px, the same cache entry).
    private func load(file: TelegramMediaFile, fileId: Int64) {
        self.imageDisposable?.dispose()
        let fetch = animationCacheFetchFile(context: self.context, userLocation: .other, userContentType: .sticker, resource: .media(media: .standalone(media: file), resource: file.resource), type: AnimationCacheAnimationType(file: file), keyframeOnly: false, customColor: .white)
        self.imageDisposable = self.context.animationRenderer.loadFirstFrameAsImage(cache: self.context.animationCache, itemId: file.resource.id.stringRepresentation, size: CGSize(width: 96.0, height: 96.0), fetch: fetch, completion: { [weak self] image in
            Queue.mainQueue().async {
                guard let self, self.pattern?.fileId == fileId else {
                    return
                }
                self.setImage(image, animated: true)
            }
        })
    }

    private func setImage(_ image: CGImage?, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for iconLayer in self.iconLayers {
            iconLayer.contents = image
        }
        CATransaction.commit()
        if animated, image != nil {
            self.maskLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
        }
    }

    func update(inputs: Inputs) {
        typealias C = ProfileCurve

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }

        let isCollectible = self.pattern?.color != nil
        let fadeSize = CGSize(width: ProfileHeaderPatternView.fadeWidth, height: isCollectible && inputs.hasButtons ? ProfileHeaderPatternView.collectibleFadeHeight : ProfileHeaderPatternView.fadeHeight)
        let fadeFrame = CGRect(x: inputs.center.x - fadeSize.width * 0.5, y: inputs.center.y - fadeSize.height * 0.5, width: fadeSize.width, height: fadeSize.height)
        self.contentsLayer.frame = fadeFrame
        self.maskLayer.frame = CGRect(origin: CGPoint(), size: fadeSize)
        let localCenter = CGPoint(x: fadeSize.width * 0.5, y: fadeSize.height * 0.5)

        let glowSide = ProfileHeaderPatternView.glowSize
        self.glowLayer.frame = CGRect(x: inputs.center.x - glowSide * 0.5, y: inputs.center.y - glowSide * 0.5, width: glowSide, height: glowSide)

        let firstDistance = inputs.restRadius + ProfileHeaderPatternView.firstRingGap
        // The avatar's growth in a pull carries the rings out with its edge, and the pull spreads them, outer ones more.
        let grow = max(inputs.radius - inputs.restRadius, 0.0)
        let stretch = max(inputs.stretch, 0.0)
        // The photo sends them out as it opens.
        let scatter = C.smooth(C.ramp(inputs.expand, 0.0, 0.5))
        let span = CGFloat.pi * 2.0 / CGFloat(ProfileHeaderPatternView.iconsPerRing)

        var index = 0
        for ring in 0 ..< ProfileHeaderPatternView.ringCount {
            let r = CGFloat(ring)
            // Drawn in with the avatar, the inner ring first (it is done at 0.55 of the suction, the outer at 0.83).
            let e = C.smooth(C.ramp(inputs.suction, 0.07 * r, 0.55 + 0.07 * r))
            let ringAlpha = 1.0 - C.smooth(C.ramp(e, 0.55, 1.0))
            for i in 0 ..< ProfileHeaderPatternView.iconsPerRing {
                var angle = -CGFloat.pi * 0.5 + CGFloat(i) * span
                if ring % 2 != 0 {
                    angle += span * 0.5
                }
                // A spiral into the avatar, each side its own way (as the drops are drawn in).
                angle += 1.2 * e * e * (cos(angle) < 0.0 ? -1.0 : 1.0)
                var distance = firstDistance + r * ProfileHeaderPatternView.ringDistance + grow + stretch * (0.25 + 0.1 * r) + scatter * (90.0 + 30.0 * r)
                distance *= 1.0 - e
                let position = CGPoint(x: localCenter.x + cos(angle) * distance, y: localCenter.y + sin(angle) * distance)
                let side = floor(ProfileHeaderPatternView.iconSize * ProfileHeaderPatternView.iconScales[index]) * (1.0 - 0.5 * e)
                let iconLayer = self.iconLayers[index]
                iconLayer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
                iconLayer.position = position
                iconLayer.opacity = ProfileHeaderPatternView.iconAlpha * Float(ringAlpha)
                index += 1
            }
        }

        let shown: CGFloat = (1.0 - C.smooth(C.ramp(inputs.expand, 0.0, 0.3))) * (inputs.isHidden ? 0.0 : 1.0)
        // The glow leaves with the avatar's first half of the suction (today's: with the title's collapse).
        let glowAlpha = (self.pattern?.hasGlow ?? false) ? shown * (1.0 - C.smooth(C.ramp(inputs.suction, 0.0, 0.5))) : 0.0
        let isShown = !inputs.isHidden
        let previousOpacity = self.contentsLayer.presentation()?.opacity ?? self.contentsLayer.opacity
        let previousGlowOpacity = self.glowLayer.presentation()?.opacity ?? self.glowLayer.opacity
        self.contentsLayer.opacity = Float(shown)
        self.glowLayer.opacity = Float(glowAlpha)
        // Edit mode, search and selection fade it over 0.2 s, as the drops (today's hides the cover).
        if isShown != self.isShown {
            self.isShown = isShown
            self.contentsLayer.animate(from: NSNumber(value: previousOpacity), to: NSNumber(value: Float(shown)), keyPath: "opacity", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.2)
            self.glowLayer.animate(from: NSNumber(value: previousGlowOpacity), to: NSNumber(value: Float(glowAlpha)), keyPath: "opacity", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.2)
        }
    }
}
