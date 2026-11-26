import Foundation
import AVFoundation
import AVKit
import UIKit
import Display
import MetalEngine
import ComponentFlow
import SwiftSignalKit
import UIKitRuntimeUtils
import TelegramPresentationData

public final class PrivateCallScreen: OverlayMaskContainerView, AVPictureInPictureControllerDelegate, UIGestureRecognizerDelegate {
    public struct State: Equatable {
        public struct SignalInfo: Equatable {
            public var quality: Double
            
            public init(quality: Double) {
                self.quality = quality
            }
        }
        
        public struct ActiveState: Equatable {
            public var startTime: Double
            public var signalInfo: SignalInfo
            public var emojiKey: [String]
            
            public init(startTime: Double, signalInfo: SignalInfo, emojiKey: [String]) {
                self.startTime = startTime
                self.signalInfo = signalInfo
                self.emojiKey = emojiKey
            }
        }
        
        public struct TerminatedState: Equatable {
            public enum Reason {
                case missed
                case hangUp
                case failed
                case busy
                case declined
            }
            
            public var duration: Double
            public var reason: Reason
            
            public init(duration: Double, reason: Reason) {
                self.duration = duration
                self.reason = reason
            }
        }
        
        public enum LifecycleState: Equatable {
            case requesting
            case ringing
            case connecting
            case reconnecting
            case active(ActiveState)
            case terminated(TerminatedState)
        }
        
        public enum AudioOutput: Equatable {
            case internalSpeaker
            case speaker
            case headphones
            case airpods
            case airpodsPro
            case airpodsMax
            case bluetooth
        }
        
        public var strings: PresentationStrings
        public var lifecycleState: LifecycleState
        public var name: String
        public var shortName: String
        public var avatarImage: UIImage?
        public var audioOutput: AudioOutput
        public var canSwitchAudioOutput: Bool
        public var isLocalAudioMuted: Bool
        public var isRemoteAudioMuted: Bool
        public var localVideo: VideoSource?
        public var remoteVideo: VideoSource?
        /// The other party's video is on but paused on their side: its last frame stays, blurred, with "Video is
        /// paused" over it.
        public var isRemoteVideoPaused: Bool
        public var isRemoteBatteryLow: Bool
        public var isEnergySavingEnabled: Bool
        public var isConferencePossible: Bool
        public var enableVideoSharpening: Bool
        
        public init(
            strings: PresentationStrings,
            lifecycleState: LifecycleState,
            name: String,
            shortName: String,
            avatarImage: UIImage?,
            audioOutput: AudioOutput,
            canSwitchAudioOutput: Bool,
            isLocalAudioMuted: Bool,
            isRemoteAudioMuted: Bool,
            localVideo: VideoSource?,
            remoteVideo: VideoSource?,
            isRemoteVideoPaused: Bool,
            isRemoteBatteryLow: Bool,
            isEnergySavingEnabled: Bool,
            isConferencePossible: Bool,
            enableVideoSharpening: Bool
        ) {
            self.strings = strings
            self.lifecycleState = lifecycleState
            self.name = name
            self.shortName = shortName
            self.avatarImage = avatarImage
            self.audioOutput = audioOutput
            self.canSwitchAudioOutput = canSwitchAudioOutput
            self.isLocalAudioMuted = isLocalAudioMuted
            self.isRemoteAudioMuted = isRemoteAudioMuted
            self.localVideo = localVideo
            self.remoteVideo = remoteVideo
            self.isRemoteVideoPaused = isRemoteVideoPaused
            self.isRemoteBatteryLow = isRemoteBatteryLow
            self.isEnergySavingEnabled = isEnergySavingEnabled
            self.isConferencePossible = isConferencePossible
            self.enableVideoSharpening = enableVideoSharpening
        }
        
        public static func ==(lhs: State, rhs: State) -> Bool {
            if lhs.strings !== rhs.strings {
                return false
            }
            if lhs.lifecycleState != rhs.lifecycleState {
                return false
            }
            if lhs.name != rhs.name {
                return false
            }
            if lhs.shortName != rhs.shortName {
                return false
            }
            if lhs.avatarImage != rhs.avatarImage {
                return false
            }
            if lhs.audioOutput != rhs.audioOutput {
                return false
            }
            if lhs.canSwitchAudioOutput != rhs.canSwitchAudioOutput {
                return false
            }
            if lhs.isLocalAudioMuted != rhs.isLocalAudioMuted {
                return false
            }
            if lhs.isRemoteAudioMuted != rhs.isRemoteAudioMuted {
                return false
            }
            if lhs.localVideo !== rhs.localVideo {
                return false
            }
            if lhs.remoteVideo !== rhs.remoteVideo {
                return false
            }
            if lhs.isRemoteVideoPaused != rhs.isRemoteVideoPaused {
                return false
            }
            if lhs.isRemoteBatteryLow != rhs.isRemoteBatteryLow {
                return false
            }
            if lhs.isEnergySavingEnabled != rhs.isEnergySavingEnabled {
                return false
            }
            if lhs.isConferencePossible != rhs.isConferencePossible {
                return false
            }
            if lhs.enableVideoSharpening != rhs.enableVideoSharpening {
                return false
            }
            return true
        }
    }
    
    private struct Params: Equatable {
        var size: CGSize
        var insets: UIEdgeInsets
        var interfaceOrientation: UIInterfaceOrientation
        var deviceOrientation: UIDeviceOrientation
        var screenCornerRadius: CGFloat
        var fold: CGRect?
        var state: State
        
        init(size: CGSize, insets: UIEdgeInsets, interfaceOrientation: UIInterfaceOrientation, deviceOrientation: UIDeviceOrientation, screenCornerRadius: CGFloat, fold: CGRect?, state: State) {
            self.size = size
            self.insets = insets
            self.interfaceOrientation = interfaceOrientation
            self.deviceOrientation = deviceOrientation
            self.screenCornerRadius = screenCornerRadius
            self.fold = fold
            self.state = state
        }
    }
    
    private var params: Params?
    
    private let backgroundLayer: CallBackgroundLayer
    private let overlayContentsView: UIView
    private let buttonGroupView: ButtonGroupView
    private let blobTransformLayer: SimpleLayer
    private let blobBackgroundLayer: CALayer
    private let blobLayer: CallBlobsLayer
    private let avatarTransformLayer: SimpleLayer
    private let avatarLayer: AvatarLayer
    private let titleView: TextView
    private let backButtonView: BackButtonView
    private var conferenceButtonView: ConferenceButtonView?
    
    /// Where the back button goes in a side strip (iPhone Duo), in this view's coordinates; nil keeps it in the
    /// top-left corner. Set by the controller from its layout before `update`.
    public var sideColumnBackButtonFrame: CGRect?
    
    private var statusView: StatusView
    private var weakSignalView: WeakSignalView?
    
    private var emojiView: KeyEmojiView?
    private var emojiTooltipView: EmojiTooltipView?
    private var emojiExpandedInfoView: EmojiExpandedInfoView?
    
    private let videoContainerBackgroundView: RoundedCornersView
    private let overlayContentsVideoContainerBackgroundView: RoundedCornersView
    
    private var videoContainerViews: [VideoContainerView] = []
    
    private var activeRemoteVideoSource: VideoSource?
    private var waitingForFirstRemoteVideoFrameDisposable: Disposable?
    
    private var activeLocalVideoSource: VideoSource?
    private var waitingForFirstLocalVideoFrameDisposable: Disposable?
    
    private var isUpdating: Bool = false
    
    private var isAnimatedOutToGroupCall: Bool = false
    private var animateOutToGroupCallCompletion: (() -> Void)?
    
    private var canAnimateAudioLevel: Bool = false
    private var displayEmojiTooltip: Bool = false
    private var isEmojiKeyExpanded: Bool = false
    private var areControlsHidden: Bool = false
    private var cameraOffNoticeState = PrivateCallCameraOffNoticeState()
    private var swapLocalAndRemoteVideo: Bool = false
    private var pinchRecognizer: UIPinchGestureRecognizer?
    private weak var zoomingVideoContainerView: VideoContainerView?
    public private(set) var isPictureInPictureRequested: Bool = false
    private var isPictureInPictureActive: Bool = false
    
    private var hideEmojiTooltipTimer: Foundation.Timer?
    private var hideControlsTimer: Foundation.Timer?
    
    private var processedInitialAudioLevelBump: Bool = false
    private var audioLevelBump: Float = 0.0
    
    private var currentAvatarAudioScale: CGFloat = 1.0
    private var targetAudioLevel: Float = 0.0
    private var audioLevel: Float = 0.0
    private var audioLevelUpdateSubscription: SharedDisplayLinkDriver.Link?
    
    public var speakerAction: (() -> Void)?
    
    public var speakerButtonView: UIView? {
        return self.buttonGroupView.buttonView(key: .speaker)
    }
    
    public var flipCameraAction: (() -> Void)?
    public var videoAction: (() -> Void)?
    public var microhoneMuteAction: (() -> Void)?
    public var endCallAction: (() -> Void)?
    public var backAction: (() -> Void)?
    public var closeAction: (() -> Void)?
    public var restoreUIForPictureInPicture: ((@escaping (Bool) -> Void) -> Void)?
    public var conferenceAddParticipant: (() -> Void)?
    
    private let pipView: PrivateCallPictureInPictureView
    private var pipContentSource: AnyObject?
    private var pipVideoCallViewController: UIViewController?
    private var pipController: AVPictureInPictureController?
    
    public override init(frame: CGRect) {
        self.overlayContentsView = UIView()
        self.overlayContentsView.isUserInteractionEnabled = false
        
        self.backgroundLayer = CallBackgroundLayer()
        
        self.buttonGroupView = ButtonGroupView()
        
        self.blobTransformLayer = SimpleLayer()
        self.blobBackgroundLayer = self.backgroundLayer.externalBlurredLayer
        self.blobLayer = CallBlobsLayer()
        self.blobBackgroundLayer.mask = self.blobTransformLayer
        
        self.avatarTransformLayer = SimpleLayer()
        self.avatarLayer = AvatarLayer()
        
        self.videoContainerBackgroundView = RoundedCornersView(color: .black)
        self.overlayContentsVideoContainerBackgroundView = RoundedCornersView(color: UIColor(white: 0.1, alpha: 1.0))
        
        self.titleView = TextView()
        self.statusView = StatusView()
        
        self.backButtonView = BackButtonView(frame: CGRect())
        
        self.pipView = PrivateCallPictureInPictureView(frame: CGRect(origin: CGPoint(), size: CGSize()))
        
        super.init(frame: frame)
        
        self.clipsToBounds = true
        
        self.layer.addSublayer(self.backgroundLayer)
        self.overlayContentsView.layer.addSublayer(self.backgroundLayer.blurredLayer)
        
        self.overlayContentsView.addSubview(self.overlayContentsVideoContainerBackgroundView)
        
        self.layer.addSublayer(self.blobBackgroundLayer)
        self.blobTransformLayer.addSublayer(self.blobLayer)
        
        self.avatarTransformLayer.addSublayer(self.avatarLayer)
        self.layer.addSublayer(self.avatarTransformLayer)
        
        self.addSubview(self.videoContainerBackgroundView)
        
        self.overlayContentsView.mask = self.maskContents
        self.addSubview(self.overlayContentsView)
        
        self.addSubview(self.buttonGroupView)
        
        self.addSubview(self.titleView)
        
        self.addSubview(self.statusView)
        self.statusView.requestLayout = { [weak self] in
            self?.update(transition: .immediate)
        }
        
        self.addSubview(self.backButtonView)
        
        (self.layer as? SimpleLayer)?.didEnterHierarchy = { [weak self] in
            guard let self else {
                return
            }
            self.audioLevelUpdateSubscription = SharedDisplayLinkDriver.shared.add { [weak self] _ in
                guard let self else {
                    return
                }
                self.attenuateAudioLevelStep()
            }
        }
        (self.layer as? SimpleLayer)?.didExitHierarchy = { [weak self] in
            guard let self else {
                return
            }
            self.audioLevelUpdateSubscription = nil
        }
        
        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:))))
        
        let pinchRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(self.pinchGesture(_:)))
        pinchRecognizer.delegate = self
        self.pinchRecognizer = pinchRecognizer
        self.addGestureRecognizer(pinchRecognizer)
        
        self.backButtonView.pressAction = { [weak self] in
            guard let self else {
                return
            }
            self.backAction?()
        }
        
        self.buttonGroupView.closePressed = { [weak self] in
            guard let self else {
                return
            }
            self.closeAction?()
        }
        
        if #available(iOS 16.0, *) {
            let pipVideoCallViewController = PrivateCallPictureInPictureController()
            pipVideoCallViewController.pipView = self.pipView
            pipVideoCallViewController.view.addSubview(self.pipView)
            self.pipView.frame = pipVideoCallViewController.view.bounds
            self.pipView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            self.pipView.translatesAutoresizingMaskIntoConstraints = true
            self.pipVideoCallViewController = pipVideoCallViewController
        }
        
        if let blurFilter = makeBlurFilter() {
            blurFilter.setValue(10.0 as NSNumber, forKey: "inputRadius")
            self.overlayContentsView.layer.filters = [blurFilter]
        }
    }
    
    public required init?(coder: NSCoder) {
        fatalError()
    }
    
    deinit {
        self.waitingForFirstRemoteVideoFrameDisposable?.dispose()
        self.waitingForFirstLocalVideoFrameDisposable?.dispose()
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        
        if let emojiExpandedInfoView = self.emojiExpandedInfoView, self.isEmojiKeyExpanded {
            if !result.isDescendant(of: emojiExpandedInfoView) {
                return emojiExpandedInfoView
            }
        }
        
        return result
    }
    
    public func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        self.isPictureInPictureActive = true
        self.isPictureInPictureRequested = true
        if !self.isUpdating {
            self.update(transition: .easeInOut(duration: 0.2))
        }
    }
    
    public func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        self.isPictureInPictureRequested = false
    }
    
    public func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        self.isPictureInPictureActive = false
        self.isPictureInPictureRequested = false
        if !self.isUpdating {
            let wereControlsHidden = self.areControlsHidden
            self.areControlsHidden = true
            self.displayEmojiTooltip = false
            self.update(transition: .immediate)
            
            if !wereControlsHidden {
                self.areControlsHidden = false
                self.update(transition: .spring(duration: 0.4))
            }
        }
    }
    
    public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        self.isPictureInPictureRequested = false
        if self.activeLocalVideoSource != nil || self.activeRemoteVideoSource != nil {
            if let restoreUIForPictureInPicture = self.restoreUIForPictureInPicture {
                restoreUIForPictureInPicture(completionHandler)
            } else {
                completionHandler(false)
            }
        } else {
            completionHandler(false)
        }
    }
    
    public func addIncomingAudioLevel(value: Float) {
        if self.canAnimateAudioLevel {
            self.targetAudioLevel = value
        } else {
            self.targetAudioLevel = 0.0
        }
    }
    
    private func attenuateAudioLevelStep() {
        self.audioLevel = self.audioLevel * 0.8 + (self.targetAudioLevel + self.audioLevelBump) * 0.2
        if self.audioLevel <= 0.01 {
            self.audioLevel = 0.0
        }
        self.updateAudioLevel()
    }
    
    private func updateAudioLevel() {
        if self.canAnimateAudioLevel {
            let additionalAvatarScale = CGFloat(max(0.0, min(self.audioLevel, 5.0)) * 0.05)
            self.currentAvatarAudioScale = 1.0 + additionalAvatarScale
            self.avatarTransformLayer.transform = CATransform3DMakeScale(self.currentAvatarAudioScale, self.currentAvatarAudioScale, 1.0)
            
            if let params = self.params, case .terminated = params.state.lifecycleState {
            } else {
                let blobAmplificationFactor: CGFloat = 2.0
                self.blobTransformLayer.transform = CATransform3DMakeScale(1.0 + additionalAvatarScale * blobAmplificationFactor, 1.0 + additionalAvatarScale * blobAmplificationFactor, 1.0)
            }
        }
    }
    
    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            var update = false
            
            if self.displayEmojiTooltip {
                self.displayEmojiTooltip = false
                update = true
            }
            
            // The controls stay up under the camera-off notice.
            if (self.activeRemoteVideoSource != nil || self.activeLocalVideoSource != nil) && !self.cameraOffNoticeState.isVisible {
                self.areControlsHidden = !self.areControlsHidden
                update = true
                
                if self.areControlsHidden {
                    self.displayEmojiTooltip = false
                    self.hideControlsTimer?.invalidate()
                    self.hideControlsTimer = nil
                } else {
                    self.hideControlsTimer?.invalidate()
                    self.hideControlsTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false, block: { [weak self] _ in
                        guard let self else {
                            return
                        }
                        if !self.areControlsHidden {
                            self.areControlsHidden = true
                            self.displayEmojiTooltip = false
                            self.update(transition: .spring(duration: 0.4))
                        }
                    })
                }
            }
            
            if update {
                self.update(transition: .spring(duration: 0.4))
            }
        }
    }
    
    /// Whether a pinch at `point` (in this view) zooms the full-screen video: only on that video, on the half-folded
    /// screen the half above the fold. `CallControllerNodeV2` then leaves a two-finger pan there to the pinch rather
    /// than minimizing the call.
    public func isVideoZoomable(at point: CGPoint) -> Bool {
        guard !self.isEmojiKeyExpanded, let videoContainerView = self.videoContainerViews.first(where: { $0.isZoomable }) else {
            return false
        }
        return videoContainerView.bounds.contains(self.convert(point, to: videoContainerView))
    }
    
    override public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.pinchRecognizer {
            return self.isVideoZoomable(at: gestureRecognizer.location(in: self))
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
    
    /// Pinch-to-zoom on the full-screen video, as on a group call's expanded video. Touches on a control (a button, the
    /// minimized video) are not the pinch's, so it never starts there.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === self.pinchRecognizer {
            var view = touch.view
            while let current = view, current !== self {
                if current is UIControl {
                    return false
                }
                view = current.superview
            }
        }
        return true
    }
    
    @objc private func pinchGesture(_ recognizer: UIPinchGestureRecognizer) {
        let cancel: () -> Void = {
            recognizer.isEnabled = false
            recognizer.isEnabled = true
        }
        switch recognizer.state {
        case .began:
            guard !self.isEmojiKeyExpanded, let videoContainerView = self.videoContainerViews.first(where: { $0.isZoomable }), videoContainerView.beginZoom(location: recognizer.location(in: videoContainerView), numberOfTouches: recognizer.numberOfTouches) else {
                cancel()
                return
            }
            self.zoomingVideoContainerView = videoContainerView
            fallthrough
        case .changed:
            guard let videoContainerView = self.zoomingVideoContainerView else {
                return
            }
            // A video that went away while it fades out.
            if !self.videoContainerViews.contains(where: { $0 === videoContainerView }) {
                videoContainerView.resetZoom()
                self.zoomingVideoContainerView = nil
                cancel()
                return
            }
            if !videoContainerView.updateZoom(scale: recognizer.scale, location: recognizer.location(in: videoContainerView), numberOfTouches: recognizer.numberOfTouches) {
                self.zoomingVideoContainerView = nil
                cancel()
            }
        case .ended, .cancelled, .failed:
            self.zoomingVideoContainerView?.endZoom()
            self.zoomingVideoContainerView = nil
        default:
            break
        }
    }
    
    public func beginPictureInPictureIfPossible() {
        if let pipController = self.pipController, (self.activeLocalVideoSource != nil || self.activeRemoteVideoSource != nil) {
            pipController.startPictureInPicture()
        }
    }
    
    public func restoreFromPictureInPictureIfPossible() -> Bool {
        if let pipController = self.pipController, pipController.isPictureInPictureActive {
            pipController.stopPictureInPicture()
            return !self.isPictureInPictureRequested
        } else {
            return true
        }
    }
    
    public func animateOutToGroupChat(completion: @escaping () -> Void) {
        self.isAnimatedOutToGroupCall = true
        self.animateOutToGroupCallCompletion = completion
        self.update(transition: .easeInOut(duration: 0.25))
    }
    
    public func takeIncomingVideoLayer() -> ((CALayer, VideoSource.Output?), Bool)? {
        var activeVideoSources: [(VideoContainerView.Key, Bool)] = []
        if self.swapLocalAndRemoteVideo {
            if let _ = self.activeLocalVideoSource {
                activeVideoSources.append((.background, false))
            }
            if let _ = self.activeRemoteVideoSource {
                activeVideoSources.append((.foreground, true))
            }
        } else {
            if let _ = self.activeRemoteVideoSource {
                activeVideoSources.append((.background, true))
            }
            if let _ = self.activeLocalVideoSource {
                activeVideoSources.append((.foreground, false))
            }
        }
        
        if let videoSource = activeVideoSources.first, let videoContainerView = self.videoContainerViews.first(where: { $0.key == videoSource.0 }) {
            // The group call takes the layer as it is: not zoomed.
            videoContainerView.resetZoom()
            videoContainerView.videoContainerLayerTaken = true
            return ((videoContainerView.videoContainerLayer, videoContainerView.currentVideoOutput), videoSource.1)
        }
        
        return nil
    }
    
    /// - Parameters:
    ///   - interfaceOrientation: how far UIKit rotated this screen's surface away from the device.
    ///   - deviceOrientation: how far the device is turned away from gravity. Where the interface
    ///     follows the device the two cancel for remote video; where it is locked (iPhone) remote
    ///     video is counter-rotated by the device. See `resolveCallVideoRotationAngle`.
    ///   - fold: the half-folded screen's fold, in this view's coordinates, when it runs across the screen (iPhone
    ///     Duo's inner screen in portrait, half open). The main video is centered in the half above it, and the minimized
    ///     video and the buttons share the half below it. Nil lays out the whole screen.
    public func update(size: CGSize, insets: UIEdgeInsets, interfaceOrientation: UIInterfaceOrientation, deviceOrientation: UIDeviceOrientation, screenCornerRadius: CGFloat, fold: CGRect?, state: State, transition: ComponentTransition) {
        let params = Params(size: size, insets: insets, interfaceOrientation: interfaceOrientation, deviceOrientation: deviceOrientation, screenCornerRadius: screenCornerRadius, fold: fold, state: state)
        if self.params == params {
            return
        }
        
        if self.params?.state.remoteVideo !== params.state.remoteVideo {
            self.waitingForFirstRemoteVideoFrameDisposable?.dispose()
            
            if let remoteVideo = params.state.remoteVideo {
                if remoteVideo.currentOutput != nil {
                    self.activeRemoteVideoSource = remoteVideo
                } else {
                    let firstVideoFrameSignal = Signal<Never, NoError> { [remoteVideo] subscriber in
                        return remoteVideo.addOnUpdated { [weak remoteVideo] in
                            guard let remoteVideo else {
                                subscriber.putCompletion()
                                return
                            }
                            if remoteVideo.currentOutput != nil {
                                subscriber.putCompletion()
                            }
                        }
                    }
                    var shouldUpdate = false
                    self.waitingForFirstRemoteVideoFrameDisposable = (firstVideoFrameSignal
                    |> deliverOnMainQueue).startStrict(completed: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.activeRemoteVideoSource = remoteVideo
                        if shouldUpdate {
                            self.update(transition: .spring(duration: 0.3))
                        }
                    })
                    shouldUpdate = true
                }
            } else {
                self.activeRemoteVideoSource = nil
            }
        }
        if self.params?.state.localVideo !== params.state.localVideo {
            self.waitingForFirstLocalVideoFrameDisposable?.dispose()
            
            if let localVideo = params.state.localVideo {
                if localVideo.currentOutput != nil {
                    self.activeLocalVideoSource = localVideo
                } else {
                    let firstVideoFrameSignal = Signal<Never, NoError> { [localVideo] subscriber in
                        return localVideo.addOnUpdated { [weak localVideo] in
                            guard let localVideo else {
                                subscriber.putCompletion()
                                return
                            }
                            if localVideo.currentOutput != nil {
                                subscriber.putCompletion()
                            }
                        }
                    }
                    var shouldUpdate = false
                    self.waitingForFirstLocalVideoFrameDisposable = (firstVideoFrameSignal
                    |> deliverOnMainQueue).startStrict(completed: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.activeLocalVideoSource = localVideo
                        if shouldUpdate {
                            self.update(transition: .spring(duration: 0.3))
                        }
                    })
                    shouldUpdate = true
                }
            } else {
                self.activeLocalVideoSource = nil
            }
        }
        
        if self.activeRemoteVideoSource == nil && self.activeLocalVideoSource == nil {
            self.areControlsHidden = false
        }
        
        let wasCameraOffNoticeVisible = self.cameraOffNoticeState.isVisible
        self.cameraOffNoticeState.update(hasRemoteVideo: params.state.remoteVideo != nil, hasLocalVideo: params.state.localVideo != nil)
        if self.cameraOffNoticeState.isVisible && !wasCameraOffNoticeVisible {
            // The controls stay up while the notice is; the auto-hide timer starts again once it is dismissed.
            self.areControlsHidden = false
            self.hideControlsTimer?.invalidate()
            self.hideControlsTimer = nil
        }
        
        if let previousParams = self.params, case .active = params.state.lifecycleState {
            switch previousParams.state.lifecycleState {
            case .requesting, .ringing, .connecting, .reconnecting:
                if self.hideEmojiTooltipTimer == nil && !self.areControlsHidden && self.activeRemoteVideoSource == nil && self.activeLocalVideoSource == nil {
                    self.displayEmojiTooltip = true
                    
                    self.hideEmojiTooltipTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false, block: { [weak self] _ in
                        guard let self else {
                            return
                        }
                        if self.displayEmojiTooltip {
                            self.displayEmojiTooltip = false
                            self.update(transition: .spring(duration: 0.4))
                        }
                    })
                }
            default:
                break
            }
        }
        
        self.params = params
        self.updateInternal(params: params, transition: transition)
    }
    
    private func dismissCameraOffNotice() {
        if !self.cameraOffNoticeState.isVisible {
            return
        }
        self.cameraOffNoticeState.dismiss()
        if !self.isUpdating {
            self.update(transition: .spring(duration: 0.4))
        }
    }
    
    #if targetEnvironment(macCatalyst)
    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if self.window != nil {
            DispatchQueue.main.async { [weak self] in
                self?.update(transition: .immediate)
            }
        }
    }
    #endif

    private func update(transition: ComponentTransition) {
        guard let params = self.params else {
            return
        }
        self.updateInternal(params: params, transition: transition)
    }
    
    private func updateInternal(params: Params, transition: ComponentTransition) {
        self.isUpdating = true
        defer {
            self.isUpdating = false
        }
        
        let genericAlphaTransition: ComponentTransition
        switch transition.animation {
        case .none:
            genericAlphaTransition = .immediate
        case let .curve(duration, _):
            genericAlphaTransition = .easeInOut(duration: min(0.3, duration))
        }
        
        let backgroundFrame = CGRect(origin: CGPoint(), size: params.size)
        
        let wideContentWidth: CGFloat
        if params.size.width < 500.0 {
            wideContentWidth = params.size.width - 44.0 * 2.0
        } else {
            wideContentWidth = 400.0
        }
        
        var activeVideoSources: [(VideoContainerView.Key, VideoSource)] = []
        if self.swapLocalAndRemoteVideo {
            if let activeLocalVideoSource = self.activeLocalVideoSource {
                activeVideoSources.append((.background, activeLocalVideoSource))
            }
            if let activeRemoteVideoSource = self.activeRemoteVideoSource {
                activeVideoSources.append((.foreground, activeRemoteVideoSource))
            }
        } else {
            if let activeRemoteVideoSource = self.activeRemoteVideoSource {
                activeVideoSources.append((.background, activeRemoteVideoSource))
            }
            if let activeLocalVideoSource = self.activeLocalVideoSource {
                activeVideoSources.append((.foreground, activeLocalVideoSource))
            }
        }
        let havePrimaryVideo = !activeVideoSources.isEmpty
        
        if havePrimaryVideo && self.hideControlsTimer == nil && !self.cameraOffNoticeState.isVisible {
            self.hideControlsTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 2.0, repeats: false, block: { [weak self] _ in
                guard let self else {
                    return
                }
                if !self.areControlsHidden {
                    self.areControlsHidden = true
                    self.displayEmojiTooltip = false
                    self.update(transition: .spring(duration: 0.4))
                }
            })
        }
        
        if #available(iOS 16.0, *) {
            if havePrimaryVideo, let pipVideoCallViewController = self.pipVideoCallViewController as? AVPictureInPictureVideoCallViewController {
                if self.pipController == nil {
                    let pipContentSource = AVPictureInPictureController.ContentSource(activeVideoCallSourceView: self, contentViewController: pipVideoCallViewController)
                    let pipController = AVPictureInPictureController(contentSource: pipContentSource)
                    self.pipController = pipController
                    pipController.canStartPictureInPictureAutomaticallyFromInline = true
                    pipController.delegate = self
                }
            } else if let pipController = self.pipController {
                self.pipController = nil
                
                if pipController.isPictureInPictureActive {
                    pipController.stopPictureInPicture()
                }
                
                if self.isPictureInPictureActive {
                    self.isPictureInPictureActive = false
                }
            }
        }
        
        self.pipView.isRenderingEnabled = self.isPictureInPictureActive
        self.pipView.video = self.activeRemoteVideoSource ?? self.activeLocalVideoSource
        if let pipVideoCallViewController = self.pipVideoCallViewController {
            if let video = self.pipView.video, let currentOutput = video.currentOutput {
                var rotatedResolution = currentOutput.resolution
                let resolvedRotationAngle = currentOutput.rotationAngle
                if resolvedRotationAngle == Float.pi * 0.5 || resolvedRotationAngle == Float.pi * 3.0 / 2.0 {
                    rotatedResolution = CGSize(width: rotatedResolution.height, height: rotatedResolution.width)
                }
                pipVideoCallViewController.preferredContentSize = rotatedResolution
            }
        }
        
        let currentAreControlsHidden = havePrimaryVideo && self.areControlsHidden
        
        let backgroundAspect: CGFloat = params.size.width / params.size.height
        let backgroundSizeNorm: CGFloat = 64.0
        let backgroundRenderingSize = CGSize(width: floor(backgroundSizeNorm * backgroundAspect), height: backgroundSizeNorm)
        let visualBackgroundFrame = backgroundFrame
        self.backgroundLayer.renderSpec = RenderLayerSpec(size: RenderSize(width: Int(backgroundRenderingSize.width), height: Int(backgroundRenderingSize.height)), edgeInset: 8)
        transition.setFrame(layer: self.backgroundLayer, frame: visualBackgroundFrame)
        transition.setFrame(layer: self.backgroundLayer.blurredLayer, frame: visualBackgroundFrame)
        transition.setFrame(layer: self.blobBackgroundLayer, frame: visualBackgroundFrame)
        
        let backgroundStateIndex: Int
        switch params.state.lifecycleState {
        case .requesting, .ringing, .connecting, .reconnecting:
            backgroundStateIndex = 0
        case let .active(activeState):
            if activeState.signalInfo.quality <= 0.2 {
                backgroundStateIndex = 2
            } else {
                backgroundStateIndex = 1
            }
        case .terminated:
            backgroundStateIndex = 0
        }
        self.backgroundLayer.update(stateIndex: backgroundStateIndex, isEnergySavingEnabled: params.state.isEnergySavingEnabled, transition: transition)
        
        let backgroundAlpha = self.isAnimatedOutToGroupCall ? 0.0 : 1.0
        if CGFloat(self.backgroundLayer.opacity) != backgroundAlpha {
            genericAlphaTransition.setAlpha(layer: self.backgroundLayer, alpha: backgroundAlpha, completion: { [weak self] _ in
                guard let self else {
                    return
                }
                if let animateOutToGroupCallCompletion = self.animateOutToGroupCallCompletion {
                    self.animateOutToGroupCallCompletion = nil
                    animateOutToGroupCallCompletion()
                }
            })
        }
        
        transition.setFrame(view: self.buttonGroupView, frame: CGRect(origin: CGPoint(), size: params.size))
        
        var isVideoButtonEnabled = false
        switch params.state.lifecycleState {
        case .active, .reconnecting:
            isVideoButtonEnabled = true
        default:
            isVideoButtonEnabled = false
        }
        
        var isTerminated = false
        switch params.state.lifecycleState {
        case .terminated:
            isTerminated = true
        default:
            break
        }
        
        var buttons: [ButtonGroupView.Button] = [
            ButtonGroupView.Button(content: .video(isActive: params.state.localVideo != nil), isEnabled: isVideoButtonEnabled && !isTerminated, action: { [weak self] in
                guard let self else {
                    return
                }
                self.dismissCameraOffNotice()
                self.videoAction?()
            }),
            ButtonGroupView.Button(content: .microphone(isMuted: params.state.isLocalAudioMuted), isEnabled: !isTerminated, action: { [weak self] in
                guard let self else {
                    return
                }
                self.microhoneMuteAction?()
            }),
            ButtonGroupView.Button(content: .end, isEnabled: !isTerminated, action: { [weak self] in
                guard let self else {
                    return
                }
                self.endCallAction?()
            })
        ]
        if self.activeLocalVideoSource != nil {
            buttons.insert(ButtonGroupView.Button(content: .flipCamera, isEnabled: !isTerminated, action: { [weak self] in
                guard let self else {
                    return
                }
                self.flipCameraAction?()
            }), at: 0)
        } else {
            buttons.insert(ButtonGroupView.Button(content: .speaker(audioOutput: params.state.audioOutput), isEnabled: !isTerminated && params.state.canSwitchAudioOutput, action: { [weak self] in
                guard let self else {
                    return
                }
                self.speakerAction?()
            }), at: 0)
        }
        
        var notices: [ButtonGroupView.Notice] = []
        if !isTerminated {
            if params.state.isLocalAudioMuted {
                notices.append(ButtonGroupView.Notice(id: AnyHashable(0 as Int), icon: "Call/CallToastMicrophone", text: params.state.strings.Call_YourMicrophoneOff))
            }
            if params.state.isRemoteAudioMuted {
                notices.append(ButtonGroupView.Notice(id: AnyHashable(1 as Int), icon: "Call/CallToastMicrophone", text: params.state.strings.Call_MicrophoneOff(params.state.shortName).string))
            }
            if self.cameraOffNoticeState.isVisible {
                let isVideoButtonActionable = isVideoButtonEnabled && !isTerminated
                notices.append(ButtonGroupView.Notice(id: AnyHashable(2 as Int), icon: "Call/CallToastCamera", text: params.state.strings.Call_CameraTooltip, closeAction: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.dismissCameraOffNotice()
                }, action: { [weak self] in
                    // "Tap here to turn on your camera": the video button's action, while that button can be pressed.
                    guard let self, isVideoButtonActionable else {
                        return
                    }
                    self.dismissCameraOffNotice()
                    self.videoAction?()
                }, tailTarget: .video))
            }
            if params.state.isRemoteBatteryLow {
                notices.append(ButtonGroupView.Notice(id: AnyHashable(3 as Int), icon: "Call/CallToastBattery", text: params.state.strings.Call_BatteryLow(params.state.shortName).string))
            }
        }
        
        /*var displayClose = false
        if case .terminated = params.state.lifecycleState {
            displayClose = true
        }*/
        let displayClose = false
        
        // The avatar, title, status and emoji key center in the band between the side insets when they differ (iPhone
        // Duo's side strip); the screen's center otherwise.
        let contentCenterX: CGFloat = params.insets.left != params.insets.right ? params.insets.left + (params.size.width - params.insets.left - params.insets.right) * 0.5 : params.size.width * 0.5
        let contentBottomInset = self.buttonGroupView.update(size: params.size, insets: params.insets, minWidth: wideContentWidth, controlsHidden: currentAreControlsHidden, displayClose: displayClose, strings: params.state.strings, buttons: buttons, notices: notices, isAnimatedOutToGroupCall: self.isAnimatedOutToGroupCall, transition: transition)
        
        var expandedEmojiKeyRect: CGRect?
        if self.isEmojiKeyExpanded {
            let emojiExpandedInfoView: EmojiExpandedInfoView
            var emojiExpandedInfoTransition = transition
            let alphaTransition: ComponentTransition
            if let current = self.emojiExpandedInfoView {
                emojiExpandedInfoView = current
                alphaTransition = genericAlphaTransition
            } else {
                emojiExpandedInfoTransition = emojiExpandedInfoTransition.withAnimation(.none)
                if !genericAlphaTransition.animation.isImmediate {
                    alphaTransition = genericAlphaTransition.withAnimation(.curve(duration: 0.1, curve: .easeInOut))
                } else {
                    alphaTransition = genericAlphaTransition
                }
                
                emojiExpandedInfoView = EmojiExpandedInfoView(title: params.state.strings.Call_EncryptedAlertTitle, text: params.state.strings.Call_EncryptedAlertText(params.state.shortName).string)
                self.emojiExpandedInfoView = emojiExpandedInfoView
                emojiExpandedInfoView.alpha = 0.0
                ComponentTransition.immediate.setScale(view: emojiExpandedInfoView, scale: 0.5)
                emojiExpandedInfoView.layer.anchorPoint = CGPoint(x: 0.5, y: 0.1)
                if let emojiView = self.emojiView {
                    self.insertSubview(emojiExpandedInfoView, belowSubview: emojiView)
                } else {
                    self.addSubview(emojiExpandedInfoView)
                }
                
                emojiExpandedInfoView.closeAction = { [weak self] in
                    guard let self else {
                        return
                    }
                    self.isEmojiKeyExpanded = false
                    self.update(transition: .spring(duration: 0.4))
                }
            }
            
            let emojiExpandedInfoSize = emojiExpandedInfoView.update(width: wideContentWidth, transition: emojiExpandedInfoTransition)
            let emojiExpandedInfoFrame = CGRect(origin: CGPoint(x: floor(contentCenterX - emojiExpandedInfoSize.width * 0.5), y: params.insets.top + 73.0), size: emojiExpandedInfoSize)
            emojiExpandedInfoTransition.setPosition(view: emojiExpandedInfoView, position: CGPoint(x: emojiExpandedInfoFrame.minX + emojiExpandedInfoView.layer.anchorPoint.x * emojiExpandedInfoFrame.width, y: emojiExpandedInfoFrame.minY + emojiExpandedInfoView.layer.anchorPoint.y * emojiExpandedInfoFrame.height))
            emojiExpandedInfoTransition.setBounds(view: emojiExpandedInfoView, bounds: CGRect(origin: CGPoint(), size: emojiExpandedInfoFrame.size))
            
            alphaTransition.setAlpha(view: emojiExpandedInfoView, alpha: self.isAnimatedOutToGroupCall ? 0.0 : 1.0)
            transition.setScale(view: emojiExpandedInfoView, scale: 1.0)
            
            expandedEmojiKeyRect = emojiExpandedInfoFrame
        } else {
            if let emojiExpandedInfoView = self.emojiExpandedInfoView {
                self.emojiExpandedInfoView = nil
                
                let alphaTransition: ComponentTransition
                if !genericAlphaTransition.animation.isImmediate {
                    alphaTransition = genericAlphaTransition.withAnimation(.curve(duration: 0.1, curve: .easeInOut))
                } else {
                    alphaTransition = genericAlphaTransition
                }
                
                alphaTransition.setAlpha(view: emojiExpandedInfoView, alpha: 0.0, completion: { [weak emojiExpandedInfoView] _ in
                    emojiExpandedInfoView?.removeFromSuperview()
                })
                transition.setScale(view: emojiExpandedInfoView, scale: 0.5)
            }
        }
        
        var isConferencePossible = false
        if case .active = params.state.lifecycleState, params.state.isConferencePossible {
            isConferencePossible = true
        }
        let conferenceButtonDiameter: CGFloat = 40.0
        let windowControlsInset = catalystWindowControlsInset(in: self, rowTop: params.insets.top + 3.0)
        let backButtonFrame: CGRect
        if let sideColumnBackButtonFrame = self.sideColumnBackButtonFrame {
            // iPhone Duo: the back button is a circle in the side strip, as every screen's is.
            let backButtonSize = self.backButtonView.updateCircle(text: params.state.strings.Common_Back, diameter: sideColumnBackButtonFrame.width)
            backButtonFrame = CGRect(origin: sideColumnBackButtonFrame.origin, size: backButtonSize)
        } else if windowControlsInset > 0.0 {
            let size = self.backButtonView.updateCircle(text: params.state.strings.Common_Back, diameter: conferenceButtonDiameter)
            let rightEdge = params.size.width - params.insets.right - 10.0 - (isConferencePossible ? conferenceButtonDiameter + 8.0 : 0.0)
            let fitsInTopRow = rightEdge - size.width >= windowControlsInset
            let x = fitsInTopRow ? rightEdge - size.width : params.size.width - params.insets.right - 10.0 - size.width
            let y = params.insets.top + (fitsInTopRow ? 3.0 : 47.0)
            backButtonFrame = CGRect(x: x, y: currentAreControlsHidden ? -size.height - 3.0 : y, width: size.width, height: size.height)
        } else {
            let backButtonSize = self.backButtonView.update(text: params.state.strings.Common_Back)
            
            let backButtonY: CGFloat
            if currentAreControlsHidden {
                backButtonY = -backButtonSize.height - 12.0
            } else {
                backButtonY = params.insets.top + 12.0
            }
            backButtonFrame = CGRect(origin: CGPoint(x: params.insets.left + 10.0, y: backButtonY), size: backButtonSize)
        }
        transition.setFrame(view: self.backButtonView, frame: backButtonFrame)
        genericAlphaTransition.setAlpha(view: self.backButtonView, alpha: (currentAreControlsHidden || self.isAnimatedOutToGroupCall) ? 0.0 : 1.0)
        
        
        if isConferencePossible {
            let conferenceButtonView: ConferenceButtonView
            var conferenceButtonTransition = transition
            if let current = self.conferenceButtonView {
                conferenceButtonView = current
            } else {
                conferenceButtonTransition = conferenceButtonTransition.withAnimation(.none)
                conferenceButtonView = ConferenceButtonView()
                conferenceButtonView.alpha = 0.0
                self.conferenceButtonView = conferenceButtonView
                self.addSubview(conferenceButtonView)
                
                conferenceButtonView.pressAction = { [weak self] in
                    guard let self else {
                        return
                    }
                    self.conferenceAddParticipant?()
                }
            }
            
            let conferenceButtonSize = CGSize(width: conferenceButtonDiameter, height: conferenceButtonDiameter)
            conferenceButtonView.update(size: conferenceButtonSize, transition: conferenceButtonTransition)
            
            let conferenceButtonY: CGFloat
            if currentAreControlsHidden {
                conferenceButtonY = -conferenceButtonSize.height - 3.0
            } else {
                conferenceButtonY = params.insets.top + 3.0
            }
            let conferenceButtonFrame = CGRect(origin: CGPoint(x: params.size.width - params.insets.right - 10.0 - conferenceButtonSize.width, y: conferenceButtonY), size: conferenceButtonSize)
            
            conferenceButtonTransition.setFrame(view: conferenceButtonView, frame: conferenceButtonFrame)
            genericAlphaTransition.setAlpha(view: conferenceButtonView, alpha: (currentAreControlsHidden || self.isAnimatedOutToGroupCall) ? 0.0 : 1.0)
        } else {
            if let conferenceButtonView = self.conferenceButtonView {
                self.conferenceButtonView = nil
                conferenceButtonView.removeFromSuperview()
            }
        }
        
        let collapsedAvatarSize: CGFloat = 136.0
        let blobSize: CGFloat = collapsedAvatarSize + 40.0
        
        let collapsedAvatarFrame = CGRect(origin: CGPoint(x: floor(contentCenterX - collapsedAvatarSize * 0.5), y: max(params.insets.top + 8.0, floor(params.size.height * 0.49) - 39.0 - collapsedAvatarSize)), size: CGSize(width: collapsedAvatarSize, height: collapsedAvatarSize))
        let expandedAvatarFrame = CGRect(origin: CGPoint(), size: params.size)
        // The main video's frame: the screen, or the half above the fold. A minimized video lays itself out inside a
        // frame of the whole screen, kept to its part by `minimizedVideoInsets`.
        let screenVideoFrame = CGRect(origin: CGPoint(), size: params.size)
        let expandedVideoFrame: CGRect
        if let fold = params.fold {
            expandedVideoFrame = CGRect(origin: CGPoint(), size: CGSize(width: params.size.width, height: max(1.0, fold.minY)))
        } else {
            expandedVideoFrame = screenVideoFrame
        }
        let avatarFrame = havePrimaryVideo ? expandedAvatarFrame : collapsedAvatarFrame
        let avatarCornerRadius = havePrimaryVideo ? params.screenCornerRadius : collapsedAvatarSize * 0.5
        
        var minimizedVideoInsets = UIEdgeInsets()
        minimizedVideoInsets.top = params.insets.top + (currentAreControlsHidden ? 0.0 : 60.0)
        minimizedVideoInsets.left = params.insets.left + 12.0
        minimizedVideoInsets.right = params.insets.right + 12.0
        minimizedVideoInsets.bottom = contentBottomInset + 12.0
        if let fold = params.fold {
            minimizedVideoInsets.top = fold.maxY + 12.0
        }
        let isMinimizedVideoCentered = params.fold != nil
        
        var validVideoContainerKeys: [VideoContainerView.Key] = []
        for i in 0 ..< activeVideoSources.count {
            let (videoContainerKey, videoSource) = activeVideoSources[i]
            validVideoContainerKeys.append(videoContainerKey)
            
            var animateIn = false
            let videoContainerView: VideoContainerView
            if let current = self.videoContainerViews.first(where: { $0.key == videoContainerKey }) {
                videoContainerView = current
            } else {
                animateIn = true
                videoContainerView = VideoContainerView(key: videoContainerKey, enableSharpening: params.state.enableVideoSharpening)
                switch videoContainerKey {
                case .foreground:
                    self.overlayContentsView.layer.addSublayer(videoContainerView.blurredContainerLayer)
                    
                    self.insertSubview(videoContainerView, belowSubview: self.overlayContentsView)
                    self.videoContainerViews.append(videoContainerView)
                case .background:
                    if !self.videoContainerViews.isEmpty {
                        self.overlayContentsView.layer.insertSublayer(videoContainerView.blurredContainerLayer, below: self.videoContainerViews[0].blurredContainerLayer)
                        
                        self.insertSubview(videoContainerView, belowSubview: self.videoContainerViews[0])
                        self.videoContainerViews.insert(videoContainerView, at: 0)
                    } else {
                        self.overlayContentsView.layer.addSublayer(videoContainerView.blurredContainerLayer)
                        
                        self.insertSubview(videoContainerView, belowSubview: self.overlayContentsView)
                        self.videoContainerViews.append(videoContainerView)
                    }
                }
                
                videoContainerView.pressAction = { [weak self] in
                    guard let self else {
                        return
                    }
                    self.swapLocalAndRemoteVideo = !self.swapLocalAndRemoteVideo
                    self.update(transition: .easeInOut(duration: 0.25))
                }
            }
            
            if videoContainerView.video !== videoSource {
                videoContainerView.video = videoSource
            }
            let isVideoPaused = videoSource === self.activeRemoteVideoSource && params.state.isRemoteVideoPaused
            
            let videoContainerFrame = i == 0 ? expandedVideoFrame : screenVideoFrame
            let videoContainerTransition = transition
            if animateIn {
                if i == 0 && self.videoContainerViews.count == 1 {
                    videoContainerView.layer.position = self.avatarTransformLayer.position
                    videoContainerView.layer.bounds = self.avatarTransformLayer.bounds
                    videoContainerView.alpha = 0.0
                    videoContainerView.blurredContainerLayer.position = self.avatarTransformLayer.position
                    videoContainerView.blurredContainerLayer.bounds = self.avatarTransformLayer.bounds
                    videoContainerView.blurredContainerLayer.opacity = 0.0
                    videoContainerView.update(size: self.avatarTransformLayer.bounds.size, insets: minimizedVideoInsets, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation, cornerRadius: self.avatarLayer.params?.cornerRadius ?? 0.0, controlsHidden: currentAreControlsHidden, isMinimized: false, isAnimatedOut: true, isMinimizedCentered: isMinimizedVideoCentered, isPaused: isVideoPaused, pausedTitle: params.state.strings.VoiceChat_VideoPaused, transition: .immediate)
                    ComponentTransition.immediate.setScale(view: videoContainerView, scale: self.currentAvatarAudioScale)
                    ComponentTransition.immediate.setScale(view: self.videoContainerBackgroundView, scale: self.currentAvatarAudioScale)
                } else {
                    videoContainerView.layer.position = videoContainerFrame.center
                    videoContainerView.layer.bounds = CGRect(origin: CGPoint(), size: videoContainerFrame.size)
                    videoContainerView.alpha = 0.0
                    videoContainerView.blurredContainerLayer.position = videoContainerFrame.center
                    videoContainerView.blurredContainerLayer.bounds = CGRect(origin: CGPoint(), size: videoContainerFrame.size)
                    videoContainerView.blurredContainerLayer.opacity = 0.0
                    videoContainerView.update(size: self.avatarTransformLayer.bounds.size, insets: minimizedVideoInsets, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation, cornerRadius: params.screenCornerRadius, controlsHidden: currentAreControlsHidden, isMinimized: i != 0, isAnimatedOut: i != 0, isMinimizedCentered: isMinimizedVideoCentered, isPaused: isVideoPaused, pausedTitle: params.state.strings.VoiceChat_VideoPaused, transition: .immediate)
                }
            }
            
            videoContainerTransition.setPosition(view: videoContainerView, position: videoContainerFrame.center)
            videoContainerTransition.setBounds(view: videoContainerView, bounds: CGRect(origin: CGPoint(), size: videoContainerFrame.size))
            videoContainerTransition.setScale(view: videoContainerView, scale: 1.0)
            videoContainerTransition.setPosition(layer: videoContainerView.blurredContainerLayer, position: videoContainerFrame.center)
            videoContainerTransition.setBounds(layer: videoContainerView.blurredContainerLayer, bounds: CGRect(origin: CGPoint(), size: videoContainerFrame.size))
            videoContainerTransition.setScale(layer: videoContainerView.blurredContainerLayer, scale: 1.0)
            videoContainerView.update(size: videoContainerFrame.size, insets: minimizedVideoInsets, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation, cornerRadius: params.screenCornerRadius, controlsHidden: currentAreControlsHidden, isMinimized: i != 0, isAnimatedOut: false, isMinimizedCentered: isMinimizedVideoCentered, isPaused: isVideoPaused, pausedTitle: params.state.strings.VoiceChat_VideoPaused, transition: videoContainerTransition)
            
            let alphaTransition: ComponentTransition
            switch transition.animation {
            case .none:
                alphaTransition = .immediate
            case let .curve(duration, _):
                if animateIn {
                    if i == 0 {
                        if self.videoContainerViews.count > 1 && self.videoContainerViews[1].isFillingBounds {
                            alphaTransition = .immediate
                        } else {
                            alphaTransition = transition
                        }
                    } else {
                        alphaTransition = .easeInOut(duration: min(0.1, duration))
                    }
                } else {
                    alphaTransition = transition
                }
            }
            
            let videoAlpha: CGFloat = self.isPictureInPictureActive ? 0.0 : 1.0
            alphaTransition.setAlpha(view: videoContainerView, alpha: videoAlpha)
            alphaTransition.setAlpha(layer: videoContainerView.blurredContainerLayer, alpha: videoAlpha)
        }
        
        var removedVideoContainerIndices: [Int] = []
        for i in 0 ..< self.videoContainerViews.count {
            let videoContainerView = self.videoContainerViews[i]
            if !validVideoContainerKeys.contains(videoContainerView.key) {
                removedVideoContainerIndices.append(i)
                
                if self.videoContainerViews.count == 1 || (i == 0 && !havePrimaryVideo) {
                    let alphaTransition: ComponentTransition = genericAlphaTransition
                    
                    videoContainerView.update(size: avatarFrame.size, insets: minimizedVideoInsets, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation, cornerRadius: avatarCornerRadius, controlsHidden: currentAreControlsHidden, isMinimized: false, isAnimatedOut: true, isMinimizedCentered: isMinimizedVideoCentered, isPaused: videoContainerView.isPaused, pausedTitle: params.state.strings.VoiceChat_VideoPaused, transition: transition)
                    transition.setPosition(layer: videoContainerView.blurredContainerLayer, position: avatarFrame.center)
                    transition.setBounds(layer: videoContainerView.blurredContainerLayer, bounds: CGRect(origin: CGPoint(), size: avatarFrame.size))
                    transition.setAlpha(layer: videoContainerView.blurredContainerLayer, alpha: 0.0)
                    transition.setPosition(view: videoContainerView, position: avatarFrame.center)
                    transition.setBounds(view: videoContainerView, bounds: CGRect(origin: CGPoint(), size: avatarFrame.size))
                    if videoContainerView.alpha != 0.0 {
                        alphaTransition.setAlpha(view: videoContainerView, alpha: 0.0, completion: { [weak videoContainerView] _ in
                            guard let videoContainerView else {
                                return
                            }
                            videoContainerView.removeFromSuperview()
                            videoContainerView.blurredContainerLayer.removeFromSuperlayer()
                        })
                        alphaTransition.setAlpha(layer: videoContainerView.blurredContainerLayer, alpha: 0.0)
                    }
                } else if i == 0 {
                    let alphaTransition = genericAlphaTransition
                    
                    alphaTransition.setAlpha(view: videoContainerView, alpha: 0.0, completion: { [weak videoContainerView] _ in
                        guard let videoContainerView else {
                            return
                        }
                        videoContainerView.removeFromSuperview()
                        videoContainerView.blurredContainerLayer.removeFromSuperlayer()
                    })
                    alphaTransition.setAlpha(layer: videoContainerView.blurredContainerLayer, alpha: 0.0)
                } else {
                    let alphaTransition = genericAlphaTransition
                    
                    alphaTransition.setAlpha(view: videoContainerView, alpha: 0.0, completion: { [weak videoContainerView] _ in
                        guard let videoContainerView else {
                            return
                        }
                        videoContainerView.removeFromSuperview()
                        videoContainerView.blurredContainerLayer.removeFromSuperlayer()
                    })
                    alphaTransition.setAlpha(layer: videoContainerView.blurredContainerLayer, alpha: 0.0)
                    
                    videoContainerView.update(size: params.size, insets: minimizedVideoInsets, interfaceOrientation: params.interfaceOrientation, deviceOrientation: params.deviceOrientation, cornerRadius: params.screenCornerRadius, controlsHidden: currentAreControlsHidden, isMinimized: true, isAnimatedOut: true, isMinimizedCentered: isMinimizedVideoCentered, isPaused: videoContainerView.isPaused, pausedTitle: params.state.strings.VoiceChat_VideoPaused, transition: transition)
                }
            }
        }
        for index in removedVideoContainerIndices.reversed() {
            self.videoContainerViews.remove(at: index)
        }
        
        if self.avatarLayer.image !== params.state.avatarImage {
            self.avatarLayer.image = params.state.avatarImage
        }
        
        transition.setPosition(layer: self.avatarTransformLayer, position: avatarFrame.center)
        transition.setBounds(layer: self.avatarTransformLayer, bounds: CGRect(origin: CGPoint(), size: avatarFrame.size))
        transition.setPosition(layer: self.avatarLayer, position: CGPoint(x: avatarFrame.width * 0.5, y: avatarFrame.height * 0.5))
        
        if havePrimaryVideo != self.avatarLayer.params?.isExpanded {
            if havePrimaryVideo {
                self.canAnimateAudioLevel = false
                self.audioLevel = 0.0
                self.currentAvatarAudioScale = 1.0
                transition.setScale(layer: self.avatarTransformLayer, scale: 1.0)
                transition.setScale(layer: self.blobTransformLayer, scale: 1.0)
            }
            transition.setBounds(layer: self.avatarLayer, bounds: CGRect(origin: CGPoint(), size: avatarFrame.size), completion: { [weak self] completed in
                guard let self, let params = self.params, completed else {
                    return
                }
                if !havePrimaryVideo {
                    switch params.state.lifecycleState {
                    case .terminated:
                        break
                    default:
                        self.canAnimateAudioLevel = true
                    }
                }
            })
        } else {
            transition.setBounds(layer: self.avatarLayer, bounds: CGRect(origin: CGPoint(), size: avatarFrame.size))
        }
        
        var expandedEmojiKeyOverlapsAvatar = false
        if let expandedEmojiKeyRect, collapsedAvatarFrame.insetBy(dx: -40.0, dy: -40.0).intersects(expandedEmojiKeyRect) {
            expandedEmojiKeyOverlapsAvatar = true
        }
        
        self.avatarLayer.update(size: collapsedAvatarFrame.size, isExpanded: havePrimaryVideo, cornerRadius: avatarCornerRadius, transition: transition)
        transition.setAlpha(layer: self.avatarLayer, alpha: (self.isAnimatedOutToGroupCall || (expandedEmojiKeyOverlapsAvatar && !havePrimaryVideo)) ? 0.0 : 1.0)
        transition.setScale(layer: self.avatarLayer, scale: (self.isAnimatedOutToGroupCall || expandedEmojiKeyOverlapsAvatar) ? 0.001 : 1.0)
        
        transition.setPosition(view: self.videoContainerBackgroundView, position: avatarFrame.center)
        transition.setBounds(view: self.videoContainerBackgroundView, bounds: CGRect(origin: CGPoint(), size: avatarFrame.size))
        transition.setScale(view: self.videoContainerBackgroundView, scale: 1.0)
        transition.setAlpha(view: self.videoContainerBackgroundView, alpha: havePrimaryVideo ? 1.0 : 0.0)
        self.videoContainerBackgroundView.update(cornerRadius: havePrimaryVideo ? params.screenCornerRadius : avatarCornerRadius, transition: transition)
        
        transition.setPosition(view: self.overlayContentsVideoContainerBackgroundView, position: avatarFrame.center)
        transition.setBounds(view: self.overlayContentsVideoContainerBackgroundView, bounds: CGRect(origin: CGPoint(), size: avatarFrame.size))
        transition.setAlpha(view: self.overlayContentsVideoContainerBackgroundView, alpha: havePrimaryVideo ? 1.0 : 0.0)
        self.overlayContentsVideoContainerBackgroundView.update(cornerRadius: havePrimaryVideo ? params.screenCornerRadius : avatarCornerRadius, transition: transition)
        
        let blobFrame = CGRect(origin: CGPoint(x: floor(avatarFrame.midX - blobSize * 0.5), y: floor(avatarFrame.midY - blobSize * 0.5)), size: CGSize(width: blobSize, height: blobSize))
        transition.setPosition(layer: self.blobTransformLayer, position: CGPoint(x: blobFrame.midX, y: blobFrame.midY))
        transition.setBounds(layer: self.blobTransformLayer, bounds: CGRect(origin: CGPoint(), size: blobFrame.size))
        transition.setPosition(layer: self.blobLayer, position: CGPoint(x: blobFrame.width * 0.5, y: blobFrame.height * 0.5))
        transition.setBounds(layer: self.blobLayer, bounds: CGRect(origin: CGPoint(), size: blobFrame.size))
        
        let displayAudioLevelBlob: Bool
        let titleString: String
        switch params.state.lifecycleState {
        case let .terminated(terminatedState):
            displayAudioLevelBlob = false
            
            self.titleView.contentMode = .center
            
            switch terminatedState.reason {
            case .busy:
                titleString = params.state.strings.Call_StatusBusy
            case .declined:
                titleString = params.state.strings.Call_StatusDeclined
            case .failed:
                titleString = params.state.strings.Call_StatusFailed
            case .hangUp:
                titleString = params.state.strings.Call_StatusEnded
            case .missed:
                titleString = params.state.strings.Call_StatusMissed
            }
        default:
            displayAudioLevelBlob = !params.state.isRemoteAudioMuted && !params.state.isEnergySavingEnabled
            
            self.titleView.contentMode = .scaleToFill
            titleString = params.state.name
        }
        
        if !displayAudioLevelBlob {
            genericAlphaTransition.setScale(layer: self.blobLayer, scale: 0.3)
            genericAlphaTransition.setAlpha(layer: self.blobLayer, alpha: 0.0)
            self.canAnimateAudioLevel = false
            self.audioLevel = 0.0
            self.currentAvatarAudioScale = 1.0
            transition.setScale(layer: self.avatarTransformLayer, scale: 1.0)
            transition.setScale(layer: self.blobTransformLayer, scale: 1.0)
        } else {
            genericAlphaTransition.setAlpha(layer: self.blobLayer, alpha: (self.isAnimatedOutToGroupCall || (expandedEmojiKeyOverlapsAvatar && !havePrimaryVideo)) ? 0.0 : 1.0)
            transition.setScale(layer: self.blobLayer, scale: (self.isAnimatedOutToGroupCall || expandedEmojiKeyOverlapsAvatar) ? 0.001 : 1.0)
            if !havePrimaryVideo {
                self.canAnimateAudioLevel = true
            }
        }
        
        genericAlphaTransition.setAlpha(layer: self.avatarTransformLayer, alpha: self.isAnimatedOutToGroupCall ? 0.0 : 1.0)
        genericAlphaTransition.setAlpha(layer: self.blobTransformLayer, alpha: self.isAnimatedOutToGroupCall ? 0.0 : 1.0)
        
        let titleSize = self.titleView.update(
            string: titleString,
            fontSize: 28.0,
            fontWeight: 0.0,
            color: .white,
            constrainedWidth: (params.insets.left != params.insets.right ? params.size.width - params.insets.left - params.insets.right : params.size.width) - 16.0 * 2.0,
            transition: transition
        )
        
        let statusState: StatusView.State
        switch params.state.lifecycleState {
        case .requesting:
            statusState = .waiting(.requesting)
        case .connecting:
            statusState = .waiting(.connecting)
        case .reconnecting:
            statusState = .waiting(.reconnecting)
        case .ringing:
            statusState = .waiting(.ringing)
        case let .active(activeState):
            statusState = .active(StatusView.ActiveState(startTimestamp: activeState.startTime, signalStrength: activeState.signalInfo.quality))
            
            if !self.processedInitialAudioLevelBump {
                self.processedInitialAudioLevelBump = true
                self.audioLevelBump = 2.0
                DispatchQueue.main.asyncAfter(deadline: DispatchTime.now() + 0.2, execute: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.audioLevelBump = 0.0
                })
            }
        case let .terminated(terminatedState):
            self.processedInitialAudioLevelBump = false
            statusState = .terminated(StatusView.TerminatedState(duration: terminatedState.duration))
        }
        
        if let previousState = self.statusView.state, previousState.key != statusState.key {
            let previousStatusView = self.statusView
            if !transition.animation.isImmediate {
                transition.setPosition(view: previousStatusView, position: CGPoint(x: previousStatusView.center.x, y: previousStatusView.center.y - 5.0))
                transition.setScale(view: previousStatusView, scale: 0.5)
                ComponentTransition.easeInOut(duration: 0.1).setAlpha(view: previousStatusView, alpha: 0.0, completion: { [weak previousStatusView] _ in
                    previousStatusView?.removeFromSuperview()
                })
            } else {
                previousStatusView.removeFromSuperview()
            }
                
            self.statusView = StatusView()
            self.insertSubview(self.statusView, aboveSubview: previousStatusView)
            self.statusView.requestLayout = { [weak self] in
                self?.update(transition: .immediate)
            }
        }
        
        let statusSize = self.statusView.update(strings: params.state.strings, state: statusState, transition: .immediate)
        
        let titleY: CGFloat
        if currentAreControlsHidden {
            titleY = -8.0 - titleSize.height - statusSize.height
        } else if havePrimaryVideo {
            var isActive = false
            if case .active = params.state.lifecycleState {
                isActive = true
            }
            titleY = privateCallScreenVideoTitleY(insetTop: params.insets.top, isActive: isActive, isBackButtonInTopRow: self.sideColumnBackButtonFrame == nil)
        } else {
            titleY = collapsedAvatarFrame.maxY + 39.0
        }
        var titleFrame = CGRect(
            origin: CGPoint(
                x: contentCenterX - titleSize.width * 0.5,
                y: titleY
            ),
            size: titleSize
        )
        genericAlphaTransition.setAlpha(view: self.titleView, alpha: (currentAreControlsHidden || self.isAnimatedOutToGroupCall || (havePrimaryVideo && self.isEmojiKeyExpanded)) ? 0.0 : 1.0)
        
        var emojiViewSizeValue: CGSize?
        var emojiTransition = transition
        var emojiAlphaTransition = genericAlphaTransition
        let emojiViewWasExpanded = self.emojiView?.isExpanded ?? false
        if case let .active(activeState) = params.state.lifecycleState {
            let emojiView: KeyEmojiView
            if let current = self.emojiView {
                emojiView = current
            } else {
                emojiTransition = transition.withAnimation(.none)
                emojiAlphaTransition = genericAlphaTransition.withAnimation(.none)
                emojiView = KeyEmojiView(emoji: activeState.emojiKey)
                self.emojiView = emojiView
                emojiView.pressAction = { [weak self] in
                    guard let self else {
                        return
                    }
                    if !self.isEmojiKeyExpanded {
                        self.isEmojiKeyExpanded = true
                        self.displayEmojiTooltip = false
                        self.update(transition: .spring(duration: 0.4))
                    }
                }
            }
            if emojiView.superview == nil {
                self.addSubview(emojiView)
                if !transition.animation.isImmediate {
                    emojiView.animateIn()
                }
            }
            emojiView.isUserInteractionEnabled = !self.isEmojiKeyExpanded
            
            let emojiViewSize = emojiView.update(isExpanded: self.isEmojiKeyExpanded, transition: emojiTransition)
            emojiViewSizeValue = emojiViewSize
            
            if self.isEmojiKeyExpanded {
                let emojiViewFrame = CGRect(origin: CGPoint(x: floor(contentCenterX - emojiViewSize.width * 0.5), y: params.insets.top + 93.0), size: emojiViewSize)
                
                if case let .curve(duration, curve) = transition.animation, !emojiViewWasExpanded {
                    let distance = CGPoint(x: emojiViewFrame.midX - emojiView.center.x, y: emojiViewFrame.midY - emojiView.center.y)
                    let positionKeyframes = generateParabollicMotionKeyframes(from: emojiView.center, to: emojiViewFrame.center, elevation: -distance.y * 0.8, duration: duration, curve: curve, reverse: false)
                    emojiView.center = emojiViewFrame.center
                    emojiView.layer.animateKeyframes(values: positionKeyframes.map { NSValue(cgPoint: $0) }, duration: duration, keyPath: "position", additive: false)
                } else {
                    emojiTransition.setPosition(view: emojiView, position: emojiViewFrame.center)
                }
                emojiTransition.setBounds(view: emojiView, bounds: CGRect(origin: CGPoint(), size: emojiViewFrame.size))
                if self.isAnimatedOutToGroupCall {
                    emojiAlphaTransition.setAlpha(view: emojiView, alpha: (currentAreControlsHidden || self.isAnimatedOutToGroupCall) ? 0.0 : 1.0)
                }
                
                if let emojiTooltipView = self.emojiTooltipView {
                    self.emojiTooltipView = nil
                    emojiTooltipView.animateOut(completion: { [weak emojiTooltipView] in
                        emojiTooltipView?.removeFromSuperview()
                    })
                }
            } else {
                // Inline mode handled after calculating status frame
            }
            
            emojiAlphaTransition.setAlpha(view: emojiView, alpha: 1.0)
        } else {
            if let emojiView = self.emojiView {
                self.emojiView = nil
                genericAlphaTransition.setAlpha(view: emojiView, alpha: 0.0, completion: { [weak emojiView] _ in
                    emojiView?.removeFromSuperview()
                })
            }
            if let emojiTooltipView = self.emojiTooltipView {
                self.emojiTooltipView = nil
                emojiTooltipView.animateOut(completion: { [weak emojiTooltipView] in
                    emojiTooltipView?.removeFromSuperview()
                })
            }
        }
        
        let keyNeedsSeparateRow = windowControlsInset > 0.0 && !self.isEmojiKeyExpanded && (emojiViewSizeValue?.width ?? 0.0) > backButtonFrame.minX - 8.0 - windowControlsInset
        let compactKeyY = max(params.insets.top + 47.0, backButtonFrame.maxY + 4.0)
        if havePrimaryVideo && !currentAreControlsHidden && windowControlsInset > 0.0 {
            let rowBottom = keyNeedsSeparateRow ? compactKeyY + (emojiViewSizeValue?.height ?? 0.0) : backButtonFrame.maxY
            titleFrame.origin.y = max(titleFrame.minY, rowBottom + 6.0)
        }
        transition.setFrame(view: self.titleView, frame: titleFrame)
        let statusFrame = CGRect(
            origin: CGPoint(
                x: contentCenterX - statusSize.width * 0.5,
                y: titleFrame.maxY + 4.0
            ),
            size: statusSize
        )
        if self.statusView.bounds.isEmpty {
            self.statusView.frame = statusFrame
            
            if !transition.animation.isImmediate {
                transition.animatePosition(view: self.statusView, from: CGPoint(x: 0.0, y: 5.0), to: CGPoint(), additive: true)
                transition.animateScale(view: self.statusView, from: 0.5, to: 1.0)
                ComponentTransition.easeInOut(duration: 0.15).animateAlpha(view: self.statusView, from: 0.0, to: 1.0)
            }
        } else {
            transition.setFrame(view: self.statusView, frame: statusFrame)
            genericAlphaTransition.setAlpha(view: self.statusView, alpha: (currentAreControlsHidden || self.isAnimatedOutToGroupCall || (havePrimaryVideo && self.isEmojiKeyExpanded)) ? 0.0 : 1.0)
        }
        
        if case .active = params.state.lifecycleState {
            if let emojiView = self.emojiView, !self.isEmojiKeyExpanded, let emojiViewSize = emojiViewSizeValue {
                let emojiViewY: CGFloat
                if currentAreControlsHidden {
                    emojiViewY = -8.0 - emojiViewSize.height
                } else {
                    emojiViewY = params.insets.top + 14.0
                }
                
                var emojiX = floor(contentCenterX - emojiViewSize.width * 0.5)
                if windowControlsInset > 0.0 && !keyNeedsSeparateRow {
                    emojiX = max(windowControlsInset, min(emojiX, backButtonFrame.minX - 8.0 - emojiViewSize.width))
                }
                let y = keyNeedsSeparateRow && !currentAreControlsHidden ? compactKeyY : emojiViewY
                let emojiViewFrame = CGRect(origin: CGPoint(x: emojiX, y: y), size: emojiViewSize)
                
                if case let .curve(duration, curve) = transition.animation, emojiViewWasExpanded {
                    let distance = CGPoint(x: emojiViewFrame.midX - emojiView.center.x, y: emojiViewFrame.midY - emojiView.center.y)
                    let positionKeyframes = generateParabollicMotionKeyframes(from: emojiViewFrame.center, to: emojiView.center, elevation: distance.y * 0.8, duration: duration, curve: curve, reverse: true)
                    emojiView.center = emojiViewFrame.center
                    emojiView.layer.animateKeyframes(values: positionKeyframes.map { NSValue(cgPoint: $0) }, duration: duration, keyPath: "position", additive: false)
                } else {
                    emojiTransition.setPosition(view: emojiView, position: emojiViewFrame.center)
                }
                emojiTransition.setBounds(view: emojiView, bounds: CGRect(origin: CGPoint(), size: emojiViewFrame.size))
                emojiAlphaTransition.setAlpha(view: emojiView, alpha: (currentAreControlsHidden || self.isAnimatedOutToGroupCall) ? 0.0 : 1.0)
                
                if self.displayEmojiTooltip {
                    let emojiTooltipView: EmojiTooltipView
                    var emojiTooltipTransition = transition
                    var animateIn = false
                    if let current = self.emojiTooltipView {
                        emojiTooltipView = current
                    } else {
                        emojiTooltipTransition = emojiTooltipTransition.withAnimation(.none)
                        emojiTooltipView = EmojiTooltipView(text: params.state.strings.Call_EncryptionKeyTooltip)
                        animateIn = true
                        self.emojiTooltipView = emojiTooltipView
                        self.addSubview(emojiTooltipView)
                    }
                    
                    let emojiTooltipSize = emojiTooltipView.update(constrainedWidth: (params.insets.left != params.insets.right ? params.size.width - params.insets.left - params.insets.right : params.size.width) - 32.0 * 2.0, subjectWidth: emojiViewSize.width * 0.5)
                    let emojiTooltipFrame = CGRect(origin: CGPoint(x: emojiViewFrame.minX + floor((emojiViewFrame.width - emojiTooltipSize.width) * 0.5), y: emojiViewFrame.maxY + 8.0), size: emojiTooltipSize)
                    emojiTooltipTransition.setFrame(view: emojiTooltipView, frame: emojiTooltipFrame)
                    
                    if animateIn && !transition.animation.isImmediate {
                        emojiTooltipView.animateIn()
                    }
                } else if let emojiTooltipView = self.emojiTooltipView {
                    self.emojiTooltipView = nil
                    emojiTooltipView.animateOut(completion: { [weak emojiTooltipView] in
                        emojiTooltipView?.removeFromSuperview()
                    })
                }
            }
        }
        
        if case let .active(activeState) = params.state.lifecycleState, activeState.signalInfo.quality <= 0.2, !self.isEmojiKeyExpanded, (!self.displayEmojiTooltip || !havePrimaryVideo) {
            let weakSignalView: WeakSignalView
            if let current = self.weakSignalView {
                weakSignalView = current
            } else {
                weakSignalView = WeakSignalView()
                self.weakSignalView = weakSignalView
                self.addSubview(weakSignalView)
            }
            let weakSignalSize = weakSignalView.update(strings: params.state.strings, constrainedSize: CGSize(width: params.size.width - 32.0, height: 100.0))
            let weakSignalY: CGFloat
            if currentAreControlsHidden {
                weakSignalY = params.insets.top + 2.0
            } else {
                weakSignalY = statusFrame.maxY + (havePrimaryVideo ? 12.0 : 12.0)
            }
            let weakSignalFrame = CGRect(origin: CGPoint(x: floor(contentCenterX - weakSignalSize.width * 0.5), y: weakSignalY), size: weakSignalSize)
            if weakSignalView.bounds.isEmpty {
                weakSignalView.frame = weakSignalFrame
                if !transition.animation.isImmediate {
                    ComponentTransition.immediate.setScale(view: weakSignalView, scale: 0.001)
                    weakSignalView.alpha = 0.0
                    transition.setScaleWithSpring(view: weakSignalView, scale: 1.0)
                }
            } else {
                transition.setFrame(view: weakSignalView, frame: weakSignalFrame)
            }
            transition.setAlpha(view: weakSignalView, alpha: self.isAnimatedOutToGroupCall ? 0.0 : 1.0)
        } else {
            if let weakSignalView = self.weakSignalView {
                self.weakSignalView = nil
                transition.setScale(view: weakSignalView, scale: 0.001)
                transition.setAlpha(view: weakSignalView, alpha: 0.0, completion: { [weak weakSignalView] _ in
                    weakSignalView?.removeFromSuperview()
                })
            }
        }
    }
}

/// Where the 1:1 call screen puts the peer's name over full-screen video, from the top of the screen.
///
/// The top row holds the back button (top-left) and, once the call is active, the key emoji and the conference button.
/// The name goes below that row whenever the row holds the back button or the key emoji, so a long name never runs into
/// "‹ Back" (wider in some languages) while the call is requesting, ringing or connecting, and does not move when the
/// call becomes active. iPhone Duo puts the back button in the side strip, which leaves the top row to the name until
/// the call is active.
public func privateCallScreenVideoTitleY(insetTop: CGFloat, isActive: Bool, isBackButtonInTopRow: Bool) -> CGFloat {
    if isActive || isBackButtonInTopRow {
        return insetTop + 2.0 + 54.0
    } else {
        return insetTop + 2.0
    }
}
