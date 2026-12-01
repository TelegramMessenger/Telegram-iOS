import Foundation
import UIKit
import Display
import AsyncDisplayKit
import ComponentFlow
import AttachmentUI
import SwiftSignalKit
import ViewControllerComponent
import ComponentDisplayAdapters
import TelegramPresentationData
import AccountContext
import ContextUI
import TelegramCore
import PresentationDataUtils
import Camera
import CameraLegacy
import MultilineTextComponent
import BlurredBackgroundComponent
import Photos
import LottieAnimationComponent
import TooltipUI
import MediaEditor
import BundleIconComponent
import CameraButtonComponent
import VolumeButtons
import TelegramNotices
import DeviceAccess
import MediaAssetsContext
import UndoUI
import MetalEngine
import ShareWithPeersScreen
import TelegramVoip
import TelegramCallsUI
import GlassBarButtonComponent
import PlainButtonComponent
import StoryContainerScreen

let videoRedColor = UIColor(rgb: 0xff3b30)
let collageGrids: [Camera.CollageGrid] = [
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 1), Camera.CollageGrid.Row(columns: 1)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 2)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 2), Camera.CollageGrid.Row(columns: 1)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 1), Camera.CollageGrid.Row(columns: 2)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 1), Camera.CollageGrid.Row(columns: 1), Camera.CollageGrid.Row(columns: 1)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 3)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 2), Camera.CollageGrid.Row(columns: 2)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 1), Camera.CollageGrid.Row(columns: 2), Camera.CollageGrid.Row(columns: 2)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 2), Camera.CollageGrid.Row(columns: 2), Camera.CollageGrid.Row(columns: 1)]),
    Camera.CollageGrid(rows: [Camera.CollageGrid.Row(columns: 2), Camera.CollageGrid.Row(columns: 2), Camera.CollageGrid.Row(columns: 2)])
]

struct CameraState: Equatable {
    enum CameraMode: Int32, Equatable {
        case photo
        case video
        case live
    }
    
    enum Recording: Equatable {
        case none
        case holding
        case handsFree
    }
    enum FlashTint: Equatable {
        case white
        case yellow
        case blue
        
        var color: UIColor {
            switch self {
            case .white:
                return .white
            case .yellow:
                return UIColor(rgb: 0xffed8c)
            case .blue:
                return UIColor(rgb: 0x8cdfff)
            }
        }
    }
    
    enum StreamingMode {
        case none
        case camera
        case rtmp
    }
    
    let mode: CameraMode
    let position: Camera.Position
    let flashMode: Camera.FlashMode
    let flashModeDidChange: Bool
    let flashTint: FlashTint
    let flashTintSize: CGFloat
    let recording: Recording
    let duration: Double
    let isDualCameraEnabled: Bool
    let isCollageEnabled: Bool
    let collageGrid: Camera.CollageGrid
    let collageProgress: Float
    let isStreaming: StreamingMode
    let isWaitingForStream: Bool
    
    func updatedMode(_ mode: CameraMode) -> CameraState {
        return CameraState(mode: mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedPosition(_ position: Camera.Position) -> CameraState {
        return CameraState(mode: self.mode, position: position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedFlashMode(_ flashMode: Camera.FlashMode) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: flashMode, flashModeDidChange: self.flashMode != flashMode, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedFlashTint(_ flashTint: FlashTint) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedFlashTintSize(_ size: CGFloat) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: size, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedRecording(_ recording: Recording) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedDuration(_ duration: Double) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedIsDualCameraEnabled(_ isDualCameraEnabled: Bool) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedIsCollageEnabled(_ isCollageEnabled: Bool) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedCollageGrid(_ collageGrid: Camera.CollageGrid) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedCollageProgress(_ collageProgress: Float) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: collageProgress, isStreaming: self.isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedIsStreaming(_ isStreaming: StreamingMode) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: isStreaming, isWaitingForStream: self.isWaitingForStream)
    }
    
    func updatedIsWaitingForStream(_ isWaitingForStream: Bool) -> CameraState {
        return CameraState(mode: self.mode, position: self.position, flashMode: self.flashMode, flashModeDidChange: self.flashModeDidChange, flashTint: self.flashTint, flashTintSize: self.flashTintSize, recording: self.recording, duration: self.duration, isDualCameraEnabled: self.isDualCameraEnabled, isCollageEnabled: self.isCollageEnabled, collageGrid: self.collageGrid, collageProgress: self.collageProgress, isStreaming: self.isStreaming, isWaitingForStream: isWaitingForStream)
    }
}

extension CameraState.CameraMode {
    var captureKind: CameraScreenCaptureKind {
        switch self {
        case .photo:
            return .photo
        case .video:
            return .video
        case .live:
            return .live
        }
    }
    
    init(_ kind: CameraScreenCaptureKind) {
        switch kind {
        case .photo:
            self = .photo
        case .video:
            self = .video
        case .live:
            self = .live
        }
    }
}

extension CameraScreenFlashKind {
    init(_ mode: Camera.FlashMode) {
        switch mode {
        case .on:
            self = .on
        case .auto:
            self = .auto
        default:
            self = .off
        }
    }
}

extension Camera.FlashMode {
    init(_ kind: CameraScreenFlashKind) {
        switch kind {
        case .off:
            self = .off
        case .on:
            self = .on
        case .auto:
            self = .auto
        }
    }
}

extension CameraCaptureMode {
    init?(_ mode: CameraState.CameraMode) {
        switch mode {
        case .photo:
            self = .photo
        case .video:
            self = .video
        case .live:
            return nil
        }
    }
    
    init(_ mode: ChatCameraRecordingCaptureModes.Mode) {
        switch mode {
        case .photo:
            self = .photo
        case .video:
            self = .video
        }
    }
}

extension CameraScreenAccessStatus {
    init(_ access: AccessType) {
        switch access {
        case .notDetermined:
            self = .notDetermined
        case .allowed:
            self = .allowed
        default:
            self = .denied
        }
    }
}

enum CameraScreenTransition {
    case animateIn
    case animateOut
    case finishedAnimateIn
    case flashModeChanged
}

private let cancelButtonTag = GenericComponentViewTag()
private let flashButtonTag = GenericComponentViewTag()
private let zoomControlTag = GenericComponentViewTag()
private let captureControlsTag = GenericComponentViewTag()
private let modeControlTag = GenericComponentViewTag()
private let galleryButtonTag = GenericComponentViewTag()
private let dualButtonTag = GenericComponentViewTag()
private let collageButtonTag = GenericComponentViewTag()
private let collageCarouselTag = GenericComponentViewTag()
private let disableCollageButtonTag = GenericComponentViewTag()

private final class CameraScreenComponent: CombinedComponent {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment
    
    let context: AccountContext
    let mode: CameraScreenImpl.Mode
    let cameraState: CameraState
    let cameraAuthorizationStatus: AccessType
    let microphoneAuthorizationStatus: AccessType
    let hasAppeared: Bool
    let isVisible: Bool
    let panelWidth: CGFloat
    let chatScreenLayout: CameraScreenChatScreenLayout?
    let resolvedCodePeer: EnginePeer?
    let batchCount: Int
    let animateFlipAction: ActionSlot<Void>
    let animateShutter: () -> Void
    let toggleCameraPositionAction: ActionSlot<Void>
    let dismissCollageSelection: ActionSlot<Void>
    let getController: () -> CameraScreenImpl?
    let present: (ViewController) -> Void
    let push: (ViewController) -> Void
    let completion: ActionSlot<Signal<CameraScreenImpl.Result, NoError>>
    let openResolvedPeer: (EnginePeer) -> Void
    
    init(
        context: AccountContext,
        mode: CameraScreenImpl.Mode,
        cameraState: CameraState,
        cameraAuthorizationStatus: AccessType,
        microphoneAuthorizationStatus: AccessType,
        hasAppeared: Bool,
        isVisible: Bool,
        panelWidth: CGFloat,
        chatScreenLayout: CameraScreenChatScreenLayout?,
        resolvedCodePeer: EnginePeer?,
        batchCount: Int,
        animateFlipAction: ActionSlot<Void>,
        animateShutter: @escaping () -> Void,
        toggleCameraPositionAction: ActionSlot<Void>,
        dismissCollageSelection: ActionSlot<Void>,
        getController: @escaping () -> CameraScreenImpl?,
        present: @escaping (ViewController) -> Void,
        push: @escaping (ViewController) -> Void,
        completion: ActionSlot<Signal<CameraScreenImpl.Result, NoError>>,
        openResolvedPeer: @escaping (EnginePeer) -> Void
    ) {
        self.context = context
        self.mode = mode
        self.cameraState = cameraState
        self.cameraAuthorizationStatus = cameraAuthorizationStatus
        self.microphoneAuthorizationStatus = microphoneAuthorizationStatus
        self.hasAppeared = hasAppeared
        self.isVisible = isVisible
        self.panelWidth = panelWidth
        self.chatScreenLayout = chatScreenLayout
        self.resolvedCodePeer = resolvedCodePeer
        self.batchCount = batchCount
        self.animateFlipAction = animateFlipAction
        self.animateShutter = animateShutter
        self.toggleCameraPositionAction = toggleCameraPositionAction
        self.dismissCollageSelection = dismissCollageSelection
        self.getController = getController
        self.present = present
        self.push = push
        self.completion = completion
        self.openResolvedPeer = openResolvedPeer
    }
    
    static func ==(lhs: CameraScreenComponent, rhs: CameraScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.mode != rhs.mode {
            return false
        }
        if lhs.cameraState != rhs.cameraState {
            return false
        }
        if lhs.cameraAuthorizationStatus != rhs.cameraAuthorizationStatus {
            return false
        }
        if lhs.microphoneAuthorizationStatus != rhs.microphoneAuthorizationStatus {
            return false
        }
        if lhs.hasAppeared != rhs.hasAppeared {
            return false
        }
        if lhs.isVisible != rhs.isVisible {
            return false
        }
        if lhs.chatScreenLayout != rhs.chatScreenLayout {
            return false
        }
        if lhs.panelWidth != rhs.panelWidth {
            return false
        }
        if lhs.resolvedCodePeer != rhs.resolvedCodePeer {
            return false
        }
        if lhs.batchCount != rhs.batchCount {
            return false
        }
        return true
    }
    
    final class State: ComponentState {
        enum ImageKey: Hashable {
            case cancel
            case flip
            case flashImage
            case topGradient
        }
        private var cachedImages: [ImageKey: UIImage] = [:]
        func image(_ key: ImageKey) -> UIImage {
            if let image = self.cachedImages[key] {
                return image
            } else {
                var image: UIImage
                switch key {
                case .cancel:
                    image = UIImage(bundleImageName: "Camera/CloseIcon")!.withRenderingMode(.alwaysTemplate)
                case .flip:
                    image = UIImage(bundleImageName: "Camera/FlipIcon")!.withRenderingMode(.alwaysTemplate)
                case .flashImage:
                    image = generateImage(CGSize(width: 393.0, height: 852.0), rotatedContext: { size, context in
                        context.clear(CGRect(origin: .zero, size: size))
                        
                        var locations: [CGFloat] = [0.0, 0.2, 0.6, 1.0]
                        let colors: [CGColor] = [UIColor(rgb: 0xffffff, alpha: 0.25).cgColor, UIColor(rgb: 0xffffff, alpha: 0.25).cgColor, UIColor(rgb: 0xffffff, alpha: 1.0).cgColor, UIColor(rgb: 0xffffff, alpha: 1.0).cgColor]
                        let colorSpace = CGColorSpaceCreateDeviceRGB()
                        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
                        
                        let center = CGPoint(x: size.width / 2.0, y: size.height / 2.0 - 10.0)
                        context.drawRadialGradient(gradient, startCenter: center, startRadius: 0.0, endCenter: center, endRadius: size.width, options: .drawsAfterEndLocation)
                    })!.withRenderingMode(.alwaysTemplate)
                case .topGradient:
                    if let gradientImage = UIImage(named: "Stories/PanelGradient"), let cgImage = gradientImage.cgImage {
                        image = UIImage(cgImage: cgImage, scale: 0.0, orientation: .down).stretchableImage(withLeftCapWidth: 0, topCapHeight: Int(gradientImage.size.height - 1.0))
                    } else {
                        image = UIImage()
                    }
                }
                cachedImages[key] = image
                return image
            }
        }
                
        private let context: AccountContext
        private let present: (ViewController) -> Void
        private let completion: ActionSlot<Signal<CameraScreenImpl.Result, NoError>>
        private let animateShutter: () -> Void
        private let animateFlipAction: ActionSlot<Void>
        private let getController: () -> CameraScreenImpl?
        
        private var resultDisposable = MetaDisposable()
                
        private var mediaAssetsContext: MediaAssetsContext?
        fileprivate var lastGalleryAsset: PHAsset?
        private var lastGalleryAssetsDisposable: Disposable?
        
        private var volumeButtonsListener: VolumeButtonsListener?
        private let volumeButtonsListenerShouldBeActive = ValuePromise<Bool>(false, ignoreRepeated: true)

        private var closeFriends = Promise<[EnginePeer]>()
        private var adminedChannels = Promise<[EnginePeer]>()
        private var storiesBlockedPeers: BlockedPeersContext?
        
        fileprivate var sendAsPeerId: EnginePeer.Id?
        fileprivate var isCustomTarget = false
        fileprivate var canLivestream = false
        
        private var privacy: EngineStoryPrivacy = EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: [])
        private var allowComments = true
        private var isForwardingDisabled = false
        private var pin = true
        private var paidMessageStars: Int64 = 0
        
        private(set) var liveStreamStory: EngineStoryItem?
        private(set) var liveStreamContent: StoryContentContext?
        private weak var liveStreamCall: PresentationGroupCall?
        private var liveStreamVideoCapturer: OngoingCallVideoCapturer?
        private var liveStreamVideoDisposable: Disposable?
        
        var cameraState: CameraState?
        var swipeHint: CaptureControlsComponent.SwipeHint = .none
        var isTransitioning = false
        
        var displayingFlashTint = false
        var previousFlashMode: Camera.FlashMode?
        
        var displayingCollageSelection = false
        private var didDisplayCollageDisableTooltip = false
        
        private let hapticFeedback = HapticFeedback()
        
        private let mode: CameraScreenImpl.Mode
        
        init(
            context: AccountContext,
            mode: CameraScreenImpl.Mode,
            present: @escaping (ViewController) -> Void,
            completion: ActionSlot<Signal<CameraScreenImpl.Result, NoError>>,
            animateShutter: @escaping () -> Void = {},
            animateFlipAction: ActionSlot<Void>,
            toggleCameraPositionAction: ActionSlot<Void>,
            dismissCollageSelection: ActionSlot<Void>,
            getController: @escaping () -> CameraScreenImpl?
        ) {
            self.context = context
            self.present = present
            self.completion = completion
            self.animateShutter = animateShutter
            self.animateFlipAction = animateFlipAction
            self.getController = getController
            self.mode = mode
            
            super.init()
                                   
            toggleCameraPositionAction.connect({ [weak self] in
                if let self {
                    self.togglePosition(self.animateFlipAction)
                }
            })
            
            dismissCollageSelection.connect({ [weak self] in
                if let self {
                    self.dismissCollageSelection()
                }
            })
            
            let storyControls = cameraScreenStoryControls(mode: mode.kind)
            if storyControls.recentGalleryAsset {
                Queue.concurrentDefaultQueue().async {
                    self.setupRecentAssetSubscription()
                }
            }
            
            if case .story = mode {
                self.canLivestream = true
            }
            
            if let controller = getController() {
                if controller.resumeLiveStream {
                    controller.updateCameraState({ $0.updatedMode(.live).updatedIsWaitingForStream(true) }, update: false, transition: .immediate)
                    self.startLiveStream(rtmp: false)
                }
                
                if let customTarget = controller.customTarget {
                    self.sendAsPeerId = customTarget
                    self.isCustomTarget = true
                    
                    let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: customTarget))
                    |> deliverOnMainQueue).start(next: { [weak self] peer in
                        guard let self else {
                            return
                        }
                        if case let .channel(channel) = peer, case .group = channel.info {
                            self.canLivestream = false
                            self.updated()
                        }
                    })
                }
                
                if storyControls.storyPrivacy {
                    let _ = (mediaEditorStoredState(engine: self.context.engine)
                    |> deliverOnMainQueue).start(next: { [weak self] state in
                        if let self, let privacy = state?.privacy {
                            self.privacy = privacy.privacy
                        }
                    })
                }
            }
        }
        
        deinit {
            self.lastGalleryAssetsDisposable?.dispose()
            self.resultDisposable.dispose()
            self.liveStreamVideoDisposable?.dispose()
        }
        
        func setupRecentAssetSubscription() {
            let mediaAssetsContext = MediaAssetsContext()
            self.mediaAssetsContext = mediaAssetsContext
            
            self.lastGalleryAssetsDisposable = (
                mediaAssetsContext.mediaAccess()
                |> mapToSignal { [weak mediaAssetsContext] status in
                    if case .authorized = status, let mediaAssetsContext {
                        return mediaAssetsContext.recentAssets()
                    } else {
                        return .complete()
                    }
                }
            |> map { fetchResult in
                return fetchResult?.lastObject
            }
            |> deliverOnMainQueue).start(next: { [weak self] asset in
                guard let self else {
                    return
                }
                self.lastGalleryAsset = asset
                self.updated(transition: .easeInOut(duration: 0.2))
            })
        }
        
        func requestMediaAccess(completion: @escaping () -> Void) {
            guard let mediaAssetsContext = self.mediaAssetsContext else {
                return
            }
            mediaAssetsContext.requestMediaAccess(completion: completion)
        }
        
        func setupVolumeButtonsHandler() {
            guard self.volumeButtonsListener == nil else {
                return
            }
            
            self.volumeButtonsListener = VolumeButtonsListener(
                sharedContext: self.context.sharedContext,
                isCameraSpecific: true,
                shouldBeActive: self.volumeButtonsListenerShouldBeActive.get(),
                upPressed: { [weak self] in
                    if let self {
                        self.handleVolumePressed()
                    }
                },
                upReleased: { [weak self] in
                    if let self {
                        self.handleVolumeReleased()
                    }
                },
                downPressed: { [weak self] in
                    if let self {
                        self.handleVolumePressed()
                    }
                },
                downReleased: { [weak self] in
                    if let self {
                        self.handleVolumeReleased()
                    }
                }
            )
        }
        
        var volumeButtonsListenerActive = false {
            didSet {
                guard self.volumeButtonsListenerActive != oldValue else {
                    return
                }
                if self.volumeButtonsListenerActive {
                    self.setupVolumeButtonsHandler()
                }
                self.volumeButtonsListenerShouldBeActive.set(self.volumeButtonsListenerActive)
            }
        }
        
        private var buttonPressTimestamp: Double?
        private var buttonPressTimer: SwiftSignalKit.Timer?
        private var isPressingButton = false
        
        private func handleVolumePressed() {
            guard let controller = self.getController(), let _ = controller.camera else {
                return
            }
            
            if case .live = controller.cameraState.mode {
                return
            }
            
            self.isPressingButton = false
            self.buttonPressTimestamp = CACurrentMediaTime()
            
            self.buttonPressTimer = SwiftSignalKit.Timer(timeout: cameraScreenHoldMinimumPressDuration(mode: self.mode.kind), repeat: false, completion: { [weak self] in
                if let self, let _ = self.buttonPressTimestamp {
                    if case .none = controller.cameraState.recording {
                        self.startVideoRecording(pressing: true)
                        self.isPressingButton = true
                    }
                    self.buttonPressTimestamp = nil
                    self.buttonPressTimer?.invalidate()
                    self.buttonPressTimer = nil
                }
            }, queue: Queue.mainQueue())
            self.buttonPressTimer?.start()
        }
        
        private func handleVolumeReleased() {
            guard let controller = self.getController(), let _ = controller.camera else {
                return
            }
            
            if case .live = controller.cameraState.mode {
                return
            }
            
            if case .none = controller.cameraState.recording {
                switch controller.cameraState.mode {
                case .photo:
                    self.takePhoto()
                case .video:
                    self.startVideoRecording(pressing: false)
                case .live:
                    break
                }
            } else {
                if self.isPressingButton, case .handsFree = controller.cameraState.recording {
                    
                } else {
                    self.stopVideoRecording()
                }
            }
            
            self.buttonPressTimer?.invalidate()
            self.buttonPressTimer = nil
            self.buttonPressTimestamp = nil
        }
        
        func updateCameraMode(_ mode: CameraState.CameraMode) {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            
            var isCollageEnabled = controller.cameraState.isCollageEnabled
            if mode == .live {
                if self.storiesBlockedPeers == nil {
                    self.storiesBlockedPeers = BlockedPeersContext(account: self.context.account, subject: .stories)
                    self.adminedChannels.set(.single([]) |> then(self.context.engine.peers.channelsForStories()))
                    self.closeFriends.set(self.context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.CloseFriends()))
                }
                
                self.displayingCollageSelection = false
                isCollageEnabled = false
            }
            let previousMode = controller.cameraState.mode
            let changesChatCaptureMode = self.mode.kind == .chat && previousMode != mode && CameraCaptureMode(mode) != nil
            if changesChatCaptureMode {
                controller.node.beginCaptureKindTransition()
            }
            controller.updateCameraState({ $0.updatedMode(mode).updatedIsCollageEnabled(isCollageEnabled) }, transition: .spring(duration: 0.3))
            
            var flashMode = controller.cameraState.flashMode
            if let updatedFlashMode = cameraScreenFlashModeAfterModeSwitch(mode: self.mode.kind, current: CameraScreenFlashKind(flashMode), to: mode.captureKind) {
                flashMode = Camera.FlashMode(updatedFlashMode)
                camera.setFlashMode(flashMode)
            }
            let flashOn = flashMode == .on
            
            if case .chat = self.mode, previousMode != mode, let captureMode = CameraCaptureMode(mode) {
                controller.node.resetFocusIndicator()
                controller.updateChatAudioSession(captureKind: mode.captureKind, isRecording: false)
                let _ = (camera.setCaptureMode(captureMode)
                |> deliverOnMainQueue).startStandalone(next: { [weak controller] _ in
                    guard let controller else {
                        return
                    }
                    controller.node.endCaptureKindTransition()
                    controller.updateChatAudioSession(captureKind: controller.cameraState.mode.captureKind, isRecording: controller.cameraState.recording != .none)
                })
                camera.setFlashMode(flashMode)
            }
            
            self.updateScreenBrightness(flashOn: flashOn)
        }
                
        func toggleFlashMode() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let nextFlashMode = cameraScreenNextFlashMode(mode: self.mode.kind, current: CameraScreenFlashKind(controller.cameraState.flashMode), captureKind: controller.cameraState.mode.captureKind)
            let flashOn = nextFlashMode == .on
            camera.setFlashMode(Camera.FlashMode(nextFlashMode))
            self.hapticFeedback.impact(.light)
            
            self.updateScreenBrightness(flashOn: flashOn)
        }
        
        func updateFlashTint(_ tint: CameraState.FlashTint?) {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            if let tint {
                controller.updateCameraState({ $0.updatedFlashTint(tint) }, transition: .easeInOut(duration: 0.2))
            } else {
                camera.setFlashMode(.off)
                self.updateScreenBrightness(flashOn: false)
            }
        }
        
        func updateFlashTintSize(_ size: CGFloat) {
            guard let controller = self.getController() else {
                return
            }
            
            controller.updateCameraState({ $0.updatedFlashTintSize(size) }, transition: .immediate)
        }
        
        func presentFlashTint() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            camera.setFlashMode(.on)
            
            self.displayingFlashTint = true
            self.updated(transition: .immediate)
            
            self.updateScreenBrightness(flashOn: true)
        }
        
        private var lastFlipTimestamp: Double?
        func togglePosition(_ action: ActionSlot<Void>) {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let lastFlipTimestamp = self.lastFlipTimestamp, currentTimestamp - lastFlipTimestamp < 1.0 {
                return
            }
            if let lastDualCameraTimestamp = self.lastDualCameraTimestamp, currentTimestamp - lastDualCameraTimestamp < 1.5 {
                return
            }
            self.lastFlipTimestamp = currentTimestamp
            
            camera.togglePosition()
            if case .chat = self.mode {
                controller.node.chatZoomScale = 1.0
                controller.node.resetFocusIndicator()
            }
            
            action.invoke(Void())
            
            self.hapticFeedback.impact(.light)
        }
        
        private var lastDualCameraTimestamp: Double?
        func toggleDualCamera() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let lastDualCameraTimestamp = self.lastDualCameraTimestamp, currentTimestamp - lastDualCameraTimestamp < 1.5 {
                return
            }
            if let lastFlipTimestamp = self.lastFlipTimestamp, currentTimestamp - lastFlipTimestamp < 1.0 {
                return
            }
            self.lastDualCameraTimestamp = currentTimestamp
            
            controller.node.dismissAllTooltips()
            let _ = ApplicationSpecificNotice.incrementStoriesDualCameraTip(accountManager: self.context.sharedContext.accountManager, count: 2).start()
            
            let isEnabled = !controller.cameraState.isDualCameraEnabled
            camera.setDualCameraEnabled(isEnabled)
            controller.updateCameraState({ $0.updatedIsDualCameraEnabled(isEnabled) }, transition: .easeInOut(duration: 0.1))
            
            self.hapticFeedback.impact(.light)
        }
        
        func dismissCollageSelection() {
            self.displayingCollageSelection = false
            self.updated(transition: .spring(duration: 0.3))
        }
        
        func toggleCollageCamera() {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let lastDualCameraTimestamp = self.lastDualCameraTimestamp, currentTimestamp - lastDualCameraTimestamp < 1.5 {
                return
            }
            if let lastFlipTimestamp = self.lastFlipTimestamp, currentTimestamp - lastFlipTimestamp < 1.0 {
                return
            }
            self.lastDualCameraTimestamp = currentTimestamp
            
            controller.node.dismissAllTooltips()
            
            if controller.cameraState.isDualCameraEnabled {
                camera.setDualCameraEnabled(false)
            }
            
            if controller.cameraState.isCollageEnabled {
                self.displayingCollageSelection = !self.displayingCollageSelection
                self.updated(transition: .spring(duration: 0.3))
            } else {
                let isEnabled = !controller.cameraState.isCollageEnabled
                self.displayingCollageSelection = isEnabled
                controller.updateCameraState({
                    $0.updatedIsCollageEnabled(isEnabled).updatedCollageProgress(0.0).updatedIsDualCameraEnabled(false)
                }, transition: .spring(duration: 0.3))

                if !self.didDisplayCollageDisableTooltip {
                    self.didDisplayCollageDisableTooltip = true
                    Queue.mainQueue().after(0.2) {
                        controller.node.presentCollageDisableTooltip()
                    }
                }
            }
            self.hapticFeedback.impact(.light)
        }
        
        func disableCollageCamera() {
            guard let controller = self.getController(), let _ = controller.camera else {
                return
            }
            
            self.displayingCollageSelection = false
            controller.updateCameraState({ $0.updatedIsCollageEnabled(false).updatedCollageProgress(0.0) }, transition: .spring(duration: 0.3))
            
            self.hapticFeedback.impact(.light)
        }
        
        func updateCollageGrid(_ grid: Camera.CollageGrid) {
            guard let controller = self.getController(), let _ = controller.camera else {
                return
            }
            
            self.displayingCollageSelection = false
            
            controller.updateCameraState({ $0.updatedCollageGrid(grid) }, transition: .spring(duration: 0.3))
            
            self.hapticFeedback.impact(.light)
        }
        
        func updateSwipeHint(_ hint: CaptureControlsComponent.SwipeHint) {
            guard hint != self.swipeHint else {
                return
            }
            self.swipeHint = hint
            self.updated(transition: .easeInOut(duration: 0.2))
        }
        
        var isRecording: Bool {
            return self.cameraState?.recording != CameraState.Recording.none
        }

        var isTakingPhoto = false
        func takePhoto() {
            guard let controller = self.getController(), let camera = controller.camera, let cameraState = self.cameraState else {
                return
            }
            guard !(self.isTakingPhoto && !cameraState.isCollageEnabled) else {
                return
            }
            if let chatBatch = controller.chatBatch, !chatBatch.acceptsCapture {
                return
            }
            
            self.animateShutter()
            
            self.isTakingPhoto = true
            
            controller.node.dismissAllTooltips()
            
            if self.displayingCollageSelection {
                self.displayingCollageSelection = false
                self.updated(transition: .spring(duration: 0.3))
            }
            controller.node.presentCollageManagementTooltipIfNeeded()
            
            let captureOrientation = controller.chatOrientationSampler?.orientation
            var unmirrorsResult = false
            if let chatParams = controller.mode.chatParams {
                unmirrorsResult = chatCameraUnmirrorsResult(isFront: controller.cameraState.position == .front, mirrorsFrontResult: chatParams.mirrorsFrontResult)
            }
            let takePhoto = { [weak self] in
                guard let self else {
                    return
                }
                camera.setCaptureOrientation(captureOrientation)
                let takePhoto = camera.takePhoto()
                |> mapToSignal { value -> Signal<CameraScreenImpl.Result, NoError> in
                    switch value {
                    case .began:
                        return .single(.pendingImage)
                    case let .finished(image, additionalImage, _):
                        if unmirrorsResult {
                            return .single(.image(CameraScreenImpl.Result.Image(image: chatCameraHorizontallyFlippedImage(image), additionalImage: additionalImage, additionalImagePosition: .topRight)))
                        }
                        return .single(.image(CameraScreenImpl.Result.Image(image: image, additionalImage: additionalImage, additionalImagePosition: .topRight)))
                    case .failed:
                        return .complete()
                    }
                }
                self.completion.invoke(takePhoto)
            }
            
            let isFrontCamera = controller.cameraState.position == .front || controller.cameraState.isDualCameraEnabled
            let isFlashOn = controller.cameraState.flashMode == .on
            
            if isFrontCamera && isFlashOn {
                let previousBrightness = mainWindowScreen.brightness
                mainWindowScreen.brightness = 1.0
                
                let flashController = CameraFrontFlashOverlayController(color: controller.cameraState.flashTint.color)
                controller.presentInGlobalOverlay(flashController)

                Queue.mainQueue().after(0.1, {
                    takePhoto()
                    
                    Queue.mainQueue().after(0.5, {
                        self.isTakingPhoto = false
                        
                        self.brightnessArguments = (CACurrentMediaTime(), 0.25, mainWindowScreen.brightness, previousBrightness)
                        self.animateBrightnessChange()
                        flashController.dismissAnimated()
                    })
                })
            } else {
                takePhoto()
                Queue.mainQueue().after(1.0) {
                    self.isTakingPhoto = false
                }
            }
        }
        
        private var initialBrightness: CGFloat?
        private var brightnessArguments: (Double, Double, CGFloat, CGFloat)?
        private var brightnessAnimator: ConstantDisplayLinkAnimator?
        
        func updateScreenBrightness(flashOn: Bool?) {
            guard let controller = self.getController() else {
                return
            }
            let isFrontCamera = controller.cameraState.position == .front
            let isVideo = controller.cameraState.mode == .video
            let isFlashOn = flashOn ?? (controller.cameraState.flashMode == .on)
            
            if isFrontCamera && isVideo && isFlashOn {
                if self.initialBrightness == nil {
                    self.initialBrightness = mainWindowScreen.brightness
                    self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, 1.0)
                    self.animateBrightnessChange()
                }
            } else {
                if let initialBrightness = self.initialBrightness {
                    self.initialBrightness = nil
                    self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                    self.animateBrightnessChange()
                }
            }
        }
        
        private func animateBrightnessChange() {
            if self.brightnessAnimator == nil {
                self.brightnessAnimator = ConstantDisplayLinkAnimator(update: { [weak self] in
                    self?.animateBrightnessChange()
                })
                self.brightnessAnimator?.isPaused = true
            }
            
            if let (startTime, duration, initial, target) = self.brightnessArguments {
                self.brightnessAnimator?.isPaused = false
                
                let t = CGFloat(max(0.0, min(1.0, (CACurrentMediaTime() - startTime) / duration)))
                let value = initial + (target - initial) * t
                
                mainWindowScreen.brightness = value
                
                if t >= 1.0 {
                    self.brightnessArguments = nil
                    self.brightnessAnimator?.isPaused = true
                    self.brightnessAnimator?.invalidate()
                    self.brightnessAnimator = nil
                }
            } else {
                self.brightnessAnimator?.isPaused = true
                self.brightnessAnimator?.invalidate()
                self.brightnessAnimator = nil
            }
        }
        
        func startVideoRecording(pressing: Bool) {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            guard case .none = controller.cameraState.recording else {
                return
            }
            if let chatParams = self.mode.chatParams, !cameraScreenAllowsHoldToRecord(mode: .chat, allowVideo: chatParams.allowVideo) {
                return
            }
            if let chatBatch = controller.chatBatch, !chatBatch.acceptsCapture {
                return
            }
                        
            controller.node.dismissAllTooltips()
            
            if self.displayingCollageSelection {
                self.displayingCollageSelection = false
                self.updated(transition: .spring(duration: 0.3))
            }
            
            let modeKind = self.mode.kind
            let chatCaptureModes: ChatCameraRecordingCaptureModes?
            if case .chat = self.mode {
                chatCaptureModes = chatCameraRecordingCaptureModes(captureKind: controller.cameraState.mode.captureKind)
            } else {
                chatCaptureModes = nil
            }
            camera.setCaptureOrientation(controller.chatOrientationSampler?.orientation)
            let recordingSignal: Signal<CameraRecordingData, CameraRecordingError>
            if let beforeRecording = chatCaptureModes?.beforeRecording {
                recordingSignal = camera.startRecording(captureMode: CameraCaptureMode(beforeRecording))
            } else {
                recordingSignal = camera.startRecording()
            }
            if let captureModes = chatCaptureModes {
                self.captureModeAfterRecording = captureModes.afterRecording.map { CameraCaptureMode($0) }
                self.hasChatRecordingData = false
                controller.updateChatAudioSession(captureKind: controller.cameraState.mode.captureKind, isRecording: true)
                controller.node.beginChatHoldZoom()
                controller.node.resetFocusIndicator()
            }
            let startRecording = { [weak self] in
                guard let self else {
                    return
                }

                self.resultDisposable.set((recordingSignal
                |> deliverOnMainQueue).start(next: { [weak self] recordingData in
                    if let self, let controller = self.getController() {
                        self.hasChatRecordingData = true
                        controller.updateCameraState({ $0.updatedDuration(recordingData.duration) }, transition: .easeInOut(duration: 0.1))
                        if cameraScreenShouldStopRecording(mode: modeKind, duration: recordingData.duration) {
                            self.stopVideoRecording()
                        }
                    }
                }))
            }
            
            controller.updateCameraState({ $0.updatedRecording(pressing ? .holding : .handsFree).updatedDuration(0.0) }, transition: .spring(duration: 0.4))
            
            self.animateShutter()
            
            startRecording()
        }
        
        private var captureModeAfterRecording: CameraCaptureMode?
        fileprivate var hasChatRecordingData = false
        
        private func restoreCaptureModeAfterRecording(camera: CameraProtocol) {
            guard case .chat = self.mode else {
                return
            }
            let captureMode = self.captureModeAfterRecording
            self.captureModeAfterRecording = nil
            let getController = self.getController
            let _ = ((captureMode.flatMap { camera.setCaptureMode($0) } ?? .single(Void()))
            |> deliverOnMainQueue).startStandalone(next: { _ in
                guard let controller = getController() else {
                    return
                }
                controller.updateChatAudioSession(captureKind: controller.cameraState.mode.captureKind, isRecording: controller.cameraState.recording != .none)
            })
        }
        
        func stopVideoRecording() {
            guard let controller = self.getController(), let camera = controller.camera, let cameraState = self.cameraState else {
                return
            }
            
            if case .chat = self.mode {
                self.resultDisposable.set(nil)
            }
            let restore = Atomic<Bool>(value: false)
            self.resultDisposable.set((camera.stopRecording()
            |> deliverOnMainQueue).start(next: { [weak self] result in
                if !restore.swap(true) {
                    self?.restoreCaptureModeAfterRecording(camera: camera)
                }
                if let self, case let .finished(mainResult, additionalResult, duration, positionChangeTimestamps, _) = result {
                    self.completion.invoke(.single(
                        .video(CameraScreenImpl.Result.Video(
                            videoPath: mainResult.path,
                            coverImage: mainResult.thumbnail,
                            mirror: mainResult.isMirrored,
                            additionalVideoPath: additionalResult?.path,
                            additionalCoverImage: additionalResult?.thumbnail,
                            dimensions: PixelDimensions(mainResult.dimensions),
                            duration: duration,
                            positionChangeTimestamps: positionChangeTimestamps,
                            additionalVideoPosition: .topRight
                        ))
                    ))
                }
                self?.getController()?.node.openDeferredChatReviewIfNeeded()
            }, completed: { [weak self] in
                if !restore.swap(true) {
                    self?.restoreCaptureModeAfterRecording(camera: camera)
                }
                self?.getController()?.node.openDeferredChatReviewIfNeeded()
            }))
            if cameraScreenTransitionsAfterVideoRecording(mode: self.mode.kind, isCollageEnabled: cameraState.isCollageEnabled) {
                self.isTransitioning = true
                Queue.mainQueue().after(1.25, {
                    self.isTransitioning = false
                    self.updated(transition: .immediate)
                })
            }
            
            controller.updateCameraState({ $0.updatedRecording(.none).updatedDuration(0.0) }, transition: .spring(duration: 0.4))
            
            if case .front = controller.cameraState.position, let initialBrightness = self.initialBrightness {
                self.initialBrightness = nil
                self.brightnessArguments = (CACurrentMediaTime(), 0.2, mainWindowScreen.brightness, initialBrightness)
                self.animateBrightnessChange()
            }
        }
        
        func lockVideoRecording() {
            guard let controller = self.getController() else {
                return
            }
            controller.updateCameraState({ $0.updatedRecording(.handsFree) }, transition: .spring(duration: 0.4))
        }
        
        fileprivate func presentStreamAsPeer() {
            let _ = combineLatest(
                queue: Queue.mainQueue(),
                self.adminedChannels.get(),
                self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
            ).start(next: { [weak self] sendAsPeers, accountPeer in
                guard let self, let accountPeer else {
                    return
                }
                var peers = [accountPeer]
                peers.append(contentsOf: sendAsPeers)
                
                let stateContext = ShareWithPeersScreen.StateContext(
                    context: self.context,
                    subject: .peers(peers: peers, peerId: self.sendAsPeerId),
                    liveStream: true,
                    editing: false
                )
                let _ = (stateContext.ready |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
                    guard let self, let controller = self.getController() else {
                        return
                    }
                    let peersController = ShareWithPeersScreen(
                        context: self.context,
                        initialPrivacy: EngineStoryPrivacy(base: .nobody, additionallyIncludePeers: []),
                        stateContext: stateContext,
                        completion: { _, _, _, _, _, _, _ in },
                        editCategory: { _, _, _, _ in },
                        editBlockedPeers: { _, _, _, _ in },
                        peerCompletion: { [weak self] peerId in
                            guard let self else {
                                return
                            }
                            self.sendAsPeerId = peerId
                            self.updated()
                        }
                    )
                    controller.push(peersController)
                })
            })
        }
        
        fileprivate func presentLiveSettings() {
            let stateContext = LiveStreamSettingsScreen.StateContext(
                context: self.context,
                mode: .create(
                    sendAsPeerId: self.sendAsPeerId,
                    isCustomTarget: self.isCustomTarget,
                    privacy: self.privacy,
                    allowComments: self.allowComments,
                    isForwardingDisabled: self.isForwardingDisabled,
                    pin: self.pin,
                    paidMessageStars: self.paidMessageStars
                ),
                closeFriends: self.closeFriends.get(),
                adminedChannels: self.adminedChannels.get(),
                blockedPeersContext: self.storiesBlockedPeers
            )
            let _ = (stateContext.ready |> filter { $0 } |> take(1) |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
                guard let self, let controller = self.getController() else {
                    return
                }
                let settingsController = LiveStreamSettingsScreen(
                    context: self.context,
                    stateContext: stateContext,
                    editCategory: { [weak self] privacy, allowComments, isForwardingDisabled, pin, paidMessageStars in
                        guard let self else {
                            return
                        }
                        self.openEditCategory(privacy: privacy, blockedPeers: false, completion: { [weak self] privacy in
                            guard let self else {
                                return
                            }
                            self.privacy = privacy
                            self.allowComments = allowComments
                            self.isForwardingDisabled = isForwardingDisabled
                            self.pin = pin
                            self.paidMessageStars = paidMessageStars
                            self.presentLiveSettings()
                        })
                    },
                    editBlockedPeers: { [weak self] privacy, allowComments, isForwardingDisabled, pin, paidMessageStars in
                        guard let self else {
                            return
                        }
                        self.openEditCategory(privacy: privacy, blockedPeers: true, completion: { [weak self] privacy in
                            guard let self else {
                                return
                            }
                            self.allowComments = allowComments
                            self.isForwardingDisabled = isForwardingDisabled
                            self.pin = pin
                            self.paidMessageStars = paidMessageStars
                            self.presentLiveSettings()
                        })
                    },
                    completion: { [weak self] result in
                        guard let self else {
                            return
                        }
                        self.sendAsPeerId = result.sendAsPeerId
                        self.privacy = result.privacy
                        self.allowComments = result.allowComments
                        self.isForwardingDisabled = result.isForwardingDisabled
                        self.pin = result.pin
                        self.paidMessageStars = result.paidMessageStars
                        if result.startRtmpStream {
                            self.startLiveStream(rtmp: true)
                        }
                    }
                )
                controller.push(settingsController)
            })
        }
        
        private func openEditCategory(privacy: EngineStoryPrivacy, blockedPeers: Bool, completion: @escaping (EngineStoryPrivacy) -> Void) {
            let subject: ShareWithPeersScreen.StateContext.Subject
            if blockedPeers {
                subject = .chats(blocked: true)
            } else if privacy.base == .nobody {
                subject = .chats(blocked: false)
            } else {
                subject = .contacts(base: privacy.base)
            }
            let stateContext = ShareWithPeersScreen.StateContext(
                context: self.context,
                subject: subject,
                editing: false,
                initialPeerIds: Set(privacy.additionallyIncludePeers),
                blockedPeersContext: self.storiesBlockedPeers
            )
            let _ = (stateContext.ready |> filter { $0 } |> take(1) |> deliverOnMainQueue).start(next: { [weak self] _ in
                guard let self, let controller = self.getController() else {
                    return
                }
                let categoryController = ShareWithPeersScreen(
                    context: self.context,
                    initialPrivacy: privacy,
                    stateContext: stateContext,
                    completion: { [weak self] _, result, _, _, peers, _, completed in
                        guard let self, completed else {
                            return
                        }
                        if blockedPeers {
                            let _ = self.storiesBlockedPeers?.updatePeerIds(result.additionallyIncludePeers).start()
                            completion(privacy)
                        } else if case .closeFriends = privacy.base {
                            let _ = self.context.engine.privacy.updateCloseFriends(peerIds: result.additionallyIncludePeers).start()
                            self.closeFriends.set(.single(peers))
                            completion(EngineStoryPrivacy(base: .closeFriends, additionallyIncludePeers: []))
                        } else {
                            completion(result)
                        }
                    },
                    editCategory: { _, _, _, _ in },
                    editBlockedPeers: { _, _, _, _ in }
                )
                controller.push(categoryController)
            })
        }
        
        private var storyListContext: PeerExpiringStoryListContext?
        func startLiveStream(rtmp: Bool) {
            guard let controller = self.getController() else {
                return
            }
            
            let peerId = self.sendAsPeerId ?? self.context.account.peerId
            
            let startNewLiveStream = { [weak self, weak controller] in
                guard let self, let controller else {
                    return
                }
                
                if rtmp {
                    controller.node.pauseCameraCapture()
                }
                
                controller.updateCameraState({ $0.updatedIsWaitingForStream(true) }, transition: .spring(duration: 0.4))
                
                let privacy = self.privacy
                let isForwardingDisabled = self.isForwardingDisabled
                let _ = (self.context.engine.messages.beginStoryLivestream(
                    peerId: peerId,
                    rtmp: rtmp,
                    privacy: privacy,
                    isForwardingDisabled: self.isForwardingDisabled,
                    messagesEnabled: self.allowComments,
                    sendPaidMessageStars: self.paidMessageStars
                )
                |> deliverOnMainQueue).start(next: { [weak self, weak controller] story in
                    guard let self else {
                        return
                    }
                    self.liveStreamStory = story
                    
                    controller?.updateCameraState({ $0.updatedIsStreaming(rtmp ? .rtmp : .camera).updatedIsWaitingForStream(false) }, transition: .spring(duration: 0.4))
                    self.updated(transition: .immediate)
                })
                
                let _ = updateMediaEditorStoredStateInteractively(engine: self.context.engine, { current in
                    if let current {
                        let updatedPrivacy: MediaEditorResultPrivacy
                        if let current = current.privacy {
                            updatedPrivacy = MediaEditorResultPrivacy(sendAsPeerId: peerId, privacy: privacy, timeout: current.timeout, isForwardingDisabled: isForwardingDisabled, pin: current.pin, folderIds: current.folderIds)
                        } else {
                            updatedPrivacy = MediaEditorResultPrivacy(sendAsPeerId: peerId, privacy: privacy, timeout: 86400, isForwardingDisabled: isForwardingDisabled, pin: false, folderIds: [])
                        }
                        return current.withUpdatedPrivacy(updatedPrivacy)
                    } else {
                        let privacy = MediaEditorResultPrivacy(sendAsPeerId: peerId, privacy: privacy, timeout: 86400, isForwardingDisabled: isForwardingDisabled, pin: false, folderIds: [])
                        return MediaEditorStoredState(privacy: privacy, textSettings: nil)
                    }
                }).start()
            }
            
            let _ = (self.context.engine.messages.storySubscriptions(isHidden: false)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak controller] subscriptions in
                guard let self else {
                    return
                }
                if subscriptions.accountItem?.hasLiveItems == true {
                    let storyList = PeerExpiringStoryListContext(account: self.context.account, peerId: peerId)
                    self.storyListContext = storyList
                    let _ = (storyList.state
                    |> filter { !$0.isLoading }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak self, weak controller] state in
                        guard let self else {
                            return
                        }
                        for item in state.items.reversed() {
                            if case let .item(item) = item, case let .liveStream(liveStream) = item.media {
                                self.liveStreamStory = item
                                controller?.updateCameraState({ $0.updatedIsStreaming(liveStream.kind == .rtmp ? .rtmp : .camera) }, transition: .spring(duration: 0.4))
                                self.updated(transition: .immediate)
                                return
                            }
                        }
                        startNewLiveStream()
                    })
                } else {
                    startNewLiveStream()
                }
            })
        }
        
        func endLiveStream() {
            guard let controller = self.getController() else {
                return
            }
                        
            if case let .liveStream(livestream) = self.liveStreamStory?.media, livestream.kind == .rtmp {
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                let alertController = textAlertController(
                    context: self.context,
                    forceTheme: defaultDarkColorPresentationTheme,
                    title: presentationData.strings.Camera_LiveStream_End_Title,
                    text: presentationData.strings.Camera_LiveStream_End_Text,
                    actions: [
                        TextAlertAction(type: .destructiveAction, title: presentationData.strings.Camera_LiveStream_End_End, action: { [weak self, weak controller] in
                            guard let self, let controller else {
                                return
                            }
                            let _ = self.liveStreamCall?.leave(terminateIfPossible: true).startStandalone()
                            controller.requestDismiss(animated: true)
                        }),
                        TextAlertAction(type: .genericAction, title: presentationData.strings.Camera_LiveStream_End_Leave, action: { [weak controller] in
                            guard let controller else {
                                return
                            }
                            controller.requestDismiss(animated: true)
                        }),
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {})
                    ],
                    actionLayout: .vertical
                )
                controller.present(alertController, in: .window(.root))
            } else {
                let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                let alertController = textAlertController(
                    context: self.context,
                    forceTheme: defaultDarkColorPresentationTheme,
                    title: presentationData.strings.Camera_LiveStream_End_Title,
                    text: presentationData.strings.Camera_LiveStream_End_Text,
                    actions: [
                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_Cancel, action: {}),
                        TextAlertAction(type: .destructiveAction, title: presentationData.strings.Camera_LiveStream_End_End, action: { [weak self, weak controller] in
                            guard let self, let controller else {
                                return
                            }
                            let _ = self.liveStreamCall?.leave(terminateIfPossible: true).startStandalone()
                            controller.requestDismiss(animated: true)
                        })
                    ]
                )
                controller.present(alertController, in: .window(.root))
            }
        }
        
        func setupLiveStreamCamera(call: PresentationGroupCall) {
            guard self.liveStreamVideoCapturer == nil, let call = call as? PresentationGroupCallImpl, let controller = self.getController(), let cameraState = self.cameraState else {
                return
            }
            self.liveStreamCall = call
                        
            let liveStreamMediaSource = controller.node.liveStreamMediaSource
            liveStreamMediaSource.setup(
                isDualCameraEnabled: cameraState.isDualCameraEnabled,
                dualCameraPosition: controller.node.pipPosition,
                position: cameraState.position
            )
            
            let videoCapturer = OngoingCallVideoCapturer(keepLandscape: false, isCustom: true)
            self.liveStreamVideoCapturer = videoCapturer
            
            self.liveStreamVideoDisposable = liveStreamMediaSource.addOnVideoUpdated { [weak self, weak liveStreamMediaSource] in
                guard let self, let liveStreamMediaSource, let videoCapturer = self.liveStreamVideoCapturer else {
                    return
                }
                if let pixelBuffer = liveStreamMediaSource.currentVideoOutput, let sampleBuffer = sampleBufferFromPixelBuffer(pixelBuffer: pixelBuffer) {
                    videoCapturer.injectSampleBuffer(sampleBuffer, rotation: .up, completion: {})
                }
            }
            Queue.mainQueue().after(0.1) {
                call.requestVideo(capturer: videoCapturer, useFrontCamera: false)
                call.setIsMuted(action: .unmuted)
            }
        }
        
        func updateZoom(fraction: CGFloat, isTablet: Bool) {
            guard let controller = self.getController(), let camera = controller.camera else {
                return
            }
            if case .chat = self.mode {
                controller.node.updateChatHoldZoom(travel: Float(isTablet ? fraction - 1.0 : fraction))
            } else {
                camera.setZoomLevel(fraction)
            }
        }
    }
    
    func makeState() -> State {
        return State(
            context: self.context,
            mode: self.mode,
            present: self.present,
            completion: self.completion,
            animateShutter: self.animateShutter,
            animateFlipAction: self.animateFlipAction,
            toggleCameraPositionAction: self.toggleCameraPositionAction,
            dismissCollageSelection: self.dismissCollageSelection,
            getController: self.getController
        )
    }
    
    static var body: Body {
        let topGradient = Child(Image.self)
        let placeholder = Child(PlaceholderComponent.self)
        let frontFlash = Child(Image.self)
        let cancelButton = Child(CameraButton.self)
        let endStreamButton = Child(GlassBarButtonComponent.self)
        let captureControls = Child(CaptureControlsComponent.self)
        let zoomControl = Child(ZoomComponent.self)
        let streamAsButton = Child(PlainButtonComponent.self)
        let flashButton = Child(CameraButton.self)
        let topFlipButton = Child(CameraButton.self)
        let flipButton = Child(CameraButton.self)
        let dualButton = Child(CameraButton.self)
        let collageButton = Child(CameraButton.self)
        let disableCollageButton = Child(CameraButton.self)
        let collageCarousel = Child(CollageIconCarouselComponent.self)
        let modeControl = Child(ModeComponent.self)
        let hintLabel = Child(HintLabelComponent.self)
        let collageReorderHint = Child(MultilineTextComponent.self)
        let flashTintControl = Child(FlashTintControlComponent.self)
        let timeBackground = Child(RoundedRectangle.self)
        let timeLabel = Child(MultilineTextComponent.self)
        
        let liveStream = Child(CameraLiveStreamComponent.self)
                
        return { context in
            let environment = context.environment[ViewControllerComponentContainer.Environment.self].value
            let component = context.component
            let state = context.state
            let controller = environment.controller
            let availableSize = context.availableSize
            
            state.cameraState = component.cameraState
            state.volumeButtonsListenerActive = component.hasAppeared && component.isVisible
            
            var isSticker = false
            var isAvatar = false
            if let controller = controller() as? CameraScreenImpl {
                if case .sticker = controller.mode {
                    isSticker = true
                } else if case .avatar = controller.mode {
                    isAvatar = true
                }
            }
            let modeKind = component.mode.kind
            let chatParams = component.mode.chatParams
            let storyControls = cameraScreenStoryControls(mode: modeKind)
            
            let isTablet: Bool
            if case .regular = environment.metrics.widthClass {
                isTablet = true
            } else {
                isTablet = false
            }
            
            let smallPanelWidth = min(component.panelWidth, 88.0)
            let panelWidth = min(component.panelWidth, 185.0)
            // The right panel of the tablet layout ends at the side strip where there is one (iPhone Duo's unfolded screen
            // in landscape: its top-right corner block and the strip below it).
            let rightPanelMaxX = availableSize.width - environment.safeInsets.right
            
            var controlsBottomInset: CGFloat = 0.0
            var previewOriginX: CGFloat = 0.0
            var previewWidth = availableSize.width
            var previewHeight = floorToScreenPixels(availableSize.width * 1.77778)
            if !isTablet, let placement = storyPreviewBandPlacement(containerSize: availableSize, safeInsets: environment.safeInsets) {
                previewOriginX = placement.x
                previewWidth = placement.size.width
                previewHeight = placement.size.height
            }
            if !isTablet {
                controlsBottomInset = storyCameraControlsBottomInset(containerHeight: availableSize.height, viewfinderHeight: previewHeight)
            }
            
            let hasAllRequiredAccess = cameraScreenHasAllRequiredAccess(mode: modeKind, camera: CameraScreenAccessStatus(component.cameraAuthorizationStatus), microphone: CameraScreenAccessStatus(component.microphoneAuthorizationStatus))
                        
            if !hasAllRequiredAccess {
                let accountContext = component.context
                let placeholder = placeholder.update(
                    component: PlaceholderComponent(
                        context: component.context,
                        mode: .denied,
                        action: {
                            accountContext.sharedContext.applicationBindings.openSettings()
                        }
                    ),
                    availableSize: CGSize(width: previewWidth, height: previewHeight),
                    transition: context.transition
                )
                context.add(placeholder
                    .position(CGPoint(x: previewOriginX + previewWidth / 2.0, y: environment.safeInsets.top + previewHeight / 2.0))
                    .clipsToBounds(true)
                    .cornerRadius(cameraScreenPlaceholderCornerRadius(mode: modeKind))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
            }
                        
            if case .holding = component.cameraState.recording {
                
            } else if case .chat = modeKind, hasAllRequiredAccess, case .back = component.cameraState.position, !state.isTransitioning, let controller = controller() as? CameraScreenImpl, let camera = controller.camera, camera.metrics.zoomLevels.count > 1 {
                let zoomScale = controller.node.chatZoomScale
                let zoomControl = zoomControl.update(
                    component: ZoomComponent(
                        availableValues: camera.metrics.zoomLevels,
                        value: zoomScale,
                        tag: zoomControlTag,
                        selected: { [weak controller] value in
                            controller?.node.updateChatZoomScale(value, animated: true)
                        }
                    ),
                    availableSize: context.availableSize,
                    transition: context.transition
                )
                context.add(zoomControl
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: component.chatScreenLayout?.zoomCenterY ?? (availableSize.height - zoomControl.size.height / 2.0 - 114.0 - environment.safeInsets.bottom)))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
            } else {
                let _ = zoomControl
//                let zoomControl = zoomControl.update(
//                    component: ZoomComponent(
//                        availableValues: state.camera.metrics.zoomLevels,
//                        value: 1.0,
//                        tag: zoomControlTag
//                    ),
//                    availableSize: context.availableSize,
//                    transition: context.transition
//                )
//                context.add(zoomControl
//                    .position(CGPoint(x: context.availableSize.width / 2.0, y: availableSize.height - zoomControl.size.height / 2.0 - 114.0 - environment.safeInsets.bottom))
//                    .appear(.default(alpha: true))
//                    .disappear(.default(alpha: true))
//                )
            }
            
            let displayFrontFlash = component.cameraState.recording != .none || component.cameraState.mode == .video || state.displayingFlashTint
            var controlsTintColor: UIColor = .white
            if case .front = component.cameraState.position, case .on = component.cameraState.flashMode, displayFrontFlash {
                let frontFlash = frontFlash.update(
                    component: Image(image: state.image(.flashImage), tintColor: component.cameraState.flashTint.color),
                    availableSize: availableSize,
                    transition: .easeInOut(duration: 0.2)
                )
                context.add(frontFlash
                    .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
                    .scale(1.5 - component.cameraState.flashTintSize * 0.5)
                    .appear(.default(alpha: true))
                    .disappear(ComponentTransition.Disappear({ view, transition, completion in
                        view.superview?.sendSubviewToBack(view)
                        transition.setAlpha(view: view, alpha: 0.0, completion: { _ in
                            completion()
                        })
                    }))
                )
                
                if !state.isTakingPhoto {
                    controlsTintColor = .black
                }
            }
            
            let shutterState: ShutterButtonState
            if state.isTransitioning {
                shutterState = .transition
            } else {
                switch component.cameraState.recording {
                case .handsFree:
                    shutterState = .stopRecording
                case .holding:
                    shutterState = .holdRecording(progress: cameraScreenHoldRecordingProgress(mode: modeKind, duration: component.cameraState.duration))
                case .none:
                    switch component.cameraState.mode {
                    case .photo:
                        shutterState = .generic
                    case .video:
                        shutterState = .video
                    case .live:
                        shutterState = .live(active: component.cameraState.isStreaming != .none, progress: component.cameraState.isWaitingForStream)
                    }
                }
            }
            
            let animateFlipAction = component.animateFlipAction
            let captureControlsAvailableSize: CGSize
            if isTablet {
                captureControlsAvailableSize = CGSize(width: panelWidth, height: availableSize.height)
            } else {
                captureControlsAvailableSize = availableSize
            }
            
            let captureControls = captureControls.update(
                component: CaptureControlsComponent(
                    context: component.context,
                    strings: environment.strings,
                    isTablet: isTablet,
                    isSticker: !cameraScreenAllowsHoldToRecord(mode: modeKind, allowVideo: chatParams?.allowVideo ?? true),
                    hasGallery: !isSticker && !isAvatar && chatParams == nil,
                    isChat: chatParams != nil,
                    holdMinimumPressDuration: cameraScreenHoldMinimumPressDuration(mode: modeKind),
                    hasAppeared: component.hasAppeared && hasAllRequiredAccess,
                    hasAccess: hasAllRequiredAccess,
                    hideControls: component.cameraState.collageProgress > 1.0 - .ulpOfOne,
                    controlsBottomInset: controlsBottomInset,
                    bottomRowPlacement: component.chatScreenLayout?.bottomRowPlacement,
                    collageProgress: component.cameraState.collageProgress,
                    collageCount: component.cameraState.isCollageEnabled ? component.cameraState.collageGrid.count : nil,
                    tintColor: controlsTintColor,
                    shutterState: shutterState,
                    lastGalleryAsset: state.lastGalleryAsset,
                    chatTrailingButton: cameraScreenChatTrailingButton(mode: modeKind, isTablet: isTablet, batchCount: component.batchCount),
                    resolvedCodePeer: state.isTakingPhoto || state.isRecording ? nil : component.resolvedCodePeer,
                    tag: captureControlsTag,
                    galleryButtonTag: galleryButtonTag,
                    shutterTapped: { [weak state] in
                        guard let state, let cameraState = state.cameraState else {
                            return
                        }
                        if case .none = cameraState.recording {
                            switch cameraState.mode {
                            case .photo:
                                state.takePhoto()
                            case .video:
                                state.startVideoRecording(pressing: false)
                            case .live:
                                state.startLiveStream(rtmp: false)
                            }
                        } else {
                            state.stopVideoRecording()
                        }
                    },
                    shutterPressed: { [weak state] in
                        guard let state, let cameraState = state.cameraState, case .none = cameraState.recording, cameraState.collageProgress < 1.0 - .ulpOfOne else {
                            return
                        }
                        state.startVideoRecording(pressing: true)
                    },
                    shutterReleased: { [weak state] in
                        guard let state, let cameraState = state.cameraState, cameraState.recording != .none else {
                            return
                        }
                        state.stopVideoRecording()
                    },
                    lockRecording: { [weak state] in
                        guard let state, let cameraState = state.cameraState, cameraState.recording != .none else {
                            return
                        }
                        state.lockVideoRecording()
                    },
                    flipTapped: { [weak state] in
                        guard let state else {
                            return
                        }
                        state.togglePosition(animateFlipAction)
                    },
                    showsCloseButton: cameraScreenShowsBottomCloseButton(mode: modeKind, isTablet: isTablet),
                    closeTapped: {
                        guard let controller = environment.controller() as? CameraScreenImpl else {
                            return
                        }
                        controller.requestCancel()
                    },
                    chatDoneTapped: {
                        guard let controller = environment.controller() as? CameraScreenImpl else {
                            return
                        }
                        controller.node.openChatReviewFromDone()
                    },
                    galleryTapped: { [weak state] in
                        guard let controller = environment.controller() as? CameraScreenImpl else {
                            return
                        }
                        state?.requestMediaAccess {
                            controller.presentGallery()
                        }
                    },
                    settingsTapped: { [weak state] in
                        if let state {
                            state.presentLiveSettings()
                        }
                    },
                    swipeHintUpdated: { [weak state] hint in
                        if let state {
                            state.updateSwipeHint(hint)
                        }
                    },
                    zoomUpdated: { [weak state] fraction in
                        if let state {
                            state.updateZoom(fraction: fraction, isTablet: isTablet)
                        }
                    },
                    flipAnimationAction: animateFlipAction,
                    openResolvedPeer: component.openResolvedPeer
                ),
                availableSize: captureControlsAvailableSize,
                transition: context.transition
            )
            
            let captureControlsPosition: CGPoint
            if isTablet {
                captureControlsPosition = CGPoint(x: rightPanelMaxX - panelWidth / 2.0, y: availableSize.height / 2.0)
            } else {
                captureControlsPosition = CGPoint(x: availableSize.width / 2.0, y: component.chatScreenLayout?.shutterCenterY ?? storyCameraShutterCenterY(containerHeight: availableSize.height, bottomInset: environment.safeInsets.bottom, controlsBottomInset: controlsBottomInset))
            }
            context.add(captureControls
                .position(captureControlsPosition)
            )
            
            if component.cameraState.mode == .live {
                let topGradient = topGradient.update(
                    component: Image(image: state.image(.topGradient)),
                    availableSize: CGSize(width: availableSize.width, height: 90.0),
                    transition: context.transition
                )
                context.add(topGradient
                    .position(CGPoint(x: availableSize.width * 0.5, y: max(environment.statusBarHeight + 5.0, environment.safeInsets.top) + topGradient.size.height / 2.0))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
            }
            
            if component.cameraState.mode == .live, component.cameraState.isStreaming != .none {
                let liveStream = liveStream.update(
                    component: CameraLiveStreamComponent(
                        context: component.context,
                        theme: environment.theme,
                        strings: environment.strings,
                        peerId: state.sendAsPeerId ?? component.context.account.peerId,
                        story: state.liveStreamStory,
                        statusBarHeight: environment.fullStatusBarHeight,
                        inputHeight: environment.inputHeight,
                        safeInsets: environment.safeInsets,
                        metrics: environment.metrics,
                        deviceMetrics: environment.deviceMetrics,
                        presentController: { c, a in
                            if let controller = controller() {
                                if c is UndoOverlayController || c is TooltipScreen {
                                    controller.present(c, in: .current, with: a)
                                } else {
                                    controller.present(c, in: .window(.root), with: a)
                                }
                            }
                        },
                        presentInGlobalOverlay: { c, a in
                            if let controller = controller() {
                                controller.presentInGlobalOverlay(c, with: a)
                            }
                        },
                        getController: {
                            return controller()
                        },
                        didSetupMediaStream: { [weak state] call in
                            state?.setupLiveStreamCamera(call: call)
                        }
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                context.add(liveStream
                    .position(CGPoint(x: availableSize.width / 2.0, y: availableSize.height / 2.0))
                )
            }
            
            var flashButtonPosition: CGPoint?
            let topControlSideInset: CGFloat = 9.0
            // iPhone Duo: the right-anchored top controls keep the right safe inset (the side strip, whose top
            // corner holds the status corner); it is 0 on every other phone, whose camera is portrait-only.
            let topControlRightInset: CGFloat = topControlSideInset + environment.safeInsets.right + environment.navigationBarTrailingButtonsInset
            let topControlVerticalInset: CGFloat = 12.0
            // The top row's top edge. Beside iPhone Duo's status island (unfolded portrait) its 44pt controls are centred
            // on the island's clock line (compact status height + 31), as the editors' are; elsewhere below the status bar.
            let topRowTop: CGFloat = environment.navigationBarTrailingButtonsInset > 0.0 ? environment.statusBarHeight + 31.0 - 22.0 : max(environment.statusBarHeight + 5.0, environment.safeInsets.top + topControlVerticalInset)
            let topButtonSpacing: CGFloat = 15.0
            
            if component.cameraState.mode == .live && component.cameraState.isStreaming == .none {
                let streamAsButton = streamAsButton.update(
                    component: PlainButtonComponent(
                        content: AnyComponent(
                            StreamAsComponent(
                                context: component.context,
                                peerId: state.sendAsPeerId ?? component.context.account.peerId,
                                isCustomTarget: state.isCustomTarget
                            )
                        ),
                        action: { [weak state] in
                            if let state {
                                state.presentStreamAsPeer()
                            }
                        },
                        isEnabled: !state.isCustomTarget,
                        animateAlpha: true,
                        animateScale: false
                    ),
                    availableSize: CGSize(width: 200.0, height: 40.0),
                    transition: .immediate
                )
                context.add(streamAsButton
                    .position(CGPoint(x: topControlSideInset + streamAsButton.size.width / 2.0 + 7.0, y: topRowTop + streamAsButton.size.height / 2.0 + 4.0))
                    .appear(ComponentTransition.Appear({ _, view, transition in
                        if let buttonView = view as? PlainButtonComponent.View, let view = buttonView.contentView as? StreamAsComponent.View, !transition.animation.isImmediate {
                            view.animateIn(transition: transition)
                        }
                    }))
                    .disappear(ComponentTransition.Disappear({ view, transition, completion in
                        if let buttonView = view as? PlainButtonComponent.View, let view = buttonView.contentView as? StreamAsComponent.View, !transition.animation.isImmediate {
                            view.animateOut(transition: transition, completion: completion)
                        } else {
                            completion()
                        }
                    }))
                )
            }
                        
            if case .none = component.cameraState.recording, !state.isTransitioning {
                if !state.displayingCollageSelection && component.cameraState.isStreaming == .none && cameraScreenShowsTopCancelButton(mode: modeKind, isTablet: isTablet) {
                    let cancelButton = cancelButton.update(
                        component: CameraButton(
                            content: AnyComponentWithIdentity(
                                id: "cancel",
                                component: AnyComponent(
                                    Image(
                                        image: state.image(.cancel),
                                        tintColor: controlsTintColor,
                                        size: CGSize(width: 40.0, height: 40.0)
                                    )
                                )
                            ),
                            action: {
                                guard let controller = controller() as? CameraScreenImpl else {
                                    return
                                }
                                controller.requestCancel()
                            },
                            accessibility: ComponentAccessibility(label: environment.strings.Common_Close)
                        ).tagged(cancelButtonTag),
                        availableSize: CGSize(width: 40.0, height: 40.0),
                        transition: .immediate
                    )
                    context.add(cancelButton
                        .position(CGPoint(x: isTablet ? smallPanelWidth / 2.0 : availableSize.width - topControlRightInset - cancelButton.size.width / 2.0, y: topRowTop + cancelButton.size.height / 2.0))
                        .appear(.default(scale: true))
                        .disappear(.default(scale: true))
                        .shadow(Shadow(color: UIColor(white: 0.0, alpha: 0.25), radius: 3.0, offset: .zero))
                    )
                }
                
                let flashContentComponent: AnyComponentWithIdentity<Empty>
                if component.hasAppeared {
                    let animationHint = context.transition.userData(CameraScreenTransition.self)
                    let shouldAnimateIcon = component.cameraState.flashModeDidChange && animationHint == .flashModeChanged
                    
                    let flashIconName: String
                    switch component.cameraState.flashMode {
                    case .off:
                        if let previousFlashMode = state.previousFlashMode, previousFlashMode == .on {
                            flashIconName = "flash_onToOff"
                        } else {
                            flashIconName = "flash_off"
                        }
                    case .on:
                        flashIconName = "flash_on"
                    case .auto:
                        flashIconName = "flash_auto"
                    @unknown default:
                        flashIconName = "flash_off"
                    }
                    state.previousFlashMode = component.cameraState.flashMode
                    
                    flashContentComponent = AnyComponentWithIdentity(
                        id: "animatedIcon",
                        component: AnyComponent(
                            LottieAnimationComponent(
                                animation: LottieAnimationComponent.AnimationItem(
                                    name: flashIconName,
                                    mode: shouldAnimateIcon ? .animating(loop: false) : .still(position: .end),
                                    range: nil,
                                    waitForCompletion: false
                                ),
                                colors: ["__allcolors__": controlsTintColor],
                                size: CGSize(width: 40.0, height: 40.0)
                            )
                        )
                    )
                } else {
                    flashContentComponent = AnyComponentWithIdentity(
                        id: "staticIcon",
                        component: AnyComponent(
                            BundleIconComponent(
                                name: "Camera/FlashOffIcon",
                                tintColor: controlsTintColor
                            )
                        )
                    )
                }
                
                if hasAllRequiredAccess {
                    let isStreaming = component.cameraState.mode == .live && component.cameraState.isStreaming != .none
                    var endStreamButtonWidth: CGFloat = 56.0
                    if isStreaming {
                        let endStreamButton = endStreamButton.update(
                            component: GlassBarButtonComponent(
                                size: nil,
                                backgroundColor: UIColor.black.withAlphaComponent(0.5),
                                isDark: true,
                                state: .glass,
                                component: AnyComponentWithIdentity(id: "label", component: AnyComponent(Text(text: environment.strings.Camera_LiveStream_End, font: Font.semibold(17.0), color: .white))),
                                action: { [weak state] _ in
                                    if let state {
                                        state.endLiveStream()
                                    }
                                }
                            ),
                            availableSize: CGSize(width: 120.0, height: 40.0),
                            transition: .immediate
                        )
                        context.add(endStreamButton
                            .position(CGPoint(x: availableSize.width - topControlRightInset - 3.0 - endStreamButton.size.width / 2.0, y: topRowTop + endStreamButton.size.height / 2.0))
                            .appear(.default(scale: true))
                            .disappear(.default(scale: true))
                        )
                        endStreamButtonWidth = endStreamButton.size.width
                    }
                    
                    let rightMostButtonWidth: CGFloat
                    if component.cameraState.mode == .live {
                        if component.cameraState.isStreaming != .none {
                            rightMostButtonWidth = -25.0 + (endStreamButtonWidth - 56.0) * 2.0
                        } else {
                            rightMostButtonWidth = -55.0
                        }
                    } else if state.displayingCollageSelection {
                        let disableCollageButton = disableCollageButton.update(
                            component: CameraButton(
                                content: AnyComponentWithIdentity(
                                    id: "disableCollage",
                                    component: AnyComponent(
                                        CollageIconComponent(
                                            grid: component.cameraState.collageGrid,
                                            crossed: true,
                                            isSelected: false,
                                            tintColor: controlsTintColor
                                        )
                                    )
                                ),
                                action: { [weak state] in
                                    if let state {
                                        state.disableCollageCamera()
                                    }
                                },
                                accessibility: ComponentAccessibility(label: environment.strings.VoiceOver_Camera_Collage, traits: .selected)
                            ).tagged(disableCollageButtonTag),
                            availableSize: CGSize(width: 40.0, height: 40.0),
                            transition: .immediate
                        )
                        context.add(disableCollageButton
                            .position(CGPoint(x: availableSize.width - topControlRightInset - disableCollageButton.size.width / 2.0 - 5.0, y: topRowTop + disableCollageButton.size.height / 2.0 + 2.0))
                            .appear(.default(scale: true))
                            .disappear(.default(scale: true))
                            .shadow(Shadow(color: UIColor(white: 0.0, alpha: 0.25), radius: 3.0, offset: .zero))
                        )
                        rightMostButtonWidth = disableCollageButton.size.width + 4.0
                    } else if component.cameraState.collageProgress > 1.0 - .ulpOfOne {
                        rightMostButtonWidth = 0.0
                    } else {
                        let flashButton = flashButton.update(
                            component: CameraButton(
                                content: flashContentComponent,
                                action: { [weak state] in
                                    if let state {
                                        state.toggleFlashMode()
                                    }
                                },
                                longTapAction: { [weak state] in
                                    if let state {
                                        state.presentFlashTint()
                                    }
                                },
                                accessibility: ComponentAccessibility(label: environment.strings.VoiceOver_Camera_Flash, value: {
                                    switch component.cameraState.flashMode {
                                    case .on:
                                        return environment.strings.Camera_FlashOn
                                    case .auto:
                                        return environment.strings.Camera_FlashAuto
                                    default:
                                        return environment.strings.Camera_FlashOff
                                    }
                                }())
                            ).tagged(flashButtonTag),
                            availableSize: CGSize(width: 40.0, height: 40.0),
                            transition: .immediate
                        )
                        
                        var position = CGPoint(x: isTablet ? rightPanelMaxX - smallPanelWidth / 2.0 : availableSize.width - topControlRightInset - flashButton.size.width / 2.0 - cameraScreenTopFlashTrailingOffset(mode: modeKind, isTablet: isTablet), y: topRowTop + flashButton.size.height / 2.0)
                        if let chatScreenLayout = component.chatScreenLayout {
                            position = CGPoint(x: availableSize.width / 2.0, y: chatScreenLayout.topRowCenterY)
                        }
                        flashButtonPosition = position
                        context.add(flashButton
                            .position(position)
                            .appear(.default(scale: true))
                            .disappear(.default(scale: true))
                            .shadow(Shadow(color: UIColor(white: 0.0, alpha: 0.25), radius: 3.0, offset: .zero))
                        )
                        rightMostButtonWidth = flashButton.size.width
                        
                        if cameraScreenShowsTopFlipButton(mode: modeKind, isTablet: isTablet, batchCount: component.batchCount) && component.cameraState.recording == .none {
                            let topFlipButton = topFlipButton.update(
                                component: CameraButton(
                                    content: AnyComponentWithIdentity(
                                        id: "flip",
                                        component: AnyComponent(
                                            Image(
                                                image: state.image(.flip),
                                                tintColor: controlsTintColor,
                                                size: CGSize(width: 40.0, height: 40.0)
                                            )
                                        )
                                    ),
                                    action: { [weak state] in
                                        state?.togglePosition(animateFlipAction)
                                    },
                                    accessibility: ComponentAccessibility(label: environment.strings.VoiceOver_Camera_SwitchCamera)
                                ),
                                availableSize: CGSize(width: 40.0, height: 40.0),
                                transition: .immediate
                            )
                            context.add(topFlipButton
                                .position(CGPoint(x: position.x - 50.0, y: position.y))
                                .appear(.default(scale: true))
                                .disappear(.default(scale: true))
                                .shadow(Shadow(color: UIColor(white: 0.0, alpha: 0.25), radius: 3.0, offset: .zero))
                            )
                        }
                    }
                    
                    if storyControls.dualCamera && !isTablet {
                        var nextButtonX = availableSize.width - topControlRightInset - rightMostButtonWidth / 2.0 - 100.0
                        if LegacyCameraImpl.shared.isDualCameraSupported(forRoundVideo: false) && !component.cameraState.isCollageEnabled && component.cameraState.isStreaming == .none {
                            let dualButton = dualButton.update(
                                component: CameraButton(
                                    content: AnyComponentWithIdentity(
                                        id: "dual",
                                        component: AnyComponent(
                                            DualIconComponent(
                                                isSelected: component.cameraState.isDualCameraEnabled,
                                                tintColor: controlsTintColor
                                            )
                                        )
                                    ),
                                    action: { [weak state] in
                                        if let state {
                                            state.toggleDualCamera()
                                        }
                                    },
                                    accessibility: ComponentAccessibility(label: environment.strings.VoiceOver_Camera_DualCamera, traits: component.cameraState.isDualCameraEnabled ? .selected : [])
                                ).tagged(dualButtonTag),
                                availableSize: CGSize(width: 40.0, height: 40.0),
                                transition: .immediate
                            )
                            context.add(dualButton
                                .position(CGPoint(x: nextButtonX, y: topRowTop + dualButton.size.height / 2.0 + 2.0))
                                .appear(.default(scale: true))
                                .disappear(.default(scale: true))
                                .shadow(Shadow(color: UIColor(white: 0.0, alpha: 0.25), radius: 3.0, offset: .zero))
                            )
                            
                            nextButtonX -= dualButton.size.width + topButtonSpacing
                        }
                        
                        if component.cameraState.mode == .live {
                            if component.cameraState.isStreaming == .camera {
                                let flipButton = flipButton.update(
                                    component: CameraButton(
                                        content: AnyComponentWithIdentity(
                                            id: "flip",
                                            component: AnyComponent(
                                                FlipButtonContentComponent(
                                                    action: animateFlipAction,
                                                    maskFrame: .zero,
                                                    tintColor: controlsTintColor
                                                )
                                            )
                                        ),
                                        minSize: CGSize(width: 44.0, height: 44.0),
                                        action: { [weak state] in
                                            if let state {
                                                state.togglePosition(animateFlipAction)
                                            }
                                        },
                                        accessibility: ComponentAccessibility(label: environment.strings.VoiceOver_Camera_SwitchCamera)
                                    ),
                                    availableSize: availableSize,
                                    transition: context.transition
                                )
                                context.add(flipButton
                                    .position(CGPoint(x: nextButtonX, y: topRowTop + flipButton.size.height / 2.0 - 4.0))
                                    .appear(.default(scale: true))
                                    .disappear(.default(scale: true))
                                )
                            }
                        } else {
                            let collageButton = collageButton.update(
                                component: CameraButton(
                                    content: AnyComponentWithIdentity(
                                        id: "collage",
                                        component: AnyComponent(
                                            CollageIconComponent(
                                                grid: component.cameraState.collageGrid,
                                                crossed: false,
                                                isSelected: component.cameraState.isCollageEnabled,
                                                tintColor: controlsTintColor
                                            )
                                        )
                                    ),
                                    action: { [weak state] in
                                        if let state {
                                            state.toggleCollageCamera()
                                        }
                                    },
                                    accessibility: ComponentAccessibility(label: environment.strings.VoiceOver_Camera_Collage, traits: component.cameraState.isCollageEnabled ? .selected : [])
                                ).tagged(collageButtonTag),
                                availableSize: CGSize(width: 40.0, height: 40.0),
                                transition: .immediate
                            )
                            if state.displayingCollageSelection {
                                nextButtonX += 48.0
                            }
                            var collageButtonX = nextButtonX
                            if rightMostButtonWidth.isZero {
                                collageButtonX = availableSize.width - topControlRightInset - collageButton.size.width / 2.0 - 54.0
                            }
                            context.add(collageButton
                                .position(CGPoint(x: collageButtonX, y: topRowTop + collageButton.size.height / 2.0 + 2.0))
                                .appear(.default(scale: true))
                                .disappear(.default(scale: true))
                                .shadow(Shadow(color: UIColor(white: 0.0, alpha: 0.25), radius: 3.0, offset: .zero))
                            )
                            nextButtonX -= collageButton.size.width
                            
                            if state.displayingCollageSelection {
                                let collageCarousel = collageCarousel.update(
                                    component: CollageIconCarouselComponent(
                                        grids: collageGrids.filter { $0 != component.cameraState.collageGrid },
                                        selected: { [weak state] grid in
                                            state?.updateCollageGrid(grid)
                                        }
                                    ),
                                    availableSize: CGSize(width: nextButtonX + 4.0, height: 40.0),
                                    transition: .immediate
                                )
                                context.add(collageCarousel
                                    .position(CGPoint(x: collageCarousel.size.width / 2.0, y: topRowTop + collageCarousel.size.height / 2.0 + 2.0))
                                    .appear(ComponentTransition.Appear({ _, view, transition in
                                        if let view = view as? CollageIconCarouselComponent.View, !transition.animation.isImmediate {
                                            view.animateIn()
                                        }
                                    }))
                                    .disappear(ComponentTransition.Disappear({ view, transition, completion in
                                        if let view = view as? CollageIconCarouselComponent.View, !transition.animation.isImmediate {
                                            view.animateOut(completion: completion)
                                        } else {
                                            completion()
                                        }
                                    }))
                                )
                            }
                        }
                    }
                }
            }
            
            if isTablet && hasAllRequiredAccess {
                let flipButton = flipButton.update(
                    component: CameraButton(
                        content: AnyComponentWithIdentity(
                            id: "flip",
                            component: AnyComponent(
                                FlipButtonContentComponent(
                                    action: animateFlipAction,
                                    maskFrame: .zero,
                                    tintColor: controlsTintColor
                                )
                            )
                        ),
                        minSize: CGSize(width: 44.0, height: 44.0),
                        action: { [weak state] in
                            if let state {
                                state.togglePosition(animateFlipAction)
                            }
                        },
                        accessibility: ComponentAccessibility(label: environment.strings.VoiceOver_Camera_SwitchCamera)
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                context.add(flipButton
                    .position(CGPoint(x: smallPanelWidth / 2.0, y: availableSize.height / 2.0))
                    .appear(.default(scale: true))
                    .disappear(.default(scale: true))
                )
            }
            
            let isVideoRecording = component.cameraState.recording != .none && (chatParams == nil || state.hasChatRecordingData)
            if isVideoRecording && !state.isTransitioning && !state.displayingCollageSelection {
                let durationString = cameraScreenTimecode(mode: modeKind, duration: component.cameraState.duration)
                let timeLabel = timeLabel.update(
                    component: MultilineTextComponent(
                        text: .plain(NSAttributedString(string: durationString, font: Font.with(size: 21.0, design: .camera), textColor: controlsTintColor)),
                        horizontalAlignment: .center,
                        textShadowColor: controlsTintColor == .black ? .clear : UIColor(rgb: 0x000000, alpha: 0.2)
                    ),
                    availableSize: context.availableSize,
                    transition: context.transition
                )
                
                let timePosition: CGPoint
                if isTablet {
                    timePosition = CGPoint(x: rightPanelMaxX - panelWidth / 2.0, y: availableSize.height / 2.0 - 97.0)
                } else {
                    timePosition = CGPoint(x: availableSize.width / 2.0, y: topRowTop + 20.0)
                }
                                
                if component.cameraState.recording != .none {
                    let timeBackground = timeBackground.update(
                        component: RoundedRectangle(color: videoRedColor, cornerRadius: 4.0),
                        availableSize: CGSize(width: timeLabel.size.width + 8.0, height: 28.0),
                        transition: context.transition
                    )
                    context.add(timeBackground
                        .position(timePosition)
                        .appear(.default(alpha: true))
                        .disappear(.default(alpha: true))
                    )
                }
                
                context.add(timeLabel
                    .position(timePosition)
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
                
                if case .holding = component.cameraState.recording, !isTablet {
                    let hintText: String?
                    switch state.swipeHint {
                    case .none:
                        hintText = " "
                    case .zoom:
                        hintText = environment.strings.Story_Camera_SwipeUpToZoom
                    case .lock:
                        hintText = environment.strings.Story_Camera_SwipeLeftToLock
                    case .releaseLock:
                        hintText = environment.strings.Story_Camera_SwipeLeftRelease
                    case .flip:
                        hintText = environment.strings.Story_Camera_SwipeRightToFlip
                    }
                    if let hintText {
                        let hintLabel = hintLabel.update(
                            component: HintLabelComponent(
                                text: hintText,
                                tintColor: controlsTintColor
                            ),
                            availableSize: availableSize,
                            transition: .immediate
                        )
                        context.add(hintLabel
                            .position(CGPoint(x: availableSize.width / 2.0, y: availableSize.height - environment.safeInsets.bottom - 136.0 + floorToScreenPixels(controlsBottomInset * 0.66)))
                            .appear(.default(alpha: true))
                            .disappear(.default(alpha: true))
                        )
                    }
                }
            }
            
            if !isTablet, component.cameraState.isCollageEnabled, component.cameraState.collageProgress > 1.0 - .ulpOfOne, case .none = component.cameraState.recording, !state.isTransitioning {
                let collageReorderHint = collageReorderHint.update(
                    component: MultilineTextComponent(
                        text: .plain(NSAttributedString(string: environment.strings.Camera_CollageReorderHint, font: Font.regular(13.0), textColor: UIColor(rgb: 0x8e8e93))),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0
                    ),
                    availableSize: CGSize(width: availableSize.width - 32.0, height: availableSize.height),
                    transition: context.transition
                )
                // Below the viewfinder, not above the bottom inset, which can be the home indicator's (iPhone Duo): a viewfinder
                // taller than the screen leaves no room for the hint, and it stays off screen as on home-button phones.
                context.add(collageReorderHint
                    .position(CGPoint(x: previewOriginX + previewWidth / 2.0, y: environment.safeInsets.top + previewHeight + 16.0 + collageReorderHint.size.height / 2.0))
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
            }

            let availableModes = cameraScreenAvailableModes(mode: modeKind, allowPhoto: chatParams?.allowPhoto ?? true, allowVideo: chatParams?.allowVideo ?? true, canLivestream: state.canLivestream, isTablet: isTablet).map { CameraState.CameraMode($0) }
            if cameraScreenShowsModeControl(mode: modeKind, availableModes: availableModes.map { $0.captureKind }), case .none = component.cameraState.recording, component.cameraState.isStreaming == .none && !state.isTransitioning && hasAllRequiredAccess && component.cameraState.collageProgress < 1.0 - .ulpOfOne {
                let availableModeControlSize: CGSize
                if isTablet {
                    availableModeControlSize = CGSize(width: floor(panelWidth), height: 120.0)
                } else {
                    availableModeControlSize = CGSize(width: availableSize.width - 140.0, height: availableSize.height)
                }
                
                let modeControl = modeControl.update(
                    component: ModeComponent(
                        isTablet: isTablet,
                        strings: environment.strings,
                        tintColor: controlsTintColor,
                        availableModes: availableModes,
                        currentMode: component.cameraState.mode,
                        updatedMode: { [weak state] mode in
                            if let state {
                                state.updateCameraMode(mode)
                            }
                        },
                        tag: modeControlTag
                    ),
                    availableSize: availableModeControlSize,
                    transition: context.transition
                )
                let modeControlPosition: CGPoint
                if isTablet {
                    modeControlPosition = CGPoint(x: rightPanelMaxX - panelWidth / 2.0, y: availableSize.height / 2.0 + modeControl.size.height + 26.0)
                } else {
                    modeControlPosition = CGPoint(x: availableSize.width / 2.0, y: component.chatScreenLayout?.modeRowCenterY ?? (availableSize.height - environment.safeInsets.bottom + modeControl.size.height / 2.0 + controlsBottomInset + 16.0))
                }
                context.add(modeControl
                    .position(modeControlPosition)
                    .appear(.default(alpha: true))
                    .disappear(.default(alpha: true))
                )
            }
            
            if let flashButtonPosition, state.displayingFlashTint {
                let flashTintControl = flashTintControl.update(
                    component: FlashTintControlComponent(
                        position: flashButtonPosition.offsetBy(dx: 0.0, dy: 27.0),
                        tint: component.cameraState.flashTint,
                        size: component.cameraState.flashTintSize,
                        update: { [weak state] tint in
                            state?.updateFlashTint(tint)
                        },
                        updateSize: { [weak state] size in
                            state?.updateFlashTintSize(size)
                        },
                        dismiss: { [weak state] in
                            state?.displayingFlashTint = false
                            state?.updated(transition: .easeInOut(duration: 0.2))
                        }
                    ),
                    availableSize: availableSize,
                    transition: context.transition
                )
                context.add(flashTintControl
                    .position(CGPoint(x: availableSize.width / 2.0, y: availableSize.height / 2.0))
                    .disappear(.default(alpha: true))
                )
            }
                        
            return availableSize
        }
    }
}

public struct CameraScreenEditorHandoffSlot {
    public let frame: CGRect
    public let hasGlass: Bool
    public let contentViews: [UIView]

    public init(frame: CGRect, hasGlass: Bool, contentViews: [UIView]) {
        self.frame = frame
        self.hasGlass = hasGlass
        self.contentViews = contentViews
    }
}

public struct CameraScreenEditorBottomHandoff {
    public let left: CameraScreenEditorHandoffSlot?
    public let middle: CameraScreenEditorHandoffSlot?
    public let right: CameraScreenEditorHandoffSlot?
    public let previewFrame: CGRect?
    public let didAdopt: () -> Void
}

public struct CameraScreenEditorReturnTargets {
    public let left: CGRect?
    public let middle: CGRect?
    public let right: CGRect?
    public let previewFrame: CGRect?
}

func cameraScreenUpdateSublayerTransform(layer: CALayer, transform: CATransform3D, transition: ContainedViewLayoutTransition) {
    switch transition {
    case .immediate:
        layer.removeAnimation(forKey: "sublayerTransform")
        layer.sublayerTransform = transform
    case let .animated(duration, curve):
        let initial = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
        layer.sublayerTransform = transform
        layer.animate(from: NSValue(caTransform3D: initial), to: NSValue(caTransform3D: transform), keyPath: "sublayerTransform", timingFunction: curve.timingFunction, duration: duration, delay: 0.0, mediaTimingFunction: curve.mediaTimingFunction, removeOnCompletion: true, additive: false)
    }
}

func cameraScreenAnimateBlur(layer: CALayer, fromRadius: CGFloat, toRadius: CGFloat, delay: Double = 0.0) {
    ComponentTransition.animateTransientBlur(layer: layer, fromRadius: fromRadius, toRadius: toRadius, duration: 0.2, delay: delay)
}

func cameraScreenHandoffIconView(name: String, size: CGSize) -> UIView {
    let view = UIImageView(image: generateTintedImage(image: UIImage(bundleImageName: name), color: .white))
    view.contentMode = .center
    view.frame = CGRect(origin: .zero, size: size)
    return view
}

private final class CameraChatDiscardReferenceContentSource: ContextReferenceContentSource {
    private weak var sourceView: UIView?

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        guard let sourceView = self.sourceView else {
            return nil
        }
        return ContextControllerReferenceViewInfo(referenceView: sourceView, contentAreaInScreenSpace: mainWindowScreenBounds, actionsPosition: .top)
    }
}

private final class CameraScreenPassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        if result === self {
            return nil
        }
        return result
    }
}

private class BlurView: UIVisualEffectView {
    private func setup() {
        for subview in self.subviews {
            if subview.description.contains("VisualEffectSubview") {
                subview.isHidden = true
            }
        }
        
        if let sublayer = self.layer.sublayers?[0], let filters = sublayer.filters {
            sublayer.backgroundColor = nil
            sublayer.isOpaque = false
            let allowedKeys: [String] = [
                "gaussianBlur"
            ]
            sublayer.filters = filters.filter { filter in
                guard let filter = filter as? NSObject else {
                    return true
                }
                let filterName = String(describing: filter)
                if !allowedKeys.contains(filterName) {
                    return false
                }
                return true
            }
        }
    }
    
    override var effect: UIVisualEffect? {
        get {
            return super.effect
        }
        set {
            super.effect = newValue
            self.setup()
        }
    }
    
    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        self.setup()
    }
}

public class CameraScreenImpl: ViewController, CameraScreen {
    public enum Mode: Equatable {
        case story
        case sticker
        case avatar
        case chat(ChatCameraParams)

        var kind: CameraScreenModeKind {
            switch self {
            case .story:
                return .story
            case .sticker:
                return .sticker
            case .avatar:
                return .avatar
            case .chat:
                return .chat
            }
        }

        var chatParams: ChatCameraParams? {
            if case let .chat(params) = self {
                return params
            }
            return nil
        }

        public static func ==(lhs: Mode, rhs: Mode) -> Bool {
            switch lhs {
            case .story, .sticker, .avatar:
                return lhs.kind == rhs.kind
            case let .chat(lhsParams):
                if case let .chat(rhsParams) = rhs {
                    return lhsParams.allowPhoto == rhsParams.allowPhoto && lhsParams.allowVideo == rhsParams.allowVideo && lhsParams.isSingleShot == rhsParams.isSingleShot && lhsParams.maxCount == rhsParams.maxCount && lhsParams.hasAudio == rhsParams.hasAudio && lhsParams.saveCapturedMedia == rhsParams.saveCapturedMedia && lhsParams.prefersFrontCamera == rhsParams.prefersFrontCamera && lhsParams.mirrorsFrontResult == rhsParams.mirrorsFrontResult && lhsParams.documentFrame == rhsParams.documentFrame && lhsParams.locksPortrait == rhsParams.locksPortrait && lhsParams.fixesCameraPosition == rhsParams.fixesCameraPosition
                }
                return false
            }
        }
    }
    
    public enum CameraMode {
        case photo
        case video
        case live
    }
    
    public enum PIPPosition: Int32 {
        case topLeft
        case topRight
        case bottomLeft
        case bottomRight
    }
    
    public enum Result {
        public struct Image {
            public let image: UIImage
            public let additionalImage: UIImage?
            public let additionalImagePosition: CameraScreenImpl.PIPPosition
            public let originalAssetIdentifier: String?

            public init(image: UIImage, additionalImage: UIImage?, additionalImagePosition: CameraScreenImpl.PIPPosition, originalAssetIdentifier: String? = nil) {
                self.image = image
                self.additionalImage = additionalImage
                self.additionalImagePosition = additionalImagePosition
                self.originalAssetIdentifier = originalAssetIdentifier
            }
        }
        
        public struct Video {
            public let videoPath: String
            public let coverImage: UIImage?
            public let mirror: Bool
            public let additionalVideoPath: String?
            public let additionalCoverImage: UIImage?
            public let dimensions: PixelDimensions
            public let duration: Double
            public let positionChangeTimestamps: [(Bool, Double)]
            public let additionalVideoPosition: CameraScreenImpl.PIPPosition
        }
        
        public struct VideoCollage {
            public struct Item {
                public enum Content {
                    case image(UIImage)
                    case video(String, Double)
                    case asset(PHAsset)
                }
                public let content: Content
                public let frame: CGRect
                public let contentScale: CGFloat
                public let contentOffset: CGPoint
            }
            public let items: [Item]
        }
        
        case pendingImage
        case image(Image)
        case video(Video)
        case videoCollage(VideoCollage)
        case collage(MediaEditorCollage)
        case asset(PHAsset)
        case draft(MediaEditorDraft)
        case assets([PHAsset])
        
        func withPIPPosition(_ position: CameraScreenImpl.PIPPosition) -> Result {
            switch self {
            case let .image(result):
                return .image(Image(image: result.image, additionalImage: result.additionalImage, additionalImagePosition: position, originalAssetIdentifier: result.originalAssetIdentifier))
            case let .video(result):
                return .video(Video(videoPath: result.videoPath, coverImage: result.coverImage, mirror: result.mirror, additionalVideoPath: result.additionalVideoPath, additionalCoverImage: result.additionalCoverImage, dimensions: result.dimensions, duration: result.duration, positionChangeTimestamps: result.positionChangeTimestamps, additionalVideoPosition: position))
            default:
                return self
            }
        }
    }
    
    public final class TransitionIn {
        public weak var sourceView: UIView?
        public let sourceRect: CGRect
        public let sourceCornerRadius: CGFloat
        public let useFillAnimation: Bool
        
        public init(
            sourceView: UIView,
            sourceRect: CGRect,
            sourceCornerRadius: CGFloat,
            useFillAnimation: Bool
        ) {
            self.sourceView = sourceView
            self.sourceRect = sourceRect
            self.sourceCornerRadius = sourceCornerRadius
            self.useFillAnimation = useFillAnimation
        }
    }
    
    public final class TransitionOut {
        public weak var destinationView: UIView?
        public let destinationRect: CGRect
        public let destinationCornerRadius: CGFloat
        public let completion: (() -> Void)?
        
        public init(
            destinationView: UIView,
            destinationRect: CGRect,
            destinationCornerRadius: CGFloat,
            completion: (() -> Void)? = nil
        ) {
            self.destinationView = destinationView
            self.destinationRect = destinationRect
            self.destinationCornerRadius = destinationCornerRadius
            self.completion = completion
        }
    }

    fileprivate final class Node: ViewControllerTracingNode, ASGestureRecognizerDelegate {
        private weak var controller: CameraScreenImpl?
        private let context: AccountContext
        private let cameraImpl: CameraImpl
        fileprivate var camera: CameraProtocol?
        private let updateState: ActionSlot<CameraState>
        private let toggleCameraPositionAction: ActionSlot<Void>
        fileprivate let dismissCollageSelection: ActionSlot<Void>
        
        fileprivate let backgroundView: UIView
        fileprivate let containerView: UIView
        fileprivate let componentHost: ComponentView<ViewControllerComponentContainer.Environment>
        fileprivate let codeFrameView: CameraCodeFrameView
        private let focusCrosshairsView: FocusCrosshairsView
        private let previewContainerView: UIView
        private var chatPreviewTransformView: UIView?
        private var chatInterfaceView: UIView?
        private var chatInterfaceBlurRadius: CGFloat = 0.0
        private var chatInterfaceDismissedInteractively = false
        
        private let collageContainerView: UIView
        private var collageView: CameraCollageView?
        private let mainPreviewContainerView: PortalSourceView
        fileprivate var mainPreviewView: CameraSimplePreviewView
        private let mainPreviewAnimationWrapperView: UIView
        
        private let additionalPreviewContainerView: UIView
        fileprivate var additionalPreviewView: CameraSimplePreviewView
        
        fileprivate let previewBlurView: BlurView
        fileprivate let mainPreviewBlurView: BlurView
        private var mainPreviewSnapshotView: UIView?
        private var additionalPreviewSnapshotView: UIView?
        fileprivate let previewFrameLeftDimView: UIView
        fileprivate let previewFrameRightDimView: UIView
        fileprivate var documentFrameTopDimView: UIView?
        fileprivate var documentFrameBottomDimView: UIView?
        fileprivate let transitionDimView: UIView
        fileprivate let transitionCornersView: UIImageView
        private var transitionCornersRadii: CornerRadii?

        private var cameraStateDisposable: Disposable?
        private var changingPositionDisposable: Disposable?
        private var appliedDualCamera = false
        
        fileprivate var collage: CameraCollage?
        private var collageStateDisposable: Disposable?
        
        fileprivate var pipPosition: PIPPosition = .topRight
        
        fileprivate var previewBlurPromise = ValuePromise<Bool>(false)
        private let animateFlipAction = ActionSlot<Void>()
        
        private let idleTimerExtensionDisposable = MetaDisposable()
        
        private var pendingEditorHandoff = false
        private var isEditorHandedOff = false

        private func editorHandoffAvailableNow() -> Bool {
            guard let controller = self.controller, let layout = self.validLayout, let captureControlsView = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View else {
                return false
            }
            return cameraScreenEditorHandoffAvailable(
                mode: controller.mode.kind,
                isTablet: layout.metrics.isTablet,
                isRecording: controller.cameraState.recording != .none,
                isCollageComplete: controller.cameraState.isCollageEnabled && (self.collage?.isComplete ?? false),
                isTransitioning: !captureControlsView.isBottomRowVisible
            )
        }

        fileprivate func makeEditorBottomHandoff() -> CameraScreenEditorBottomHandoff? {
            guard self.pendingEditorHandoff else {
                return nil
            }
            return self.makeBottomHandoff(fadesTopButtons: false)
        }

        fileprivate func makeChatReviewBottomHandoff() -> CameraScreenEditorBottomHandoff? {
            guard case .chat = self.controller?.mode, !self.isEditorHandedOff, self.editorHandoffAvailableNow() else {
                return nil
            }
            return self.makeBottomHandoff(fadesTopButtons: true)
        }

        private var topButtonAlphasBeforeHandoff: [(UIView, CGFloat)] = []

        private func makeBottomHandoff(fadesTopButtons: Bool) -> CameraScreenEditorBottomHandoff? {
            guard let captureControlsView = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View else {
                return nil
            }
            let modeView = self.componentHost.findTaggedView(tag: modeControlTag) as? ModeComponent.View
            let sides = captureControlsView.editorHandoffSlots()
            return CameraScreenEditorBottomHandoff(left: sides.left, middle: modeView?.editorHandoffSlot(), right: sides.right, previewFrame: self.viewfinderWindowFrame, didAdopt: { [weak self, weak captureControlsView, weak modeView] in
                guard let self else {
                    return
                }
                self.pendingEditorHandoff = false
                self.isEditorHandedOff = true
                captureControlsView?.setHandedOffToEditor()
                modeView?.setHandedOffToEditor()
                if fadesTopButtons {
                    captureControlsView?.animateShutterOutToEditor(transition: ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut)))
                    self.topButtonAlphasBeforeHandoff = self.topButtonViews.map { ($0, $0.alpha) }
                    for view in self.topButtonViews {
                        let transition = ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut))
                        transition.setAlpha(view: view, alpha: 0.0)
                        cameraScreenAnimateBlur(layer: view.layer, fromRadius: 0.0, toRadius: cameraScreenEditorHandoffBlurRadius)
                    }
                }
            })
        }

        private var viewfinderWindowFrame: CGRect? {
            guard self.previewContainerView.window != nil, let layout = self.validLayout, !layout.metrics.isTablet else {
                return nil
            }
            return self.previewContainerView.convert(self.previewContainerView.bounds, to: nil)
        }

        private var isViewfinderMovedToEditor = false

        fileprivate func moveViewfinder(editorFrame: CGRect, toEditor: Bool) {
            let view = self.previewContainerView
            guard let superview = view.superview, view.window != nil, view.bounds.width > 0.0 else {
                return
            }
            let restFrame = view.convert(view.bounds, to: nil)
            let scale = editorFrame.width / restFrame.width
            let restPosition = view.layer.position
            let target = superview.convert(CGPoint(x: editorFrame.midX, y: editorFrame.midY), from: nil)
            let morphPosition = CGPoint(x: target.x - (restFrame.midX - superview.convert(restPosition, to: nil).x) * scale, y: target.y - (restFrame.midY - superview.convert(restPosition, to: nil).y) * scale)
            if toEditor {
                self.isViewfinderMovedToEditor = true
                view.layer.animatePosition(from: restPosition, to: morphPosition, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
                view.layer.animateScale(from: 1.0, to: scale, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
            } else {
                self.isViewfinderMovedToEditor = false
                view.layer.animatePosition(from: morphPosition, to: restPosition, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
                view.layer.animateScale(from: scale, to: 1.0, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
            }
        }

        private func resetViewfinderAfterEditor() {
            guard self.isViewfinderMovedToEditor else {
                return
            }
            self.isViewfinderMovedToEditor = false
            self.previewContainerView.layer.removeAnimation(forKey: "position")
            self.previewContainerView.layer.removeAnimation(forKey: "transform.scale")
        }

        private var topButtonViews: [UIView] {
            return [cancelButtonTag, dualButtonTag, flashButtonTag, collageButtonTag, zoomControlTag].compactMap { self.componentHost.findTaggedView(tag: $0) }
        }

        private func restoreBottomRowAfterChatReview() {
            guard self.isEditorHandedOff else {
                return
            }
            self.isEditorHandedOff = false
            let transition = ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut))
            (self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View)?.restoreFromEditorHandoff(transition: transition, delay: cameraScreenEditorReturnContentDelay)
            (self.componentHost.findTaggedView(tag: modeControlTag) as? ModeComponent.View)?.restoreFromEditorHandoff(delay: cameraScreenEditorReturnContentDelay)
            let alphas = self.topButtonAlphasBeforeHandoff
            self.topButtonAlphasBeforeHandoff = []
            for (view, alpha) in alphas {
                transition.setAlpha(view: view, alpha: alpha)
                if alpha > 0.0 {
                    cameraScreenAnimateBlur(layer: view.layer, fromRadius: cameraScreenEditorHandoffBlurRadius, toRadius: 0.0)
                }
            }
        }

        fileprivate func editorReturnTargets() -> CameraScreenEditorReturnTargets? {
            guard self.isEditorHandedOff, let captureControlsView = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View else {
                return nil
            }
            let modeView = self.componentHost.findTaggedView(tag: modeControlTag) as? ModeComponent.View
            let sides = captureControlsView.editorReturnTargets()
            return CameraScreenEditorReturnTargets(left: sides.left, middle: modeView?.editorReturnTarget(), right: sides.right, previewFrame: self.viewfinderWindowFrame)
        }

        fileprivate var cameraIsActive = true {
            didSet {
                if self.cameraIsActive {
                    self.idleTimerExtensionDisposable.set(self.context.sharedContext.applicationBindings.pushIdleTimerExtension())
                } else {
                    self.idleTimerExtensionDisposable.set(nil)
                }
            }
        }
        fileprivate var hasGallery = false
        fileprivate var postingAvailable = true
        
        private var updatingCollageProgress = false
        
        private var presentationData: PresentationData
        private var validLayout: ContainerViewLayout?
        
        fileprivate var didAppear: () -> Void = {}
                
        private let completion = ActionSlot<Signal<CameraScreenImpl.Result, NoError>>()
        
        private var _cameraVideoSource: CameraVideoSource?
        var cameraVideoSource: CameraVideoSource {
            if let current = self._cameraVideoSource {
                return current
            } else {
                let cameraVideoSource = CameraVideoSource()
                self.camera?.setMainVideoOutput(cameraVideoSource.cameraVideoOutput)
                self._cameraVideoSource = cameraVideoSource
                return cameraVideoSource
            }
        }
        
        private var _livestreamMediaSource: LiveStreamMediaSource?
        var liveStreamMediaSource: LiveStreamMediaSource {
            if let current = self._livestreamMediaSource {
                return current
            } else {
                let livestreamMediaSource = LiveStreamMediaSource()
                self.camera?.setMainVideoOutput(livestreamMediaSource.mainVideoOutput)
                self.camera?.setAdditionalVideoOutput(livestreamMediaSource.additionalVideoOutput)
                self._livestreamMediaSource = livestreamMediaSource
                return livestreamMediaSource
            }
        }
        
        var cameraState: CameraState {
            didSet {
                let previousPosition = oldValue.position
                let dualCamWasEnabled = oldValue.isDualCameraEnabled
                
                let isDualCameraEnabled = self.cameraState.isDualCameraEnabled
                let currentPosition = self.cameraState.position
                
                if case .front = currentPosition, isDualCameraEnabled != dualCamWasEnabled {
                    if isDualCameraEnabled {
                        if let cloneView = self.mainPreviewView.snapshotView(afterScreenUpdates: false) {
                            self.mainPreviewSnapshotView = cloneView
                            self.mainPreviewContainerView.addSubview(cloneView)
                        }
                    } else {
                        if let cloneView = self.mainPreviewView.snapshotView(afterScreenUpdates: false) {
                            cloneView.frame = self.mainPreviewView.frame
                            self.additionalPreviewSnapshotView = cloneView
                            self.additionalPreviewContainerView.addSubview(cloneView)
                        }
                        if let cloneView = self.additionalPreviewView.snapshotView(afterScreenUpdates: false) {
                            cloneView.frame = self.additionalPreviewView.frame
                            self.mainPreviewSnapshotView = cloneView
                            self.mainPreviewContainerView.addSubview(cloneView)
                        }
                    }
                }
                
                if isDualCameraEnabled && previousPosition != currentPosition {
                    self.animateDualCameraPositionSwitch()
                    self._livestreamMediaSource?.markToggleCamera(position: currentPosition)
                } else if dualCamWasEnabled != isDualCameraEnabled {
                    self.requestUpdateLayout(transition: .spring(duration: 0.4))
                    
                    UserDefaults.standard.set(isDualCameraEnabled as NSNumber, forKey: "TelegramStoryCameraIsDualEnabled")
                }
            }
        }
        
        private var cameraAuthorizationStatus: AccessType = .notDetermined
        private var microphoneAuthorizationStatus: AccessType = .notDetermined
        private var galleryAuthorizationStatus: AccessType = .notDetermined
        private var authorizationStatusDisposables = DisposableSet()
                
        init(controller: CameraScreenImpl) {
            self.controller = controller
            self.context = controller.context
            let cameraImpl = LegacyCameraImpl.shared
            self.cameraImpl = cameraImpl
            self.updateState = ActionSlot<CameraState>()
            self.toggleCameraPositionAction = ActionSlot<Void>()
            self.dismissCollageSelection = ActionSlot<Void>()
            
            self.presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            
            self.backgroundView = UIView()
            self.backgroundView.backgroundColor = UIColor(rgb: 0x000000)
            
            self.containerView = UIView()
            self.containerView.clipsToBounds = true
            
            self.componentHost = ComponentView<ViewControllerComponentContainer.Environment>()
            
            self.previewContainerView = UIView()
            self.previewContainerView.clipsToBounds = true
            self.previewContainerView.layer.cornerRadius = cameraScreenPreviewCornerRadius(mode: controller.mode.kind)
            if #available(iOS 13.0, *) {
                self.previewContainerView.layer.cornerCurve = .continuous
            }
            
            self.previewBlurView = BlurView()
            self.previewBlurView.isUserInteractionEnabled = false
            
            self.mainPreviewBlurView = BlurView()
            self.mainPreviewBlurView.isUserInteractionEnabled = false
            
            var isDualCameraEnabled = cameraImpl.isDualCameraSupported(forRoundVideo: false)
            if isDualCameraEnabled {
                if let isDualCameraEnabledValue = UserDefaults.standard.object(forKey: "TelegramStoryCameraIsDualEnabled") as? NSNumber {
                    isDualCameraEnabled = isDualCameraEnabledValue.boolValue
                }
            }
            if !cameraScreenStoryControls(mode: controller.mode.kind).dualCamera {
                isDualCameraEnabled = false
            }
            
            var dualCameraPosition: PIPPosition = .topRight
            if let dualCameraPositionValue = UserDefaults.standard.object(forKey: "TelegramStoryCameraDualPosition") as? NSNumber {
                dualCameraPosition = PIPPosition(rawValue: dualCameraPositionValue.int32Value) ?? .topRight
            }
            self.pipPosition = dualCameraPosition
        
            var cameraFrontPosition = false
            if let cameraFrontPositionValue = UserDefaults.standard.object(forKey: "TelegramStoryCameraUseFrontPosition") as? NSNumber, cameraFrontPositionValue.boolValue {
                cameraFrontPosition = true
            }
            if let chatParams = controller.mode.chatParams {
                cameraFrontPosition = chatCameraInitialFrontPosition(storedFront: cameraFrontPosition, prefersFront: chatParams.prefersFrontCamera, fixesPosition: chatParams.fixesCameraPosition)
            }
            
            self.codeFrameView = CameraCodeFrameView(frame: .zero)
            self.focusCrosshairsView = FocusCrosshairsView(frame: .zero)
            
            self.collageContainerView = UIView()
            self.collageContainerView.clipsToBounds = true
            
            self.mainPreviewContainerView = PortalSourceView()
            self.mainPreviewContainerView.clipsToBounds = true
            self.mainPreviewView = cameraImpl.makeCameraSimplePreviewView(frame: .zero, main: true, roundVideo: false)
            
            self.mainPreviewAnimationWrapperView = UIView()
            self.mainPreviewAnimationWrapperView.clipsToBounds = true
            self.mainPreviewAnimationWrapperView.isUserInteractionEnabled = false
            
            self.additionalPreviewContainerView = UIView()
            self.additionalPreviewContainerView.clipsToBounds = true
            self.additionalPreviewView = cameraImpl.makeCameraSimplePreviewView(frame: .zero, main: false, roundVideo: false)
            
            if isDualCameraEnabled {
                self.mainPreviewView.resetPlaceholder(front: false)
                self.additionalPreviewView.resetPlaceholder(front: true)
            } else {
                self.mainPreviewView.resetPlaceholder(front: cameraFrontPosition)
            }
            
            let cameraMode: CameraState.CameraMode
            switch controller.cameraMode {
            case .photo:
                cameraMode = .photo
            case .video:
                cameraMode = .video
            case .live:
                cameraMode = .live
            }
            
            self.cameraState = CameraState(
                mode: cameraMode,
                position: cameraFrontPosition ? .front : .back,
                flashMode: .off,
                flashModeDidChange: false,
                flashTint: .white,
                flashTintSize: 1.0,
                recording: .none,
                duration: 0.0,
                isDualCameraEnabled: isDualCameraEnabled,
                isCollageEnabled: false,
                collageGrid: collageGrids[6],
                collageProgress: 0.0,
                isStreaming: .none,
                isWaitingForStream: false
            )
                        
            self.previewFrameLeftDimView = UIView()
            self.previewFrameLeftDimView.backgroundColor = UIColor(rgb: 0x000000, alpha: 0.6)
            self.previewFrameLeftDimView.isHidden = true
            
            self.previewFrameRightDimView = UIView()
            self.previewFrameRightDimView.backgroundColor = UIColor(rgb: 0x000000, alpha: 0.6)
            self.previewFrameRightDimView.isHidden = true
            
            self.transitionDimView = UIView()
            self.transitionDimView.backgroundColor = UIColor(rgb: 0x000000)
            self.transitionDimView.isUserInteractionEnabled = false
            
            self.transitionCornersView = UIImageView()

            super.init()
            
            self.backgroundColor = .clear
            
            self.view.addSubview(self.backgroundView)
            self.view.addSubview(self.containerView)
            
            if cameraScreenDismissMovesOnlyViewfinder(mode: controller.mode.kind) {
                let chatPreviewTransformView = CameraScreenPassthroughView()
                self.chatPreviewTransformView = chatPreviewTransformView
                self.containerView.addSubview(chatPreviewTransformView)
                chatPreviewTransformView.addSubview(self.previewContainerView)
                
                let chatInterfaceView = CameraScreenPassthroughView()
                self.chatInterfaceView = chatInterfaceView
                self.containerView.addSubview(chatInterfaceView)
            } else {
                self.containerView.addSubview(self.previewContainerView)
            }
            self.previewContainerView.addSubview(self.mainPreviewContainerView)
            self.previewContainerView.addSubview(self.collageContainerView)
            self.previewContainerView.addSubview(self.additionalPreviewContainerView)
            self.previewContainerView.addSubview(self.previewBlurView)
            self.previewContainerView.addSubview(self.previewFrameLeftDimView)
            self.previewContainerView.addSubview(self.previewFrameRightDimView)
            if controller.mode.chatParams?.documentFrame != nil {
                let documentFrameTopDimView = UIView()
                documentFrameTopDimView.backgroundColor = UIColor(white: 0.0, alpha: cameraScreenDocumentFrameDimAlpha)
                documentFrameTopDimView.isUserInteractionEnabled = false
                self.previewContainerView.addSubview(documentFrameTopDimView)
                self.documentFrameTopDimView = documentFrameTopDimView
                
                let documentFrameBottomDimView = UIView()
                documentFrameBottomDimView.backgroundColor = UIColor(white: 0.0, alpha: cameraScreenDocumentFrameDimAlpha)
                documentFrameBottomDimView.isUserInteractionEnabled = false
                self.previewContainerView.addSubview(documentFrameBottomDimView)
                self.documentFrameBottomDimView = documentFrameBottomDimView
            }
            self.previewContainerView.addSubview(self.codeFrameView)
            self.previewContainerView.addSubview(self.focusCrosshairsView)
            self.containerView.addSubview(self.transitionDimView)
            self.view.addSubview(self.transitionCornersView)
            // VoiceOver: the camera picture and the transition decorations are not read (as in the QR scanner); the
            // controls over them are, and so are the detected-code frame and the collage tiles beside the picture.
            self.mainPreviewContainerView.accessibilityElementsHidden = true
            self.additionalPreviewContainerView.accessibilityElementsHidden = true
            self.previewBlurView.accessibilityElementsHidden = true
            self.transitionCornersView.accessibilityElementsHidden = true
            self.backgroundView.accessibilityElementsHidden = true
            
            self.mainPreviewContainerView.addSubview(self.mainPreviewView)
            self.mainPreviewContainerView.addSubview(self.mainPreviewAnimationWrapperView)
            self.additionalPreviewContainerView.addSubview(self.additionalPreviewView)
                        
            self.focusCrosshairsView.exposureChangeEnded = { [weak self] in
                self?.camera?.endExposureTargetBiasChange()
            }
            
            self.completion.connect { [weak self] result in
                if let self {
                    let pipPosition = self.pipPosition
                    if self.cameraState.isCollageEnabled {
                        if let collage = self.collage, let collageView = self.collageView {
                            if collage.isComplete {
                                self.animateOutToEditor()
                                self.controller?.completion(
                                    collageView.result
                                    |> beforeNext { [weak self] value in
                                        guard let self else {
                                            return
                                        }
                                        Queue.mainQueue().async {
                                            self.mainPreviewView.isEnabled = false
                                            self.additionalPreviewView.isEnabled = false
                                            self.camera?.stopCapture()
                                        }
                                    },
                                    nil,
                                    1,
                                    {}
                                )
                            } else {
                                collage.addResult(result, snapshotView: self.mainPreviewContainerView.snapshotView(afterScreenUpdates: false))
                            }
                        }
                    } else if case .chat = self.controller?.mode {
                        self.completeWithChatResult(result)
                    } else {
                        self.animateOutToEditor()
                        self.controller?.completion(
                            result
                            |> map { result in
                                return result.withPIPPosition(pipPosition)
                            }
                            |> beforeNext { [weak self] value in
                                guard let self else {
                                    return
                                }
                                if case .pendingImage = value {
                                    Queue.mainQueue().async {
                                        self.mainPreviewView.isEnabled = false
                                        self.additionalPreviewView.isEnabled = false
                                    }
                                } else {
                                    Queue.mainQueue().async {
                                        if case .image = value {
                                            Queue.mainQueue().after(0.3) {
                                                self.previewBlurPromise.set(true)
                                            }
                                        }
                                        self.mainPreviewView.isEnabled = false
                                        self.additionalPreviewView.isEnabled = false
                                        self.camera?.stopCapture()
                                    }
                                }
                            },
                            nil,
                            self.controller?.remainingStoryCount,
                            {}
                        )
                    }
                }
            }
            
            if #available(iOS 13.0, *) {
                if isDualCameraEnabled {
                    let _ = (combineLatest(
                        queue: Queue.mainQueue(),
                        self.mainPreviewView.isPreviewing,
                        self.additionalPreviewView.isPreviewing
                    )
                    |> filter { $0 && $1 }
                    |> take(1)).startStandalone(next: { [weak self] _, _ in
                        self?.mainPreviewView.removePlaceholder(delay: 0.35)
                        self?.additionalPreviewView.removePlaceholder(delay: 0.35)
                    })
                } else {
                    let _ = (self.mainPreviewView.isPreviewing
                    |> filter { $0 }
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { [weak self] _ in
                        self?.mainPreviewView.removePlaceholder(delay: 0.35)
                    })
                }
            } else {
                Queue.mainQueue().after(0.35) {
                    self.mainPreviewView.removePlaceholder(delay: 0.15)
                    if isDualCameraEnabled {
                        self.additionalPreviewView.removePlaceholder(delay: 0.15)
                    }
                }
            }
            
            if controller.isCameraActivated {
                self.idleTimerExtensionDisposable.set(self.context.sharedContext.applicationBindings.pushIdleTimerExtension())
            }
            
            self.authorizationStatusDisposables.add((DeviceAccess.authorizationStatus(subject: .camera(.video))
            |> deliverOnMainQueue).start(next: { [weak self] status in
                if let self {
                    self.cameraAuthorizationStatus = status
                    self.requestUpdateLayout(transition: .easeInOut(duration: 0.2))
                    
                    self.maybeSetupCamera()
                }
            }))
            
            self.authorizationStatusDisposables.add((DeviceAccess.authorizationStatus(subject: .microphone(.video))
            |> deliverOnMainQueue).start(next: { [weak self] status in
                if let self {
                    self.microphoneAuthorizationStatus = status
                    self.requestUpdateLayout(transition: .easeInOut(duration: 0.2))
                    
                    self.maybeSetupCamera()
                }
            }))
        }
        
        private let batchCounterView = CameraBatchCounterView(frame: CGRect(origin: .zero, size: CameraBatchCounterView.size))
        private let batchStripView = CameraBatchStripView(frame: .zero)
        private let batchDoneButton = HighlightableButton()
        private var batchListenerDisposable: Disposable?
        private let batchResultDisposables = DisposableSet()
        private var batchCountForLayout = 0
        private var batchDoneButtonIsShown = false

        private func setupChatBatchIfNeeded() {
            guard let batch = self.controller?.chatBatch, self.batchListenerDisposable == nil else {
                return
            }
            self.batchCounterView.tapped = { [weak self] in
                self?.toggleChatBatchStrip()
            }
            self.batchStripView.itemSelected = { [weak self] id in
                guard let self else {
                    return
                }
                self.setChatBatchStripShown(false)
                self.openChatReview(focusItemId: id)
            }
            self.batchStripView.itemRemoved = { [weak self] id in
                self?.controller?.chatBatch?.remove(id: id)
            }
            self.batchDoneButton.titleLabel?.font = Font.medium(18.0)
            self.batchDoneButton.setTitleColor(.white, for: .normal)
            self.batchDoneButton.setTitle(self.presentationData.strings.Common_Done, for: .normal)
            self.batchDoneButton.contentHorizontalAlignment = .left
            self.batchDoneButton.isExclusiveTouch = true
            self.batchDoneButton.alpha = 0.0
            self.batchDoneButton.isHidden = true
            self.batchDoneButton.addTarget(self, action: #selector(self.chatBatchDonePressed), for: .touchUpInside)
            self.batchListenerDisposable = batch.addListener { [weak self] in
                self?.chatBatchUpdated()
            }
        }

        private func chatBatchUpdated() {
            guard let batch = self.controller?.chatBatch else {
                return
            }
            if batch.count == 0 {
                self.setChatBatchStripShown(false)
            }
            self.requestUpdateLayout(transition: .easeInOut(duration: 0.2))
        }

        private func setChatBatchDoneButtonShown(_ shown: Bool, animated: Bool) {
            guard self.batchDoneButtonIsShown != shown else {
                return
            }
            self.batchDoneButtonIsShown = shown
            if animated {
                self.batchDoneButton.isHidden = false
                UIView.animate(withDuration: 0.3, animations: {
                    self.batchDoneButton.alpha = shown ? 1.0 : 0.0
                }, completion: { _ in
                    if !self.batchDoneButtonIsShown {
                        self.batchDoneButton.isHidden = true
                    }
                })
            } else {
                self.batchDoneButton.alpha = shown ? 1.0 : 0.0
                self.batchDoneButton.isHidden = !shown
            }
        }

        private func updateChatBatchViews(layout: ContainerViewLayout) {
            guard let batch = self.controller?.chatBatch, let componentView = self.componentHost.view else {
                return
            }
            if self.batchStripView.superview == nil, let interfaceParentView = componentView.superview {
                interfaceParentView.insertSubview(self.batchStripView, aboveSubview: componentView)
                interfaceParentView.insertSubview(self.batchCounterView, aboveSubview: self.batchStripView)
                interfaceParentView.insertSubview(self.batchDoneButton, aboveSubview: self.batchCounterView)
            }
            let count = self.chatChromeBatchCount
            let isRecording = self.cameraState.recording != .none
            let showsControls = count > 0 && !isRecording && self.cameraIsActive
            let animated = self.batchCountForLayout != count || self.batchCounterView.isShown != showsControls
            self.batchCounterView.setCount(count, animated: self.batchCountForLayout != count && self.batchCountForLayout != 0)
            self.batchCountForLayout = count
            self.batchCounterView.setShown(showsControls, animated: animated)
            let hasTrailingButton = cameraScreenChatTrailingButton(mode: .chat, isTablet: layout.metrics.isTablet, batchCount: count) != nil
            self.setChatBatchDoneButtonShown(showsControls && !hasTrailingButton, animated: true)
            if !showsControls {
                self.setChatBatchStripShown(false)
            }

            let doneTextWidth = ceil(self.batchDoneButton.titleLabel?.sizeThatFits(CGSize(width: 200.0, height: 44.0)).width ?? 40.0)
            let doneSize = CGSize(width: max(60.0, doneTextWidth + 20.0), height: 44.0)
            var doneCenterY = layout.size.height - layout.intrinsicInsets.bottom - 40.0
            var shutterCenterY = doneCenterY - 90.0
            var trailingButtonCenterX: CGFloat?
            if let controlsView = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View {
                let controlsFrame = controlsView.convert(controlsView.bounds, to: self.containerView)
                shutterCenterY = controlsFrame.midY
                if let slotView = controlsView.bottomFlipButtonSlotView, slotView.superview != nil {
                    let slotFrame = slotView.convert(slotView.bounds, to: self.containerView)
                    doneCenterY = slotFrame.midY
                    if hasTrailingButton {
                        trailingButtonCenterX = slotFrame.midX
                    }
                }
            }
            self.batchDoneButton.frame = CGRect(x: layout.size.width - layout.safeInsets.right - 20.0 - doneTextWidth, y: doneCenterY - doneSize.height / 2.0, width: doneSize.width, height: doneSize.height)

            let counterSize = CameraBatchCounterView.size
            let doneCenterX = trailingButtonCenterX ?? (self.batchDoneButton.frame.minX + doneTextWidth / 2.0)
            let counterFrame = CGRect(x: floorToScreenPixels(doneCenterX - CameraBatchCounterView.circleCenterX), y: shutterCenterY - counterSize.height / 2.0, width: counterSize.width, height: counterSize.height)
            self.batchCounterView.bounds = CGRect(origin: .zero, size: counterSize)
            self.batchCounterView.center = counterFrame.center

            let itemSide = cameraBatchThumbnailSide(screenSize: layout.size)
            let stripHeight = CameraBatchStripView.height(itemSide: itemSide)
            self.batchStripView.frame = CGRect(x: 4.0, y: counterFrame.minY - stripHeight - 20.0, width: layout.size.width - 4.0 * 2.0, height: stripHeight)
            self.batchStripView.update(items: batch.items, itemSide: itemSide, animated: self.batchStripView.isShown)
        }

        private func setChatBatchStripShown(_ shown: Bool) {
            self.batchCounterView.setToggled(shown, animated: true)
            self.batchStripView.setShown(shown, animated: true)
        }

        private func toggleChatBatchStrip() {
            self.setChatBatchStripShown(!self.batchStripView.isShown)
        }

        @objc private func chatBatchDonePressed() {
            self.openChatReviewFromDone()
        }

        fileprivate func chatDiscardSourceView() -> UIView? {
            if let controlsView = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View, let closeButtonView = controlsView.bottomCloseButtonView, closeButtonView.superview != nil {
                return closeButtonView
            }
            return self.componentHost.findTaggedView(tag: cancelButtonTag)
        }

        fileprivate func openChatReviewFromDone() {
            self.setChatBatchStripShown(false)
            self.openChatReview(focusItemId: nil)
        }

        private var hasDeferredChatReview = false
        private var deferredChatReviewFocusItemId: String?
        private var chatChromeHeldCount: Int?

        fileprivate var chatChromeBatchCount: Int {
            return cameraBatchChromeCount(count: self.controller?.chatBatch?.count ?? 0, heldCount: self.chatChromeHeldCount)
        }

        private func releaseChatChromeHold() {
            guard self.chatChromeHeldCount != nil else {
                return
            }
            self.chatChromeHeldCount = nil
            self.requestUpdateLayout(transition: .easeInOut(duration: 0.2))
        }

        @discardableResult
        private func openChatReview(focusItemId: String?) -> CameraBatchReviewPresentation {
            guard let controller = self.controller, let batch = controller.chatBatch, !batch.isClosed, batch.count > 0, controller.chatDiscardSheet == nil, let openChatReview = controller.openChatReview else {
                return .unavailable
            }
            if case .deferUntilRecordingStops = cameraBatchReviewRequest(isRecording: self.cameraState.recording != .none) {
                self.hasDeferredChatReview = true
                self.deferredChatReviewFocusItemId = focusItemId
                return .deferred
            }
            self.hasDeferredChatReview = false
            self.deferredChatReviewFocusItemId = nil
            self.pauseCameraCapture()
            openChatReview(batch, focusItemId)
            return .opened
        }

        fileprivate func openDeferredChatReviewIfNeeded() {
            guard let batch = self.controller?.chatBatch else {
                return
            }
            guard cameraBatchOpensDeferredReview(hasDeferredReview: self.hasDeferredChatReview, isRecording: self.cameraState.recording != .none, pendingCount: batch.pendingCount) else {
                return
            }
            let focusItemId = self.deferredChatReviewFocusItemId
            self.hasDeferredChatReview = false
            self.deferredChatReviewFocusItemId = nil
            if case .unavailable = self.openChatReview(focusItemId: focusItemId) {
                self.releaseChatChromeHold()
            }
        }

        fileprivate func resumeAfterChatReview() {
            self.resetViewfinderAfterEditor()
            self.restoreBottomRowAfterChatReview()
            self.releaseChatChromeHold()
            self.resumeCameraCapture(fromGallery: false)
        }

        fileprivate func completeWithChatResult(_ result: Signal<CameraScreenImpl.Result, NoError>) {
            guard let batch = self.controller?.chatBatch else {
                return
            }
            self.setupChatBatchIfNeeded()
            let thumbnailPixelSide = ceil(cameraBatchThumbnailSide(screenSize: self.validLayout?.size ?? CGSize(width: 390.0, height: 844.0)) * UIScreenScale)
            let itemSignal: Signal<CameraBatch.Item?, NoError> = result
            |> mapToSignal { value -> Signal<CameraBatch.Item?, NoError> in
                switch value {
                case let .image(image):
                    return CameraBatch.photoItem(image: image.image, thumbnailPixelSide: thumbnailPixelSide)
                case let .video(video):
                    return CameraBatch.videoItem(path: video.videoPath, dimensions: video.dimensions, duration: video.duration, mirror: video.mirror, cover: video.coverImage, thumbnailPixelSide: thumbnailPixelSide)
                default:
                    return .complete()
                }
            }
            batch.beginPending()
            let pendingEnded = Atomic<Bool>(value: false)
            let disposable = MetaDisposable()
            self.batchResultDisposables.add(disposable)
            disposable.set((itemSignal
            |> take(1)).start(next: { [weak self] item in
                if !pendingEnded.swap(true) {
                    batch.endPending()
                }
                guard let item else {
                    self?.openDeferredChatReviewIfNeeded()
                    return
                }
                guard let self else {
                    let _ = batch.append(item)
                    return
                }
                let hadChromeHold = self.chatChromeHeldCount != nil
                if !hadChromeHold {
                    self.chatChromeHeldCount = batch.count
                }
                let appendResult = batch.append(item)
                var opensReview = false
                var presentation: CameraBatchReviewPresentation = .unavailable
                if case let .appended(value) = appendResult {
                    opensReview = value
                    if value {
                        presentation = self.openChatReview(focusItemId: item.uniqueId)
                    }
                }
                if !hadChromeHold && !cameraBatchKeepsChromeHold(opensReview: opensReview, presentation: presentation) {
                    self.releaseChatChromeHold()
                }
                self.openDeferredChatReviewIfNeeded()
            }, completed: { [weak self] in
                Queue.mainQueue().async {
                    if !pendingEnded.swap(true) {
                        batch.endPending()
                    }
                    self?.batchResultDisposables.remove(disposable)
                    self?.openDeferredChatReviewIfNeeded()
                }
            }))
        }

        fileprivate var chatZoomScale: Float = 1.0
        private var chatHoldZoomStartScale: Float = 1.0
        private var chatZoomLabelKey: String?
        
        private var chatZoomLevels: [Float] {
            guard let camera = self.camera else {
                return [1.0]
            }
            return chatCameraZoomLevels(backLevels: camera.metrics.zoomLevels, isFront: self.cameraState.position == .front)
        }
        
        fileprivate func updateChatZoomScale(_ scale: Float, animated: Bool) {
            guard let camera = self.camera else {
                return
            }
            let levels = self.chatZoomLevels
            let scale = chatCameraClampedZoomScale(levels: levels, scale: scale)
            self.chatZoomScale = scale
            camera.setZoomScale(CGFloat(scale))
            let selectedLevel = chatCameraSelectedZoomLevel(levels: levels, scale: scale)
            let labelKey = "\(selectedLevel) \(chatCameraZoomLabel(level: selectedLevel, selected: true, scale: scale))"
            if labelKey != self.chatZoomLabelKey {
                self.chatZoomLabelKey = labelKey
                self.requestUpdateLayout(transition: animated ? .easeInOut(duration: 0.2) : .immediate)
            }
        }
        
        fileprivate func beginChatHoldZoom() {
            self.chatHoldZoomStartScale = self.chatZoomScale
        }
        
        fileprivate func updateChatHoldZoom(travel: Float) {
            let scale = chatCameraHoldZoomScale(startScale: self.chatHoldZoomStartScale, travel: travel, levels: self.chatZoomLevels)
            if scale != self.chatZoomScale {
                self.updateChatZoomScale(scale, animated: false)
            }
        }
        
        fileprivate func resetFocusIndicator() {
            self.isAdjustingExposure = false
            self.focusCrosshairsView.reset()
        }

        private var captureKindSnapshotView: UIView?

        fileprivate func beginCaptureKindTransition() {
            self.captureKindSnapshotView?.removeFromSuperview()
            self.captureKindSnapshotView = nil
            guard let snapshotView = self.mainPreviewView.snapshotView(afterScreenUpdates: false) else {
                return
            }
            snapshotView.frame = self.mainPreviewView.frame
            snapshotView.isUserInteractionEnabled = false
            self.mainPreviewContainerView.addSubview(snapshotView)
            self.captureKindSnapshotView = snapshotView
        }

        fileprivate func endCaptureKindTransition() {
            guard let snapshotView = self.captureKindSnapshotView else {
                return
            }
            self.captureKindSnapshotView = nil
            UIView.animate(withDuration: 0.25, animations: {
                snapshotView.alpha = 0.0
            }, completion: { _ in
                snapshotView.removeFromSuperview()
            })
        }

        private func updateCaptureKindSnapshot(containerSize: CGSize, transition: ComponentTransition) {
            guard let snapshotView = self.captureKindSnapshotView else {
                return
            }
            let sourceSize = snapshotView.bounds.size
            guard sourceSize.width > 0.0, sourceSize.height > 0.0 else {
                return
            }
            let scale = max(containerSize.width / sourceSize.width, containerSize.height / sourceSize.height)
            transition.setPosition(view: snapshotView, position: CGPoint(x: containerSize.width / 2.0, y: containerSize.height / 2.0))
            transition.setScale(view: snapshotView, scale: scale)
        }
        
        private var isAdjustingExposure = false
        private var exposureTranslation: CGFloat = 0.0
        
        deinit {
            self.cameraStateDisposable?.dispose()
            self.changingPositionDisposable?.dispose()
            self.collageStateDisposable?.dispose()
            self.idleTimerExtensionDisposable.dispose()
            self.authorizationStatusDisposables.dispose()
            self.batchListenerDisposable?.dispose()
            self.batchResultDisposables.dispose()
        }
        
        private var panGestureRecognizer: UIPanGestureRecognizer?
        private var pipPanGestureRecognizer: UIPanGestureRecognizer?
        override func didLoad() {
            super.didLoad()
            
            self.view.disablesInteractiveModalDismiss = true
            self.view.disablesInteractiveKeyboardGestureRecognizer = true
            
            let pinchGestureRecognizer = UIPinchGestureRecognizer(target: self, action: #selector(self.handlePinch(_:)))
            self.previewContainerView.addGestureRecognizer(pinchGestureRecognizer)
            
            let panGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.handlePan(_:)))
            panGestureRecognizer.delegate = self.wrappedGestureRecognizerDelegate
            panGestureRecognizer.maximumNumberOfTouches = 1
            self.panGestureRecognizer = panGestureRecognizer
            self.previewContainerView.addGestureRecognizer(panGestureRecognizer)
            
            let tapGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.handleTap(_:)))
            self.previewContainerView.addGestureRecognizer(tapGestureRecognizer)
            
            let doubleGestureRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.handleDoubleTap(_:)))
            doubleGestureRecognizer.numberOfTapsRequired = 2
            self.previewContainerView.addGestureRecognizer(doubleGestureRecognizer)
            
            let pipPanGestureRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.handlePipPan(_:)))
            pipPanGestureRecognizer.delegate = self.wrappedGestureRecognizerDelegate
            self.previewContainerView.addGestureRecognizer(pipPanGestureRecognizer)
            self.pipPanGestureRecognizer = pipPanGestureRecognizer
        }
        
        private func maybeSetupCamera() {
            guard let controller = self.controller, controller.isCameraActivated else {
                return
            }
            if cameraScreenCanSetupCamera(mode: controller.mode.kind, camera: CameraScreenAccessStatus(self.cameraAuthorizationStatus), microphone: CameraScreenAccessStatus(self.microphoneAuthorizationStatus)) {
                self.setupCamera()
            }
        }

        func activateCamera() {
            self.idleTimerExtensionDisposable.set(self.context.sharedContext.applicationBindings.pushIdleTimerExtension())
            self.maybeSetupCamera()
        }
        
        private var requestsMicrophoneAccess: Bool {
            guard let controller = self.controller else {
                return true
            }
            let chatParams = controller.mode.chatParams
            return cameraScreenRequestsMicrophone(mode: controller.mode.kind, allowVideo: chatParams?.allowVideo ?? true, hasAudio: chatParams?.hasAudio ?? true)
        }
        
        private func requestDeviceAccess() {
            let requestsMicrophoneAccess = self.requestsMicrophoneAccess
            DeviceAccess.authorizeAccess(to: .camera(.video), { granted in
                if granted && requestsMicrophoneAccess {
                    DeviceAccess.authorizeAccess(to: .microphone(.video))
                }
            })
        }
                
        fileprivate var captureStartTimestamp: Double?
        private func setupCamera() {
            guard self.camera == nil, let controller = self.controller else {
                return
            }
            
            var isNew = false
            let camera: CameraProtocol
            if let cameraHolder = controller.holder {
                camera = cameraHolder.camera
                self.mainPreviewView = cameraHolder.previewView
                self.mainPreviewAnimationWrapperView.addSubview(self.mainPreviewView)
                if case .chat = controller.mode, let captureMode = CameraCaptureMode(self.cameraState.mode) {
                    let _ = camera.setCaptureMode(captureMode).startStandalone()
                }
            } else if let chatParams = controller.mode.chatParams {
                camera = self.cameraImpl.makeCamera(
                    configuration: Camera.Configuration(
                        preset: .hd1920x1080,
                        position: self.cameraState.position,
                        isDualEnabled: false,
                        audio: chatParams.hasAudio,
                        photo: true,
                        metadata: true,
                        captureMode: CameraCaptureMode(self.cameraState.mode) ?? .photo
                    ),
                    previewView: self.mainPreviewView,
                    secondaryPreviewView: self.additionalPreviewView
                )
                isNew = true
            } else {
                camera = self.cameraImpl.makeCamera(
                    configuration: Camera.Configuration(
                        preset: .hd1920x1080,
                        position: self.cameraState.position,
                        isDualEnabled: self.cameraState.isDualCameraEnabled,
                        audio: true,
                        photo: true,
                        metadata: true
                    ),
                    previewView: self.mainPreviewView,
                    secondaryPreviewView: self.additionalPreviewView
                )
                isNew = true
            }
                        
            let persistsPosition = chatCameraPersistsPosition(fixesPosition: controller.mode.chatParams?.fixesCameraPosition ?? false)
            self.cameraStateDisposable = combineLatest(
                queue: Queue.mainQueue(),
                camera.flashMode,
                camera.position
            ).start(next: { [weak self] flashMode, position in
                guard let self else {
                    return
                }
                let previousState = self.cameraState
                self.cameraState = self.cameraState.updatedPosition(position).updatedFlashMode(flashMode)
                if self.cameraState != previousState && !self.animatingDualCameraPositionSwitch {
                    var transition: ComponentTransition = .easeInOut(duration: 0.2)
                    if previousState.flashMode != flashMode {
                        transition = transition.withUserData(CameraScreenTransition.flashModeChanged)
                    }
                    self.requestUpdateLayout(transition: transition)
                }
                
                if previousState.position != self.cameraState.position, persistsPosition {
                    UserDefaults.standard.set((self.cameraState.position == .front) as NSNumber, forKey: "TelegramStoryCameraUseFrontPosition")
                }
            })
            
            var isFirstTime = true
            self.changingPositionDisposable = combineLatest(
                queue: Queue.mainQueue(),
                camera.modeChange,
                self.previewBlurPromise.get()
            ).start(next: { [weak self] modeChange, forceBlur in
                if let self {
                    if modeChange != .none {
                        if case .dualCamera = modeChange, case .front = self.cameraState.position {
                        } else if self.captureKindSnapshotView == nil {
                            if let snapshot = self.mainPreviewView.snapshotView(afterScreenUpdates: false) {
                                self.mainPreviewView.addSubview(snapshot)
                                self.mainPreviewSnapshotView = snapshot
                            }
                        }
                        if case .position = modeChange {
                            if self.cameraState.isCollageEnabled {
                                self.mainPreviewBlurView.frame = self.mainPreviewContainerView.bounds
                                self.mainPreviewContainerView.addSubview(self.mainPreviewBlurView)
                                UIView.transition(with: self.mainPreviewContainerView, duration: 0.4, options: [.transitionFlipFromLeft, .curveEaseOut], animations: {
                                    self.mainPreviewBlurView.effect = UIBlurEffect(style: .dark)
                                })
                            } else {
                                UIView.transition(with: self.previewContainerView, duration: 0.4, options: [.transitionFlipFromLeft, .curveEaseOut], animations: {
                                    self.previewBlurView.effect = UIBlurEffect(style: .dark)
                                })
                            }
                        } else {
                            self.previewContainerView.insertSubview(self.previewBlurView, belowSubview: self.additionalPreviewContainerView)
                            
                            UIView.animate(withDuration: 0.4) {
                                self.previewBlurView.effect = UIBlurEffect(style: .dark)
                            }
                        }
                    } else if forceBlur {
                        UIView.animate(withDuration: 0.4) {
                            self.previewBlurView.effect = UIBlurEffect(style: .dark)
                        }
                    } else {
                        if self.mainPreviewBlurView.effect != nil {
                            UIView.animate(withDuration: 0.4, animations: {
                                self.mainPreviewBlurView.effect = nil
                            }, completion: { _ in
                                self.mainPreviewBlurView.removeFromSuperview()
                            })
                        }
                        if self.previewBlurView.effect != nil {
                            UIView.animate(withDuration: 0.4, animations: {
                                self.previewBlurView.effect = nil
                            }, completion: { _ in
                                self.previewContainerView.insertSubview(self.previewBlurView, aboveSubview: self.additionalPreviewContainerView)
                            })
                        }
                        
                        if let previewSnapshotView = self.mainPreviewSnapshotView {
                            self.mainPreviewSnapshotView = nil
                            UIView.animate(withDuration: 0.25, animations: {
                                previewSnapshotView.alpha = 0.0
                            }, completion: { _ in
                                previewSnapshotView.removeFromSuperview()
                            })
                        }
                        
                        if let previewSnapshotView = self.additionalPreviewSnapshotView {
                            self.additionalPreviewSnapshotView = nil
                            UIView.animate(withDuration: 0.25, animations: {
                                previewSnapshotView.alpha = 0.0
                            }, completion: { _ in
                                previewSnapshotView.removeFromSuperview()
                            })
                        }
                        
                        if isFirstTime {
                            isFirstTime = false
                        } else {
                            if self.cameraState.isDualCameraEnabled {
                                self.mainPreviewView.removePlaceholder()
                                self.additionalPreviewView.removePlaceholder()
                            }
                        }
                    }
                }
            })
            
            camera.focus(at: CGPoint(x: 0.5, y: 0.5), autoFocus: true)
            if let chatParams = controller.mode.chatParams {
                let recognizedQRCode = chatParams.recognizedQRCode
                var seenCodes = Set<String>()
                let throttledSignal = camera.detectedCodes
                |> mapToThrottled { next -> Signal<[CameraCode], NoError> in
                    return .single(next) |> then(.complete() |> delay(0.1, queue: Queue.concurrentDefaultQueue()))
                }
                self.controller?.codeDisposable = (throttledSignal
                |> deliverOnMainQueue).start(next: { [weak self] codes in
                    guard let self, self.cameraState.recording == CameraState.Recording.none else {
                        return
                    }
                    for code in chatCameraUnseenQRCodes(codes.map { $0.message }, seen: seenCodes) {
                        if recognizedQRCode(code) {
                            seenCodes.insert(code)
                        }
                    }
                })
                if isNew {
                    camera.startCapture()
                }
            } else if isNew {
                let throttledSignal = camera.detectedCodes
                |> mapToThrottled { next -> Signal<[CameraCode], NoError> in
                    return .single(next) |> then(.complete() |> delay(0.1, queue: Queue.concurrentDefaultQueue()))
                }
                self.controller?.codeDisposable = (throttledSignal
                |> deliverOnMainQueue).start(next: { [weak self] codes in
                    guard let self else {
                        return
                    }
                    let filteredCodes = codes.filter {
                        let message = $0.message.replacingOccurrences(of: "https://", with: "")
                        if message.hasPrefix("t.me/c/") || message.hasPrefix("t.me/+") || message.hasPrefix("t.me/contact/") || message.hasPrefix("t.me/") {
                            return true
                        } else {
                            return false
                        }
                    }
                    if let code = filteredCodes.first, !self.cameraState.isCollageEnabled && self.cameraState.recording == CameraState.Recording.none && self.cameraState.mode != .live {
                        self.controller?.updateFocusedCode(code)
                    } else {
                        self.controller?.updateFocusedCode(nil)
                    }
                })
                camera.startCapture()
            }
            self.captureStartTimestamp = CACurrentMediaTime()
            
            self.camera = camera
            
            if isNew && self.hasAppeared {
                self.maybePresentTooltips()
            }
        }
        
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            if gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            if gestureRecognizer is UIPinchGestureRecognizer && otherGestureRecognizer is UIPanGestureRecognizer {
                return false
            }
            return true
        }
        
        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            let location = gestureRecognizer.location(in: gestureRecognizer.view)
            if gestureRecognizer === self.pipPanGestureRecognizer {
                if !self.cameraState.isDualCameraEnabled {
                    return false
                }
                return self.additionalPreviewContainerView.frame.contains(location)
            } else if gestureRecognizer === self.panGestureRecognizer {
                return true
            }
            return self.hasAppeared
        }
        
        @objc private func handlePinch(_ gestureRecognizer: UIPinchGestureRecognizer) {
            guard let camera = self.camera else {
                return
            }
            switch gestureRecognizer.state {
            case .changed:
                let scale = gestureRecognizer.scale
                if case .chat = self.controller?.mode {
                    self.updateChatZoomScale(self.chatZoomScale * Float(scale), animated: false)
                } else {
                    camera.setZoomDelta(scale)
                }
                gestureRecognizer.scale = 1.0
            default:
                break
            }
        }

        private func setChatInterfaceAppearance(_ appearance: CameraScreenDismissInterfaceAppearance, duration: Double) {
            guard let chatInterfaceView = self.chatInterfaceView else {
                return
            }
            var previousBlurRadius = self.chatInterfaceBlurRadius
            if duration > 0.0, let presentationRadius = chatInterfaceView.layer.presentation()?.value(forKeyPath: "filters.gaussianBlur.inputRadius") as? NSNumber {
                previousBlurRadius = CGFloat(presentationRadius.doubleValue)
            }
            self.chatInterfaceBlurRadius = appearance.blurRadius
            
            if appearance.blurRadius > 0.0 || (duration > 0.0 && previousBlurRadius > 0.0) {
                if let blurFilter = CALayer.blur() {
                    blurFilter.setValue(appearance.blurRadius as NSNumber, forKey: "inputRadius")
                    chatInterfaceView.layer.filters = [blurFilter]
                }
            } else {
                chatInterfaceView.layer.filters = nil
            }
            
            if duration > 0.0 {
                if previousBlurRadius != appearance.blurRadius {
                    chatInterfaceView.layer.animate(from: previousBlurRadius as NSNumber, to: appearance.blurRadius as NSNumber, keyPath: "filters.gaussianBlur.inputRadius", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, completion: { [weak self, weak chatInterfaceView] completed in
                        guard completed, let self, let chatInterfaceView, self.chatInterfaceBlurRadius == 0.0 else {
                            return
                        }
                        chatInterfaceView.layer.filters = nil
                    })
                }
                ContainedViewLayoutTransition.animated(duration: duration, curve: .easeInOut).updateAlpha(layer: chatInterfaceView.layer, alpha: appearance.alpha)
            } else {
                chatInterfaceView.layer.removeAnimation(forKey: "opacity")
                chatInterfaceView.alpha = appearance.alpha
            }
        }
        
        private var isDismissing = false
        @objc private func handlePan(_ gestureRecognizer: UIPanGestureRecognizer) {
            guard let controller = self.controller, let layout = self.validLayout else {
                return
            }
            let translation = gestureRecognizer.translation(in: gestureRecognizer.view)
            if case .chat = controller.mode {
                switch gestureRecognizer.state {
                case .began:
                    let location = gestureRecognizer.location(in: self.previewContainerView)
                    let startLocation = CGPoint(x: location.x - translation.x, y: location.y - translation.y)
                    if self.focusCrosshairsView.canAdjustExposure(at: startLocation) {
                        self.isAdjustingExposure = true
                        self.exposureTranslation = 0.0
                        self.camera?.beginExposureTargetBiasChange()
                        self.focusCrosshairsView.beginExposureChange()
                    }
                case .changed:
                    if self.isAdjustingExposure {
                        let delta = translation.y - self.exposureTranslation
                        self.exposureTranslation = translation.y
                        let value = chatCameraExposureValue(current: self.focusCrosshairsView.exposureValue, translation: delta)
                        self.focusCrosshairsView.updateExposure(value: value)
                        self.camera?.setExposureTargetBias(chatCameraExposureBias(value: value))
                        return
                    }
                case .ended, .cancelled:
                    if self.isAdjustingExposure {
                        self.isAdjustingExposure = false
                        self.focusCrosshairsView.endExposureChange()
                        return
                    }
                default:
                    break
                }
            }
            switch gestureRecognizer.state {
            case .began:
                break
            case .changed:
                if case .none = self.cameraState.recording, self.cameraState.isStreaming == .none && !self.cameraState.isWaitingForStream {
                    if case .compact = layout.metrics.widthClass {
                        switch controller.mode {
                        case .story:
                            if (translation.x < -10.0 || self.isDismissing) && self.hasAppeared && self.cameraState.collageProgress.isZero {
                                self.isDismissing = true
                                let transitionFraction = 1.0 - max(0.0, translation.x * -1.0) / self.frame.width
                                controller.updateTransitionProgress(transitionFraction, transition: .immediate)
                            } else if translation.y < -10.0 && abs(translation.y) > abs(translation.x) && self.cameraState.collageProgress < 1.0 {
                                controller.presentGallery(fromGesture: true)
                                gestureRecognizer.isEnabled = false
                                gestureRecognizer.isEnabled = true
                            }
                        case .sticker, .avatar, .chat:
                            if (abs(translation.y) > 10.0 || self.isDismissing) && self.hasAppeared && (self.chatPreviewTransformView != nil || cameraBatchAllowsInteractiveDismiss(count: controller.chatBatch?.count ?? 0, pendingCount: controller.chatBatch?.pendingCount ?? 0)) {
                                if let chatPreviewTransformView = self.chatPreviewTransformView {
                                    chatPreviewTransformView.layer.sublayerTransform = CATransform3DMakeTranslation(0.0, translation.y, 0.0)
                                    if !self.isDismissing {
                                        self.setChatInterfaceAppearance(cameraScreenDismissInterfaceAppearance(isDismissing: true), duration: cameraScreenDismissInterfaceAnimationDuration)
                                    }
                                } else {
                                    self.containerView.layer.sublayerTransform = CATransform3DMakeTranslation(0.0, translation.y, 0.0)
                                }
                                if !self.isDismissing {
                                    controller.statusBar.updateStatusBarStyle(.Ignore, animated: true)
                                    self.isDismissing = true
                                    ContainedViewLayoutTransition.animated(duration: 0.25, curve: .easeInOut).updateAlpha(layer: self.backgroundView.layer, alpha: 0.0)
                                }
                            }
                        }
                    }
                }
            case .ended, .cancelled:
                if self.isDismissing {
                    switch controller.mode {
                    case .story:
                        let velocity = gestureRecognizer.velocity(in: self.view)
                        let transitionFraction = 1.0 - max(0.0, translation.x * -1.0) / self.frame.width
                        controller.completeWithTransitionProgress(transitionFraction, velocity: abs(velocity.x), dismissing: true)
                        
                        self.isDismissing = false
                    case .sticker, .avatar, .chat:
                        let velocity = gestureRecognizer.velocity(in: self.view)
                        let completes = cameraScreenModalDismissCompletes(translation: translation.y, velocity: velocity.y, height: self.frame.height)
                        let chatOutcome = cameraBatchPanDismissOutcome(count: controller.chatBatch?.count ?? 0, pendingCount: controller.chatBatch?.pendingCount ?? 0, completes: completes)
                        if self.chatPreviewTransformView != nil, case .dismiss = chatOutcome {
                            self.chatInterfaceDismissedInteractively = true
                            controller.requestDismiss(animated: true, interactive: true)
                        } else if let chatPreviewTransformView = self.chatPreviewTransformView {
                            ContainedViewLayoutTransition.animated(duration: 0.25, curve: .easeInOut).updateAlpha(layer: self.backgroundView.layer, alpha: 1.0)
                            controller.statusBar.updateStatusBarStyle(.White, animated: true)
                            
                            ContainedViewLayoutTransition.animated(duration: 0.3, curve: .spring).updateSublayerTransformOffset(layer: chatPreviewTransformView.layer, offset: .zero)
                            self.setChatInterfaceAppearance(cameraScreenDismissInterfaceAppearance(isDismissing: false), duration: cameraScreenDismissInterfaceAnimationDuration)
                            if case .confirmDiscard = chatOutcome {
                                controller.requestCancel()
                            }
                        } else if completes {
                            self.containerView.layer.sublayerTransform = CATransform3DIdentity
                            self.mainPreviewAnimationWrapperView.center = self.previewContainerView.center.offsetBy(dx: 0.0, dy: translation.y)
                            
                            if let view = self.componentHost.view {
                                view.center = view.center.offsetBy(dx: 0.0, dy: translation.y)
                            }
                            
                            controller.requestDismiss(animated: true, interactive: true)
                        } else {
                            ContainedViewLayoutTransition.animated(duration: 0.25, curve: .easeInOut).updateAlpha(layer: self.backgroundView.layer, alpha: 1.0)
                            controller.statusBar.updateStatusBarStyle(.White, animated: true)
                            
                            ContainedViewLayoutTransition.animated(duration: 0.3, curve: .spring).updateSublayerTransformOffset(layer: self.containerView.layer, offset: .zero)
                        }
                        
                        self.isDismissing = false
                    }
                }
            default:
                break
            }
        }
        
        @objc private func handleTap(_ gestureRecognizer: UITapGestureRecognizer) {
            guard let camera = self.camera else {
                return
            }
            
            let location = gestureRecognizer.location(in: gestureRecognizer.view)
            if let layout = self.validLayout, let inputHeight = layout.inputHeight, inputHeight > 10.0 {
                self.view.endEditing(true)
            } else if self.cameraState.isDualCameraEnabled && self.additionalPreviewContainerView.frame.contains(location) {
                self.toggleCameraPositionAction.invoke(Void())
            } else {
                let location = gestureRecognizer.location(in: self.mainPreviewView)
                let point = self.mainPreviewView.cameraPoint(for: location)
                camera.focus(at: point, autoFocus: false)
                if case .chat = self.controller?.mode {
                    self.isAdjustingExposure = false
                    self.focusCrosshairsView.showFocus(at: gestureRecognizer.location(in: self.previewContainerView))
                }
            }
        }

        @objc private func handleDoubleTap(_ gestureRecognizer: UITapGestureRecognizer) {
            guard !self.cameraState.isCollageEnabled else {
                return
            }
            self.toggleCameraPositionAction.invoke(Void())
        }
        
        private var pipTranslation: CGPoint?
        @objc private func handlePipPan(_ gestureRecognizer: UIPanGestureRecognizer) {
            guard let layout = self.validLayout else {
                return
            }
            let translation = gestureRecognizer.translation(in: self.view)
            let location = gestureRecognizer.location(in: self.view)
            let velocity = gestureRecognizer.velocity(in: self.view)
            
            switch gestureRecognizer.state {
            case .began, .changed:
                self.pipTranslation = translation
                self.containerLayoutUpdated(layout: layout, transition: .immediate)
            case .ended, .cancelled:
                self.pipTranslation = nil
                self.pipPosition = pipPositionForLocation(layout: layout, centerX: self.previewContainerView.convert(CGPoint(x: self.previewContainerView.bounds.midX, y: self.previewContainerView.bounds.midY), to: self.view).x, position: location, velocity: velocity)
                self.containerLayoutUpdated(layout: layout, transition: .spring(duration: 0.4))
                
                self._livestreamMediaSource?.setDualCameraPosition(self.pipPosition)
                
                UserDefaults.standard.set(self.pipPosition.rawValue as NSNumber, forKey: "TelegramStoryCameraDualPosition")
            default:
                break
            }
        }
        
        private var animatingDualCameraPositionSwitch = false
        func animateDualCameraPositionSwitch() {
            let duration: Double = 0.5
            let timingFunction = kCAMediaTimingFunctionSpring
            
            var snapshotView: UIView?
            if let mainSnapshot = self.mainPreviewContainerView.snapshotView(afterScreenUpdates: false) {
                mainSnapshot.frame = self.mainPreviewContainerView.frame
                self.mainPreviewContainerView.superview?.insertSubview(mainSnapshot, belowSubview: self.mainPreviewContainerView)
                
                snapshotView = mainSnapshot
            }
            
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.requestUpdateLayout(transition: .immediate)
            CATransaction.commit()
            
            self.animatingDualCameraPositionSwitch = true
            
            self.additionalPreviewContainerView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            self.additionalPreviewContainerView.layer.animateScale(from: 0.01, to: 1.0, duration: duration, timingFunction: timingFunction)
                        
            self.mainPreviewContainerView.layer.animate(
                from: self.additionalPreviewContainerView.layer.cornerRadius as NSNumber,
                to: self.previewContainerView.layer.cornerRadius as NSNumber,
                keyPath: "cornerRadius",
                timingFunction: timingFunction,
                duration: duration
            )
            
            self.mainPreviewContainerView.layer.animatePosition(
                from: self.additionalPreviewContainerView.center,
                to: self.mainPreviewContainerView.center,
                duration: duration,
                timingFunction: timingFunction
            )
            
            let scale = self.additionalPreviewContainerView.frame.width / self.mainPreviewContainerView.frame.width
            self.mainPreviewContainerView.layer.animateScale(
                from: scale,
                to: 1.0,
                duration: duration,
                timingFunction: timingFunction
            )
            
            self.mainPreviewContainerView.layer.animateBounds(
                from: CGRect(origin: CGPoint(x: 0.0, y: floorToScreenPixels((self.mainPreviewContainerView.bounds.height - self.mainPreviewContainerView.bounds.width) / 2.0)), size: CGSize(width: self.mainPreviewContainerView.bounds.width, height: self.mainPreviewContainerView.bounds.width)),
                to: self.mainPreviewContainerView.bounds,
                duration: duration,
                timingFunction: timingFunction,
                completion: { [weak snapshotView] _ in
                    snapshotView?.removeFromSuperview()
                    self.animatingDualCameraPositionSwitch = false
                }
            )
        }
        
        private var animatedIn = false
        func animateIn() {
            guard let controller = self.controller else {
                return
            }
            self.transitionDimView.alpha = 0.0
            self.backgroundView.alpha = 0.0
            UIView.animate(withDuration: 0.4, animations: {
                self.backgroundView.alpha = 1.0
            })
            
            if let layout = self.validLayout {
                if layout.metrics.isTablet {
                    self.previewFrameLeftDimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
                    self.previewFrameRightDimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.4)
                    controller.statusBar.updateStatusBarStyle(.Hide, animated: true)
                } else {
                    controller.statusBar.updateStatusBarStyle(.White, animated: true)
                }
            }
            
            if let transitionIn = self.controller?.transitionIn, let sourceView = transitionIn.sourceView {
                let sourceLocalFrame = sourceView.convert(transitionIn.sourceRect, to: self.view)
                if transitionIn.useFillAnimation {
                    self.backgroundView.alpha = 1.0
                    self.backgroundView.layer.removeAllAnimations()
                    
                    self.transitionDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, delay: 0.15)
                    
                    let transitionMaskView = UIView()
                    transitionMaskView.frame = self.view.bounds
                    self.view.mask = transitionMaskView
                    
                    let transitionCircleLayer = SimpleShapeLayer()
                    transitionCircleLayer.path = CGPath(ellipseIn: CGRect(origin: .zero, size: CGSize(width: 320.0, height: 320.0)), transform: nil)
                    transitionCircleLayer.fillColor = UIColor.white.cgColor
                    transitionCircleLayer.frame = CGSize(width: 320.0, height: 320.0).centered(in: sourceLocalFrame)
                    transitionMaskView.layer.addSublayer(transitionCircleLayer)
                    
                    let colorFillView = UIView()
                    colorFillView.backgroundColor = self.presentationData.theme.list.itemCheckColors.fillColor
                    colorFillView.frame = self.view.bounds
                    colorFillView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false)
                    self.view.addSubview(colorFillView)
                    
                    let iconLayer = SimpleLayer()
                    iconLayer.contents = generateAddIcon(color: self.presentationData.theme.list.itemCheckColors.foregroundColor)?.cgImage
                    iconLayer.bounds = CGRect(origin: .zero, size: CGSize(width: 30.0, height: 30.0))
                    iconLayer.position = sourceLocalFrame.center
                    colorFillView.layer.addSublayer(iconLayer)
                    
                    let labelLayer = SimpleLayer()
                    if let image = generateAddLabel(strings: self.presentationData.strings, color: self.presentationData.theme.list.itemCheckColors.foregroundColor) {
                        labelLayer.contents = image.cgImage
                        labelLayer.bounds = CGRect(origin: .zero, size: image.size)
                        labelLayer.position = CGPoint(x: sourceLocalFrame.center.x, y: sourceLocalFrame.center.y + 43.0 - UIScreenPixel)
                        colorFillView.layer.addSublayer(labelLayer)
                    }
                    
                    iconLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, delay: 0.1, removeOnCompletion: false)
                    labelLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, delay: 0.1, removeOnCompletion: false)
                    
                    transitionCircleLayer.animateScale(from: sourceLocalFrame.width / 320.0, to: 6.0, duration: 0.6, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, completion: { _ in
                        self.view.mask = nil
                        colorFillView.removeFromSuperview()
                        
                        self.requestUpdateLayout(hasAppeared: true, transition: .immediate)
                    })
                } else {
                    if case .story = controller.mode {
                        let sourceScale = sourceLocalFrame.width / self.previewContainerView.frame.width
                        
                        self.previewContainerView.layer.animatePosition(from: sourceLocalFrame.center, to: self.previewContainerView.center, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, completion: { _ in
                            self.requestUpdateLayout(hasAppeared: true, transition: .immediate)
                        })
                        self.previewContainerView.layer.animateScale(from: sourceScale, to: 1.0, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                        
                        let minSide = min(self.previewContainerView.bounds.width, self.previewContainerView.bounds.height)
                        self.previewContainerView.layer.animateBounds(from: CGRect(origin: CGPoint(x: (self.previewContainerView.bounds.width - minSide) / 2.0, y: (self.previewContainerView.bounds.height - minSide) / 2.0), size: CGSize(width: minSide, height: minSide)), to: self.previewContainerView.bounds, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                        self.previewContainerView.layer.animate(
                            from: minSide / 2.0 as NSNumber,
                            to: self.previewContainerView.layer.cornerRadius as NSNumber,
                            keyPath: "cornerRadius",
                            timingFunction: kCAMediaTimingFunctionSpring,
                            duration: 0.3
                        )
                    } else {
                        if let layout = self.validLayout, layout.safeInsets.left != layout.safeInsets.right || layout.metrics.isTablet {
                            self.mainPreviewView.bounds = CGRect(origin: .zero, size: self.previewContainerView.bounds.size)
                        }
                        self.mainPreviewAnimationWrapperView.bounds = self.mainPreviewView.bounds
                        self.mainPreviewAnimationWrapperView.center = CGPoint(x: self.previewContainerView.frame.width / 2.0, y: self.previewContainerView.frame.height / 2.0)
                        
                        self.mainPreviewView.layer.position = CGPoint(x: self.previewContainerView.frame.width / 2.0, y: self.previewContainerView.frame.height / 2.0)
                        
                        let sourceInnerFrame = sourceView.convert(transitionIn.sourceRect, to: self.previewContainerView)
                        let sourceCenter = sourceInnerFrame.center
                        self.mainPreviewAnimationWrapperView.layer.animatePosition(from: sourceCenter, to: self.mainPreviewAnimationWrapperView.center, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, completion: { _ in
                            self.requestUpdateLayout(hasAppeared: true, transition: .immediate)
                        })
                        
                        var sourceBounds = self.mainPreviewView.bounds
                        if let holder = controller.holder {
                            sourceBounds = CGRect(origin: .zero, size: holder.parentView.frame.size.aspectFitted(sourceBounds.size))
                        }
                        self.mainPreviewAnimationWrapperView.layer.animateBounds(from: sourceBounds, to: self.mainPreviewView.bounds, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                        
                        let sourceScale = max(sourceInnerFrame.width / self.previewContainerView.frame.width, sourceInnerFrame.height / self.previewContainerView.frame.height)
                        self.mainPreviewView.transform = CGAffineTransform.identity
                        self.mainPreviewAnimationWrapperView.layer.animateScale(from: sourceScale, to: 1.0, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, completion: { _ in
                            self.mainPreviewContainerView.addSubview(self.mainPreviewView)
                            Queue.mainQueue().justDispatch {
                                self.animatedIn = true
                                self.requestUpdateLayout(hasAppeared: true, transition: .immediate)
                            }
                        })
                    }
                    
                    if let view = self.componentHost.view {
                        view.layer.animatePosition(from: sourceLocalFrame.center, to: view.center, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                        view.layer.animateScale(from: 0.1, to: 1.0, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                        view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
            } else if case .chat = controller.mode {
                self.animatedIn = true
                self.containerView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                self.containerView.layer.animatePosition(from: CGPoint(x: 0.0, y: 40.0), to: CGPoint(), duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, additive: true, completion: { _ in
                    self.requestUpdateLayout(hasAppeared: true, transition: .immediate)
                })
            }
        }

        func animateOut(completion: @escaping () -> Void) {
            guard let controller = self.controller else {
                return
            }
                                    
            UIView.animate(withDuration: 0.25, animations: {
                self.backgroundView.alpha = 0.0
            })
            if let layout = self.validLayout, layout.metrics.isTablet {
                self.previewFrameLeftDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false)
                self.previewFrameRightDimView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false)
            }

            if let transitionOut = self.controller?.transitionOut(false), let destinationView = transitionOut.destinationView {
                let destinationLocalFrame = destinationView.convert(transitionOut.destinationRect, to: self.view)
                let targetScale = destinationLocalFrame.width / self.previewContainerView.frame.width
                
                let transitionOutCompletion = transitionOut.completion
                
                if case .story = controller.mode {
                    self.previewContainerView.layer.animatePosition(from: self.previewContainerView.center, to: destinationLocalFrame.center, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, completion: { _ in
                        completion()
                        transitionOutCompletion?()
                    })
                    self.previewContainerView.layer.animateScale(from: 1.0, to: targetScale, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
                    
                    let minSide = min(self.previewContainerView.bounds.width, self.previewContainerView.bounds.height)
                    self.previewContainerView.layer.animateBounds(from: self.previewContainerView.bounds, to: CGRect(origin: CGPoint(x: (self.previewContainerView.bounds.width - minSide) / 2.0, y: (self.previewContainerView.bounds.height - minSide) / 2.0), size: CGSize(width: minSide, height: minSide)), duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
                    self.previewContainerView.layer.animate(
                        from: self.previewContainerView.layer.cornerRadius as NSNumber,
                        to: minSide / 2.0 as NSNumber,
                        keyPath: "cornerRadius",
                        timingFunction: kCAMediaTimingFunctionSpring,
                        duration: 0.3,
                        removeOnCompletion: false
                    )
                } else {
                    self.mainPreviewAnimationWrapperView.addSubview(self.mainPreviewView)
                    self.animatedIn = false

                    if let chatPreviewTransformView = self.chatPreviewTransformView {
                        let previewOffsetY = chatPreviewTransformView.layer.sublayerTransform.m42
                        chatPreviewTransformView.layer.removeAnimation(forKey: "sublayerTransform")
                        chatPreviewTransformView.layer.sublayerTransform = CATransform3DIdentity
                        self.mainPreviewAnimationWrapperView.center = self.mainPreviewAnimationWrapperView.center.offsetBy(dx: 0.0, dy: previewOffsetY)
                    }

                    let destinationInnerFrame = destinationView.convert(transitionOut.destinationRect, to: self.previewContainerView)
                    let initialCenter = self.mainPreviewAnimationWrapperView.layer.position
                   
                    self.mainPreviewAnimationWrapperView.center = destinationInnerFrame.center
                    self.mainPreviewAnimationWrapperView.layer.animatePosition(from: initialCenter, to: self.mainPreviewAnimationWrapperView.center, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, completion: { _ in
                        completion()
                        transitionOutCompletion?()
                    })
                    
                    var targetBounds = self.mainPreviewView.bounds
                    if let holder = controller.holder {
                        targetBounds = CGRect(origin: .zero, size: holder.parentView.frame.size.aspectFitted(targetBounds.size))
                    }
                    
                    let previousPosition = self.mainPreviewView.center
                    self.mainPreviewView.center = self.mainPreviewView.center.offsetBy(dx: (targetBounds.width - self.mainPreviewView.bounds.width) / 2.0, dy: (targetBounds.height - self.mainPreviewView.bounds.height) / 2.0)
                    self.mainPreviewView.layer.animatePosition(from: previousPosition, to: self.mainPreviewView.center, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                    
                    self.mainPreviewAnimationWrapperView.layer.animateBounds(from: self.mainPreviewView.bounds, to: targetBounds, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
                    
                    let targetScale = max(destinationInnerFrame.width / self.previewContainerView.frame.width, destinationInnerFrame.height / self.previewContainerView.frame.height)
                    self.mainPreviewAnimationWrapperView.layer.animateScale(from: 1.0, to: targetScale, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
                }
                
                if !self.chatInterfaceDismissedInteractively, let view = self.componentHost.view {
                    view.layer.animatePosition(from: view.center, to: destinationLocalFrame.center, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring)
                    view.layer.animateScale(from: 1.0, to: targetScale, duration: 0.3, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false)
                    view.layer.animateScale(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
                }
            } else if case .chat = controller.mode {
                self.containerView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false)
                self.containerView.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: 40.0), duration: 0.25, removeOnCompletion: false, additive: true, completion: { _ in
                    completion()
                })
            } else {
                completion()
            }

            if !self.chatInterfaceDismissedInteractively {
                self.componentHost.view?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
            }
            if case .story = controller.mode {
                self.previewContainerView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.35, removeOnCompletion: false)
            }
        }
        
        func animateOutToEditor(allowsBottomHandoff: Bool = true) {
            let handsOffBottomRow = allowsBottomHandoff && self.editorHandoffAvailableNow()
            self.cameraIsActive = false
            self.requestUpdateLayout(transition: .immediate)
            
            let transition = ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut))
            if let view = self.componentHost.findTaggedView(tag: cancelButtonTag) {
                transition.setAlpha(view: view, alpha: 0.0)
                cameraScreenAnimateBlur(layer: view.layer, fromRadius: 0.0, toRadius: cameraScreenEditorHandoffBlurRadius)
            }
            if let view = self.componentHost.findTaggedView(tag: dualButtonTag) {
                transition.setAlpha(view: view, alpha: 0.0)
                cameraScreenAnimateBlur(layer: view.layer, fromRadius: 0.0, toRadius: cameraScreenEditorHandoffBlurRadius)
            }
            if let view = self.componentHost.findTaggedView(tag: flashButtonTag) {
                transition.setAlpha(view: view, alpha: 0.0)
                cameraScreenAnimateBlur(layer: view.layer, fromRadius: 0.0, toRadius: cameraScreenEditorHandoffBlurRadius)
            }
            if let view = self.componentHost.findTaggedView(tag: collageButtonTag) {
                transition.setAlpha(view: view, alpha: 0.0)
                cameraScreenAnimateBlur(layer: view.layer, fromRadius: 0.0, toRadius: cameraScreenEditorHandoffBlurRadius)
            }
            if let view = self.componentHost.findTaggedView(tag: zoomControlTag) {
                transition.setAlpha(view: view, alpha: 0.0)
                cameraScreenAnimateBlur(layer: view.layer, fromRadius: 0.0, toRadius: cameraScreenEditorHandoffBlurRadius)
            }
            let captureControlsView = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View
            let modeView = self.componentHost.findTaggedView(tag: modeControlTag) as? ModeComponent.View
            if handsOffBottomRow {
                captureControlsView?.animateShutterOutToEditor(transition: transition)
                self.pendingEditorHandoff = true
                Queue.mainQueue().after(cameraScreenEditorHandoffAdoptTimeout, { [weak self, weak captureControlsView, weak modeView] in
                    guard let self, self.pendingEditorHandoff else {
                        return
                    }
                    self.pendingEditorHandoff = false
                    captureControlsView?.animateOutToEditor(transition: transition)
                    modeView?.animateOutToEditor(transition: transition)
                })
            } else {
                captureControlsView?.animateOutToEditor(transition: transition)
                modeView?.animateOutToEditor(transition: transition)
            }
            
            Queue.mainQueue().after(1.5, {
                self.controller?.updateFocusedCode(nil)
                
                if let collageView = self.collageView {
                    collageView.stopPlayback()
                }
            })
        }
        
        func pauseCameraCapture() {
            self.mainPreviewView.isEnabled = false
            self.additionalPreviewView.isEnabled = false
            self.collageView?.isEnabled = false
            
            #if targetEnvironment(simulator)
            
            #else
            Queue.mainQueue().after(0.3) {
                self.previewBlurPromise.set(true)
            }
            #endif
            self.camera?.stopCapture()
            
            self.cameraIsActive = false
            self.requestUpdateLayout(transition: .immediate)
        }
        
        func resumeCameraCapture(fromGallery: Bool) {
            if !self.mainPreviewView.isEnabled {
                if let snapshot = self.mainPreviewView.snapshotView(afterScreenUpdates: false) {
                    self.mainPreviewView.addSubview(snapshot)
                    self.mainPreviewSnapshotView = snapshot
                }
                if let snapshot = self.additionalPreviewView.snapshotView(afterScreenUpdates: false) {
                    self.additionalPreviewView.addSubview(snapshot)
                    self.additionalPreviewSnapshotView = snapshot
                }
                self.mainPreviewView.isEnabled = true
                self.additionalPreviewView.isEnabled = true
                self.camera?.startCapture()
                
                if #available(iOS 13.0, *) {
                    let _ = (self.mainPreviewView.isPreviewing
                    |> filter {
                        $0
                    }
                    |> take(1)).start(next: { [weak self] _ in
                        if let self {
                            self.previewBlurPromise.set(false)
                        }
                    })
                } else {
                    Queue.mainQueue().after(1.0) {
                        self.previewBlurPromise.set(false)
                    }
                }
                
                self.cameraIsActive = true
                self.requestUpdateLayout(transition: .immediate)
            }
        }
        
        func animateInFromEditor(toGallery: Bool) {
            self.pendingEditorHandoff = false
            let wasHandedOff = self.isEditorHandedOff
            self.isEditorHandedOff = false
            if wasHandedOff && toGallery {
                (self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View)?.clearEditorHandoffStayingHidden()
            }
            if !toGallery {
                self.resumeCameraCapture(fromGallery: false)
                
                if let collageView = self.collageView {
                    collageView.resetPlayback()
                }
                
                self.cameraIsActive = true
                self.requestUpdateLayout(transition: .immediate)
                
                let transition = ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut))
                if let view = self.componentHost.findTaggedView(tag: cancelButtonTag) {
                    transition.setAlpha(view: view, alpha: 1.0)
                    cameraScreenAnimateBlur(layer: view.layer, fromRadius: cameraScreenEditorHandoffBlurRadius, toRadius: 0.0)
                }
                if let view = self.componentHost.findTaggedView(tag: dualButtonTag) {
                    transition.setAlpha(view: view, alpha: 1.0)
                    cameraScreenAnimateBlur(layer: view.layer, fromRadius: cameraScreenEditorHandoffBlurRadius, toRadius: 0.0)
                }
                if let view = self.componentHost.findTaggedView(tag: flashButtonTag) {
                    transition.setAlpha(view: view, alpha: 1.0)
                    cameraScreenAnimateBlur(layer: view.layer, fromRadius: cameraScreenEditorHandoffBlurRadius, toRadius: 0.0)
                }
                if let view = self.componentHost.findTaggedView(tag: collageButtonTag) {
                    transition.setAlpha(view: view, alpha: 1.0)
                    cameraScreenAnimateBlur(layer: view.layer, fromRadius: cameraScreenEditorHandoffBlurRadius, toRadius: 0.0)
                }
                if let view = self.componentHost.findTaggedView(tag: zoomControlTag) {
                    transition.setAlpha(view: view, alpha: 1.0)
                    cameraScreenAnimateBlur(layer: view.layer, fromRadius: cameraScreenEditorHandoffBlurRadius, toRadius: 0.0)
                }
                if wasHandedOff {
                    (self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View)?.restoreFromEditorHandoff(transition: transition, delay: cameraScreenEditorReturnContentDelay)
                    (self.componentHost.findTaggedView(tag: modeControlTag) as? ModeComponent.View)?.restoreFromEditorHandoff(delay: cameraScreenEditorReturnContentDelay)
                } else {
                    if let view = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View {
                        view.animateInFromEditor(transition: transition)
                    }
                    if let view = self.componentHost.findTaggedView(tag: modeControlTag) as? ModeComponent.View {
                        view.animateInFromEditor(transition: transition)
                    }
                }
            }
        }
        
        func updateModalTransitionFactor(_ value: CGFloat, transition: ContainedViewLayoutTransition) {
            guard let layout = self.validLayout, case .compact = layout.metrics.widthClass else {
                return
            }
            
            let progress = 1.0 - value
            let maxScale = (layout.size.width - 16.0 * 2.0) / layout.size.width
            
            let topInset: CGFloat = (layout.statusBarHeight ?? 0.0) + 5.0
            let targetTopInset = ceil((layout.statusBarHeight ?? 0.0) - (layout.size.height - layout.size.height * maxScale) / 2.0)
            let deltaOffset = (targetTopInset - topInset)
            
            let scale = 1.0 * progress + (1.0 - progress) * maxScale
            let offset = (1.0 - progress) * deltaOffset
            transition.updateSublayerTransformScaleAndOffset(layer: self.containerView.layer, scale: scale, offset: CGPoint(x: 0.0, y: offset), beginWithCurrentState: true)
            self.updateBottomRowCounterScale(CameraScreenContainerScale(scale: scale, offset: CGPoint(x: 0.0, y: offset), center: CGPoint(x: self.containerView.bounds.midX, y: self.containerView.bounds.midY)), transition: transition)
        }

        private func originInContainer(of view: UIView) -> CGPoint {
            var point = view.frame.origin
            var current = view.superview
            while let superview = current, superview !== self.containerView {
                point.x += superview.frame.minX - superview.bounds.minX
                point.y += superview.frame.minY - superview.bounds.minY
                current = superview.superview
            }
            return point
        }

        private func updateBottomRowCounterScale(_ containerScale: CameraScreenContainerScale, transition: ContainedViewLayoutTransition) {
            let isIdentity = abs(containerScale.scale - 1.0) < .ulpOfOne && abs(containerScale.offset.y) < .ulpOfOne
            if let captureControlsView = self.componentHost.findTaggedView(tag: captureControlsTag) as? CaptureControlsComponent.View {
                captureControlsView.updateContainerScale(isIdentity ? nil : containerScale, originInContainer: self.originInContainer(of: captureControlsView), transition: transition)
            }
            if let modeView = self.componentHost.findTaggedView(tag: modeControlTag) {
                let origin = self.originInContainer(of: modeView)
                let center = CGPoint(x: origin.x + modeView.bounds.width * 0.5, y: origin.y + modeView.bounds.height * 0.5)
                let counter = isIdentity ? .identity : containerScale.counterTransform(at: center)
                cameraScreenUpdateSublayerTransform(layer: modeView.layer, transform: CATransform3DConcat(CATransform3DMakeScale(counter.scale, counter.scale, 1.0), CATransform3DMakeTranslation(counter.translation.x, counter.translation.y, 0.0)), transition: transition)
            }
        }
        
        func presentDraftTooltip() {
            guard let sourceView = self.componentHost.findTaggedView(tag: galleryButtonTag), let absoluteLocation = sourceView.superview?.convert(sourceView.center, to: self.view) else {
                return
            }
            
            let location = CGRect(origin: CGPoint(x: absoluteLocation.x, y: absoluteLocation.y - 29.0), size: CGSize())
                        
            let controller = TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: self.presentationData.strings.Story_Camera_TooltipDraftSaved), location: .point(location, .bottom), displayDuration: .default, inset: 16.0, shouldDismissOnTouch: { _, _ in
                return .ignore
            })
            self.controller?.present(controller, in: .current)
        }
        
        func presentDualCameraTooltip() {
            guard let sourceView = self.componentHost.findTaggedView(tag: dualButtonTag), self.cameraState.isDualCameraEnabled else {
                return
            }
            
            let parentFrame = self.view.convert(self.bounds, to: nil)
            let location = sourceView.convert(sourceView.bounds, to: nil).offsetBy(dx: -parentFrame.minX, dy: 0.0)
            
            let accountManager = self.context.sharedContext.accountManager
            let tooltipController = TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: self.presentationData.strings.Story_Camera_TooltipDisableDual), textAlignment: .center, location: .point(location, .right), displayDuration: .custom(5.0), inset: 16.0, shouldDismissOnTouch: { point, containerFrame in
                if containerFrame.contains(point) {
                    let _ = ApplicationSpecificNotice.incrementStoriesDualCameraTip(accountManager: accountManager, count: 2).start()
                    return .dismiss(consume: true)
                }
                return .ignore
            })
            self.controller?.present(tooltipController, in: .current)
        }
        
        func presentCollageDisableTooltip() {
            guard let sourceView = self.componentHost.findTaggedView(tag: disableCollageButtonTag) else {
                return
            }

            let parentFrame = self.view.convert(self.bounds, to: nil)
            let location = sourceView.convert(sourceView.bounds, to: nil).offsetBy(dx: -parentFrame.minX, dy: 0.0)

            let tooltipController = TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: self.presentationData.strings.Camera_CollageRemoveHint), textAlignment: .center, location: .point(location, .top), displayDuration: .custom(5.0), inset: 16.0, shouldDismissOnTouch: { _, _ in
                return .ignore
            })
            self.controller?.present(tooltipController, in: .current)
        }

        func presentCameraTooltip() {
            guard let sourceView = self.componentHost.findTaggedView(tag: captureControlsTag) else {
                return
            }
            
            let parentFrame = self.view.convert(self.bounds, to: nil)
            let absoluteFrame = sourceView.convert(sourceView.bounds, to: nil).offsetBy(dx: -parentFrame.minX, dy: 0.0)
            let location = CGRect(origin: CGPoint(x: absoluteFrame.midX, y: absoluteFrame.minY + 3.0), size: CGSize())
            
            let accountManager = self.context.sharedContext.accountManager
            let tooltipController = TooltipScreen(account: self.context.account, sharedContext: self.context.sharedContext, text: .plain(text: self.presentationData.strings.Story_Camera_TooltipTakePhotos), textAlignment: .center, location: .point(location, .bottom), displayDuration: .custom(4.5), inset: 16.0, shouldDismissOnTouch: { [weak self] point, containerFrame in
                if containerFrame.contains(point) {
                    let _ = ApplicationSpecificNotice.incrementStoriesCameraTip(accountManager: accountManager).start()
                    Queue.mainQueue().justDispatch {
                        self?.maybePresentTooltips()
                    }
                    return .dismiss(consume: true)
                }
                return .ignore
            })
            self.controller?.present(tooltipController, in: .current)
        }
        
        func presentCollageManagementTooltipIfNeeded() {
            guard self.cameraState.isCollageEnabled, self.collage?.results.isEmpty ?? true else {
                return
            }
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            let tooltipController = UndoOverlayController(presentationData: presentationData, content: .info(title: nil, text: presentationData.strings.Camera_CollageManagementTooltip, timeout: 2.0, customUndoText: nil), elevatedLayout: false, action: { _ in
                return true
            })
            self.controller?.present(tooltipController, in: .current)
        }

        func maybePresentTooltips() {
            guard let layout = self.validLayout, case .compact = layout.metrics.widthClass else {
                return
            }
            if let controller = self.controller, !cameraScreenStoryControls(mode: controller.mode.kind).tooltips {
                return
            }
            let _ = (ApplicationSpecificNotice.incrementStoriesCameraTip(accountManager: self.context.sharedContext.accountManager)
            |> deliverOnMainQueue).start(next: { [weak self] count in
                guard let self else {
                    return
                }
                if count > 1 {
                    let _ = (ApplicationSpecificNotice.getStoriesDualCameraTip(accountManager: self.context.sharedContext.accountManager)
                    |> deliverOnMainQueue).start(next: { [weak self] count in
                        guard let self else {
                            return
                        }
                        if count < 2 {
                            self.presentDualCameraTooltip()
                        }
                    })
                    return
                } else {
                    self.presentCameraTooltip()
                }
            })
        }

        fileprivate func dismissAllTooltips() {
            guard let controller = self.controller else {
                return
            }
            controller.window?.forEachController({ controller in
                if let controller = controller as? TooltipScreen {
                    controller.dismiss()
                }
            })
            controller.forEachController({ controller in
                if let controller = controller as? TooltipScreen {
                    controller.dismiss()
                }
                return true
            })
        }
        
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            let result = super.hitTest(point, with: event)
            if result == self.componentHost.view {
                if self.additionalPreviewContainerView.bounds.contains(self.view.convert(point, to: self.additionalPreviewContainerView)) {
                    return self.additionalPreviewContainerView
                } else {
                    if let collageView = self.collageView {
                        return collageView.hitTest(self.view.convert(point, to: collageView), with: event)
                    } else {
                        return self.mainPreviewView
                    }
                }
            }
            return result
        }
        
        func requestUpdateLayout(transition: ComponentTransition) {
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout: layout, forceUpdate: true, hasAppeared: self.hasAppeared, transition: transition)
            }
        }
        
        
        func requestUpdateLayout(hasAppeared: Bool, transition: ComponentTransition) {
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout: layout, forceUpdate: true, hasAppeared: hasAppeared, transition: transition)
            }
        }

        fileprivate var hasAppeared = false
        func containerLayoutUpdated(layout: ContainerViewLayout, forceUpdate: Bool = false, hasAppeared: Bool = false, transition: ComponentTransition) {
            guard let controller = self.controller else {
                return
            }
            let isFirstTime = self.validLayout == nil
            self.validLayout = layout
            
            let isTablet = layout.metrics.isTablet
            
            var topInset: CGFloat = (layout.statusBarHeight ?? 0.0) + 5.0
            var previewSize: CGSize
            var previewOriginX: CGFloat = 0.0
            if isTablet {
                previewSize = CGSize(width: floorToScreenPixels(layout.size.height / 1.77778), height: layout.size.height)
            } else {
                previewSize = CGSize(width: layout.size.width, height: floorToScreenPixels(layout.size.width * 1.77778))
                if let placement = storyPreviewBandPlacement(containerSize: layout.size, safeInsets: layout.safeInsets) {
                    previewOriginX = placement.x
                    previewSize = placement.size
                }
                if layout.size.height < previewSize.height + 30.0 {
                    topInset = 0.0
                }
            }
            // Clamped like the story editor's: a 9:16 viewfinder much taller than the screen (iPhone Duo's unfolded
            // screen in portrait, 238pt over) would otherwise put the bottom controls below the screen.
            var bottomInset = max(0.0, layout.size.height - previewSize.height - topInset)
            if !isTablet {
                // The bottom controls stay above the home indicator. Below a 9:16 viewfinder that fits there is always more
                // room than the indicator takes; one taller than the screen leaves none, which until iPhone Duo only
                // happened on home-button phones (its folded screen, 150pt over, put the mode selector on the indicator).
                bottomInset = max(bottomInset, layout.intrinsicInsets.bottom)
            }
            
            let panelWidth: CGFloat
            var previewFrame: CGRect
            let viewfinderFrame: CGRect
            var chatScreenLayout: CameraScreenChatScreenLayout?
            if isTablet {
                previewFrame = CGRect(origin: .zero, size: layout.size)
                viewfinderFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((layout.size.width - previewSize.width) / 2.0), y: 0.0), size: previewSize)
                panelWidth = viewfinderFrame.minX
            } else {
                previewFrame = CGRect(origin: CGPoint(x: previewOriginX, y: topInset), size: previewSize)
                viewfinderFrame = previewFrame
                panelWidth = 0.0
                
                var captureKind = self.cameraState.mode.captureKind
                if case .chat = controller.mode {
                    captureKind = chatCameraEffectiveCaptureKind(captureKind: captureKind, isRecording: self.cameraState.recording != .none)
                }
                let aspectRatio = cameraScreenPreviewAspectRatio(mode: controller.mode.kind, captureKind: captureKind, isTablet: isTablet)
                if case .chat = controller.mode, aspectRatio < 1.77 {
                    let aspectHeight = floorToScreenPixels(previewSize.width * aspectRatio)
                    previewFrame = CGRect(origin: CGPoint(x: previewOriginX, y: topInset + floorToScreenPixels((previewSize.height - aspectHeight) / 2.0)), size: CGSize(width: previewSize.width, height: aspectHeight))
                }
                if case .chat = controller.mode, layout.safeInsets.left != layout.safeInsets.right {
                    let screenLayout = CameraScreenChatScreenLayout(screenSize: layout.size, captureKind: captureKind)
                    previewFrame = screenLayout.previewFrame
                    chatScreenLayout = screenLayout
                }
            }
            
            var componentLayout = layout
            var componentOriginX: CGFloat = 0.0
            if controller.mode.kind != .chat, let band = storyControlsBandLayout(layout) {
                componentLayout = band.layout
                componentOriginX = band.originX
            }
            
            let environment = ViewControllerComponentContainer.Environment(
                // Beside iPhone Duo's status island (unfolded portrait) the top row sits at the compact status height,
                // its right controls clear of the island (`navigationBarTrailingButtonsInset`).
                statusBarHeight: layout.navigationBarStatusBarHeight ?? 0.0,
                fullStatusBarHeight: layout.statusBarHeight ?? 0.0,
                navigationHeight: 0.0,
                safeInsets: UIEdgeInsets(
                    top: topInset,
                    left: componentLayout.safeInsets.left,
                    bottom: bottomInset,
                    right: componentLayout.safeInsets.right
                ),
                reservedCorners: componentLayout.reservedCorners,
                navigationBarTrailingButtonsInset: layout.navigationBarTrailingButtonsInset,
                additionalInsets: layout.additionalInsets,
                inputHeight: layout.inputHeight ?? 0.0,
                metrics: layout.metrics,
                deviceMetrics: layout.deviceMetrics,
                orientation: nil,
                isVisible: true,
                theme: self.presentationData.theme,
                strings: self.presentationData.strings,
                dateTimeFormat: self.presentationData.dateTimeFormat,
                controller: { [weak self] in
                    return self?.controller
                }
            )

            var transition = transition
            if isFirstTime {
                transition = transition.withUserData(CameraScreenTransition.animateIn)
            } else if hasAppeared && !self.hasAppeared {
                self.hasAppeared = hasAppeared
                transition = transition.withUserData(CameraScreenTransition.finishedAnimateIn)
                
                if self.camera != nil {
                    self.maybePresentTooltips()
                } else if case .notDetermined = self.cameraAuthorizationStatus {
                    self.requestDeviceAccess()
                } else if case .notDetermined = self.microphoneAuthorizationStatus, self.requestsMicrophoneAccess {
                    self.requestDeviceAccess()
                }
                self.didAppear()
            }
            
            
            let componentSize = self.componentHost.update(
                transition: transition,
                component: AnyComponent(
                    CameraScreenComponent(
                        context: self.context,
                        mode: controller.mode,
                        cameraState: self.cameraState,
                        cameraAuthorizationStatus: self.cameraAuthorizationStatus,
                        microphoneAuthorizationStatus: self.microphoneAuthorizationStatus,
                        hasAppeared: self.hasAppeared,
                        isVisible: self.cameraIsActive && !self.hasGallery && self.postingAvailable,
                        panelWidth: panelWidth,
                        chatScreenLayout: chatScreenLayout,
                        resolvedCodePeer: controller.resolvedCodePeer,
                        batchCount: self.chatChromeBatchCount,
                        animateFlipAction: self.animateFlipAction,
                        animateShutter: { [weak self] in
                            guard let self else {
                                return
                            }
                            
                            if self.cameraState.isCollageEnabled {
                                self.collageView?.resetPlayback()
                            }
                            
                            if !self.cameraState.isCollageEnabled, case .none = self.cameraState.recording {
                                self.mainPreviewContainerView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                            }
                        },
                        toggleCameraPositionAction: self.toggleCameraPositionAction,
                        dismissCollageSelection: self.dismissCollageSelection,
                        getController: { [weak self] in
                            return self?.controller
                        },
                        present: { [weak self] c in
                            self?.controller?.present(c, in: .window(.root))
                        },
                        push: { [weak self] c in
                            self?.controller?.push(c)
                        },
                        completion: self.completion,
                        openResolvedPeer: { [weak self] peer in
                            guard let self, let controller = self.controller else {
                                return
                            }
                            let context = self.context
                            let navigationController = controller.navigationController as? NavigationController
                            let noPaidMessagesToken = controller.resolvedCodePeer?.id == peer.id ? controller.resolvedCodeNoPaidMessagesToken : nil
                            controller.requestDismiss(animated: true, interactive: false)
                            Queue.mainQueue().after(0.4) {
                                guard let navigationController else {
                                    return
                                }
                                if let noPaidMessagesToken {
                                    // The code removes the fee: the token is imported on the way to the chat, as the QR scanner does.
                                    context.sharedContext.openResolvedUrl(.noPaidMessagesToken(peer: peer._asPeer(), token: noPaidMessagesToken), context: context, urlContext: .generic, navigationController: navigationController, forceExternal: false, forceUpdate: false, openPeer: { [weak navigationController] peer, _ in
                                        guard let navigationController else {
                                            return
                                        }
                                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                                    }, sendFile: nil, sendSticker: nil, sendEmoji: nil, requestMessageActionUrlAuth: nil, joinVoiceChat: { _, _, _ in
                                    }, present: { [weak navigationController] c, a in
                                        (navigationController?.viewControllers.last as? ViewController)?.present(c, in: .window(.root), with: a)
                                    }, dismissInput: {
                                    }, contentContext: nil, progress: nil, completion: nil)
                                } else {
                                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer)))
                                }
                            }
                        }
                    )
                ),
                environment: {
                    environment
                },
                forceUpdate: forceUpdate,
                containerSize: componentLayout.size
            )
            if let componentView = self.componentHost.view {
                if componentView.superview == nil {
                    if let chatInterfaceView = self.chatInterfaceView {
                        chatInterfaceView.addSubview(componentView)
                    } else {
                        self.containerView.insertSubview(componentView, belowSubview: transitionDimView)
                    }
                    componentView.clipsToBounds = true
                }
            
                let componentFrame = CGRect(origin: CGPoint(x: componentOriginX, y: 0.0), size: componentSize)
                transition.setFrame(view: componentView, frame: componentFrame)
            }
            if controller.chatBatch != nil {
                self.setupChatBatchIfNeeded()
                self.updateChatBatchViews(layout: layout)
            }

            transition.setPosition(view: self.backgroundView, position: CGPoint(x: layout.size.width / 2.0, y: layout.size.height / 2.0))
            transition.setBounds(view: self.backgroundView, bounds: CGRect(origin: .zero, size: layout.size))
            
            if !self.hasGallery {
                transition.setPosition(view: self.containerView, position: CGPoint(x: layout.size.width / 2.0, y: layout.size.height / 2.0))
            }
            transition.setBounds(view: self.containerView, bounds: CGRect(origin: .zero, size: layout.size))
            if let chatPreviewTransformView = self.chatPreviewTransformView {
                transition.setFrame(view: chatPreviewTransformView, frame: CGRect(origin: .zero, size: layout.size))
            }
            if let chatInterfaceView = self.chatInterfaceView {
                transition.setFrame(view: chatInterfaceView, frame: CGRect(origin: .zero, size: layout.size))
            }
            
            transition.setFrame(view: self.transitionDimView, frame: CGRect(origin: .zero, size: layout.size))
            
            let previewContainerFrame: CGRect
            if isTablet {
                previewContainerFrame = CGRect(origin: .zero, size: layout.size)
            } else {
                previewContainerFrame = previewFrame
            }
            
            transition.setFrame(view: self.previewContainerView, frame: previewContainerFrame)
            transition.setFrame(view: self.collageContainerView, frame: CGRect(origin: .zero, size: previewContainerFrame.size))
            
            transition.setFrame(view: self.codeFrameView, frame: CGRect(origin: .zero, size: previewContainerFrame.size))
            transition.setFrame(view: self.focusCrosshairsView, frame: CGRect(origin: .zero, size: previewContainerFrame.size))
            if let documentFrameTopDimView = self.documentFrameTopDimView, let documentFrameBottomDimView = self.documentFrameBottomDimView {
                let documentFrameRects = cameraScreenDocumentFrameDimRects(containerSize: previewContainerFrame.size)
                transition.setFrame(view: documentFrameTopDimView, frame: documentFrameRects.top)
                transition.setFrame(view: documentFrameBottomDimView, frame: documentFrameRects.bottom)
            }
            self.codeFrameView.update(size: previewContainerFrame.size, code: controller.focusedCode)
            
            if self.cameraState.isCollageEnabled {
                let collage: CameraCollage
                if let current = self.collage {
                    collage = current
                    collage.grid = self.cameraState.collageGrid
                } else {
                    collage = CameraCollage(grid: self.cameraState.collageGrid)
                    self.collage = collage
                    
                    self.collageStateDisposable = (collage.state
                    |> deliverOnMainQueue).start(next: { [weak self] collageState in
                        guard let self else {
                            return
                        }
                        self.updatingCollageProgress = true
                        self.controller?.updateCameraState({ state in
                            return state.updatedCollageProgress(collageState.innerProgress)
                        }, transition: .spring(duration: 0.3))
                        self.updatingCollageProgress = false
                    })
                    
                    controller.galleryController = nil
                }
                var added = false
                let collageView: CameraCollageView
                if let current = self.collageView {
                    collageView = current
                } else {
                    collageView = CameraCollageView(context: self.context, collage: collage, cornerRadius: self.previewContainerView.layer.cornerRadius, cameraVideoSource: self.cameraVideoSource, cameraContainerView: self.mainPreviewContainerView)
                    collageView.getOverlayViews = { [weak self] in
                        guard let self, let view = self.componentHost.view else {
                            return []
                        }
                        return [view]
                    }
                    collageView.requestGridReduce = { [weak self] in
                        guard let self, self.cameraState.isCollageEnabled else {
                            return
                        }
                        if self.cameraState.collageGrid.count == 2 {
                            self.controller?.updateCameraState({ $0.updatedIsCollageEnabled(false).updatedCollageProgress(0.0) }, transition: .spring(duration: 0.3))
                        } else {
                            let currentCount = self.cameraState.collageGrid.count
                            for grid in collageGrids {
                                if grid.count == currentCount - 1 {
                                    self.controller?.updateCameraState({ $0.updatedCollageGrid(grid) }, transition: .spring(duration: 0.3))
                                    break
                                }
                            }
                        }
                    }
                    collageView.presentController = { [weak controller] c in
                        controller?.presentInGlobalOverlay(c)
                    }
                    self.collageView = collageView
                    self.collageContainerView.addSubview(collageView)
                    added = true
                }
                transition.setFrame(view: collageView, frame: CGRect(origin: .zero, size: previewContainerFrame.size))
                if !self.updatingCollageProgress || added {
                    collageView.updateLayout(size: previewContainerFrame.size, transition: transition)
                }
                
                if added {
                    collageView.animateIn(transition: transition)
                }
                
                self.collageContainerView.isHidden = false
            } else {
                self.collageStateDisposable?.dispose()
                self.collageStateDisposable = nil

                if let collageView = self.collageView {
                    collageView.animateOut(transition: transition, completion: { [weak collageView] in
                        self.previewContainerView.insertSubview(self.mainPreviewContainerView, at: 0)
                        collageView?.removeFromSuperview()
                        self.collageContainerView.isHidden = true
                    })
                    self.collageView = nil
                    self.collage = nil
                } else {
                    transition.setFrame(view: self.mainPreviewContainerView, frame: CGRect(origin: .zero, size: previewContainerFrame.size))
                }
            }
        
            transition.setFrame(view: self.previewBlurView, frame: CGRect(origin: .zero, size: previewContainerFrame.size))
            
            let isDualCameraEnabled = self.cameraState.isDualCameraEnabled
            let dualCamUpdated = self.appliedDualCamera != isDualCameraEnabled
            self.appliedDualCamera = isDualCameraEnabled
            
            let dualCameraSize: CGFloat = 160.0
            let circleSide = floorToScreenPixels(previewSize.width * dualCameraSize / 393.0)

            let pipLeftInset = max(0.0, layout.safeInsets.left - previewContainerFrame.minX)
            let pipRightInset = max(0.0, previewContainerFrame.maxX - (layout.size.width - layout.safeInsets.right))
            let pipIsLeft = self.pipPosition == .topLeft || self.pipPosition == .bottomLeft
            let pipIsBottom = self.pipPosition == .bottomLeft || self.pipPosition == .bottomRight
            // On iPhone Duo unfolded the viewfinder's bottom edge is below the screen: a bottom corner keeps to the shutter
            // instead.
            var pipShutterCenterY: CGFloat?
            if !isTablet && layout.reservedCorners != .none {
                let shutterCenterY = storyCameraShutterCenterY(containerHeight: layout.size.height, bottomInset: bottomInset, controlsBottomInset: storyCameraControlsBottomInset(containerHeight: layout.size.height, viewfinderHeight: previewSize.height))
                pipShutterCenterY = shutterCenterY - previewContainerFrame.minY
            }
            var origin = cameraDualPreviewCenter(
                isLeft: pipIsLeft,
                isBottom: pipIsBottom,
                viewfinderWidth: previewSize.width,
                containerSize: previewFrame.size,
                visibleHeight: layout.size.height - previewContainerFrame.minY,
                leftInset: pipLeftInset,
                rightInset: pipRightInset,
                shutterCenterY: pipShutterCenterY,
                shutterCenterAboveViewfinderBottom: storyCameraShutterCenterAboveViewfinderBottom
            )
            if !isDualCameraEnabled {
                origin = origin.offsetBy(dx: pipIsLeft ? -180.0 : 180.0, dy: 0.0)
            }
            
            if let pipTranslation = self.pipTranslation {
                origin = origin.offsetBy(dx: pipTranslation.x, dy: pipTranslation.y)
            }
            
            let additionalPreviewInnerSize = previewFrame.size.aspectFilled(CGSize(width: circleSide, height: circleSide))
    
            let additionalPreviewFrame = CGRect(origin: CGPoint(x: origin.x - circleSide / 2.0, y: origin.y - circleSide / 2.0), size: CGSize(width: circleSide, height: circleSide))
            
            if !self.animatingDualCameraPositionSwitch {
                transition.setPosition(view: self.additionalPreviewContainerView, position: additionalPreviewFrame.center)
                transition.setBounds(view: self.additionalPreviewContainerView, bounds: CGRect(origin: .zero, size: additionalPreviewFrame.size))
                self.additionalPreviewContainerView.layer.cornerRadius = additionalPreviewFrame.width / 2.0
                transition.setScale(view: self.additionalPreviewContainerView, scale: isDualCameraEnabled ? 1.0 : 0.1)
            }
            
            transition.setAlpha(view: self.additionalPreviewContainerView, alpha: isDualCameraEnabled ? 1.0 : 0.0)
            
            if dualCamUpdated && isDualCameraEnabled {
                if case .back = self.cameraState.position {
                    self.additionalPreviewView.resetPlaceholder(front: true)
                } else {
                    self.mainPreviewView.resetPlaceholder(front: false)
                }
            }
            
            var mainPreviewInnerSize = previewFrame.size
            
            let mainPreviewView: CameraSimplePreviewView
            let additionalPreviewView: CameraSimplePreviewView
            if case .front = self.cameraState.position, isDualCameraEnabled {
                mainPreviewView = self.additionalPreviewView
                additionalPreviewView = self.mainPreviewView
                
                mainPreviewInnerSize = CGSize(width: floorToScreenPixels(mainPreviewInnerSize.height / 3.0 * 4.0), height: mainPreviewInnerSize.height)
            } else {
                mainPreviewView = self.mainPreviewView
                additionalPreviewView = self.additionalPreviewView
            }
            
            let mainPreviewInnerFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((previewFrame.width - mainPreviewInnerSize.width) / 2.0), y: floorToScreenPixels((previewFrame.height - mainPreviewInnerSize.height) / 2.0)), size: mainPreviewInnerSize)
            let additionalPreviewInnerFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((circleSide - additionalPreviewInnerSize.width) / 2.0), y: floorToScreenPixels((circleSide - additionalPreviewInnerSize.height) / 2.0)), size: additionalPreviewInnerSize)
            
            let waitsForPreviewTransition = [.sticker, .avatar].contains(controller.mode) || (controller.mode.kind == .chat && controller.transitionIn != nil)
            if mainPreviewView.superview != self.mainPreviewContainerView {
                if waitsForPreviewTransition, !self.animatedIn {
                    
                } else {
                    self.mainPreviewContainerView.insertSubview(mainPreviewView, at: 0)
                }
            }
            if additionalPreviewView.superview != self.additionalPreviewContainerView {
                self.additionalPreviewContainerView.insertSubview(additionalPreviewView, at: 0)
            }
            
            let animatesMainPreviewFrame = self.animatedIn && (chatScreenLayout != nil || controller.mode.kind == .chat)
            if waitsForPreviewTransition && !self.animatedIn {
            } else if animatesMainPreviewFrame {
                transition.setFrame(view: mainPreviewView, frame: mainPreviewInnerFrame)
            } else {
                mainPreviewView.frame = mainPreviewInnerFrame
            }
            self.updateCaptureKindSnapshot(containerSize: previewFrame.size, transition: transition)

            additionalPreviewView.frame = additionalPreviewInnerFrame
                              
            var leftDimFrame = CGRect(origin: .zero, size: CGSize(width: viewfinderFrame.minX, height: viewfinderFrame.height))
            var rightDimFrame = CGRect(origin: CGPoint(x: viewfinderFrame.maxX, y: 0.0), size: CGSize(width: viewfinderFrame.minX + 1.0, height: viewfinderFrame.height))
            if isTablet && controller.mode.kind == .chat {
                leftDimFrame.size.width = min(panelWidth, 88.0)
                let rightDimWidth = min(panelWidth, 185.0) + layout.safeInsets.right
                rightDimFrame = CGRect(origin: CGPoint(x: layout.size.width - rightDimWidth, y: 0.0), size: CGSize(width: rightDimWidth, height: viewfinderFrame.height))
            }

            self.previewFrameLeftDimView.isHidden = !isTablet
            transition.setFrame(view: self.previewFrameLeftDimView, frame: leftDimFrame)

            self.previewFrameRightDimView.isHidden = !isTablet
            transition.setFrame(view: self.previewFrameRightDimView, frame: rightDimFrame)
            
            // The strip rounds the left corners of the screen the camera pushes aside (the chat list) as the screen's own
            // left corners are rounded: on iPhone Duo's folded screen they differ from the right ones (8pt on the hinge
            // side, 59pt outside).
            let screenCornerRadii = layout.screenCornerRadii
            let transitionCornersWidth = max(screenCornerRadii.topLeft, screenCornerRadii.bottomLeft)
            if transitionCornersWidth > 0.0, self.transitionCornersRadii != screenCornerRadii {
                self.transitionCornersRadii = screenCornerRadii
                if screenCornerRadii.isUniform {
                    let screenCornerRadius = transitionCornersWidth
                    self.transitionCornersView.image = generateImage(CGSize(width: screenCornerRadius, height: screenCornerRadius * 3.0), rotatedContext: { size, context in
                        context.setFillColor(UIColor.black.cgColor)
                        context.fill(CGRect(origin: .zero, size: size))
                        context.setBlendMode(.clear)

                        let path = UIBezierPath(roundedRect: CGRect(origin: .zero, size: CGSize(width: size.width * 2.0, height: size.height)), cornerRadius: size.width)
                        context.addPath(path.cgPath)
                        context.fillPath()
                    })?.stretchableImage(withLeftCapWidth: 0, topCapHeight: Int(screenCornerRadius))
                } else {
                    let topRadius = screenCornerRadii.topLeft
                    let bottomRadius = screenCornerRadii.bottomLeft
                    self.transitionCornersView.image = generateImage(CGSize(width: transitionCornersWidth, height: topRadius + bottomRadius + 1.0), rotatedContext: { size, context in
                        context.setFillColor(UIColor.black.cgColor)
                        context.fill(CGRect(origin: .zero, size: size))
                        context.setBlendMode(.clear)

                        let path = CGMutablePath()
                        path.move(to: CGPoint(x: topRadius, y: 0.0))
                        path.addLine(to: CGPoint(x: size.width, y: 0.0))
                        path.addLine(to: CGPoint(x: size.width, y: size.height))
                        path.addLine(to: CGPoint(x: bottomRadius, y: size.height))
                        path.addArc(tangent1End: CGPoint(x: 0.0, y: size.height), tangent2End: CGPoint(x: 0.0, y: size.height - bottomRadius), radius: bottomRadius)
                        path.addLine(to: CGPoint(x: 0.0, y: topRadius))
                        path.addArc(tangent1End: CGPoint(x: 0.0, y: 0.0), tangent2End: CGPoint(x: topRadius, y: 0.0), radius: topRadius)
                        path.closeSubpath()
                        context.addPath(path)
                        context.fillPath()
                    })?.resizableImage(withCapInsets: UIEdgeInsets(top: topRadius, left: 0.0, bottom: bottomRadius, right: 0.0), resizingMode: .stretch)
                }
            }
            self.transitionCornersView.isHidden = isTablet

            transition.setPosition(view: self.transitionCornersView, position: CGPoint(x: layout.size.width + transitionCornersWidth / 2.0, y: layout.size.height / 2.0))
            transition.setBounds(view: self.transitionCornersView, bounds: CGRect(origin: .zero, size: CGSize(width: transitionCornersWidth, height: layout.size.height)))
            
            if (cameraScreenUsesModalPresentation(mode: controller.mode.kind) || isTablet) && isFirstTime {
                self.animateIn()
            }
            
            if self.cameraState.flashMode == .on && (self.cameraState.recording != .none || self.cameraState.mode == .video) {
                controller.statusBarStyle = .Black
            } else {
                controller.statusBarStyle = .White
            }
        }
    }

    fileprivate var node: Node {
        return self.displayNode as! Node
    }

    private let context: AccountContext
    fileprivate let mode: Mode
    fileprivate let cameraMode: CameraMode
    fileprivate let customTarget: EnginePeer.Id?
    fileprivate let resumeLiveStream: Bool
    fileprivate let holder: CameraHolder?
    fileprivate let transitionIn: TransitionIn?
    fileprivate let transitionOut: (Bool) -> TransitionOut?
    public let chatBatch: CameraBatch?
    let chatOrientationSampler: ChatCameraOrientationSampler?
    public var openChatReview: ((CameraBatch, String?) -> Void)?

    public final class ResultTransition {
        public weak var sourceView: UIView?
        public let sourceRect: CGRect
        public let sourceImage: UIImage?
        public let transitionOut: (Bool?) -> (UIView, CGRect)?
    
        public init(
            sourceView: UIView,
            sourceRect: CGRect,
            sourceImage: UIImage?,
            transitionOut: @escaping (Bool?) -> (UIView, CGRect)?
        ) {
            self.sourceView = sourceView
            self.sourceRect = sourceRect
            self.sourceImage = sourceImage
            self.transitionOut = transitionOut
        }
    }
    fileprivate let completion: (Signal<CameraScreenImpl.Result, NoError>, ResultTransition?, Int32?, @escaping () -> Void) -> Void
    public var transitionedIn: () -> Void = {}
    public var transitionedOut: () -> Void = {}
    
    private var audioSessionDisposable: Disposable?
    
    private let postingAvailabilityPromise = Promise<StoriesUploadAvailability>()
    private var postingAvailabilityDisposable: Disposable?
    private var remainingStoryCount: Int32?
    
    private var codeDisposable: Disposable?
    private var resolveCodeDisposable: Disposable?
    private var focusedCodePromise = ValuePromise<CameraCode?>()
    var focusedCode: CameraCode? {
        didSet {
            self.focusedCodePromise.set(self.focusedCode)
        }
    }
    private var resolvePeerDisposable = MetaDisposable()
    private var resolvedCodePeer: EnginePeer?
    private var resolvedCodeNoPaidMessagesToken: String?
    
    private let hapticFeedback = HapticFeedback()
    
    private var validLayout: ContainerViewLayout?
    
    fileprivate var camera: CameraProtocol? {
        return self.node.camera
    }
    
    fileprivate var cameraState: CameraState {
        return self.node.cameraState
    }
    
    public var isEmbedded = false
    
    fileprivate func updateCameraState(_ f: (CameraState) -> CameraState, update: Bool = true, transition: ComponentTransition) {
        self.node.cameraState = f(self.node.cameraState)
        if update {
            self.node.requestUpdateLayout(transition: transition)
        }
    }
    
    public init(
        context: AccountContext,
        mode: Mode,
        cameraMode: CameraMode = .photo,
        customTarget: EnginePeer.Id? = nil,
        resumeLiveStream: Bool = false,
        holder: CameraHolder? = nil,
        transitionIn: TransitionIn?,
        transitionOut: @escaping (Bool) -> TransitionOut?,
        completion: @escaping (Signal<CameraScreenImpl.Result, NoError>, ResultTransition?, Int32?, @escaping () -> Void) -> Void
    ) {
        self.context = context
        self.mode = mode
        self.cameraMode = cameraMode
        self.customTarget = customTarget
        self.resumeLiveStream = resumeLiveStream
        self.holder = holder
        self.transitionIn = transitionIn
        self.transitionOut = transitionOut
        self.completion = completion
        self.chatBatch = mode.chatParams.flatMap { CameraBatch(maxCount: $0.maxCount, isSingleShot: $0.isSingleShot) }
        self.chatOrientationSampler = mode.chatParams != nil ? ChatCameraOrientationSampler() : nil
        self.chatOrientationSampler?.start()

        super.init(navigationBarPresentationData: nil)

        self.statusBar.statusBarStyle = .Ignore
        if mode.chatParams?.locksPortrait == true {
            self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .portrait, compactSize: .portrait)
        } else {
            self.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
        }
        self.automaticallyControlPresentationContextLayout = false
        
        self.navigationPresentation = .flatModal
        
        if mode != .story || holder != nil || resumeLiveStream || transitionIn != nil {
            self.activateCamera()
        }
    }

    fileprivate private(set) var isCameraActivated = false
    private var cameraActivationLink: SharedDisplayLinkDriver.Link?

    private var isStoryTransitionCommitted = false

    private func scheduleCameraActivation() {
        guard !self.isCameraActivated, !self.isDismissed, self.cameraActivationLink == nil else {
            return
        }
        if !self.isStoryTransitionCommitted, cameraScreenDefersActivationUntilTransitionCommits(mode: self.mode.kind, isTablet: self.validLayout?.metrics.isTablet == true) {
            return
        }
        var hasPresentedFrame = false
        self.cameraActivationLink = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max) { [weak self] _ in
            guard let self, self.isViewLoaded, self.view.window != nil else {
                return
            }
            guard hasPresentedFrame else {
                hasPresentedFrame = true
                return
            }
            self.cameraActivationLink?.invalidate()
            self.cameraActivationLink = nil
            guard !self.isDismissed else {
                return
            }
            self.activateCamera()
        }
    }

    private func activateCamera() {
        guard !self.isCameraActivated else {
            return
        }
        self.isCameraActivated = true
        if cameraScreenPushesAudioSessionOnActivation(mode: self.mode.kind) {
            self.requestAudioSession()
        } else {
            let captureKind: CameraScreenCaptureKind
            switch self.cameraMode {
            case .photo:
                captureKind = .photo
            case .video:
                captureKind = .video
            case .live:
                captureKind = .live
            }
            self.updateChatAudioSession(captureKind: captureKind, isRecording: false)
        }
        if case .story = self.mode {
            self.postingAvailabilityPromise.set(self.context.engine.messages.checkStoriesUploadAvailability(target: .myStories))
        }
        if self.isNodeLoaded {
            self.node.activateCamera()
        }
    }

    required public init(coder: NSCoder) {
        preconditionFailure()
    }
    
    deinit {
        self.cameraActivationLink?.invalidate()
        self.audioSessionDisposable?.dispose()
        self.postingAvailabilityDisposable?.dispose()
        self.codeDisposable?.dispose()
        self.resolveCodeDisposable?.dispose()
        self.resolvePeerDisposable.dispose()
        if #available(iOS 13.0, *), self.isCameraActivated {
            try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(false)
        }
    }

    override public func loadDisplayNode() {
        self.displayNode = Node(controller: self)

        super.displayNodeDidLoad()
        
        self.node.didAppear = { [weak self] in
            guard let self, !self.resumeLiveStream else {
                return
            }
            self.postingAvailabilityDisposable = (self.postingAvailabilityPromise.get()
            |> deliverOnMainQueue).start(next: { [weak self] availability in
                guard let self else {
                    return
                }
                if case let .available(remainingCount) = availability {
                    self.remainingStoryCount = remainingCount
                    return
                }
                self.node.postingAvailable = false
                
                let subject: PremiumLimitSubject
                switch availability {
                case .expiringLimit:
                    subject = .expiringStories
                case .weeklyLimit:
                    subject = .storiesWeekly
                case .monthlyLimit:
                    subject = .storiesMonthly
                default:
                    subject = .expiringStories
                }
                
                let context = self.context
                var replaceImpl: ((ViewController) -> Void)?
                let controller = self.context.sharedContext.makePremiumLimitController(context: self.context, subject: subject, count: 10, forceDark: true, cancel: { [weak self] in
                    self?.requestDismiss(animated: true)
                }, action: { [weak self] in
                    let controller = context.sharedContext.makePremiumIntroController(context: context, source: .stories, forceDark: true, dismissed: { [weak self] in
                        guard let self else {
                            return
                        }
                        let _ = (self.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: self.context.account.peerId))
                        |> deliverOnMainQueue).start(next: { [weak self] peer in
                            guard let self else {
                                return
                            }
                            let isPremium = peer?.isPremium ?? false
                            if isPremium {
                                self.node.postingAvailable = true
                            } else {
                                self.requestDismiss(animated: true)
                            }
                        })
                    })
                    replaceImpl?(controller)
                    return true
                })
                replaceImpl = { [weak controller] c in
                    controller?.replace(with: c)
                }
                if let navigationController = self.context.sharedContext.mainWindow?.viewController as? NavigationController {
                    navigationController.pushViewController(controller)
                }
            })
        }
        
        self.resolveCodeDisposable = (self.focusedCodePromise.get()
        |> map { code in
            return code?.message
        }
        |> distinctUntilChanged
        |> mapToSignal { code -> Signal<String?, NoError> in
            if let _ = code {
                return .single(code)
            } else {
                return .single(code)
                |> delay(1.0, queue: Queue.mainQueue())
            }
        }).start(next: { [weak self] code in
            guard let self else {
                return
            }
            if let code {
                self.resolvePeerDisposable.set(
                    (self.context.sharedContext.resolveUrl(context: self.context, peerId: nil, url: code, skipUrlAuth: false)
                     |> deliverOnMainQueue).start(next: { [weak self] resolvedUrl in
                         guard let self else {
                             return
                         }
                         if case let .peer(peer, _) = resolvedUrl, let peer {
                             self.resolvedCodePeer = EnginePeer(peer)
                             self.resolvedCodeNoPaidMessagesToken = nil
                             self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
                         } else if case let .noPaidMessagesToken(peer, token) = resolvedUrl {
                             self.resolvedCodePeer = EnginePeer(peer)
                             self.resolvedCodeNoPaidMessagesToken = token
                             self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
                         }
                     })
                )
            } else {
                self.resolvedCodePeer = nil
                self.resolvedCodeNoPaidMessagesToken = nil
                self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
            }
        })
    }
    
    private func updateFocusedCode(_ code: CameraCode?) {
        if self.focusedCode != code {
            self.focusedCode = code
            if code == nil {
                Queue.mainQueue().after(1.0, {
                    self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
                })
            } else {
                self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
            }
        }
    }
    
    fileprivate func updateChatAudioSession(captureKind: CameraScreenCaptureKind, isRecording: Bool) {
        guard let chatParams = self.mode.chatParams, self.isCameraActivated else {
            return
        }
        if chatCameraNeedsAudioSession(captureKind: captureKind, isRecording: isRecording, allowVideo: chatParams.allowVideo, hasAudio: chatParams.hasAudio) {
            if self.audioSessionDisposable == nil {
                self.requestAudioSession()
            }
        } else if let audioSessionDisposable = self.audioSessionDisposable {
            self.audioSessionDisposable = nil
            audioSessionDisposable.dispose()
        }
    }
    
    private func requestAudioSession() {
        let withOthers = cameraScreenAudioSessionMixesWithOthers(mode: self.mode.kind)
        self.audioSessionDisposable = self.context.sharedContext.mediaManager.audioSession.push(audioSessionType: .record(speaker: false, video: true, withOthers: withOthers), activate: { _ in
            if #available(iOS 13.0, *) {
                try? AVAudioSession.sharedInstance().setAllowHapticsAndSystemSoundsDuringRecording(true)
            }
        }, deactivate: { _ in
            return .single(Void())
        })
    }
    
    private var galleryController: ViewController?
    public func makeEditorBottomHandoff() -> CameraScreenEditorBottomHandoff? {
        return self.node.makeEditorBottomHandoff()
    }

    public func moveViewfinder(editorFrame: CGRect, toEditor: Bool) {
        self.node.moveViewfinder(editorFrame: editorFrame, toEditor: toEditor)
    }

    public func makeChatReviewBottomHandoff() -> CameraScreenEditorBottomHandoff? {
        return self.node.makeChatReviewBottomHandoff()
    }

    public func editorReturnTargets() -> CameraScreenEditorReturnTargets? {
        return self.node.editorReturnTargets()
    }

    public func returnFromEditor() {
        self.node.animateInFromEditor(toGallery: self.galleryController?.displayNode.supernode != nil)
    }

    public func resetCollage() {
        guard self.cameraState.isCollageEnabled else {
            return
        }
        self.node.dismissAllTooltips()
        self.updateCameraState({ $0.updatedIsCollageEnabled(false).updatedCollageProgress(0.0) }, transition: .immediate)
        self.node.dismissCollageSelection.invoke(Void())
    }
    
    private var didStopCameraCapture = false
    func presentGallery(fromGesture: Bool = false) {
        if !fromGesture {
            self.hapticFeedback.impact(.light)
        }
        
        self.node.dismissAllTooltips()
        self.node.dismissCollageSelection.invoke(Void())
        
        self.node.hasGallery = true
        
        self.didStopCameraCapture = false
        let stopCameraCapture = { [weak self] in
            guard let self, !self.didStopCameraCapture, !self.cameraState.isCollageEnabled else {
                return
            }
            let currentTimestamp = CACurrentMediaTime()
            if let startTimestamp = self.node.captureStartTimestamp {
                let difference = currentTimestamp - startTimestamp
                if difference < 2.0 {
                    Queue.mainQueue().after(2.0 - difference) {
                        self.didStopCameraCapture = true
                        self.node.pauseCameraCapture()
                    }
                } else {
                    self.didStopCameraCapture = true
                    self.node.pauseCameraCapture()
                }
            }
        }
        
        let resumeCameraCapture = { [weak self] in
            guard let self, self.didStopCameraCapture else {
                return
            }
            self.didStopCameraCapture = false
            self.node.resumeCameraCapture(fromGallery: true)
        }
        
        class DismissArgs {
            var resumeOnDismiss = true
        }
        
        var dismissControllerImpl: ((Bool) -> Void)?
        let dismissArgs = DismissArgs()
        let forCollage = self.cameraState.isCollageEnabled
        
        let controller: ViewController
        if let current = self.galleryController, !forCollage {
            controller = current
        } else {
            var selectionLimit: Int?
            if forCollage, let collage = self.node.collage {
                selectionLimit = collage.grid.count - collage.results.count
            } else {
                if forCollage {
                    selectionLimit = self.cameraState.collageGrid.count
                } else {
                    if let remainingStoryCount = self.remainingStoryCount {
                        selectionLimit = min(Int(remainingStoryCount), 10)
                    } else {
                        selectionLimit = 10
                    }
                }
            }
            controller = self.context.sharedContext.makeStoryMediaPickerScreen(
                context: self.context,
                isDark: true,
                forCollage: forCollage,
                selectionLimit: selectionLimit,
                getSourceRect: { [weak self] in
                    if let self {
                        if let galleryButton = self.node.componentHost.findTaggedView(tag: galleryButtonTag) {
                            return galleryButton.convert(galleryButton.bounds, to: self.view).offsetBy(dx: 0.0, dy: -15.0)
                        } else {
                            return .zero
                        }
                    } else {
                        return .zero
                    }
                }, completion: { [weak self] result, transitionView, transitionRect, transitionImage, transitionOut, dismissed in
                    if let self {
                        if self.cameraState.isCollageEnabled {
                            self.node.presentCollageManagementTooltipIfNeeded()

                            if let asset = result as? PHAsset {
                                if asset.mediaType == .video && asset.duration > 1.0 {
                                    self.node.collage?.addResult(.single(.asset(asset)), snapshotView: nil)
                                } else {
                                    self.node.collage?.addResult(
                                        assetImage(asset: asset, targetSize: CGSize(width: 1080, height: 1080), exact: false, deliveryMode: .highQualityFormat)
                                        |> runOn(Queue.concurrentDefaultQueue())
                                        |> mapToSignal { image -> Signal<CameraScreenImpl.Result, NoError> in
                                            if let image {
                                                return .single(.image(Result.Image(image: image, additionalImage: nil, additionalImagePosition: .topLeft, originalAssetIdentifier: asset.mediaType == .image ? asset.localIdentifier : nil)))
                                            } else {
                                                return .complete()
                                            }
                                        },
                                        snapshotView: nil
                                    )
                                }
                            }

                            dismissControllerImpl?(true)
                        } else {
                            stopCameraCapture()
                            
                            let resultTransition = ResultTransition(
                                sourceView: transitionView,
                                sourceRect: transitionRect,
                                sourceImage: transitionImage,
                                transitionOut: transitionOut
                            )
                            if let asset = result as? PHAsset {
                                if asset.mediaType == .video && asset.duration < 1.0 {
                                    let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
                                    let alertController = textAlertController(
                                        context: self.context,
                                        forceTheme: defaultDarkColorPresentationTheme,
                                        title: nil,
                                        text: presentationData.strings.Story_Editor_VideoTooShort,
                                        actions: [
                                            TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                                        ],
                                        actionLayout: .vertical
                                    )
                                    self.present(alertController, in: .window(.root))
                                } else {
                                    self.completion(.single(.asset(asset)), resultTransition, self.remainingStoryCount, dismissed)
                                }
                            } else if let draft = result as? MediaEditorDraft {
                                self.completion(.single(.draft(draft)), resultTransition, self.remainingStoryCount, dismissed)
                            }
                        }
                    }
                }, multipleCompletion: { [weak self] results, collage in
                    guard let self else {
                        return
                    }
                            
                    if collage {
                        if self.cameraState.isCollageEnabled {
                            self.node.presentCollageManagementTooltipIfNeeded()
                        }

                        if !self.cameraState.isCollageEnabled {
                            var selectedGrid: Camera.CollageGrid = collageGrids.first!
                            for grid in collageGrids {
                                if grid.count == results.count {
                                    selectedGrid = grid
                                    break
                                }
                            }
                            self.updateCameraState({
                                $0.updatedIsCollageEnabled(true).updatedCollageProgress(0.0).updatedIsDualCameraEnabled(false).updatedCollageGrid(selectedGrid)
                            }, transition: .spring(duration: 0.3))
                        }
                        
                        if let assets = results as? [PHAsset] {
                            var results: [Signal<CameraScreenImpl.Result, NoError>] = []
                            for asset in assets {
                                if asset.mediaType == .video && asset.duration > 1.0 {
                                    results.append(.single(.asset(asset)))
                                } else {
                                    results.append(
                                        assetImage(asset: asset, targetSize: CGSize(width: 1080, height: 1080), exact: false, deliveryMode: .highQualityFormat)
                                        |> runOn(Queue.concurrentDefaultQueue())
                                        |> mapToSignal { image -> Signal<CameraScreenImpl.Result, NoError> in
                                            if let image {
                                                return .single(.image(Result.Image(image: image, additionalImage: nil, additionalImagePosition: .topLeft, originalAssetIdentifier: asset.mediaType == .image ? asset.localIdentifier : nil)))
                                            } else {
                                                return .complete()
                                            }
                                        }
                                    )
                                }
                            }
                            self.node.collage?.addResults(signals: results)
                        }
                    } else {
                        self.node.animateOutToEditor(allowsBottomHandoff: false)
                        if let assets = results as? [PHAsset] {
                            self.completion(.single(.assets(assets)), nil, self.remainingStoryCount, {
                            })
                        }
                    }
                    self.galleryController = nil
                    
                    dismissControllerImpl?(false)
                }, dismissed: { [weak self] in
                    if dismissArgs.resumeOnDismiss {
                        resumeCameraCapture()
                    }
                    if let self {
                        if forCollage {
                            self.galleryController = nil
                        }
                        self.node.hasGallery = false
                        self.node.requestUpdateLayout(transition: .immediate)
                    }
                }, groupsPresented: {
                    stopCameraCapture()
                }
            )
            self.galleryController = controller
            
            dismissControllerImpl = { [weak controller] resume in
                dismissArgs.resumeOnDismiss = resume
                controller?.dismiss(animated: true)
            }
        }
        if let attachmentController = controller as? AttachmentController, let galleryButtonView = self.node.componentHost.findTaggedView(tag: galleryButtonTag) {
            attachmentController.attachmentButton = galleryButtonView
            attachmentController.attachmentButtonContentSnapshot = { [weak galleryButtonView] in
                return galleryButtonView?.snapshotView(afterScreenUpdates: false)
            }
        }
        controller.customModalStyleOverlayTransitionFactorUpdated = { [weak self, weak controller] transition in
            if let self, let controller {
                let transitionFactor = controller.modalStyleOverlayTransitionFactor
                if transitionFactor > 0.1 {
                    stopCameraCapture()
                }
                self.node.updateModalTransitionFactor(transitionFactor, transition: transition)
            }
        }
        self.push(controller)
        
        self.requestLayout(transition: .immediate)
    }
    
    public func presentDraftTooltip() {
        self.node.presentDraftTooltip()
    }

    public func returnFromChatReview() {
        self.node.resumeAfterChatReview()
    }

    fileprivate weak var chatDiscardSheet: ViewController?

    public var isPresentingChatDiscardSheet: Bool {
        return self.chatDiscardSheet != nil
    }

    public func requestChatDismiss(animated: Bool) {
        self.requestDismiss(animated: animated)
    }

    fileprivate func requestCancel() {
        guard let chatBatch = self.chatBatch, case .confirmDiscard = cameraBatchCancelAction(count: chatBatch.count, pendingCount: chatBatch.pendingCount) else {
            self.requestDismiss(animated: true)
            return
        }
        guard self.chatDiscardSheet == nil, let sourceView = self.node.chatDiscardSourceView() else {
            return
        }
        self.node.dismissAllTooltips()
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkColorPresentationTheme)
        let items: [ContextMenuItem] = [
            .action(ContextMenuActionItem(text: presentationData.strings.Camera_Discard, textColor: .destructive, icon: { _ in
                return nil
            }, action: { [weak self] _, f in
                f(.default)
                self?.requestDismiss(animated: true)
            }))
        ]
        let contextController = makeContextController(
            presentationData: presentationData,
            source: .reference(CameraChatDiscardReferenceContentSource(sourceView: sourceView)),
            items: .single(ContextController.Items(content: .list(items)))
        )
        self.chatDiscardSheet = contextController
        self.presentInGlobalOverlay(contextController)
    }

    private var isDismissed = false
    fileprivate func requestDismiss(animated: Bool, interactive: Bool = false) {
        guard !self.isDismissed else {
            return
        }
        self.cameraActivationLink?.invalidate()
        self.cameraActivationLink = nil
        
        self.chatBatch?.close()
        
        self.node.dismissAllTooltips()
        
        if !interactive {
            self.hapticFeedback.impact(.light)
        }
        
        if cameraScreenInvalidatesCameraOnDismiss(mode: self.mode.kind, hasHolder: self.holder != nil) {
            self.node.camera?.stopCapture(invalidate: true)
        }
        
        self.isDismissed = true
        if animated {
            self.ignoreStatusBar = true
            if let layout = self.validLayout, layout.metrics.isTablet || cameraScreenUsesModalPresentation(mode: self.mode.kind) {
                self.node.animateOut(completion: {
                    self.dismiss(animated: false)
                    self.transitionedOut()
                })
            } else {
                if !interactive {
                    if case .story = self.mode {
                        if let navigationController = self.navigationController as? NavigationController {
                            navigationController.updateRootContainerTransitionOffset(self.node.frame.width, transition: .immediate)
                        }
                    }
                }
                self.updateTransitionProgress(0.0, transition: .animated(duration: 0.4, curve: .spring), completion: { [weak self] in
                    self?.dismiss(animated: false)
                    self?.transitionedOut()
                })
            }
        } else {
            self.dismiss(animated: false)
        }
    }
    
    public func animateIn() {
        self.node.animateIn()
    }
        
    public func updateTransitionProgress(_ transitionFraction: CGFloat, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void = {}) {
        if let layout = self.validLayout, layout.metrics.isTablet {
            return
        }
        
        if self.node.hasAppeared {
            self.node.dismissAllTooltips()
        }
        
        let transitionFraction = max(0.0, min(1.0, transitionFraction))
        let offsetX = floorToScreenPixels((1.0 - transitionFraction) * self.node.frame.width * -1.0)
        transition.updateTransform(layer: self.node.backgroundView.layer, transform: CGAffineTransform(translationX: offsetX, y: 0.0))
        
        let scale: CGFloat = max(0.8, min(1.0, 0.8 + 0.2 * transitionFraction))
        if !self.node.hasGallery {
            transition.updateTransform(layer: self.node.containerView.layer, transform: CGAffineTransform(translationX: offsetX, y: 0.0))
            transition.updateSublayerTransformScaleAndOffset(layer: self.node.containerView.layer, scale: scale, offset: CGPoint(x: -offsetX * 1.0 / scale * 0.5, y: 0.0), completion: { _ in
                completion()
            })
        } else {
            completion()
        }
        
        let dimAlpha = 0.6 * (1.0 - transitionFraction)
        transition.updateAlpha(layer: self.node.transitionDimView.layer, alpha: dimAlpha)
        transition.updateTransform(layer: self.node.transitionCornersView.layer, transform: CGAffineTransform(translationX: offsetX, y: 0.0))
        
        let sublayerOffsetX = offsetX * 1.0 / scale * 0.5
        self.window?.forEachController({ controller in
            if let controller = controller as? TooltipScreen {
                controller.view.layer.sublayerTransform = CATransform3DMakeTranslation(sublayerOffsetX, 0.0, 0.0)
            }
        })
        self.forEachController({ controller in
            if let controller = controller as? TooltipScreen {
                controller.view.layer.sublayerTransform = CATransform3DMakeTranslation(sublayerOffsetX, 0.0, 0.0)
            }
            return true
        })
                
        if case .story = self.mode {
            if let navigationController = self.navigationController as? NavigationController {
                let offsetX = floorToScreenPixels(transitionFraction * self.node.frame.width)
                navigationController.updateRootContainerTransitionOffset(offsetX, transition: transition)
            }
        }
    }
    
    private var statusBarStyle: StatusBarStyle = .White {
        didSet {
            if self.statusBarStyle != oldValue {
                self.updateStatusBarAppearance()
            }
        }
    }
    private var ignoreStatusBar = false {
        didSet {
            if self.ignoreStatusBar != oldValue {
                self.updateStatusBarAppearance()
            }
        }
    }
    
    private func updateStatusBarAppearance() {
        let effectiveStatusBarStyle: StatusBarStyle
        if !self.ignoreStatusBar {
            effectiveStatusBarStyle = self.statusBarStyle
        } else {
            effectiveStatusBarStyle = .Ignore
        }
        self.statusBar.updateStatusBarStyle(effectiveStatusBarStyle, animated: true)
    }
    
    public func completeWithTransitionProgress(_ transitionFraction: CGFloat, velocity: CGFloat, dismissing: Bool) {
        if let layout = self.validLayout, layout.metrics.isTablet {
            return
        }
        if dismissing {
            if transitionFraction < 0.7 || velocity < -1000.0 {
                self.ignoreStatusBar = true
                self.requestDismiss(animated: true, interactive: true)
            } else {
                self.ignoreStatusBar = false
                self.updateTransitionProgress(1.0, transition: .animated(duration: 0.4, curve: .spring), completion: { [weak self] in
                    if let self, let navigationController = self.navigationController as? NavigationController {
                        if case .story = self.mode {
                            navigationController.updateRootContainerTransitionOffset(0.0, transition: .immediate)
                        }
                    }
                })
            }
        } else {
            if transitionFraction > 0.33 || velocity > 1000.0 {
                if !self.isStoryTransitionCommitted {
                    self.isStoryTransitionCommitted = true
                    if !self.isDismissed {
                        self.activateCamera()
                    }
                }
                self.ignoreStatusBar = false
                self.updateStatusBarAppearance()
                self.updateTransitionProgress(1.0, transition: .animated(duration: 0.4, curve: .spring), completion: { [weak self] in
                    if let self, let navigationController = self.navigationController as? NavigationController {
                        if case .story = self.mode {
                            navigationController.updateRootContainerTransitionOffset(0.0, transition: .immediate)
                        }
                        self.node.requestUpdateLayout(hasAppeared: true, transition: .immediate)
                        self.transitionedIn()
                    }
                })
            } else {
                self.ignoreStatusBar = true
                self.updateStatusBarAppearance()
                self.requestDismiss(animated: true, interactive: true)
            }
        }
    }
    
    public override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        self.cameraActivationLink?.invalidate()
        self.cameraActivationLink = nil
        if !flag {
            self.galleryController?.dismiss(animated: false)
        }
        super.dismiss(animated: flag, completion: completion)
    }
    
    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.validLayout = layout
        
        super.containerLayoutUpdated(layout, transition: transition)
        
        var presentationLayout = layout
        presentationLayout.intrinsicInsets.bottom = 210.0
        
        self.presentationContext.containerLayoutUpdated(presentationLayout, transition: transition)

        if !self.isDismissed {
            (self.displayNode as! Node).containerLayoutUpdated(layout: layout, transition: ComponentTransition(transition))
            self.scheduleCameraActivation()
        }
    }
}

// A 9:16 viewfinder that leaves no room below it for the controls (home-button phones, iPhone Duo) lifts them.
private func storyCameraControlsBottomInset(containerHeight: CGFloat, viewfinderHeight: CGFloat) -> CGFloat {
    return containerHeight < viewfinderHeight + 30.0 ? -70.0 : 0.0
}

// Where the viewfinder fits above the controls, the shutter's centre is this far above its bottom edge.
private let storyCameraShutterCenterAboveViewfinderBottom: CGFloat = maximumShutterSize.height / 2.0 + 5.0

// The shutter's centre on a phone, outside the chat camera's own layout (`CameraScreenChatScreenLayout`).
private func storyCameraShutterCenterY(containerHeight: CGFloat, bottomInset: CGFloat, controlsBottomInset: CGFloat) -> CGFloat {
    return containerHeight - bottomInset - storyCameraShutterCenterAboveViewfinderBottom + floorToScreenPixels(controlsBottomInset * 0.66)
}

private func pipPositionForLocation(layout: ContainerViewLayout, centerX: CGFloat, position: CGPoint, velocity: CGPoint) -> CameraScreenImpl.PIPPosition {
    var layoutInsets = layout.insets(options: [.input])
    layoutInsets.bottom += 48.0
    var result = CGPoint()
    if position.x < centerX {
        result.x = 0.0
    } else {
        result.x = 1.0
    }
    if position.y < layoutInsets.top + (layout.size.height - layoutInsets.bottom - layoutInsets.top) / 2.0 {
        result.y = 0.0
    } else {
        result.y = 1.0
    }
    
    let currentPosition = result
    
    let angleEpsilon: CGFloat = 30.0
    var shouldHide = false
    
    if (velocity.x * velocity.x + velocity.y * velocity.y) >= 500.0 * 500.0 {
        let x = velocity.x
        let y = velocity.y
        
        var angle = atan2(y, x) * 180.0 / CGFloat.pi * -1.0
        if angle < 0.0 {
            angle += 360.0
        }
        
        if currentPosition.x.isZero && currentPosition.y.isZero {
            if ((angle > 0 && angle < 90 - angleEpsilon) || angle > 360 - angleEpsilon) {
                result.x = 1.0
                result.y = 0.0
            } else if (angle > 180 + angleEpsilon && angle < 270 + angleEpsilon) {
                result.x = 0.0
                result.y = 1.0
            } else if (angle > 270 + angleEpsilon && angle < 360 - angleEpsilon) {
                result.x = 1.0
                result.y = 1.0
            } else {
                shouldHide = true
            }
        } else if !currentPosition.x.isZero && currentPosition.y.isZero {
            if (angle > 90 + angleEpsilon && angle < 180 + angleEpsilon) {
                result.x = 0.0
                result.y = 0.0
            }
            else if (angle > 270 - angleEpsilon && angle < 360 - angleEpsilon) {
                result.x = 1.0
                result.y = 1.0
            }
            else if (angle > 180 + angleEpsilon && angle < 270 - angleEpsilon) {
                result.x = 0.0
                result.y = 1.0
            }
            else {
                shouldHide = true
            }
        } else if currentPosition.x.isZero && !currentPosition.y.isZero {
            if (angle > 90 - angleEpsilon && angle < 180 - angleEpsilon) {
                result.x = 0.0
                result.y = 0.0
            }
            else if (angle < angleEpsilon || angle > 270 + angleEpsilon) {
                result.x = 1.0
                result.y = 1.0
            }
            else if (angle > angleEpsilon && angle < 90 - angleEpsilon) {
                result.x = 1.0
                result.y = 0.0
            }
            else if (!shouldHide) {
                shouldHide = true
            }
        } else if !currentPosition.x.isZero && !currentPosition.y.isZero {
            if (angle > angleEpsilon && angle < 90 + angleEpsilon) {
                result.x = 1.0
                result.y = 0.0
            }
            else if (angle > 180 - angleEpsilon && angle < 270 - angleEpsilon) {
                result.x = 0.0
                result.y = 1.0
            }
            else if (angle > 90 + angleEpsilon && angle < 180 - angleEpsilon) {
                result.x = 0.0
                result.y = 0.0
            }
            else if (!shouldHide) {
                shouldHide = true
            }
        }
    }
    
    var position: CameraScreenImpl.PIPPosition = .topRight
    if result.x == 0.0 && result.y == 0.0 {
        position = .topLeft
    } else if result.x == 1.0 && result.y == 0.0 {
        position = .topRight
    } else if result.x == 0.0 && result.y == 1.0 {
        position = .bottomLeft
    } else if result.x == 1.0 && result.y == 1.0 {
        position = .bottomRight
    }
    return position
}


private func generateAddIcon(color: UIColor) -> UIImage? {
    return generateImage(CGSize(width: 30.0, height: 30.0), contextGenerator: { size, context in
        context.clear(CGRect(origin: .zero, size: size))
        context.setStrokeColor(color.cgColor)
        context.setLineWidth(3.0)
        context.setLineCap(.round)
        
        context.move(to: CGPoint(x: 15.0, y: 5.5))
        context.addLine(to: CGPoint(x: 15.0, y: 24.5))
        context.strokePath()
        
        context.move(to: CGPoint(x: 5.5, y: 15.0))
        context.addLine(to: CGPoint(x: 24.5, y: 15.0))
        context.strokePath()
    })
}


private func generateAddLabel(strings: PresentationStrings, color: UIColor) -> UIImage? {
    let titleString = NSAttributedString(string: strings.StoryFeed_AddStory, font: Font.regular(11.0), textColor: color, paragraphAlignment: .center)
    var textRect = titleString.boundingRect(with: CGSize(width: 200.0, height: 20.0), options: .usesLineFragmentOrigin, context: nil)
    textRect.size.width = ceil(textRect.size.width)
    textRect.size.height = ceil(textRect.size.height)
    
    return generateImage(textRect.size, rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
    
        UIGraphicsPushContext(context)
        titleString.draw(in: textRect)
        UIGraphicsPopContext()
    })
}

private func sampleBufferFromPixelBuffer(pixelBuffer: CVPixelBuffer) -> CMSampleBuffer? {
    var maybeFormat: CMVideoFormatDescription?
    let status = CMVideoFormatDescriptionCreateForImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &maybeFormat)
    if status != noErr {
        return nil
    }
    guard let format = maybeFormat else {
        return nil
    }

    var timingInfo = CMSampleTimingInfo(
        duration: CMTimeMake(value: 1, timescale: 30),
        presentationTimeStamp: CMTimeMake(value: 0, timescale: 30),
        decodeTimeStamp: CMTimeMake(value: 0, timescale: 30)
    )

    var maybeSampleBuffer: CMSampleBuffer?
    let bufferStatus = CMSampleBufferCreateReadyWithImageBuffer(allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescription: format, sampleTiming: &timingInfo, sampleBufferOut: &maybeSampleBuffer)

    if (bufferStatus != noErr) {
        return nil
    }
    guard let sampleBuffer = maybeSampleBuffer else {
        return nil
    }

    let attachments: NSArray = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: true)! as NSArray
    let dict: NSMutableDictionary = attachments[0] as! NSMutableDictionary
    dict[kCMSampleAttachmentKey_DisplayImmediately as NSString] = true as NSNumber

    return sampleBuffer
}

private func chatCameraHorizontallyFlippedImage(_ image: UIImage) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    format.opaque = true
    return UIGraphicsImageRenderer(size: image.size, format: format).image { rendererContext in
        rendererContext.cgContext.translateBy(x: image.size.width, y: 0.0)
        rendererContext.cgContext.scaleBy(x: -1.0, y: 1.0)
        image.draw(in: CGRect(origin: .zero, size: image.size))
    }
}

struct CameraScreenChatScreenLayout: Equatable {
    var previewFrame: CGRect
    var topRowCenterY: CGFloat
    var shutterCenterY: CGFloat
    var zoomCenterY: CGFloat
    var modeRowCenterY: CGFloat
    var bottomRowPlacement: CaptureControlsBottomRowPlacement

    init(screenSize: CGSize, captureKind: CameraScreenCaptureKind) {
        let modeRowBottomInset: CGFloat = 58.0
        self.topRowCenterY = 50.0
        let shutterToModeRowSpacing: CGFloat = 96.0
        let zoomToShutterSpacing: CGFloat = 92.0
        let photoSideButtonCenterInset: CGFloat = 58.0
        let videoSideButtonCenterInset: CGFloat = 40.0

        self.modeRowCenterY = screenSize.height - modeRowBottomInset
        self.shutterCenterY = self.modeRowCenterY - shutterToModeRowSpacing
        self.zoomCenterY = self.shutterCenterY - zoomToShutterSpacing

        let sideButtonCenterInset: CGFloat
        switch captureKind {
        case .photo:
            self.previewFrame = CGRect(origin: .zero, size: screenSize)
            sideButtonCenterInset = photoSideButtonCenterInset
        default:
            let width = floorToScreenPixels(screenSize.height / 1.77778)
            self.previewFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((screenSize.width - width) / 2.0), y: 0.0), size: CGSize(width: width, height: screenSize.height))
            sideButtonCenterInset = self.previewFrame.minX + videoSideButtonCenterInset
        }
        self.bottomRowPlacement = CaptureControlsBottomRowPlacement(rowCenterOffsetFromShutter: self.modeRowCenterY - self.shutterCenterY, buttonSideCenterInset: sideButtonCenterInset)
    }
}
