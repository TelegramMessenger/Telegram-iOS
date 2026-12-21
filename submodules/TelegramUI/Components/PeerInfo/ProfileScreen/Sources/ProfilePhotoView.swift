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
    /// Settings v2's account photos (today's `isSettings` list): the public (fallback) photo is labelled "Public Photo",
    /// and the first photo carries a label with its thumbnail that jumps to it. Set before the first update.
    var isSettings = false
    /// The photo square: the stand-in, the list and the collapse's overlay, lent whole to the chat's expansion on the
    /// photo path, so a list still loading flies the stand-in (final review I3).
    let photoContentView = UIView()
    /// The round avatar's image, unrounded, under the list: a photo still loading shows the small photo, never a blank
    /// square (Decision 11). It hands over to the list's first page once that page draws its own picture
    /// (`updateStandIn`): one picture at a time, so a page the gallery hides leaves a hole, not a lower-quality copy.
    private let underlayView = UIImageView()
    /// The page whose first picture the stand-in waits for, whether it has drawn one, and the wait.
    private weak var standInWatchedPage: PeerInfoAvatarListItemNode?
    private var standInPageHasPicture = false
    private let standInPageReadyDisposable = MetaDisposable()
    /// The same image over the list while the photo collapses from a later page, so the circle lands on the avatar
    /// (today's `animateAvatarCollapse`).
    private let collapseOverlayView = UIImageView()
    // The tail is today's (the user, 2026-11-21): the list's content node is a replicator whose second instance is the
    // reflection under the photo (its bottom, flipped and stretched), and the list's `bottomShadowNode` blurs the photo's
    // bottom and the reflection live behind the titles (`layOutListTail`). Both are the shown page itself, so they follow
    // a video avatar and go with a page the gallery hides; v2 drew two still images from the page instead, which stayed
    // behind the gallery and stood still under a video.
    /// The mask: the pose's shape at 1 − tail, plus the fade within the shape at tail (`ProfileMorph.swift:798-833`).
    private let maskContainer = CALayer()
    private let shapeMaskLayer = CAShapeLayer()
    private let fadeLayer = CALayer()
    private let fadeShapeLayer = CAShapeLayer()
    private var fadeWidth: CGFloat = 0.0
    private let pagerArbiter = ProfilePhotoPagerArbiter()
    private var underlayDisposable: Disposable?
    private var readyDisposable: Disposable?
    private var underlayPeerId: EnginePeer.Id?
    private var underlayRepresentation: TelegramMediaImageRepresentation?
    private var layoutKey: (width: CGFloat, statusBarHeight: CGFloat, cutoutBottom: CGFloat?)?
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
        self.addSubview(self.photoContentView)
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
        self.standInPageReadyDisposable.dispose()
    }

    /// The expanded photo's story-set indicator (today's `storyParams`, `PeerInfoScreen.swift:2706-2712`): the first three
    /// stories, the count and whether any is unseen; nil without stories.
    func updateStories(_ params: (peer: EnginePeer, items: [EngineStoryItem], count: Int, hasUnseen: Bool, hasUnseenPrivate: Bool)?) {
        self.listContainer?.storyParams = params
    }

    /// Lays the list out at `width` × `width` (the band's square). `isExpanded`: today's flag, which starts its video
    /// avatar and its strips.
    /// `cutoutBottom`: the screen cutout's bottom, kept clear by the page strip (`profilePhotoStripY`).
    func update(context: AccountContext, peer: EnginePeer?, width: CGFloat, statusBarHeight: CGFloat, cutoutBottom: CGFloat?, isExpanded: Bool) {
        let listContainer: PeerInfoAvatarListContainerNode
        if let current = self.listContainer {
            listContainer = current
        } else {
            listContainer = PeerInfoAvatarListContainerNode(context: context, isSettings: self.isSettings)
            self.listContainer = listContainer
            self.photoContentView.insertSubview(listContainer.view, aboveSubview: self.underlayView)
            self.photoContentView.insertSubview(self.collapseOverlayView, aboveSubview: listContainer.view)
            self.addSubview(listContainer.controlsClippingOffsetNode.view)
            listContainer.currentIndexUpdated = { [weak self] in
                self?.updateStandIn()
                self?.onListChanged?()
            }
            // A photo deleted on the shown page (the gallery's Delete) changes the items without moving the index. On the
            // next turn: the list lays its new pages out right after reporting them.
            listContainer.itemsUpdated = { [weak self] _ in
                DispatchQueue.main.async {
                    self?.updateStandIn()
                    self?.onListChanged?()
                }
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
                self?.updateStandIn()
                self?.onListChanged?()
            })
            // The list's top shadow: v2's top dimming stands in for it. Its bottom one is the tail's blur, at the tail's
            // opacity (`apply`).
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
        if self.layoutKey?.width != width || self.layoutKey?.statusBarHeight != statusBarHeight || self.layoutKey?.cutoutBottom != cutoutBottom {
            self.layoutKey = (width, statusBarHeight, cutoutBottom)
            self.bounds = CGRect(origin: CGPoint(), size: CGSize(width: width, height: width + ProfilePhotoMetrics.reflectionHeight))
            self.photoContentView.frame = CGRect(origin: CGPoint(), size: size)
            self.underlayView.frame = CGRect(origin: CGPoint(), size: size)
            self.collapseOverlayView.frame = CGRect(origin: CGPoint(), size: size)
            listContainer.frame = CGRect(origin: CGPoint(), size: size)
            // As today's header places them (`PeerInfoHeaderNode`): the content about the centre, the controls in their
            // clipping nodes, the strip under the status bar and clear of a cutout.
            listContainer.contentNode.frame = CGRect(origin: CGPoint(x: width / 2.0, y: width / 2.0), size: CGSize())
            listContainer.contentNode.update(size: size)
            listContainer.controlsClippingOffsetNode.frame = CGRect(origin: CGPoint(x: width / 2.0, y: width / 2.0), size: CGSize())
            listContainer.controlsClippingNode.frame = CGRect(origin: CGPoint(x: -width / 2.0, y: -width / 2.0), size: size)
            listContainer.controlsContainerNode.frame = CGRect(origin: CGPoint(), size: size)
            listContainer.highlightContainerNode.frame = CGRect(origin: CGPoint(), size: size)
            listContainer.stripContainerNode.frame = CGRect(origin: CGPoint(x: 0.0, y: profilePhotoStripY(statusBarHeight: statusBarHeight, cutoutBottom: cutoutBottom)), size: CGSize(width: width, height: 2.0))
            let fullHeight = width + ProfilePhotoMetrics.reflectionHeight
            self.layOutListTail(listContainer, width: width)
            self.maskContainer.frame = CGRect(x: 0.0, y: 0.0, width: width, height: fullHeight)
            self.shapeMaskLayer.frame = self.maskContainer.bounds
            let fadeTop = ProfilePhotoTail.fadeTopInset(width: width)
            self.fadeLayer.frame = CGRect(x: 0.0, y: -fadeTop, width: width, height: fadeTop + fullHeight)
            self.fadeShapeLayer.frame = self.fadeLayer.bounds
            self.refreshFade()
        }
        // The pages' strips end where the bar's keys do, 16 pt from the photo's sides (8 pt of the container's own and 8
        // more), not in the screen's rounded corners.
        listContainer.stripSideInsets = UIEdgeInsets(top: 0.0, left: 8.0, bottom: 0.0, right: 8.0)
        // The container builds its pages for `peer`, which its host sets (today's header does, `PeerInfoHeaderNode`).
        listContainer.peer = peer
        listContainer.update(size: size, peer: peer, isExpanded: isExpanded, transition: .immediate)
        // The update lays out the list's pages, making the first one once its photos are known.
        self.updateStandIn()
    }

    /// Today's tail (`PeerInfoHeaderNode`): the content node's replica mirrors the square's bottom under it
    /// (`contentNode.update(size:)` sets its flip), and the list's blur node takes today's height (88 pt in Settings, 188
    /// elsewhere) at the bottom of the tail's reach, under the titles.
    private func layOutListTail(_ listContainer: PeerInfoAvatarListContainerNode, width: CGFloat) {
        let fullHeight = width + ProfilePhotoMetrics.reflectionHeight
        let shadowHeight: CGFloat = self.isSettings ? 88.0 : 188.0
        let shadowFrame = CGRect(x: 0.0, y: fullHeight - shadowHeight, width: width, height: shadowHeight)
        listContainer.bottomShadowNode.frame = shadowFrame
        listContainer.bottomShadowNode.update(size: shadowFrame.size, transition: .immediate)
    }

    /// Shows the stand-in only while the list has no page or its first page has no picture yet
    /// (`profilePhotoStandInShows`). A page tells it has drawn by its `isReady` (its first image, or its video or emoji
    /// avatar ready), or by already having contents.
    private func updateStandIn() {
        let page = self.listContainer?.currentItemNode
        if page !== self.standInWatchedPage {
            self.standInWatchedPage = page
            self.standInPageHasPicture = false
            if let page {
                self.standInPageReadyDisposable.set((page.isReady.get()
                |> filter { $0 }
                |> take(1)
                |> deliverOnMainQueue).startStrict(next: { [weak self, weak page] _ in
                    guard let self, let page, page === self.standInWatchedPage else {
                        return
                    }
                    self.standInPageHasPicture = true
                    self.updateStandIn()
                }))
            } else {
                self.standInPageReadyDisposable.set(nil)
            }
        }
        let shows = profilePhotoStandInShows(currentPageIndex: page == nil ? nil : self.listContainer?.currentIndex, currentPageHasPicture: self.standInPageHasPicture || self.currentPageContents() != nil)
        if self.underlayView.isHidden == shows {
            self.underlayView.isHidden = !shows
        }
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
        })
    }

    /// What the photo square carries while it flies on the chat's expansion (the photo path): the whole photo layer, as the
    /// prototype's does (ProfileMorph.swift:742-752: the reflection, the band, the fade and the top's shadow lie in the
    /// photo's own coordinates and fly with it, none on the circle; the renderer's mask grows by the reflection times the
    /// tail, `photoTailExtent`). The user, 2026-11-13: "When opening with expanded avatar, it's placed on top of the
    /// mirror, and top/bottom shadows", then "Opening profile from a photo is still wrong". The square takes a mask of its
    /// own (the fade under the sharp square, which fades out with the tail: (1 − t) + f·t, the prototype's plus-lighter
    /// sum), a copy of the top's dimming, and the strips; the reflection and the blur are the list's own, so they fly in
    /// the square already.
    private final class LentTail {
        let mask: CALayer
        let fade: CALayer
        /// Stands in for the fade until it is drawn: the square stays sharp.
        var fadeFallback: CALayer?
        let dimming: UIView
        /// The strips, carried in the square (both at the photo view's origin: their frame holds).
        let controls: UIView?

        init(mask: CALayer, fade: CALayer, fadeFallback: CALayer?, dimming: UIView, controls: UIView?) {
            self.mask = mask
            self.fade = fade
            self.fadeFallback = fadeFallback
            self.dimming = dimming
            self.controls = controls
        }
    }
    private var lentTail: LentTail?
    /// The width a fade is being drawn for.
    private var fadePendingWidth: CGFloat?

    /// A profile opened on its photo may lend the square before its fade is drawn (off the main thread): it fills in as
    /// it lands (`updateLentTail`), while the tail is still low, so the square flies sharp until then. `tailLayers` take
    /// the tail as their opacity (the list's blur among them), `shapeLayers` its complement; `extent`: how far the tail
    /// reaches below the square, in its points.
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

        var controls: UIView?
        if let view = self.listContainer?.controlsClippingOffsetNode.view, view.superview === self {
            controls = view
            view.removeFromSuperview()
            self.photoContentView.addSubview(view)
        }
        // Shown over every photo, as the page's own (`applyHeaderMotion`; a light one's too, the user, 2026-12-08).
        let dimming = ProfileTopDimmingView(frame: CGRect(x: 0.0, y: 0.0, width: width, height: ProfileTopDimmingView.height))
        dimming.isUserInteractionEnabled = false
        self.photoContentView.addSubview(dimming)
        CATransaction.commit()
        self.lentTail = LentTail(mask: mask, fade: fadeCopy, fadeFallback: fadeFallback, dimming: dimming, controls: controls)
        self.refreshFade()

        var tailLayers = [dimming.layer]
        if let blur = self.listContainer?.bottomShadowNode.layer {
            tailLayers.append(blur)
        }
        if let controls {
            tailLayers.append(controls.layer)
        }
        return (tailLayers, [shape], ProfilePhotoMetrics.reflectionHeight)
    }

    /// The fade landed: the lent square's mask takes it.
    private func updateLentTail() {
        guard let lent = self.lentTail else {
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let fade = self.fadeLayer.contents {
            lent.fade.contents = fade
            lent.fadeFallback?.removeFromSuperlayer()
            lent.fadeFallback = nil
        }
        CATransaction.commit()
    }

    /// The square is home again (the page puts it back right after): its own mask and the dimming's copy go, the strips go
    /// back on top of the page's photo.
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
        lent.dimming.removeFromSuperview()
        if let controls = lent.controls {
            controls.removeFromSuperview()
            self.addSubview(controls)
        }
        CATransaction.commit()
    }

    /// Per frame: the pose on the page (content coordinates are the screen's plus `scroll`). While a bake records it
    /// (plan 3), every pose is recorded at every vertex, the hidden ones too, so each key plays the whole motion.
    func apply(_ pose: ProfilePhotoPose, expand: CGFloat, scroll: CGFloat, writer: ProfileMotionWriter = ProfileMotionWriter(.apply)) {
        writer.hidden(self, !pose.isShown)
        writer.event {
            self.isAccessibilityElement = pose.isShown
            self.accessibilityTraits = .button
        }
        guard self.width > 0.0, pose.isShown || writer.isRecording else {
            return
        }
        let width = self.width
        let height = width + ProfilePhotoMetrics.reflectionHeight
        let scale = max(pose.photoRect.width / width, 0.0001)
        writer.transform(self, CGAffineTransform(scaleX: scale, y: scale))
        writer.center(self, CGPoint(x: pose.photoRect.minX + width * scale / 2.0, y: pose.photoRect.minY + scroll + height * scale / 2.0))

        let maskHeight = width + ProfilePhotoMetrics.reflectionHeight * pose.tail
        let path = profilePhotoMaskPath(size: CGSize(width: width, height: maskHeight), topRadius: pose.topRadius / scale, bottomRadius: pose.bottomRadius / scale)
        writer.path(self.shapeMaskLayer, path)
        writer.opacity(self.shapeMaskLayer, Float(1.0 - pose.tail))
        // Without a tail only the shape: the fade under it would thicken the circle's antialiased rim (dadceed838's review).
        writer.hidden(self.fadeLayer, pose.tail <= 0.0)
        var fadeOffset = CGAffineTransform(translationX: 0.0, y: -self.fadeLayer.frame.minY)
        writer.path(self.fadeShapeLayer, path.copy(using: &fadeOffset) ?? path)
        // The list's blur comes in with the tail, as v2's band did; while the chat's expansion has the square, its flight
        // sets it (`lendTail`'s tail layers).
        if self.lentTail == nil, let blur = self.listContainer?.bottomShadowNode.view {
            writer.alpha(blur, pose.tail)
        }

        if let controls = self.listContainer?.controlsContainerNode {
            if writer.isApplying {
                controls.alpha = pose.overPhoto
            } else {
                writer.opacity(controls.layer, Float(pose.overPhoto))
            }
        }
        writer.alpha(self.collapseOverlayView, self.collapsesFromLaterPage ? profileCollapseOverlayAlpha(expand: expand) : 0.0)
    }

    /// The current page's top lightness, per image (`currentPageTopLightness`).
    fileprivate var topLightness: (image: CGImage, value: TopLightness)?
}

extension ProfilePhotoView {
    /// What lies under the bar over the current page's photo (a white back button vanished on a white photo, so the bar
    /// adapts to what lies under it): whether the photo is light under the bar's
    /// keys (the back button's corner or the right one's, at the bar's row) and under the status bar. Sampled from a
    /// small copy of the photo, cached per image; dark until the photo has loaded.
    struct TopLightness: Equatable {
        var underKeys: Bool
        var underStatusBar: Bool
        /// The photo's mean colour (sRGB) where the titles lie on it when it is open: its bottom band, between the
        /// name's sides (`ProfilePageCore.titlesOverPhoto`).
        var bottomRed: CGFloat
        var bottomGreen: CGFloat
        var bottomBlue: CGFloat
    }

    func currentPageTopLightness() -> TopLightness {
        guard let image = self.currentPageContents() else {
            return TopLightness(underKeys: false, underStatusBar: false, bottomRed: 0.5, bottomGreen: 0.5, bottomBlue: 0.5)
        }
        if let cached = self.topLightness, cached.image === image {
            return cached.value
        }
        let value = ProfilePhotoView.topLightness(image)
        self.topLightness = (image, value)
        return value
    }

    /// The square photo at 40 × 40: the keys' capsules (44 pt at 16 pt from the sides, centred on the bar's row 86 pt
    /// down, of 402) and the status bar (its top 54 pt).
    private static func topLightness(_ image: CGImage) -> TopLightness {
        let side = 40
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return TopLightness(underKeys: false, underStatusBar: false, bottomRed: 0.5, bottomGreen: 0.5, bottomBlue: 0.5)
        }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0.0, y: 0.0, width: CGFloat(side), height: CGFloat(side)))
        // Rows from the top in the context's memory order (the first row is the image's top).
        func luminance(x0: CGFloat, x1: CGFloat, y0: CGFloat, y1: CGFloat) -> CGFloat {
            let cx0 = max(0, Int(x0 * CGFloat(side))), cx1 = min(side, max(cx0 + 1, Int(ceil(x1 * CGFloat(side)))))
            let cy0 = max(0, Int(y0 * CGFloat(side))), cy1 = min(side, max(cy0 + 1, Int(ceil(y1 * CGFloat(side)))))
            var sum: CGFloat = 0.0
            var count: CGFloat = 0.0
            for y in cy0 ..< cy1 {
                for x in cx0 ..< cx1 {
                    let i = (y * side + x) * 4
                    sum += 0.2126 * CGFloat(pixels[i]) / 255.0 + 0.7152 * CGFloat(pixels[i + 1]) / 255.0 + 0.0722 * CGFloat(pixels[i + 2]) / 255.0
                    count += 1.0
                }
            }
            return count > 0.0 ? sum / count : 0.0
        }
        let threshold: CGFloat = 0.62
        let rowTop: CGFloat = (86.0 - 22.0) / 402.0
        let rowBottom: CGFloat = (86.0 + 22.0) / 402.0
        let left = luminance(x0: 16.0 / 402.0, x1: 60.0 / 402.0, y0: rowTop, y1: rowBottom)
        let right = luminance(x0: 1.0 - 90.0 / 402.0, x1: 1.0 - 16.0 / 402.0, y0: rowTop, y1: rowBottom)
        let statusBar = luminance(x0: 0.0, x1: 1.0, y0: 0.0, y1: 54.0 / 402.0)
        // The bottom rows behind the titles: the name lies on them (11 pt above the bottom, blurred), the status on their
        // reflection; the last 8 %, 15…85 % across.
        var bottom: (r: CGFloat, g: CGFloat, b: CGFloat) = (0.0, 0.0, 0.0)
        var bottomCount: CGFloat = 0.0
        for y in Int(0.92 * CGFloat(side)) ..< side {
            for x in Int(0.15 * CGFloat(side)) ..< Int(0.85 * CGFloat(side)) {
                let i = (y * side + x) * 4
                bottom.r += CGFloat(pixels[i]) / 255.0
                bottom.g += CGFloat(pixels[i + 1]) / 255.0
                bottom.b += CGFloat(pixels[i + 2]) / 255.0
                bottomCount += 1.0
            }
        }
        bottomCount = max(bottomCount, 1.0)
        return TopLightness(underKeys: max(left, right) > threshold, underStatusBar: statusBar > threshold, bottomRed: bottom.r / bottomCount, bottomGreen: bottom.g / bottomCount, bottomBlue: bottom.b / bottomCount)
    }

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

    /// The fade (`ProfilePhotoTail.fade`), drawn off the main thread once per width.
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
