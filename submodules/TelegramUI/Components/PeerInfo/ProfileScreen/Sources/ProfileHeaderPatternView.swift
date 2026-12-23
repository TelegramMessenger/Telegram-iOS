import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import EmojiTextAttachmentView
import LokiRng
import ProfileModel

/// The pattern behind the avatar, as today's cover draws it (`PeerInfoCoverComponent`, with today's colours): 5 rings
/// of 6 icons, every other ring turned by half a step, the first
/// 22 pt off the avatar's edge, 28 pt apart, 26 pt icons sized 0.7…1 by today's seeded sequence, at 0.8, under a 380 pt
/// wide radial fade (0.6 at the avatar's centre to 0) as tall as today's cover (254, or 327 for a collectible with
/// buttons). A collectible status's pattern is drawn in its pattern colour; a profile colour's background emoji is today's
/// black overlay (`overlayBlendMode`) over the gradient and the white glow behind the avatar.
///
/// The overlay is computed here, per icon, from the colour under it (`Inputs.background` and the glow): a compositing
/// filter does not reach the page's colours from this view (measured: icons drawn plain black, #602A64 where today's are
/// #953698 on a purple profile). The collapse is today's: the rings close in on the shrinking avatar, the outer ones later
/// (`patternScaleValueAt`), and fade; nothing turns or shrinks.
///
/// Screen-fixed like the gifts' containers, below them, so the drops refract it. The photo fades it as it opens; edit
/// mode, search and selection fade it.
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
        /// The avatar's current centre and radius (`ProfileCollapse`), in this view's coordinates (the screen's).
        var center: CGPoint
        var radius: CGFloat
        /// 0…1: the avatar drawn into the island (today's title collapse).
        var suction: CGFloat
        /// The photo's expansion 0…1.
        var expand: CGFloat
        var isHidden: Bool
        /// The page has action buttons: a collectible's fade is today's taller cover then.
        var hasButtons: Bool
        /// The page's colour behind the pattern at a y of this view, for a profile colour's overlay.
        var background: (CGFloat) -> ProfileRGB
    }

    private static let ringCount = 5
    private static let iconsPerRing = 6
    /// Today's numbers (`PeerInfoCoverComponent.update`, `PeerInfoHeaderNode`'s `backgroundDefaultHeight`).
    private static let firstRingGap: CGFloat = 22.0
    private static let ringDistance: CGFloat = 28.0
    private static let iconSize: CGFloat = 26.0
    private static let iconAlpha: CGFloat = 0.8
    private static let fadeAlpha: CGFloat = 0.6
    private static let fadeWidth: CGFloat = 380.0
    private static let fadeHeight: CGFloat = 254.0
    private static let collectibleFadeHeight: CGFloat = 327.0
    /// Where a ring closes in to as the avatar collapses (today's 20 pt).
    private static let collapsedDistance: CGFloat = 20.0
    /// Today's glow behind the avatar on a profile colour: 300 pt, white at 0.4 falling off as the square of six steps.
    private static let glowSize: CGFloat = 300.0
    private static let glowAlpha: CGFloat = 0.4
    private static let glowSteps = 6

    private let context: AccountContext
    /// The icons, each tinted (`contentsMultiplyColor`) and faded on its own. Every fade of the pattern's own is this
    /// layer's opacity: the view's is the chat-to-profile expansion's (`patternViews`).
    private let contentsLayer: SimpleLayer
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
        self.contentsLayer = SimpleLayer()
        self.glowLayer = SimpleGradientLayer()
        self.glowLayer.type = .radial
        self.glowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.glowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        let steps = ProfileHeaderPatternView.glowSteps
        self.glowLayer.colors = (0 ..< steps).map { i in
            let step = 1.0 - CGFloat(i) / CGFloat(steps - 1)
            return UIColor(white: 1.0, alpha: ProfileHeaderPatternView.glowAlpha * step * step).cgColor
        }

        super.init(frame: CGRect())

        self.isUserInteractionEnabled = false
        // The expansion fades this view: per layer, so the icons keep their colours over the page under them rather than
        // a transparent group's.
        self.layer.allowsGroupOpacity = false
        // Today's order: the glow under the pattern.
        self.layer.addSublayer(self.glowLayer)
        self.layer.addSublayer(self.contentsLayer)

        for _ in 0 ..< ProfileHeaderPatternView.ringCount * ProfileHeaderPatternView.iconsPerRing {
            let iconLayer = SimpleLayer()
            self.contentsLayer.addSublayer(iconLayer)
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
            self.contentsLayer.animateAlpha(from: 0.0, to: CGFloat(self.contentsLayer.opacity), duration: 0.25)
        }
    }

    /// Today's window over the rings (`PeerInfoCoverComponent.patternScaleValueAt`, not reversed): how far a ring at
    /// `t` (its distance over twice the first's) has closed in at `fraction` of the collapse.
    private static func closing(fraction: CGFloat, t: CGFloat) -> CGFloat {
        let windowSize: CGFloat = 0.8
        let windowPosition = (1.0 - fraction) * -windowSize + fraction * 1.0
        let windowT = max(0.0, min(windowSize, t - windowPosition)) / windowSize
        return 1.0 - bezierPoint(0.6, 0.0, 0.4, 1.0, windowT)
    }

    /// Today's glow at `distance` from its centre: its six stops, linear between them.
    private static func glow(atDistance distance: CGFloat) -> CGFloat {
        let radius = ProfileHeaderPatternView.glowSize * 0.5
        let position = max(0.0, min(1.0, distance / radius)) * CGFloat(ProfileHeaderPatternView.glowSteps - 1)
        let lower = floor(position)
        let value: (CGFloat) -> CGFloat = { index in
            let step = 1.0 - index / CGFloat(ProfileHeaderPatternView.glowSteps - 1)
            return ProfileHeaderPatternView.glowAlpha * step * step
        }
        let upper = min(lower + 1.0, CGFloat(ProfileHeaderPatternView.glowSteps - 1))
        return value(lower) + (value(upper) - value(lower)) * (position - lower)
    }

    /// Core Animation's `overlayBlendMode` of black over `base`: 0 below the middle, 2·c − 1 above.
    private static func blackOverlay(_ base: ProfileRGB) -> ProfileRGB {
        let channel: (CGFloat) -> CGFloat = { c in
            return c <= 0.5 ? 0.0 : 2.0 * c - 1.0
        }
        return ProfileRGB(r: channel(base.r), g: channel(base.g), b: channel(base.b))
    }

    func update(inputs: Inputs) {
        typealias C = ProfileCurve

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer {
            CATransaction.commit()
        }

        let isCollectible = self.pattern?.color != nil
        let hasGlow = self.pattern?.hasGlow ?? false
        let fadeHalf = CGSize(width: ProfileHeaderPatternView.fadeWidth * 0.5, height: (isCollectible && inputs.hasButtons ? ProfileHeaderPatternView.collectibleFadeHeight : ProfileHeaderPatternView.fadeHeight) * 0.5)
        self.contentsLayer.frame = self.bounds

        let glowSide = ProfileHeaderPatternView.glowSize
        self.glowLayer.frame = CGRect(x: inputs.center.x - glowSide * 0.5, y: inputs.center.y - glowSide * 0.5, width: glowSide, height: glowSide)
        let shown: CGFloat = (1.0 - C.smooth(C.ramp(inputs.expand, 0.0, 0.3))) * (inputs.isHidden ? 0.0 : 1.0)
        // Today's: the glow leaves with the title's collapse.
        let glowAlpha = hasGlow ? shown * (1.0 - max(0.0, min(1.0, inputs.suction))) : 0.0

        // Today's rings on the avatar as it is now: its radius sets the first ring, the collapse closes them in.
        let firstDistance = inputs.radius + ProfileHeaderPatternView.firstRingGap
        let fraction = max(0.0, min(1.0, inputs.suction)) * 1.6
        let span = CGFloat.pi * 2.0 / CGFloat(ProfileHeaderPatternView.iconsPerRing)
        let tint = self.pattern?.color.map { $0.cgColor }

        var index = 0
        for ring in 0 ..< ProfileHeaderPatternView.ringCount {
            let baseDistance = firstDistance + CGFloat(ring) * ProfileHeaderPatternView.ringDistance
            let closed = ProfileHeaderPatternView.closing(fraction: fraction, t: max(0.0, min(1.0, baseDistance / (firstDistance * 2.0))))
            let distance = baseDistance * (1.0 - closed) + ProfileHeaderPatternView.collapsedDistance * closed
            for i in 0 ..< ProfileHeaderPatternView.iconsPerRing {
                var angle = -CGFloat.pi * 0.5 + CGFloat(i) * span
                if ring % 2 != 0 {
                    angle += span * 0.5
                }
                let offset = CGPoint(x: cos(angle) * distance, y: sin(angle) * distance)
                let position = CGPoint(x: inputs.center.x + offset.x, y: inputs.center.y + offset.y)
                let side = floor(ProfileHeaderPatternView.iconSize * ProfileHeaderPatternView.iconScales[index])
                // The cover's radial fade where the icon is: 0.6 at the avatar's centre to 0 at the ellipse.
                let reach = sqrt(pow(offset.x / fadeHalf.width, 2.0) + pow(offset.y / fadeHalf.height, 2.0))
                let alpha = ProfileHeaderPatternView.iconAlpha * ProfileHeaderPatternView.fadeAlpha * max(0.0, 1.0 - reach) * (1.0 - closed)

                let iconLayer = self.iconLayers[index]
                iconLayer.bounds = CGRect(origin: CGPoint(), size: CGSize(width: side, height: side))
                iconLayer.position = position
                if let tint {
                    iconLayer.layerTintColor = tint
                } else {
                    // Today's black overlay of the gradient and the glow under the icon.
                    let base = inputs.background(position.y)
                    let glow = glowAlpha * ProfileHeaderPatternView.glow(atDistance: sqrt(offset.x * offset.x + offset.y * offset.y))
                    let lit = ProfileRGB.mix(base, .white, glow)
                    iconLayer.layerTintColor = UIColor(ProfileHeaderPatternView.blackOverlay(lit)).cgColor
                }
                iconLayer.opacity = Float(alpha)
                index += 1
            }
        }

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
