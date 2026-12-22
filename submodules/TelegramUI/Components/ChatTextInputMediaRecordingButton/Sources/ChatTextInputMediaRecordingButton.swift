import Foundation
import UIKit
import Display
import AsyncDisplayKit
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import LegacyComponents
import AccountContext
import ChatInterfaceState
import AudioBlob
import ChatPresentationInterfaceState
import ComponentFlow
import LottieAnimationComponent
import LottieComponent
import LegacyInstantVideoController
import GlassBackgroundComponent
import ComponentDisplayAdapters
import LiquidGlassShapes

private let offsetThreshold: CGFloat = 10.0

/// The recording decoration's size; the Objective-C button centres it on itself.
private let micDecorationSize = CGSize(width: 220.0, height: 220.0)
private let dismissOffsetThreshold: CGFloat = 70.0

private func findTargetView(_ view: UIView, point: CGPoint) -> UIView? {
    if view.bounds.contains(point) && view.tag == 0x01f2bca {
        return view
    }
    for subview in view.subviews {
        let frame = subview.frame
        if let result = findTargetView(subview, point: point.offsetBy(dx: -frame.minX, dy: -frame.minY)) {
            return result
        }
    }
    return nil
}

private final class ChatTextInputMediaRecordingButtonPresenterContainer: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let result = findTargetView(self, point: point) {
            return result
        }
        for subview in self.subviews {
            if let result = subview.hitTest(point.offsetBy(dx: -subview.frame.minX, dy: -subview.frame.minY), with: event) {
                return result
            }
        }
        
        return super.hitTest(point, with: event)
    }
}

private final class ChatTextInputMediaRecordingButtonPresenterController: ViewController {
    private var controllerNode: ChatTextInputMediaRecordingButtonPresenterControllerNode {
        return self.displayNode as! ChatTextInputMediaRecordingButtonPresenterControllerNode
    }
    
    var containerView: UIView? {
        didSet {
            if self.isNodeLoaded {
                self.controllerNode.containerView = self.containerView
            }
        }
    }
    
    override func loadDisplayNode() {
        self.displayNode = ChatTextInputMediaRecordingButtonPresenterControllerNode()
        if let containerView = self.containerView {
            self.controllerNode.containerView = containerView
        }
    }
}

private final class ChatTextInputMediaRecordingButtonPresenterControllerNode: ViewControllerTracingNode {
    var containerView: UIView? {
        didSet {
            if self.containerView !== oldValue {
                if self.isNodeLoaded, let containerView = oldValue, containerView.superview === self.view {
                    containerView.removeFromSuperview()
                }
                if self.isNodeLoaded, let containerView = self.containerView {
                    self.view.addSubview(containerView)
                }
            }
        }
    }
    
    override func didLoad() {
        super.didLoad()
        if let containerView = self.containerView {
            self.view.addSubview(containerView)
        }
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let containerView = self.containerView {
            if let result = containerView.hitTest(point, with: event), result !== containerView {
                return result
            }
        }
        return nil
    }
}

private final class ChatTextInputMediaRecordingButtonPresenter : NSObject, TGModernConversationInputMicButtonPresentation {
    private let statusBarHost: StatusBarHost?
    private let presentController: (ViewController) -> Void
    let container: ChatTextInputMediaRecordingButtonPresenterContainer
    private var presentationController: ChatTextInputMediaRecordingButtonPresenterController?
    private var timer: SwiftSignalKit.Timer?
    fileprivate weak var button: ChatTextInputMediaRecordingButton?
    
    init(statusBarHost: StatusBarHost?, presentController: @escaping (ViewController) -> Void) {
        self.statusBarHost = statusBarHost
        self.presentController = presentController
        self.container = ChatTextInputMediaRecordingButtonPresenterContainer()
    }
    
    deinit {
        self.container.removeFromSuperview()
        if let presentationController = self.presentationController {
            presentationController.presentingViewController?.dismiss(animated: false, completion: {})
            self.presentationController = nil
        }
        self.timer?.invalidate()
    }
    
    func view() -> UIView! {
        return self.container
    }
    
    func setUserInteractionEnabled(_ enabled: Bool) {
        self.container.isUserInteractionEnabled = enabled
    }
    
    func present() {
        let windowIsVisible: (UIWindow) -> Bool = { window in
            return !window.frame.height.isZero
        }
        
        if let statusBarHost = self.statusBarHost, let keyboardWindow = statusBarHost.keyboardWindow, let keyboardView = statusBarHost.keyboardView, !keyboardView.frame.height.isZero, isViewVisibleInHierarchy(keyboardView) {
            keyboardWindow.addSubview(self.container)
            
            self.timer = SwiftSignalKit.Timer(timeout: 0.05, repeat: true, completion: { [weak self] in
                if let keyboardWindow = LegacyComponentsGlobals.provider().applicationKeyboardWindow(), windowIsVisible(keyboardWindow) {
                } else {
                    self?.present()
                }
            }, queue: Queue.mainQueue())
            self.timer?.start()
        } else {
            var presentNow = false
            if self.presentationController == nil {
                let presentationController = ChatTextInputMediaRecordingButtonPresenterController(navigationBarPresentationData: nil)
                presentationController.statusBar.statusBarStyle = .Ignore
                self.presentationController = presentationController
                presentNow = true
            }
            
            self.presentationController?.containerView = self.container
            if let presentationController = self.presentationController, presentNow {
                self.presentController(presentationController)
            }
            
            if let timer = self.timer {
                self.button?.reset()
                timer.invalidate()
            }
        }
    }
    
    func dismiss() {
        self.timer?.invalidate()
        self.container.removeFromSuperview()
        if let presentationController = self.presentationController {
            presentationController.presentingViewController?.dismiss(animated: false, completion: {})
            self.presentationController = nil
        }
    }
}

public final class ChatTextInputMediaRecordingButton: TGModernConversationInputMicButton, TGModernConversationInputMicButtonDelegate {
    private let context: AccountContext
    private var theme: PresentationTheme
    private let useDarkTheme: Bool
    private let pause: Bool
    private let strings: PresentationStrings
    
    public var mode: ChatTextInputMediaRecordingButtonMode = .audio
    public var statusBarHost: StatusBarHost?
    public let presentController: (ViewController) -> Void
    public var recordingDisabled: () -> Void = { }
    /// Only dictation is recorded here: a chat whose user doesn't accept voice (or video) messages, where the composer
    /// can dictate. The button looks enabled (the user, 2026-11-26: "keep the mic button in the 'enabled' state"); a press
    /// held past the mode timeout records (pinned at once, its words written out for a text), and a tap calls
    /// `recordingDisabled` (why no voice) instead of switching to video messages.
    public var restrictsToDictation = false
    public var beginRecording: () -> Void = { }
    public var endRecording: (Bool) -> Void = { _ in }
    public var stopRecording: () -> Void = { }
    public var offsetRecordingControls: () -> Void = { }
    public var switchMode: () -> Void = { }
    /// Set to offer turning a voice recording into dictation: a drag up and to the left, towards the target that
    /// appears there, calls it. The recording goes on; the caller takes it over.
    /// Turns the recording into dictation; returns whether it was taken over.
    public var dictate: (() -> Bool)?
    public var updateLocked: (Bool) -> Void = { _ in }
    public var updateCancelTranslation: () -> Void = { }
    public var doneAction: (() -> Void)? {
        didSet {
            if (oldValue == nil) != (self.doneAction == nil) {
                self.updateDoneIcon()
            }
        }
    }
    private var doneIconView: UIImageView?
    private var doneIconSkipsNextAnimation = false
    
    private var modeTimeoutTimer: SwiftSignalKit.Timer?
    
    private let animationView: ComponentView<Empty>
    public var animationOutput: UIImageView? {
        didSet {
            if let view = self.animationView.view as? LottieComponent.View {
                view.output = self.animationOutput
            }
        }
    }
    
    private var recordingOverlay: ChatTextInputAudioRecordingOverlay?
    private var startTouchLocation: CGPoint?
    fileprivate var controlsOffset: CGFloat = 0.0
    public private(set) var cancelTranslation: CGFloat = 0.0
    
    private var micLevelDisposable: MetaDisposable?

    private weak var currentPresenter: UIView?
    
    public var hasShadow: Bool = false {
        didSet {
            self.updateShadow()
        }
    }
    
    public var hidesOnLock: Bool = false {
        didSet {
            if self.hidesOnLock {
                self.setHidesPanelOnLock()
            }
        }
    }
    
    private func updateShadow() {
        if let view = self.animationView.view {
            if self.hasShadow {
                view.layer.shadowOffset = CGSize(width: 0.0, height: 0.0)
                view.layer.shadowRadius = 2.0
                view.layer.shadowColor = UIColor.black.cgColor
                view.layer.shadowOpacity = 0.35
            } else {
                view.layer.shadowRadius = 0.0
                view.layer.shadowColor = UIColor.clear.cgColor
                view.layer.shadowOpacity = 0.0
            }
        }
    }

    /// The recording blob and its centre circle: the part that becomes the sent voice message's play button.
    public var contentContainer: (UIView, CGRect)? {
        if let _ = self.currentPresenter {
            let decoration = self.micDecoration
            let diameter = decoration.bounds.width * CGFloat(ChatRecordingBlobAppearance.centreScale)
            return (decoration, CGSize(width: diameter, height: diameter).centered(in: decoration.bounds))
        } else {
            return nil
        }
    }
    
    public var audioRecorder: ManagedAudioRecorder? {
        didSet {
            if self.audioRecorder !== oldValue {
                if self.micLevelDisposable == nil {
                    micLevelDisposable = MetaDisposable()
                }
                if let audioRecorder = self.audioRecorder {
                    self.micLevelDisposable?.set(audioRecorder.micLevel.start(next: { [weak self] level in
                        Queue.mainQueue().async {
                            self?.addMicLevel(CGFloat(level))
                        }
                    }))
                } else if self.videoRecordingStatus == nil {
                    self.micLevelDisposable?.set(nil)
                }
                
                self.hasRecorder = self.audioRecorder != nil || self.videoRecordingStatus != nil
            }
        }
    }
    
    public var videoRecordingStatus: InstantVideoControllerRecordingStatus? {
        didSet {
            if self.videoRecordingStatus !== oldValue {
                if self.micLevelDisposable == nil {
                    micLevelDisposable = MetaDisposable()
                }
                
                if let videoRecordingStatus = self.videoRecordingStatus {
                    self.micLevelDisposable?.set(videoRecordingStatus.micLevel.start(next: { [weak self] level in
                        Queue.mainQueue().async {
                            self?.addMicLevel(CGFloat(level))
                        }
                    }))
                } else if self.audioRecorder == nil {
                    self.micLevelDisposable?.set(nil)
                }
                
                self.hasRecorder = self.audioRecorder != nil || self.videoRecordingStatus != nil
            }
        }
    }
    
    private var hasRecorder: Bool = false {
        didSet {
            if self.hasRecorder != oldValue {
                if self.hasRecorder {
                    self.animateIn()
                } else {
                    self.animateOut(false)
                }
            }
        }
    }
    
    /// Whether the server has switched the liquid glass blob off, bringing back the previous one.
    private var isGlassRecordingBlobDisabled: Bool {
        return ChatRecordingBlobKillswitch.isActive(appConfigurationValue: self.context.getAppConfigValue)
    }

    private var micDecorationValue: (UIView & TGModernConversationInputMicButtonDecoration)?
    /// Set from `animateOut` until the next `animateIn`: the recording UI is going away, the blob can no longer fly.
    private var isAnimatingOut = false
    private var isDecorationFlying = false
    private var decorationFlightId = 0
    private var micDecoration: (UIView & TGModernConversationInputMicButtonDecoration) {
        if let micDecorationValue = self.micDecorationValue {
            return micDecorationValue
        }
        let theme = self.hidesOnLock ? defaultDarkColorPresentationTheme : self.theme
        let decoration: UIView & TGModernConversationInputMicButtonDecoration
        if self.isGlassRecordingBlobDisabled {
            let blobView = VoiceBlobView(
                frame: CGRect(origin: CGPoint(), size: micDecorationSize),
                maxLevel: 4,
                smallBlobRange: (0.45, 0.55),
                mediumBlobRange: (0.52, 0.87),
                bigBlobRange: (0.57, 1.00)
            )
            blobView.setColor(theme.chat.inputPanel.actionControlFillColor)
            blobView.hitTestSize = 110.0
            decoration = blobView
        } else {
            let blobView = ChatRecordingBlobView(frame: CGRect(origin: CGPoint(), size: micDecorationSize))
            blobView.hitTestSize = 110.0
            blobView.isDarkAppearance = theme.overallDarkAppearance
            blobView.isFlat = !self.context.sharedContext.energyUsageSettings.fullTranslucency
            blobView.setColor(theme.chat.inputPanel.actionControlFillColor)
            decoration = blobView
        }
        self.micDecorationValue = decoration
        return decoration
    }
    
    /// A locked recording is written out live by the input panel (`ChatInputDictationLiveCard`), so the dictation
    /// target does not turn into a round button then.
    public var transcribesWhenLocked = false

    private var dictationTargetValue: ChatTextInputDictationTargetView?
    /// The locked recording's round button was tapped, rather than the target reached by a drag.
    private var dictatesFromTap = false
    private var dictationTarget: ChatTextInputDictationTargetView {
        if let current = self.dictationTargetValue {
            return current
        }
        let view = ChatTextInputDictationTargetView(theme: self.theme, strings: self.strings)
        view.accessibilityLabel = self.strings.Chat_Dictation_ConvertToText
        view.buttonAction = { [weak self] in
            guard let self, self.dictate != nil else {
                return
            }
            self.dictatesFromTap = true
            let _ = self.dictate?()
        }
        self.dictationTargetValue = view
        return view
    }
    
    private var micLockValue: (UIView & TGModernConversationInputMicButtonLock)?
    private var micLock: UIView & TGModernConversationInputMicButtonLock {
        if let current = self.micLockValue {
            return current
        } else {
            let lockView = LockView(frame: CGRect(origin: CGPoint(), size: CGSize(width: 40.0, height: 60.0)), theme: self.theme, useDarkTheme: self.useDarkTheme, pause: self.pause, strings: self.strings)
            lockView.addTarget(self, action: #selector(handleStopTap), for: .touchUpInside)
            self.micLockValue = lockView
            return lockView
        }
    }
    
    public init(context: AccountContext, theme: PresentationTheme, useDarkTheme: Bool = false, pause: Bool = false, strings: PresentationStrings, presentController: @escaping (ViewController) -> Void) {
        self.context = context
        self.theme = theme
        self.useDarkTheme = useDarkTheme
        self.pause = pause
        self.strings = strings
        self.animationView = ComponentView<Empty>()
        self.presentController = presentController
         
        super.init(frame: CGRect())
        
        self.disablesInteractiveTransitionGestureRecognizer = true
        
        self.pallete = legacyInputMicPalette(from: theme)
        
        self.disablesInteractiveTransitionGestureRecognizer = true
        
        self.updateMode(mode: self.mode, animated: false, force: true)
        
        self.delegate = self
        self.isExclusiveTouch = false;
        
        self.centerOffset = CGPoint(x: 0.0, y: -1.0 + UIScreenPixel)
        
        if !self.isGlassRecordingBlobDisabled {
            prewarmLiquidGlassShapes([.radial])
        }
    }
    
    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        if let micLevelDisposable = self.micLevelDisposable {
            micLevelDisposable.dispose()
        }
        if let recordingOverlay = self.recordingOverlay {
            recordingOverlay.dismiss()
        }
    }
    
    public func updateMode(mode: ChatTextInputMediaRecordingButtonMode, animated: Bool) {
        self.updateMode(mode: mode, animated: animated, force: false)
    }
        
    private func updateMode(mode: ChatTextInputMediaRecordingButtonMode, animated: Bool, force: Bool) {
        let previousMode = self.mode
        if mode != self.mode || force {
            self.mode = mode

            self.updateAnimation(previousMode: previousMode)
        }
    }
    
    private func updateAnimation(previousMode: ChatTextInputMediaRecordingButtonMode) {
        let image: UIImage?
        let theme = self.hidesOnLock ? defaultDarkColorPresentationTheme : self.theme
        switch self.mode {
            case .audio:
                self.icon = PresentationResourcesChat.chatInputPanelVoiceActiveButtonImage(theme)
                image = PresentationResourcesChat.chatInputPanelVoiceButtonImage(theme)
            case .video:
                self.icon = PresentationResourcesChat.chatInputPanelVideoActiveButtonImage(theme)
                image = PresentationResourcesChat.chatInputPanelVoiceButtonImage(theme)
        }
        
        let size = self.bounds.size
        let iconSize: CGSize
        if let image = image {
            iconSize = image.size
        } else {
            iconSize = size
        }

        let animationFrame = CGRect(origin: CGPoint(x: floor((size.width - iconSize.width) / 2.0), y: floor((size.height - iconSize.height) / 2.0)), size: iconSize)
        
        let animationName: String
        switch self.mode {
            case .audio:
                animationName = "anim_videoToMic"
            case .video:
                animationName = "anim_micToVideo"
        }

        let animationTintColor = self.useDarkTheme ? .white : self.theme.chat.inputPanel.panelControlColor
        let _ = self.animationView.update(
            transition: .immediate,
            component: AnyComponent(LottieComponent(
                content: LottieComponent.AppBundleContent(name: animationName),
                color: animationTintColor
            )),
            environment: {},
            containerSize: animationFrame.size
        )

        if let view = self.animationView.view as? LottieComponent.View {
            view.isUserInteractionEnabled = false
            if view.superview == nil {
                self.insertSubview(view, at: 0)
                view.output = self.animationOutput
                self.updateShadow()
            }
            view.setMonochromaticEffect(tintColor: animationTintColor)
            view.frame = animationFrame
            
            if previousMode != mode {
                view.playOnce()
            }
        }
        
        if let animationOutput = self.animationOutput {
            animationOutput.frame = animationFrame
        }
    }
    
    public func updateTheme(theme: PresentationTheme) {
        self.theme = theme
        
        self.updateAnimation(previousMode: self.mode)
        self.doneIconView?.tintColor = theme.chat.inputPanel.panelControlColor
        
        self.pallete = legacyInputMicPalette(from: theme)
        let decorationTheme = self.hidesOnLock ? defaultDarkColorPresentationTheme : self.theme
        self.micDecorationValue?.setColor(decorationTheme.chat.inputPanel.actionControlFillColor)
        (self.micDecorationValue as? ChatRecordingBlobView)?.isDarkAppearance = decorationTheme.overallDarkAppearance
        (self.micLockValue as? LockView)?.updateTheme(theme)
        self.dictationTargetValue?.updateTheme(theme)
    }
    
    public override func createLockPanelView() -> (UIView & TGModernConversationInputMicButtonLockPanelView)! {
        let isDark: Bool
        let tintColor: UIColor
        if self.hidesOnLock {
            isDark = false
            tintColor = UIColor(white: 0.0, alpha: 0.5)
        } else {
            isDark = self.theme.overallDarkAppearance
            tintColor = self.theme.chat.inputPanel.inputBackgroundColor.withMultipliedAlpha(0.7)
        }
        
        let view = WrapperBlurrredBackgroundView(size: CGSize(width: 40.0, height: 72.0), isDark: isDark, tintColor: tintColor)
        self.lockPanelValue = view
        if self.holdsLockPanel {
            view.isHidden = true
        }
        return view
    }

    // MARK: - The pause button, carried by the host

    /// The lock's panel, which turns into the pause button once the recording is locked.
    private weak var lockPanelValue: UIView?

    /// While set, the pause button of a recording that goes on is hidden (the host brings one into its place) until
    /// `revealLockPanel()`.
    public var holdsLockPanel = false

    /// The locked recording's pause button, where it is now (its glass circle, in `view`); it is hidden from here on, the
    /// host carrying it on. Nil when there is none in sight.
    public func takePauseButton(in view: UIView) -> CGRect? {
        guard self.locked, let panel = self.lockPanelValue, panel.window != nil, !panel.isHidden, let wrapper = panel.superview, wrapper.alpha > 0.5 else {
            return nil
        }
        let frame = panel.convertAcrossWindows(panel.bounds, to: view)
        panel.isHidden = true
        return frame
    }

    /// The pause button held hidden (`holdsLockPanel`) shows, where it is going: the host's has just got there.
    public func revealLockPanel() {
        self.holdsLockPanel = false
        guard let panel = self.lockPanelValue else {
            return
        }
        // Its own way in is cut short: it is in its place.
        panel.superview?.layer.removeAllAnimations()
        panel.layer.removeAllAnimations()
        panel.isHidden = false
    }

    /// Where a locked recording's pause button is (its glass circle), in `view`: as the overlay lays the lock's panel
    /// out once it has closed up into the button, 98 points over the recording circle's centre.
    public func lockedPauseFrame(in view: UIView) -> CGRect {
        let center = CGPoint(x: self.bounds.midX + self.centerOffset.x, y: self.bounds.midY + self.centerOffset.y - 98.0)
        return self.convertAcrossWindows(CGRect(x: center.x - 20.0, y: center.y - 20.0, width: 40.0, height: 40.0), to: view)
    }

    // MARK: - The recording circle's face

    private var lockedIconFace: UIView?

    /// While the recording is locked: a view of the host's own on the recording's circle instead of its icon (the send
    /// glyph), centred on it, put there once the circle's lock animation has set its icon. Nil: the next recording has
    /// its icon again (a face on a circle going away stays and goes with it).
    public func setLockedIconFace(_ face: UIView?, animated: Bool) {
        self.lockedIconFace = face
        guard let face else {
            return
        }
        DispatchQueue.main.async { [weak self, weak face] in
            guard let self, let face, self.lockedIconFace === face else {
                return
            }
            self.installLockedIconFace(face, animated: animated)
        }
    }

    private func installLockedIconFace(_ face: UIView, animated: Bool) {
        guard let wrapper = self.innerIconWrapperView else {
            return
        }
        let isNew = face.superview !== wrapper
        if isNew {
            wrapper.addSubview(face)
        }
        face.center = CGPoint(x: wrapper.bounds.midX, y: wrapper.bounds.midY)
        self.innerIconView?.isHidden = true
        if isNew && animated {
            // It grows in as the circle's own icon does when the recording locks.
            face.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            face.layer.animateSpring(from: 0.3 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 88.0)
        }
    }

    public func cancelRecording() {
        self.isEnabled = false
        self.isEnabled = true
    }
    
    private func updateDoneIcon() {
        let showsDone = self.doneAction != nil
        if showsDone && self.doneIconView == nil {
            let doneIconView = UIImageView(image: UIImage(bundleImageName: "Chat/Context Menu/Read")?.withRenderingMode(.alwaysTemplate))
            doneIconView.tintColor = self.theme.chat.inputPanel.panelControlColor
            doneIconView.contentMode = .center
            doneIconView.isUserInteractionEnabled = false
            doneIconView.frame = self.bounds
            self.insertSubview(doneIconView, at: 0)
            self.doneIconView = doneIconView
        }
        let animated = self.window != nil && !self.doneIconSkipsNextAnimation
        self.doneIconSkipsNextAnimation = false
        if let doneIconView = self.doneIconView {
            self.updateIconVisibility(view: doneIconView, isVisible: showsDone, blurs: true, animated: animated)
        }
        if let view = self.animationView.view {
            self.updateIconVisibility(view: view, isVisible: !showsDone, blurs: true, animated: animated)
        }
        if let animationOutput = self.animationOutput {
            self.updateIconVisibility(view: animationOutput, isVisible: !showsDone, blurs: false, animated: animated)
        }
    }
    
    private func updateIconVisibility(view: UIView, isVisible: Bool, blurs: Bool, animated: Bool) {
        let layer = view.layer
        layer.removeAnimation(forKey: "opacity")
        layer.removeAnimation(forKey: "transform.scale")
        let blurRadius: CGFloat = 4.0
        if !animated {
            view.isHidden = !isVisible
            if blurs {
                ComponentTransition.immediate.setBlur(layer: layer, radius: 0.0)
            }
        } else if isVisible {
            view.isHidden = false
            if blurs {
                ComponentTransition.immediate.setBlur(layer: layer, radius: blurRadius)
                ComponentTransition.easeInOut(duration: 0.2).setBlur(layer: layer, radius: 0.0)
            }
            layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            layer.animateSpring(from: 0.4 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5)
        } else {
            if blurs {
                ComponentTransition.easeInOut(duration: 0.2).setBlur(layer: layer, radius: blurRadius)
            }
            layer.animateScale(from: 1.0, to: 0.4, duration: 0.2, removeOnCompletion: false)
            layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak view] finished in
                guard finished, let view else {
                    return
                }
                view.isHidden = true
                view.layer.removeAnimation(forKey: "opacity")
                view.layer.removeAnimation(forKey: "transform.scale")
            })
        }
    }
    
    public func micButtonInteractionBegan() {
        if self.fadeDisabled && self.doneAction == nil {
            self.recordingDisabled()
        } else {
            //print("\(CFAbsoluteTimeGetCurrent()) began")
            self.modeTimeoutTimer?.invalidate()
            let startedWithDoneAction = self.doneAction != nil
            let modeTimeoutTimer = SwiftSignalKit.Timer(timeout: startedWithDoneAction ? 0.35 : 0.19, repeat: false, completion: { [weak self] in
                if let strongSelf = self {
                    strongSelf.modeTimeoutTimer = nil
                    if startedWithDoneAction && strongSelf.fadeDisabled {
                        strongSelf.recordingDisabled()
                    } else {
                        strongSelf.doneIconSkipsNextAnimation = strongSelf.doneAction != nil
                        strongSelf.beginRecording()
                    }
                }
            }, queue: Queue.mainQueue())
            self.modeTimeoutTimer = modeTimeoutTimer
            modeTimeoutTimer.start()
        }
    }
    
    public func micButtonInteractionCancelled(_ velocity: CGPoint) {
        //print("\(CFAbsoluteTimeGetCurrent()) cancelled")
        self.modeTimeoutTimer?.invalidate()
        self.endRecording(false)
    }
    
    public func micButtonInteractionCompleted(_ velocity: CGPoint) {
        //print("\(CFAbsoluteTimeGetCurrent()) completed")
        if let modeTimeoutTimer = self.modeTimeoutTimer {
            //print("\(CFAbsoluteTimeGetCurrent()) switch")
            modeTimeoutTimer.invalidate()
            self.modeTimeoutTimer = nil
            if let doneAction = self.doneAction {
                doneAction()
            } else if self.restrictsToDictation {
                // A tap where only dictation records: why no voice, not video messages (refused as well).
                self.recordingDisabled()
            } else {
                self.switchMode()
            }
        }
        self.endRecording(true)
    }
    
    public func micButtonInteractionUpdate(_ offset: CGPoint) {
        self.controlsOffset = offset.x
        self.offsetRecordingControls()
    }
    
    public func micButtonInteractionUpdateCancelTranslation(_ translation: CGFloat) {
        self.cancelTranslation = translation
        self.updateCancelTranslation()
    }
    
    public func micButtonInteractionLocked() {
        self.updateLocked(true)
        if let target = self.dictationTargetValue, target.window != nil, target.alpha > 0.0, self.dictate != nil {
            if self.transcribesWhenLocked {
                // Its words are written out over the chat from here on, with their own ways into the field.
                target.fadeAway()
            } else {
                // A locked recording can still turn into dictation: the target stays as a round button.
                target.turnIntoButton()
            }
        }
    }
    
    public func micButtonInteractionRequestedLockedAction() {
    }
    
    public func micButtonInteractionStopped() {
        self.stopRecording()
    }
    
    public func micButtonShouldLock() -> Bool {
        return true
    }
    
    public func micButtonPresenter() -> TGModernConversationInputMicButtonPresentation! {
        let presenter = ChatTextInputMediaRecordingButtonPresenter(statusBarHost: self.statusBarHost, presentController: self.presentController)
        presenter.button = self
        self.currentPresenter = presenter.view()
        return presenter
    }
    
    public func micButtonDecoration() -> (UIView & TGModernConversationInputMicButtonDecoration)! {
        return micDecoration
    }
    
    public func micButtonLock() -> (UIView & TGModernConversationInputMicButtonLock)! {
        return micLock
    }
    
    /// Whether a drag up and to the left offers dictation (the tilted capsule beside the lock). Off: a locked recording
    /// writes its words out live over the composer instead (the input panel's live card), with its own ways into the
    /// field.
    public static var offersDictationDrag = false

    public func micButtonDictationTarget() -> (UIView & TGModernConversationInputMicButtonLock)! {
        guard ChatTextInputMediaRecordingButton.offersDictationDrag, self.dictate != nil, self.mode == .audio, !self.hidesOnLock else {
            return nil
        }
        let target = self.dictationTarget
        self.dictatesFromTap = false
        // Both arrows bob together.
        (self.micLockValue as? LockView)?.restartIdleAnimation()
        target.reset()
        return target
    }
    
    public func micButtonInteractionDictate() -> Bool {
        return self.dictate?() ?? false
    }

    /// The dictation target's circle where the drag has just closed it up, in `view`, and how fast the finger was going
    /// then, for the field's stop button to take over (see `ChatTextInputDictationDropIsland`); the target itself goes
    /// at once. Nil if it is not on screen.
    public func takeDictationTarget(in view: UIView) -> (frame: CGRect, velocity: CGPoint)? {
        guard let target = self.dictationTargetValue, target.window != nil, target.alpha > 0.0 else {
            return nil
        }
        let frame = target.convertAcrossWindows(target.closedCircleFrame, to: view)
        target.layer.removeAllAnimations()
        target.alpha = 0.0
        // A tapped button sets off from rest; a drag throws it on.
        return (frame, self.dictatesFromTap ? CGPoint() : self.dictationCommitVelocity)
    }
    
    @objc private func handleStopTap() {
        micButtonInteractionStopped()
    }
    
    public func lock() {
        super._commitLocked()
    }

    /// Locks a recording whose press may still be down (a long press on the greyed mic in a chat that doesn't accept
    /// voice): lifting the finger then neither sends nor stops it, as after a drag to the lock.
    public func lockEndingTouch() {
        super._commitLockedEndingTouch()
    }
    
    override public func animateIn() {
        // A recording started before the last blob arrived in its message: that flight's recording UI goes now.
        if self.isDecorationFlying {
            self.finishDecorationFlight(flightId: self.decorationFlightId)
        }
        self.isAnimatingOut = false

        super.animateIn()
        if let face = self.lockedIconFace {
            // A circle made anew (the recording goes on after a pause) gets the face too, growing in with it.
            if face.superview !== self.innerIconWrapperView {
                self.installLockedIconFace(face, animated: true)
            }
        } else if let wrapper = self.innerIconWrapperView {
            // A recording without one has its own icon (a face left on a circle still going away goes now).
            self.innerIconView?.isHidden = false
            for view in wrapper.subviews where view !== self.innerIconView {
                view.removeFromSuperview()
            }
        }

        (micDecoration as? ChatRecordingBlobView)?.isFlat = !self.context.sharedContext.energyUsageSettings.fullTranslucency
        if self.context.sharedContext.energyUsageSettings.fullTranslucency {
            micDecoration.isHidden = false
            micDecoration.startAnimating()
        }

        let transition = ContainedViewLayoutTransition.animated(duration: 0.15, curve: .easeInOut)
        if let layer = self.animationView.view?.layer {
            transition.updateAlpha(layer: layer, alpha: 0.0)
            transition.updateTransformScale(layer: layer, scale: 0.3)
            
            if let animationOutput = self.animationOutput {
                transition.updateAlpha(layer: animationOutput.layer, alpha: 0.0)
                transition.updateTransformScale(layer: animationOutput.layer, scale: 0.3)
            }
        }
    }

    override public func animateOut(_ toSmallSize: Bool) {
        self.isAnimatingOut = true
        // A hold of the pause button is for the recording that goes on (the next `animateIn`, which makes the panel and
        // reads it, follows the host setting it in the same layout): one the host never let go of (its record more was
        // gone before it got there) ends with this recording.
        self.holdsLockPanel = false
        // Its glass goes the way glass does, with the target fading around it.
        self.dictationTargetValue?.recordingWillEnd()
        super.animateOut(toSmallSize)
        
        micDecoration.stopAnimating()
        
        if toSmallSize {
            if !self.isDecorationFlying {
                micDecoration.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.03, delay: 0.15, removeOnCompletion: false)
            }
        } else {
            if !self.isDecorationFlying {
                micDecoration.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.18, removeOnCompletion: false)
            }
            let transition = ContainedViewLayoutTransition.animated(duration: 0.15, curve: .easeInOut)
            if let layer = self.animationView.view?.layer {
                transition.updateAlpha(layer: layer, alpha: 1.0)
                transition.updateTransformScale(layer: layer, scale: 1.0)
                
                if let animationOutput = self.animationOutput {
                    transition.updateAlpha(layer: animationOutput.layer, alpha: 1.0)
                    transition.updateTransformScale(layer: animationOutput.layer, scale: 1.0)
                }
            }
        }
    }
    
    /// Flies the recording blob from where it is, in its own container, towards `targetRect` in `targetView` (the sent
    /// message's play button), shrinking it so its centre circle would land on the button, and fades it out at once:
    /// the play button, flying the same way in the chat, takes over.
    /// The send transition calls it before `animateOut`, which then leaves the blob alone and does not dismiss the
    /// recording UI; the flight does, once the blob has arrived. Returns false when the blob cannot fly (the recording
    /// UI is already going away), and the caller animates without it.
    public func animateDecorationToSentMessage(targetRect: CGRect, in targetView: UIView, duration: Double, horizontalCurve: ContainedViewLayoutTransitionCurve, verticalCurve: ContainedViewLayoutTransitionCurve) -> Bool {
        guard !self.isAnimatingOut, !self.isDecorationFlying, let decoration = self.micDecorationValue, let container = decoration.superview, decoration.window != nil else {
            return false
        }
        // With the keyboard up the blob is in the keyboard's window and the message in the app's.
        let target = targetView.convertAcrossWindows(targetRect, to: container)
        let centreDiameter = decoration.bounds.width * CGFloat(ChatRecordingBlobAppearance.centreScale)
        guard centreDiameter > 0.0, target.width > 0.0, target.midX.isFinite, target.midY.isFinite else {
            return false
        }
        
        self.isDecorationFlying = true
        self.decorationAnimatesOutExternally = true
        self.decorationFlightId += 1
        let flightId = self.decorationFlightId
        
        let fromPosition = decoration.layer.position
        let toPosition = CGPoint(x: target.midX, y: target.midY)
        let fromScale = sqrt(decoration.transform.a * decoration.transform.a + decoration.transform.c * decoration.transform.c)
        let toScale = target.width / centreDiameter
        
        // The same path and timing as the play button's flight in the chat: each axis on its own curve.
        decoration.layer.position = toPosition
        decoration.layer.animatePosition(from: CGPoint(x: fromPosition.x - toPosition.x, y: 0.0), to: CGPoint(), duration: duration, timingFunction: horizontalCurve.timingFunction, mediaTimingFunction: horizontalCurve.mediaTimingFunction, additive: true)
        decoration.layer.animatePosition(from: CGPoint(x: 0.0, y: fromPosition.y - toPosition.y), to: CGPoint(), duration: duration, timingFunction: verticalCurve.timingFunction, mediaTimingFunction: verticalCurve.mediaTimingFunction, additive: true)
        decoration.transform = CGAffineTransform(scaleX: toScale, y: toScale)
        decoration.layer.animateScale(from: fromScale, to: toScale, duration: duration, timingFunction: verticalCurve.timingFunction, mediaTimingFunction: verticalCurve.mediaTimingFunction)
        
        let fadeDuration = min(0.06, duration)
        // The blob's look is a backdrop refracted by a displacement map under multiply and additive layers. Opacity
        // passed down to each of them separately does not fade that (the map's values are scaled with it), so the
        // blob fades as one group.
        decoration.layer.allowsGroupOpacity = true
        decoration.layer.animateAlpha(from: 1.0, to: 0.0, duration: fadeDuration, removeOnCompletion: false, completion: { [weak self] _ in
            self?.finishDecorationFlight(flightId: flightId)
        })
        return true
    }
    
    /// Shrinks the recording blob into `targetRect` in `targetView` (the send button that takes the microphone's place
    /// when a recording turns into dictation) and fades it out as it lands. As with the flight into a sent message,
    /// `animateOut` then leaves the blob alone and the collapse dismisses the recording UI when it is done.
    public func animateDecorationCollapse(into targetRect: CGRect, in targetView: UIView) -> Bool {
        guard !self.isAnimatingOut, !self.isDecorationFlying, let decoration = self.micDecorationValue, let container = decoration.superview, decoration.window != nil else {
            return false
        }
        let target = targetView.convertAcrossWindows(targetRect, to: container)
        let centreDiameter = decoration.bounds.width * CGFloat(ChatRecordingBlobAppearance.centreScale)
        guard centreDiameter > 0.0, target.width > 0.0, target.midX.isFinite, target.midY.isFinite else {
            return false
        }
        
        self.isDecorationFlying = true
        self.decorationAnimatesOutExternally = true
        self.decorationFlightId += 1
        let flightId = self.decorationFlightId
        
        // The display link moves the blob with its transform (it leans after the finger), so that offset is part of
        // where it starts from.
        let currentTransform = decoration.layer.presentation()?.affineTransform() ?? decoration.transform
        let basePosition = decoration.layer.presentation()?.position ?? decoration.layer.position
        let fromPosition = CGPoint(x: basePosition.x + currentTransform.tx, y: basePosition.y + currentTransform.ty)
        let toPosition = CGPoint(x: target.midX, y: target.midY)
        let fromScale = sqrt(currentTransform.a * currentTransform.a + currentTransform.c * currentTransform.c)
        let toScale = target.width / centreDiameter
        
        decoration.layer.removeAnimation(forKey: "position")
        decoration.layer.position = toPosition
        decoration.layer.animateSpring(from: NSValue(cgPoint: CGPoint(x: fromPosition.x - toPosition.x, y: fromPosition.y - toPosition.y)), to: NSValue(cgPoint: CGPoint()), keyPath: "position", duration: 0.5, damping: 92.0, additive: true)
        decoration.transform = CGAffineTransform(scaleX: toScale, y: toScale)
        decoration.layer.animateSpring(from: fromScale as NSNumber, to: toScale as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 92.0)
        
        // The blob's look is several layers composited together, so it fades as one group (see the flight above).
        decoration.layer.allowsGroupOpacity = true
        decoration.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.14, delay: 0.16, removeOnCompletion: false, completion: { [weak self] _ in
            self?.finishDecorationFlight(flightId: flightId)
        })
        return true
    }
    
    private func finishDecorationFlight(flightId: Int) {
        guard self.isDecorationFlying, flightId == self.decorationFlightId else {
            return
        }
        self.isDecorationFlying = false
        self.micDecorationValue?.layer.allowsGroupOpacity = false
        self.decorationAnimatesOutExternally = false
        self.dismiss()
    }
    
    private var previousSize = CGSize()
    public func layoutItems() {
        let size = self.bounds.size
        self.doneIconView?.frame = CGRect(origin: CGPoint(), size: size)
        if size != self.previousSize {
            self.previousSize = size
            if let view = self.animationView.view {
                let iconSize = view.bounds.size
                view.bounds = CGRect(origin: .zero, size: iconSize)
                view.center = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
                
                if let animationOutput = self.animationOutput {
                    animationOutput.bounds = view.bounds
                    animationOutput.center = view.center
                }
            }
        }
    }
}

private class WrapperBlurrredBackgroundView: UIView, TGModernConversationInputMicButtonLockPanelView {
    let isDark: Bool
    let glassTintColor: UIColor
    
    let view: GlassBackgroundView
    
    init(size: CGSize, isDark: Bool, tintColor: UIColor) {
        self.isDark = isDark
        self.glassTintColor = tintColor
        
        let view = GlassBackgroundView()
        view.frame = CGRect(origin: CGPoint(), size: size)
        view.update(size: size, cornerRadius: min(size.width, size.height) * 0.5, isDark: self.isDark, tintColor: .init(kind: .panel), transition: .immediate)
        self.view = view

        super.init(frame: CGRect(origin: CGPoint(), size: size))
        
        self.addSubview(view)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override var frame: CGRect {
        get {
            return super.frame
        } set {
            super.frame = newValue
            self.view.frame = CGRect(origin: CGPoint(), size: newValue.size)
            self.view.update(size: newValue.size, cornerRadius: min(newValue.width, newValue.height) * 0.5, isDark: self.isDark, tintColor: .init(kind: .panel), transition: .immediate)
        }
    }
    
    func update(_ size: CGSize) {
        let transition = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut)
        transition.updateFrame(view: self.view, frame: CGRect(origin: CGPoint(), size: size))
        self.view.update(size: size, cornerRadius: min(size.width, size.height) * 0.5, isDark: self.isDark, tintColor: .init(kind: .panel), transition: ComponentTransition(transition))
    }
}
