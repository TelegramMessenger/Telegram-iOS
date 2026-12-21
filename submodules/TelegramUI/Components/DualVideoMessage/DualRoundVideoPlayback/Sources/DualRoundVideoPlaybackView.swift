import Foundation
import UIKit
import QuartzCore
import CoreVideo
import DualRoundVideoModel
import UniversalMediaPlayer

/// One decoded frame of the side-by-side file, timed in the file's time.
public struct DualRoundVideoPlaybackFrame {
    public let pixelBuffer: CVPixelBuffer
    public let time: Double

    public init(pixelBuffer: CVPixelBuffer, time: Double) {
        self.pixelBuffer = pixelBuffer
        self.time = time
    }

    public init(_ frame: MediaPlayerFrameOutput.Frame) {
        self.init(pixelBuffer: frame.pixelBuffer, time: frame.presentationTime)
    }
}

/// Where the renderer takes its frames from (the player's frame output).
public protocol DualRoundVideoFrameSource: AnyObject {
    func frame(atOrBefore time: Double) -> DualRoundVideoPlaybackFrame?
}

/// Draws a layout with the pictures of one frame of the side-by-side file. Its bounds are the canvas (1.2× the circle),
/// transparent outside the shapes.
///
/// Each camera has an item layer: the item's canvas square at the main circle's size, placed at the item's centre and
/// scaled and stretched (the jelly) by its transform, so its mask (the item's outline), its rim map and its overlays
/// change only when the outline does. In it, the picture layer shows the camera's side of the frame (`contentsRect`),
/// the frame's IOSurface as contents (no copy; a pixel buffer as contents draws nothing on the simulator).
///
/// On iOS 26+ the picture sits in a warp container with the `displacementMap` filter: at rest its map bends the glass
/// rim (`DualRoundVideoRimWarp`), in a flip it bends each face over the sheet (`DualRoundVideoFlipLayers`), both faces
/// drawn at once, each cut to where it shows, at the nearest of the flip's steps (`DualRoundVideoFlipFaceCache`: a
/// step's faces are computed once, before the flip plays when `prepareFlips` was called, and the view holds them while
/// it lives). Before iOS 26 (or with
/// `TG_DUAL_ROUND_VIDEO_NO_WARP=1` in a DEBUG build) the rim is unbent and a flip is a rigid turn of the face up.
///
/// Everything is set in one transaction without actions, and no layer draws with Metal: the screen's compositor does
/// it all.
public final class DualRoundVideoPlaybackView: UIView {
    private final class Item {
        let layer = CALayer()
        let warp = CALayer()
        let map = CALayer()
        let picture = CALayer()
        let mask = CAShapeLayer()
        let glass = DualRoundVideoGlassOverlay()
        let darkness = CAGradientLayer()
        let gloss = CAGradientLayer()
        /// What the mask's path was built from.
        var maskKey: MaskKey?
        /// The outline the map holds while at rest (nil: a flip's map, or none yet).
        var rimShape: DualRoundVideoShapeProfile?
        var mapAmount: CGFloat = -1.0
        /// The flip face whose light the gradients show, and their bounds (nil: hidden).
        var lightKey: CGImage?
        var lightBounds: CGRect = .zero

        init(warp: Bool) {
            self.layer.allowsGroupOpacity = true
            self.picture.contentsGravity = .resize
            // (A new frame's picture is set outside any transaction: see `apply`.)
            self.picture.actions = ["contents": NSNull()]
            if warp, let filter = DualRoundVideoDisplacementMap.makeFilter(amount: 0.0) {
                self.map.name = DualRoundVideoDisplacementMap.mapLayerName
                self.map.zPosition = -1.0
                self.map.magnificationFilter = .linear
                self.warp.addSublayer(self.map)
                self.warp.filters = [filter]
            }
            self.warp.addSublayer(self.picture)
            self.layer.addSublayer(self.warp)
            for gradient in [self.darkness, self.gloss] {
                gradient.isHidden = true
                self.layer.addSublayer(gradient)
            }
            self.layer.addSublayer(self.glass.layer)
            self.layer.mask = self.mask
        }

        var hasWarp: Bool {
            return !(self.warp.filters ?? []).isEmpty
        }
    }

    private enum MaskKey: Equatable {
        case outline(DualRoundVideoShapeProfile, side: CGFloat)
        case face(front: Bool, DualRoundVideoShapeProfile, progress: CGFloat, direction: CGPoint, side: CGFloat)
    }

    private struct ShadowOutlineKey: Equatable {
        let onto: DualRoundVideoItemLayout
        let shape: DualRoundVideoShapeProfile
        let square: CGRect
        let size: CGSize
    }

    private struct FlipShadowKey: Equatable {
        let flip: DualRoundVideoStickerFlip
        let shape: DualRoundVideoShapeProfile
        let square: CGRect
        let size: CGSize
    }

    private struct Update {
        var layout: DualRoundVideoLayout
        var frame: DualRoundVideoPlaybackFrame?
        var frameLeft: DualCameraPosition?
        var heldFrame: DualRoundVideoPlaybackFrame?
        var heldFrameLeft: DualCameraPosition?
        var frameHasSecondary: Bool
    }

    /// What the last full apply drew besides the pictures. A new frame of the same layout at rest changes only the
    /// pictures: its items' geometry, masks, glass and order are set again for nothing (and committed with the frame).
    private struct Applied: Equatable {
        var layout: DualRoundVideoLayout
        var frameLeft: DualCameraPosition
        var heldFrameLeft: DualCameraPosition?
        var hasHeldFrame: Bool
        var frameHasSecondary: Bool
        var bounds: CGRect
    }
    private var applied: Applied?
    /// The cameras the last full apply drew from the held frame (the rest from the frame).
    private var drawsHeldFrame: Set<DualCameraPosition> = []
    /// Applies that set everything, not only the pictures (tests).
    private(set) var fullApplyCount = 0
    /// Transactions an apply opened of its own (tests).
    private(set) var transactionCount = 0

    private let geometry: DualRoundVideoFrameGeometry
    private let usesWarp: Bool
    /// The circle size whose flips `prepareFlips` has computed.
    private var preparedFlipSide: CGFloat?
    /// Those flips' faces, held so that they stay while this view may play them (in the flips' order).
    private(set) var preparedFlips: [DualRoundVideoFlipFaceCache.Preparation] = []
    /// Where those faces are (and where a flip is drawn from): the shared cache, or the one `prepareFlips` was given.
    private var flipFaceCache: DualRoundVideoFlipFaceCache = .shared
    /// What the PiP shadow's outline was built from.
    private var shadowOutlineKey: ShadowOutlineKey?
    /// How many times the PiP shadow's outline was built (tests: it is built once per layout, not per refresh).
    private(set) var shadowOutlineBuildCount = 0
    /// What the flip's shadow was last set from.
    private var flipShadowKey: FlipShadowKey?
    private var items: [DualCameraPosition: Item] = [:]
    let previewLayer = CALayer()
    private let previewMask = CAShapeLayer()
    let shadowLayer = CALayer()
    private let shadowMask = CAShapeLayer()
    private let shadowGradient = CAGradientLayer()
    /// The lifted sheet's shadow in a flip (with the warp), faded out before the round frame's edge.
    private let flipShadowLayer = CALayer()
    private let flipShadowCaster = CALayer()
    private let flipShadowFade = CAGradientLayer()

    /// The frames whose surfaces the layers show, kept so their pool cannot reuse a surface while it is on screen.
    private var shownFrame: DualRoundVideoPlaybackFrame?
    private var shownHeldFrame: DualRoundVideoPlaybackFrame?
    private var lastUpdate: Update?

    /// Shown until the first frame with known sides: the message drawn at its start (the canvas, flattened onto
    /// white), cut to the layout's outline.
    public var previewImage: UIImage? {
        didSet {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.previewLayer.contents = self.previewImage?.cgImage
            CATransaction.commit()
        }
    }

    /// Whether views made now bend the picture: iOS 26+, unless a DEBUG build was launched with
    /// `TG_DUAL_ROUND_VIDEO_NO_WARP=1`.
    static func warpAvailable() -> Bool {
        #if DEBUG
        if let value = getenv("TG_DUAL_ROUND_VIDEO_NO_WARP"), String(cString: value) == "1" {
            return false
        }
        #endif
        if #available(iOS 26.0, *) {
            return CALayer.displacementMap() != nil
        } else {
            return false
        }
    }

    public convenience init(geometry: DualRoundVideoFrameGeometry) {
        self.init(geometry: geometry, warp: Self.warpAvailable())
    }

    init(geometry: DualRoundVideoFrameGeometry, warp: Bool) {
        self.geometry = geometry
        self.usesWarp = warp
        super.init(frame: .zero)
        self.isUserInteractionEnabled = false

        self.previewLayer.contentsGravity = .resize
        self.previewLayer.mask = self.previewMask
        self.layer.addSublayer(self.previewLayer)

        self.shadowGradient.type = .radial
        self.shadowGradient.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.shadowGradient.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.shadowGradient.locations = [0.0, NSNumber(value: Double(DualRoundVideoLayout.shadowInnerRadius / DualRoundVideoLayout.shadowOuterRadius)), 1.0]
        self.shadowLayer.addSublayer(self.shadowGradient)
        self.shadowLayer.mask = self.shadowMask
        self.shadowLayer.isHidden = true

        self.flipShadowCaster.shadowColor = UIColor.black.cgColor
        self.flipShadowFade.type = .radial
        self.flipShadowFade.startPoint = CGPoint(x: 0.5, y: 0.5)
        self.flipShadowFade.endPoint = CGPoint(x: 1.0, y: 1.0)
        self.flipShadowFade.colors = [UIColor.white.cgColor, UIColor.white.cgColor, UIColor.white.withAlphaComponent(0.0).cgColor]
        self.flipShadowFade.locations = [0.0, 0.86, 1.0]
        self.flipShadowLayer.addSublayer(self.flipShadowCaster)
        self.flipShadowLayer.mask = self.flipShadowFade
        self.flipShadowLayer.isHidden = true

        for camera in DualCameraPosition.allCases {
            self.items[camera] = Item(warp: warp)
        }
        self.setOrder([.back, .front], between: nil, below: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        // Scrolled past and released: what it asked for and has not got yet goes undone.
        for preparation in self.preparedFlips {
            preparation.cancel()
        }
    }

    func itemLayer(of camera: DualCameraPosition) -> CALayer {
        return self.items[camera]!.layer
    }

    func pictureLayer(of camera: DualCameraPosition) -> CALayer {
        return self.items[camera]!.picture
    }

    func warpLayer(of camera: DualCameraPosition) -> CALayer {
        return self.items[camera]!.warp
    }

    /// Computes the faces of `flips` (each flip's outline and direction) at the view's size off the main thread, so that
    /// they play without computing any (`DualRoundVideoFlipFaceCache`), and holds them while the view lives (another
    /// size's go, and what is left of their computing with them; the view going cancels its own). Only with the warp,
    /// once per size; `completion` on the main thread when done or superseded (a new size cancelled the
    /// preparation: it fires then too, not only when the faces are ready).
    func prepareFlips(_ flips: [(shape: DualRoundVideoShapeProfile, direction: CGPoint)], cache: DualRoundVideoFlipFaceCache = .shared, completion: (() -> Void)? = nil) {
        let side = DualRoundVideoLayout.square(in: self.bounds).width
        guard self.usesWarp, !flips.isEmpty, side > 0.0, self.preparedFlipSide != side else {
            completion?()
            return
        }
        self.preparedFlipSide = side
        for preparation in self.preparedFlips {
            preparation.cancel()
        }
        self.flipFaceCache = cache
        let done = DispatchGroup()
        for _ in flips {
            done.enter()
        }
        // All at once: the first flip to play is ready first (and this view's flips before those of views prepared
        // earlier).
        self.preparedFlips = cache.prepare(side: side, flips: flips, eachDone: {
            done.leave()
        })
        done.notify(queue: .main, execute: {
            completion?()
        })
    }

    override public func layoutSubviews() {
        super.layoutSubviews()
        if let update = self.lastUpdate {
            self.apply(update)
        }
    }

    /// Draws `layout` with `frame`'s pictures: `frameLeft` is the camera on the frame's main side (its side track's),
    /// `heldFrame` the frame a flip's outgoing face may keep, `heldFrameLeft` the camera on its main side (its own side
    /// track's: the face keeps it only if that is the face). `frameHasSecondary` is false for a frame recorded while
    /// the other camera was off screen, whose secondary side is white (`pictureSources`). Without a frame or its sides,
    /// the preview.
    public func update(layout: DualRoundVideoLayout, frame: DualRoundVideoPlaybackFrame?, frameLeft: DualCameraPosition?, heldFrame: DualRoundVideoPlaybackFrame?, heldFrameLeft: DualCameraPosition?, frameHasSecondary: Bool = true) {
        let update = Update(layout: layout, frame: frame, frameLeft: frameLeft, heldFrame: heldFrame, heldFrameLeft: heldFrame == nil ? nil : heldFrameLeft, frameHasSecondary: frameHasSecondary)
        self.lastUpdate = update
        self.apply(update)
    }

    private func apply(_ update: Update) {
        let bounds = self.bounds
        let square = DualRoundVideoLayout.square(in: bounds)
        let layout = update.layout

        if let frame = update.frame, let frameLeft = update.frameLeft, square.width > 0.0, layout.stickerFlip == nil, Applied(layout: layout, frameLeft: frameLeft, heldFrameLeft: update.heldFrameLeft, hasHeldFrame: update.heldFrame != nil, frameHasSecondary: update.frameHasSecondary, bounds: bounds) == self.applied {
            // A new frame of the layout last drawn, at rest: only the pictures change. Their layers don't animate that,
            // so it goes in with whatever else the run loop commits: driven from a display link, nothing is around this,
            // and a transaction of its own was a commit to the render server per message per refresh (most of this
            // function's time on an iPhone XS).
            for camera in DualCameraPosition.allCases {
                let item = self.items[camera]!
                guard !item.layer.isHidden else {
                    continue
                }
                let pictureFrame = self.drawsHeldFrame.contains(camera) ? (update.heldFrame ?? frame) : frame
                let contents = Self.contents(of: pictureFrame.pixelBuffer)
                if (item.picture.contents as AnyObject?) !== contents {
                    item.picture.contents = contents
                }
            }
            self.shownFrame = frame
            self.shownHeldFrame = update.heldFrame
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.transactionCount += 1
        defer {
            CATransaction.commit()
        }

        guard let frame = update.frame, let frameLeft = update.frameLeft, square.width > 0.0 else {
            self.previewLayer.isHidden = false
            self.previewLayer.frame = bounds
            self.previewMask.frame = CGRect(origin: .zero, size: bounds.size)
            self.previewMask.path = layout.silhouette(in: square)
            for item in self.items.values {
                item.layer.isHidden = true
                item.picture.contents = nil
            }
            self.shadowLayer.isHidden = true
            self.flipShadowLayer.isHidden = true
            self.shownFrame = nil
            self.shownHeldFrame = nil
            self.applied = nil
            return
        }

        let applied = Applied(layout: layout, frameLeft: frameLeft, heldFrameLeft: update.heldFrameLeft, hasHeldFrame: update.heldFrame != nil, frameHasSecondary: update.frameHasSecondary, bounds: bounds)
        self.fullApplyCount += 1
        // (A flip's faces come from a cache filled off the main thread: drawn again in full on every refresh.)
        self.applied = layout.stickerFlip == nil ? applied : nil
        self.drawsHeldFrame = []
        self.previewLayer.isHidden = true

        let side = square.width
        let itemBounds = CGRect(x: 0.0, y: 0.0, width: side * DualRoundVideoLayout.canvasScale, height: side * DualRoundVideoLayout.canvasScale)
        let itemCenter = CGPoint(x: itemBounds.midX, y: itemBounds.midY)
        let sources = layout.pictureSources(frameLeft: frameLeft, heldFrameLeft: update.heldFrameLeft, frameHasSecondary: update.frameHasSecondary)
        // A flip bent by the warp is drawn at its nearest step (`DualRoundVideoFlipFaceCache`): faces, masks and shadow,
        // so that a step's faces, computed once, serve every refresh within it and every loop.
        let warpedStep = layout.stickerFlip.flatMap { flip -> Int? in
            return self.usesWarp ? DualRoundVideoFlipFaceCache.step(of: flip.progress) : nil
        }
        let warpedFlip = layout.stickerFlip.flatMap { flip -> DualRoundVideoStickerFlip? in
            guard let warpedStep else {
                return nil
            }
            return DualRoundVideoStickerFlip(oldFace: flip.oldFace, newFace: flip.newFace, progress: DualRoundVideoFlipFaceCache.progress(ofStep: warpedStep), direction: flip.direction)
        }

        for camera in DualCameraPosition.allCases {
            let item = self.items[camera]!
            guard let source = sources[camera] else {
                item.layer.isHidden = true
                continue
            }
            let placement: DualRoundVideoItemLayout
            let maskKey: MaskKey
            let glassShape: DualRoundVideoShapeProfile?
            let alpha: CGFloat
            var transform: CATransform3D?
            var light: DualRoundVideoFlipLayers.Light?
            // The face the light belongs to: the same face, the same light.
            var lightKey: CGImage?
            if let flip = layout.stickerFlip {
                // A flip draws both faces on the main circle, whatever the layout's items say.
                placement = DualRoundVideoLayout.mainItem
                glassShape = nil
                let isOld = camera == flip.oldFace
                if let warpedFlip, let warpedStep {
                    // Both faces at once, each bent over the sheet and cut to where it shows; the back (the new face)
                    // lies over the front where the curl covers the flat part.
                    maskKey = .face(front: isOld, layout.shape, progress: warpedFlip.progress, direction: flip.direction, side: side)
                    alpha = 1.0
                    transform = CATransform3DIdentity
                    if let face = self.flipFaceCache.face(front: isOld, side: side, shape: layout.shape, direction: flip.direction, step: warpedStep) {
                        if (item.map.contents as AnyObject?) !== face.map.image {
                            item.map.contents = face.map.image
                        }
                        item.rimShape = nil
                        self.setMapAmount(face.map.amount, item: item)
                        light = face.light
                        lightKey = face.map.image
                    }
                } else {
                    // Without the warp: a rigid turn about the axis across the flip direction, with perspective; the
                    // face up shows (the old one for the first half).
                    maskKey = .outline(layout.shape, side: side)
                    alpha = (isOld == (flip.progress < 0.5)) ? 1.0 : 0.0
                    transform = Self.rigidTurn(progress: flip.progress, isOld: isOld, direction: flip.direction, radius: side / 2.0)
                }
            } else {
                placement = layout[camera]
                let shape = DualRoundVideoLayout.itemShape(scale: placement.scale, shape: layout.shape)
                maskKey = .outline(shape, side: side)
                glassShape = shape
                alpha = placement.alpha
                if item.hasWarp {
                    if item.rimShape != shape {
                        item.rimShape = shape
                        item.map.contents = DualRoundVideoRimWarp.cachedMapImage(shape: shape)
                    }
                    self.setMapAmount(DualRoundVideoRimWarp.amount(radius: side / 2.0), item: item)
                }
            }
            // The silhouette's thresholds: a layer draws exactly when the silhouette counts its item.
            item.layer.isHidden = !(alpha > 0.005 && placement.scale > 0.005)
            item.layer.opacity = Float(alpha)
            item.layer.bounds = itemBounds
            item.layer.position = CGPoint(x: square.minX + placement.center.x * side, y: square.minY + placement.center.y * side)
            item.layer.transform = transform ?? CATransform3DMakeAffineTransform(DualRoundVideoLayout.affine(scale: placement.scale, stretch: placement.stretch))

            item.warp.frame = itemBounds
            item.map.frame = itemBounds
            item.picture.frame = itemBounds
            if source.frame == .held {
                self.drawsHeldFrame.insert(camera)
            }
            let pictureFrame = source.frame == .held ? (update.heldFrame ?? frame) : frame
            let contents = Self.contents(of: pictureFrame.pixelBuffer)
            if (item.picture.contents as AnyObject?) !== contents {
                item.picture.contents = contents
            }
            let contentsRect = self.geometry.contentsRect(of: source.side)
            if item.picture.contentsRect != contentsRect {
                item.picture.contentsRect = contentsRect
            }

            item.mask.frame = itemBounds
            if item.maskKey != maskKey {
                item.maskKey = maskKey
                item.mask.path = Self.maskPath(maskKey, center: itemCenter)
            }
            item.glass.update(shape: glassShape, bounds: itemBounds, radius: side / 2.0)
            Self.updateLight(light, key: lightKey, item: item, bounds: itemBounds)
        }
        self.shownFrame = frame
        self.shownHeldFrame = update.heldFrame

        if let flip = layout.stickerFlip {
            // The new face (the back) over the old one: it is nearer where they overlap. The shadow under both.
            let shadow = self.updateFlipShadow(flip: warpedFlip ?? flip, shape: layout.shape, square: square, warped: warpedFlip != nil)
            self.shadowLayer.isHidden = true
            self.setOrder([flip.oldFace, flip.newFace], between: nil, below: shadow ? self.flipShadowLayer : nil)
        } else {
            self.flipShadowLayer.isHidden = true
            let castShadow = layout.castShadow
            self.shadowLayer.isHidden = castShadow == nil
            self.setOrder(layout.orderedCameras, between: castShadow != nil ? self.shadowLayer : nil, below: nil)
            if let castShadow {
                self.updateShadow(castShadow, square: square, shape: layout.shape)
            }
        }
    }

    private func setMapAmount(_ amount: CGFloat, item: Item) {
        if item.mapAmount != amount {
            item.mapAmount = amount
            DualRoundVideoDisplacementMap.setAmount(amount, on: item.warp)
        }
    }

    /// A face of the rigid flip: turned by π·progress about the axis across the flip direction (the leading edge comes
    /// towards the viewer), the new face from −π/2 back to flat; `m34` = −1 / (distance · radius).
    static func rigidTurn(progress: CGFloat, isOld: Bool, direction: CGPoint, radius: CGFloat) -> CATransform3D {
        let length = max(0.0001, hypot(direction.x, direction.y))
        let along = CGPoint(x: direction.x / length, y: direction.y / length)
        var transform = CATransform3DIdentity
        transform.m34 = -1.0 / (DualRoundVideoStickerFlipGeometry.distance * max(radius, 1.0))
        let angle = CGFloat.pi * min(max(progress, 0.0), 1.0) - (isOld ? 0.0 : CGFloat.pi)
        return CATransform3DRotate(transform, angle, along.y, -along.x, 0.0)
    }

    /// `key`: the face the light belongs to; the gradients are set again only for another face or size.
    private static func updateLight(_ light: DualRoundVideoFlipLayers.Light?, key: CGImage?, item: Item, bounds: CGRect) {
        guard let light, let key, bounds.width > 0.0, bounds.height > 0.0 else {
            item.lightKey = nil
            item.darkness.isHidden = true
            item.gloss.isHidden = true
            return
        }
        if item.lightKey === key && item.lightBounds == bounds {
            return
        }
        item.lightKey = key
        item.lightBounds = bounds
        let start = CGPoint(x: light.from.x / bounds.width, y: light.from.y / bounds.height)
        let end = CGPoint(x: light.to.x / bounds.width, y: light.to.y / bounds.height)
        for (gradient, values, white) in [(item.darkness, light.darkness, CGFloat(0.0)), (item.gloss, light.gloss, CGFloat(1.0))] {
            gradient.isHidden = false
            gradient.frame = bounds
            gradient.startPoint = start
            gradient.endPoint = end
            gradient.colors = values.map { UIColor(white: white, alpha: $0).cgColor }
            gradient.locations = (0 ..< values.count).map { NSNumber(value: Double($0) / Double(max(values.count - 1, 1))) }
        }
    }

    /// The lifted sheet's soft shadow, after the compositor's: the sheet's silhouette darkened (0.3 · lift²), blurred
    /// and dropped a little down-right, faded out before the round frame's edge. Only with the warp. Returns whether it
    /// shows.
    private func updateFlipShadow(flip: DualRoundVideoStickerFlip, shape: DualRoundVideoShapeProfile, square: CGRect, warped: Bool) -> Bool {
        let lift = sin(CGFloat.pi * min(max(flip.progress, 0.0), 1.0))
        let strength = 0.3 * lift * lift
        guard warped, strength > 0.002 else {
            self.flipShadowLayer.isHidden = true
            return false
        }
        self.flipShadowLayer.isHidden = false
        // The silhouette only when the flip moved on a step (`flip` is the step's, below the warp).
        let key = FlipShadowKey(flip: flip, shape: shape, square: square, size: self.bounds.size)
        guard self.flipShadowKey != key else {
            return true
        }
        self.flipShadowKey = key
        let radius = square.width / 2.0
        let center = CGPoint(x: square.midX, y: square.midY)
        let path = CGMutablePath()
        for polygon in DualRoundVideoStickerFlipGeometry.silhouette(center: center, radius: radius, shape: shape, progress: flip.progress, direction: flip.direction) where polygon.count >= 3 {
            path.addLines(between: polygon)
            path.closeSubpath()
        }
        self.flipShadowLayer.frame = self.bounds
        self.flipShadowCaster.frame = self.bounds
        self.flipShadowCaster.shadowPath = path
        self.flipShadowCaster.shadowOpacity = Float(strength)
        // Core Image's blur takes a sigma, a layer's shadow a radius of about two sigmas.
        self.flipShadowCaster.shadowRadius = 2.0 * radius * (0.035 + 0.06 * lift)
        self.flipShadowCaster.shadowOffset = CGSize(width: radius * 0.04 * lift, height: radius * 0.07 * lift)
        self.flipShadowFade.frame = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2.0, height: radius * 2.0)
        return true
    }

    /// The preview at the bottom, then the cameras bottom to top, with a layer between them (the PiP's shadow) or
    /// below both (a flip's shadow).
    private func setOrder(_ order: [DualCameraPosition], between: CALayer?, below: CALayer?) {
        var layers: [CALayer] = [self.previewLayer]
        if let below {
            layers.append(below)
        }
        layers.append(self.items[order[0]]!.layer)
        if let between {
            layers.append(between)
        }
        layers.append(self.items[order[1]]!.layer)
        let current = self.layer.sublayers ?? []
        if current.count != layers.count || zip(current, layers).contains(where: { $0 !== $1 }) {
            for layer in layers {
                layer.removeFromSuperlayer()
            }
            for layer in [self.shadowLayer, self.flipShadowLayer] where !layers.contains(where: { $0 === layer }) {
                layer.removeFromSuperlayer()
            }
            for layer in layers {
                self.layer.addSublayer(layer)
            }
        }
    }

    /// The smaller circle's soft shadow (the compositor's constants), cut to the outline of the circle it falls on.
    private func updateShadow(_ castShadow: (from: DualRoundVideoItemLayout, onto: DualRoundVideoItemLayout, strength: CGFloat), square: CGRect, shape: DualRoundVideoShapeProfile) {
        let side = square.width
        let upper = castShadow.from
        let radius = upper.radius * side
        // The compositor's offset is downward (Core Image is y up, the view y down).
        let center = CGPoint(x: square.minX + upper.center.x * side, y: square.minY + upper.center.y * side + upper.scale * side * DualRoundVideoLayout.shadowOffset)
        let outer = radius * DualRoundVideoLayout.shadowOuterRadius
        self.shadowLayer.frame = self.bounds
        self.shadowGradient.frame = CGRect(x: center.x - outer, y: center.y - outer, width: outer * 2.0, height: outer * 2.0)
        let color = UIColor(white: 0.0, alpha: DualRoundVideoLayout.shadowOpacity * castShadow.strength).cgColor
        self.shadowGradient.colors = [color, color, UIColor(white: 0.0, alpha: 0.0).cgColor]

        let lower = castShadow.onto
        // The outline (360 points) only when what it is built from changed: at rest, never.
        let outlineKey = ShadowOutlineKey(onto: lower, shape: shape, square: square, size: self.bounds.size)
        guard self.shadowOutlineKey != outlineKey else {
            return
        }
        self.shadowOutlineKey = outlineKey
        let lowerShape = DualRoundVideoLayout.itemShape(scale: lower.scale, shape: shape)
        let transform = DualRoundVideoLayout.affine(scale: lower.scale, stretch: lower.stretch)
        let points = lowerShape.outlinePoints(center: .zero, radius: 0.5, offset: 0.0, angles: Self.outlineAngles).map { point -> CGPoint in
            let p = point.applying(transform)
            return CGPoint(x: square.minX + (lower.center.x + p.x) * side, y: square.minY + (lower.center.y + p.y) * side)
        }
        let path = CGMutablePath()
        path.addLines(between: points)
        path.closeSubpath()
        self.shadowOutlineBuildCount += 1
        self.shadowMask.frame = CGRect(origin: .zero, size: self.bounds.size)
        self.shadowMask.path = path
    }

    /// The angles `DualRoundVideoLayout.silhouette(in:)` samples an outline at, so the masks cover what it covers.
    private static let outlineAngles: [Double] = (0 ..< 360).map { 2.0 * Double.pi * Double($0) / 360.0 }

    private static func maskPath(_ key: MaskKey, center: CGPoint) -> CGPath {
        let path = CGMutablePath()
        switch key {
        case let .outline(shape, side):
            path.addLines(between: shape.outlinePoints(center: center, radius: side / 2.0, offset: 0.0, angles: self.outlineAngles))
            path.closeSubpath()
        case let .face(front, shape, progress, direction, side):
            let faces = DualRoundVideoStickerFlipGeometry.faces(center: center, radius: side / 2.0, shape: shape, progress: progress, direction: direction)
            for polygon in front ? faces.front : faces.back where polygon.count >= 3 {
                path.addLines(between: polygon)
                path.closeSubpath()
            }
        }
        return path
    }

    /// A frame's pixels as layer contents: its IOSurface (which the compositor draws as it is, YUV included).
    static func contents(of pixelBuffer: CVPixelBuffer) -> AnyObject {
        if let surface = CVPixelBufferGetIOSurface(pixelBuffer)?.takeUnretainedValue() {
            return surface
        }
        return pixelBuffer
    }
}
