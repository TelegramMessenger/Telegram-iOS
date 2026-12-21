import UIKit
import DualRoundVideoFile
import DualRoundVideoModel
import DualRoundVideoRendering
import AVFoundation

/// Recording screen for (dual) round video messages.
///
/// Integration notes (Telegram): this plays the role of `VideoMessageCameraScreen`. It is shown on top of the chat
/// while the input panel's video button is held; the host forwards the hold gesture via
/// `updateRecordingGesture(translation:)` / `sendHeldRecording()`, exactly like `ChatControllerNode` does
/// for `VideoMessageCameraScreen.lockVideoRecording()` / `stopVideoRecording()`.
///
/// Motion: every animation is a spring, interruptible (`.allowUserInteraction`) and continues the
/// velocity it was started with; elements morph into each other instead of fading where possible.
@available(iOS 17.0, *)
public final class DualVideoMessageCameraController: UIViewController {
    public struct Result: DualVideoMessageTrimFile {
        public let url: URL
        public let duration: Double
        /// The outline over the message's time (it may bulge past the circle, into the frame's margin), frame by frame:
        /// what this screen's own preview follows (its progress arc, its strip of frames, the flight's shadow).
        public let shapes: DualRoundVideoShapeTimeline
        /// What the message is sent with, in its own time (trimmed, parts joined): the layout's inputs that the chat
        /// replays to clip the opaque file, the reactions and the flips.
        public let metadata: DualRoundVideoMetadata
        public var hadDual: Bool {
            return self.metadata.hadDual
        }
        /// Reactions shown while recording: they burst out of the circle whenever playback passes them.
        public var reactions: [DualRoundVideoReaction] {
            return self.metadata.reactions
        }
        /// When the picture is turning over (a single camera's flip), seconds into the message.
        public var flips: [ClosedRange<Double>] {
            return self.metadata.flips
        }
        /// "Play once": the message is gone once its recipient has played it (Telegram: an `AutoremoveTimeoutMessageAttribute`
        /// with `viewOnceTimeout`). Set as it is sent.
        public var isViewOnce = false
        /// As the chat's send menu chose (without sound, scheduled); a tap on Send sends with none. Set as it is sent.
        public var sendOptions = DualVideoMessageSendOptions()
        /// The file is ready to send as it is: a trimmed or joined one, which `DualRoundVideoFileFinisher` made. The
        /// recorder's own file (a single part) is finished as it is sent (`DualVideoMessageEnqueue.prepareMessage`).
        public var isFinished = false
    }

    private enum Phase: Equatable {
        case recording
        case locked
        case finishing
        case preview
        case dismissing
    }

    public static let maxDuration: Double = 60.0
    private static let cancelThreshold: CGFloat = 150.0
    private static let lockThreshold: CGFloat = 90.0
    private static let interactive: UIView.AnimationOptions = [.allowUserInteraction, .beginFromCurrentState]

    /// Called when the user sends. Return the target frame (in this controller's view coordinates)
    /// of the chat bubble the circle should fly into, or nil to just fade out.
    /// `playingAt`: where in the message the picture that flies off is (the bubble can play on from there, so the two
    /// match where they hand over), nil if it isn't playing.
    public var onSend: ((_ result: Result, _ playingAt: Double?) -> CGRect?)?
    /// Called after the screen finished its dismissal animation (sent, cancelled or deleted).
    public var onDismissed: (() -> Void)?
    /// The part being recorded could not be written and is lost (the take ends as a stop does, back to what was
    /// recorded before it, if anything): the host says so. The report says whether an earlier part survives
    /// (`.partKept`: the preview keeps it) or nothing does (`.lost`).
    public var onRecordingFailed: ((DualVideoMessageLostTakeReport) -> Void)?
    /// The screen no longer stands in the chat's way, though it isn't gone yet: on a delete as soon as the dust
    /// flies (the blur clears with it, and the trash finishes where the chat's attach button is, turning into it);
    /// otherwise just before `onDismissed`. From then on touches go through to the chat, and a new message can be
    /// started.
    public var onReleased: (() -> Void)?
    /// The chat under the screen may stand still (true) or must be live again (false): the host puts a picture of the
    /// chat in its place and gives it back (`DualVideoMessageChatStandIn`). True once the blur is in and the take no
    /// longer held by the finger has had `DualVideoMessageChatStandIn.settleDelay` to settle; false before the blur
    /// starts to clear and before a sent message flies into the chat.
    public var onChatStandsStill: ((Bool) -> Void)?
    /// Locked by a tap on the lock while the finger still holds the chat's button (a second finger tapped): the host
    /// locks its button, so that lifting the finger neither sends nor stops the take.
    public var onLockedByTap: (() -> Void)?
    /// Cancelled: the circle is going back down into the chat's video button (the `sourceRect` one), taking `duration`
    /// seconds — the host's button takes it in, as the trash takes in the dust, swelling as it pours in…
    public var onAbsorbing: ((_ duration: Double) -> Void)?
    /// …and the last of it is in: the button gulps it (just before `onDismissed`).
    public var onSwallowed: (() -> Void)?
    /// The chat input's attach glyph, under the trash: after a delete the trash turns into it, so the input is
    /// whole again the moment this screen goes (the host hides its own button between `onReleased` and
    /// `onDismissed`). Shown as it is: a template glyph comes in the chat's colour (`Host.attachGlyph`), or it would
    /// take this view's inherited tint.
    public var attachIcon: UIImage?
    /// That attach button's frame (this view's coordinates). The trash is right over it — unless the chat was laid out
    /// anew under the screen (turned, folded), and then the trash slides there along the bar as it turns into it.
    public var attachRect: CGRect?
    /// Sent: the circle has landed in its bubble and the recording progress has wound into a ring around it
    /// (counterclockwise from the top, `progress` of the way round, 3pt wide, its centre line 3.5pt inside the
    /// bubble's edge) — the bubble's upload progress carries on from exactly there.
    public var onSendLanded: ((_ progress: CGFloat) -> Void)?

    private let pipeline: DualRoundVideoPipeline
    private var state: DualRoundVideoState
    private var phase: Phase = .recording {
        didSet {
            // ("Continue recording" beats only on the preview it was asked on, or the one the recording is stopping into.)
            if self.phase != oldValue {
                self.setResumeInviting(self.phase == .preview && self.invitesResumeOnPreview)
                if self.phase != .finishing {
                    self.invitesResumeOnPreview = false
                }
                self.updateChatStandsStill()
            }
        }
    }
    private var hadDual = false
    /// The chat's video button (this view's coordinates), where the circle grows out of and shrinks back into: the
    /// host moves it with the chat's input panel (`DualVideoMessageCameraScreen.followInputPanel`).
    var sourceRect: CGRect

    private let backgroundView = UIVisualEffectView(effect: nil)
    private var backgroundAnimator: UIViewPropertyAnimator?
    private let previewView = DualRoundVideoPreviewView()
    private let progressArc = RecordingProgressArcView()
    private let shapePicker: ShapePickerView
    /// Reactions by gestures on or off: inside the circle at its top, as the circle's other controls are (the zoom's
    /// lenses, the masks) — a dark glass disc with a white icon, yellow while they are on — and like them it comes
    /// with a tap on the circle and goes with them.
    private let reactionsButton = GlassIconButton(glyph: UIImage(systemName: "hand.thumbsup", withConfiguration: DualVideoMessageIcons.symbolConfiguration))
    /// Shown by a tap on a circle that has no dial of its own to show.
    private var showsReactionsAlone = false
    private let timerPanel: RecordingTimerPanelView
    private let recordButton = RecordButtonView()
    private let lockPanel = RecordingLockPanelView()
    private let cameraButtons: CameraButtonsPanelView
    /// The flash, as Telegram's video message camera has it: while recording, the screen itself lights a face for the front
    /// camera, the back camera's torch lights the scene — both in Dual. An island over Flip, as "play once" is over the
    /// stop: a tap turns it on and off (its glass yellow while on), a long press sets how strong it is.
    private let flashButton = GlassIconButton(glyph: UIImage(systemName: "bolt.slash", withConfiguration: DualVideoMessageIcons.symbolConfiguration))
    /// The front camera's light, over the blurred chat and under everything else.
    private let frontLight = FrontLightView()
    private let brightness = ScreenBrightness()
    private var isFlashOn = false
    private let flashHold = UILongPressGestureRecognizer()
    /// Held: the light in the island's glass, stretched up into the flash's level.
    private var flashLevelFill: FlashLevelFill?
    /// Where the finger took the level (its y on screen) and the level then: it slides from there.
    private var flashGrip: (y: CGFloat, level: CGFloat) = (0.0, 0.0)
    /// Pulled past an end, how far the island gives after the finger (up past full; past the least, down: < 0).
    private var flashStretch: CGFloat = 0.0
    /// When a long press on it last ended (the tap it ends with isn't a toggle).
    private var flashHoldEnded: CFTimeInterval = 0.0
    /// Music from another app was playing as the camera opened: its play / pause shows at the top while recording.
    private let musicControl: MusicControlView
    private var showsMusic = false
    private var tooltip: GlassTooltipView?
    /// While the shapes' island is open, a tap anywhere else closes it.
    private let outsideTap = UITapGestureRecognizer()

    // Preview (after recording) — Figma "DualVideoMessage_3": trash, the message's timeline with the send button
    // on its end (the record button, condensed), and "continue recording" above it (the lock panel, dropped in).
    private var playerView: RoundVideoPlayerView?
    /// The recorded reactions, replayed over the preview as it plays.
    private var reactionReplay: ReactionReplay?
    private let trashButton = HighlightableButton(type: .custom)
    /// Live glass; a tap on it is the trash's (the icon over it lets touches through).
    private let trashBackground = GlassBackgroundView(interactive: true)
    private let trashIcon = TrashIconView()
    private let timeline = PreviewTimelineView()
    private let resumeButton = GlassIconButton(glyph: DualVideoMessageIcons.glyph("VideoMessage"))
    /// "Play once" (Telegram's view-once video message: gone once its recipient has played it), as in Telegram an island
    /// over "continue recording" — over the stop while a recording is locked, riding down with it into the preview and
    /// back up. It comes out with the lock (or the preview) and stays until the screen goes.
    private let viewOnceButton = GlassIconButton(glyph: nil)
    private let viewOnceIcon = ViewOnceIconView()
    private var isViewOnce = false
    private var showsViewOnce = false
    /// "Play once" is offered (the host decides: not in Saved Messages, groups, scheduled or paid messages).
    public var viewOnceAvailable = true
    /// The app's theme is a dark one: the screen's glass, icons and words take their night colours.
    public var isNight: Bool = false {
        didSet {
            self.overrideUserInterfaceStyle = self.isNight ? .dark : .light
        }
    }
    /// How far from each side the circle keeps where that side has a side strip (iPhone Duo's status corner): the
    /// strip and 16 pt, as lists keep (`ContainerViewLayout.listSideMargins(base: 0)`); 0 on a side without one.
    public var stripMargins: (left: CGFloat, right: CGFloat) = (0.0, 0.0) {
        didSet {
            if self.stripMargins != oldValue, self.isViewLoaded {
                self.view.setNeedsLayout()
            }
        }
    }
    /// Its hint has been offered on this screen.
    private var didOfferViewOnceHint = false
    private var result: Result?
    /// Recording on after a stop ("continue recording"): what there was then (the part kept, if trimmed) as one
    /// file. The timer and the progress go on from its length, and the next stop joins the new part onto it.
    private var recordedBefore: Result?
    /// The take now recording was said to be lost already (its writer failed while it ran): its stop says it no more.
    private var lostTakeReporter = DualVideoMessageLostTakeReporter()
    /// How long the message is so far, as the timer shows it.
    private var recordedDuration = 0.0
    /// Small pictures of the message so far, seconds into it (the pipeline takes them as it writes): the preview's strip
    /// has its frames the moment the recording stops, not once the file is written and read back — the parts recorded on
    /// after a stop go onto the end of the ones there, and a trim keeps only its part's.
    private var stripPictures: [(time: Double, image: CGImage)] = []

    private var gestureSamples: [(time: Double, translation: CGPoint)] = []

    /// Drags the small circle to any corner, where it snaps. (A swipe on the circle switches nothing: the big
    /// circle's dials take sideways drags.)
    private let pipPan = UIPanGestureRecognizer()
    /// Where the finger first touched the circle (in the preview), and — while it drags the PiP — where the
    /// PiP's centre was then (square coordinates).
    private var circleTouchStart: CGPoint = .zero
    private var pipDragOrigin: (touch: CGPoint, center: CGPoint)?
    /// The big circle's dials, as the camera in it has them: the back camera's zoom (a pinch turns it too), the
    /// front camera's masks. A tap on the circle shows the buttons; a hold turns the dial at once, buttons shown
    /// or not.
    private let zoomControl = DialControlView()
    private let maskControl = DialControlView()
    private let zoomPinch = UIPinchGestureRecognizer()
    private let dialHold = UILongPressGestureRecognizer()
    /// The dial the hold turns.
    private var heldDial: DialControlView?

    /// The recorded file has been opened and holds its last frame (until then the frozen live preview shows).
    private var isHandedOver = false
    /// The player (not the frozen preview) is what's on screen.
    private var isPlayerShown = false
    /// Send / delete tapped before the hand-over: runs right after it, on the same picture.
    private var pendingPreviewAction: (() -> Void)?
    /// The preview's Send held: it opens the chat's send menu (a tap sends).
    private let sendHold = UILongPressGestureRecognizer()
    /// The circle while the chat's send menu shows it (`DualVideoMessageSendMenuPreview`), and the menu's preview.
    private var circleLoan: DualVideoMessageCircleLoan?
    private weak var sendMenuPreview: DualVideoMessageSendMenuPreview?
    /// The progress round the circle as it was when the menu took the circle (it waits under the menu's blur, hidden).
    private var arcAlphaBeforeLoan: CGFloat = 1.0
    /// The preview's Send as the menu takes it (`sendMenuSourceButton()`), made with the first menu.
    private var sendButtonSource: DualVideoMessageSendButtonSource?
    private var didStartRecording = false

    /// Whatever circle is on screen right now: the player once it took over, else the frozen live preview.
    private var presentedCircle: UIView {
        if self.isPlayerShown, let playerView = self.playerView {
            return playerView
        }
        return self.previewView
    }
    private let selectionFeedback = UIImpactFeedbackGenerator(style: .light)
    private let softFeedback = UIImpactFeedbackGenerator(style: .soft)
    private let popFeedback = UIImpactFeedbackGenerator(style: .rigid)
    private let lockFeedback = UIImpactFeedbackGenerator(style: .medium)

    /// - Parameter sourceRect: frame of the chat's video button in this controller's view coordinates;
    ///   the circle grows out of it and shrinks back into it on cancel.
    private let strings: DualVideoMessageStrings
    /// Who has Dual, the shapes and the effects. The host sets it before the view loads; after that `updateFeatures`.
    var features: DualVideoMessageFeatures
    /// The screen, as the paywall's card is laid out on it. Set by the host at each layout.
    var paywallScreen: PaywallCardLayout.Screen? {
        didSet {
            if self.paywallScreen != oldValue {
                self.layoutPaywall()
            }
        }
    }
    /// Opens the app's Premium screen over this one, and calls back once it has gone. Set by the host.
    var openPremiumScreen: ((_ closed: @escaping () -> Void) -> Void)?

    /// `pipeline` starts in `DualRoundVideoState(mainCamera: .front, isDualEnabled: false)`.
    public init(sourceRect: CGRect, pipeline: DualRoundVideoPipeline, strings: DualVideoMessageStrings) {
        self.state = DualRoundVideoState(mainCamera: .front, isDualEnabled: false)
        self.pipeline = pipeline
        self.features = DualVideoMessageFeatures.resolve(killswitchValue: nil, isPremium: true, isPurchaseBlocked: false, isDualSupported: pipeline.isDualSupported)
        self.sourceRect = sourceRect
        self.strings = strings
        self.shapePicker = ShapePickerView(strings: strings)
        self.timerPanel = RecordingTimerPanelView(strings: strings)
        self.cameraButtons = CameraButtonsPanelView(strings: strings)
        self.musicControl = MusicControlView(strings: strings)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError()
    }

    deinit {
        self.resumeInvite?.invalidate()
        // (Closed from outside, the chat gone: a part kept for "continue recording", or by a pause, has no other owner.)
        if let before = self.recordedBefore {
            try? FileManager.default.removeItem(at: before.url)
        }
    }

    // MARK: Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        #if DEBUG
        DebugLog.print("the screen loads")
        defer {
            DebugLog.print("the screen is loaded")
        }
        #endif
        self.view.backgroundColor = .clear

        self.view.addSubview(self.backgroundView)
        self.view.addSubview(self.frontLight)
        self.view.addSubview(self.previewView)
        for dial in self.dials {
            self.view.addSubview(dial)
        }
        self.view.addSubview(self.progressArc)
        self.view.addSubview(self.shapePicker)
        self.reactionsButton.glyphView.alpha = 1.0
        self.reactionsButton.glass.setTint(DualVideoMessageColors.dialGlass)
        self.reactionsButton.alpha = 0.0
        self.reactionsButton.isUserInteractionEnabled = false
        self.reactionsButton.accessibilityLabel = self.strings.gestureReactions
        self.reactionsButton.addTarget(self, action: #selector(self.gesturesPressed), for: .touchUpInside)
        self.view.addSubview(self.reactionsButton)
        self.shapePicker.onSelect = { [weak self] shape in
            self?.shapePicked(shape)
        }
        // The next message starts in the shape picked last (one of Premium's only with Premium).
        let lastShape = self.features.startShape(remembered: Self.lastShape)
        if lastShape != .circle {
            self.pipeline.setShape(lastShape, animated: false)
            self.shapePicker.setSelected(lastShape, animated: false)
            self.cameraButtons.setShape(lastShape, animated: false)
            let animator = self.pipeline.animator
            self.progressArc.followShape { time in
                return animator.shape(at: time)
            }
        }
        self.view.addSubview(self.cameraButtons)
        self.view.addSubview(self.lockPanel)
        self.view.addSubview(self.timerPanel)

        let pipeline = self.pipeline
        self.previewView.attach(animator: pipeline.animator, compositor: pipeline.compositor, stats: pipeline.stats, pictures: { [weak pipeline] in
            return pipeline?.latestPictures() ?? DualRoundVideoLivePictures()
        })
        self.previewView.onPipTap = { [weak self] in
            self?.swapCameras()
        }
        self.previewView.onMainTap = { [weak self] in
            self?.dismissTooltip()
            self?.mainCircleTapped()
        }
        for dial in self.dials {
            dial.onShownChange = { [weak self] _ in
                self?.updateReactionsShown()
            }
            dial.outline = { [weak pipeline] time in
                return pipeline?.animator.shape(at: time) ?? (.circle, false)
            }
            dial.occluder = { [weak self] time in
                guard let self else {
                    return nil
                }
                // The small circle in front of the big one, as drawn at `time` (mid-swap the state's other camera is
                // still the big one; tucking away, the PiP is still there).
                let animator = self.pipeline.animator
                let layout = animator.layout(at: time)
                let items = DualCameraPosition.allCases.map { layout[$0] }.filter { $0.alpha > 0.01 }
                guard items.count == 2, let small = items.min(by: { $0.scale < $1.scale }), let big = items.max(by: { $0.scale < $1.scale }), small.zIndex > big.zIndex, small.scale < 0.9 else {
                    return nil
                }
                return (small.frame, animator.isAnimating(at: time))
            }
        }
        self.zoomControl.onValueChange = { [weak pipeline] value in
            pipeline?.source.setBackZoom(value)
        }
        self.maskControl.configure(.masks(strings: self.strings))
        self.maskControl.onValueChange = { [weak pipeline] value in
            pipeline?.mask = DualCameraMask(rawValue: Int(value)) ?? .none
        }
        self.previewSinks.add(self.previewView)
        self.pipeline.previewSink = self.previewSinks
        self.pipeline.onDurationUpdated = { [weak self] duration in
            self?.durationUpdated(duration)
        }
        self.pipeline.onReaction = { [weak self] reaction in
            self?.showLiveReaction(reaction)
        }
        // The file can't be written: the take ends as a stop does (what was recorded before it stays) and the host
        // says it was lost — not a silent cancel. (Released already, the stop that is under way says it:
        // `reportLostTake`.)
        self.pipeline.onWriterFailed = { [weak self] in
            guard let self, self.phase == .recording || self.phase == .locked else {
                return
            }
            let report = self.lostTakeReporter.writerFailed(earlierPartKept: self.recordedBefore != nil)
            if self.paywall != nil {
                // (Under the paywall: said, and gone back from, once that has gone.)
                self.paywallPause?.writerFailed()
                self.reportAfterPaywall = self.reportAfterPaywall ?? report
                return
            }
            self.reportLostTake(report)
            self.stopRecording(.writerFailed)
        }
        // The voice turns the send button's plane into wave lines that follow it.
        self.pipeline.onAudioLevel = { [weak self] level in
            guard let self, self.phase == .recording || self.phase == .locked, !self.isPaused else {
                return
            }
            self.recordButton.setLevel(level)
        }
        #if DEBUG
        // `-DVMDebugVoice 1`: a voice speaking and pausing in turns (the simulator's camera has no sound).
        if UserDefaults.standard.bool(forKey: "DVMDebugVoice") {
            Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] timer in
                guard let self, self.phase != .dismissing else {
                    timer.invalidate()
                    return
                }
                guard self.phase == .recording || self.phase == .locked else {
                    return
                }
                let time = CACurrentMediaTime()
                let isSpeaking = time.truncatingRemainder(dividingBy: 4.0) < 2.4
                self.recordButton.setLevel(isSpeaking ? 0.45 + 0.4 * abs(sin(time * 7.0)) * abs(sin(time * 2.3)) : 0.05)
            }
        }
        #endif

        self.cameraButtons.flipButton.addTarget(self, action: #selector(self.flipPressed), for: .touchUpInside)
        self.cameraButtons.dualButton.addTarget(self, action: #selector(self.dualPressed), for: .touchUpInside)
        self.updateAbsentFeatures()
        // The Dual icon's small circle where the PiP is (or will come out).
        self.cameraButtons.setPipCorner(self.pipeline.animator.pipCorner, animated: false)
        self.shapePicker.onExpand = { [weak self] in
            self?.dismissTooltip()
        }
        self.shapePicker.onExpandedChange = { [weak self] animated in
            self?.layoutRow(animated: animated)
        }
        self.outsideTap.addTarget(self, action: #selector(self.tappedOutsideIsland))
        self.outsideTap.cancelsTouchesInView = false
        self.outsideTap.delegate = self
        self.view.addGestureRecognizer(self.outsideTap)
        self.pipeline.gestureReactionsEnabled = self.areEffectsOn
        self.updateReactionsButton(animated: false)
        // Without Premium, Dual, the shapes and the effects carry a lock: a tap offers Premium.
        self.reactionsButton.lockBadgeSide = 20.0
        self.updatePremiumLocks(animated: false)
        self.shapePicker.onLockedShape = { [weak self] shape in
            self?.offerPremium(.shapes, focus: shape)
        }
        self.lockPanel.stopButton.addTarget(self, action: #selector(self.stopPressed), for: .touchUpInside)
        self.lockPanel.onLockTap = { [weak self] in
            self?.lockTapped()
        }
        self.timerPanel.cancelButton.addTarget(self, action: #selector(self.cancelPressed), for: .touchUpInside)

        self.pipPan.addTarget(self, action: #selector(self.handlePipDrag(_:)))
        self.pipPan.maximumNumberOfTouches = 1
        // While one finger holds the record button (the host's long press), another one can drag.
        self.pipPan.delegate = self
        self.previewView.addGestureRecognizer(self.pipPan)
        // A drag is never also a tap on the PiP (which would swap the circles).
        self.previewView.tapRecognizer.require(toFail: self.pipPan)
        self.zoomPinch.addTarget(self, action: #selector(self.zoomPinched(_:)))
        self.zoomPinch.delegate = self
        self.previewView.addGestureRecognizer(self.zoomPinch)
        self.dialHold.addTarget(self, action: #selector(self.dialHeld(_:)))
        self.dialHold.minimumPressDuration = 0.3
        self.dialHold.delegate = self
        self.previewView.addGestureRecognizer(self.dialHold)

        let recordTap = UITapGestureRecognizer(target: self, action: #selector(self.recordButtonTapped))
        recordTap.cancelsTouchesInView = false
        self.view.addGestureRecognizer(recordTap)
        // (Held, the tap is not one: it fails as the hold begins.)
        self.sendHold.addTarget(self, action: #selector(self.sendHeld(_:)))
        self.sendHold.minimumPressDuration = 0.3
        self.sendHold.delegate = self
        self.view.addGestureRecognizer(self.sendHold)

        // A foldable bent part of the way open: the circle moves off the fold, into the half it has (and back as it
        // opens flat).
        ScreenFold.observe(self.view) { [weak self] isHalfOpen in
            self?.hingeChanged(isHalfOpen: isHalfOpen)
        }

        self.setupPreviewControls()
        self.setupViewOnce()
        self.setupFlash()
        // What comes into play only later in the recording gets ready once the circle shows the camera: an older phone
        // takes long enough to bring up the cameras alone.
        self.previewView.onFirstLivePicture = { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                guard let self else {
                    return
                }
                // (Already done, when the chat called it as it opened.)
                Self.prepare()
                self.pipeline.prepareMasks()
                DustEffectView.warmUp()
                ViewOnceFire.warmUp()
                TrimDustView.warmUp()
            }
        }
        // Above everything: it becomes the send button later.
        self.view.addSubview(self.recordButton)
        // Asked before the camera takes the sound: is another app playing music? It is paused, unless it was let on
        // last time — either way its control shows.
        self.showsMusic = AVAudioSession.sharedInstance().isOtherAudioPlaying
        self.pipeline.setMusicOn(self.showsMusic && self.musicOn)
        if self.showsMusic {
            self.musicControl.setOn(self.musicOn, animated: false)
            self.musicControl.onToggle = { [weak self] in
                self?.musicPressed()
            }
            self.view.addSubview(self.musicControl)
        }
        // The cameras taken away mid-recording (a call, Siri, the app sent to the background, the camera's media
        // services reset): what was recorded becomes the message, as a stop makes it — the recording can go on
        // from it — instead of the file holding its last frame until the cameras come back.
        // (The source tells of its own session only.)
        self.pipeline.onCaptureInterrupted = { [weak self] in
            self?.captureInterrupted()
        }
        self.pipeline.startCapture()
        // A camera that never shows (the circle left on its stand-in until the app restarts) says so in the log, with
        // what the capture and the preview were doing: an interruption says why on its own, this does for the rest.
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.noLivePictureLogDelay) { [weak self] in
            guard let self, self.view.window != nil, !self.previewView.hasLivePicture else {
                return
            }
            self.pipeline.logNoLivePicture(after: Self.noLivePictureLogDelay, preview: self.previewView.stateDescription)
        }
    }

    /// The XS's cameras show in under a second; three is well past any opening that works.
    private static let noLivePictureLogDelay: Double = 3.0

    private func captureInterrupted() {
        DispatchQueue.main.async { [weak self] in
            guard let self else {
                return
            }
            self.paywallPause?.interrupted()
            self.stopRecording(.cameraInterrupted)
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Once: a screen presented over this one and dismissed must not restart (and orphan) the recording.
        guard !self.didStartRecording else {
            return
        }
        self.didStartRecording = true
        self.lostTakeReporter.startTake()
        self.pipeline.startRecording()
    }

    private var didAnimateIn = false
    /// The record button went down into the timeline's island as its send button (until the recording goes on) — and
    /// "play once" with the stop, over "continue recording".
    private var isButtonInStrip = false
    /// The preview offers "continue recording": the message, as trimmed, has room for more. A message as long as it can be
    /// has no such button, and "play once" is in its place.
    private var offersToContinue = true
    /// "Continue recording" is the real button by now (`handStopOver`), there or not: until then the stop is still on its
    /// way into it, or going.
    private var isStopHandedOver = false
    private var isResumeShown = false
    /// The timeline's glass handing over to the timer's as the recording goes on (a later stop calls it off).
    private var timerHandover = 0
    /// The circle pouring out of the chat's button, while it does (or back into it).
    private var genie: GenieRevealView?
    /// The sent circle on its way into the chat.
    private var flight: CircleFlight?

    /// Gets ready what the screen opens with (the chat calls it once its button records video): its drawing compiled,
    /// the circle's way out of the button, the cameras' last pictures, how the cameras are mounted. Without it the
    /// circle stays empty for seconds on an older phone. Work of its own only once; cheap to call again.
    public static func prepare() {
        GenieRevealView.warmUp()
        CameraLastFrames.load()
        DualRoundVideoWarmUp.start()
        DualCameraSourceFactory.prepare()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The circle's place moved while the screen kept its size — the screen bent, the chat's pane or its input row
        // moved under it — so it glides there. (A new size, the screen turned or resized, is the system's to animate.)
        if let before = self.laidOutCircle, before.size == self.view.bounds.size, before.frame != self.previewFrame, self.isCircleSettled {
            self.layoutGliding(from: before.frame)
        } else {
            self.layoutViews()
        }
        self.updateInterfaceRotation()
        #if DEBUG
        let line = "layout: \(self.view.bounds.size) safe \(self.view.safeAreaInsets) chat \(self.chatAreaFrame) circle \(self.previewFrame) controls \(self.controlsLeft)…\(self.controlsRight)\(self.isColumn ? " column gap \(self.columnGap ?? 0.0) flash \(self.row.flash.minY) play-once \(self.viewOnceFrame.minY) stop \(self.lockPanelCenter.y)" : "") fold \(String(describing: self.fold))"
        if line != self.loggedLayout {
            self.loggedLayout = line
            DebugLog.print(line)
        }
        #endif
        if !self.didAnimateIn {
            self.didAnimateIn = true
            self.animateIn()
        }
    }

    /// The interface's turn from portrait, last told to the cameras.
    private var interfaceRotation: CGFloat?
    #if DEBUG
    private var loggedLayout = ""
    #endif

    /// The cameras' pictures come upright for the screen as it is turned: an iPad, or a foldable's inner screen, held
    /// sideways (a phone stays upright).
    private func updateInterfaceRotation() {
        guard let scene = self.view.window?.windowScene else {
            return
        }
        var rotation: CGFloat
        switch scene.effectiveGeometry.interfaceOrientation {
        case .landscapeRight:
            rotation = -90.0
        case .landscapeLeft:
            rotation = 90.0
        case .portraitUpsideDown:
            rotation = 180.0
        default:
            rotation = 0.0
        }
        // iPhone Duo's inner screen reads upright in portrait with the body held in landscape-left (Telegram's
        // `screenPortraitDeviceOrientation(size:)`, measured with the rotation coordinator): the cameras, fixed in the
        // body, turn by that much more.
        let screen = scene.screen.bounds
        if self.traitCollection.userInterfaceIdiom == .phone, min(screen.width, screen.height) >= 600.0 {
            rotation -= 90.0
            if rotation < -180.0 {
                rotation += 360.0
            }
        }
        guard rotation != self.interfaceRotation else {
            return
        }
        self.interfaceRotation = rotation
        self.pipeline.source.setInterfaceRotation(rotation)
    }

    /// The hinge went half open, or back: the next layout glides the circle off the fold into its half (or back to the
    /// middle), as the screen bends.
    private func hingeChanged(isHalfOpen: Bool) {
        guard isHalfOpen != self.isHalfOpen else {
            return
        }
        self.isHalfOpen = isHalfOpen
        if self.isViewLoaded {
            self.view.setNeedsLayout()
        }
    }

    /// The circle's glide to a new place: a calm spring, a little give at the end.
    private static let glideDuration = 0.5
    private static let glideBounce: CGFloat = 0.16

    /// Where the circle was laid out last, and for what size of screen.
    private var laidOutCircle: (frame: CGRect, size: CGSize)?

    /// The circle is where it is, not on a way of its own (pouring out or back in, flying off, going).
    private var isCircleSettled: Bool {
        return self.didAnimateIn && self.genie == nil && self.flight == nil && self.phase != .finishing && self.phase != .dismissing
    }

    /// Lays the screen out for a circle that has moved from `before`, and glides it there — as one piece with all that
    /// is drawn round it (the bar, its dials: they start scaled and moved onto where it was, and spring back) and with
    /// what rides on it (the music's pill, the reactions' button). The rest goes on the spring it is moving on already —
    /// the chat's, laying itself out anew under the screen as the fold or the list moves — or on the glide's.
    private func layoutGliding(from before: CGRect) {
        let riders: [UIView] = [self.musicControl, self.reactionsButton]
        let ridersBefore = riders.map(\.center)
        UIView.performWithoutAnimation {
            self.layoutCircle()
        }
        if UIView.inheritedAnimationDuration > 0.0 {
            self.layoutViews()
        } else {
            UIView.animate(springDuration: Self.glideDuration, bounce: Self.glideBounce, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.layoutViews()
            }
        }
        let after = self.previewFrame
        guard after.width > 0.0 else {
            return
        }
        let scale = before.width / after.width
        var views: [UIView] = [self.previewView, self.progressArc] + self.dials
        if let playerView = self.playerView {
            views.append(playerView)
        }
        let circleCenter = CGPoint(x: after.midX, y: after.midY)
        let oldCenter = CGPoint(x: before.midX, y: before.midY)
        let resting = views.map(\.transform)
        let ridersAfter = riders.map(\.center)
        UIView.performWithoutAnimation {
            for view in views {
                // A point q of the new layout is drawn at old + scale·(q − new): about the view's own centre c, that is
                // scale·(q − c) + (old + scale·(c − new) − c) — after whatever turn it has of its own.
                let center = view.center
                let glide = CGAffineTransform(a: scale, b: 0.0, c: 0.0, d: scale, tx: oldCenter.x + scale * (center.x - circleCenter.x) - center.x, ty: oldCenter.y + scale * (center.y - circleCenter.y) - center.y)
                view.transform = view.transform.concatenating(glide)
            }
            for (view, center) in zip(riders, ridersBefore) {
                view.center = center
            }
        }
        UIView.animate(springDuration: Self.glideDuration, bounce: Self.glideBounce, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            for (view, transform) in zip(views, resting) {
                view.transform = transform
            }
            for (view, center) in zip(riders, ridersAfter) {
                view.center = center
            }
        }
    }

    // MARK: Layout (Figma "Dual Video", 402 × 874)

    /// Wider than any phone (an iPad, a foldable's inner screen): the circle may be bigger, and it is in the middle of
    /// the chat's pane (not 40 % down it, as on a phone).
    private var isWide: Bool {
        return self.view.bounds.width > 500.0
    }

    /// The chat's input row (attach · field · video button, 40 pt high), which every control at the bottom is laid out
    /// from: the host's, as its chat lays it out (Telegram: `VideoMessageCameraScreen`'s `inputPanelFrame`) — on a
    /// phone the Figma's, 34 pt from the edges and from the bottom (or the safe area, if taller). The recording's bar
    /// takes the place of the field and the attach button, as wide as they are, on any screen.
    public var inputRow: CGRect? {
        didSet {
            if self.isViewLoaded, self.inputRow != oldValue {
                self.view.setNeedsLayout()
            }
        }
    }

    /// The chat's pane (this view's coordinates), which the circle is in the middle of: on a wide screen beside the chat
    /// list (which the screen's blur covers too); without one, the whole screen.
    public var chatArea: CGRect? {
        didSet {
            if self.isViewLoaded, self.chatArea != oldValue {
                self.view.setNeedsLayout()
            }
        }
    }

    /// The camera's buttons stand in a column over "play once" over the stop, at the input row's right end over the
    /// record button, not in a row over the bar — reaching no higher than this (this view's coordinates; nil: the row).
    /// The host's choice for a screen whose row ends in a side strip with its status corner over it, as iPhone Duo's:
    /// the cover screen, and the inner one held wide ("на дуо кружки справа по вертикали выстроить", "А на закрытом не
    /// помещаются? вертикально"), 8 pt under the corner's block. The column closes up to fit there (its gaps down to
    /// 8 pt); if it can't, the row stays. The circle gets the height the row took, the buttons are under the right
    /// thumb, and at the stop they go into "play once" under them ("Давай лучше они все в самоуничтожение") and come
    /// back out of it.
    public var controlColumnTop: CGFloat? {
        didSet {
            if self.isViewLoaded, self.controlColumnTop != oldValue {
                self.view.setNeedsLayout()
            }
        }
    }

    /// The least gap the column closes up to, to fit under `controlColumnTop`.
    private static let leastColumnGap: CGFloat = 8.0

    /// The column's gap: the row's, or closed up to fit under `controlColumnTop` — nil: no column (none asked for, or no
    /// room for one). Over the stop: "play once", the shapes (if shown), Dual (if shown), Flip and the flash.
    private var columnGap: CGFloat? {
        guard let top = self.controlColumnTop else {
            return nil
        }
        let side = CameraButtonsPanelView.side
        let count: CGFloat = 1.0 + self.rowSlots
        let stopTop = self.lockPanelCenter.y - RecordingLockPanelView.lockedHeight / 2.0
        let gap = min(Self.rowGap, floor((stopTop - top - count * side) / count * 2.0) / 2.0)
        return gap >= Self.leastColumnGap ? gap : nil
    }

    /// The row's places before the stop: the flash, Flip, Dual and the shapes — those there are (`updateAbsentFeatures`).
    private var rowSlots: CGFloat {
        return 2.0 + (self.cameraButtons.dualButton.isHidden ? 0.0 : 1.0) + (self.shapePicker.isHidden ? 0.0 : 1.0)
    }

    /// The camera's buttons are in a column now (`controlColumnTop`).
    private var isColumn: Bool {
        return self.columnGap != nil
    }

    private var inputRowFrame: CGRect {
        if let inputRow = self.inputRow {
            return inputRow
        }
        let bounds = self.view.bounds
        let insets = self.view.safeAreaInsets
        let bottom = bounds.height - max(34.0, insets.bottom)
        return CGRect(x: 34.0 + insets.left, y: bottom - 40.0, width: bounds.width - 68.0 - insets.left - insets.right, height: 40.0)
    }

    private var chatAreaFrame: CGRect {
        return self.chatArea ?? self.view.bounds
    }

    /// The controls' left edge: the input row's (on any screen).
    private var controlsLeft: CGFloat {
        return self.inputRowFrame.minX
    }

    private var controlsRight: CGFloat {
        return self.inputRowFrame.maxX
    }

    private typealias Fold = ScreenFold

    /// How far the circle keeps from a fold.
    private static let foldClearance: CGFloat = 20.0
    /// The device's hinge is part of the way open, not yet near flat (`ScreenFold.observe`).
    private var isHalfOpen = false

    /// The circle's sides: the chat's pane 16 pt in, clear of the sides' safe areas, and 16 pt from a side strip, as
    /// lists keep (`stripMargins`: beside the strip only the safe area, the circle touched it, 16 pt from the other
    /// edge). Without a strip the margins are 0, and this is what it was.
    static func circleSides(width: CGFloat, chatArea: CGRect, safeInsets: UIEdgeInsets, stripMargins: (left: CGFloat, right: CGFloat)) -> (minX: CGFloat, maxX: CGFloat) {
        let minX = max(chatArea.minX + 16.0, safeInsets.left, stripMargins.left)
        let maxX = min(chatArea.maxX - 16.0, width - safeInsets.right, width - stripMargins.right)
        return (minX, maxX)
    }

    /// Where this view's screen bends, while the hinge is half open.
    private var fold: Fold? {
        return ScreenFold.line(in: self.view, isHalfOpen: self.isHalfOpen)
    }

    /// Across the screen, the circle's place (and its pill's, over it): the chat's pane, 16 pt in from its sides and
    /// clear of the sides' safe areas (a foldable's outer screen has its camera and the status bar down its right side,
    /// 84 pt, not across the top) — on a screen bent like a book, only the page the chat's controls are on (beside the
    /// list's).
    private var circleBand: (minX: CGFloat, maxX: CGFloat) {
        let sides = Self.circleSides(width: self.view.bounds.width, chatArea: self.chatAreaFrame, safeInsets: self.view.safeAreaInsets, stripMargins: self.stripMargins)
        var minX = sides.minX
        var maxX = sides.maxX
        if case let .vertical(x)? = self.fold {
            if self.inputRowFrame.midX > x {
                minX = max(minX, x + Self.foldClearance)
            } else {
                maxX = min(maxX, x - Self.foldClearance)
            }
        }
        if self.isColumn {
            // (Clear of the column of buttons as of a fold: a heart's lobes bulge past the circle's square.)
            maxX = min(maxX, self.lockPanelCenter.x - CameraButtonsPanelView.side / 2.0 - Self.foldClearance)
        }
        return (minX, max(minX, maxX))
    }

    /// The music's pill: at the top, over the circle (on a phone, in the middle, under the Dynamic Island).
    private var musicCenter: CGPoint {
        return CGPoint(x: self.previewFrame.midX, y: self.musicCenterY)
    }

    private var musicCenterY: CGFloat {
        return self.view.safeAreaInsets.top + 10.0 + MusicControlView.size.height / 2.0
    }

    /// The circle: placed as VideoMessageCameraScreen places it on phones (at most 370 pt, 40 % down the screen); on a
    /// big screen up to 420, in the middle of the chat's pane over its controls. Always clear of what is round it — the
    /// music's pill over it, the controls under it (a short screen, such as a foldable's outer one, gets a smaller
    /// circle) and a fold: on a half-open screen it is in the middle of the half over the fold (standing like a laptop)
    /// or of the chat's page (held like a book, the list has the other one). With the buttons in a column, clear of it
    /// as of a fold, and over "play once" beside the stop.
    private var previewFrame: CGRect {
        let bounds = self.view.bounds
        var top = self.view.safeAreaInsets.top + 24.0
        if self.showsMusic {
            top = max(top, self.musicCenterY + MusicControlView.size.height / 2.0 + 16.0)
        }
        // Over the controls: "play once" over the stop is the highest of them — with the buttons in a column beside it,
        // the bar, the progress under the circle clear of it too.
        let controlsTop: CGFloat
        if self.isColumn {
            controlsTop = self.timerPanelFrame.minY - RecordingProgressArcView.gap - RecordingProgressArcView.lineWidth
        } else {
            controlsTop = self.lockPanelCenter.y - RecordingLockPanelView.lockedHeight * 1.5 - Self.rowGap
        }
        let band = self.circleBand
        var room = CGRect(x: band.minX, y: top, width: band.maxX - band.minX, height: controlsTop - 16.0 - top)
        let fold = self.fold
        if case let .horizontal(y)? = fold {
            // (The progress bar under it, too.)
            let below = RecordingProgressArcView.gap + RecordingProgressArcView.lineWidth + Self.foldClearance
            room.size.height = min(room.height, y - below - room.minY)
        }
        let side = floor(max(120.0, min(self.isWide ? 420.0 : 370.0, room.width, room.height)))
        var x = floor(room.midX - side / 2.0)
        if self.isColumn {
            // In the middle of the chat's pane where that is clear of the column; else as near to it as it can be.
            x = floor(min(max(self.chatAreaFrame.midX - side / 2.0, room.minX), room.maxX - side))
        }
        if fold != nil || self.isWide {
            return CGRect(x: x, y: floor(room.midY - side / 2.0), width: side, height: side)
        }
        // 40 % down the screen (VideoMessageCameraScreen's formula on phones), within its room.
        let y = min(max(room.minY, floor(bounds.height * 0.4 - side / 2.0)), max(room.minY, room.maxY - side))
        return CGRect(x: x, y: y, width: side, height: side)
    }

    /// Bottom of the controls row: the chat's input row's (on a phone 34 pt above the screen's bottom edge, as in Figma:
    /// 26 + 8 padding, or the safe area if it is taller).
    private var barBottom: CGFloat {
        return self.inputRowFrame.maxY
    }

    private var recordButtonCenter: CGPoint {
        return CGPoint(x: self.controlsRight - 20.0, y: self.barBottom - 20.0)
    }

    private var timerPanelFrame: CGRect {
        return CGRect(x: self.controlsLeft, y: self.barBottom - 40.0, width: self.recordButtonCenter.x - 20.0 - 6.0 - self.controlsLeft, height: 40.0)
    }

    private struct RowFrames {
        var flash: CGRect
        var flip: CGRect
        var dual: CGRect
        var shapes: CGRect
    }

    /// The gap between the big islands while recording: along the row of five (it comes out at this, from the margin to
    /// the stop), and from the stop up to "play once".
    private static let rowGap: CGFloat = 20.0

    /// How wide the open shapes' island wants to be: as on a phone, where it gets this pushing the buttons on its left
    /// out (four shapes, their buttons a little apart).
    private static let shapesIslandRoom: CGFloat = 184.0

    /// The row over the bar, left to right: the flash, Flip, Dual (if shown), the shapes and the stop (the lock) — all as
    /// big as the stop, with the same gap between each two, from the left margin to the stop (on a big screen too: the
    /// row is as wide as the chat's input row, whose bar it is over). Open, the shapes' island closes the buttons on its
    /// left up at the margin and takes the room they leave, up to its right end where it was; the stop holds its place.
    /// Short of room there (a phone's row), it pushes them over, together and as they are, only part of the way out:
    /// the nearest one stays in sight, the next one's middle on the screen's left edge (half of it out past it), any
    /// further one out of sight. Where the chat's pane doesn't reach the screen's edge (a fold, the list beyond it), only
    /// up to the pane's. (With the buttons in a column, the column: `columnFrames`.)
    private func rowFrames(shapesOpen: Bool) -> RowFrames {
        if self.isColumn {
            return self.columnFrames(shapesOpen: shapesOpen)
        }
        let side = CameraButtonsPanelView.side
        let left = self.controlsLeft
        let right = self.lockPanelCenter.x - side / 2.0
        let midY = self.lockPanelCenter.y
        let count: CGFloat = self.cameraButtons.dualButton.isHidden ? 2.0 : 3.0
        let slots = self.rowSlots
        let closedGap = (right - left - slots * side) / slots
        // (Hidden: in the last button's place.)
        let shapes = CGRect(x: left + (slots - 1.0) * (side + closedGap), y: midY - side / 2.0, width: side, height: side)
        // Open: at most the five-island row's gap (a wider one, without Dual, closes up to it).
        let gap = shapesOpen ? min(closedGap, Self.rowGap) : closedGap
        var first = left
        if shapesOpen, shapes.maxX - left - count * (side + gap) < Self.shapesIslandRoom {
            let edge = self.chatAreaFrame.minX
            first = edge <= self.view.bounds.minX + 0.5 ? edge - side / 2.0 - (count - 2.0) * (side + gap) : edge + 8.0
        }
        let place = { (index: CGFloat) -> CGRect in
            return CGRect(x: first + index * (side + gap), y: midY - side / 2.0, width: side, height: side)
        }
        let flip = place(1.0)
        let nearest = place(count - 1.0)
        return RowFrames(
            flash: place(0.0),
            flip: flip,
            // (Hidden: in Flip's place.)
            dual: count > 2.0 ? place(2.0) : flip,
            shapes: shapesOpen ? CGRect(x: nearest.maxX + gap, y: shapes.minY, width: shapes.maxX - nearest.maxX - gap, height: side) : shapes
        )
    }

    /// The column's top margin (`controlColumnTop`): nothing in it goes higher — the buttons the open shapes' island
    /// pushes up, the flash's island stretching up into its level.
    private var columnMargin: CGFloat {
        return self.controlColumnTop ?? self.view.safeAreaInsets.top + 8.0
    }

    /// The least gap between the buttons the open shapes' island pushes up in a column, closing them up to keep them
    /// under the margin.
    private static let squeezedGap: CGFloat = 12.0

    /// The column (`controlColumnTop`), bottom to top over "play once" over the stop: the shapes, Dual (if shown), Flip
    /// and the flash — the row stood up on end at the stop, with the column's gap ("play once" over the stop as beside a
    /// row; the flash at the top). They go into "play once" at a stop: nothing is between it and them. Open, the shapes'
    /// island runs up from its bottom, as long as on a phone (184 pt), and the buttons over it go up before it, keeping
    /// the gap — closing up, down to 12 pt apart, and the island shorter, down to what its shapes need, to stay under the
    /// margin. With no room for that either (the strip under a status corner), it opens over the buttons nearest it
    /// instead, as many as it needs, up to the gap under the next one: they stay where they are and go under it while it
    /// is open (`coveredButtons`).
    private func columnFrames(shapesOpen: Bool) -> RowFrames {
        let side = CameraButtonsPanelView.side
        let gap = self.columnGap ?? Self.rowGap
        let x = self.lockPanelCenter.x - side / 2.0
        let playOnce = self.viewOnceFrame(recording: true)
        let shapes = CGRect(x: x, y: playOnce.minY - gap - side, width: side, height: side)
        let count: CGFloat = self.cameraButtons.dualButton.isHidden ? 2.0 : 3.0
        let slots = self.rowSlots
        // Closed, the buttons a step apart over the shapes (index 0, the flash, at the top) — or from their place, with
        // no shapes there.
        let closed = { (index: CGFloat) -> CGRect in
            return CGRect(x: x, y: shapes.minY - (slots - 1.0 - index) * (side + gap), width: side, height: side)
        }
        var islandTop = shapes.minY
        var place = closed
        if shapesOpen {
            let margin = self.columnMargin
            // (What there is under the margin for the island and the gaps over it.)
            let room = shapes.maxY - margin - count * side
            let island = max(ShapePickerView.minimumLength, min(Self.shapesIslandRoom, room - count * Self.squeezedGap))
            let gapAbove = min(gap, max(Self.squeezedGap, (room - island) / count))
            if shapes.maxY - island - count * (side + gapAbove) >= margin - 0.5 {
                islandTop = shapes.maxY - island
                place = { index in
                    return CGRect(x: x, y: islandTop - gapAbove - side - (count - 1.0 - index) * (side + gapAbove), width: side, height: side)
                }
            } else {
                // Over the nearest ones, up to the gap under the first one it leaves, once it has room for its shapes.
                islandTop = max(margin, shapes.maxY - Self.shapesIslandRoom)
                var index = count - 1.0
                while index >= 0.0 {
                    let top = closed(index).maxY + gap
                    if shapes.maxY - top >= ShapePickerView.minimumLength {
                        islandTop = top
                        break
                    }
                    index -= 1.0
                }
            }
        }
        let flip = place(1.0)
        return RowFrames(
            flash: place(0.0),
            flip: flip,
            // (Hidden: in Flip's place.)
            dual: count > 2.0 ? place(2.0) : flip,
            shapes: CGRect(x: x, y: islandTop, width: side, height: shapes.maxY - islandTop)
        )
    }

    /// The row as it is now: the shapes' island open or not.
    private var row: RowFrames {
        return self.rowFrames(shapesOpen: self.shapePicker.isExpanded)
    }

    /// Flip and Dual's view: the row's band from the left margin to the stop (the column's, from the screen's top down to
    /// the stop). It stays put; they move in it, and only they take touches there.
    private var cameraButtonsFrame: CGRect {
        let side = CameraButtonsPanelView.side
        let lock = self.lockPanelCenter
        if self.isColumn {
            let top = self.view.bounds.minY
            return CGRect(x: lock.x - side / 2.0, y: top, width: side, height: lock.y - side / 2.0 - top)
        }
        return CGRect(x: self.controlsLeft, y: lock.y - side / 2.0, width: lock.x - side / 2.0 - self.controlsLeft, height: side)
    }

    /// The flash: first in the row, left of Flip.
    private var flashFrame: CGRect {
        return self.row.flash
    }

    /// At the top of a column with no room over it for its level (under a status corner), the flash's island stretches
    /// down instead, over the buttons under it (`coveredButtons`), its bolt staying at its top, where the button is.
    private var flashStretchesDown: Bool {
        return self.isColumn && self.flashFrame.maxY - self.columnMargin < FlashLevelFill.height
    }

    /// The flash's island as it is: round, or stretched up from its bottom into its level while held (and giving a little
    /// further after a finger pulling past an end) — or down from its top (`flashStretchesDown`).
    private var flashIslandFrame: CGRect {
        let island = self.flashFrame
        guard self.flashLevelFill != nil else {
            return island
        }
        let height = FlashLevelFill.height + abs(self.flashStretch)
        if self.flashStretchesDown {
            let top = island.minY - max(self.flashStretch, 0.0)
            return CGRect(x: island.minX, y: top, width: island.width, height: height)
        }
        let bottom = island.maxY + max(-self.flashStretch, 0.0)
        return CGRect(x: island.minX, y: bottom - height, width: island.width, height: height)
    }

    private var lockPanelCenter: CGPoint {
        return CGPoint(x: Self.stopCenterX(inputRow: self.inputRowFrame), y: self.barBottom - 117.0)
    }

    /// The stop's middle across (and so "play once"'s over it, and the column's): its right edge on the input row's, as
    /// the flash's left edge is on the left one — the same inset each side, as the preview's trash and "continue
    /// recording" keep. (Over the record button's middle, 20 pt in, the 52 pt stop reached 6 pt further out than the
    /// flash: 2 pt from an iPhone 16e's edge against 8.)
    static func stopCenterX(inputRow: CGRect) -> CGFloat {
        return inputRow.maxX - RecordingLockPanelView.width / 2.0
    }

    /// The lock pill's size for where the slide up is (`RecordingLockPanelView.preferredHeight`): a circle in line with
    /// the row at the start, stretching into the capsule as the finger slides up, the stop's circle once locked. Around
    /// its middle (`lockPanelCenter`), which the slide lifts by its transform.
    private func sizeLockPanel() {
        self.lockPanel.bounds = CGRect(x: 0.0, y: 0.0, width: RecordingLockPanelView.width, height: self.lockPanel.preferredHeight)
    }

    private var trashFrame: CGRect {
        return CGRect(x: self.controlsLeft, y: self.barBottom - 40.0, width: 40.0, height: 40.0)
    }

    /// Figma: from the trash (8pt gap) to the right margin; the send button sits on its right end.
    private var timelineFrame: CGRect {
        let minX = self.trashFrame.maxX + 8.0
        return CGRect(x: minX, y: self.barBottom - 40.0, width: self.controlsRight - minX, height: 40.0)
    }

    private var sendButtonCenter: CGPoint {
        let frame = self.timelineFrame
        return CGPoint(x: frame.maxX - 5.0 - 17.0, y: frame.midY)
    }

    private var resumeButtonFrame: CGRect {
        return CGRect(x: self.controlsRight - 40.0, y: self.barBottom - 40.0 - 16.0 - 40.0, width: 40.0, height: 40.0)
    }

    /// "Play once": while recording as big as the stop (52 pt) and the row's gap over it ("отступ от стопа до 1 … как и
    /// между горизонтальных", while they are big); in the preview as big as "continue recording" (40 pt), 16 pt over
    /// it, as that one is over the send button's island — or in its place, when the message has no room for more
    /// (`offersToContinue`). (The same glass as its neighbour's at its size: smaller, it
    /// looked lighter than the stop beside it.) In a column, the column's gap over the stop, the other buttons over it:
    /// they go into it at a stop.
    private var viewOnceFrame: CGRect {
        return self.viewOnceFrame(recording: !self.isButtonInStrip)
    }

    /// (Where it is while recording, or in the preview.)
    private func viewOnceFrame(recording: Bool) -> CGRect {
        if !recording {
            return Self.previewViewOnceFrame(resume: self.resumeButtonFrame, offersToContinue: self.offersToContinue)
        }
        let lock = self.lockPanelCenter
        let side = RecordingLockPanelView.lockedHeight
        let gap = self.columnGap ?? Self.rowGap
        return CGRect(x: lock.x - side / 2.0, y: lock.y - side / 2.0 - gap - side, width: side, height: side)
    }

    static func previewViewOnceFrame(resume: CGRect, offersToContinue: Bool) -> CGRect {
        return offersToContinue ? resume.offsetBy(dx: 0.0, dy: -16.0 - resume.height) : resume
    }

    /// Bounds and centre (never frame: it gets transforms), the glyph in its middle — inside an animation block, it rides
    /// there with the spring.
    private func layoutViewOnce() {
        let frame = self.viewOnceFrame
        self.viewOnceButton.bounds = CGRect(origin: .zero, size: frame.size)
        self.viewOnceButton.center = CGPoint(x: frame.midX, y: frame.midY)
        self.viewOnceIcon.bounds = CGRect(origin: .zero, size: ViewOnceIconView.size)
        self.viewOnceIcon.center = CGPoint(x: frame.width / 2.0, y: frame.height / 2.0)
        self.viewOnceFire?.layout(island: frame.size)
    }

    /// The circle and what is drawn round it and rides on it (the bar, the dials, the reactions' button, the music's pill
    /// over it) — not while the screen goes (they are on their way then).
    private func layoutCircle() {
        if self.showsMusic {
            // At the top, over the circle (under the Dynamic Island on a phone).
            let size = MusicControlView.size
            self.musicControl.bounds = CGRect(origin: .zero, size: size)
            self.musicControl.center = self.musicCenter
        }
        guard self.phase != .dismissing else {
            return
        }
        let frame = self.previewFrame
        self.progressArc.frame = self.view.bounds
        self.progressArc.layout(around: frame)
        for dial in self.dials {
            dial.frame = self.view.bounds
            dial.circleFrame = frame
        }
        self.reactionsButton.bounds = CGRect(x: 0.0, y: 0.0, width: 38.0, height: 38.0)
        self.reactionsButton.center = self.reactionsButtonCenter
        // The preview and the player are the whole picture: the circle and the margin around it where shapes bulge
        // past it.
        let canvas = DualRoundVideoLayout.canvas(around: frame)
        self.previewView.bounds = CGRect(origin: .zero, size: canvas.size)
        self.previewView.center = CGPoint(x: frame.midX, y: frame.midY)
        // (Not while the send menu has it: it is laid out there.)
        if let playerView = self.playerView, !(self.circleLoan?.isOut ?? false) {
            playerView.bounds = CGRect(origin: .zero, size: canvas.size)
            playerView.center = self.previewView.center
        }
        self.laidOutCircle = (frame, self.view.bounds.size)
    }

    private func layoutViews() {
        self.backgroundView.frame = self.view.bounds
        self.layoutCircle()

        if self.phase != .dismissing {
            let isColumn = self.isColumn
            if self.shapePicker.isVertical != isColumn {
                // The screen turned the row into the column, or back: the island starts closed there, and a hint
                // pointing at where a button was goes.
                self.shapePicker.setExpanded(false, animated: false)
                self.shapePicker.isVertical = isColumn
                self.dismissTooltip()
            }
            // The shapes: in the row, after the camera buttons (open, the row makes room round them) — or in the column.
            let shapes = self.row.shapes
            self.shapePicker.bounds = CGRect(origin: .zero, size: shapes.size)
            self.shapePicker.center = CGPoint(x: shapes.midX, y: shapes.midY)
        }

        self.recordButton.bounds = CGRect(x: 0.0, y: 0.0, width: 40.0, height: 40.0)
        self.recordButton.center = self.isButtonInStrip ? self.sendButtonCenter : self.recordButtonCenter
        self.timerPanel.cancelAnchorX = self.chatAreaFrame.midX

        // Recording controls keep their slots only while recording; afterwards they are morphing.
        if self.phase == .recording || self.phase == .locked || self.phase == .finishing {
            // (Finishing, the timer's glass is on its way into the timeline's place already.)
            if self.phase != .finishing {
                self.timerPanel.frame = self.timerPanelFrame
            }
            let cameraFrame = self.cameraButtonsFrame
            self.cameraButtons.bounds = CGRect(origin: .zero, size: cameraFrame.size)
            self.cameraButtons.center = CGPoint(x: cameraFrame.midX, y: cameraFrame.midY)
            let row = self.row
            self.cameraButtons.place(self.cameraButtons.flipButton, at: row.flip.offsetBy(dx: -cameraFrame.minX, dy: -cameraFrame.minY))
            if !self.cameraButtons.dualButton.isHidden {
                self.cameraButtons.place(self.cameraButtons.dualButton, at: row.dual.offsetBy(dx: -cameraFrame.minX, dy: -cameraFrame.minY))
            }
            // (Finishing, the stop is on its way into "continue recording"'s place already.)
            if self.phase != .finishing {
                self.sizeLockPanel()
                self.lockPanel.center = self.lockPanelCenter
            }
            // (Turned from a row into the column or back with an island open: what it is over now.)
            self.updateCoveredButtons(animated: false)
        }

        // Bounds + center (never frame): these views get transforms while they animate. (The trash's icon is in
        // its glass.) Going, it is on its own way (home to the chat's attach button, on a wide screen).
        if self.phase != .dismissing {
            let trashFrame = self.trashFrame
            self.trashBackground.bounds = CGRect(origin: .zero, size: trashFrame.size)
            self.trashBackground.center = CGPoint(x: trashFrame.midX, y: trashFrame.midY)
            self.trashButton.bounds = CGRect(origin: .zero, size: trashFrame.size)
            self.trashButton.center = CGPoint(x: trashFrame.width / 2.0, y: trashFrame.height / 2.0)
        }
        let timelineFrame = self.timelineFrame
        self.timeline.bounds = CGRect(origin: .zero, size: timelineFrame.size)
        self.timeline.center = CGPoint(x: timelineFrame.midX, y: timelineFrame.midY)
        let resumeFrame = self.resumeButtonFrame
        self.resumeButton.bounds = CGRect(origin: .zero, size: resumeFrame.size)
        self.resumeButton.center = CGPoint(x: resumeFrame.midX, y: resumeFrame.midY)
        self.layoutViewOnce()
        let flashFrame = self.flashIslandFrame
        self.flashButton.bounds = CGRect(origin: .zero, size: flashFrame.size)
        self.flashButton.center = CGPoint(x: flashFrame.midX, y: flashFrame.midY)
        self.frontLight.frame = self.view.bounds
        self.frontLight.circle = self.previewFrame
        self.layoutTooltip()
    }

    // MARK: Appearance

    private func setBackgroundBlurred(_ blurred: Bool, duration: Double, delay: Double = 0.0) {
        self.backgroundAnimator?.stopAnimation(true)
        if !blurred {
            // The chat is live again before the blur starts to clear.
            self.isBackgroundBlurIn = false
            self.updateChatStandsStill()
        }
        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: 1.0) {
            // (It follows the theme, also when that changes while it is up.)
            self.backgroundView.effect = blurred ? UIBlurEffect(style: .systemThinMaterial) : nil
        }
        animator.isInterruptible = true
        if blurred {
            // (A stopped animator calls no completion.)
            animator.addCompletion { [weak self, weak animator] position in
                guard let self, let animator, position == .end, self.backgroundAnimator === animator else {
                    return
                }
                self.isBackgroundBlurIn = true
                self.updateChatStandsStill()
            }
        }
        animator.startAnimation(afterDelay: delay)
        self.backgroundAnimator = animator
    }

    /// The blur is all the way in (`setBackgroundBlurred`): nothing of the chat shows but through it.
    private var isBackgroundBlurIn = false
    /// A sent message is about to fly into the chat: it is seen again from now on.
    private var isLettingChatGo = false
    /// The app is not active (`appWillResignActive`).
    private var isAppAway = false
    /// `DualVideoMessageChatStandIn.holdsChat` says so; `chatStandsStill` once it has said so for the settle delay.
    private var holdsChat = false
    private var holdsChatGeneration = 0
    private var chatStandsStill = false

    /// The chat stands still (`onChatStandsStill`) a moment after the screen can hold it, so that what the chat was
    /// doing as it got covered (its button's lock, which comes after the screen's) is over in the picture; it is live
    /// again at once when the screen cannot.
    private func updateChatStandsStill() {
        let holds = DualVideoMessageChatStandIn.holdsChat(
            blurIn: self.isBackgroundBlurIn,
            pressHeld: self.phase == .recording,
            leaving: self.isLettingChatGo || self.isAppAway || self.phase == .dismissing || self.isReleased
        )
        guard holds != self.holdsChat else {
            return
        }
        self.holdsChat = holds
        self.holdsChatGeneration += 1
        if holds {
            let generation = self.holdsChatGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + DualVideoMessageChatStandIn.settleDelay) { [weak self] in
                guard let self, self.holdsChatGeneration == generation, self.holdsChat, !self.chatStandsStill else {
                    return
                }
                self.chatStandsStill = true
                self.onChatStandsStill?(true)
            }
        } else if self.chatStandsStill {
            self.chatStandsStill = false
            self.onChatStandsStill?(false)
        }
    }

    /// A sent message flies into the chat: the chat is live from now on.
    private func letChatGo() {
        self.isLettingChatGo = true
        self.updateChatStandsStill()
    }

    private func animateIn() {
        // A soft push as the circle comes out (a light tick as it lands, with the progress).
        self.softFeedback.impactOccurred(intensity: 0.5)
        // The circle pours out of the chat's video button like a window out of the Dock on a Mac.
        if let genie = GenieRevealView.make(canvas: self.previewView.frame, mouth: self.sourceRect, renderCanvas: { [weak self] texture, commandBuffer, time in
            self?.previewView.renderFrame(to: texture, commandBuffer: commandBuffer, at: time)
        }) {
            #if DEBUG
            DebugLog.print("the circle pours out of the button")
            #endif
            genie.frame = self.view.bounds
            self.view.insertSubview(genie, aboveSubview: self.previewView)
            genie.layoutIfNeeded()
            self.previewView.alpha = 0.0
            self.genie = genie
            // The progress is drawn out once the circle is all but in place (as it settles).
            genie.onLanded = { [weak self] in
                self?.revealProgressArc()
            }
            genie.run { [weak self, weak genie] in
                self?.previewView.alpha = 1.0
                genie?.removeFromSuperview()
                if let self, self.genie === genie {
                    self.genie = nil
                }
                self?.revealProgressArc()
            }
        } else {
            // (Its shader not compiled yet:) the circle grows out of the button, with a touch of bounce.
            #if DEBUG
            DebugLog.print("the circle grows (its shader isn't ready)")
            #endif
            let target = self.previewView.center
            let startScale = max(0.05, self.sourceRect.width / self.previewFrame.width)
            self.previewView.center = CGPoint(x: self.sourceRect.midX, y: self.sourceRect.midY)
            self.previewView.transform = CGAffineTransform(scaleX: startScale, y: startScale)
            self.previewView.alpha = 0.0
            UIView.animate(withDuration: 0.1, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.previewView.alpha = 1.0
            }
            UIView.animate(springDuration: 0.36, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.previewView.center = target
                self.previewView.transform = .identity
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) { [weak self] in
                self?.revealProgressArc()
            }
        }
        self.setBackgroundBlurred(true, duration: 0.4)

        // The blue button blooms right under the finger, out of the chat's button (its size), in step with the circle
        // coming out of it.
        self.recordButton.transform = CGAffineTransform(scaleX: 0.44, y: 0.44)
        self.recordButton.alpha = 0.0
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.recordButton.alpha = 1.0
        }
        UIView.animate(springDuration: GenieRevealView.revealDuration, bounce: 0.06, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.recordButton.transform = .identity
        }
        self.recordButton.startBreathing()

        // Glass panels materialize in a short cascade, drifting into place.
        let panels: [(UIView, (Bool) -> Void, CGPoint, Double)] = [
            (self.timerPanel, { [timerPanel] in timerPanel.background.setMaterialized($0) }, CGPoint(x: 24.0, y: 0.0), 0.0),
            (self.cameraButtons, { [cameraButtons] in cameraButtons.setMaterialized($0) }, CGPoint(x: 0.0, y: 10.0), 0.03),
            (self.flashButton, { [flashButton] in flashButton.glass.setMaterialized($0) }, CGPoint(x: 0.0, y: 12.0), 0.04),
            (self.lockPanel, { [lockPanel] in lockPanel.background.setMaterialized($0) }, CGPoint(x: 0.0, y: 14.0), 0.05)
        ]
        for (view, materialize, offset, delay) in panels {
            view.alpha = 0.0
            materialize(false)
            view.transform = CGAffineTransform(translationX: offset.x, y: offset.y).scaledBy(x: 0.92, y: 0.92)
            let appear = {
                UIView.animate(springDuration: 0.4, bounce: 0.08, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                    view.alpha = 1.0
                    view.transform = .identity
                    materialize(true)
                }
            }
            // (Its delay waited out, not given to the animation: a glass effect set in a delayed animation is applied at
            // once, and the panel would only fade in instead of materializing.)
            guard delay > 0.0 else {
                appear()
                continue
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.phase == .recording || self.phase == .locked else {
                    return
                }
                appear()
            }
        }

        self.shapePicker.animateIn(delay: 0.05)
        // "Play once" with them, over the stop — held or locked ("самоуничтожение пусть появляется вместе со всеми, а не
        // с задержкой": it used to wait for the lock).
        self.showViewOnceIsland(delay: 0.05)
        if self.showsMusic {
            self.musicControl.alpha = 0.0
            self.musicControl.transform = CGAffineTransform(translationX: 0.0, y: -10.0).scaledBy(x: 0.9, y: 0.9)
            UIView.animate(springDuration: 0.4, bounce: 0.12, initialSpringVelocity: 0.0, delay: 0.15, options: Self.interactive) {
                self.musicControl.alpha = 1.0
                self.musicControl.transform = .identity
            }
        }
        // The progress under the circle waits for the circle to be in place (`revealProgressArc`).
        self.progressArc.alpha = 0.0

        if self.features.dual != .absent {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
                self?.showTooltip()
            }
        }
    }

    /// The circle has landed: the progress under it is drawn out from its middle to both ends, in the outline the
    /// circle has (never while the circle is still on its way, in a shape it doesn't have yet).
    private func revealProgressArc() {
        // (Stopped before it landed: the preview still has it.)
        guard self.phase != .dismissing, self.progressArc.alpha < 0.01 else {
            return
        }
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.progressArc.alpha = 1.0
        }
        self.progressArc.reveal()
        self.selectionFeedback.impactOccurred(intensity: 0.35)
    }

    /// The Dual hint shows once per launch of the app.
    private static var didShowDualTooltip = false

    private func showTooltip() {
        // (Not while the shapes' island is open: Dual is out past the screen's edge then.)
        guard !self.state.isDualEnabled, !Self.didShowDualTooltip, !self.shapePicker.isExpanded, self.phase == .recording || self.phase == .locked else {
            return
        }
        Self.didShowDualTooltip = true
        guard self.isColumn else {
            // (Centred over Dual: nothing else is over the row.)
            self.showTooltip(text: self.strings.dualCameraMode, badge: self.strings.newBadge, tip: { [unowned self] in
                return self.cameraButtons.convert(CGPoint(x: self.cameraButtons.dualButtonCenter.x, y: -3.0), to: self.view)
            }, leftEdge: nil)
            return
        }
        // (In the column, on its left: Flip is right over it.)
        self.showTooltip(text: self.strings.dualCameraMode, badge: self.strings.newBadge, tip: { [unowned self] in
            let center = self.cameraButtons.dualButtonCenter
            return self.cameraButtons.convert(CGPoint(x: center.x - CameraButtonsPanelView.side / 2.0 - 3.0, y: center.y), to: self.view)
        }, leftEdge: nil, pointingRight: true)
    }

    /// A hint whose notch points at `tip` (in this view); the bubble starts at `leftEdge`, or is centred on it — or,
    /// `pointingRight`, is on its left, level with it.
    private func showTooltip(text: String, badge: String?, tip: @escaping () -> CGPoint, leftEdge: CGFloat?, pointingRight: Bool = false) {
        guard self.tooltip == nil, self.phase == .recording || self.phase == .locked else {
            return
        }
        self.showTooltip(GlassTooltipView(content: .text(text, badge: badge)), tip: tip, leftEdge: leftEdge, pointingRight: pointingRight)
    }

    /// Where the hint's notch points: asked again as the screen is laid out anew (the fold, the chat's pane moved the
    /// row under it), so the hint goes along with what it points at.
    private var tooltipTip: (() -> CGPoint)?
    private var tooltipTipLaidOut: CGPoint = .zero

    private func showTooltip(_ tooltip: GlassTooltipView, tip: @escaping () -> CGPoint, leftEdge: CGFloat?, pointingRight: Bool = false) {
        guard self.tooltip == nil, self.phase == .recording || self.phase == .locked || self.phase == .preview else {
            return
        }
        self.view.addSubview(tooltip)
        let point = tip()
        let content = tooltip.measure(availableWidth: self.view.bounds.width - max(16.0, self.stripMargins.left) - max(16.0, self.stripMargins.right))
        let placement = pointingRight ? GlassTooltipView.placement(content: content, pointingRightAt: point) : GlassTooltipView.placement(content: content, arrowTip: point, leftEdge: leftEdge, within: self.view.bounds.width)
        // (Before the animation in: it scales about the anchor point set here.)
        Self.apply(placement, to: tooltip)
        tooltip.animateIn()
        self.tooltip = tooltip
        self.tooltipTip = tip
        self.tooltipTipLaidOut = point
        self.scheduleTooltipDismissal(after: 4.0)
    }

    private var tooltipDismissal: DispatchWorkItem?

    /// The hint goes after `delay` from now, whenever it was due before (a bar in use stays up a while longer).
    private func scheduleTooltipDismissal(after delay: Double) {
        self.tooltipDismissal?.cancel()
        let work = DispatchWorkItem { [weak self, weak tooltip = self.tooltip] in
            if let tooltip, tooltip === self?.tooltip {
                self?.dismissTooltip()
            }
        }
        self.tooltipDismissal = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// The hint's bounds, anchor point and position (the view lays out its words and glass in what it is given).
    static func apply(_ placement: GlassTooltipView.Placement, to tooltip: GlassTooltipView) {
        tooltip.bounds = CGRect(origin: .zero, size: placement.size)
        tooltip.layer.anchorPoint = placement.anchorPoint
        tooltip.layer.position = placement.position
        tooltip.update(shape: placement.shape)
    }

    private func dismissTooltip() {
        guard let tooltip = self.tooltip else {
            return
        }
        self.tooltipDismissal?.cancel()
        self.tooltipDismissal = nil
        self.tooltip = nil
        self.tooltipTip = nil
        tooltip.animateOut {
            tooltip.removeFromSuperview()
        }
    }

    /// The hint goes along with what it points at, when that moved (in a layout: on its spring).
    private func layoutTooltip() {
        guard let tooltip = self.tooltip, let tip = self.tooltipTip?() else {
            return
        }
        let old = self.tooltipTipLaidOut
        guard tip != old else {
            return
        }
        self.tooltipTipLaidOut = tip
        tooltip.center = CGPoint(x: tooltip.center.x + tip.x - old.x, y: tooltip.center.y + tip.y - old.y)
    }

    // MARK: Flash

    /// While on: yellow, as the Camera app's flash is lit (the glyph dark on it).
    private static let flashTint = UIColor(red: 1.0, green: 0.84, blue: 0.04, alpha: 0.9)

    /// How strong the flash is: the torch's level, the screen's light (remembered; full until set).
    private static var flashLevel: CGFloat {
        get {
            return UserDefaults.standard.object(forKey: "DVMFlashLevel") == nil ? 1.0 : CGFloat(UserDefaults.standard.double(forKey: "DVMFlashLevel"))
        }
        set {
            UserDefaults.standard.set(Double(newValue), forKey: "DVMFlashLevel")
        }
    }

    private func setupFlash() {
        self.flashButton.accessibilityLabel = self.strings.flash
        self.flashButton.accessibilityValue = self.strings.off
        // (As Flip's and Dual's glyphs: full.)
        self.flashButton.glyphView.alpha = 1.0
        // (Stretched up into its level, the bolt stays where it was.)
        self.flashButton.keepsGlyphAtBottom = true
        self.flashButton.addTarget(self, action: #selector(self.flashPressed), for: .touchUpInside)
        self.flashHold.addTarget(self, action: #selector(self.flashHeld(_:)))
        self.flashHold.minimumPressDuration = 0.35
        self.flashButton.addGestureRecognizer(self.flashHold)
        self.view.addSubview(self.flashButton)
        self.frontLight.setLevel(Self.flashLevel)
        // Away from the app, the screen's brightness is given back; back in it, raised again (if the light is on).
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(self.appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(self.appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    @objc private func appWillResignActive() {
        self.brightness.restore()
        // (The chat's picture is the render server's: away from the app, the chat itself is there again.)
        self.isAppAway = true
        self.updateChatStandsStill()
    }

    @objc private func appDidBecomeActive() {
        self.updateLights(animated: false)
        self.isAppAway = false
        self.updateChatStandsStill()
    }

    @objc private func flashPressed() {
        guard self.phase == .recording || self.phase == .locked, CACurrentMediaTime() - self.flashHoldEnded > 0.3 else {
            return
        }
        self.dismissTooltip()
        self.setFlash(!self.isFlashOn)
    }

    /// On or off: the island's glass takes the yellow (or gives it up) at once — in step with its bounce under the finger —
    /// its bolt turning over, and the lights follow.
    private func setFlash(_ on: Bool) {
        guard on != self.isFlashOn else {
            return
        }
        self.isFlashOn = on
        self.flashButton.accessibilityValue = on ? self.strings.on : self.strings.off
        self.selectionFeedback.impactOccurred(intensity: on ? 0.7 : 0.45)
        let glyph = UIImage(systemName: on ? "bolt.fill" : "bolt.slash", withConfiguration: DualVideoMessageIcons.symbolConfiguration)
        if let glyph {
            self.flashButton.glyphView.setSymbolImage(glyph.withRenderingMode(.alwaysTemplate), contentTransition: .replace)
        }
        Nudge.add("transform.rotation.z", peak: on ? -0.28 : 0.2, to: self.flashButton.glyphView.layer)
        UIView.animate(withDuration: 0.25, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState]) {
            self.flashButton.glass.setTint(on ? Self.flashTint : nil)
        }
        self.updateLights()
    }

    /// The lights as they should be now: only while the cameras are live (recording) and the flash is on — the screen's
    /// for a front camera on screen (its brightness up to full), the torch for a back camera on screen; both in Dual.
    private func updateLights(animated: Bool = true) {
        let live = self.isFlashOn && (self.phase == .recording || self.phase == .locked) && self.paywall == nil && !self.isPaused
        let front = live && (self.state.isDualEnabled || self.state.mainCamera == .front)
        let back = live && (self.state.isDualEnabled || self.state.mainCamera == .back)
        // (While a finger slides it, the level it is at; remembered as it lets go.)
        let level = self.flashLevelFill?.level ?? Self.flashLevel
        self.frontLight.setLevel(level)
        self.frontLight.setShown(front, animated: animated)
        if front, let screen = self.view.window?.windowScene?.screen {
            self.brightness.raise(to: 1.0, on: screen)
        } else {
            self.brightness.restore()
        }
        self.pipeline.source.setTorch(back ? Float(level) : 0.0)
    }

    /// A long press: the island stretches up into the flash's level (turning it on, if it was off), its light filled up to
    /// it; the finger slides it from where it took it — the lights following at once — and let go, it settles back round.
    @objc private func flashHeld(_ recognizer: UILongPressGestureRecognizer) {
        let y = recognizer.location(in: self.view).y
        switch recognizer.state {
        case .began:
            self.beginFlashLevel(at: y)
        case .changed:
            self.trackFlashLevel(y)
        case .ended, .cancelled, .failed:
            self.endFlashLevel()
        default:
            break
        }
    }

    private func beginFlashLevel(at y: CGFloat) {
        guard self.phase == .recording || self.phase == .locked, self.flashLevelFill == nil else {
            return
        }
        self.dismissTooltip()
        // (The row closes up round the shapes first: the island stretches from its own place, at its own size.)
        self.shapePicker.setExpanded(false)
        if !self.isFlashOn {
            self.setFlash(true)
        }
        let content = self.flashButton.glass.contentView
        let fill = FlashLevelFill(level: Self.flashLevel)
        fill.frame = content.bounds.insetBy(dx: FlashLevelFill.inset, dy: FlashLevelFill.inset)
        fill.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // (Under the bolt.)
        content.insertSubview(fill, at: 0)
        fill.layoutIfNeeded()
        self.flashLevelFill = fill
        self.flashGrip = (y, fill.level)
        self.flashStretch = 0.0
        // (Stretching down, the bolt stays at its top, where the button is.)
        self.flashButton.keepsGlyphAtTop = self.flashStretchesDown
        // The light pours in from its bottom up to the level as the island stretches up.
        fill.isFilled = true
        self.layoutFlashIsland(springDuration: 0.42, bounce: 0.2)
        self.softFeedback.impactOccurred(intensity: 0.5)
    }

    /// The finger at `y` on screen: the level slides with it from where it took it (the stretched island's height, less
    /// its round end, from the least to full); past either end, the island gives a little after it, less and less.
    private func trackFlashLevel(_ y: CGFloat) {
        guard let fill = self.flashLevelFill else {
            return
        }
        let travel = FlashLevelFill.height - self.flashFrame.width
        let wanted = self.flashGrip.level + (self.flashGrip.y - y) / travel
        let level = fill.level
        fill.setLevel(wanted)
        let stretch = Self.rubberBand((wanted - fill.level) * travel, limit: 12.0)
        if abs(stretch - self.flashStretch) > 0.05 {
            self.flashStretch = stretch
            self.layoutFlashIsland(springDuration: 0.18, bounce: 0.0)
        }
        if fill.level != level {
            self.updateLights()
        }
    }

    /// Let go (or stopped meanwhile: at once): the level is remembered, and the island settles back round, its light
    /// going as it does.
    private func endFlashLevel(animated: Bool = true) {
        self.flashHoldEnded = CACurrentMediaTime()
        guard let fill = self.flashLevelFill else {
            return
        }
        Self.flashLevel = fill.level
        self.flashLevelFill = nil
        self.flashStretch = 0.0
        guard animated else {
            fill.removeFromSuperview()
            self.layoutFlashIsland()
            return
        }
        // The light drains back down into the bolt (smoothly: a spring would take it below nothing) as the island
        // settles back round.
        UIView.animate(withDuration: 0.3, delay: 0.0, options: [.curveEaseInOut, .allowUserInteraction], animations: {
            fill.isFilled = false
            fill.layoutIfNeeded()
        }, completion: { _ in
            fill.removeFromSuperview()
        })
        self.layoutFlashIsland(springDuration: 0.4, bounce: 0.18)
    }

    /// The island at `flashIslandFrame` (inside an animation: on its spring, the bolt with it).
    private func applyFlashIsland() {
        let frame = self.flashIslandFrame
        self.flashButton.bounds = CGRect(origin: .zero, size: frame.size)
        self.flashButton.center = CGPoint(x: frame.midX, y: frame.midY)
        self.flashButton.layoutIfNeeded()
    }

    /// The island to `flashIslandFrame`: on a spring, or at once.
    private func layoutFlashIsland(springDuration: Double? = nil, bounce: CGFloat = 0.0) {
        defer {
            self.updateCoveredButtons(animated: springDuration != nil)
        }
        guard let springDuration else {
            UIView.performWithoutAnimation(self.applyFlashIsland)
            return
        }
        UIView.animate(springDuration: springDuration, bounce: bounce, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive, animations: self.applyFlashIsland)
    }

    /// The camera buttons an island is open over, in a column with no room to push them (the shapes' island; the flash's,
    /// stretched down into its level): they stay where they are and go under it while it is open — quickly, as it comes
    /// over them — and come back a beat after it has gone back past them. Not while the buttons are pouring away or
    /// back: their glass is in the drops then (`resetCoveredButtons`).
    private var coveredButtons: Set<ObjectIdentifier> = []

    private func updateCoveredButtons(animated: Bool) {
        guard self.phase == .recording || self.phase == .locked else {
            return
        }
        let row = self.row
        var shapesIsland: CGRect?
        var flashIsland: CGRect?
        if self.isColumn {
            shapesIsland = self.shapePicker.isExpanded ? row.shapes : nil
            flashIsland = self.flashLevelFill != nil ? self.flashIslandFrame : nil
        }
        let buttons: [(button: GlassIconButton, frame: CGRect, islands: [CGRect])] = [
            (self.flashButton, row.flash, [shapesIsland].compactMap { $0 }),
            (self.cameraButtons.flipButton, row.flip, [shapesIsland, flashIsland].compactMap { $0 }),
            (self.cameraButtons.dualButton, row.dual, [shapesIsland, flashIsland].compactMap { $0 })
        ]
        for (button, frame, islands) in buttons where !button.isHidden {
            let isCovered = islands.contains { $0.insetBy(dx: 0.0, dy: 2.0).intersects(frame) }
            let id = ObjectIdentifier(button)
            guard isCovered != self.coveredButtons.contains(id) else {
                continue
            }
            if isCovered {
                self.coveredButtons.insert(id)
            } else {
                self.coveredButtons.remove(id)
            }
            button.isUserInteractionEnabled = !isCovered
            let change = {
                button.alpha = isCovered ? 0.0 : 1.0
            }
            guard animated else {
                UIView.performWithoutAnimation(change)
                continue
            }
            UIView.animate(withDuration: isCovered ? 0.12 : 0.18, delay: isCovered ? 0.0 : 0.1, options: [.curveEaseOut, .allowUserInteraction, .beginFromCurrentState], animations: change)
        }
    }

    /// The buttons pour away (or back): none is under an island any more. Flip and Dual are themselves again in their
    /// view, out of sight; the flash's glass is the drops' to show.
    private func resetCoveredButtons() {
        for button in [self.cameraButtons.flipButton, self.cameraButtons.dualButton] where self.coveredButtons.contains(ObjectIdentifier(button)) {
            button.layer.removeAllAnimations()
            button.alpha = 1.0
            button.isUserInteractionEnabled = true
        }
        self.coveredButtons.removeAll()
    }

    // MARK: Row

    /// The shapes' island opened or closed. Open, it runs out to the left on a quick spring (in a column, up), the shapes
    /// fanning out from behind the chosen one, and pushes the buttons on its left over (on a phone part of the way out
    /// past the screen's edge; on a big screen only closing them up at the margin; in a column, up before it) — on the
    /// same spring, so they keep their gap to its edge. Closed, it folds back into its place, and the buttons, pulled
    /// back a beat behind it, the nearest first (so they never close up on each other), settle into their places.
    private func layoutRow(animated: Bool) {
        let open = self.shapePicker.isExpanded
        let row = self.rowFrames(shapesOpen: open)
        let origin = self.cameraButtonsFrame.origin
        let shapes = {
            self.shapePicker.bounds = CGRect(origin: .zero, size: row.shapes.size)
            self.shapePicker.center = CGPoint(x: row.shapes.midX, y: row.shapes.midY)
            self.shapePicker.layoutIfNeeded()
        }
        // The nearest one first.
        var pushed: [() -> Void] = []
        if !self.cameraButtons.dualButton.isHidden {
            pushed.append {
                self.cameraButtons.place(self.cameraButtons.dualButton, at: row.dual.offsetBy(dx: -origin.x, dy: -origin.y))
            }
        }
        pushed.append {
            self.cameraButtons.place(self.cameraButtons.flipButton, at: row.flip.offsetBy(dx: -origin.x, dy: -origin.y))
        }
        pushed.append {
            self.applyFlashIsland()
        }
        defer {
            self.updateCoveredButtons(animated: animated)
        }
        guard animated else {
            UIView.performWithoutAnimation {
                shapes()
                pushed.forEach { $0() }
            }
            return
        }
        // One spring for all of it, both ways, with the light bounce of the system's own glass ("Баунс … стеклянный
        // дефолтный"; each button bouncing back on its own, a beat apart, was "Слишком сильно"). The island's edge and
        // the buttons travel the same way, so they keep their gap through it, bounce and all.
        UIView.animate(springDuration: 0.38, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            shapes()
            pushed.forEach { $0() }
        }
    }

    // MARK: Play once

    private func setupViewOnce() {
        self.viewOnceButton.accessibilityLabel = self.strings.playOnce
        self.viewOnceButton.accessibilityValue = self.strings.off
        self.viewOnceButton.addTarget(self, action: #selector(self.viewOncePressed), for: .touchUpInside)
        // (In the glass, as the other buttons' glyphs are: it swells with it.)
        self.viewOnceIcon.tintColor = self.viewOnceInk(on: false)
        self.viewOnceButton.glass.contentView.addSubview(self.viewOnceIcon)
        self.viewOnceButton.alpha = 0.0
        self.view.addSubview(self.viewOnceButton)
    }

    /// The island comes out where it belongs now (over the stop, or over "continue recording"): its glass materializes
    /// as it drifts up into place, as the panels came in; then its hint, the first few times.
    private func showViewOnceIsland(delay: Double) {
        guard self.viewOnceAvailable, !self.showsViewOnce else {
            return
        }
        self.showsViewOnce = true
        self.makeViewOnceFire()
        let button = self.viewOnceButton
        let icon = self.viewOnceIcon
        button.alpha = 0.0
        button.glass.setMaterialized(false)
        button.transform = CGAffineTransform(translationX: 0.0, y: 14.0).scaledBy(x: 0.86, y: 0.86)
        icon.alpha = 0.0
        icon.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        // (Its delay waited out, not given to the animation: glass set in a delayed animation is there at once.)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.phase == .recording || self.phase == .locked || self.phase == .finishing || self.phase == .preview else {
                return
            }
            UIView.animate(springDuration: 0.42, bounce: 0.14, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                button.alpha = 1.0
                button.transform = .identity
                button.glass.setMaterialized(true)
            }
            // The icon on the glass once there is glass for it (not floating in before it).
            UIView.animate(springDuration: 0.4, bounce: 0.3, initialSpringVelocity: 0.0, delay: 0.08, options: Self.interactive) {
                icon.alpha = 1.0
                icon.transform = .identity
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                self?.offerViewOnceHint()
            }
        }
    }

    /// On or off: the island catches fire, or goes out; on, once it is alight, a hint says what it means.
    @objc private func viewOncePressed() {
        guard self.showsViewOnce, self.phase == .recording || self.phase == .locked || self.phase == .finishing || self.phase == .preview else {
            return
        }
        self.isViewOnce.toggle()
        self.viewOnceButton.accessibilityValue = self.isViewOnce ? self.strings.on : self.strings.off
        self.selectionFeedback.impactOccurred(intensity: self.isViewOnce ? 0.7 : 0.45)
        self.dismissTooltip()
        self.turnViewOnce()
        guard self.isViewOnce else {
            return
        }
        // (Found: no more hints.)
        Self.viewOnceHintsShown = Self.viewOnceHintLimit
        // (Once it is alight and its flames are down.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) { [weak self] in
            guard let self, self.isViewOnce, self.tooltip == nil else {
                return
            }
            self.showViewOnceTooltip(self.strings.playOnceEnabled)
        }
    }

    /// "Play once" on: the island burns — its glass in the fire's colour, highlighted as a whole as Dual's glass fills with
    /// blue, the fire alive in it — the glyph white on it. Without Metal, the glass in that colour alone.
    private static let viewOnceTint = UIColor(red: 1.0, green: 0.45, blue: 0.12, alpha: 0.9)

    /// The glyph's ink: white on the fire while on; off, its neighbours' grey, full, as every icon on the screen has it —
    /// in the preview too ("Тут и другие иконки должны быть по цвету как другие темнее": dimmer, it and "continue
    /// recording" looked lighter than the rest).
    private func viewOnceInk(on: Bool) -> UIColor {
        if on {
            return .white
        }
        return DualVideoMessageColors.primaryText
    }

    /// The ink for where the island is now (riding between the recording's place and the preview's), crossfading. White
    /// while it is on or the fire has yet to turn it back.
    private func updateViewOnceInk() {
        let ink = self.isViewOnce || self.viewOnceIcon.isOn ? UIColor.white : self.viewOnceInk(on: false)
        guard self.viewOnceIcon.tintColor != ink else {
            return
        }
        self.viewOnceIcon.setInk(ink, duration: 0.3)
    }

    /// A hint over the island, its tail on the island's top (right-aligned at the screen's margin) — while recording with
    /// the buttons in a column, on its left (the shapes are right over it).
    private func showViewOnceTooltip(_ text: String) {
        let beside = self.isColumn && !self.isButtonInStrip
        self.showTooltip(GlassTooltipView(content: .text(text, badge: nil)), tip: { [unowned self] in
            let frame = self.viewOnceFrame
            return beside ? CGPoint(x: frame.minX - 3.0, y: frame.midY) : CGPoint(x: frame.midX, y: frame.minY - 3.0)
        }, leftEdge: nil, pointingRight: beside)
    }

    /// The island's fire (`ViewOnceFire`: in its glass, and over it), made with the island; nil without Metal.
    private var viewOnceFire: ViewOnceFire?

    private func makeViewOnceFire() {
        guard self.viewOnceFire == nil else {
            return
        }
        self.layoutViewOnce()
        guard let fire = ViewOnceFire(in: self.viewOnceButton.glass.contentView, under: self.viewOnceIcon, island: self.viewOnceButton) else {
            return
        }
        fire.onGlyph = { [weak self] on in
            self?.turnViewOnceGlyph(on)
        }
        // The crackle as it climbs, light and sharp, and a soft thump as it is all alight.
        fire.onCrackle = { [weak self] intensity in
            self?.popFeedback.impactOccurred(intensity: intensity)
        }
        fire.onAlight = { [weak self] in
            self?.softFeedback.impactOccurred(intensity: 0.55)
        }
        self.popFeedback.prepare()
        self.viewOnceFire = fire
    }

    /// The island follows the setting by fire. The user asked for it to catch fire — "остров прям воспламенился" — to
    /// burn on while on, "динамический градиент, как будто он горит", and to go out again "с дымком": "ненавязчиво, но
    /// эффектно, лаконично"; then for it all to play the same every time, the right way in both directions, with
    /// inertia, and for the glyph to bounce as the island does.
    ///
    /// The whole island takes the fire's colour at the tap, in the glass itself — so it bounces under the finger as one
    /// with it (later, it showed as a circle inside the island, the bounce going on round it) — and loses it as the fire
    /// dies down. The fire climbs from the island's bottom (or comes back down from its top), from wherever it is: a tap
    /// back turns it round midway, carrying on a little first. As its front passes the glyph's middle, the glyph turns
    /// over, with a bounce. Without Metal, the glyph turns at the tap, on the glass in that colour.
    private func turnViewOnce() {
        let on = self.isViewOnce
        let button = self.viewOnceButton
        let icon = self.viewOnceIcon
        UIView.animate(withDuration: on ? 0.3 : 0.5, delay: 0.0, options: [on ? .curveEaseOut : .curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
            button.glass.setTint(on ? Self.viewOnceTint : nil)
        }
        self.makeViewOnceFire()
        guard let fire = self.viewOnceFire else {
            self.turnViewOnceGlyph(on)
            return
        }
        // White on the reddening glass at once, the ring still open (the fire closes it as it gets there); going out, it
        // stays white until the fire coming down has turned it back.
        if on {
            icon.setInk(.white, duration: 0.2, timing: .easeOut)
        } else if !icon.isOn {
            icon.setInk(self.viewOnceInk(on: false), duration: 0.25)
        }
        fire.setOn(on)
    }

    /// The glyph turns over (its own way: the ring closes up and fills, the "1" springs out of it; or back), bouncing as
    /// it does. Off, it turns while the island is still alight, stays white while its disc empties out — grey on it
    /// would be a dark blot — and greys as the glass clears.
    private func turnViewOnceGlyph(_ on: Bool) {
        let icon = self.viewOnceIcon
        icon.setOn(on, animated: true)
        if on {
            if icon.tintColor != .white {
                icon.setInk(.white, duration: 0.2, timing: .easeOut)
            }
        } else {
            icon.setInk(self.viewOnceInk(on: false), duration: 0.42, timing: .easeIn)
        }
    }

    /// Telegram's hint, the first few times the island comes out — until "play once" has been used.
    private static let viewOnceHintLimit = 3
    private static var viewOnceHintsShown: Int {
        get {
            return UserDefaults.standard.integer(forKey: "DVMViewOnceHints")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "DVMViewOnceHints")
        }
    }

    /// Whether a long press opens the chat's send menu: on the preview's Send (where a tap sends), once the message plays
    /// there and is there to send (not the frozen live preview, nor a take still being joined), not under the paywall nor
    /// a trim handle, and not while the menu has the circle already.
    static func opensSendMenu(isPreview: Bool, hasPaywall: Bool, isPlayerShown: Bool, hasResult: Bool, isTrimming: Bool, isCircleLent: Bool, distanceToSend: CGFloat) -> Bool {
        return isPreview && !hasPaywall && isPlayerShown && hasResult && !isTrimming && !isCircleLent && distanceToSend < 24.0
    }

    /// Whether a tap on the lock locks the take: while a finger holds the record button (the tap is another finger's),
    /// not under the paywall. Locked, the tap is the stop, the lock's own.
    static func lockTapLocks(isHeld: Bool, hasPaywall: Bool) -> Bool {
        return isHeld && !hasPaywall
    }

    /// Whether the hint comes now: only with the island out (where "play once" is not offered — Saved Messages, a group, a
    /// bot — it would point at nothing over the stop, and spend one of the few hints there); the first few times, once a
    /// take, over no other hint, locked or in the preview; locked, only once the Dual hint can no longer come (it is the
    /// screen's own, so it goes first).
    static func offersViewOnceHint(islandShown: Bool, offered: Bool, isViewOnce: Bool, hintsShown: Int, hasTooltip: Bool, isLocked: Bool, isPreview: Bool, dualHintPending: Bool) -> Bool {
        guard islandShown, !offered, !isViewOnce, hintsShown < Self.viewOnceHintLimit, !hasTooltip, isLocked || isPreview else {
            return false
        }
        if isLocked, dualHintPending {
            return false
        }
        return true
    }

    private func offerViewOnceHint() {
        // (Not over the paywall, nor as its closing stops the recording.)
        guard self.paywall == nil, !self.isPaused else {
            return
        }
        let dualHintPending = !Self.didShowDualTooltip && !self.state.isDualEnabled && self.features.dual != .absent
        guard Self.offersViewOnceHint(islandShown: self.showsViewOnce, offered: self.didOfferViewOnceHint, isViewOnce: self.isViewOnce, hintsShown: Self.viewOnceHintsShown, hasTooltip: self.tooltip != nil, isLocked: self.phase == .locked, isPreview: self.phase == .preview, dualHintPending: dualHintPending) else {
            return
        }
        self.didOfferViewOnceHint = true
        Self.viewOnceHintsShown += 1
        self.showViewOnceTooltip(self.strings.playOnceHint)
    }

    // MARK: Premium

    /// The effects are on: switched on (remembered), and there for this account.
    private var areEffectsOn: Bool {
        return self.features.startsWithEffects(remembered: Self.gesturesEnabled)
    }

    /// The account's Premium or the server's configuration changed while the screen is up: what is locked opens where it
    /// is; nothing that is open closes.
    func updateFeatures(_ newer: DualVideoMessageFeatures) {
        let features = self.features.following(newer)
        guard features != self.features else {
            return
        }
        self.features = features
        guard self.isViewLoaded else {
            return
        }
        if self.paywall != nil {
            // (Under the paywall none of it would be seen: the locks open once the circle is back.)
            self.unlocksOnReturn = true
            self.unlockPaywall(self.unlockGate.featuresChanged(to: features))
            return
        }
        self.showFeatures()
    }

    /// The buttons as the features are now.
    private func showFeatures() {
        let recording = self.phase == .recording || self.phase == .locked
        self.pipeline.gestureReactionsEnabled = self.areEffectsOn
        self.updateReactionsButton(animated: recording)
        self.updatePremiumLocks(animated: recording)
        self.updateAbsentFeatures()
        self.view.setNeedsLayout()
    }

    /// What this account cannot have at all has no button: the row closes up over it.
    private func updateAbsentFeatures() {
        self.cameraButtons.dualButton.isHidden = self.features.dual == .absent
        self.shapePicker.isHidden = self.features.shapes == .absent
        self.reactionsButton.isHidden = self.features.effects == .absent
    }

    /// Without Premium, Dual, the shapes (all but the circle) and the effects carry a lock.
    private func updatePremiumLocks(animated: Bool) {
        let buttons: [(button: GlassIconButton, feature: DualVideoMessageFeature)] = [(self.cameraButtons.dualButton, .dual), (self.reactionsButton, .effects)]
        for (button, feature) in buttons {
            let isLocked = self.features[feature] == .locked
            button.setLocked(isLocked, animated: animated)
            button.accessibilityValue = isLocked ? self.strings.premiumRequired : nil
        }
        self.shapePicker.setLocked(self.features.shapes == .locked, except: .circle, animated: animated)
    }

    /// Up, over everything, from a tap on a lock until it has gone: it takes every touch, and of what may end the
    /// recording only its closing counts (`DualVideoMessageEndRequest`).
    private var paywall: PremiumPaywallView?
    /// The recording under it: what pauses it and what its closing does.
    private var paywallPause: DualVideoMessagePaywallPause?
    /// When the paywall learns that the features are open.
    private var unlockGate = DualVideoMessageUnlockGate()
    /// The locked shape that opened the paywall.
    private var paywallFocus: DualRoundVideoShape?
    /// Paused, from the paywall's opening (or the first moment there is something to keep) to the stop its closing makes:
    /// nothing is recorded, but the cameras go on and the circle stays live, in the paywall's phone.
    private var isPaused = false
    /// A part lost under the paywall is told of when it goes, not over it.
    private var reportAfterPaywall: DualVideoMessageLostTakeReport?
    /// Nothing was kept and nothing records: back into the chat's button, once the paywall has gone.
    private var goesBackAfterPaywall = false
    /// The features opened while the paywall was up: the locks open once the circle is back, where it can be seen.
    private var unlocksOnReturn = false
    /// Premium came on a paywall a locked shape opened: that shape is the circle's once the recording goes on.
    private var shapeOnReturn: DualRoundVideoShape?
    /// The paywall's live circle, back over the preview's place: it stays over the message's picture until that is there,
    /// and dissolves into it.
    private var landedCircle: PaywallLiveCircle?
    /// The message waits for the circle back from the paywall before it plays.
    private var playsAfterLanding = false
    /// The cameras' news of a new frame, for the circle here and the paywall's.
    private let previewSinks = DualRoundVideoPreviewFanOut()
    /// Back from the paywall as the recording stops: "continue recording" beats once the preview is there.
    private var invitesResumeOnPreview = false
    private var resumeInvite: Timer?

    /// The circle is away in the paywall's phone: its picture here, and the progress round it, wait unseen until it is
    /// back, and the picture is not drawn (the paywall's circle draws these cameras meanwhile).
    private var isCircleAway = false {
        didSet {
            guard self.isCircleAway != oldValue else {
                return
            }
            if self.phase == .recording || self.phase == .locked {
                self.previewView.isRenderingPaused = self.isCircleAway
            }
            self.previewView.isHidden = self.isCircleAway
            self.playerView?.isHidden = self.isCircleAway
            self.progressArc.isHidden = self.isCircleAway
            if !self.isCircleAway, self.progressArc.alpha > 0.01 {
                // Back: the progress under it is drawn out again from its middle, as when the circle first lands.
                self.progressArc.reveal()
            }
        }
    }

    /// Whether the recording under way ends for `request`.
    private func takes(_ request: DualVideoMessageEndRequest) -> Bool {
        guard self.phase == .recording || self.phase == .locked else {
            return false
        }
        // (The paywall gone before its pause had the file: the stop that follows is on its way.)
        if self.isPaused, request != .paywallClosed {
            return false
        }
        return request.isTaken(isHeld: self.phase == .recording, isPaywallUp: self.paywall != nil)
    }

    private func layoutPaywall() {
        guard let paywall = self.paywall, let screen = self.paywallScreen else {
            return
        }
        paywall.frame = CGRect(origin: .zero, size: screen.size)
        paywall.update(screen: screen)
    }

    /// A Premium feature tapped without Premium (`focus`: the locked shape, if it was one).
    private func offerPremium(_ feature: DualVideoMessageFeature, focus: DualRoundVideoShape? = nil) {
        guard self.paywallScreen != nil, DualVideoMessagePaywallPause.offersPaywall(isPaywallUp: self.paywall != nil, isPaused: self.isPaused, isRecording: self.phase == .recording || self.phase == .locked) else {
            return
        }
        self.dismissTooltip()
        self.softFeedback.impactOccurred(intensity: 0.7)
        // (A held recording is locked first: letting go under the paywall must not send it.)
        if self.phase == .recording {
            self.lockRecording()
        }
        // (Made as the circle is now.)
        let paywall = PremiumPaywallView(features: self.features.locked, opening: feature, focus: focus, strings: self.strings, live: self.paywallLive())
        paywall.toast = self.strings.premiumRecordingPaused
        paywall.onSubscribe = { [weak self] in
            self?.subscribe()
        }
        paywall.onDismissed = { [weak self] in
            self?.paywallDismissed()
        }
        // (Over what may still come onto the screen: an effect playing out.)
        paywall.layer.zPosition = 1000.0
        self.paywall = paywall
        self.paywallFocus = focus
        self.unlockGate = DualVideoMessageUnlockGate()
        var pause = DualVideoMessagePaywallPause(earlierPartKept: self.recordedBefore != nil)
        let action = pause.opened(recorded: self.recordedDuration)
        self.paywallPause = pause
        self.carryOut(action)
        // (No torch, nor the screen's own light, over the paywall.)
        self.updateLights()
        self.view.addSubview(paywall)
        self.layoutPaywall()
        paywall.appear()
        UIAccessibility.post(notification: .screenChanged, argument: paywall)
    }

    private func subscribe() {
        guard let openPremiumScreen = self.openPremiumScreen, self.unlockGate.subscribeTapped() else {
            return
        }
        openPremiumScreen({ [weak self] in
            guard let self else {
                return
            }
            self.unlockPaywall(self.unlockGate.premiumScreenClosed())
        })
        #if DEBUG
        // `-DVMDebugPremiumArrives <s>`: the account has Premium that long after "subscribe" is tapped.
        let after = UserDefaults.standard.double(forKey: "DVMDebugPremiumArrives")
        if after > 0.0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + after) { [weak self] in
                guard let self else {
                    return
                }
                self.updateFeatures(DualVideoMessageFeatures.resolve(killswitchValue: nil, isPremium: true, isPurchaseBlocked: false, isDualSupported: self.pipeline.isDualSupported))
            }
        }
        #endif
    }

    /// The features are open, and nothing is over the paywall: it says so (if it is Premium) and goes. A locked shape that
    /// opened it is the circle's from now on: chosen as the recording goes on, and remembered.
    private func unlockPaywall(_ action: DualVideoMessageUnlockGate.Action?) {
        guard case let .unlock(congratulating) = action, let paywall = self.paywall else {
            return
        }
        if let focus = self.paywallFocus, self.features.shapes == .open {
            self.shapeOnReturn = focus
            Self.lastShape = focus
        }
        paywall.unlocked(congratulating: congratulating)
    }

    /// The paywall's live circle: a picture of these cameras (they run on while it is up) with an animator of its own,
    /// starting as the circle here is.
    private func paywallLive() -> PremiumPaywallView.Live {
        let pipeline = self.pipeline
        let flying = PaywallLiveCircle(pipeline: pipeline, sinks: self.previewSinks, matching: (pipeline.animator, self.shapePicker.selected))
        return PremiumPaywallView.Live(flying: flying, home: { [weak self] in
            return self?.previewView.frame ?? .zero
        }, homeShape: { [weak self] in
            // (The recording's: the message's picture it comes back over ends in it.)
            return self?.shapePicker.selected ?? .circle
        }, departed: { [weak self] in
            self?.isCircleAway = true
        }, closing: { [weak self] in
            self?.paywallClosing()
        }, landed: { [weak self] circle in
            self?.circleLanded(circle)
        }, arrived: { [weak self] in
            self?.welcomeCircleBack()
        }, listen: { [weak self, weak flying] handler in
            guard let self else {
                return
            }
            guard let handler else {
                self.pipeline.demoSigns(nil)
                return
            }
            // (Where the sign is in the paywall's circle: its effect bursts there.)
            self.pipeline.demoSigns { [weak self, weak flying] detection in
                guard let self, let flying else {
                    return
                }
                handler(detection.kind, self.pipeline.signPosition(detection, in: flying.animator))
            }
        })
    }

    private func carryOut(_ action: DualVideoMessagePaywallPause.Action?) {
        switch action {
        case .none:
            break
        case .pause:
            self.pauseRecording()
        case let .end(end):
            switch end {
            case .preview:
                // The camera screen turns into the preview of what was kept, for the circle to come back onto.
                self.stopRecording(.paywallClosed)
                self.reportLossUnderPaywall()
            case .back:
                self.goesBackAfterPaywall = true
                if self.paywall == nil {
                    self.goBackAfterPaywall()
                }
            case .keepRecording, .send:
                break
            }
        }
    }

    /// The paywall starts to go, whichever way.
    private func paywallClosing() {
        self.pipeline.demoSigns(nil)
        self.carryOut(self.paywallPause?.closed())
    }

    private func reportLossUnderPaywall() {
        let report = self.reportAfterPaywall
        self.reportAfterPaywall = nil
        self.reportLostTake(report)
    }

    private func goBackAfterPaywall() {
        self.goesBackAfterPaywall = false
        self.isPaused = false
        self.reportLossUnderPaywall()
        self.cancelRecording(.paywallClosed)
    }

    /// The paywall's circle is back over its place. The recording going on, the circle here comes back under it (the same
    /// cameras, in the same shape, in the same place) and it goes at once. Stopped, it stays over the preview's place until
    /// the message's picture is there, and dissolves into it; the message plays after.
    private func circleLanded(_ circle: PaywallLiveCircle) {
        self.isCircleAway = false
        guard self.phase == .finishing || self.phase == .preview else {
            circle.removeFromSuperview()
            return
        }
        circle.removeFromSuperview()
        circle.transform = .identity
        circle.layer.shadowOpacity = 0.0
        circle.bounds = CGRect(origin: .zero, size: self.previewView.bounds.size)
        circle.center = self.previewView.center
        circle.preview.resolutionScale = 1.0
        self.view.insertSubview(circle, aboveSubview: self.playerView ?? self.previewView)
        self.landedCircle = circle
        if self.isPlayerShown || self.isHandedOver {
            self.dissolveLandedCircle()
        } else {
            // (Safety net: the player slow to come, or not at all.)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self, weak circle] in
                guard let self, let circle, self.landedCircle === circle else {
                    return
                }
                self.dissolveLandedCircle()
            }
        }
    }

    /// The circle back from the paywall dissolves into the message's picture under it; the message plays.
    private func dissolveLandedCircle() {
        guard let circle = self.landedCircle else {
            return
        }
        self.landedCircle = nil
        UIView.animate(withDuration: 0.35, delay: 0.0, options: [.curveEaseInOut, .allowUserInteraction]) {
            circle.alpha = 0.0
        } completion: { [weak self] _ in
            circle.removeFromSuperview()
            self?.playAfterLanding()
        }
    }

    private func playAfterLanding() {
        guard self.playsAfterLanding else {
            return
        }
        self.playsAfterLanding = false
        guard self.phase == .preview, self.trimHandle == nil, let playerView = self.playerView, self.isPlayerShown else {
            return
        }
        playerView.play()
    }

    /// The circle touches down in its place: the locks open as it lands, if the features have, and the shape that opened
    /// the paywall is chosen with them.
    private func welcomeCircleBack() {
        let recording = self.phase == .recording || self.phase == .locked
        if recording {
            // (Drawn again under the paywall's from its touchdown, unseen: fresh when it is swapped for it.)
            self.previewView.isRenderingPaused = false
        }
        if self.unlocksOnReturn {
            self.unlocksOnReturn = false
            self.showFeatures()
        }
        if recording, !self.isPaused, let shape = self.shapeOnReturn {
            // (Not stopped, nothing having been kept: the recording goes on in it now.)
            self.applyShapeOnReturn(shape)
        }
    }

    private func applyShapeOnReturn(_ shape: DualRoundVideoShape) {
        self.shapeOnReturn = nil
        guard shape != self.shapePicker.selected else {
            return
        }
        self.pipeline.setShape(shape)
        self.previewView.drive(self.pipeline.animator)
        self.shapePicker.setSelected(shape, animated: true)
        self.followShape(shape)
        self.selectionFeedback.impactOccurred(intensity: 0.6)
    }

    private func paywallDismissed() {
        self.paywall = nil
        self.paywallFocus = nil
        self.isCircleAway = false
        self.pipeline.demoSigns(nil)
        // (It kept the cameras on until the circle was home.)
        if self.phase == .preview {
            self.pipeline.stopCapture()
        }
        // (The circle never flew home, no place for it: what its landing does is done now.)
        self.welcomeCircleBack()
        if self.landedCircle == nil {
            self.playAfterLanding()
        }
        if self.goesBackAfterPaywall {
            self.goBackAfterPaywall()
            return
        }
        if let request = self.paywallPause?.gone() {
            // (Gone on under it, and its cameras or its writer went while it was going: it ends now, as without it.)
            self.reportLossUnderPaywall()
            self.stopRecording(request)
            self.updateLights()
            return
        }
        self.updateLights()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            guard let self, self.paywall == nil else {
                return
            }
            if self.phase == .preview {
                self.setResumeInviting(true)
            } else if self.phase == .finishing || self.isPaused {
                // (Its file still being finished: once the preview is there.)
                self.invitesResumeOnPreview = true
            }
        }
    }

    /// The preview's "continue recording" beats a few times: a ring of light out from under its glass, its glyph swelling
    /// a little.
    private func setResumeInviting(_ inviting: Bool) {
        self.resumeInvite?.invalidate()
        self.resumeInvite = nil
        guard inviting, self.offersToContinue else {
            return
        }
        var beats = 0
        self.resumeInvite = Timer.scheduledTimer(withTimeInterval: 1.7, repeats: true) { [weak self] timer in
            guard let self, self.phase == .preview, beats < 3 else {
                timer.invalidate()
                return
            }
            guard self.resumeButton.alpha > 0.5 else {
                return
            }
            beats += 1
            self.resumeButton.emitIslandHalo(color: DualVideoMessageColors.accent.withAlphaComponent(0.75), grow: 13.0, width: 2.5)
            Nudge.add("transform.scale", peak: 0.12, to: self.resumeButton.glyphView.layer, stiffness: 320.0, damping: 14.0)
        }
        self.resumeInvite?.fire()
    }

    /// Nothing more is recorded, but the cameras go on. What was recorded is finished into its file, joined onto what there
    /// was before, and kept as the part a recording goes on from (`recordedBefore`): the stop that the paywall's closing
    /// makes finds nothing new and shows that.
    private func pauseRecording() {
        self.isPaused = true
        self.timerPanel.setPaused(true)
        self.recordButton.setLevel(0.0)
        let before = self.recordedBefore
        let picturesBefore = self.stripPictures.count
        self.pipeline.pauseRecording(thumbnails: { [weak self] part in
            guard let self else {
                return
            }
            if before == nil {
                self.stripPictures = []
            }
            self.stripPictures += part.map { ((before?.duration ?? 0.0) + $0.time, $0.image) }
        }) { [weak self] recording in
            guard let self else {
                // Nothing holds the files any more.
                for url in [recording?.url, before?.url].compactMap({ $0 }) {
                    try? FileManager.default.removeItem(at: url)
                }
                return
            }
            let outcome = recording.map { DualVideoMessageStopOutcome.of(fileWritten: $0.url != nil, duration: $0.duration, earlierPartKept: before != nil) } ?? .discarded
            guard outcome == .kept, let recording, let url = recording.url else {
                if let url = recording?.url {
                    try? FileManager.default.removeItem(at: url)
                }
                self.reportAfterPaywall = self.reportAfterPaywall ?? self.lostTakeReporter.stopped(outcome: outcome, earlierPartKept: before != nil)
                if before != nil {
                    self.forgetStripPictures(keepingFirst: picturesBefore)
                }
                self.pauseFinished(outcome)
                return
            }
            let part = Result(url: url, duration: recording.duration, shapes: recording.shapes, metadata: recording.metadata)
            guard let before else {
                self.recordedBefore = part
                self.pauseFinished(.kept)
                return
            }
            Self.join([before, part]) { [weak self] joined in
                guard let self else {
                    for url in [joined?.url, before.url, part.url].compactMap({ $0 }) {
                        try? FileManager.default.removeItem(at: url)
                    }
                    return
                }
                try? FileManager.default.removeItem(at: part.url)
                guard let joined else {
                    // (Not expected: a pass-through copy of the two.) What there was stays; the new part goes.
                    self.reportAfterPaywall = self.reportAfterPaywall ?? self.lostTakeReporter.joinFailed()
                    self.forgetStripPictures(keepingFirst: picturesBefore)
                    self.pauseFinished(.lost)
                    return
                }
                try? FileManager.default.removeItem(at: before.url)
                self.recordedBefore = joined
                self.pauseFinished(.kept)
            }
        }
    }

    /// The pause has its file: the timer and the progress show exactly what it holds.
    private func pauseFinished(_ outcome: DualVideoMessageStopOutcome) {
        if let before = self.recordedBefore {
            self.recordedDuration = before.duration
            self.timerPanel.setDuration(before.duration)
            self.progressArc.setProgress(CGFloat(before.duration / Self.maxDuration))
        }
        self.carryOut(self.paywallPause?.pauseFinished(outcome))
    }

    // MARK: Camera actions

    private func updateState(_ state: DualRoundVideoState) {
        self.state = state
        if state.isDualEnabled {
            self.hadDual = true
        }
        // The dials belong to the camera in the big circle, where nothing else moves.
        self.dials.forEach { $0.hide() }
        // One animator drives both the screen and the recorded frames.
        let transition = self.pipeline.setState(state, animated: true)
        self.previewView.drive(self.pipeline.animator)
        self.playHaptics(for: transition)
        // The lights go with the cameras on screen: the screen's for the front one, the torch for the back one.
        self.updateLights()
        // (A PiP still under the finger is let go of where it is: its corner may have changed.)
        self.cameraButtons.setPipCorner(self.pipeline.animator.pipCorner, animated: true)
    }

    private func playHaptics(for transition: DualRoundVideoTransition?) {
        guard let transition else {
            return
        }
        let after: (Double, @escaping () -> Void) -> Void = { delay, action in
            DispatchQueue.main.asyncAfter(deadline: .now() + max(0.0, delay), execute: action)
        }
        switch transition.kind {
        case .emerge, .swap:
            // Soft nudge when the circles start moving apart, firm tap when one lands on top.
            after(transition.startDelay) { [weak self] in
                self?.softFeedback.impactOccurred(intensity: 0.55)
            }
            if let delay = transition.layerChangeDelay {
                after(delay + 0.04) { [weak self] in
                    self?.popFeedback.impactOccurred(intensity: 0.85)
                }
            }
        case .tuck:
            after(transition.startDelay) { [weak self] in
                self?.selectionFeedback.impactOccurred()
            }
            if let delay = transition.layerChangeDelay {
                after(delay + 0.12) { [weak self] in
                    self?.softFeedback.impactOccurred(intensity: 0.45)
                }
            }
        case .flip:
            // A light tick as the sticker lifts off, a soft pat as it lies back down.
            after(transition.startDelay) { [weak self] in
                self?.selectionFeedback.impactOccurred(intensity: 0.6)
            }
            after(transition.startDelay + 0.31) { [weak self] in
                self?.softFeedback.impactOccurred(intensity: 0.7)
            }
        case .direct:
            self.softFeedback.impactOccurred(intensity: 0.4)
        }
    }

    @objc private func dualPressed() {
        guard self.phase == .recording || self.phase == .locked else {
            return
        }
        guard self.features.dual == .open else {
            self.cameraButtons.dualButton.lockBadge?.nudge()
            self.offerPremium(.dual)
            return
        }
        self.dismissTooltip()
        var state = self.state
        state.isDualEnabled.toggle()
        self.updateState(state)
        self.cameraButtons.setDualEnabled(state.isDualEnabled, animated: true)
    }

    @objc private func flipPressed() {
        guard self.phase == .recording || self.phase == .locked else {
            return
        }
        self.dismissTooltip()
        self.cameraButtons.spinFlipIcon()
        if self.state.isDualEnabled {
            self.swapCameras()
        } else {
            var state = self.state
            state.mainCamera = state.mainCamera.other
            self.updateState(state)
        }
    }

    /// The circle morphs into the picked shape (on screen and in the message).
    /// The recording progress spiralling into the message's upload ring on send (off for now).
    static let showsSendProgress = false

    /// The shape picked last (remembered between messages and launches).
    private static var lastShape: DualRoundVideoShape {
        get {
            return DualRoundVideoShape(rawValue: UserDefaults.standard.integer(forKey: "DVMLastShape")) ?? .circle
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: "DVMLastShape")
        }
    }

    /// Music from another app plays on while recording, into the message. The host starts it from the app's "pause
    /// music on recording" setting (before the view loads); the music control switches it for this recording.
    public var musicOn = false

    @objc private func musicPressed() {
        let on = !self.musicControl.isOn
        self.musicOn = on
        self.musicControl.setOn(on, animated: true)
        self.selectionFeedback.impactOccurred(intensity: on ? 0.7 : 0.4)
        self.pipeline.setMusicOn(on)
    }

    /// Reactions shown with gestures — off until switched on (remembered).
    private static var gesturesEnabled: Bool {
        get {
            return UserDefaults.standard.bool(forKey: "DVMGestureReactionsOn")
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "DVMGestureReactionsOn")
        }
    }

    @objc private func gesturesPressed() {
        guard self.phase == .recording || self.phase == .locked else {
            return
        }
        // (A tap here is a touch on the circle's controls: they stay a while longer.)
        self.mainDial()?.show()
        guard self.features.effects == .open else {
            self.reactionsButton.lockBadge?.nudge()
            self.offerPremium(.effects)
            return
        }
        switch DualVideoMessageEffectsButtonAction.of(isOn: Self.gesturesEnabled, isBarShown: self.isReactionsBarShown) {
        case .turnOnAndShowSigns:
            self.setGesturesEnabled(true)
            self.showReactionsBar()
        case .showSigns:
            self.selectionFeedback.impactOccurred(intensity: 0.5)
            self.showReactionsBar()
        case .turnOff:
            self.setGesturesEnabled(false)
            self.dismissTooltip()
        }
    }

    private func setGesturesEnabled(_ enabled: Bool) {
        Self.gesturesEnabled = enabled
        self.pipeline.gestureReactionsEnabled = enabled
        self.updateReactionsButton(animated: true)
        self.selectionFeedback.impactOccurred(intensity: enabled ? 0.7 : 0.4)
    }

    /// The effects' bar over the button (a hint on glass), while it is up.
    private weak var reactionsBar: GlassTooltipView?

    private var isReactionsBarShown: Bool {
        return self.tooltip != nil && self.tooltip === self.reactionsBar
    }

    /// The effects' bar: a line of words over the signs — show one to the camera, or tap it here. It stays up a while after
    /// the last touch (and the circle's controls, the button with them).
    private func showReactionsBar() {
        self.dismissTooltip()
        let kinds = DualRoundVideoReaction.Kind.offered
        let bar = GlassTooltipView(content: .picker(title: self.strings.showSignOrTap, signs: kinds.map(\.emoji)))
        bar.onSign = { [weak self, weak bar] index, point in
            guard let self, let bar, index < kinds.count else {
                return
            }
            self.signTapped(kinds[index], from: bar.convert(point, to: self.view))
        }
        bar.onTouch = { [weak self] in
            self?.scheduleTooltipDismissal(after: 5.0)
            self?.mainDial()?.show()
        }
        self.showTooltip(bar, tip: { [unowned self] in
            // (Where the button rests, whatever it is pressed or turned by.)
            let center = self.reactionsButtonCenter
            return CGPoint(x: center.x, y: center.y - self.reactionsButton.bounds.height / 2.0 - 2.0)
        }, leftEdge: nil)
        guard self.tooltip === bar else {
            return
        }
        self.reactionsBar = bar
        self.scheduleTooltipDismissal(after: 6.0)
    }

    /// Taps on the bar burst from either side of the circle in turn, as two hands would.
    private var nextTapFromLeft = false

    /// A sign tapped on the bar: it hops out of the bar down into the circle, gathering speed and growing, and its effect
    /// bursts out of the video where it lands. That moment is the one recorded, so playback bursts as this did.
    private func signTapped(_ kind: DualRoundVideoReaction.Kind, from start: CGPoint) {
        guard self.phase == .recording || self.phase == .locked else {
            return
        }
        self.scheduleTooltipDismissal(after: 5.0)
        let position = CGPoint(x: self.nextTapFromLeft ? 0.34 : 0.66, y: 0.6)
        self.nextTapFromLeft.toggle()
        let frame = self.previewFrame
        let end = CGPoint(x: frame.minX + position.x * frame.width, y: frame.minY + position.y * frame.height)
        let flyer = DualVideoMessageTextView()
        flyer.text = kind.emoji
        flyer.font = UIFont.systemFont(ofSize: 28.0)
        flyer.sizeToFit()
        flyer.center = end
        self.view.addSubview(flyer)
        self.bursts.add(flyer)
        let duration = 0.36
        let path = UIBezierPath()
        path.move(to: start)
        // (Out of the bar a little sideways, then down into the circle.)
        path.addQuadCurve(to: end, controlPoint: CGPoint(x: start.x + (end.x - start.x) * 0.7, y: start.y - 10.0))
        let fly = CAKeyframeAnimation(keyPath: "position")
        fly.path = path.cgPath
        fly.timingFunction = CAMediaTimingFunction(controlPoints: 0.45, 0.0, 0.85, 0.55)
        let grow = CAKeyframeAnimation(keyPath: "transform.scale")
        grow.values = [1.3, 1.7, 1.1]
        grow.keyTimes = [0.0, 0.5, 1.0]
        let group = CAAnimationGroup()
        group.animations = [fly, grow]
        group.duration = duration
        flyer.layer.add(group, forKey: "fly")
        flyer.transform = CGAffineTransform(scaleX: 1.1, y: 1.1)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self, weak flyer] in
            // (It bursts into its effect: swells and goes, as the effect's own signs come out of it.)
            UIView.animate(withDuration: 0.18, delay: 0.0, options: [.curveEaseOut]) {
                flyer?.alpha = 0.0
                flyer?.transform = CGAffineTransform(scaleX: 1.9, y: 1.9)
            } completion: { _ in
                flyer?.removeFromSuperview()
            }
            guard let self, self.phase == .recording || self.phase == .locked else {
                return
            }
            self.showLiveReaction(self.pipeline.addReaction(kind, position: position))
        }
    }

    /// Inside the circle, at its top: just under the outline (lower in a heart's dip), clear of the PiP's corners.
    private var reactionsButtonCenter: CGPoint {
        let frame = self.previewFrame
        let top = self.shapePicker.selected.profile.radius(at: 1.5 * .pi)
        return CGPoint(x: frame.midX, y: frame.midY - frame.width / 2.0 * top + 12.0 + 19.0)
    }

    /// With the circle's dial (a tap on the circle shows them, a while untouched hides them).
    private func updateReactionsShown() {
        let shown = (self.phase == .recording || self.phase == .locked) && (self.dials.contains { $0.isShown } || self.showsReactionsAlone)
        guard shown != self.reactionsButton.isUserInteractionEnabled else {
            return
        }
        self.reactionsButton.isUserInteractionEnabled = shown
        if shown, (self.reactionsButton.layer.presentation()?.opacity ?? 0.0) < 0.05 {
            self.reactionsButton.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        }
        UIView.animate(springDuration: shown ? 0.4 : 0.26, bounce: shown ? 0.25 : 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.reactionsButton.alpha = shown ? 1.0 : 0.0
            self.reactionsButton.transform = shown ? .identity : CGAffineTransform(scaleX: 0.7, y: 0.7)
        }
    }

    private func updateReactionsButton(animated: Bool) {
        let enabled = self.areEffectsOn
        let glyph = UIImage(systemName: enabled ? "hand.thumbsup.fill" : "hand.thumbsup", withConfiguration: DualVideoMessageIcons.symbolConfiguration)?.withRenderingMode(.alwaysTemplate)
        let tint = enabled ? DualVideoMessageColors.dialCurrent : DualVideoMessageColors.dialWhite
        guard animated, let glyph else {
            self.reactionsButton.setGlyph(glyph)
            self.reactionsButton.tintColor = tint
            return
        }
        // The glyph swaps (filled or empty) under a nod, not on a symbol's own transition, which waits for the render server
        // on the main thread (a third of a second, measured by the prototype); the colour follows.
        self.reactionsButton.setGlyph(glyph)
        UIView.animate(withDuration: 0.22, delay: 0.0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.reactionsButton.tintColor = tint
        }
        // Switched on, the thumb gives a little nod up, swelling as it fills; off, it drops a little.
        Nudge.add("transform.rotation.z", peak: enabled ? 0.4 : -0.22, to: self.reactionsButton.glyphView.layer)
        Nudge.add("transform.scale", peak: enabled ? 0.2 : -0.1, to: self.reactionsButton.glyphView.layer)
    }

    /// A sign while recording (a thumbs-up, a laugh…): its effect bursts out of the circle from the hand or the
    /// mouth, over everything.
    private func showLiveReaction(_ reaction: DualRoundVideoReaction) {
        guard self.phase == .recording || self.phase == .locked else {
            return
        }
        self.burst(reaction)
        self.selectionFeedback.impactOccurred(intensity: 0.8)
    }

    /// The reactions' bursts on screen (they fade with the controls when the screen goes, not with the screen).
    private let bursts = NSHashTable<UIView>.weakObjects()

    private func burst(_ reaction: DualRoundVideoReaction) {
        guard !self.isCircleAway else {
            return
        }
        if let view = ReactionEffects.play(reaction.kind, in: self.view, circle: self.previewFrame, from: reaction.position, spreadTowardsX: self.previewFrame.midX) {
            self.bursts.add(view)
        }
    }

    private func shapePicked(_ shape: DualRoundVideoShape) {
        guard self.phase == .recording || self.phase == .locked else {
            return
        }
        let isOpen = self.features.shapes == .open
        guard isOpen || shape == .circle else {
            self.offerPremium(.shapes, focus: shape)
            return
        }
        self.dismissTooltip()
        if isOpen {
            Self.lastShape = shape
        }
        self.pipeline.setShape(shape)
        self.previewView.drive(self.pipeline.animator)
        self.followShape(shape)
        self.selectionFeedback.impactOccurred(intensity: 0.6)
    }

    /// What goes round the circle follows it into `shape`.
    private func followShape(_ shape: DualRoundVideoShape) {
        // The progress under the circle keeps its distance from the outline as it morphs (and so do the dials).
        let animator = self.pipeline.animator
        self.progressArc.followShape { time in
            return animator.shape(at: time)
        }
        self.dials.forEach { $0.followMotion() }
        self.cameraButtons.setShape(shape, animated: true)
        // The reactions button keeps under the outline's top as it morphs.
        let center = self.reactionsButtonCenter
        UIView.animate(springDuration: 0.45, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.reactionsButton.center = center
        }
    }

    private func swapCameras() {
        guard self.state.isDualEnabled, self.phase == .recording || self.phase == .locked else {
            return
        }
        var state = self.state
        state.mainCamera = state.mainCamera.other
        self.updateState(state)
    }

    // MARK: Zoom and masks

    private var dials: [DialControlView] {
        return [self.zoomControl, self.maskControl]
    }

    /// While recording, the big circle's dial: the back camera's zoom (once the camera knows its lenses, if it
    /// zooms at all), the front camera's masks.
    private func mainDial() -> DialControlView? {
        guard self.phase == .recording || self.phase == .locked else {
            return nil
        }
        guard self.state.mainCamera == .back else {
            return self.maskControl
        }
        let zoom = self.pipeline.source.backZoom
        guard zoom.isZoomable else {
            return nil
        }
        self.zoomControl.configure(.zoom(zoom))
        return self.zoomControl
    }

    @objc private func tappedOutsideIsland() {
        // (The paywall opens over the island as it is, and closes over it.)
        guard self.paywall == nil else {
            return
        }
        self.shapePicker.setExpanded(false)
    }

    /// A tap on the big circle: its dial's buttons (again: away).
    private func mainCircleTapped() {
        guard let dial = self.mainDial() else {
            // (No dial for this camera: the reactions button alone.)
            self.showsReactionsAlone.toggle()
            self.updateReactionsShown()
            return
        }
        if dial.isShown {
            dial.hide()
        } else {
            dial.show()
        }
    }

    @objc private func dialHeld(_ recognizer: UILongPressGestureRecognizer) {
        // (The dials lie over the whole view.)
        let x = recognizer.location(in: self.view).x
        switch recognizer.state {
        case .began:
            self.dismissTooltip()
            self.heldDial = self.mainDial()
            self.heldDial?.beginDial(atX: x)
        case .changed:
            self.heldDial?.moveDial(toX: x)
        default:
            self.heldDial?.endDial()
            self.heldDial = nil
        }
    }

    @objc private func zoomPinched(_ recognizer: UIPinchGestureRecognizer) {
        if recognizer.state == .began {
            self.dismissTooltip()
        }
        self.zoomControl.pinch(recognizer)
    }

    // MARK: Dragging the PiP

    /// A point of the preview (its coordinates) on the small circle in front.
    private func isOnPip(_ point: CGPoint) -> Bool {
        let layout = self.pipeline.animator.layout(at: CACurrentMediaTime())
        let square = DualRoundVideoLayout.square(in: self.previewView.bounds)
        let normalized = CGPoint(x: (point.x - square.minX) / square.width, y: (point.y - square.minY) / square.height)
        let pip = layout[self.state.mainCamera.other]
        guard pip.alpha > 0.5, pip.scale < 0.9 else {
            return false
        }
        // A little more than the circle itself: it is small, and the finger covers it.
        return hypot(normalized.x - pip.center.x, normalized.y - pip.center.y) <= pip.radius + 10.0 / square.width
    }

    private func beginPipDrag(at touch: CGPoint) {
        guard let center = self.pipeline.beginPipDrag() else {
            return
        }
        // (From where the finger is now — it has moved a little before a pan begins — so the PiP doesn't jump that.)
        self.pipDragOrigin = (touch, center)
        self.dismissTooltip()
        self.previewView.drive(self.pipeline.animator)
        self.selectionFeedback.impactOccurred(intensity: 0.4)
    }

    @objc private func handlePipDrag(_ recognizer: UIPanGestureRecognizer) {
        if recognizer.state == .began {
            self.beginPipDrag(at: recognizer.location(in: self.previewView))
        }
        guard self.pipDragOrigin != nil else {
            return
        }
        // (The dials stay under it wherever it goes.)
        self.dials.forEach { $0.followMotion() }
        let side = DualRoundVideoLayout.square(in: self.previewView.bounds).width
        switch recognizer.state {
        case .began, .changed:
            guard let origin = self.pipDragOrigin, side > 0.0 else {
                return
            }
            // The PiP stays under the finger where it took hold of it.
            let location = recognizer.location(in: self.previewView)
            self.pipeline.updatePipDrag(center: CGPoint(x: origin.center.x + (location.x - origin.touch.x) / side, y: origin.center.y + (location.y - origin.touch.y) / side))
        default:
            self.pipDragOrigin = nil
            let velocity = recognizer.velocity(in: self.previewView)
            let corner = self.pipeline.endPipDrag(velocity: CGPoint(x: velocity.x / max(side, 1.0), y: velocity.y / max(side, 1.0)))
            self.previewView.drive(self.pipeline.animator)
            // The Dual icon's small circle flies round to the same corner as the PiP lands in it.
            self.cameraButtons.setPipCorner(corner, animated: true)
            // A soft click as it lands in the corner.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { [weak self] in
                self?.softFeedback.impactOccurred(intensity: 0.5)
            }
        }
    }

    // MARK: Recording gesture (forwarded by the host)

    /// iOS scroll-view style resistance.
    private static func rubberBand(_ offset: CGFloat, limit: CGFloat) -> CGFloat {
        let value = (1.0 - 1.0 / (abs(offset) * 0.55 / limit + 1.0)) * limit
        return offset < 0.0 ? -value : value
    }

    /// Finger velocity (pt/s) from the last ~80 ms of samples.
    private var gestureVelocity: CGPoint {
        guard let last = self.gestureSamples.last, let first = self.gestureSamples.first(where: { last.time - $0.time < 0.08 }), last.time - first.time > 0.001 else {
            return .zero
        }
        let dt = CGFloat(last.time - first.time)
        return CGPoint(x: (last.translation.x - first.translation.x) / dt, y: (last.translation.y - first.translation.y) / dt)
    }

    public func updateRecordingGesture(translation: CGPoint) {
        guard self.phase == .recording, self.isViewLoaded else {
            return
        }
        let now = CACurrentMediaTime()
        self.gestureSamples.append((now, translation))
        self.gestureSamples.removeAll(where: { now - $0.time > 0.2 })

        let dx = min(0.0, translation.x)
        let dy = min(0.0, translation.y)
        // Left to cancel or up to lock, whichever way it mostly goes — blended across the diagonal, so a slide that
        // wavers between the two never throws the button (or the panels) from one to the other in a frame. The button
        // stays under the finger; the hint and the lock follow with resistance.
        let cancelling = smoothstep(0.38, 0.62, abs(dx) / max(abs(dx) + abs(dy), 0.001))
        let locking = 1.0 - cancelling
        let progress = min(1.0, -dy / Self.lockThreshold) * locking
        self.timerPanel.slideOffset = Self.rubberBand(dx * cancelling, limit: 110.0)
        self.recordButton.transform = CGAffineTransform(translationX: dx * cancelling, y: max(dy, -Self.lockThreshold) * locking)
        self.lockPanel.lockProgress = progress
        self.sizeLockPanel()
        // "Play once" is out over the lock (with all the buttons, from the start): beside a row it goes up before it,
        // keeping the gap; in a column, with the others over it, the lock goes up only as far as the gap under it.
        var lift = Self.rubberBand(dy * locking, limit: 36.0)
        var lifted: CGFloat = 0.0
        if self.showsViewOnce {
            if self.isColumn {
                let gap = self.lockPanelCenter.y - self.lockPanel.preferredHeight / 2.0 - self.viewOnceFrame.maxY
                lift = max(lift, -max(0.0, gap - 4.0))
            } else {
                lifted = lift
            }
        }
        self.lockPanel.transform = CGAffineTransform(translationX: 0.0, y: lift)
        self.viewOnceButton.transform = CGAffineTransform(translationX: 0.0, y: lifted)
        if -dx * cancelling > Self.cancelThreshold {
            self.cancelRecording(.heldCancelled)
        } else if progress >= 1.0 {
            self.lockRecording()
        }
    }

    /// The finger is lifted: the recording it holds is sent, with no preview (that is for one locked and stopped).
    public func sendHeldRecording() {
        guard self.takes(.fingerLifted) else {
            return
        }
        self.sendRecording()
    }

    /// The chat ends the recording the finger holds without sending it: it stops into the preview.
    public func stopHeldRecording() {
        self.stopRecording(.fingerLifted)
    }

    /// Another finger taps the lock while one holds the chat's button: locked as by sliding up to it, and the chat locks
    /// its button too (`onLockedByTap`), so that lifting the finger on it neither sends nor stops.
    private func lockTapped() {
        guard Self.lockTapLocks(isHeld: self.phase == .recording, hasPaywall: self.paywall != nil) else {
            return
        }
        self.lockRecording()
        self.onLockedByTap?()
    }

    public func lockRecording() {
        guard self.phase == .recording else {
            return
        }
        // Locked right at presentation (tap to record): lay out and start the appearance first,
        // so nothing animates from a not-yet-laid-out frame.
        if self.isViewLoaded && !self.didAnimateIn {
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
        self.phase = .locked
        self.lockFeedback.impactOccurred()
        self.lockPanel.setLocked(true)
        self.timerPanel.setLocked(true)
        self.recordButton.setSendIcon(true)

        // Snap back, continuing the finger's momentum (it overshoots a little upwards first).
        let offset = self.recordButton.transform.ty
        let velocity = abs(offset) > 1.0 ? max(-8.0, min(8.0, self.gestureVelocity.y / -offset)) : 0.0
        // ("Play once" is out already, with the other buttons: its hint, the first few times, once the stop has formed.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.offerViewOnceHint()
        }
        UIView.animate(springDuration: 0.38, bounce: 0.12, initialSpringVelocity: velocity, delay: 0.0, options: Self.interactive) {
            self.recordButton.transform = .identity
            self.lockPanel.transform = .identity
            self.viewOnceButton.transform = .identity
        }
    }

    @objc private func recordButtonTapped(_ recognizer: UITapGestureRecognizer) {
        // (On this screen's own view, so it sees the paywall's touches too: "subscribe" lies over the button.)
        guard self.paywall == nil else {
            return
        }
        let point = recognizer.location(in: self.view)
        let center = self.recordButtonCenter
        let distance = hypot(point.x - center.x, point.y - center.y)
        switch self.phase {
        case .locked where distance < 45.0:
            self.stopRecording(.stopTapped)
        case .preview where hypot(point.x - self.sendButtonCenter.x, point.y - self.sendButtonCenter.y) < 24.0:
            self.sendPressed()
        default:
            break
        }
    }

    @objc private func stopPressed() {
        // (Stopped already, the stop is turning into "continue recording" — and does that.)
        guard self.phase != .preview else {
            self.resumePressed()
            return
        }
        self.stopRecording(.stopTapped)
    }

    @objc private func cancelPressed() {
        self.cancelRecording(.cancelTapped)
    }

    /// `duration`: of the part being recorded (the message goes on from what was recorded before it).
    private func durationUpdated(_ duration: Double) {
        guard self.phase == .recording || self.phase == .locked, !self.isPaused else {
            return
        }
        let total = (self.recordedBefore?.duration ?? 0.0) + duration
        self.recordedDuration = total
        self.timerPanel.setDuration(total)
        self.progressArc.setProgress(CGFloat(total / Self.maxDuration))
        // (Under the paywall, opened before there was anything to keep: now there is.)
        if let action = self.paywallPause?.durationUpdated(total) {
            self.carryOut(action)
            return
        }
        if total >= Self.maxDuration {
            self.stopRecording(.timeLimit)
        }
    }

    // MARK: Stop / cancel

    private func stopRecording(_ request: DualVideoMessageEndRequest) {
        guard self.takes(request) else {
            return
        }
        // Let go before there is anything to keep (a quick press): back into the button at once, from wherever the
        // circle has got to, without waiting for the file.
        if self.recordedBefore == nil, !DualVideoMessageStopOutcome.isLongEnough(self.recordedDuration) {
            self.cancelRecording(request)
            return
        }
        // A PiP still under the finger lands in its corner.
        self.pipPan.isEnabled = false
        self.dials.forEach { $0.hide() }
        self.phase = .finishing
        // (Stopped from a pause: what it kept is all there is, and the stop below finds no new part.)
        self.isPaused = false
        self.paywallPause = nil
        self.selectionFeedback.impactOccurred(intensity: 0.6)
        self.dismissTooltip()
        self.freezeForStop()
        // At once, from where it all is as the stop is pressed — not when the file is ready (a beat later, a hitch): the
        // controls under the buttons go where the preview has them; a row pours into the trash ("Острова должны улетать
        // в остров корзины, как раньше"), and the bar makes room for it; a column pours into "play once" under it.
        self.settleIntoPreviewPlaces()
        if self.isColumn {
            self.pourButtonsIntoPlayOnce()
        } else {
            self.pourButtonsIntoTrash()
        }
        self.beginBarMorph()
        // (Recorded on after a stop: the new part's pictures go after the ones there.)
        let base = self.recordedBefore?.duration
        let picturesBefore = self.stripPictures.count
        // (What there was, for its file when the screen is gone by the time this part's is written.)
        let partBefore = self.recordedBefore
        self.pipeline.stopRecording(thumbnails: { [weak self] part in
            guard let self else {
                return
            }
            if base == nil {
                self.stripPictures = []
            }
            self.stripPictures += part.map { ((base ?? 0.0) + $0.time, $0.image) }
        }) { [weak self] recording in
            guard let self else {
                // Nothing holds the files any more.
                for url in [recording?.url, partBefore?.url].compactMap({ $0 }) {
                    try? FileManager.default.removeItem(at: url)
                }
                return
            }
            // (Not while the paywall's circle still shows them: they stop when it is home.)
            if !self.isCircleAway {
                self.pipeline.stopCapture()
            }
            let before = self.recordedBefore
            self.recordedBefore = nil
            let outcome = recording.map { DualVideoMessageStopOutcome.of(fileWritten: $0.url != nil, duration: $0.duration, earlierPartKept: before != nil) } ?? .discarded
            guard outcome == .kept, let recording, let url = recording.url else {
                if let url = recording?.url {
                    try? FileManager.default.removeItem(at: url)
                }
                // (A lost one: its file failed as it was released or finished, and nothing said it while it ran.)
                self.reportLostTake(self.lostTakeReporter.stopped(outcome: outcome, earlierPartKept: before != nil))
                if DualVideoMessageTakeEnd.afterStop(outcome, earlierPartKept: before != nil) == .preview, let before {
                    // Gone on for a moment only: back to what there was (its pictures only in the strip).
                    self.forgetStripPictures(keepingFirst: picturesBefore)
                    self.transitionToPreview(duration: before.duration)
                    self.present(before)
                } else {
                    self.dismissIntoRecordButton()
                }
                return
            }
            let part = Result(url: url, duration: recording.duration, shapes: recording.shapes, metadata: recording.metadata)
            guard let before else {
                self.transitionToPreview(duration: part.duration)
                self.present(part)
                return
            }
            // Recorded on after a stop: the new part goes onto the end of what there was, into one file again
            // (meanwhile the frozen picture, its last frame, stays; anything tapped waits for it).
            self.transitionToPreview(duration: before.duration + part.duration)
            Self.join([before, part]) { [weak self] joined in
                guard let self, self.phase == .preview else {
                    // The screen went meanwhile: nothing holds the parts or their join any more (what there was is
                    // no longer `recordedBefore`, and no result was shown).
                    for url in [joined?.url, before.url, part.url].compactMap({ $0 }) {
                        try? FileManager.default.removeItem(at: url)
                    }
                    return
                }
                guard let joined else {
                    // (Not expected: a pass-through copy of the two.) What there was stays; the new part goes, and is
                    // said to be lost, as a writer's failure is — its pictures from the strip too.
                    try? FileManager.default.removeItem(at: part.url)
                    self.reportLostTake(self.lostTakeReporter.joinFailed())
                    self.forgetStripPictures(keepingFirst: picturesBefore)
                    self.showStripPictures(duration: before.duration)
                    self.present(before)
                    return
                }
                for url in [before.url, part.url] {
                    try? FileManager.default.removeItem(at: url)
                }
                self.present(joined)
            }
        }
    }

    /// Let go while recording: the message goes as it is, straight from the camera. The controls go at once; the picture,
    /// frozen on the frame the file ends with, follows as soon as the file is written. (A recording the finger holds has no
    /// part from before: "continue recording" goes on locked.)
    private func sendRecording() {
        // Let go before there is anything to keep (a quick press): back into the button at once.
        if !DualVideoMessageStopOutcome.isLongEnough(self.recordedDuration) {
            self.cancelRecording(.fingerLifted)
            return
        }
        self.pipPan.isEnabled = false
        self.dials.forEach { $0.hide() }
        // (Sent or back into the button, the chat is seen again: no picture of it while the file finishes.)
        self.letChatGo()
        self.phase = .finishing
        self.popFeedback.impactOccurred(intensity: 0.6)
        self.dismissTooltip()
        self.freezeForStop()
        self.dematerializeControls()
        self.pipeline.stopRecording(thumbnails: { _ in }) { [weak self] recording in
            guard let self else {
                // Nothing holds the file any more.
                if let url = recording?.url {
                    try? FileManager.default.removeItem(at: url)
                }
                return
            }
            self.pipeline.stopCapture()
            let outcome = recording.map { DualVideoMessageStopOutcome.of(fileWritten: $0.url != nil, duration: $0.duration, earlierPartKept: false) } ?? .discarded
            guard DualVideoMessageTakeEnd.afterRelease(outcome) == .send, let recording, let url = recording.url else {
                if let url = recording?.url {
                    try? FileManager.default.removeItem(at: url)
                }
                self.reportLostTake(self.lostTakeReporter.stopped(outcome: outcome, earlierPartKept: false))
                self.dismissIntoRecordButton()
                return
            }
            var result = Result(url: url, duration: recording.duration, shapes: recording.shapes, metadata: recording.metadata)
            result.isViewOnce = self.isViewOnce
            self.dismiss(flyTo: self.onSend?(result, nil))
        }
    }

    /// The host says the take was lost, once a take (`lostTakeReporter`): from the writer's failure while it records,
    /// from its stop when the file failed as it was released or finished, or when a part recorded on can't be joined.
    private func reportLostTake(_ report: DualVideoMessageLostTakeReport?) {
        guard let report else {
            return
        }
        self.onRecordingFailed?(report)
    }

    /// Cancels the recording only while the finger still holds it: once it is locked the finger's slides no longer
    /// count, as `updateRecordingGesture` already has it.
    public func cancelHeldRecording() {
        self.cancelRecording(.heldCancelled)
    }

    /// Cancels a recording under way (held or locked); does nothing once it has stopped.
    private func cancelRecording(_ request: DualVideoMessageEndRequest) {
        guard self.takes(request) else {
            return
        }
        self.pipPan.isEnabled = false
        self.dials.forEach { $0.hide() }
        self.phase = .finishing
        self.freezeForStop()
        self.pipeline.cancelRecording()
        self.pipeline.stopCapture()
        // Cancelled after a stop and more: all of it goes.
        if let before = self.recordedBefore {
            self.recordedBefore = nil
            try? FileManager.default.removeItem(at: before.url)
        }
        self.dismissIntoRecordButton()
    }

    /// The picture freezes on the frame the file ends with (the pipeline stops taking frames at the same
    /// moment), the camera buttons go inert, and everything the finger slid springs back to rest.
    private func freezeForStop() {
        // (A circle still coming out keeps coming — or turns back, if this goes nowhere.)
        self.previewView.isRenderingPaused = true
        // (The shapes' island stays as it is, open or not: the row pours into the trash from where it is, all at once —
        // "По стопу должно схлопываться все сразу", not closing up first and pouring after.)
        self.shapePicker.isUserInteractionEnabled = false
        self.shapePicker.cancelTouches()
        self.shapePicker.holdsStill = true
        self.reactionsButton.isUserInteractionEnabled = false
        UIView.animate(springDuration: 0.26, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.reactionsButton.alpha = 0.0
            self.reactionsButton.transform = CGAffineTransform(scaleX: 0.7, y: 0.7)
        }
        self.musicControl.isUserInteractionEnabled = false
        UIView.animate(springDuration: 0.26, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.musicControl.alpha = 0.0
            self.musicControl.transform = CGAffineTransform(scaleX: 0.85, y: 0.85)
        }
        self.cameraButtons.isUserInteractionEnabled = false
        self.flashButton.isUserInteractionEnabled = false
        self.endFlashLevel(animated: false)
        self.updateLights()
        self.lockPanel.lockProgress = 0.0
        self.timerPanel.slideOffset = 0.0
        UIView.animate(springDuration: 0.34, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.recordButton.transform = .identity
            self.lockPanel.transform = .identity
            self.viewOnceButton.transform = .identity
            self.timerPanel.layoutIfNeeded()
            // (Stretched by the slide, it closes back into the circle.)
            self.sizeLockPanel()
            self.lockPanel.layoutIfNeeded()
        }
    }

    private func runPendingPreviewAction() {
        let action = self.pendingPreviewAction
        self.pendingPreviewAction = nil
        action?()
    }

    // MARK: Preview (Figma DualVideoMessage_3)

    private func setupPreviewControls() {
        // The glyph is split into lid + bin so the lid can open when the circle is deleted.
        self.trashIcon.tintColor = DualVideoMessageColors.primaryText
        self.trashIcon.frame = .zero
        self.trashIcon.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.trashButton.addSubview(self.trashIcon)
        self.trashButton.isUserInteractionEnabled = false
        let trashTap = UITapGestureRecognizer(target: self, action: #selector(self.trashPressed))
        trashTap.cancelsTouchesInView = false
        self.trashBackground.addGestureRecognizer(trashTap)

        self.resumeButton.accessibilityLabel = self.strings.continueRecording
        self.resumeButton.addTarget(self, action: #selector(self.resumePressed), for: .touchUpInside)
        self.timeline.onTrim = { [weak self] kept, handle in
            self?.trimMoved(kept, handle: handle)
        }

        for view in [self.trashBackground, self.timeline, self.resumeButton] as [UIView] {
            view.alpha = 0.0
            self.view.addSubview(view)
        }
        // The trash's icon in its glass: it swells with it under a finger.
        self.trashButton.alpha = 0.0
        self.trashBackground.contentView.addSubview(self.trashButton)
    }

    /// Stop: the bar makes room for the trash at once, as the row pours into it (a column's comes up on its own). The
    /// timer's words go, and its glass —
    /// with the timeline's, unseen yet, from the timer's place — goes into the timeline's place on one spring, so they are
    /// the same glass in the same place all the way; the timeline's takes over as soon as the words are gone, and the strip
    /// comes in on the way, not after the glass has come to rest. (Started with the preview, once the file was written,
    /// the bar still filled the trash's place as the row came down into it: "вот у тебя проходит через основной".)
    private func beginBarMorph() {
        // A clean strip for this message (from the last preview there may be its frames, handles and length still, when
        // the recording was stopped again at once), with what there is of it so far: the file gives the rest.
        self.timeline.reset()
        self.timeline.setDuration(self.recordedDuration)
        self.showStripPictures(duration: self.recordedDuration)
        // (Trimming waits for the player: until it is on screen there is nothing to trim.)
        self.timeline.isUserInteractionEnabled = false
        let timelineFrame = self.timelineFrame
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.timerPanel.setContentAlpha(0.0)
        }
        let timerFrame = self.timerPanel.frame
        UIView.performWithoutAnimation {
            self.timeline.bounds = CGRect(origin: .zero, size: timerFrame.size)
            self.timeline.center = CGPoint(x: timerFrame.midX, y: timerFrame.midY)
            self.timeline.layoutIfNeeded()
        }
        // (Quick: the row comes down into the room it leaves — round its corner as it goes, never through it.)
        UIView.animate(springDuration: 0.3, bounce: 0.06, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.timerPanel.frame = timelineFrame
            self.timerPanel.layoutIfNeeded()
            self.timeline.bounds = CGRect(origin: .zero, size: timelineFrame.size)
            self.timeline.center = CGPoint(x: timelineFrame.midX, y: timelineFrame.midY)
            self.timeline.layoutIfNeeded()
        }
        self.timeline.setContentAlpha(1.0)
        self.timeline.setContentScale(1.0)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            // (The file may still be on its way: the preview follows.)
            guard let self, self.phase == .finishing || self.phase == .preview else {
                return
            }
            self.timeline.alpha = 1.0
            self.timerPanel.alpha = 0.0
            self.timeline.showContent()
        }
    }

    /// Stop: the controls under the camera's buttons go where the preview has them, at the stop itself — the big button
    /// falls into the send capsule, the stop drops into "continue recording"'s place over it and turns into that button,
    /// and "play once" rides down a beat behind it into its place over that one — in one motion with the buttons' pour
    /// and the bar's way into the timeline. (Begun once the file was written, they came a beat after the rest: "в 2 этапа
    /// с затыком".) A column's buttons pour into "play once" as it gets there.
    private func settleIntoPreviewPlaces() {
        guard !self.isButtonInStrip else {
            return
        }
        let resumeFrame = self.resumeButtonFrame
        // (As long as it can be, there is nothing to continue: the stop goes, and "play once" comes down into the place.)
        let turnsIntoResume = Self.offersToContinue(kept: self.recordedDuration)
        self.offersToContinue = turnsIntoResume
        self.isStopHandedOver = false
        self.isResumeShown = turnsIntoResume
        // (Held and let go: the lock becomes the locked stop, so it turns into "continue recording" without its padlock.)
        self.lockPanel.settleLocked()
        UIView.animate(springDuration: 0.4, bounce: 0.06, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.recordButton.center = self.sendButtonCenter
        }
        self.isButtonInStrip = true
        if self.showsViewOnce {
            // (Shrinking with it, as it does, into the preview's size.)
            UIView.animate(springDuration: 0.46, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.03, options: Self.interactive) {
                self.layoutViewOnce()
                self.viewOnceButton.layoutIfNeeded()
            }
            self.updateViewOnceInk()
        }
        if turnsIntoResume {
            // The stop turns into "continue recording": its glass drops into that button's place right above the send
            // button, shrinking, and lands with a little give; its square turns into that button's glyph.
            UIView.animate(springDuration: 0.46, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.placeStop(in: resumeFrame)
            }
            self.lockPanel.setResume(true, animated: true)
        } else {
            // It goes where it is, as the controls do when the screen goes (`dematerializeControls`).
            UIView.animate(springDuration: 0.22, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.lockPanel.background.setMaterialized(false)
                self.lockPanel.setContentAlpha(0.0)
                self.lockPanel.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
            }
        }
        // The big button falls into the small send capsule, landing with a careful bounce.
        self.recordButton.morphToSendButton()
    }

    /// (Inside an animation block, it rides there.)
    private func placeStop(in frame: CGRect) {
        self.lockPanel.bounds = CGRect(origin: .zero, size: frame.size)
        self.lockPanel.center = CGPoint(x: frame.midX, y: frame.midY)
        self.lockPanel.layoutIfNeeded()
    }

    /// Settled, the stop hands over to the real "continue recording" (the same look, the same place) — or, gone for want
    /// of room, waits there unseen as that button's glass, to turn back into the stop should a trimmed message be
    /// recorded on.
    private func handStopOver() {
        self.lockPanel.alpha = 0.0
        self.resumeButton.alpha = self.isResumeShown ? 1.0 : 0.0
        if !self.isResumeShown {
            UIView.performWithoutAnimation {
                self.lockPanel.transform = .identity
                self.lockPanel.background.setMaterialized(true)
                self.placeStop(in: self.resumeButtonFrame)
                self.lockPanel.setResume(true, animated: false)
                // (Away already now, not as it comes: it comes from what is on the screen by then.)
                self.applyResumeShown(false)
            }
        }
        self.isStopHandedOver = true
        // (The length settled only later, a part of it lost: as it is now.)
        self.setResumeShown(self.offersToContinue)
    }

    /// Whether a message this long can be recorded on: within a second of the longest there is no room for a part.
    static func offersToContinue(kept duration: Double) -> Bool {
        return duration < Self.maxDuration - 1.0
    }

    /// The message is this long now (its file is there, or it is being trimmed): "continue recording" comes or goes with
    /// the room for more, "play once" making room for it or taking its place.
    private func updateOffersToContinue(kept duration: Double) {
        let offers = Self.offersToContinue(kept: duration)
        guard offers != self.offersToContinue else {
            return
        }
        self.offersToContinue = offers
        if self.showsViewOnce {
            UIView.animate(springDuration: 0.4, bounce: 0.14, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.layoutViewOnce()
                self.viewOnceButton.layoutIfNeeded()
                self.layoutTooltip()
            }
        }
        if self.isStopHandedOver {
            self.setResumeShown(offers)
        }
    }

    /// Its glass materializes in its place, or thins to nothing, its glyph with it, as every island's does.
    private func setResumeShown(_ shown: Bool) {
        guard shown != self.isResumeShown else {
            return
        }
        self.isResumeShown = shown
        let button = self.resumeButton
        button.isUserInteractionEnabled = shown
        if shown {
            button.alpha = 1.0
            UIView.animate(springDuration: 0.42, bounce: 0.14, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.applyResumeShown(true)
            }
        } else {
            UIView.animate(springDuration: 0.22, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.applyResumeShown(false)
            } completion: { [weak self] _ in
                // (Come back meanwhile, it stays.)
                guard let self, !self.isResumeShown else {
                    return
                }
                button.alpha = 0.0
            }
        }
    }

    private func applyResumeShown(_ shown: Bool) {
        self.resumeButton.glass.setMaterialized(shown)
        self.resumeButton.glyphView.alpha = shown ? 1.0 : 0.0
        self.resumeButton.transform = shown ? .identity : CGAffineTransform(scaleX: 0.86, y: 0.86)
    }

    /// The file is written: the preview takes over. Its controls have been on their way since the stop — the timer into
    /// the timeline (`beginBarMorph`), the camera's buttons into the trash or, a column's, into "play once"
    /// (`pourButtonsIntoTrash`, `pourButtonsIntoPlayOnce`), the rest into their places (`settleIntoPreviewPlaces`). The message itself comes with `present` (at once, or once the parts
    /// recorded are joined into one file).
    private func transitionToPreview(duration: Double) {
        self.timeline.setDuration(duration)
        // Its frames at once, from the pictures taken while recording: the strip comes in as soon as the island is up.
        self.showStripPictures(duration: duration)
        // (Settled at the stop already; at once here if it came some other way.)
        self.settleIntoPreviewPlaces()
        self.updateOffersToContinue(kept: duration)
        self.layoutViews()
        self.phase = .preview
        if self.showsViewOnce {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.offerViewOnceHint()
            }
        } else {
            self.layoutViewOnce()
            self.viewOnceIcon.tintColor = self.viewOnceInk(on: self.viewOnceIcon.isOn)
            self.showViewOnceIsland(delay: 0.24)
        }
        // Settled, both hand over to the real buttons (the same look, the same place): the send button is the
        // timeline island's own, in its glass, and swells with it under a finger.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.62) { [weak self] in
            guard let self, self.phase == .preview else {
                return
            }
            self.timeline.setSendShown(true)
            self.recordButton.alpha = 0.0
            self.handStopOver()
        }
    }

    /// A player that reports ready takes over the preview (hides the frozen picture and is shown) only while it is
    /// the preview's current player, not yet shown, and the screen is still in the preview. An old player's report
    /// (a slow one handed over by the safety net, then a new part under 0.3 s discarded and `present(before)` again)
    /// must not hide the frozen preview the new player is to replace.
    static func takesOver(isCurrentPlayer: Bool, isPlayerShown: Bool, isPreview: Bool) -> Bool {
        return isCurrentPlayer && !isPlayerShown && isPreview
    }

    /// The message in the preview: the player takes over from the frozen picture (it starts on the very same last
    /// frame, then plays from the start), the timeline gets its frames, the reactions burst out again.
    private func present(_ result: Result) {
        self.result = result
        self.updateOffersToContinue(kept: result.duration)
        self.timeline.setDuration(result.duration)
        // (Read back from the file only if there were no pictures from the recording.)
        if self.stripPictures.isEmpty {
            self.loadTimelineFrames(result)
        }

        // The player starts on the recording's last frame — the same picture as the frozen live preview —
        // so swapping them is invisible; playback from the start begins a moment later.
        let playerView = RoundVideoPlayerView(url: result.url, metadata: result.metadata, holdLastFrame: true)
        playerView.bounds = self.previewView.bounds
        playerView.center = self.previewView.center
        playerView.alpha = 0.0
        playerView.isHidden = self.isCircleAway
        self.view.insertSubview(playerView, aboveSubview: self.previewView)
        self.playerView = playerView
        // The progress under the circle keeps to the outline the message plays with — its shapes change as it
        // loops — until the preview is left (then it stays in the shape it has, for the flight away).
        if !result.shapes.isCircle {
            let animator = self.pipeline.animator
            self.progressArc.followShape { [weak self, weak playerView] time in
                let profile: DualRoundVideoShapeProfile
                if let self, self.isPlayerShown, let playerView {
                    profile = playerView.displayedProfile(atDisplay: time)
                } else {
                    // (Still the frozen last frame.)
                    profile = animator.shape(at: time).profile
                }
                return (profile, self?.phase == .preview)
            }
        }
        // The reactions burst out again as the preview plays past them.
        self.reactionReplay = ReactionReplay(reactions: result.reactions, time: { [weak self, weak playerView] in
            guard let playerView else {
                return nil
            }
            // (Not while a handle is trimming: the picture jumps about.)
            return self?.trimHandle != nil ? .nan : playerView.currentTime
        }, play: { [weak self] reaction in
            // (Not while the send menu has the circle: they would burst from where it was, under the menu.)
            guard let self, self.phase == .preview, self.circleLoan == nil else {
                return
            }
            self.burst(reaction)
        })
        // The player takes over only once it holds the last frame (normally within ~100 ms).
        playerView.onReady = { [weak self, weak playerView] in
            guard let self, let playerView, Self.takesOver(isCurrentPlayer: self.playerView === playerView, isPlayerShown: self.isPlayerShown, isPreview: self.phase == .preview) else {
                return
            }
            guard !playerView.hasFailed else {
                // The file can't be played: the frozen preview stays, and so does whatever was tapped.
                self.isHandedOver = true
                self.runPendingPreviewAction()
                self.dissolveLandedCircle()
                return
            }
            UIView.animate(withDuration: 0.1, delay: 0.0, options: [.allowUserInteraction]) {
                playerView.alpha = 1.0
            } completion: { _ in
                guard Self.takesOver(isCurrentPlayer: self.playerView === playerView, isPlayerShown: self.isPlayerShown, isPreview: self.phase == .preview) else {
                    // Sent or deleted meanwhile (on the frozen preview: that one is what leaves the screen), or
                    // replaced by another preview's player: this one changes nothing.
                    playerView.alpha = 0.0
                    return
                }
                self.previewView.alpha = 0.0
                self.isPlayerShown = true
                self.isHandedOver = true
                self.timeline.isUserInteractionEnabled = true
                self.runPendingPreviewAction()
                // (The circle back from the paywall over it goes into it now.)
                self.dissolveLandedCircle()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self, weak playerView] in
                // (Not once it has been sent or left — it flies off on the frame it holds — nor under a handle.)
                guard let self, let playerView, self.phase == .preview, self.playerView === playerView, self.trimHandle == nil else {
                    return
                }
                // (The circle still on its way back from the paywall, or over it: once it has gone into it.)
                guard self.paywall == nil, !self.isCircleAway, self.landedCircle == nil else {
                    self.playsAfterLanding = true
                    return
                }
                playerView.play()
            }
        }
        // Safety net if the player is slow to report: whatever was tapped runs on the frozen preview (the
        // player still takes over later, if it gets ready while the preview is up). Only for this preview's player: a
        // preview recorded on within the second is another one, whose parts may still be joining.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self, weak playerView] in
            guard let self, let playerView, self.playerView === playerView, !self.isHandedOver, self.phase == .preview else {
                return
            }
            self.isHandedOver = true
            self.runPendingPreviewAction()
        }
    }

    /// The glass the camera's buttons are poured as: a row's on its way into the trash or out of it, a column's into "play
    /// once" or out of it.
    private var pour: LiquidGlassMorph?

    /// Over everything (the trash's: the drops are it), or (`below`) under the islands from that one up — what the drops
    /// go in under.
    private func startPour(below view: UIView? = nil) -> LiquidGlassMorph {
        self.pour?.removeFromSuperview()
        let pour = LiquidGlassMorph(frame: self.view.bounds)
        if let view {
            self.view.insertSubview(pour, belowSubview: view)
        } else {
            self.view.insertSubview(pour, aboveSubview: self.trashBackground)
        }
        self.pour = pour
        return pour
    }

    private struct RowIsland {
        let frame: CGRect
        let tint: UIColor?
        let icon: UIImage
        let covered: Bool
        /// The Premium locks on it, where they are on its icon.
        let locks: [(center: CGPoint, side: CGFloat)]
    }

    /// The row's islands, left to right — the flash (its glass yellow while on), Flip and Dual (those shown), then the
    /// shapes — as their drops have them: where each one is (`onScreen`: where it shows now — the shapes' island open,
    /// mid-spring too; else where it rests, closed), its glass's tint, and its icon — and whether it is under an island
    /// open over it (`coveredButtons`: its icon is not to be seen then).
    private func rowIslands(onScreen: Bool) -> [RowIsland] {
        let place = { (view: UIView) -> CGRect in
            guard onScreen, let layer = view.layer.presentation(), let root = self.view.layer.presentation() else {
                return view.convert(view.bounds, to: self.view)
            }
            return layer.convert(layer.bounds, to: root)
        }
        let covered = { (view: UIView) -> Bool in
            return onScreen && self.coveredButtons.contains(ObjectIdentifier(view))
        }
        var islands: [RowIsland] = []
        islands.append(RowIsland(frame: place(self.flashButton), tint: self.isFlashOn ? Self.flashTint : nil, icon: LiquidGlassMorph.picture(of: self.flashButton.glass.contentView), covered: covered(self.flashButton), locks: self.flashButton.shownLocks))
        for button in [self.cameraButtons.flipButton, self.cameraButtons.dualButton] where !button.isHidden {
            let tint = button === self.cameraButtons.dualButton ? self.cameraButtons.dualTint : nil
            islands.append(RowIsland(frame: place(button), tint: tint, icon: LiquidGlassMorph.picture(of: button.glass.contentView), covered: covered(button), locks: button.shownLocks))
        }
        if !self.shapePicker.isHidden {
            let shapes = onScreen ? place(self.shapePicker) : self.rowFrames(shapesOpen: false).shapes
            islands.append(RowIsland(frame: shapes, tint: nil, icon: LiquidGlassMorph.picture(of: self.shapePicker.iconContent), covered: false, locks: self.shapePicker.shownLocks))
        }
        return islands
    }

    /// The Premium locks an island shows, riding on its icon in a pour (the island's own are out of sight with it), each
    /// where it is on the island: they come and go with it. Pouring away (`comingAfter` nil), they shrink into it as
    /// its icon goes; pouring back, they pop on as its icon comes up, after that delay — so it lands whole.
    private func addLocks(_ locks: [(center: CGPoint, side: CGFloat)], to icon: UIView, comingAfter delay: Double?) {
        for lock in locks {
            let badge = PremiumLockBadgeView(side: lock.side)
            badge.bounds = CGRect(x: 0.0, y: 0.0, width: lock.side, height: lock.side)
            badge.center = lock.center
            icon.addSubview(badge)
            guard let delay else {
                badge.setTucked(true, animated: true)
                continue
            }
            badge.setTucked(true, animated: false)
            badge.setTucked(false, animated: true, delay: delay)
        }
    }

    /// Stop → preview, from the moment of the stop, as the row is then: each island becomes a drop where it is — the
    /// flash, Flip, Dual, and the shapes (open: a drop of its own width, shrinking on the way). They flow along the row,
    /// right to left — the farthest first — into the nearest one's place, and round the corner down into the trash's
    /// place as one (iOS 26 glass: they melt together as they meet), arriving with their momentum: a hair past and back.
    /// It is one flowing curve ("как будто по обтекающей траектории" — a diagonal straight in was plainer), the way down
    /// starting while the way along is under way, so there is no stop at the corner. It starts at the stop, not once the
    /// file is written: that wait was the hitch ("в 2 этапа с затыком"). Their icons go as they set off, and the trash's
    /// comes with them, out of the one in the lead as it heads down, so the trash is whole as it lands. Settled, the
    /// trash takes over (the same glass, the same icon, where they are).
    private func pourButtonsIntoTrash() {
        let trash = self.trashFrame
        let center = CGPoint(x: trash.midX, y: trash.midY)
        let islands = self.rowIslands(onScreen: true)
        let pour = self.startPour()
        // (The farthest under the others: the nearest one leads the way down, on top. One wider than round — the open
        // island — keeps its own shape, shrinking to the trash's.)
        let drops = Array(islands.reversed().map { island -> UIVisualEffectView in
            let isWide = island.frame.width > island.frame.height + 1.0
            return pour.addDrop(island.frame, endingAt: isWide ? island.frame.size : trash.size, tint: island.tint)
        }.reversed())
        let icons = islands.map { pour.addIcon($0.icon, center: CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
        for (index, island) in islands.enumerated() {
            self.addLocks(island.locks, to: icons[index], comingAfter: nil)
        }
        let trashIcon = pour.addIcon(LiquidGlassMorph.picture(of: self.trashIcon), center: icons[0].center)
        trashIcon.alpha = 0.0
        trashIcon.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
        // The buttons hand over to the drops at once (the same glass, the same icons, where they are), and the row is set
        // straight behind them, out of sight: closed, for the way back out.
        self.cameraButtons.alpha = 0.0
        self.flashButton.alpha = 0.0
        self.shapePicker.alpha = 0.0
        self.shapePicker.holdsStill = false
        self.shapePicker.setExpanded(false, animated: false)
        self.resetCoveredButtons()
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseIn]) {
            for icon in icons {
                icon.alpha = 0.0
                icon.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            }
        }
        // (An open island shrinks from the start, where it is — back from the buttons it pushed over, which it would run
        // over going along at its whole width.)
        var isOpen = false
        for drop in drops where drop.bounds.size != trash.size {
            isOpen = true
            UIView.animate(springDuration: 0.3, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: []) {
                drop.bounds = CGRect(origin: .zero, size: trash.size)
            }
        }
        // Down they go a moment after they set off along the row, as they come together. With the shapes' island open
        // it goes the other way about: the buttons it pushed over, nearest the trash, pour in first and clear the way,
        // and the island follows them in along the row and round the corner, last, so it never runs over them ("не
        // должен пересекаться с широким островом, нужно эффектнее обтекать").
        let last = drops.count - 1
        // (Round the bar's corner: they come down into the trash's place as the bar, going the other way at the same
        // moment, leaves it — not through its end: "все еще летят через основной остров, не обтекают его".)
        let down = 0.12
        for (index, drop) in drops.enumerated() {
            let riders: [UIView] = index == 0 ? [drop, icons[index], trashIcon] : [drop, icons[index]]
            let along: Double
            let downDelay: Double
            if !isOpen {
                along = Double(last - index) * 0.03
                downDelay = down
            } else if index == last {
                along = 0.09
                downDelay = 0.2
            } else {
                along = 0.02 * Double(index)
                downDelay = down + 0.02 * Double(index)
            }
            UIView.animate(springDuration: isOpen && index == last ? 0.34 : 0.3, bounce: 0.0, initialSpringVelocity: 0.0, delay: along, options: []) {
                riders.forEach { $0.center.x = center.x }
            }
            UIView.animate(springDuration: 0.38, bounce: 0.28, initialSpringVelocity: 0.0, delay: downDelay, options: []) {
                riders.forEach { $0.center.y = center.y }
                drop.transform = .identity
            }
            if islands[index].tint != nil {
                LiquidGlassMorph.setTint(nil, of: drop, duration: 0.22, delay: 0.0)
            }
        }
        UIView.animate(withDuration: 0.14, delay: down + 0.04, options: [.curveEaseOut]) {
            trashIcon.alpha = 1.0
        }
        UIView.animate(springDuration: 0.36, bounce: 0.3, initialSpringVelocity: 0.0, delay: down + 0.04, options: []) {
            trashIcon.transform = .identity
        }
        self.trashBackground.alpha = 0.0
        self.trashButton.alpha = 0.0
        self.trashButton.transform = .identity
        // (The open island, last in, lands later.)
        DispatchQueue.main.asyncAfter(deadline: .now() + (isOpen ? 0.68 : 0.58)) { [weak self, weak pour] in
            guard let self, let pour, self.pour === pour else {
                return
            }
            pour.removeFromSuperview()
            self.pour = nil
            // (The file may still be on its way: the preview follows.)
            if self.phase == .preview || self.phase == .finishing {
                self.trashBackground.alpha = 1.0
                self.trashButton.alpha = 1.0
            }
        }
    }

    /// Preview → recording on: the other way round. The trash's glass wells up out of its place as one (its icon going)
    /// and flows round the bend to the right along the row — the farthest first — each drop into its own place, landing
    /// with its momentum: a hair past and back. Each one's icon comes up on it as it goes, so the islands are whole as
    /// they land. Settled, the buttons take over (the same glass, the same icons, where they are).
    private func pourButtonsOutOfTrash() {
        let trash = self.trashFrame
        let center = CGPoint(x: trash.midX, y: trash.midY)
        let islands = self.rowIslands(onScreen: false)
        let pour = self.startPour()
        let drops = islands.map { pour.addDrop(trash, endingAt: $0.frame.size) }
        let icons = islands.map { pour.addIcon($0.icon, center: center) }
        let trashIcon = pour.addIcon(LiquidGlassMorph.picture(of: self.trashIcon), center: center)
        // The trash hands its glass over to the drops at once (the same glass, where it is); its icon goes with them, in
        // the nearest one, fading as it goes ("иконка урны… должна перемещаться со своим островом и пропадать в
        // движении": left where it was, it hung there with no glass under it).
        self.trashBackground.layer.removeAllAnimations()
        self.trashBackground.alpha = 0.0
        UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveEaseIn]) {
            trashIcon.alpha = 0.0
            trashIcon.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        }
        for (index, drop) in drops.enumerated() {
            let target = islands[index].frame
            let icon = icons[index]
            icon.alpha = 0.0
            icon.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            let riders: [UIView] = index == 0 ? [drop, icon, trashIcon] : [drop, icon]
            // Up out of the trash as one…
            UIView.animate(springDuration: 0.34, bounce: 0.25, initialSpringVelocity: 0.0, delay: 0.0, options: []) {
                riders.forEach { $0.center.y = target.midY }
                drop.transform = .identity
            }
            // …and round the bend, along the row into its place.
            let along = 0.07 + Double(drops.count - 1 - index) * 0.03
            UIView.animate(springDuration: 0.36, bounce: 0.25, initialSpringVelocity: 0.0, delay: along, options: []) {
                riders.forEach { $0.center.x = target.midX }
            }
            UIView.animate(withDuration: 0.14, delay: along + 0.03, options: [.curveEaseOut]) {
                icon.alpha = 1.0
            }
            self.addLocks(islands[index].locks, to: icon, comingAfter: along + 0.03)
            UIView.animate(springDuration: 0.36, bounce: 0.3, initialSpringVelocity: 0.0, delay: along + 0.03, options: []) {
                icon.transform = .identity
            }
            if let tint = islands[index].tint {
                LiquidGlassMorph.setTint(tint, of: drop, duration: 0.24, delay: along)
            }
        }
        self.handRowBack(from: pour, after: 0.54)
    }

    /// The drops poured back out are in place: the buttons take over (the same glass, the same icons, where they are).
    /// (Stopped again meanwhile: the drops stay where they are, and pour back in from there.)
    private func handRowBack(from pour: LiquidGlassMorph, after delay: Double) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak pour] in
            guard let self, let pour, self.pour === pour, self.phase != .finishing else {
                return
            }
            pour.removeFromSuperview()
            self.pour = nil
            if self.phase == .recording || self.phase == .locked {
                self.cameraButtons.alpha = 1.0
                self.flashButton.alpha = 1.0
                self.shapePicker.alpha = 1.0
                self.cameraButtons.isUserInteractionEnabled = true
                self.flashButton.isUserInteractionEnabled = true
                self.shapePicker.isUserInteractionEnabled = true
            }
        }
    }

    /// How big a drop is as it goes in under "play once" (well inside it, under its glyph, even at the preview's size).
    private static let gulpedDrop = CGSize(width: 14.0, height: 14.0)

    /// Stop → preview with the buttons in a column (`controlColumnTop`): they go into "play once" right under them —
    /// "Давай лучше они все в самоуничтожение" (going down past it into the stop was strange: "странно при стопе и
    /// продолжении что кнопки летят вниз") — and come back out of it when the recording goes on. (A row pours into the
    /// trash, `pourButtonsIntoTrash`: "Острова должны улетать в остров корзины, как раньше".) It comes to meet them on its
    /// way into its place in the preview (`settleIntoPreviewPlaces`, at the same moment). Nothing is in their way
    /// ("летят через основной остров, не обтекают его"). From the moment of the stop, as they are then, each island
    /// becomes a drop where it is (one an island was open over, its icon unseen); the farthest sets off first, so they
    /// close up and melt together on the way — an open shapes' island, nearest, first of all, shrinking from where it
    /// is, so the ones over it never run over it. They shrink as they go and go in under its glass, gathering speed (a
    /// spring's slow end left the last one hanging over it), each gone as it gets there, and it swells a touch as they
    /// do. Their icons go as they set off. The trash gets nothing poured into it, so it comes up on its own as the bar
    /// makes room for it.
    private func pourButtonsIntoPlayOnce() {
        let islands = self.rowIslands(onScreen: true)
        let pour = self.startPour(below: self.viewOnceButton)
        // (Where it is going: it is on its way there.)
        let frame = self.viewOnceFrame
        let target = CGPoint(x: frame.midX, y: frame.midY)
        let end = Self.gulpedDrop
        let drops = islands.map { island -> UIVisualEffectView in
            let isLong = abs(island.frame.width - island.frame.height) > 1.0
            return pour.addDrop(island.frame, endingAt: isLong ? island.frame.size : end, tint: island.tint)
        }
        let icons = islands.map { island -> UIImageView in
            let icon = pour.addIcon(island.icon, center: CGPoint(x: island.frame.midX, y: island.frame.midY))
            icon.alpha = island.covered ? 0.0 : 1.0
            self.addLocks(island.locks, to: icon, comingAfter: nil)
            return icon
        }
        // The buttons hand over to the drops at once, and the column is set straight behind them, out of sight: closed,
        // for the way back out.
        self.cameraButtons.alpha = 0.0
        self.flashButton.alpha = 0.0
        self.shapePicker.alpha = 0.0
        self.shapePicker.holdsStill = false
        self.shapePicker.setExpanded(false, animated: false)
        self.resetCoveredButtons()
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseIn]) {
            for icon in icons {
                icon.alpha = 0.0
                icon.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            }
        }
        // (The open island shrinks from the start, where it is: the buttons it pushed over come after it.)
        var isOpen = false
        for drop in drops where drop.bounds.size != end {
            isOpen = true
            UIView.animate(springDuration: 0.32, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: []) {
                drop.bounds = CGRect(origin: .zero, size: end)
            }
        }
        // Drawn in, not settling: they gather speed on the way and go in under its glass at it.
        let last = drops.count - 1
        for (index, drop) in drops.enumerated() {
            let icon = icons[index]
            // The farthest first (the flash; the island's index is last) — with the island open, it first, then the ones
            // it pushed over, the nearest first, behind it.
            let delay = !isOpen ? Double(index) * 0.025 : index == last ? 0.0 : 0.05 + Double(last - 1 - index) * 0.02
            // (A long way takes a little longer. Off at once, a little slower than they go in: no standing still at the
            // start, no slowing at the end.)
            let distance = hypot(target.x - drop.center.x, target.y - drop.center.y)
            let fall = UIViewPropertyAnimator(duration: 0.34 + min(0.1, Double(distance) / 4000.0), controlPoint1: CGPoint(x: 0.16, y: 0.1), controlPoint2: CGPoint(x: 0.74, y: 0.74)) {
                drop.center = target
                icon.center = target
                drop.transform = .identity
            }
            // (In: under it, where it is by then.)
            fall.addCompletion { _ in
                drop.isHidden = true
                icon.isHidden = true
            }
            fall.startAnimation(afterDelay: delay)
            if islands[index].tint != nil {
                LiquidGlassMorph.setTint(nil, of: drop, duration: 0.22, delay: 0.0)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { [weak self, weak pour] in
            guard let self, let pour, self.pour === pour else {
                return
            }
            Nudge.glass(self.viewOnceButton, scale: 0.1)
        }
        self.popTrashIn()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self, weak pour] in
            guard let self, let pour, self.pour === pour else {
                return
            }
            pour.removeFromSuperview()
            self.pour = nil
        }
    }

    /// Preview → recording on, with the buttons in a column: the other way round. The drops well up out of "play once" as
    /// it goes back up over the stop — the farthest first — and rise up the column out of its top, each into its own
    /// place, growing as they go and landing with their momentum: a hair past and back; each one's icon comes up on it on
    /// the way. The trash, with nothing to give, goes where it is, as the bar takes its place back.
    private func pourButtonsOutOfPlayOnce() {
        let islands = self.rowIslands(onScreen: false)
        let pour = self.startPour(below: self.viewOnceButton)
        // (Where it shows now, on its way back up.)
        let preview = self.viewOnceFrame(recording: false)
        let source = self.viewOnceButton.layer.presentation()?.position ?? CGPoint(x: preview.midX, y: preview.midY)
        let size = Self.gulpedDrop
        let start = CGRect(x: source.x - size.width / 2.0, y: source.y - size.height / 2.0, width: size.width, height: size.height)
        let drops = islands.map { pour.addDrop(start, endingAt: $0.frame.size) }
        let icons = islands.map { pour.addIcon($0.icon, center: source) }
        for (index, drop) in drops.enumerated() {
            let target = CGPoint(x: islands[index].frame.midX, y: islands[index].frame.midY)
            let icon = icons[index]
            icon.alpha = 0.0
            icon.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            let delay = Double(index) * 0.03
            UIView.animate(springDuration: 0.5, bounce: 0.2, initialSpringVelocity: 0.0, delay: delay, options: []) {
                drop.center = target
                icon.center = target
                drop.transform = .identity
            }
            UIView.animate(withDuration: 0.14, delay: delay + 0.12, options: [.curveEaseOut]) {
                icon.alpha = 1.0
            }
            self.addLocks(islands[index].locks, to: icon, comingAfter: delay + 0.12)
            UIView.animate(springDuration: 0.36, bounce: 0.3, initialSpringVelocity: 0.0, delay: delay + 0.12, options: []) {
                icon.transform = .identity
            }
            if let tint = islands[index].tint {
                LiquidGlassMorph.setTint(tint, of: drop, duration: 0.24, delay: delay + 0.1)
            }
        }
        self.popTrashOut()
        self.handRowBack(from: pour, after: 0.62)
    }

    /// The trash comes up on its own (nothing pours into it, with the buttons in a column): its glass materializes in its
    /// place as the bar leaves it, growing with a little give, its icon with it.
    private func popTrashIn() {
        self.trashBackground.layer.removeAllAnimations()
        self.trashBackground.alpha = 1.0
        self.trashBackground.setMaterialized(false)
        self.trashBackground.transform = CGAffineTransform(scaleX: 0.5, y: 0.5)
        self.trashButton.alpha = 0.0
        self.trashButton.transform = .identity
        // (Its delay waited out, not given to the animation: a glass effect set in a delayed animation comes at once.)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            guard let self, self.phase == .finishing || self.phase == .preview else {
                return
            }
            UIView.animate(springDuration: 0.42, bounce: 0.28, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.trashBackground.setMaterialized(true)
                self.trashBackground.transform = .identity
                self.trashButton.alpha = 1.0
            }
        }
    }

    /// Recording on with the buttons in a column: the trash goes where it is — its glass thinning to nothing as it
    /// shrinks a little, its icon with it — as the bar takes its place back.
    private func popTrashOut() {
        UIView.animate(springDuration: 0.26, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.trashBackground.setMaterialized(false)
            self.trashBackground.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
            self.trashButton.alpha = 0.0
        } completion: { _ in
            // (Stopped again meanwhile, it is coming up again.)
            guard self.phase == .recording || self.phase == .locked else {
                return
            }
            self.trashBackground.alpha = 0.0
            self.trashBackground.transform = .identity
            self.trashBackground.setMaterialized(true)
        }
    }

    /// A part recorded on is gone (its file failed, or it could not be joined): its pictures go too, so that neither the
    /// strip of what there was nor a later part's (whose pictures take the same times) picks one of them. By count, the
    /// ones there before it: by time the two parts can't be told apart where they meet (what there was may end on a
    /// picture at its very end, the part starts on one at that time).
    private func forgetStripPictures(keepingFirst count: Int) {
        if self.stripPictures.count > count {
            self.stripPictures.removeLast(self.stripPictures.count - count)
        }
    }

    /// The strip's frames from the pictures taken while recording: for each of its cells, the one nearest its middle.
    private func showStripPictures(duration: Double) {
        let pictures = self.stripPictures.filter { $0.time <= duration + 0.05 }
        guard !pictures.isEmpty, duration > 0.0 else {
            return
        }
        let count = self.timeline.frameCount
        let images = (0 ..< count).compactMap { index -> UIImage? in
            let time = duration * (Double(index) + 0.5) / Double(count)
            return pictures.min(by: { abs($0.time - time) < abs($1.time - time) }).map { UIImage(cgImage: $0.image) }
        }
        self.timeline.setFrames(images)
    }

    /// A strip of the message's frames for the timeline, each the biggest square inside the outline it has then —
    /// solid frames, never a transparent corner — generated off the main thread.
    private func loadTimelineFrames(_ result: Result) {
        let duration = result.duration
        let shapes = result.shapes
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: result.url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 180.0, height: 180.0)
        let tolerance = CMTime(seconds: 0.1, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        let count = self.timeline.frameCount
        let times = (0 ..< count).map { CMTime(seconds: duration * (Double($0) + 0.5) / Double(count), preferredTimescale: 600) }
        Task.detached(priority: .userInitiated) { [weak self] in
            var images: [UIImage] = []
            for time in times {
                guard let frame = try? await generator.image(at: time).image else {
                    continue
                }
                let side = CGFloat(min(frame.width, frame.height))
                let radius = side / DualRoundVideoLayout.canvasScale / 2.0
                let inner = (2.0 * radius * shapes.profileOnScreen(at: time.seconds).inscribedSquare * 0.97).rounded()
                let crop = CGRect(x: (CGFloat(frame.width) - inner) / 2.0, y: (CGFloat(frame.height) - inner) / 2.0, width: inner, height: inner)
                if let cropped = frame.cropping(to: crop) {
                    images.append(UIImage(cgImage: cropped))
                }
            }
            let frames = images
            await MainActor.run { [weak self] in
                // (Only this message's: a slow batch from the one before must not land in the next preview.)
                guard let self, self.result?.url == result.url else {
                    return
                }
                self.timeline.setFrames(frames)
            }
        }
    }

    /// "Continue recording", as in Telegram: the recording goes on (locked) from what there is — the part kept, if
    /// it was trimmed — and the next stop adds the new part to its end.
    @objc private func resumePressed() {
        guard self.phase == .preview else {
            return
        }
        guard self.isHandedOver else {
            self.pendingPreviewAction = { [weak self] in
                self?.resumePressed()
            }
            return
        }
        // Trimmed: from the part kept, normally cut out already while the preview played (else in a moment); never
        // from the whole once a cut failed.
        guard let base = self.takeForAction(.continueRecording, { [weak self] in
            self?.resumePressed()
        })?.result else {
            return
        }
        // (No room left for more, there is no button; a tap on the stop as it went gets here.)
        guard Self.offersToContinue(kept: base.duration) else {
            return
        }
        self.transitionToRecording(from: base)
    }

    /// The preview flows back into the recording controls, each the way it came: the timeline into the timer, the
    /// trash out into the flash, Flip, Dual and the shapes (a column's out of "play once", the trash going where it is),
    /// "continue recording" up into the stop, the send button back into the record button; the message's picture into
    /// the live camera.
    private func transitionToRecording(from base: Result) {
        self.phase = .locked
        // Going on is locked, whichever way the first part was recorded: Cancel, not "slide to cancel".
        self.timerPanel.setLocked(true)
        // (Stopped from a pause, the timer still had its pause sign.)
        self.timerPanel.setPaused(false, animated: false)
        self.selectionFeedback.impactOccurred(intensity: 0.6)
        // What isn't carried on goes, once nothing plays it any more: the whole when a trimmed part is kept, the
        // part cut out when the whole is.
        // (Trimmed: the pictures of the part kept, in its own time.)
        if let range = self.trimState.range {
            self.stripPictures = self.stripPictures.filter { range.contains($0.time) }.map { ($0.time - range.lowerBound, $0.image) }
        }
        // The trim is over, its failed cuts with it (the next preview is another recording's).
        let leftovers = self.trimState.continueRecording(whole: self.result, base: base)
        self.recordedBefore = base
        self.result = nil
        self.trimHandle = nil
        self.pendingPreviewAction = nil
        self.isHandedOver = false
        self.reactionReplay?.stop()
        self.reactionReplay = nil

        // The live camera comes back under the message's picture, which dissolves into it — the pictures it stopped on
        // first, until the cameras (starting up again) give new ones, which dissolve in over them.
        self.previewView.warmUp(from: self.pipeline.latestImages())
        self.previewView.alpha = 1.0
        self.previewView.isRenderingPaused = false
        let playerView = self.playerView
        self.playerView = nil
        self.isPlayerShown = false
        playerView?.pause()
        UIView.animate(withDuration: 0.24, delay: 0.0, options: [.curveEaseInOut]) {
            playerView?.alpha = 0.0
        } completion: { _ in
            playerView?.removeFromSuperview()
            for url in leftovers {
                try? FileManager.default.removeItem(at: url)
            }
        }
        let animator = self.pipeline.animator
        self.progressArc.followShape { time in
            return animator.shape(at: time)
        }
        self.progressArc.setProgress(CGFloat(base.duration / Self.maxDuration))
        self.timerPanel.setDuration(base.duration)
        if let shape = self.shapeOnReturn {
            // (Premium came from a locked shape on the paywall: the recording goes on in it.)
            self.applyShapeOnReturn(shape)
        }

        // The timeline flows back into the timer, "continue recording" up into the stop, the send button grows
        // back into the record button. As going the other way: the strip goes first, quickly; then the timeline's glass
        // hands over to the timer's in the same place (no glass over glass, nor the strip under the timer's text),
        // which slides back to its place and lights up.
        self.isButtonInStrip = false
        let lockCenter = self.lockPanelCenter
        UIView.animate(springDuration: 0.4, bounce: 0.06, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.recordButton.center = self.recordButtonCenter
        }
        // "Play once" goes back up over the stop with it (the same spring: the gap between them stays as it is). A hint
        // pointing at where it was goes.
        self.dismissTooltip()
        UIView.animate(springDuration: 0.46, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.layoutViewOnce()
            self.viewOnceButton.layoutIfNeeded()
        }
        self.updateViewOnceInk()
        UIView.animate(withDuration: 0.12, delay: 0.0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.timeline.setContentAlpha(0.0)
            self.timeline.setContentScale(0.94)
        }
        self.timerPanel.setContentAlpha(0.0)
        self.timerHandover += 1
        let handover = self.timerHandover
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            guard let self, self.timerHandover == handover, self.phase == .recording || self.phase == .locked else {
                return
            }
            self.timeline.alpha = 0.0
            self.timerPanel.alpha = 1.0
            UIView.animate(springDuration: 0.4, bounce: 0.06, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                self.timerPanel.frame = self.timerPanelFrame
                self.timerPanel.layoutIfNeeded()
            }
            UIView.animate(withDuration: 0.2, delay: 0.05, options: [.curveEaseOut, .allowUserInteraction]) {
                self.timerPanel.setContentAlpha(1.0)
            }
        }
        // "Continue recording" turns back into the stop: the button hands its place to the stop's glass (the same look),
        // which rises and grows back into the stop's place with a little give, its glyph turning back into the square.
        self.resumeButton.alpha = 0.0
        self.isResumeShown = false
        self.isStopHandedOver = false
        self.lockPanel.alpha = 1.0
        UIView.animate(springDuration: 0.46, bounce: 0.2, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.lockPanel.bounds = CGRect(x: 0.0, y: 0.0, width: RecordingLockPanelView.width, height: RecordingLockPanelView.lockedHeight)
            self.lockPanel.center = lockCenter
            self.lockPanel.layoutIfNeeded()
        }
        self.lockPanel.setResume(false, animated: true)
        // (Back from the island: the send button is the record button again, and grows into it.)
        self.recordButton.alpha = 1.0
        self.timeline.setSendShown(false)
        self.recordButton.morphToRecordButton()
        if self.isColumn {
            self.pourButtonsOutOfPlayOnce()
        } else {
            self.pourButtonsOutOfTrash()
        }

        if self.showsMusic {
            self.musicControl.isUserInteractionEnabled = true
            UIView.animate(springDuration: 0.4, bounce: 0.12, initialSpringVelocity: 0.0, delay: 0.1, options: Self.interactive) {
                self.musicControl.alpha = 1.0
                self.musicControl.transform = .identity
            }
        }
        self.pipPan.isEnabled = true
        self.pipeline.startCapture()
        self.lostTakeReporter.startTake()
        self.pipeline.resumeRecording()
        // (After the capture is started again: the torch comes on with the back camera.)
        self.updateLights()
    }

    @objc private func trashPressed() {
        guard self.phase == .preview else {
            return
        }
        guard self.isHandedOver else {
            self.pendingPreviewAction = { [weak self] in
                self?.trashPressed()
            }
            return
        }
        self.dismissIntoTrash()
    }

    @objc private func sendPressed() {
        self.sendPressed(options: DualVideoMessageSendOptions())
    }

    private func sendPressed(options: DualVideoMessageSendOptions) {
        guard self.phase == .preview, self.paywall == nil else {
            return
        }
        // (Still being joined after "continue recording", or the player not there yet: it waits, as the others do.)
        guard self.isHandedOver, var result = self.result else {
            self.pendingPreviewAction = { [weak self] in
                self?.sendPressed(options: options)
            }
            return
        }
        // Where the picture is in the message being sent (a trimmed one starts where its part starts).
        var offset = 0.0
        // Trimmed: its own file, normally cut out already while the preview played (else in a moment); nothing goes
        // if it can't be cut out — never the whole, with the part cut away.
        guard let take = self.takeForAction(.send, { [weak self] in
            self?.sendPressed(options: options)
        }) else {
            return
        }
        // The whole recording isn't needed once the screen is gone (the preview plays it till then).
        self.leftoverFiles = take.dropped
        if take.isTrimmed, let range = self.trimState.range {
            result = take.result
            offset = range.lowerBound
        }
        result.isViewOnce = self.isViewOnce
        result.sendOptions = options
        var playingAt: Double?
        if self.isPlayerShown, let playerView = self.playerView, !playerView.isPaused {
            playingAt = min(max(playerView.currentTime - offset, 0.0), result.duration)
        }
        self.recordButton.bump()
        self.timeline.bumpSend()
        self.popFeedback.impactOccurred(intensity: 0.6)
        #if DEBUG
        let sendStart = CACurrentMediaTime()
        #endif
        self.letChatGo()
        let target = self.onSend?(result, playingAt)
        #if DEBUG
        let sendHandled = CACurrentMediaTime()
        #endif
        self.dismiss(flyTo: target)
        #if DEBUG
        DebugLog.print(String(format: "send: chat %.1f ms, flight set up %.1f ms", (sendHandled - sendStart) * 1000.0, (CACurrentMediaTime() - sendHandled) * 1000.0))
        #endif
    }

    // MARK: Send menu

    /// The preview's Send held (`opensSendMenu`): the chat opens its send menu over the screen
    /// (`sendMenuSourceButton()`, `makeSendMenuPreview`), and what it chooses comes back through `send(options:)`.
    public var onSendMenu: (() -> Void)?

    /// The preview's Send as the chat's send menu takes it (`DualVideoMessageSendButtonSource`, hidden while the menu
    /// is up), standing on the bar's own Send, the one shown whenever the menu can open (`isHandedOver`): where it is
    /// drawn now, in the glass the finger swells, until the menu is in (`sendMenuOpened`).
    public func sendMenuSourceButton() -> UIView {
        let button = self.timeline.sendButtonView
        let source: DualVideoMessageSendButtonSource
        if let current = self.sendButtonSource {
            source = current
        } else {
            source = DualVideoMessageSendButtonSource(button: button)
            self.sendButtonSource = source
            self.view.addSubview(source.view)
        }
        // (The presentation layers convert along the presentation tree, the press's swell included.)
        let drawn: CGRect
        if let buttonLayer = button.layer.presentation(), let viewLayer = self.view.layer.presentation() {
            drawn = buttonLayer.convert(buttonLayer.bounds, to: viewLayer)
        } else {
            drawn = button.convert(button.bounds, to: self.view)
        }
        let placement = DualVideoMessageSendButtonSource.placement(
            drawnButtonFrame: drawn,
            buttonSize: button.bounds.size
        )
        source.view.frame = placement.frame
        source.displayScale = placement.scale
        return source.view
    }

    /// The send menu is in (it has read where its copy of Send starts): the square goes back to the button's place, for
    /// the copy to come back there.
    func sendMenuOpened() {
        guard let source = self.sendButtonSource, source.isNodeLoaded else {
            return
        }
        let button = self.timeline.sendButtonView
        let center = button.convert(CGPoint(x: button.bounds.midX, y: button.bounds.midY), to: self.view)
        source.view.frame = DualVideoMessageSendButtonSource.frame(centeredOn: center)
        source.displayScale = 1.0
    }

    @objc private func sendHeld(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else {
            return
        }
        self.onSendMenu?()
    }

    private func opensSendMenu(distanceToSend: CGFloat) -> Bool {
        return Self.opensSendMenu(
            isPreview: self.phase == .preview,
            hasPaywall: self.paywall != nil,
            isPlayerShown: self.isPlayerShown && self.playerView != nil && self.landedCircle == nil && !self.isCircleAway,
            hasResult: self.isHandedOver && self.result != nil,
            isTrimming: self.trimHandle != nil,
            isCircleLent: self.circleLoan != nil,
            distanceToSend: distanceToSend
        )
    }

    /// What the chat's send menu shows: the message playing in the preview's own circle, which it takes as it opens. Nil
    /// when there is nothing to show (the preview left meanwhile, the menu already up).
    func makeSendMenuPreview() -> DualVideoMessageSendMenuPreview? {
        guard self.opensSendMenu(distanceToSend: 0.0) else {
            return nil
        }
        let preview = DualVideoMessageSendMenuPreview(controller: self, circleSide: self.previewFrame.width)
        self.sendMenuPreview = preview
        return preview
    }

    /// Where the circle stands on this screen (its centre, in this view's coordinates): the menu takes it from there and
    /// gives it back there.
    var restingCircleCenter: CGPoint {
        return self.previewView.center
    }

    /// The circle into the menu's preview, centred at `center` there: only while the menu could open, and once.
    func lendCircle(to borrower: UIView, at center: CGPoint) -> UIView? {
        guard self.opensSendMenu(distanceToSend: 0.0), let playerView = self.playerView else {
            return nil
        }
        let loan = DualVideoMessageCircleLoan(circle: playerView, home: self.view, below: self.previewView)
        guard loan.lend(to: borrower, at: center) else {
            return nil
        }
        self.circleLoan = loan
        self.arcAlphaBeforeLoan = self.progressArc.alpha
        UIView.animate(withDuration: 0.2, delay: 0.0, options: [.beginFromCurrentState]) {
            self.progressArc.alpha = 0.0
        }
        return playerView
    }

    /// The circle back from the menu: at its place, or (`holding`) where it is on screen, as a send from the menu goes
    /// from there; if none goes, it moves back to its place in a moment.
    func takeCircleBack(holding: Bool) {
        guard let loan = self.circleLoan else {
            return
        }
        self.circleLoan = nil
        loan.giveBack(holding: holding, restingCenter: self.restingCircleCenter)
        guard holding else {
            self.circleSettled()
            return
        }
        // (The menu's send comes right after it gives the circle back, or with the time picked for a scheduled one.)
        DispatchQueue.main.async { [weak self] in
            self?.settleHeldCircle()
        }
    }

    /// Nothing sent from where the menu left the circle (Schedule's picker opened instead, the effects' Premium screen,
    /// a trimmed part still being cut out): it goes back to its place.
    private func settleHeldCircle() {
        guard self.phase == .preview, self.circleLoan == nil, let playerView = self.playerView else {
            return
        }
        let center = self.restingCircleCenter
        if playerView.center != center {
            UIView.animate(springDuration: 0.4, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
                playerView.center = center
            }
        }
        self.circleSettled()
    }

    private func circleSettled() {
        guard self.phase == .preview else {
            return
        }
        let alpha = self.arcAlphaBeforeLoan
        UIView.animate(withDuration: 0.2, delay: 0.0, options: [.beginFromCurrentState]) {
            self.progressArc.alpha = alpha
        }
    }

    /// Sends as the chat's send menu chose: as a tap on Send does, from where the circle is in the menu.
    public func send(options: DualVideoMessageSendOptions) {
        if let sendMenuPreview = self.sendMenuPreview {
            sendMenuPreview.returnCircle(forSend: true)
        } else {
            self.takeCircleBack(holding: true)
        }
        self.sendPressed(options: options)
    }

    // MARK: Trimming

    /// The handle a finger is moving.
    private var trimHandle: PreviewTimelineView.Handle?
    /// The part of the message kept (seconds into it), its cut into a file of its own (under way, done, or failed:
    /// nothing goes, it is cut again), and the failed cuts (`DualVideoMessageTrim`). The files are removed here.
    private var trimState = DualVideoMessageTrim<Result>()
    /// The whole recording, once a trimmed part of it was sent: removed when the screen has gone.
    private var leftoverFiles: [URL] = []

    /// A handle moves: the picture shows the frame under it; let go, the preview loops the part kept and that part
    /// is cut out for sending. The progress under the circle shortens with it.
    private func trimMoved(_ kept: ClosedRange<CGFloat>, handle: PreviewTimelineView.Handle?) {
        guard self.phase == .preview, self.isPlayerShown, let result = self.result, let playerView = self.playerView else {
            return
        }
        let range = Double(kept.lowerBound) * result.duration ... Double(kept.upperBound) * result.duration
        // (Back to the whole: the part cut out before isn't wanted.)
        if let unwanted = self.trimState.setRange(kept.lowerBound <= 0.0 && kept.upperBound >= 1.0 ? nil : range) {
            try? FileManager.default.removeItem(at: unwanted.url)
        }
        self.progressArc.setProgress(CGFloat((range.upperBound - range.lowerBound) / Self.maxDuration))
        self.updateOffersToContinue(kept: range.upperBound - range.lowerBound)
        if let handle {
            self.trimHandle = handle
            // (The end's own last frame, just inside it.)
            playerView.seek(to: handle == .start ? range.lowerBound : max(range.lowerBound, range.upperBound - 1.0 / 60.0))
            return
        }
        let wasEnd = self.trimHandle == .end
        self.trimHandle = nil
        playerView.setLoopRange(range, fromEnd: wasEnd)
        self.reactionReplay?.range = range
        if let trimRange = self.trimState.range {
            self.cutOut(trimRange)
        }
        // What waits for the cut (a send) goes now if the part kept is settled already: the whole, or cut out before.
        if let action = self.trimState.takeWaitingIfSettled() {
            action()
        }
    }

    /// What Send or "continue recording" (`purpose`) takes (`DualVideoMessageTrim`): the whole recording when it
    /// wasn't trimmed, else the part kept once it is cut out. Nil while that cut is under way or tried again (`action`
    /// runs again once it is done), and when it failed again (said over the button; nothing goes).
    private func takeForAction(_ purpose: DualVideoMessageTrim<Result>.Purpose, _ action: @escaping () -> Void) -> (result: Result, isTrimmed: Bool, dropped: [URL])? {
        guard let result = self.result else {
            return nil
        }
        let take = self.trimState.take(for: purpose)
        let dropped = DualVideoMessageTrim<Result>.filesToDropOnSend(taking: take, whole: result)
        switch take {
        case .whole:
            return (result, false, dropped)
        case let .trimmed(trimmed):
            return (trimmed, true, dropped)
        case let .cutFirst(range):
            // (Tried again: the failed cut is forgotten, so that the part is cut out again.)
            self.trimState.wait(action)
            self.cutOut(range)
            return nil
        case let .failed(notice):
            self.showTrimFailed(notice)
            return nil
        }
    }

    /// The part kept could not be cut out, again: nothing went (or the recording did not go on); the preview stays,
    /// and says so over Send. (A later tap tries again.)
    private func showTrimFailed(_ notice: DualVideoMessageTrim<Result>.Notice) {
        self.selectionFeedback.impactOccurred(intensity: 0.5)
        self.dismissTooltip()
        let text: String
        switch notice {
        case .nothingSent:
            text = self.strings.trimFailed
        case .notContinued:
            text = self.strings.trimFailedContinue
        }
        self.showTooltip(GlassTooltipView(content: .text(text, badge: nil)), tip: { [unowned self] in
            return CGPoint(x: self.sendButtonCenter.x, y: self.timelineFrame.minY - 3.0)
        }, leftEdge: nil)
    }

    private func cutOut(_ range: ClosedRange<Double>) {
        guard let result = self.result else {
            return
        }
        let cut = self.trimState.beginCut(range)
        guard let token = cut.token else {
            return
        }
        if let replaced = cut.replaced {
            try? FileManager.default.removeItem(at: replaced.url)
        }
        Self.trim(result, to: range) { [weak self] trimmed in
            // (Refused when the screen has moved on or another part is kept now: its file goes.)
            guard let self else {
                if let trimmed {
                    try? FileManager.default.removeItem(at: trimmed.url)
                }
                return
            }
            // (A handle grabbed again meanwhile: what waits runs once it is let go, for the part kept then.)
            let completion = self.trimState.completeCut(token: token, file: trimmed, isInPreview: self.phase == .preview, isHandleHeld: self.trimHandle != nil)
            guard case let .accepted(run) = completion else {
                if let trimmed {
                    try? FileManager.default.removeItem(at: trimmed.url)
                }
                return
            }
            #if DEBUG
            DebugLog.print("trimmed to \(String(format: "%.2f…%.2f", range.lowerBound, range.upperBound)): \(trimmed == nil ? "failed" : "ok")")
            #endif
            run?()
        }
    }

    /// The message cut down to `range` (`DualRoundVideoFileFinisher`: a pass-through copy, the side track kept), its
    /// shapes and reactions moved to its own time.
    private static func trim(_ result: Result, to range: ClosedRange<Double>, completion: @escaping (Result?) -> Void) {
        let duration = range.upperBound - range.lowerBound
        let timeRange = CMTimeRange(start: CMTime(seconds: range.lowerBound, preferredTimescale: 600), end: CMTime(seconds: range.upperBound, preferredTimescale: 600))
        self.finishFile(AVURLAsset(url: result.url), timeRange: timeRange) { url in
            guard let url else {
                completion(nil)
                return
            }
            var trimmed = Result(url: url, duration: duration, shapes: result.shapes.trimmed(to: range), metadata: result.metadata.trimmed(to: range))
            trimmed.isFinished = true
            completion(trimmed)
        }
    }

    /// Parts recorded one after another (the recording went on after a stop) as one message: their pictures, sound
    /// and side tracks end to end (`DualRoundVideoFileFinisher.joined`, each part as long as its pictures) in a
    /// pass-through copy, their shapes and reactions in its time.
    private static func join(_ parts: [Result], completion: @escaping (Result?) -> Void) {
        Task {
            let composition: AVMutableComposition
            let offsets: [Double]
            do {
                (composition, offsets) = try await DualRoundVideoFileFinisher.joined(parts.map(\.url))
            } catch {
                DispatchQueue.main.async {
                    completion(nil)
                }
                return
            }
            let joinedOffsets = offsets
            self.finishFile(composition, timeRange: nil) { url in
                #if DEBUG
                DebugLog.print("joined \(parts.count) parts at \(joinedOffsets.map { String(format: "%.2f", $0) }): \(url == nil ? "failed" : "ok")")
                #endif
                guard let url, let last = parts.last, let lastOffset = joinedOffsets.last else {
                    completion(nil)
                    return
                }
                guard let metadata = DualRoundVideoMetadata.joined(parts.map(\.metadata), offsets: joinedOffsets) else {
                    try? FileManager.default.removeItem(at: url)
                    completion(nil)
                    return
                }
                var joined = Result(url: url, duration: lastOffset + last.duration, shapes: DualRoundVideoShapeTimeline.joined(parts.map(\.shapes), offsets: joinedOffsets), metadata: metadata)
                joined.isFinished = true
                completion(joined)
            }
        }
    }

    /// `asset` (or `timeRange` of it) as the file that is sent (`DualRoundVideoFileFinisher.finish`: a pass-through copy,
    /// nothing re-encoded, the side track kept, fast start), in a new `.mp4`. On the main queue: the file, or nil.
    private static func finishFile(_ asset: AVAsset, timeRange: CMTimeRange?, completion: @escaping (URL?) -> Void) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("dual-round-\(UUID().uuidString).mp4")
        Task {
            var isDone = true
            do {
                try await DualRoundVideoFileFinisher.finish(asset, timeRange: timeRange, to: url)
            } catch {
                isDone = false
                try? FileManager.default.removeItem(at: url)
            }
            let result = isDone ? url : nil
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    // MARK: Dismissal

    private var allControls: [UIView] {
        return [self.timerPanel, self.cameraButtons, self.flashButton, self.lockPanel, self.recordButton, self.trashBackground, self.trashButton, self.timeline, self.resumeButton, self.viewOnceButton, self.musicControl]
    }

    /// Every island on the screen, each with how it goes: its glass thinning to nothing (as the system's glass does — an
    /// island's alpha would fade its icon on its own, the glass on its own time) and what lies on it fading with it.
    private var controlIslands: [(view: UIView, dematerialize: () -> Void)] {
        let glassButton = { (button: GlassIconButton) -> (view: UIView, dematerialize: () -> Void) in
            return (button, {
                button.glass.setMaterialized(false)
                button.glass.contentView.alpha = 0.0
            })
        }
        var islands = [glassButton(self.flashButton), glassButton(self.resumeButton), glassButton(self.viewOnceButton)]
        // (Flip and Dual, each on its own: their view is the row's whole band.)
        for button in [self.cameraButtons.flipButton, self.cameraButtons.dualButton] where !button.isHidden {
            islands.append(glassButton(button))
        }
        islands.append((self.timerPanel, {
            self.timerPanel.background.setMaterialized(false)
            self.timerPanel.setContentAlpha(0.0)
        }))
        islands.append((self.lockPanel, {
            self.lockPanel.background.setMaterialized(false)
            self.lockPanel.setContentAlpha(0.0)
        }))
        islands.append((self.timeline, {
            self.timeline.background.setMaterialized(false)
            self.timeline.setContentAlpha(0.0)
        }))
        islands.append((self.trashBackground, {
            self.trashBackground.setMaterialized(false)
            self.trashButton.alpha = 0.0
        }))
        islands.append((self.shapePicker, { self.shapePicker.dematerialize() }))
        islands.append((self.musicControl, { self.musicControl.dematerialize() }))
        islands.append((self.recordButton, { self.recordButton.alpha = 0.0 }))
        return islands
    }

    /// The controls go at once and quickly, ahead of the blur (the chat's input bar must not show through them) — all
    /// together, on one spring ("Все должно быть синхронно"): every island dematerializes, its icon fading with its glass,
    /// shrinking a touch round its own middle. (Before, the glass and the icons went each on its own time, the shapes'
    /// island on a spring of its own, and Flip and Dual shrank towards the middle of their band — off to one side.)
    private func dematerializeControls(except kept: UIView? = nil) {
        UIView.animate(springDuration: 0.22, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            self.progressArc.alpha = 0.0
            for island in self.controlIslands where island.view !== kept {
                island.dematerialize()
                island.view.transform = island.view.transform.scaledBy(x: 0.88, y: 0.88)
            }
        }
    }

    private func beginDismissal(blurDuration: Double = 0.34) {
        // (A circle still coming out goes to its place at once — unless it is turning back, see the cancel.)
        let turning = self.genie?.isTurningBack ?? false
        // The cameras' last pictures (blurred) stand in for them while they start up next time.
        CameraLastFrames.store(self.pipeline.latestImages(), context: self.pipeline.compositor.context)
        if !turning {
            self.genie?.finish()
        }
        self.dials.forEach { $0.hide() }
        self.phase = .dismissing
        // (Should the screen go while the send menu has the circle: it goes from its place.)
        self.takeCircleBack(holding: false)
        self.reactionReplay?.stop()
        self.reactionReplay = nil
        self.dismissTooltip()
        // Drops of glass still on their way and bursts still flying go with the controls (left behind, they would
        // hang over the chat while the circle flies off, then vanish with the screen).
        let leftBehind = self.bursts.allObjects + [self.pour].compactMap { $0 }
        if !leftBehind.isEmpty {
            UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState]) {
                for view in leftBehind {
                    view.alpha = 0.0
                }
            }
        }
        // The flash's lights go out with it (the screen's brightness given back).
        self.endFlashLevel(animated: false)
        self.updateLights()
        // (A beat after the controls start to go, so the chat's own input bar never shows through them.)
        self.setBackgroundBlurred(false, duration: blurDuration, delay: 0.05)
    }

    private var isReleased = false

    /// No longer in the chat's way: touches go through to it.
    private func release() {
        guard !self.isReleased else {
            return
        }
        self.isReleased = true
        self.view.isUserInteractionEnabled = false
        self.updateChatStandsStill()
        self.onReleased?()
    }

    private func finishDismissal() {
        self.release()
        let leftovers = self.leftoverFiles
        self.leftoverFiles = []
        for url in leftovers {
            try? FileManager.default.removeItem(at: url)
        }
        self.onDismissed?()
    }

    /// What the flight's shadow follows: the outline on screen (a morph on the way included), giving way while the
    /// picture turns over (the sheet casts its own shadow then, drawn into the picture) — not a disc around a heart
    /// or behind a sheet seen edge on.
    private func liftShadow(of circle: UIView) -> (CFTimeInterval) -> (path: CGPath?, strength: CGFloat) {
        let flips = self.result?.flips ?? []
        let animator = self.pipeline.animator
        var shown: DualRoundVideoShapeProfile?
        return { [weak circle] displayTime in
            guard let circle else {
                return (nil, 1.0)
            }
            let profile: DualRoundVideoShapeProfile
            let turning: CGFloat
            if let player = circle as? RoundVideoPlayerView {
                profile = player.displayedProfile(atDisplay: displayTime)
                let time = player.time(atDisplay: displayTime)
                turning = flips.reduce(0.0) { max($0, smoothstep(CGFloat($1.lowerBound) - 0.05, CGFloat($1.lowerBound) + 0.06, CGFloat(time)) * (1.0 - smoothstep(CGFloat($1.upperBound) - 0.08, CGFloat($1.upperBound) + 0.06, CGFloat(time)))) }
            } else {
                profile = animator.shape(at: displayTime).profile
                turning = animator.layout(at: displayTime).stickerFlip == nil ? 0.0 : 1.0
            }
            guard profile != shown else {
                return (nil, 1.0 - turning)
            }
            shown = profile
            let square = DualRoundVideoLayout.square(in: circle.bounds)
            let path = profile.isCircle ? CGPath(ellipseIn: square, transform: nil) : profile.path(center: CGPoint(x: square.midX, y: square.midY), radius: square.width / 2.0)
            return (path, 1.0 - turning)
        }
    }

    /// Cancel while recording: the circle shrinks back into the button it came from.
    private func dismissIntoRecordButton() {
        let swallowed = { [weak self] in
            self?.popFeedback.impactOccurred(intensity: 0.6)
            self?.onSwallowed?()
            self?.finishDismissal()
        }
        // Let go while it was still coming out: it turns back from wherever it had got to (not from the circle in
        // place), in as much less time as it has less far to go.
        let comingOut = self.genie
        self.genie = nil
        let turnedBack = comingOut?.turnBack(completion: swallowed)
        if turnedBack == nil {
            comingOut?.finish()
        }
        self.genie = turnedBack != nil ? comingOut : nil
        self.beginDismissal(blurDuration: 0.28)
        // (The shapes' island goes with the others, as it is: see `dematerializeControls`.)
        self.shapePicker.isUserInteractionEnabled = false
        let circle = self.presentedCircle
        let button = self.recordButton.layer.presentation()?.frame ?? self.recordButton.frame
        let target = CGPoint(x: button.midX, y: button.midY)
        // Everything goes but the button that takes the circle back: it collapses in step with the circle going down
        // the funnel into it, to the chat's button's size and into that button, a soft rumble building.
        self.dematerializeControls(except: self.recordButton)
        let duration = turnedBack ?? GenieRevealView.absorbDuration
        self.recordButton.collapse(duration: duration)
        self.softFeedback.prepare()
        for (time, intensity) in [(0.28, 0.2), (0.52, 0.3), (0.76, 0.42)] as [(Double, CGFloat)] {
            DispatchQueue.main.asyncAfter(deadline: .now() + time * duration) { [weak self] in
                self?.softFeedback.impactOccurred(intensity: intensity)
            }
        }
        guard turnedBack == nil else {
            self.onAbsorbing?(duration)
            return
        }
        // As it came: the genie, the other way — down a swirling funnel into the button, faster and faster.
        if circle === self.previewView, let genie = GenieRevealView.make(canvas: self.previewView.frame, mouth: self.recordButton.frame, absorbing: true, renderCanvas: { [weak self] texture, commandBuffer, time in
            self?.previewView.renderFrame(to: texture, commandBuffer: commandBuffer, at: time)
        }) {
            self.onAbsorbing?(duration)
            genie.frame = self.view.bounds
            self.view.insertSubview(genie, aboveSubview: self.previewView)
            genie.layoutIfNeeded()
            // (The circle stays until the genie's first frame stands in for it: the same picture, in the same frame.)
            genie.onFirstFrame = { [weak self] in
                self?.previewView.alpha = 0.0
            }
            // Into the button wherever it is now: a slide to cancel leaves it under the finger, springing back.
            genie.mouthFollows = { [weak self] in
                return self?.recordButton.layer.presentation()?.frame
            }
            self.genie = genie
            genie.run {
                swallowed()
            }
            return
        }
        self.onAbsorbing?(0.28)
        UIView.animate(withDuration: 0.1, delay: 0.16, options: [.curveEaseIn]) {
            circle.alpha = 0.0
        }
        UIView.animate(springDuration: 0.28, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [], animations: {
            circle.center = target
            circle.transform = CGAffineTransform(scaleX: 0.08, y: 0.08)
        }, completion: { _ in
            swallowed()
        })
    }

    /// Delete from preview: the circle(s) break into dust (Telegram's message-deletion "Thanos" effect) and a
    /// little tornado sucks the dust into the trash: its lid swings open, its glass island swells and fills with
    /// light as the grains pour in, and it gulps everything with a slam at the end.
    private func dismissIntoTrash() {
        self.phase = .dismissing
        self.dismissTooltip()
        let deleteFile = { [weak self] in
            for url in self?.trimState.filesToDropOnDelete(whole: self?.result) ?? [] {
                try? FileManager.default.removeItem(at: url)
            }
        }
        guard let playerView = self.playerView, self.isPlayerShown else {
            deleteFile()
            self.dismissIntoTrashFallback()
            return
        }
        playerView.pause()
        playerView.snapshot { [weak self] image in
            // The picture is taken: the recording itself can go now.
            deleteFile()
            guard let self else {
                return
            }
            guard let image else {
                NSLog("[DustEffect] fallback: no snapshot")
                self.dismissIntoTrashFallback()
                return
            }
            // The picture goes to the GPU off the main thread; then the dust replaces the circle in one frame.
            // (`playerView` strongly, as before: the dust needs it until its first frame.)
            DustEffectView.prepare(image) { [weak self, playerView] texture in
                guard let self else {
                    return
                }
                guard let texture, let dust = DustEffectView.make(frame: self.view.bounds) else {
                    NSLog("[DustEffect] fallback: no texture / Metal")
                    self.dismissIntoTrashFallback()
                    return
                }
                dust.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                self.view.insertSubview(dust, aboveSubview: playerView)
                dust.layoutIfNeeded()
                let circleFrame = playerView.frame
                dust.onFirstFrame = { [weak self, weak playerView] in
                    playerView?.alpha = 0.0
                    self?.previewView.alpha = 0.0
                }
                let trashCenter = CGPoint(x: self.trashFrame.midX, y: self.trashFrame.midY)
                // The blur clears as the dust flies, and the chat is free at once: only the trash still plays.
                self.beginDismissal(blurDuration: 0.5)
                self.release()
                // Into the bin's mouth, just under the lid. (The picture is the canvas; the funnel is the circle's.)
                dust.run(texture: texture, rect: circleFrame, radius: DualRoundVideoLayout.square(in: circleFrame).width / 2.0, target: CGPoint(x: trashCenter.x, y: trashCenter.y - 3.0)) { [weak dust] in
                    dust?.removeFromSuperview()
                }
                self.animateTrashSuction(from: CGPoint(x: circleFrame.midX, y: circleFrame.midY), duration: DustEffectView.duration)
            }
        }
    }

    private func animateTrashSuction(from source: CGPoint, duration: Double) {
        let trashCenter = CGPoint(x: self.trashFrame.midX, y: self.trashFrame.midY)
        let length = max(1.0, hypot(source.x - trashCenter.x, source.y - trashCenter.y))
        let direction = CGPoint(x: (source.x - trashCenter.x) / length, y: (source.y - trashCenter.y) / length)
        let side = self.trashFrame.width
        self.view.bringSubviewToFront(self.trashBackground)

        self.stepAsideForTrash()

        // Light gathers around the trash and inside its glass as the grains pour in.
        // (Softer at night: white would glare on the dark screen.)
        let isNight = self.traitCollection.isNight
        let glow = Self.radialLight(alpha: isNight ? 0.32 : 0.85)
        glow.bounds = CGRect(x: 0.0, y: 0.0, width: side * 4.2, height: side * 4.2)
        glow.position = trashCenter
        self.view.layer.insertSublayer(glow, below: self.trashBackground.layer)
        let light = Self.radialLight(alpha: isNight ? 0.45 : 0.95)
        light.frame = self.trashBackground.bounds
        // (In the glass, under the icon.)
        self.trashBackground.contentView.layer.insertSublayer(light, at: 0)
        Self.animate(glow, "opacity", from: 0.0, to: 1.0, duration: duration - 0.3, delay: 0.2, timing: .easeIn)
        Self.animate(glow, "transform.scale", from: 0.45, to: 1.0, duration: duration - 0.3, delay: 0.2, timing: .easeOut)
        Self.animate(light, "opacity", from: 0.0, to: 1.0, duration: duration - 0.45, delay: 0.35, timing: .easeIn)

        // The trash inhales: the lid swings open towards the dust and the glass island slowly swells…
        self.softFeedback.impactOccurred(intensity: 0.45)
        self.trashIcon.openLid(delay: 0.1)
        UIView.animate(springDuration: 0.4, bounce: 0.25, initialSpringVelocity: 0.0, delay: 0.1, options: [], animations: {
            // (The icon is in the glass and swells with it; it leans towards the dust.)
            self.trashButton.transform = CGAffineTransform(translationX: direction.x * 1.5, y: direction.y * 1.5)
        })
        UIView.animate(withDuration: duration - 0.3, delay: 0.15, options: [.curveEaseIn], animations: {
            self.trashBackground.transform = CGAffineTransform(scaleX: 1.16, y: 1.16)
        })
        // …with a soft rumble that builds up while the grains pour in…
        let rumble: [(time: Double, intensity: CGFloat)] = [(0.4, 0.18), (0.55, 0.22), (0.68, 0.27), (0.79, 0.32), (0.88, 0.37), (0.96, 0.42), (1.03, 0.47), (1.1, 0.52), (1.16, 0.56)]
        self.softFeedback.prepare()
        self.popFeedback.prepare()
        for tick in rumble {
            DispatchQueue.main.asyncAfter(deadline: .now() + tick.time * duration / 1.32) { [weak self] in
                self?.softFeedback.impactOccurred(intensity: tick.intensity)
            }
        }
        // …and gulps everything with a slam when the last grains are in.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration - 0.1) { [weak self] in
            guard let self else {
                return
            }
            self.popFeedback.impactOccurred(intensity: 0.8)
            self.trashIcon.gulp()
            // Gulp: the swollen island gives a quick squeeze and settles back with a springy bounce.
            UIView.animate(withDuration: 0.09, delay: 0.0, options: [.curveEaseOut, .beginFromCurrentState], animations: {
                self.trashBackground.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                self.trashButton.transform = CGAffineTransform(scaleX: 0.96, y: 0.96)
            }, completion: { _ in
                UIView.animate(springDuration: 0.5, bounce: 0.5, initialSpringVelocity: 0.0, delay: 0.0, options: [.beginFromCurrentState], animations: {
                    self.trashBackground.transform = .identity
                    self.trashButton.transform = .identity
                })
            })
            Self.animate(glow, "opacity", from: 1.0, to: 0.0, duration: 0.45, timing: .easeOut)
            Self.animate(glow, "transform.scale", from: 1.0, to: 1.5, duration: 0.45, timing: .easeOut)
            Self.animate(light, "opacity", from: 1.0, to: 0.0, duration: 0.5, timing: .easeOut)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                glow.removeFromSuperlayer()
                light.removeFromSuperlayer()
            }
            self.turnTrashIntoAttach(delay: 0.28)
        }
    }

    /// Everything but the trash steps aside: only the dust (or the shrinking circle) and the trash remain, over
    /// the chat's own input coming back from under the clearing blur.
    private func stepAsideForTrash() {
        let controls = self.allControls.filter { $0 !== self.trashBackground && $0 !== self.trashButton }
        UIView.animate(springDuration: 0.26, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [], animations: {
            self.progressArc.alpha = 0.0
            for view in controls {
                view.alpha = 0.0
                view.transform = view.transform.scaledBy(x: 0.88, y: 0.88)
            }
        })
    }

    /// The trash has done its job: its glyph turns into the chat's attach glyph — the same glass, the same place,
    /// so once it has settled the chat's own button takes over unseen. Without a glyph it just fades.
    private func turnTrashIntoAttach(delay: Double) {
        guard let attachIcon = self.attachIcon else {
            UIView.animate(springDuration: 0.3, bounce: 0.0, initialSpringVelocity: 0.0, delay: delay, options: [], animations: {
                for view in [self.trashBackground, self.trashButton] as [UIView] {
                    view.alpha = 0.0
                    view.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
                }
            }, completion: { [weak self] _ in
                self?.finishDismissal()
            })
            return
        }
        let clip = UIImageView(image: attachIcon)
        clip.bounds = CGRect(origin: .zero, size: attachIcon.size)
        clip.center = CGPoint(x: self.trashButton.bounds.midX, y: self.trashButton.bounds.midY)
        clip.alpha = 0.0
        clip.transform = CGAffineTransform(rotationAngle: -0.6).scaledBy(x: 0.4, y: 0.4)
        self.trashButton.addSubview(clip)
        // Wide, the controls are at the right and the chat's button far left: the glass slides home along the bar as
        // its glyph turns (a longer spring for the longer way, with the same give).
        var home: CGPoint?
        if let attachRect = self.attachRect, abs(attachRect.midX - self.trashBackground.center.x) > 1.0 || abs(attachRect.midY - self.trashBackground.center.y) > 1.0 {
            home = CGPoint(x: attachRect.midX, y: attachRect.midY)
        }
        UIView.animate(springDuration: home == nil ? 0.4 : 0.55, bounce: 0.3, initialSpringVelocity: 0.0, delay: delay, options: [], animations: {
            self.trashIcon.alpha = 0.0
            self.trashIcon.transform = CGAffineTransform(rotationAngle: 0.6).scaledBy(x: 0.4, y: 0.4)
            clip.alpha = 1.0
            clip.transform = .identity
            if let home {
                self.trashBackground.center = home
            }
        }, completion: { [weak self] _ in
            self?.finishDismissal()
        })
    }

    /// White light fading out from the center (radius = half the layer's size).
    private static func radialLight(alpha: CGFloat) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.type = .radial
        layer.colors = [UIColor(white: 1.0, alpha: alpha).cgColor, UIColor(white: 1.0, alpha: alpha * 0.35).cgColor, UIColor(white: 1.0, alpha: 0.0).cgColor]
        layer.locations = [0.0, 0.35, 1.0]
        layer.startPoint = CGPoint(x: 0.5, y: 0.5)
        layer.endPoint = CGPoint(x: 1.0, y: 1.0)
        layer.opacity = 0.0
        return layer
    }

    private static func animate(_ layer: CALayer, _ keyPath: String, from: CGFloat, to: CGFloat, duration: Double, delay: Double = 0.0, timing: CAMediaTimingFunctionName) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + delay
        animation.fillMode = .backwards
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.setValue(to, forKeyPath: keyPath)
        CATransaction.commit()
        layer.add(animation, forKey: keyPath)
    }

    private func dismissIntoTrashFallback() {
        let circle = self.presentedCircle
        let target = CGPoint(x: self.trashFrame.midX, y: self.trashFrame.midY)
        self.beginDismissal(blurDuration: 0.4)
        self.release()
        self.stepAsideForTrash()
        UIView.animate(springDuration: 0.36, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [], animations: {
            circle.center = target
            circle.transform = CGAffineTransform(scaleX: 0.06, y: 0.06)
        })
        UIView.animate(withDuration: 0.1, delay: 0.2, options: [.curveEaseIn]) {
            circle.alpha = 0.0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.popFeedback.impactOccurred(intensity: 0.6)
            self?.trashIcon.gulp()
            self?.turnTrashIntoAttach(delay: 0.2)
        }
    }

    /// Send: the circle flies into its chat bubble while the screen dissolves around it, and the recording
    /// progress spirals around it into the bubble's upload ring.
    private func dismiss(flyTo target: CGRect?) {
        self.beginDismissal()
        let circle = self.presentedCircle
        let controls = self.allControls
        // At once and quickly, ahead of the blur: the chat's input bar must not show through them.
        UIView.animate(springDuration: 0.2, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: Self.interactive) {
            for view in controls {
                view.alpha = 0.0
                view.transform = view.transform.scaledBy(x: 0.88, y: 0.88)
            }
        }
        guard let target else {
            UIView.animate(springDuration: 0.4, bounce: 0.0, initialSpringVelocity: 0.0, delay: 0.0, options: [], animations: {
                circle.alpha = 0.0
                circle.transform = CGAffineTransform(scaleX: 0.9, y: 0.9)
                self.progressArc.alpha = 0.0
            }, completion: { [weak self] _ in
                self?.finishDismissal()
            })
            return
        }
        // The circle (not its canvas) lands on the bubble's circle.
        let circleSide = circle.bounds.width / DualRoundVideoLayout.canvasScale
        let scale = target.width / circleSide
        let startCenter = circle.center
        let targetCenter = CGPoint(x: target.midX, y: target.midY)
        let progress = self.progressArc.progress
        let startArc = self.progressArc.restingArc(around: self.previewFrame)
        var landed = false
        // A throw: up and along an arc into the bubble, landing with its momentum (see `CircleFlight`).
        let flight = CircleFlight(view: circle, to: targetCenter, scale: scale, circleSide: circleSide) { [weak self] in
            landed = true
            guard let self else {
                return
            }
            self.flight = nil
            self.progressArc.isHidden = true
            self.onSendLanded?(progress)
            self.finishDismissal()
        }
        self.flight = flight
        flight.liftShadow = self.liftShadow(of: circle)
        // Sending progress switched off for now: the bar goes with the circle instead — it stays under it, following
        // it every frame as it flies and shrinks, and draws in towards its middle, fading, as it goes (never left
        // behind, never torn off it).
        if !Self.showsSendProgress {
            let distance = max(hypot(targetCenter.x - startCenter.x, targetCenter.y - startCenter.y), 1.0)
            flight.onFrame = { [weak self] center, size in
                guard let self else {
                    return
                }
                let moved = hypot(center.x - startCenter.x, center.y - startCenter.y) / distance
                let left = 1.0 - smoothstep(0.0, 0.55, moved)
                var arc = startArc
                arc.center = center
                arc.circleRadius = startArc.circleRadius * size
                arc.radius = arc.circleRadius + RecordingProgressArcView.gap * size
                arc.trackSweep = startArc.trackSweep * left
                arc.start = .pi / 2.0 + arc.trackSweep / 2.0
                arc.fillSweep = arc.trackSweep * progress
                arc.lineWidth = RecordingProgressArcView.lineWidth * max(size, 0.5)
                self.progressArc.setArc(arc)
                self.progressArc.alpha = smoothstep(0.0, 0.3, left)
            }
        }
        flight.run()

        guard Self.showsSendProgress else {
            return
        }
        // Synchronized with the circle: every frame the arc is placed around where the circle is on screen. It
        // winds one and a half turns (counterclockwise, the way it fills) from under the circle to the top of
        // the bubble, closing its track into a full ring as it goes.
        let travel = CGPoint(x: targetCenter.x - startCenter.x, y: targetCenter.y - startCenter.y)
        let distance = max(hypot(travel.x, travel.y), 0.001)
        let windUp = 3.0 * CGFloat.pi + startArc.trackSweep / 2.0
        self.progressArc.runFlight { [weak self, weak circle] in
            guard let self, let circle, !landed, let layer = circle.layer.presentation() else {
                return false
            }
            let moved = CGPoint(x: layer.position.x - startCenter.x, y: layer.position.y - startCenter.y)
            let u = min(max((moved.x * travel.x + moved.y * travel.y) / (distance * distance), 0.0), 1.0)
            let circleRadius = circleSide / 2.0 * layer.transform.m11
            let close = smoothstep(0.08, 0.9, u)
            var arc = startArc
            arc.center = layer.position
            arc.circleRadius = circleRadius
            arc.radius = lerp(circleRadius + RecordingProgressArcView.gap, circleRadius - 3.5, u)
            arc.start = startArc.start - windUp * u
            arc.trackSweep = lerp(startArc.trackSweep, 2.0 * .pi, close)
            arc.fillSweep = arc.trackSweep * progress
            arc.lineWidth = lerp(RecordingProgressArcView.lineWidth, 3.0, u)
            self.progressArc.setArc(arc)
            return true
        }
    }
}

@available(iOS 17.0, *)
extension DualVideoMessageCameraController: UIGestureRecognizerDelegate {
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.zoomPinch {
            return self.mainDial() === self.zoomControl
        }
        if gestureRecognizer === self.dialHold {
            // (Not on the small circle: holding it drags it.)
            return self.mainDial() != nil && !self.isOnPip(gestureRecognizer.location(in: self.previewView))
        }
        if gestureRecognizer === self.sendHold {
            let point = gestureRecognizer.location(in: self.view)
            return self.onSendMenu != nil && self.opensSendMenu(distanceToSend: hypot(point.x - self.sendButtonCenter.x, point.y - self.sendButtonCenter.y))
        }
        if gestureRecognizer === self.outsideTap {
            // Only while the island is open, and not on it.
            return self.shapePicker.isExpanded && !self.shapePicker.point(inside: gestureRecognizer.location(in: self.shapePicker), with: nil)
        }
        guard gestureRecognizer === self.pipPan else {
            return true
        }
        return (self.phase == .recording || self.phase == .locked) && self.state.isDualEnabled && self.isOnPip(self.circleTouchStart)
    }

    /// Where the finger first touches the circle (the pan only begins once it has moved a little).
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer === self.pipPan {
            self.circleTouchStart = touch.location(in: self.previewView)
        }
        return true
    }

    /// The circle's gestures don't wait for (or block) gestures elsewhere: the hold-to-record finger keeps holding
    /// the record button while another finger drags the PiP or zooms. On the circle itself they win over the tap.
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.outsideTap || otherGestureRecognizer === self.outsideTap {
            return true
        }
        let own = [self.pipPan, self.zoomPinch, self.dialHold]
        guard own.contains(where: { $0 === gestureRecognizer }) || own.contains(where: { $0 === otherGestureRecognizer }) else {
            return false
        }
        let other = own.contains(where: { $0 === gestureRecognizer }) ? otherGestureRecognizer : gestureRecognizer
        return !(other.view?.isDescendant(of: self.previewView) ?? false)
    }
}

@available(iOS 17.0, *)
private extension DialScale {
    /// The front camera's masks, as the dial has them.
    static func masks(strings: DualVideoMessageStrings) -> DialScale {
        return DialScale.items(symbols: DualCameraMask.allCases.map(\.symbol), names: DualCameraMask.allCases.map { strings.maskNames[$0] ?? "" })
    }
}
