import Foundation
import UIKit
import Display
import ComponentFlow
import MetalEngine
import CallVideoFilter
import SwiftSignalKit

private let shadowImage: UIImage? = {
    UIImage(named: "Call/VideoGradient")?.precomposed()
}()

/// The device orientation that UIKit defines as the same physical position as an interface
/// orientation. The two enums name the side the Home button ends up on from opposite points of
/// view, so `UIInterfaceOrientationLandscapeLeft == UIDeviceOrientationLandscapeRight` in
/// `UIOrientation.h`. Anything but the four screen-facing positions maps to portrait.
public func deviceOrientationMatching(_ interfaceOrientation: UIInterfaceOrientation) -> UIDeviceOrientation {
    switch interfaceOrientation {
    case .portrait, .unknown:
        return .portrait
    case .landscapeLeft:
        return .landscapeRight
    case .landscapeRight:
        return .landscapeLeft
    case .portraitUpsideDown:
        return .portraitUpsideDown
    @unknown default:
        return .portrait
    }
}

/// The inverse of `deviceOrientationMatching(_:)`. Face up, face down and unknown say nothing
/// about which way the screen faces and map to portrait.
public func interfaceOrientationMatching(_ deviceOrientation: UIDeviceOrientation) -> UIInterfaceOrientation {
    switch deviceOrientation {
    case .portrait, .faceUp, .faceDown, .unknown:
        return .portrait
    case .landscapeLeft:
        return .landscapeRight
    case .landscapeRight:
        return .landscapeLeft
    case .portraitUpsideDown:
        return .portraitUpsideDown
    @unknown default:
        return .portrait
    }
}

/// Quarter turns, clockwise on screen, that undo a device body held in `orientation`. Content
/// drawn on a surface fixed to a body turned counter-clockwise (device landscapeLeft, Home button
/// on the right) reads upright again after one clockwise quarter turn, which is a positive angle
/// in UIKit's flipped coordinates. This is the sign the pre-V2 call UI shipped with.
private func bodyQuarterTurns(_ orientation: UIDeviceOrientation) -> Int {
    switch orientation {
    case .landscapeLeft:
        return 1
    case .portraitUpsideDown:
        return 2
    case .landscapeRight:
        return 3
    case .portrait, .faceUp, .faceDown, .unknown:
        return 0
    @unknown default:
        return 0
    }
}

/// The interface orientation of a window, measured against the device body instead of its own screen: the interface
/// orientation whose device equivalent (`deviceOrientationMatching`) is the body position in which the window reads
/// upright. This is what `resolveCallVideoRotationAngle` takes as `interfaceOrientation`.
///
/// `screenPortrait` is the body position in which the screen's own portrait reads upright
/// (`DeviceMetrics.screenPortraitDeviceOrientation(size:)`). It is portrait wherever a screen's orientation and the
/// device's are measured from the same position, and the conversion returns `interfaceOrientation` unchanged there. On
/// iPhone Duo's inner screen it is landscape-left: that screen's portrait interface is the body in landscape-left.
public func callInterfaceOrientationInDeviceFrame(_ interfaceOrientation: UIInterfaceOrientation, screenPortrait: UIDeviceOrientation) -> UIInterfaceOrientation {
    var quarterTurns = bodyQuarterTurns(deviceOrientationMatching(interfaceOrientation)) + bodyQuarterTurns(screenPortrait)
    quarterTurns %= 4
    let bodyOrientation: UIDeviceOrientation
    switch quarterTurns {
    case 1:
        bodyOrientation = .landscapeLeft
    case 2:
        bodyOrientation = .portraitUpsideDown
    case 3:
        bodyOrientation = .landscapeRight
    default:
        bodyOrientation = .portrait
    }
    return interfaceOrientationMatching(bodyOrientation)
}

/// Resolves the on-screen rotation of a call video frame.
///
/// Two rotations can sit between a frame and the viewer, and every caller passes both:
///
/// - `interfaceOrientation` is how far UIKit turned the drawing surface away from the device
///   body. Every frame is drawn on that surface, so its rotation is undone for every frame. A
///   window's own interface orientation is measured against its screen, which is not the body on
///   every screen; callers convert it with `callInterfaceOrientationInDeviceFrame`.
/// - `deviceOrientation` is how far the body itself is turned away from gravity. A remote frame
///   carries the sender's gravity-relative rotation, so the body rotation is undone for it as
///   well. A local frame (`followsDeviceOrientation`) is body-relative already and reads upright
///   against gravity on a body-fixed surface, like a mirror, so it ignores the body rotation.
///
/// Where the interface follows the device (iPad, whose multitasking windows cannot be locked, and
/// every screen that is not orientation-locked) the two cancel and a remote frame is shown as
/// sent. Where it does not (the 1:1 call screen is portrait-locked on iPhone) the remote frame is
/// counter-rotated by the device orientation. A caller on a surface that rotates with the device
/// and does not track the device itself passes `deviceOrientationMatching(interfaceOrientation)`.
/// There is deliberately no default: a remote frame with a stale `.portrait` body on a rotated
/// surface would be turned a quarter turn the wrong way with no build error.
///
/// The result is snapped to the exact quarter-turn literals, because callers compare it with `==`
/// to decide whether to swap the frame's width and height.
public func resolveCallVideoRotationAngle(angle: Float, followsDeviceOrientation: Bool, interfaceOrientation: UIInterfaceOrientation, deviceOrientation: UIDeviceOrientation) -> Float {
    var quarterTurns = Int((angle / (Float.pi * 0.5)).rounded())
    quarterTurns -= bodyQuarterTurns(deviceOrientationMatching(interfaceOrientation))
    if !followsDeviceOrientation {
        quarterTurns += bodyQuarterTurns(deviceOrientation)
    }
    quarterTurns %= 4
    if quarterTurns < 0 {
        quarterTurns += 4
    }
    switch quarterTurns {
    case 1:
        return Float.pi * 0.5
    case 2:
        return Float.pi
    case 3:
        return Float.pi * 3.0 / 2.0
    default:
        return 0.0
    }
}

final class VideoContainerLayer: SimpleLayer {
    let contentsLayer: SimpleLayer
    
    override init() {
        self.contentsLayer = SimpleLayer()
        
        super.init()
        
        self.addSublayer(self.contentsLayer)
    }
    
    override init(layer: Any) {
        self.contentsLayer = SimpleLayer()
        
        super.init(layer: layer)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    func update(size: CGSize, transition: ComponentTransition) {
        transition.setFrame(layer: self.contentsLayer, frame: CGRect(origin: CGPoint(), size: size))
    }
}

final class VideoContainerView: HighlightTrackingButton {
    enum Key {
        case background
        case foreground
    }
    
    private struct Params: Equatable {
        var size: CGSize
        var insets: UIEdgeInsets
        var interfaceOrientation: UIInterfaceOrientation
        var deviceOrientation: UIDeviceOrientation
        var cornerRadius: CGFloat
        var controlsHidden: Bool
        var isMinimized: Bool
        var isAnimatedOut: Bool
        var isMinimizedCentered: Bool
        var isPaused: Bool
        var pausedTitle: String
        
        init(size: CGSize, insets: UIEdgeInsets, interfaceOrientation: UIInterfaceOrientation, deviceOrientation: UIDeviceOrientation, cornerRadius: CGFloat, controlsHidden: Bool, isMinimized: Bool, isAnimatedOut: Bool, isMinimizedCentered: Bool, isPaused: Bool, pausedTitle: String) {
            self.size = size
            self.insets = insets
            self.interfaceOrientation = interfaceOrientation
            self.deviceOrientation = deviceOrientation
            self.cornerRadius = cornerRadius
            self.controlsHidden = controlsHidden
            self.isMinimized = isMinimized
            self.isAnimatedOut = isAnimatedOut
            self.isMinimizedCentered = isMinimizedCentered
            self.isPaused = isPaused
            self.pausedTitle = pausedTitle
        }
    }
    
    struct VideoMetrics: Equatable {
        var resolution: CGSize
        var rotationAngle: Float
        var followsDeviceOrientation: Bool
        var sourceId: Int
        
        init(resolution: CGSize, rotationAngle: Float, followsDeviceOrientation: Bool, sourceId: Int) {
            self.resolution = resolution
            self.rotationAngle = rotationAngle
            self.followsDeviceOrientation = followsDeviceOrientation
            self.sourceId = sourceId
        }
    }
    
    private final class FlipAnimationInfo {
        let isForward: Bool
        let previousRotationAngle: Float
        let followsDeviceOrientation: Bool
        
        init(isForward: Bool, previousRotationAngle: Float, followsDeviceOrientation: Bool) {
            self.isForward = isForward
            self.previousRotationAngle = previousRotationAngle
            self.followsDeviceOrientation = followsDeviceOrientation
        }
    }
    
    private final class DisappearingVideo {
        let flipAnimationInfo: FlipAnimationInfo?
        let videoLayer: PrivateCallVideoLayer
        let videoMetrics: VideoMetrics
        var isAlphaAnimationInitiated: Bool = false
        
        init(flipAnimationInfo: FlipAnimationInfo?, videoLayer: PrivateCallVideoLayer, videoMetrics: VideoMetrics) {
            self.flipAnimationInfo = flipAnimationInfo
            self.videoLayer = videoLayer
            self.videoMetrics = videoMetrics
        }
    }
    
    private enum MinimizedPosition: CaseIterable {
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight
    }
    
    let key: Key
    /// How the video is filtered (PrivateCallScreen's state); live.
    var videoFilter: CallVideoFilterSettings = .off {
        didSet {
            if self.videoFilter != oldValue {
                self.videoLayer.filterSettings = self.videoFilter
            }
        }
    }
    /// The other party's video (not this phone's camera): full screen, it is the call's main video.
    var isRemoteVideo: Bool = false
    /// The call screen is closed to its Picture in Picture window in the app (the video is hidden).
    var isPictureInPictureActive: Bool = false {
        didSet {
            self.videoLayer.isPictureInPictureActive = self.isPictureInPictureActive
        }
    }
    /// The video layer's filter, for the debug overlay.
    var videoDebugLine: String? {
        return self.videoLayer.debugLine
    }
    
    let videoContainerLayer: VideoContainerLayer
    var videoContainerLayerTaken: Bool = false
    
    private var videoLayer: PrivateCallVideoLayer
    private var disappearingVideoLayer: DisappearingVideo?
    
    var currentVideoOutput: VideoSource.Output? {
        return self.videoLayer.video
    }
    
    let blurredContainerLayer: SimpleLayer
    
    private var pauseState = PrivateCallVideoPauseState()
    /// What the last `update` was given; a container going away keeps it while it animates out.
    var isPaused: Bool {
        return self.params?.isPaused ?? false
    }
    private var pausedOverlayLayer: VideoPausedOverlayLayer?
    /// A video layer made by a source switch that has had no frame yet: a paused video moved here blurs at once rather
    /// than showing its stale frame sharp first.
    private var videoLayerIsNew: Bool = false
    
    private let shadowContainer: SimpleLayer
    private let topShadowLayer: SimpleLayer
    private let bottomShadowLayer: SimpleLayer
    
    private var params: Params?
    private var videoMetrics: VideoMetrics?
    private var appliedVideoMetrics: VideoMetrics?
    private var panRecognizer: UIPanGestureRecognizer?
    
    private var highlightedState: Bool = false
    
    private(set) var isFillingBounds: Bool = false
    
    private var minimizedPosition: MinimizedPosition = .bottomRight
    private var initialDragPosition: CGPoint?
    private var dragPosition: CGPoint?
    private var dragVelocity: CGPoint = CGPoint()
    private var dragPositionAnimatorLink: SharedDisplayLinkDriver.Link?
    
    private var pinch: PrivateCallVideoPinch?
    /// The video layer a pinch zooms; a source switch replaces it and ends the pinch.
    private weak var pinchVideoLayer: PrivateCallVideoLayer?
    /// The full-screen video's size on screen, centered in the container: what a zoom pans within.
    private var fullScreenVideoSize: CGSize?
    private var zoomHapticFeedback: HapticFeedback?
    
    private var videoOnUpdatedListener: Disposable?
    var video: VideoSource? {
        didSet {
            if self.video !== oldValue {
                self.videoOnUpdatedListener?.dispose()
                
                self.videoOnUpdatedListener = self.video?.addOnUpdated { [weak self] in
                    guard let self else {
                        return
                    }
                    self.videoLayerIsNew = false
                    var pauseEnded = false
                    if self.pauseState.isDisplayedAsPaused {
                        self.pauseState.frameReceived()
                        pauseEnded = !self.pauseState.isDisplayedAsPaused
                    }
                    var videoMetrics: VideoMetrics?
                    if let currentOutput = self.video?.currentOutput {
                        if let previousVideo = self.videoLayer.video, previousVideo.sourceId != currentOutput.sourceId {
                            self.initiateVideoSourceSwitch(flipAnimationInfo: FlipAnimationInfo(isForward: previousVideo.sourceId < currentOutput.sourceId, previousRotationAngle: previousVideo.rotationAngle, followsDeviceOrientation: previousVideo.followsDeviceOrientation))
                        }
                        
                        self.videoLayer.video = currentOutput
                        videoMetrics = VideoMetrics(resolution: currentOutput.resolution, rotationAngle: currentOutput.rotationAngle, followsDeviceOrientation: currentOutput.followsDeviceOrientation, sourceId: currentOutput.sourceId)
                    } else {
                        self.videoLayer.video = nil
                    }
                    self.videoLayer.setNeedsUpdate()
                    
                    if self.videoMetrics != videoMetrics || pauseEnded {
                        self.videoMetrics = videoMetrics
                        self.update(transition: .easeInOut(duration: 0.2))
                    }
                }
                
                // Another video in this container: its pause comes with the next `update`.
                self.pauseState = PrivateCallVideoPauseState()
                
                if oldValue != nil {
                    self.initiateVideoSourceSwitch(flipAnimationInfo: nil)
                }
                
                var videoMetrics: VideoMetrics?
                if let currentOutput = self.video?.currentOutput {
                    self.videoLayer.video = currentOutput
                    videoMetrics = VideoMetrics(resolution: currentOutput.resolution, rotationAngle: currentOutput.rotationAngle, followsDeviceOrientation: currentOutput.followsDeviceOrientation, sourceId: currentOutput.sourceId)
                } else {
                    self.videoLayer.video = nil
                }
                self.videoLayer.setNeedsUpdate()
                
                if self.videoMetrics != videoMetrics || oldValue != nil {
                    self.videoMetrics = videoMetrics
                    self.update(transition: .easeInOut(duration: 0.2))
                }
            }
        }
    }
    
    var pressAction: (() -> Void)?
    
    init(key: Key) {
        self.key = key
        
        self.videoContainerLayer = VideoContainerLayer()
        self.videoContainerLayer.backgroundColor = nil
        self.videoContainerLayer.isOpaque = false
        self.videoContainerLayer.contentsLayer.backgroundColor = nil
        self.videoContainerLayer.contentsLayer.isOpaque = false
        if #available(iOS 13.0, *) {
            self.videoContainerLayer.contentsLayer.cornerCurve = .circular
        }
        
        self.videoLayer = PrivateCallVideoLayer()
        self.videoLayer.masksToBounds = true
        self.videoLayer.isDoubleSided = false
        if #available(iOS 13.0, *) {
            self.videoLayer.cornerCurve = .circular
        }
        
        self.blurredContainerLayer = SimpleLayer()
        
        self.shadowContainer = SimpleLayer()
        self.topShadowLayer = SimpleLayer()
        self.topShadowLayer.transform = CATransform3DMakeScale(1.0, -1.0, 1.0)
        self.bottomShadowLayer = SimpleLayer()
        
        super.init(frame: CGRect())
        
        self.videoContainerLayer.contentsLayer.addSublayer(self.videoLayer)
        self.layer.addSublayer(self.videoContainerLayer)
        self.blurredContainerLayer.addSublayer(self.videoLayer.blurredLayer)
        
        self.topShadowLayer.contents = shadowImage?.cgImage
        self.bottomShadowLayer.contents = shadowImage?.cgImage
        self.shadowContainer.addSublayer(self.topShadowLayer)
        self.shadowContainer.addSublayer(self.bottomShadowLayer)
        self.layer.addSublayer(self.shadowContainer)
        
        self.highligthedChanged = { [weak self] highlighted in
            guard let self, let params = self.params, !self.videoContainerLayer.bounds.isEmpty, !self.videoContainerLayerTaken else {
                return
            }
            var highlightedState = false
            if highlighted {
                if params.isMinimized {
                    highlightedState = true
                }
            } else {
                highlightedState = false
            }
            
            if self.highlightedState == highlightedState {
                return
            }
            self.highlightedState = highlightedState
            
            let measurementSide = min(self.videoContainerLayer.bounds.width, self.videoContainerLayer.bounds.height)
            let topScale: CGFloat = (measurementSide - 8.0) / measurementSide
            let maxScale: CGFloat = (measurementSide + 2.0) / measurementSide
            
            if highlightedState {
                self.videoContainerLayer.removeAnimation(forKey: "sublayerTransform")
                let transition = ComponentTransition(animation: .curve(duration: 0.15, curve: .easeInOut))
                transition.setSublayerTransform(layer: self.videoContainerLayer, transform: CATransform3DMakeScale(topScale, topScale, 1.0))
            } else {
                let t = self.videoContainerLayer.presentation()?.sublayerTransform ?? self.videoContainerLayer.sublayerTransform
                let currentScale = sqrt((t.m11 * t.m11) + (t.m12 * t.m12) + (t.m13 * t.m13))
                
                let transition = ComponentTransition(animation: .none)
                transition.setSublayerTransform(layer: self.videoContainerLayer, transform: CATransform3DIdentity)
                
                self.videoContainerLayer.animateSublayerScale(from: currentScale, to: maxScale, duration: 0.13, timingFunction: CAMediaTimingFunctionName.easeOut.rawValue, removeOnCompletion: false, completion: { [weak self] completed in
                    guard let self, completed else {
                        return
                    }
                    
                    self.videoContainerLayer.animateSublayerScale(from: maxScale, to: 1.0, duration: 0.1, timingFunction: CAMediaTimingFunctionName.easeIn.rawValue)
                })
            }
        }
        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        
        let panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:)))
        self.panRecognizer = panRecognizer
        self.addGestureRecognizer(panRecognizer)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let params = self.params else {
            return nil
        }
        if params.isMinimized {
            let videoContainerPoint = self.layer.convert(point, to: self.videoContainerLayer)
            if self.videoContainerLayer.bounds.contains(videoContainerPoint) {
                return self
            } else {
                return nil
            }
        } else {
            return nil
        }
    }
    
    @objc private func pressed() {
        self.pressAction?()
    }
    
    @objc private func panGesture(_ recognizer: UIPanGestureRecognizer) {
        if self.videoContainerLayerTaken {
            return
        }
        
        switch recognizer.state {
        case .began, .changed:
            self.dragVelocity = CGPoint()
            if let dragPositionAnimatorLink = self.dragPositionAnimatorLink {
                self.dragPositionAnimatorLink = nil
                dragPositionAnimatorLink.invalidate()
            }
            let translation = recognizer.translation(in: self)
            
            let initialDragPosition: CGPoint
            if let current = self.initialDragPosition {
                initialDragPosition = current
            } else {
                initialDragPosition = self.videoContainerLayer.position
                self.initialDragPosition = initialDragPosition
            }
            self.dragPosition = initialDragPosition.offsetBy(dx: translation.x, dy: translation.y)
            self.update(transition: .immediate)
        case .ended, .cancelled:
            self.initialDragPosition = nil
            self.dragVelocity = recognizer.velocity(in: self)
            
            if let params = self.params, let dragPosition = self.dragPosition {
                let endPosition = CGPoint(
                    x: dragPosition.x - self.dragVelocity.x / (1000.0 * log(0.99)),
                    y: dragPosition.y - self.dragVelocity.y / (1000.0 * log(0.99))
                )
                
                var minCornerDistance: (corner: MinimizedPosition, distance: CGFloat)?
                for corner in MinimizedPosition.allCases {
                    let cornerPosition: CGPoint
                    switch corner {
                    case .topLeft:
                        cornerPosition = CGPoint(x: params.insets.left, y: params.insets.top)
                    case .topRight:
                        cornerPosition = CGPoint(x: params.size.width - params.insets.right, y: params.insets.top)
                    case .bottomLeft:
                        cornerPosition = CGPoint(x: params.insets.left, y: params.size.height - params.insets.bottom)
                    case .bottomRight:
                        cornerPosition = CGPoint(x: params.size.width - params.insets.right, y: params.size.height - params.insets.bottom)
                    }
                    
                    let distance = CGPoint(x: endPosition.x - cornerPosition.x, y: endPosition.y - cornerPosition.y)
                    let scalarDistance = sqrt(distance.x * distance.x + distance.y * distance.y)
                    if let (_, minDistance) = minCornerDistance {
                        if scalarDistance < minDistance {
                            minCornerDistance = (corner, scalarDistance)
                        }
                    } else {
                        minCornerDistance = (corner, scalarDistance)
                    }
                }
                if let minCornerDistance {
                    self.minimizedPosition = minCornerDistance.corner
                }
            }
            
            self.dragPositionAnimatorLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] deltaTime in
                guard let self else {
                    return
                }
                self.updateDragPositionAnimation(deltaTime: deltaTime)
            })
        default:
            break
        }
    }
    
    private func updateVelocityUsingSpring(currentVelocity: CGPoint, currentPosition: CGPoint, attractor: CGPoint, springConstant: CGFloat, damping: CGFloat, deltaTime: CGFloat) -> CGPoint {
        let displacement = CGPoint(x: attractor.x - currentPosition.x, y: attractor.y - currentPosition.y)
        let springForce = CGPoint(x: -springConstant * displacement.x, y: -springConstant * displacement.y)
        var newVelocity = CGPoint(x: currentVelocity.x + springForce.x * deltaTime, y: currentVelocity.y + springForce.y * deltaTime)
        newVelocity = CGPoint(x: newVelocity.x * exp(-damping * deltaTime), y: newVelocity.y * exp(-damping * deltaTime))
        return newVelocity
    }
    
    private func updateDragPositionAnimation(deltaTime: Double) {
        guard let params = self.params, let videoMetrics = self.videoMetrics else {
            self.dragPosition = nil
            self.dragPositionAnimatorLink = nil
            return
        }
        if !params.isMinimized {
            self.dragPosition = nil
            self.dragPositionAnimatorLink = nil
            return
        }
        guard var dragPosition = self.dragPosition else {
            self.dragPosition = nil
            self.dragPositionAnimatorLink = nil
            return
        }
        let videoLayout = self.calculateMinimizedLayout(params: params, videoMetrics: videoMetrics, resolvedRotationAngle: resolveCallVideoRotationAngle(angle: videoMetrics.rotationAngle, followsDeviceOrientation: videoMetrics.followsDeviceOrientation, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation), applyDragPosition: false)
        let targetPosition = videoLayout.rotatedVideoFrame.center
        
        self.dragVelocity = self.updateVelocityUsingSpring(
            currentVelocity: self.dragVelocity,
            currentPosition: dragPosition,
            attractor: targetPosition,
            springConstant: -130.0,
            damping: 17.0,
            deltaTime: CGFloat(deltaTime)
        )
        
        if sqrt(self.dragVelocity.x * self.dragVelocity.x + self.dragVelocity.y * self.dragVelocity.y) <= 0.1 {
            self.dragVelocity = CGPoint()
            self.dragPosition = nil
            self.dragPositionAnimatorLink = nil
        } else {
            dragPosition.x += self.dragVelocity.x * CGFloat(deltaTime)
            dragPosition.y += self.dragVelocity.y * CGFloat(deltaTime)
            
            self.dragPosition = dragPosition
        }
        
        self.update(transition: .immediate)
    }
    
    /// A pinch can zoom the video only while it fills the container: not minimized, not animating to or from the
    /// avatar, not taken by a group call (`takeIncomingVideoLayer`), and not shown as paused on the sender's side,
    /// whose "Video is paused" overlay sits in the zoomed layer: while paused, and after a resume until its first frame
    /// (`PrivateCallVideoPauseState`). A video that pauses mid-pinch ends the pinch (`update`).
    var isZoomable: Bool {
        guard let params = self.params, self.videoMetrics != nil, self.fullScreenVideoSize != nil, !self.videoContainerLayerTaken else {
            return false
        }
        return !params.isMinimized && !params.isAnimatedOut && !params.isPaused && !self.pauseState.isDisplayedAsPaused
    }
    
    /// - Parameters:
    ///   - location: the pinch's location in this view.
    func beginZoom(location: CGPoint, numberOfTouches: Int) -> Bool {
        if !self.isZoomable {
            return false
        }
        self.pinch = PrivateCallVideoPinch(location: location, numberOfTouches: numberOfTouches)
        self.pinchVideoLayer = self.videoLayer
        // A spring back from the previous pinch would otherwise keep running over this one's transforms.
        self.removeZoomAnimations()
        return true
    }
    
    /// Returns false once the pinch has ended here (the video swapped or the layout changed): the caller cancels it.
    func updateZoom(scale: CGFloat, location: CGPoint, numberOfTouches: Int) -> Bool {
        guard var pinch = self.pinch, let params = self.params, let fullScreenVideoSize = self.fullScreenVideoSize else {
            return false
        }
        // Taken by a group call without an update of its own.
        if !self.isZoomable {
            self.resetZoom()
            return false
        }
        pinch.update(location: location, numberOfTouches: numberOfTouches)
        self.pinch = pinch
        let zoom = PrivateCallVideoZoom(gestureScale: scale, pinchLocation: pinch.pinchLocation, translation: pinch.translation, containerSize: params.size, contentSize: fullScreenVideoSize)
        self.applyZoomTransform(zoom.transform, transition: .immediate)
        return true
    }
    
    /// The fingers lifted: the video springs back, as a group call's does (`PinchController`).
    func endZoom() {
        guard self.pinch != nil else {
            return
        }
        self.pinch = nil
        self.pinchVideoLayer = nil
        
        if self.zoomHapticFeedback == nil {
            self.zoomHapticFeedback = HapticFeedback()
        }
        self.zoomHapticFeedback?.impact(.light)
        self.applyZoomTransform(CATransform3DIdentity, transition: .spring(duration: 0.4))
    }
    
    /// Ends a pinch at once, without the spring back (and stops one still running).
    func resetZoom() {
        self.pinch = nil
        self.pinchVideoLayer = nil
        self.removeZoomAnimations()
        self.applyZoomTransform(CATransform3DIdentity, transition: .immediate)
    }
    
    private func removeZoomAnimations() {
        self.videoContainerLayer.contentsLayer.removeAnimation(forKey: "sublayerTransform")
        self.blurredContainerLayer.removeAnimation(forKey: "sublayerTransform")
    }
    
    /// Zooms the video, and its blurred copy behind the controls, about the container's center.
    private func applyZoomTransform(_ transform: CATransform3D, transition: ComponentTransition) {
        transition.setSublayerTransform(layer: self.videoContainerLayer.contentsLayer, transform: transform)
        // Zoomed, the blurred copy would reach past the container: on the half-folded screen, below the fold, under the
        // controls there.
        if !CATransform3DIsIdentity(transform) {
            self.blurredContainerLayer.masksToBounds = true
        }
        transition.setSublayerTransform(layer: self.blurredContainerLayer, transform: transform, completion: { [weak self] _ in
            guard let self, self.pinch == nil else {
                return
            }
            self.blurredContainerLayer.masksToBounds = false
        })
    }
    
    private func initiateVideoSourceSwitch(flipAnimationInfo: FlipAnimationInfo?) {
        guard let videoMetrics = self.videoMetrics else {
            return
        }
        if let disappearingVideoLayer = self.disappearingVideoLayer {
            disappearingVideoLayer.videoLayer.removeFromSuperlayer()
            disappearingVideoLayer.videoLayer.blurredLayer.removeFromSuperlayer()
        }
        let previousVideoLayer = self.videoLayer
        self.disappearingVideoLayer = DisappearingVideo(flipAnimationInfo: flipAnimationInfo, videoLayer: self.videoLayer, videoMetrics: videoMetrics)
        
        self.videoLayer = PrivateCallVideoLayer()
        self.videoLayer.filterSettings = self.videoFilter
        self.videoLayer.opacity = previousVideoLayer.opacity
        self.videoLayer.masksToBounds = true
        self.videoLayer.isDoubleSided = false
        if #available(iOS 13.0, *) {
            self.videoLayer.cornerCurve = .circular
        }
        self.videoLayer.cornerRadius = previousVideoLayer.cornerRadius
        self.videoLayer.blurredLayer.opacity = previousVideoLayer.blurredLayer.opacity
        
        self.videoLayerIsNew = true
        if let pausedOverlayLayer = self.pausedOverlayLayer {
            self.videoContainerLayer.contentsLayer.insertSublayer(self.videoLayer, below: pausedOverlayLayer)
        } else {
            self.videoContainerLayer.contentsLayer.addSublayer(self.videoLayer)
        }
        self.blurredContainerLayer.addSublayer(self.videoLayer.blurredLayer)
        
        self.dragPosition = nil
        self.dragPositionAnimatorLink = nil
    }
    
    /// Blurs the video and shows the paused overlay over it while `pauseState` says so.
    private func updatePausedState(params: Params, contentsSize: CGSize, cornerRadius: CGFloat, transition: ComponentTransition) {
        let isDisplayedAsPaused = self.pauseState.isDisplayedAsPaused
        
        let blurRadius: CGFloat = isDisplayedAsPaused ? (params.isMinimized ? 10.0 : 30.0) : 0.0
        self.updateVideoBlur(radius: blurRadius, transition: (self.videoLayerIsNew && blurRadius > 0.0) ? .immediate : transition)
        if blurRadius > 0.0 {
            self.videoLayerIsNew = false
        }
        
        if isDisplayedAsPaused {
            let pausedOverlayLayer: VideoPausedOverlayLayer
            var overlayTransition = transition
            if let current = self.pausedOverlayLayer {
                pausedOverlayLayer = current
            } else {
                overlayTransition = .immediate
                pausedOverlayLayer = VideoPausedOverlayLayer()
                pausedOverlayLayer.opacity = 0.0
                self.pausedOverlayLayer = pausedOverlayLayer
                self.videoContainerLayer.contentsLayer.addSublayer(pausedOverlayLayer)
            }
            overlayTransition.setFrame(layer: pausedOverlayLayer, frame: CGRect(origin: CGPoint(), size: contentsSize))
            pausedOverlayLayer.update(size: contentsSize, cornerRadius: cornerRadius, title: params.pausedTitle, isCompact: params.isMinimized, transition: overlayTransition)
            transition.setAlpha(layer: pausedOverlayLayer, alpha: 1.0)
        } else if let pausedOverlayLayer = self.pausedOverlayLayer {
            self.pausedOverlayLayer = nil
            transition.setAlpha(layer: pausedOverlayLayer, alpha: 0.0, completion: { [weak pausedOverlayLayer] _ in
                pausedOverlayLayer?.removeFromSuperlayer()
            })
        }
    }
    
    /// `ComponentTransition.setBlur` with `inputNormalizeEdges`, and a fade-out that leaves a blur set since in place.
    private func updateVideoBlur(radius: CGFloat, transition: ComponentTransition) {
        let layer = self.videoLayer
        var currentRadius: CGFloat = 0.0
        if let filters = layer.filters {
            for filter in filters {
                if let filter = filter as? NSObject, filter.description.contains("gaussianBlur") {
                    currentRadius = filter.value(forKey: "inputRadius") as? CGFloat ?? 0.0
                }
            }
        }
        if currentRadius == radius {
            return
        }
        
        if radius <= 0.0, case .none = transition.animation {
            layer.filters = nil
            return
        }
        guard let blurFilter = CALayer.blur() else {
            return
        }
        blurFilter.setValue(radius as NSNumber, forKey: "inputRadius")
        // Without it the blur fades the picture out towards its edges.
        blurFilter.setValue(true as NSNumber, forKey: "inputNormalizeEdges")
        layer.filters = [blurFilter]
        
        if case let .curve(duration, curve) = transition.animation {
            layer.animate(from: currentRadius as NSNumber, to: radius as NSNumber, keyPath: "filters.gaussianBlur.inputRadius", duration: duration, delay: 0.0, curve: curve, removeOnCompletion: true, additive: false, completion: { [weak layer] _ in
                // A blur set since (the video paused again) stays.
                guard let layer, radius <= 0.0, let filters = layer.filters, filters.contains(where: { ($0 as? NSObject) === blurFilter }) else {
                    return
                }
                layer.filters = nil
            })
        }
    }
    
    private func update(transition: ComponentTransition) {
        guard let params = self.params else {
            return
        }
        self.update(previousParams: params, params: params, transition: transition)
    }
    
    /// - Parameters:
    ///   - isMinimizedCentered: the minimized video sits at the center of the area `insets` leave and cannot be
    ///     dragged to a corner (the half-folded screen's lower half).
    ///   - isPaused: the video is paused on the sender's side: its last frame is blurred, with `pausedTitle` over it,
    ///     until the first frame after it resumes (`PrivateCallVideoPauseState`).
    func update(size: CGSize, insets: UIEdgeInsets, interfaceOrientation: UIInterfaceOrientation, deviceOrientation: UIDeviceOrientation, cornerRadius: CGFloat, controlsHidden: Bool, isMinimized: Bool, isAnimatedOut: Bool, isMinimizedCentered: Bool, isPaused: Bool, pausedTitle: String, transition: ComponentTransition) {
        let wasDisplayedAsPaused = self.pauseState.isDisplayedAsPaused
        self.pauseState.update(isPaused: isPaused)
        
        let params = Params(size: size, insets: insets, interfaceOrientation: interfaceOrientation, deviceOrientation: deviceOrientation, cornerRadius: cornerRadius, controlsHidden: controlsHidden, isMinimized: isMinimized, isAnimatedOut: isAnimatedOut, isMinimizedCentered: isMinimizedCentered, isPaused: isPaused, pausedTitle: pausedTitle)
        if self.params == params && self.pauseState.isDisplayedAsPaused == wasDisplayedAsPaused {
            return
        }
        
        let previousParams = self.params
        self.params = params
        
        self.panRecognizer?.isEnabled = !params.isMinimizedCentered
        if let previousParams, previousParams.controlsHidden != params.controlsHidden || previousParams.isMinimizedCentered != params.isMinimizedCentered {
            self.dragPosition = nil
            self.dragPositionAnimatorLink = nil
        }
        
        self.update(previousParams: previousParams, params: params, transition: transition)
    }
    
    private struct MinimizedLayout {
        var videoIsRotated: Bool
        var videoSize: CGSize
        var rotatedVideoSize: CGSize
        var rotatedVideoResolution: CGSize
        var rotatedVideoFrame: CGRect
        var videoTransform: CATransform3D
        var effectiveVideoFrame: CGRect
    }
    
    private func calculateMinimizedLayout(params: Params, videoMetrics: VideoMetrics, resolvedRotationAngle: Float, applyDragPosition: Bool) -> MinimizedLayout {
        var rotatedResolution = videoMetrics.resolution
        var videoIsRotated = false
        if resolvedRotationAngle == Float.pi * 0.5 || resolvedRotationAngle == Float.pi * 3.0 / 2.0 {
            rotatedResolution = CGSize(width: rotatedResolution.height, height: rotatedResolution.width)
            videoIsRotated = true
        }
        
        var minimizedBoundingSize: CGFloat = params.controlsHidden ? 140.0 : 240.0
        let availableFrame = CGRect(x: params.insets.left, y: params.insets.top, width: max(1.0, params.size.width - params.insets.left - params.insets.right), height: max(1.0, params.size.height - params.insets.top - params.insets.bottom))
        if params.isMinimizedCentered {
            minimizedBoundingSize = min(minimizedBoundingSize, availableFrame.width, availableFrame.height)
        }
        let videoSize = rotatedResolution.aspectFitted(CGSize(width: minimizedBoundingSize, height: minimizedBoundingSize))
        
        let videoResolution = rotatedResolution.aspectFittedOrSmaller(CGSize(width: 1280, height: 1280)).aspectFittedOrSmaller(CGSize(width: videoSize.width * 3.0, height: videoSize.height * 3.0))
        let rotatedVideoResolution = videoIsRotated ? CGSize(width: videoResolution.height, height: videoResolution.width) : videoResolution
        
        let rotatedVideoSize = videoIsRotated ? CGSize(width: videoSize.height, height: videoSize.width) : videoSize
        
        let rotatedVideoFrame: CGRect
        if params.isMinimizedCentered {
            rotatedVideoFrame = videoSize.centered(around: availableFrame.center)
        } else if applyDragPosition, let dragPosition = self.dragPosition {
            rotatedVideoFrame = videoSize.centered(around: dragPosition)
        } else {
            switch self.minimizedPosition {
            case .topLeft:
                rotatedVideoFrame = CGRect(origin: CGPoint(x: params.insets.left, y: params.insets.top), size: videoSize)
            case .topRight:
                rotatedVideoFrame = CGRect(origin: CGPoint(x: params.size.width - params.insets.right - videoSize.width, y: params.insets.top), size: videoSize)
            case .bottomLeft:
                rotatedVideoFrame = CGRect(origin: CGPoint(x: params.insets.left, y: params.size.height - params.insets.bottom - videoSize.height), size: videoSize)
            case .bottomRight:
                rotatedVideoFrame = CGRect(origin: CGPoint(x: params.size.width - params.insets.right - videoSize.width, y: params.size.height - params.insets.bottom - videoSize.height), size: videoSize)
            }
        }
        
        let effectiveVideoFrame = videoSize.centered(around: rotatedVideoFrame.center)
        
        var videoTransform = CATransform3DIdentity
        videoTransform.m34 = 1.0 / 600.0
        videoTransform = CATransform3DRotate(videoTransform, CGFloat(resolvedRotationAngle), 0.0, 0.0, 1.0)
        if params.isAnimatedOut {
            videoTransform = CATransform3DScale(videoTransform, 0.6, 0.6, 1.0)
        }
        
        return MinimizedLayout(
            videoIsRotated: videoIsRotated,
            videoSize: videoSize,
            rotatedVideoSize: rotatedVideoSize,
            rotatedVideoResolution: rotatedVideoResolution,
            rotatedVideoFrame: rotatedVideoFrame,
            videoTransform: videoTransform,
            effectiveVideoFrame: effectiveVideoFrame
        )
    }
    
    private func update(previousParams: Params?, params: Params, transition: ComponentTransition) {
        if self.pinch != nil {
            var endsPinch = self.videoLayer !== self.pinchVideoLayer || !self.isZoomable
            if let previousParams, previousParams.size != params.size || previousParams.interfaceOrientation != params.interfaceOrientation || previousParams.deviceOrientation != params.deviceOrientation {
                endsPinch = true
            }
            // The video itself turned or changed its shape (not its resolution alone, which follows the bandwidth).
            if let appliedVideoMetrics = self.appliedVideoMetrics, let videoMetrics = self.videoMetrics, appliedVideoMetrics.resolution.width > 0.0, appliedVideoMetrics.resolution.height > 0.0, videoMetrics.resolution.width > 0.0 {
                let previousAspect = appliedVideoMetrics.resolution.height / appliedVideoMetrics.resolution.width
                let aspect = videoMetrics.resolution.height / videoMetrics.resolution.width
                if abs(aspect / previousAspect - 1.0) > 0.02 || appliedVideoMetrics.rotationAngle != videoMetrics.rotationAngle || appliedVideoMetrics.followsDeviceOrientation != videoMetrics.followsDeviceOrientation {
                    endsPinch = true
                }
            }
            if endsPinch {
                self.resetZoom()
            }
        }
        if self.videoContainerLayerTaken {
            return
        }
        guard let videoMetrics = self.videoMetrics else {
            return
        }
        var transition = transition
        if self.appliedVideoMetrics == nil {
            transition = .immediate
        }
        self.appliedVideoMetrics = videoMetrics
        
        let resolvedRotationAngle = resolveCallVideoRotationAngle(angle: videoMetrics.rotationAngle, followsDeviceOrientation: videoMetrics.followsDeviceOrientation, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation)
        
        if params.isMinimized {
            self.isFillingBounds = false
            
            let videoLayout = self.calculateMinimizedLayout(params: params, videoMetrics: videoMetrics, resolvedRotationAngle: resolvedRotationAngle, applyDragPosition: true)
            
            transition.setPosition(layer: self.videoContainerLayer, position: videoLayout.effectiveVideoFrame.center)
            
            self.videoContainerLayer.contentsLayer.masksToBounds = true
            if self.disappearingVideoLayer != nil {
                self.videoContainerLayer.contentsLayer.backgroundColor = UIColor.black.cgColor
            }
            transition.setBounds(layer: self.videoContainerLayer, bounds: CGRect(origin: CGPoint(), size: videoLayout.effectiveVideoFrame.size), completion: { [weak self] completed in
                guard let self, completed else {
                    return
                }
                self.videoContainerLayer.contentsLayer.masksToBounds = false
                self.videoContainerLayer.contentsLayer.backgroundColor = nil
            })
            self.videoContainerLayer.update(size: videoLayout.effectiveVideoFrame.size, transition: transition)
            
            var videoTransition = transition
            if self.videoLayer.bounds.isEmpty {
                videoTransition = .immediate
            }
            var animateFlipDisappearingVideo: DisappearingVideo?
            if let disappearingVideoLayer = self.disappearingVideoLayer {
                self.disappearingVideoLayer = nil
                
                let disappearingVideoLayout = self.calculateMinimizedLayout(params: params, videoMetrics: disappearingVideoLayer.videoMetrics, resolvedRotationAngle: resolveCallVideoRotationAngle(angle: disappearingVideoLayer.videoMetrics.rotationAngle, followsDeviceOrientation: disappearingVideoLayer.videoMetrics.followsDeviceOrientation, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation), applyDragPosition: true)
                let initialDisappearingVideoSize = disappearingVideoLayout.effectiveVideoFrame.size
                
                if !disappearingVideoLayer.isAlphaAnimationInitiated {
                    disappearingVideoLayer.isAlphaAnimationInitiated = true
                    
                    if let flipAnimationInfo = disappearingVideoLayer.flipAnimationInfo {
                        var videoTransform = self.videoContainerLayer.transform
                        var axis: (x: CGFloat, y: CGFloat, z: CGFloat) = (0.0, 0.0, 0.0)
                        let previousVideoScale: CGPoint
                        
                        axis.y = 1.0
                        previousVideoScale = CGPoint(x: -1.0, y: 1.0)
                        
                        videoTransform = CATransform3DRotate(videoTransform, (flipAnimationInfo.isForward ? 1.0 : -1.0) * CGFloat.pi * 0.9999, axis.x, axis.y, axis.z)
                        self.videoContainerLayer.transform = videoTransform
                        
                        disappearingVideoLayer.videoLayer.zPosition = 1.0
                        transition.setZPosition(layer: disappearingVideoLayer.videoLayer, zPosition: -1.0)
                        
                        disappearingVideoLayer.videoLayer.transform = CATransform3DConcat(disappearingVideoLayout.videoTransform, CATransform3DMakeScale(previousVideoScale.x, previousVideoScale.y, 1.0))
                        
                        animateFlipDisappearingVideo = disappearingVideoLayer
                        disappearingVideoLayer.videoLayer.blurredLayer.removeFromSuperlayer()
                    } else {
                        let alphaTransition: ComponentTransition = .easeInOut(duration: 0.2)
                        let disappearingVideoLayerValue = disappearingVideoLayer.videoLayer
                        alphaTransition.setAlpha(layer: disappearingVideoLayerValue, alpha: 0.0, completion: { [weak self, weak disappearingVideoLayerValue] _ in
                            guard let self, let disappearingVideoLayerValue else {
                                return
                            }
                            disappearingVideoLayerValue.removeFromSuperlayer()
                            if self.disappearingVideoLayer?.videoLayer === disappearingVideoLayerValue {
                                self.disappearingVideoLayer = nil
                                self.update(transition: .immediate)
                            }
                        })
                        disappearingVideoLayer.videoLayer.blurredLayer.removeFromSuperlayer()
                        
                        self.videoLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                    
                    let mappedDisappearingSize: CGSize
                    if videoLayout.videoIsRotated {
                        mappedDisappearingSize = CGSize(width: initialDisappearingVideoSize.height, height: initialDisappearingVideoSize.width)
                    } else {
                        mappedDisappearingSize = initialDisappearingVideoSize
                    }
                    
                    self.videoLayer.position = disappearingVideoLayer.videoLayer.position
                    self.videoLayer.bounds = CGRect(origin: CGPoint(), size: videoLayout.rotatedVideoSize.aspectFilled(mappedDisappearingSize))
                    self.videoLayer.blurredLayer.position = disappearingVideoLayer.videoLayer.blurredLayer.position
                    self.videoLayer.blurredLayer.bounds = CGRect(origin: CGPoint(), size: videoLayout.rotatedVideoSize.aspectFilled(mappedDisappearingSize))
                }
                
                let disappearingFitVideoSize: CGSize
                if disappearingVideoLayout.videoIsRotated {
                    disappearingFitVideoSize = CGSize(width: videoLayout.effectiveVideoFrame.size.height, height: videoLayout.effectiveVideoFrame.size.width)
                } else {
                    disappearingFitVideoSize = videoLayout.effectiveVideoFrame.size
                }
                
                let disappearingVideoSize = disappearingVideoLayout.rotatedVideoSize.aspectFilled(disappearingFitVideoSize)
                transition.setPosition(layer: disappearingVideoLayer.videoLayer, position: CGPoint(x: videoLayout.effectiveVideoFrame.width * 0.5, y: videoLayout.effectiveVideoFrame.height * 0.5))
                transition.setBounds(layer: disappearingVideoLayer.videoLayer, bounds: CGRect(origin: CGPoint(), size: disappearingVideoSize))
                transition.setPosition(layer: disappearingVideoLayer.videoLayer.blurredLayer, position: videoLayout.rotatedVideoFrame.center)
                transition.setBounds(layer: disappearingVideoLayer.videoLayer.blurredLayer, bounds: CGRect(origin: CGPoint(), size: disappearingVideoSize))
            }
            
            let animateFlipDisappearingVideoLayer = animateFlipDisappearingVideo?.videoLayer
            transition.setTransform(layer: self.videoContainerLayer, transform: CATransform3DIdentity, completion: { [weak animateFlipDisappearingVideoLayer] _ in
                animateFlipDisappearingVideoLayer?.removeFromSuperlayer()
            })
            
            transition.setPosition(layer: self.videoLayer, position: CGPoint(x: videoLayout.videoSize.width * 0.5, y: videoLayout.videoSize.height * 0.5))
            transition.setBounds(layer: self.videoLayer, bounds: CGRect(origin: CGPoint(), size: videoLayout.rotatedVideoSize))
            videoTransition.setTransform(layer: self.videoLayer, transform: videoLayout.videoTransform)
            
            transition.setPosition(layer: self.videoLayer.blurredLayer, position: videoLayout.rotatedVideoFrame.center)
            transition.setAlpha(layer: self.videoLayer.blurredLayer, alpha: 0.0)
            transition.setBounds(layer: self.videoLayer.blurredLayer, bounds: CGRect(origin: CGPoint(), size: videoLayout.rotatedVideoSize))
            videoTransition.setTransform(layer: self.videoLayer.blurredLayer, transform: videoLayout.videoTransform)
            
            if let previousParams, !previousParams.isMinimized {
                self.videoContainerLayer.contentsLayer.cornerRadius = previousParams.cornerRadius
            }
            transition.setCornerRadius(layer: self.videoContainerLayer.contentsLayer, cornerRadius: 18.0, completion: { [weak self] completed in
                guard let self, completed, let params = self.params else {
                    return
                }
                if params.isMinimized {
                    self.videoLayer.cornerRadius = 18.0
                }
            })
            
            self.videoLayer.isMainVideo = false
            self.videoLayer.setRenderSizes(
                legacy: videoLayout.rotatedVideoResolution,
                display: CGSize(width: videoLayout.rotatedVideoSize.width * UIScreenScale, height: videoLayout.rotatedVideoSize.height * UIScreenScale)
            )
            
            self.updatePausedState(params: params, contentsSize: videoLayout.effectiveVideoFrame.size, cornerRadius: 18.0, transition: transition)
        } else {
            var rotatedResolution = videoMetrics.resolution
            var videoIsRotated = false
            if resolvedRotationAngle == Float.pi * 0.5 || resolvedRotationAngle == Float.pi * 3.0 / 2.0 {
                rotatedResolution = CGSize(width: rotatedResolution.height, height: rotatedResolution.width)
                videoIsRotated = true
            }
            
            var videoSize: CGSize
            if params.isAnimatedOut {
                self.isFillingBounds = true
                videoSize = rotatedResolution.aspectFilled(params.size)
            } else {
                videoSize = rotatedResolution.aspectFitted(params.size)
                let boundingAspectRatio = params.size.width / params.size.height
                let videoAspectRatio = videoSize.width / videoSize.height
                self.isFillingBounds = abs(boundingAspectRatio - videoAspectRatio) < 0.15
                if self.isFillingBounds {
                    videoSize = rotatedResolution.aspectFilled(params.size)
                }
            }
            self.fullScreenVideoSize = videoSize
            
            let videoResolution = rotatedResolution.aspectFittedOrSmaller(CGSize(width: 1280, height: 1280)).aspectFittedOrSmaller(CGSize(width: videoSize.width * 3.0, height: videoSize.height * 3.0))
            let rotatedVideoResolution = videoIsRotated ? CGSize(width: videoResolution.height, height: videoResolution.width) : videoResolution
            
            let rotatedVideoSize = videoIsRotated ? CGSize(width: videoSize.height, height: videoSize.width) : videoSize
            let rotatedVideoBoundingSize = params.size
            let rotatedVideoFrame = CGRect(origin: CGPoint(x: floor((rotatedVideoBoundingSize.width - rotatedVideoSize.width) * 0.5), y: floor((rotatedVideoBoundingSize.height - rotatedVideoSize.height) * 0.5)), size: rotatedVideoSize)

            self.videoContainerLayer.contentsLayer.masksToBounds = true
            if let previousParams, self.videoContainerLayer.contentsLayer.animation(forKey: "cornerRadius") == nil {
                if previousParams.isMinimized {
                    self.videoContainerLayer.contentsLayer.cornerRadius = self.videoLayer.cornerRadius
                } else {
                    self.videoContainerLayer.contentsLayer.cornerRadius = previousParams.cornerRadius
                }
            }
            self.videoLayer.cornerRadius = 0.0
            transition.setCornerRadius(layer: self.videoContainerLayer.contentsLayer, cornerRadius: params.cornerRadius, completion: { [weak self] completed in
                guard let self, completed, let params = self.params else {
                    return
                }
                if !params.isMinimized && !params.isAnimatedOut {
                    self.videoContainerLayer.contentsLayer.cornerRadius = 0.0
                }
            })
            
            transition.setPosition(layer: self.videoContainerLayer, position: CGPoint(x: params.size.width * 0.5, y: params.size.height * 0.5))
            transition.setBounds(layer: self.videoContainerLayer, bounds: CGRect(origin: CGPoint(), size: params.size))
            self.videoContainerLayer.update(size: params.size, transition: transition)
            
            var videoTransition = transition
            if self.videoLayer.bounds.isEmpty {
                videoTransition = .immediate
                if !transition.animation.isImmediate {
                    self.videoLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    self.videoLayer.blurredLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
            
            let videoFrame = rotatedVideoSize.centered(around: CGPoint(x: params.size.width * 0.5, y: params.size.height * 0.5))
            
            if let disappearingVideoLayer = self.disappearingVideoLayer {
                self.disappearingVideoLayer = nil
                
                if !disappearingVideoLayer.isAlphaAnimationInitiated {
                    disappearingVideoLayer.isAlphaAnimationInitiated = true
                    
                    self.videoLayer.position = disappearingVideoLayer.videoLayer.position
                    self.videoLayer.blurredLayer.position = disappearingVideoLayer.videoLayer.blurredLayer.position
                    
                    transition.setPosition(layer: disappearingVideoLayer.videoLayer, position: videoFrame.center)
                    transition.setPosition(layer: disappearingVideoLayer.videoLayer.blurredLayer, position: videoFrame.center)
                    
                    let alphaTransition: ComponentTransition = .easeInOut(duration: 0.2)
                    let disappearingVideoLayerValue = disappearingVideoLayer.videoLayer
                    alphaTransition.setAlpha(layer: disappearingVideoLayerValue, alpha: 0.0, completion: { [weak disappearingVideoLayerValue] _ in
                        disappearingVideoLayerValue?.removeFromSuperlayer()
                    })
                    let disappearingVideoLayerBlurredLayerValue = disappearingVideoLayer.videoLayer.blurredLayer
                    alphaTransition.setAlpha(layer: disappearingVideoLayerBlurredLayerValue, alpha: 0.0, completion: { [weak disappearingVideoLayerBlurredLayerValue] _ in
                        disappearingVideoLayerBlurredLayerValue?.removeFromSuperlayer()
                    })
                }
            }
            
            transition.setPosition(layer: self.videoLayer, position: videoFrame.center)
            videoTransition.setBounds(layer: self.videoLayer, bounds: CGRect(origin: CGPoint(), size: videoFrame.size))
            videoTransition.setTransform(layer: self.videoLayer, transform: CATransform3DMakeRotation(CGFloat(resolvedRotationAngle), 0.0, 0.0, 1.0))
            
            transition.setPosition(layer: self.videoLayer.blurredLayer, position: rotatedVideoFrame.center)
            videoTransition.setBounds(layer: self.videoLayer.blurredLayer, bounds: CGRect(origin: CGPoint(), size: rotatedVideoFrame.size))
            videoTransition.setAlpha(layer: self.videoLayer.blurredLayer, alpha: 1.0)
            videoTransition.setTransform(layer: self.videoLayer.blurredLayer, transform: CATransform3DMakeRotation(CGFloat(resolvedRotationAngle), 0.0, 0.0, 1.0))
            
            if !params.isAnimatedOut {
                self.videoLayer.isMainVideo = self.isRemoteVideo
                self.videoLayer.setRenderSizes(
                    legacy: rotatedVideoResolution,
                    display: CGSize(width: videoFrame.width * UIScreenScale, height: videoFrame.height * UIScreenScale)
                )
            }
            
            self.updatePausedState(params: params, contentsSize: params.size, cornerRadius: 0.0, transition: transition)
        }
        
        self.shadowContainer.masksToBounds = true
        transition.setCornerRadius(layer: self.shadowContainer, cornerRadius: params.cornerRadius, completion: { [weak self] completed in
            guard let self, completed else {
                return
            }
            self.shadowContainer.masksToBounds = false
        })
        transition.setFrame(layer: self.shadowContainer, frame: CGRect(origin: CGPoint(), size: params.size))
        
        let shadowAlpha: CGFloat = (params.controlsHidden || params.isMinimized || params.isAnimatedOut) ? 0.0 : 1.0
        
        let topShadowHeight: CGFloat = 200.0
        let topShadowFrame = CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: params.size.width, height: topShadowHeight))
        transition.setPosition(layer: self.topShadowLayer, position: topShadowFrame.center)
        transition.setBounds(layer: self.topShadowLayer, bounds: CGRect(origin: CGPoint(), size: topShadowFrame.size))
        transition.setAlpha(layer: self.topShadowLayer, alpha: shadowAlpha)
        
        let bottomShadowHeight: CGFloat = 200.0
        transition.setFrame(layer: self.bottomShadowLayer, frame: CGRect(origin: CGPoint(x: 0.0, y: params.size.height - bottomShadowHeight), size: CGSize(width: params.size.width, height: bottomShadowHeight)))
        transition.setAlpha(layer: self.bottomShadowLayer, alpha: shadowAlpha)
    }
}
