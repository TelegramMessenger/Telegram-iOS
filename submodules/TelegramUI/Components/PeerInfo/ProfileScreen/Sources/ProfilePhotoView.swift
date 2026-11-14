import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import AccountContext
import AvatarNode
import PeerInfoAvatarListNode
import ProfileModel

/// The expanded photo (slice 2b, F §2.3): today's photo list (`PeerInfoAvatarListContainerNode`, with its hi-res
/// loading, video avatars, pages and strips) laid out once at the band's width and scaled to the pose per frame, as the
/// prototype's photo layer and today's header do. The page positions it (centre and transform); its mask carries the
/// pose's corners. It is the scroll view's lowest content, under the buttons and the header.
final class ProfilePhotoView: UIView {
    private(set) var listContainer: PeerInfoAvatarListContainerNode?
    /// The photo square: the stand-in, the list and the collapse's overlay, lent whole to the chat's expansion on the
    /// photo path, so a list still loading flies the stand-in (final review I3).
    let photoContentView = UIView()
    /// The round avatar's image, unrounded, under the list: a photo still loading shows the small photo, never a blank
    /// square (Decision 11).
    private let underlayView = UIImageView()
    /// The same image over the list while the photo collapses from a later page, so the circle lands on the avatar
    /// (today's `animateAvatarCollapse`).
    private let collapseOverlayView = UIImageView()
    /// The tail (`ProfilePhotoTail`): the reflection under the photo, the blur band over it behind the titles.
    private let reflectionView = UIImageView()
    private let blurBandView = UIImageView()
    private let blurBandMask = CAGradientLayer()
    /// The mask: the pose's shape at 1 − tail, plus the fade within the shape at tail (`ProfileMorph.swift:798-833`).
    private let maskContainer = CALayer()
    private let shapeMaskLayer = CAShapeLayer()
    private let fadeLayer = CALayer()
    private let fadeShapeLayer = CAShapeLayer()
    private var fadeWidth: CGFloat = 0.0
    /// What the tail images were drawn from (the page's decoded image, or the stand-in's), held so a pass can tell it is
    /// the same (final review I2).
    private var tailSource: AnyObject?
    private var tailGeneration = 0
    private let pagerArbiter = ProfilePhotoPagerArbiter()
    private var underlayDisposable: Disposable?
    private var readyDisposable: Disposable?
    private var underlayPeerId: EnginePeer.Id?
    private var underlayRepresentation: TelegramMediaImageRepresentation?
    private var layoutKey: (width: CGFloat, statusBarHeight: CGFloat)?
    private(set) var width: CGFloat = 0.0

    /// While the photo collapses from a page other than the first, the avatar's image fades in over it.
    var collapsesFromLaterPage = false
    /// The chat's expansion takes the photo square on the photo path: the collapse's overlay does not fly with it.
    func prepareForExpansionLoan() {
        self.collapseOverlayView.alpha = 0.0
    }

    /// VoiceOver's activation of the expanded photo collapses it (today's avatar element).
    var onAccessibilityActivate: (() -> Void)?
    /// A tap in the expanded photo's middle three fifths (slice 2c, the user's ruling 2026-11-12): the gallery. The
    /// sides keep paging (today's list).
    var onCenterTap: (() -> Void)?
    /// The expanded photo's story-set indicator was tapped (slice 2c): the peer's stories.
    var onOpenStories: (() -> Void)?
    /// The list became ready or changed its page (slice 2c: the avatar's menu reads its current item).
    var onListChanged: (() -> Void)?

    override func accessibilityActivate() -> Bool {
        guard let onAccessibilityActivate = self.onAccessibilityActivate else {
            return false
        }
        onAccessibilityActivate()
        return true
    }

    var underlayImage: UIImage? {
        return self.underlayView.image
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isHidden = true
        self.shapeMaskLayer.fillColor = UIColor.black.cgColor
        self.fadeShapeLayer.fillColor = UIColor.black.cgColor
        self.fadeLayer.mask = self.fadeShapeLayer
        // The fade at full opacity under the shape, which fades out with the tail: (1 − tail) + fade·tail, the prototype's
        // plus-lighter sum; the fade over the shape dipped to 0.75 mid-expansion.
        self.maskContainer.addSublayer(self.fadeLayer)
        self.maskContainer.addSublayer(self.shapeMaskLayer)
        self.layer.mask = self.maskContainer
        self.addSubview(self.reflectionView)
        self.addSubview(self.photoContentView)
        self.blurBandView.isUserInteractionEnabled = false
        self.blurBandView.layer.mask = self.blurBandMask
        self.blurBandMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        self.underlayView.contentMode = .scaleAspectFill
        self.underlayView.clipsToBounds = true
        self.photoContentView.addSubview(self.underlayView)
        self.collapseOverlayView.contentMode = .scaleAspectFill
        self.collapseOverlayView.clipsToBounds = true
        self.collapseOverlayView.isUserInteractionEnabled = false
        self.collapseOverlayView.alpha = 0.0
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.underlayDisposable?.dispose()
        self.readyDisposable?.dispose()
    }

    /// The expanded photo's story-set indicator (today's `storyParams`, `PeerInfoScreen.swift:2706-2712`): the first three
    /// stories, the count and whether any is unseen; nil without stories.
    func updateStories(_ params: (peer: EnginePeer, items: [EngineStoryItem], count: Int, hasUnseen: Bool, hasUnseenPrivate: Bool)?) {
        self.listContainer?.storyParams = params
    }

    /// Lays the list out at `width` × `width` (the band's square). `isExpanded`: today's flag, which starts its video
    /// avatar and its strips.
    func update(context: AccountContext, peer: EnginePeer?, width: CGFloat, statusBarHeight: CGFloat, isExpanded: Bool) {
        let listContainer: PeerInfoAvatarListContainerNode
        if let current = self.listContainer {
            listContainer = current
        } else {
            listContainer = PeerInfoAvatarListContainerNode(context: context)
            self.listContainer = listContainer
            self.photoContentView.insertSubview(listContainer.view, aboveSubview: self.underlayView)
            self.photoContentView.insertSubview(self.collapseOverlayView, aboveSubview: listContainer.view)
            self.insertSubview(self.blurBandView, aboveSubview: self.photoContentView)
            self.addSubview(listContainer.controlsClippingOffsetNode.view)
            // Today's reflection is the content node's second, flipped replica; the tail draws v2's instead.
            (listContainer.contentNode.view.layer as? CAReplicatorLayer)?.instanceCount = 1
            listContainer.currentIndexUpdated = { [weak self] in
                self?.refreshTail()
                self?.onListChanged?()
            }
            listContainer.customCenterTapAction = { [weak self] in
                self?.onCenterTap?()
            }
            listContainer.openStories = { [weak self] in
                self?.onOpenStories?()
            }
            self.readyDisposable = (listContainer.isReady.get()
            |> filter { $0 }
            |> take(1)
            |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
                self?.refreshTail()
                self?.onListChanged?()
            })
            // Today's list draws its own shadows; v2's tail and top dimming stand in for them.
            listContainer.topShadowNode.alpha = 0.0
            listContainer.bottomShadowNode.alpha = 0.0
            // Its pan pages sideways only, so vertical drags on the photo pull and collapse (Review Focus 2).
            if let pan = listContainer.view.gestureRecognizers?.first(where: { $0 is UIPanGestureRecognizer }) {
                pan.delegate = self.pagerArbiter
            }
        }
        self.width = width

        if let peer {
            self.updateUnderlay(context: context, peer: peer)
        }

        let size = CGSize(width: width, height: width)
        if self.layoutKey?.width != width || self.layoutKey?.statusBarHeight != statusBarHeight {
            self.layoutKey = (width, statusBarHeight)
            self.bounds = CGRect(origin: CGPoint(), size: CGSize(width: width, height: width + ProfilePhotoMetrics.reflectionHeight))
            self.photoContentView.frame = CGRect(origin: CGPoint(), size: size)
            self.underlayView.frame = CGRect(origin: CGPoint(), size: size)
            self.collapseOverlayView.frame = CGRect(origin: CGPoint(), size: size)
            listContainer.frame = CGRect(origin: CGPoint(), size: size)
            // As today's header places them (`PeerInfoHeaderNode`): the content about the centre, the controls in their
            // clipping nodes, the strip under the status bar.
            listContainer.contentNode.frame = CGRect(origin: CGPoint(x: width / 2.0, y: width / 2.0), size: CGSize())
            listContainer.contentNode.update(size: size)
            listContainer.controlsClippingOffsetNode.frame = CGRect(origin: CGPoint(x: width / 2.0, y: width / 2.0), size: CGSize())
            listContainer.controlsClippingNode.frame = CGRect(origin: CGPoint(x: -width / 2.0, y: -width / 2.0), size: size)
            listContainer.controlsContainerNode.frame = CGRect(origin: CGPoint(), size: size)
            listContainer.highlightContainerNode.frame = CGRect(origin: CGPoint(), size: size)
            listContainer.stripContainerNode.frame = CGRect(origin: CGPoint(x: 0.0, y: statusBarHeight < 25.0 ? (statusBarHeight + 2.0) : (statusBarHeight - 3.0)), size: CGSize(width: width, height: 2.0))
            let fullHeight = width + ProfilePhotoMetrics.reflectionHeight
            self.reflectionView.frame = CGRect(x: 0.0, y: width, width: width, height: ProfilePhotoMetrics.reflectionHeight)
            self.blurBandView.frame = CGRect(x: 0.0, y: 0.0, width: width, height: fullHeight)
            ProfilePhotoView.layOutBandMask(self.blurBandMask, width: width)
            self.maskContainer.frame = CGRect(x: 0.0, y: 0.0, width: width, height: fullHeight)
            self.shapeMaskLayer.frame = self.maskContainer.bounds
            let fadeTop = ProfilePhotoTail.fadeTopInset(width: width)
            self.fadeLayer.frame = CGRect(x: 0.0, y: -fadeTop, width: width, height: fadeTop + fullHeight)
            self.fadeShapeLayer.frame = self.fadeLayer.bounds
            self.tailSource = nil
            self.refreshTail()
        }
        // The container builds its pages for `peer`, which its host sets (today's header does, `PeerInfoHeaderNode`).
        listContainer.peer = peer
        listContainer.update(size: size, peer: peer, isExpanded: isExpanded, transition: .immediate)
    }

    /// The round avatar's current photo, unrounded, from the cache the chat's avatar already filled.
    private func updateUnderlay(context: AccountContext, peer: EnginePeer) {
        let representation = peer.smallProfileImage
        if self.underlayPeerId == peer.id && self.underlayRepresentation == representation {
            return
        }
        self.underlayPeerId = peer.id
        self.underlayRepresentation = representation
        guard representation != nil else {
            self.underlayDisposable?.dispose()
            self.underlayDisposable = nil
            self.underlayView.image = nil
            self.collapseOverlayView.image = nil
            return
        }
        self.underlayDisposable?.dispose()
        self.underlayDisposable = (peerAvatarCompleteImage(account: context.account, peer: peer, size: CGSize(width: 240.0, height: 240.0), round: false, drawLetters: false)
        |> deliverOnMainQueue).startStrict(next: { [weak self] image in
            guard let self, let image else {
                return
            }
            self.underlayView.image = image
            self.collapseOverlayView.image = image
            // The tail draws from the underlay until the page's photo is there (a profile opened on its photo lends
            // the square at once, `lendTail`).
            if self.currentPageContents() == nil {
                self.refreshTail()
            }
        })
    }

    /// The band's mask: clear at 327·k, black by 35 % of the band, black to the end.
    private static func layOutBandMask(_ mask: CAGradientLayer, width: CGFloat) {
        let fullHeight = width + ProfilePhotoMetrics.reflectionHeight
        let scale = width / ProfilePhotoMetrics.referenceWidth
        let bandTop = ProfilePhotoMetrics.blurBand.lowerBound * scale
        let bandLength = (ProfilePhotoMetrics.blurBand.upperBound - ProfilePhotoMetrics.blurBand.lowerBound) * scale
        let maskHeight = max(1.0, fullHeight - bandTop)
        mask.frame = CGRect(x: 0.0, y: bandTop, width: width, height: maskHeight)
        mask.locations = [0.0, NSNumber(value: Double(min(1.0, bandLength * 0.35 / maskHeight))), 1.0]
    }

    /// What the photo square carries while it flies on the chat's expansion (the photo path): the whole photo layer, as the
    /// prototype's does (ProfileMorph.swift:742-752: the reflection, the band, the fade and the top's shadow lie in the
    /// photo's own coordinates and fly with it, none on the circle; the renderer's mask grows by the reflection times the
    /// tail, `photoTailExtent`). The user, 2026-11-13: "When opening with expanded avatar, it's placed on top of the
    /// mirror, and top/bottom shadows", then "Opening profile from a photo is still wrong". The square takes a mask of its
    /// own (the fade under the sharp square, which fades out with the tail: (1 − t) + f·t, the prototype's plus-lighter
    /// sum), copies of the reflection, the band and the top's dimming, and the strips between the band and the dimming, as
    /// the page has them; meanwhile the page's own reflection and band are hidden, so nothing is drawn twice.
    private final class LentTail {
        let mask: CALayer
        let fade: CALayer
        /// Stands in for the fade until it is drawn: the square stays sharp.
        var fadeFallback: CALayer?
        let reflection: UIImageView
        let band: UIImageView
        let dimming: UIView
        /// The strips, carried in the square (both at the photo view's origin: their frame holds).
        let controls: UIView?

        init(mask: CALayer, fade: CALayer, fadeFallback: CALayer?, reflection: UIImageView, band: UIImageView, dimming: UIView, controls: UIView?) {
            self.mask = mask
            self.fade = fade
            self.fadeFallback = fadeFallback
            self.reflection = reflection
            self.band = band
            self.dimming = dimming
            self.controls = controls
        }
    }
    private var lentTail: LentTail?
    /// The width a fade is being drawn for, alone (no photo yet to draw the rest of the tail from).
    private var fadePendingWidth: CGFloat?

    /// A profile opened on its photo lends the square before its tail is drawn (the images are drawn off the main
    /// thread once a photo is there): what is missing fills in as it lands (`updateLentTail`), while the tail is still
    /// low, so the square flies sharp until then. `tailLayers` take the tail as their opacity, `shapeLayers` its
    /// complement; `extent`: how far the tail reaches below the square, in its points.
    func lendTail() -> (tailLayers: [CALayer], shapeLayers: [CALayer], extent: CGFloat)? {
        guard self.lentTail == nil, self.width > 0.0 else {
            return nil
        }
        let width = self.width
        let fullHeight = width + ProfilePhotoMetrics.reflectionHeight
        let fadeTop = ProfilePhotoTail.fadeTopInset(width: width)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let mask = CALayer()
        mask.frame = CGRect(x: 0.0, y: -fadeTop, width: width, height: fadeTop + fullHeight)
        // The fade, at full opacity, under the sharp square, which fades out with the tail.
        let fadeCopy = CALayer()
        fadeCopy.frame = mask.bounds
        var fadeFallback: CALayer?
        if let fade = self.fadeLayer.contents {
            fadeCopy.contents = fade
        } else {
            let fallback = CALayer()
            fallback.frame = fadeCopy.bounds
            fallback.backgroundColor = UIColor.black.cgColor
            fadeCopy.addSublayer(fallback)
            fadeFallback = fallback
        }
        mask.addSublayer(fadeCopy)
        // The sharp square, everywhere: the renderer's mask cuts the circle or the photo out of it.
        let shape = CALayer()
        shape.frame = mask.bounds
        shape.backgroundColor = UIColor.black.cgColor
        mask.addSublayer(shape)
        self.photoContentView.layer.mask = mask

        let reflection = UIImageView(image: self.reflectionView.image)
        reflection.isUserInteractionEnabled = false
        reflection.frame = CGRect(x: 0.0, y: width, width: width, height: ProfilePhotoMetrics.reflectionHeight)
        self.photoContentView.insertSubview(reflection, at: 0)
        let band = UIImageView(image: self.blurBandView.image)
        band.isUserInteractionEnabled = false
        band.frame = CGRect(x: 0.0, y: 0.0, width: width, height: fullHeight)
        let bandMask = CAGradientLayer()
        bandMask.colors = self.blurBandMask.colors
        ProfilePhotoView.layOutBandMask(bandMask, width: width)
        band.layer.mask = bandMask
        self.photoContentView.addSubview(band)
        var controls: UIView?
        if let view = self.listContainer?.controlsClippingOffsetNode.view, view.superview === self {
            controls = view
            view.removeFromSuperview()
            self.photoContentView.addSubview(view)
        }
        let dimming = ProfileTopDimmingView(frame: CGRect(x: 0.0, y: 0.0, width: width, height: ProfileTopDimmingView.height))
        dimming.isUserInteractionEnabled = false
        self.photoContentView.addSubview(dimming)

        self.reflectionView.isHidden = true
        self.blurBandView.isHidden = true
        CATransaction.commit()
        self.lentTail = LentTail(mask: mask, fade: fadeCopy, fadeFallback: fadeFallback, reflection: reflection, band: band, dimming: dimming, controls: controls)
        // Nothing drawn yet: the fade needs only the width.
        self.refreshTail()

        var tailLayers = [band.layer, dimming.layer]
        if let controls {
            tailLayers.append(controls.layer)
        }
        return (tailLayers, [shape], ProfilePhotoMetrics.reflectionHeight)
    }

    /// The tail's images landed: the lent square's copies take them.
    private func updateLentTail() {
        guard let lent = self.lentTail else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lent.reflection.image = self.reflectionView.image
        lent.band.image = self.blurBandView.image
        if let fade = self.fadeLayer.contents {
            lent.fade.contents = fade
            lent.fadeFallback?.removeFromSuperlayer()
            lent.fadeFallback = nil
        }
        CATransaction.commit()
    }

    /// The square is home again (the page puts it back right after): its own mask and the copies go, the strips go back
    /// on top of the page's photo, the page's reflection and band show again.
    func returnTail() {
        guard let lent = self.lentTail else {
            return
        }
        self.lentTail = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if self.photoContentView.layer.mask === lent.mask {
            self.photoContentView.layer.mask = nil
        }
        lent.reflection.removeFromSuperview()
        lent.band.removeFromSuperview()
        lent.dimming.removeFromSuperview()
        if let controls = lent.controls {
            controls.removeFromSuperview()
            self.addSubview(controls)
        }
        self.reflectionView.isHidden = false
        self.blurBandView.isHidden = false
        CATransaction.commit()
    }

    /// Per frame: the pose on the page (content coordinates are the screen's plus `scroll`).
    func apply(_ pose: ProfilePhotoPose, expand: CGFloat, scroll: CGFloat) {
        self.isHidden = !pose.isShown
        self.isAccessibilityElement = pose.isShown
        self.accessibilityTraits = .button
        guard pose.isShown, self.width > 0.0 else {
            return
        }
        let width = self.width
        let height = width + ProfilePhotoMetrics.reflectionHeight
        let scale = pose.photoRect.width / width
        self.transform = CGAffineTransform(scaleX: scale, y: scale)
        self.center = CGPoint(x: pose.photoRect.minX + width * scale / 2.0, y: pose.photoRect.minY + scroll + height * scale / 2.0)

        let maskHeight = width + ProfilePhotoMetrics.reflectionHeight * pose.tail
        let path = profilePhotoMaskPath(size: CGSize(width: width, height: maskHeight), topRadius: pose.topRadius / scale, bottomRadius: pose.bottomRadius / scale)
        self.shapeMaskLayer.path = path
        self.shapeMaskLayer.opacity = Float(1.0 - pose.tail)
        // Without a tail only the shape: the fade under it would thicken the circle's antialiased rim (dadceed838's review).
        self.fadeLayer.isHidden = pose.tail <= 0.0
        var fadeOffset = CGAffineTransform(translationX: 0.0, y: -self.fadeLayer.frame.minY)
        self.fadeShapeLayer.path = path.copy(using: &fadeOffset)
        self.blurBandView.alpha = pose.tail
        if pose.tail > 0.0, let contents = self.currentPageContents(), contents !== self.tailSource {
            // The page's photo arrived, or a fuller one replaced it (a thumbnail, then the full size), after the tail was
            // drawn: a pointer compare per pass.
            self.refreshTail()
        }

        self.listContainer?.controlsContainerNode.alpha = pose.overPhoto
        self.collapseOverlayView.alpha = self.collapsesFromLaterPage ? profileCollapseOverlayAlpha(expand: expand) : 0.0
    }
}

extension ProfilePhotoView {
    /// The current page's photo as the list draws it (its layer's decoded image), when it has loaded.
    fileprivate func currentPageContents() -> CGImage? {
        guard let contents = self.listContainer?.currentItemNode?.imageNode.layer.contents else {
            return nil
        }
        let reference = contents as CFTypeRef
        guard CFGetTypeID(reference) == CGImage.typeID else {
            return nil
        }
        return (contents as! CGImage)
    }

    /// Draws the tail from the current page's photo, or from the underlay until it loads (Review Focus 5), off the main
    /// thread; the fade once per width.
    fileprivate func refreshTail() {
        let width = self.width
        guard width > 0.0 else {
            return
        }
        let pageContents = self.currentPageContents()
        let identity: AnyObject
        let source: UIImage
        if let pageContents {
            identity = pageContents
            source = UIImage(cgImage: pageContents)
        } else if let underlay = self.underlayImage {
            identity = underlay
            source = underlay
        } else {
            self.refreshFade()
            return
        }
        if self.tailSource === identity {
            return
        }
        self.tailSource = identity
        self.tailGeneration += 1
        let generation = self.tailGeneration
        let needsFade = self.fadeWidth != width
        Queue.concurrentDefaultQueue().async { [weak self] in
            let tail = ProfilePhotoTail.make(photo: source, width: width)
            let fade = needsFade ? ProfilePhotoTail.fade(width: width) : nil
            Queue.mainQueue().async {
                guard let self, self.tailGeneration == generation, self.width == width else {
                    return
                }
                if let tail {
                    self.reflectionView.image = tail.reflection
                    self.blurBandView.image = tail.blurBand
                }
                if let fade {
                    self.fadeLayer.contents = fade.cgImage
                    self.fadeWidth = width
                }
                self.updateLentTail()
            }
        }
    }

    /// The fade alone, which needs only the width, while there is no photo to draw the rest of the tail from.
    private func refreshFade() {
        let width = self.width
        guard width > 0.0, self.fadeWidth != width, self.fadePendingWidth != width else {
            return
        }
        self.fadePendingWidth = width
        Queue.concurrentDefaultQueue().async { [weak self] in
            let fade = ProfilePhotoTail.fade(width: width)
            Queue.mainQueue().async {
                guard let self, self.fadePendingWidth == width else {
                    return
                }
                self.fadePendingWidth = nil
                guard self.width == width, self.fadeWidth != width, let fade else {
                    return
                }
                self.fadeLayer.contents = fade.cgImage
                self.fadeWidth = width
                self.updateLentTail()
            }
        }
    }
}

/// A rectangle with its own top and bottom corner radii (the photo's: it meets the screen's corners at the top while its
/// bottom squares off).
func profilePhotoMaskPath(size: CGSize, topRadius: CGFloat, bottomRadius: CGFloat) -> CGPath {
    let width = size.width
    let height = size.height
    let top = max(0.0, min(topRadius, width / 2.0, height / 2.0))
    let bottom = max(0.0, min(bottomRadius, width / 2.0, height / 2.0))
    let path = CGMutablePath()
    path.move(to: CGPoint(x: top, y: 0.0))
    path.addLine(to: CGPoint(x: width - top, y: 0.0))
    path.addArc(center: CGPoint(x: width - top, y: top), radius: top, startAngle: -CGFloat.pi / 2.0, endAngle: 0.0, clockwise: false)
    path.addLine(to: CGPoint(x: width, y: height - bottom))
    path.addArc(center: CGPoint(x: width - bottom, y: height - bottom), radius: bottom, startAngle: 0.0, endAngle: CGFloat.pi / 2.0, clockwise: false)
    path.addLine(to: CGPoint(x: bottom, y: height))
    path.addArc(center: CGPoint(x: bottom, y: height - bottom), radius: bottom, startAngle: CGFloat.pi / 2.0, endAngle: CGFloat.pi, clockwise: false)
    path.addLine(to: CGPoint(x: 0.0, y: top))
    path.addArc(center: CGPoint(x: top, y: top), radius: top, startAngle: CGFloat.pi, endAngle: CGFloat.pi * 1.5, clockwise: false)
    path.closeSubpath()
    return path
}

/// The photo list's pan begins only for a sideways drag (`profilePhotoGesture`).
private final class ProfilePhotoPagerArbiter: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else {
            return true
        }
        return profilePhotoGesture(velocity: pan.velocity(in: pan.view), isPhotoShown: true) == .pager
    }
}

/// The top's dimming over the expanded photo (F §2.2, `ProfileMorph.swift:837-855`): under the bar's keys and the status
/// bar, black 30 % → 12 % at its middle → clear over 150 pt.
final class ProfileTopDimmingView: UIView {
    static let height: CGFloat = 150.0

    override static var layerClass: AnyClass {
        return CAGradientLayer.self
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        if let gradient = self.layer as? CAGradientLayer {
            gradient.colors = [UIColor(white: 0.0, alpha: 0.3).cgColor, UIColor(white: 0.0, alpha: 0.12).cgColor, UIColor(white: 0.0, alpha: 0.0).cgColor]
            gradient.locations = [0.0, 0.5, 1.0]
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
