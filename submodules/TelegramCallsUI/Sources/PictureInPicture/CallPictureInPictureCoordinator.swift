import Foundation
import UIKit
import AVKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramPresentationData
import CallScreen

/// The Picture in Picture window of the current call, 1:1 or group (spec "Ownership"). It belongs to the call, not to a
/// screen: `SharedAccountContext` creates it with the call and invalidates it when the call ends or is replaced, so the
/// window survives its call screen closing. iOS owns the window; this object owns its `AVPictureInPictureController`
/// and the content, and keeps the window open for as long as it lives.
///
/// - It starts when the user leaves the app from a call screen (the system's automatic start) or closes the call
///   screen in the app (`screenWillClose`), whenever there is a video to show.
/// - It stays open until the user closes it, comes back through it, opens the call screen in the app, or the call
///   ends. Coming back to the app closes it only when leaving the app opened it.
public final class CallPictureInPictureCoordinator: NSObject, AVPictureInPictureControllerDelegate {
    public enum Call {
        case privateCall(PresentationCall)
        case videoChat(VideoChatCall)
    }

    /// Whether your own camera keeps sending while the app is in the background, so that it still counts toward the
    /// window's availability there.
    static let ownCameraSendsInBackground: Bool = true

    private let sharedContext: SharedAccountContext
    private var call: Call
    /// The group-call killswitch (`CallPictureInPictureSwitch`), read once here for every call kind: a 1:1 call can
    /// become a conference.
    let isEnabledForGroupCalls: Bool

    /// Brings the call screen back when the user taps the window's return button. Calls its argument with whether it
    /// did.
    public var restoreScreen: ((@escaping (Bool) -> Void) -> Void)?

    public private(set) var isWindowActive: Bool = false
    private let isWindowActivePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    public var isWindowActiveSignal: Signal<Bool, NoError> {
        return self.isWindowActivePromise.get()
    }

    private var session = CallPictureInPictureSession()
    private var isAppActive: Bool = true
    private var isScreenVisible: Bool = false
    private var isCallEnded: Bool = false
    private var isInvalidated: Bool = false
    private var isAvailable: Bool = false

    private let contentView: CallPictureInPictureContentView
    private var contentController: UIViewController?
    private var pictureInPictureController: AVPictureInPictureController?
    /// The view the window animates from and back to, held strongly: the system keeps only a weak reference.
    private var sourceView: UIView?
    /// A call screen that appeared while the window was open: it becomes the source once the window has closed, never
    /// under an open window.
    private var pendingSourceView: UIView?
    /// This coordinator, held by itself after invalidation while its window is still open, so that the controller
    /// outlives the window; released when the window stops, or after `windowStopTimeout`.
    private var keepsAliveUntilWindowStops: CallPictureInPictureCoordinator?
    private static let windowStopTimeout: Double = 3.0

    private var privateCallState: PresentationCallState?
    private var privateCallPeer: EnginePeer?
    private var privateCallRemoteVideo: VideoSource?

    private var subjectRule = CallPictureInPictureSubjectRule()
    private var pinnedSubject: CallPictureInPictureSubject?
    private var groupCallMembers: PresentationGroupCallMembers?
    private var groupCallMyPeerId: EnginePeer.Id?
    private var groupCallSubject: CallPictureInPictureSubject?
    private var groupCallVideoEndpointId: String?
    private var groupCallVideo: VideoSource?
    private var sentVideoRequest: PresentationGroupCallRequestedVideo?
    /// Identifies the latest scheduled re-evaluation of the rule; an earlier one that fires does nothing.
    private var reevaluationToken: Int = 0

    private var appIsActiveDisposable: Disposable?
    private var callStateDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var membersDisposable: Disposable?

    public init(sharedContext: SharedAccountContext, call: Call) {
        self.sharedContext = sharedContext
        self.call = call

        let accountContext = CallPictureInPictureCoordinator.accountContext(call: call)
        // The configuration is JSON; only the killswitch's own key matters to the rule.
        let killswitchValue = accountContext.currentAppConfiguration.with({ $0 }).data?[CallPictureInPictureSwitch.appConfigurationKey]
        self.isEnabledForGroupCalls = CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: killswitchValue.map { [CallPictureInPictureSwitch.appConfigurationKey: $0] })

        let presentationData = sharedContext.currentPresentationData.with({ $0 })
        self.contentView = CallPictureInPictureContentView(context: accountContext, pausedTitle: presentationData.strings.VoiceChat_VideoPaused)

        super.init()

        Logger.shared.log("CallPiP", "coordinator created for \(CallPictureInPictureCoordinator.describe(call)), group calls \(self.isEnabledForGroupCalls ? "enabled" : (CallPictureInPictureSwitch.isOnForGroupCalls ? "disabled by the killswitch" : "off in this build"))")

        self.contentView.onPreferredContentSizeChanged = { [weak self] size in
            guard let self, let contentController = self.contentController else {
                return
            }
            contentController.preferredContentSize = size
        }

        self.appIsActiveDisposable = (sharedContext.applicationBindings.applicationIsActive
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] isActive in
            guard let self else {
                return
            }
            self.applicationIsActiveUpdated(isActive)
        })

        self.subscribeToCall()
    }

    deinit {
        self.appIsActiveDisposable?.dispose()
        self.callStateDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.membersDisposable?.dispose()
    }

    /// The same call in a new form (a 1:1 call upgraded to a conference): the window stays through it.
    public func isContinuation(to call: Call) -> Bool {
        return CallPictureInPictureCallIdentity.isContinuation(from: CallPictureInPictureCoordinator.identity(self.call), to: CallPictureInPictureCoordinator.identity(call))
    }

    /// The call continued in a new form (`isContinuation(to:)`): the window, its content and its source view stay, and
    /// the coordinator follows the new call. A group or conference call while they are off (in this build, or by the
    /// killswitch) ends the window instead.
    public func updateCall(_ call: Call) {
        if self.isInvalidated {
            return
        }
        Logger.shared.log("CallPiP", "the call continues as \(CallPictureInPictureCoordinator.describe(call))")
        self.call = call
        if self.isDisabledByKillswitch {
            Logger.shared.log("CallPiP", "group calls are off (in this build or by the killswitch), closing")
            self.invalidate()
            return
        }
        // A call that continues has not ended, whatever its 1:1 session did on the way.
        self.isCallEnded = false
        if case .videoChat(.group) = call {
            // The conference's own video from now on; the 1:1 screen's source is let go.
            self.privateCallRemoteVideo = nil
        }
        self.subscribeToCall()
    }

    /// An open window keeps the group screen from being pushed when the call it shows becomes a conference; its
    /// return button opens it.
    public var allowsGroupScreenPushOnUpgrade: Bool {
        return self.session.allowsGroupScreenPushOnUpgrade
    }

    /// Ends the window and lets go of everything; the coordinator is not used again.
    public func invalidate() {
        if self.isInvalidated {
            return
        }
        let isWindowOpen = self.session.isActive || self.pictureInPictureController?.isPictureInPictureActive == true
        self.isInvalidated = true
        Logger.shared.log("CallPiP", "invalidated\(isWindowOpen ? ", closing the window" : "")")
        // Idle at once: an upgrade that ends the window pushes the group screen, and the window's stop restores
        // nothing (the call it would restore is gone).
        self.session.invalidate()
        self.restoreScreen = nil

        self.appIsActiveDisposable?.dispose()
        self.callStateDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.membersDisposable?.dispose()
        self.reevaluationToken += 1
        self.sendVideoRequest(nil)

        if let pictureInPictureController = self.pictureInPictureController {
            pictureInPictureController.canStartPictureInPictureAutomaticallyFromInline = false
            if isWindowOpen {
                // The controller is never freed under an open window (spec "Verification"): it stays, with this
                // coordinator kept alive as its delegate, until the window reports that it stopped.
                self.keepsAliveUntilWindowStops = self
                pictureInPictureController.stopPictureInPicture()
                Queue.mainQueue().after(CallPictureInPictureCoordinator.windowStopTimeout, { [weak self] in
                    guard let self, self.keepsAliveUntilWindowStops != nil else {
                        return
                    }
                    Logger.shared.log("CallPiP", "the window did not report stopping, letting go of the controller")
                    self.releaseController()
                })
            } else {
                self.releaseController()
            }
        }
        self.pendingSourceView = nil
        self.contentView.isRenderingEnabled = false
        self.privateCallRemoteVideo = nil
        self.groupCallVideo = nil
        self.setWindowActive(false)
    }

    /// Lets go of the controller, its content and the source view, and of the keep-alive an open window held at
    /// invalidation. All of them are released on the next turn: this may run inside one of the controller's own
    /// delegate calls, where neither the controller nor its delegate may lose its last reference.
    private func releaseController() {
        self.pictureInPictureController?.delegate = nil
        let released: [AnyObject?] = [self.pictureInPictureController, self.contentController, self.sourceView, self.keepsAliveUntilWindowStops]
        self.pictureInPictureController = nil
        self.contentController = nil
        self.sourceView = nil
        self.keepsAliveUntilWindowStops = nil
        Queue.mainQueue().justDispatch {
            withExtendedLifetime(released) {
            }
        }
    }

    // MARK: - Call screens

    /// A call screen became visible. Closes an open window while the app is active (the user opened the call screen
    /// in the app); in the background (the 1:1 screen swapped for the group screen at an upgrade) the window stays.
    func screenDidAppear(sourceView: UIView) {
        if self.isInvalidated || self.isDisabledByKillswitch {
            return
        }
        self.isScreenVisible = true
        if self.session.isActive {
            if sourceView !== self.sourceView {
                Logger.shared.log("CallPiP", "new source view while the window is open, deferred until it closes")
                self.pendingSourceView = sourceView
            }
            if self.session.stopsWhenScreenAppears(isAppActive: self.isAppActive) {
                Logger.shared.log("CallPiP", "call screen appeared, closing the window")
                self.pictureInPictureController?.stopPictureInPicture()
            }
        } else {
            self.setSourceView(sourceView)
        }
        self.updateAutomaticStart()
    }

    /// The user closed the call screen in the app (back, swipe down, minimize): the window opens when there is
    /// something to show.
    func screenWillClose() {
        if self.isInvalidated {
            return
        }
        self.isScreenVisible = false
        if let pictureInPictureController = self.pictureInPictureController, !self.session.isActive, self.isAvailable {
            if pictureInPictureController.isPictureInPicturePossible {
                Logger.shared.log("CallPiP", "starting after the call screen closed")
                self.session.requestStartAfterScreenClose()
                pictureInPictureController.startPictureInPicture()
            } else {
                Logger.shared.log("CallPiP", "call screen closed, the window is not possible now")
            }
        }
        self.updateAutomaticStart()
    }

    /// The call screen is no longer visible (covered or gone) without the user closing it: leaving the app now starts
    /// nothing.
    func screenDidDisappear() {
        if self.isInvalidated {
            return
        }
        self.isScreenVisible = false
        self.updateAutomaticStart()
    }

    /// Group calls: the video the user pinned on the call screen, the window's first choice.
    func setPinnedSubject(_ subject: CallPictureInPictureSubject?) {
        if self.isInvalidated {
            return
        }
        if self.pinnedSubject != subject {
            self.pinnedSubject = subject
            self.update()
        }
    }

    /// The 1:1 call screen's own remote video source. The window shows it rather than subscribing to the call's video
    /// again: tgcalls' `InstanceV2Impl` keeps one sink for incoming channels created later, so a second subscriber
    /// could take the video away from the call screen.
    func updatePrivateCallRemoteVideo(_ video: VideoSource?) {
        if self.isInvalidated {
            return
        }
        if case .videoChat(.group) = self.call {
            return
        }
        if self.privateCallRemoteVideo !== video {
            self.privateCallRemoteVideo = video
            self.update()
        }
    }

    // MARK: - State

    private static func accountContext(call: Call) -> AccountContext {
        switch call {
        case let .privateCall(call):
            return call.context
        case let .videoChat(videoChatCall):
            switch videoChatCall {
            case let .group(group):
                return group.accountContext
            case let .conferenceSource(conferenceSource):
                return conferenceSource.context
            }
        }
    }

    private static func identity(_ call: Call) -> CallPictureInPictureCallIdentity {
        switch call {
        case let .privateCall(call):
            return .privateCall(call.internalId)
        case let .videoChat(videoChatCall):
            switch videoChatCall {
            case let .group(group):
                return .group(group.internalId, conferenceSource: group.conferenceSource)
            case let .conferenceSource(conferenceSource):
                return .conferenceSource(conferenceSource.internalId)
            }
        }
    }

    private static func describe(_ call: Call) -> String {
        switch call {
        case .privateCall:
            return "a 1:1 call"
        case .videoChat(.group):
            return "a group call"
        case .videoChat(.conferenceSource):
            return "a 1:1 call becoming a conference"
        }
    }

    /// A 1:1 call as you and the other person, for `CallPictureInPictureSubjectRule.isWindowAvailable`.
    static func privateCallParticipants(state: PresentationCallState, accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id) -> [CallPictureInPictureParticipant] {
        var ownCamera = false
        var ownScreenShare = false
        switch state.videoState {
        case let .active(isScreencast, _), let .paused(isScreencast, _):
            if isScreencast {
                ownScreenShare = true
            } else {
                ownCamera = true
            }
        case .inactive, .notAvailable:
            break
        }
        let remoteCamera: Bool
        switch state.remoteVideoState {
        case .active, .paused:
            remoteCamera = true
        case .inactive:
            remoteCamera = false
        }
        return [
            CallPictureInPictureParticipant(id: .peer(accountPeerId), isSelf: true, hasCamera: ownCamera, hasScreenShare: ownScreenShare, isSpeaking: false),
            CallPictureInPictureParticipant(id: .peer(peerId), isSelf: false, hasCamera: remoteCamera, hasScreenShare: false, isSpeaking: false)
        ]
    }

    /// A group or conference call's window while it is off (in this build, or by the killswitch): no controller, no
    /// subscriptions, no requests.
    private var isDisabledByKillswitch: Bool {
        if case .videoChat = self.call {
            return !self.isEnabledForGroupCalls
        }
        return false
    }

    private var ownCameraIsSending: Bool {
        return self.isAppActive || CallPictureInPictureCoordinator.ownCameraSendsInBackground
    }

    private func subscribeToCall() {
        self.callStateDisposable?.dispose()
        self.callStateDisposable = nil
        self.peerDisposable?.dispose()
        self.peerDisposable = nil
        self.membersDisposable?.dispose()
        self.membersDisposable = nil

        if self.isDisabledByKillswitch {
            self.update()
            return
        }
        switch self.call {
        case let .privateCall(call):
            self.subscribeToPrivateCall(call)
        case let .videoChat(videoChatCall):
            switch videoChatCall {
            case let .group(group):
                self.callStateDisposable = (group.state
                |> map { state -> EnginePeer.Id in
                    return state.myPeerId
                }
                |> distinctUntilChanged
                |> deliverOnMainQueue).startStrict(next: { [weak self] myPeerId in
                    guard let self else {
                        return
                    }
                    self.groupCallMyPeerId = myPeerId
                    self.update()
                })
                self.membersDisposable = (group.members
                |> deliverOnMainQueue).startStrict(next: { [weak self] members in
                    guard let self else {
                        return
                    }
                    self.groupCallMembers = members
                    self.update()
                })
            case let .conferenceSource(conferenceSource):
                // Still the 1:1 call: shown as one (the other person, the 1:1 screen's video).
                self.subscribeToPrivateCall(conferenceSource)
            }
        }
    }

    private func subscribeToPrivateCall(_ call: PresentationCall) {
        self.callStateDisposable = (call.state
        |> deliverOnMainQueue).startStrict(next: { [weak self] state in
            guard let self else {
                return
            }
            self.privateCallState = state
            // A conference source's 1:1 session may end as it moves into the conference; the call itself ends when
            // the call manager drops it.
            if case .privateCall = self.call {
                switch state.state {
                case .terminating, .terminated:
                    self.callDidEnd()
                default:
                    break
                }
            }
            self.update()
        })
        self.peerDisposable = (call.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: call.peerId))
        |> deliverOnMainQueue).startStrict(next: { [weak self] peer in
            guard let self else {
                return
            }
            self.privateCallPeer = peer
            self.update()
        })
    }

    private func callDidEnd() {
        if self.isCallEnded {
            return
        }
        self.isCallEnded = true
        if self.session.isActive {
            Logger.shared.log("CallPiP", "call ended, closing the window")
            // The stop below asks to restore the user interface; the ended call's screen must not come back.
            self.session.callEnded()
            self.pictureInPictureController?.stopPictureInPicture()
        }
    }

    private func applicationIsActiveUpdated(_ isActive: Bool) {
        if self.isInvalidated {
            return
        }
        self.isAppActive = isActive
        if isActive && self.session.restoresScreenWhenAppBecomesActive {
            Logger.shared.log("CallPiP", "app became active, closing the window opened by leaving it")
            self.pictureInPictureController?.stopPictureInPicture()
        }
        self.update()
    }

    private func update() {
        if self.isInvalidated {
            return
        }
        var available = false
        if !self.isDisabledByKillswitch {
            switch self.call {
            case let .privateCall(call):
                available = self.updatePrivateCall(call)
            case let .videoChat(videoChatCall):
                switch videoChatCall {
                case .group:
                    available = self.updateGroupCall(videoChatCall)
                case let .conferenceSource(conferenceSource):
                    available = self.updatePrivateCall(conferenceSource)
                }
            }
        }
        self.isAvailable = available && !self.isCallEnded
        self.updateAutomaticStart()
    }

    /// The other person, as the 1:1 call screen shows them. Returns whether the window is available.
    private func updatePrivateCall(_ call: PresentationCall) -> Bool {
        guard let state = self.privateCallState else {
            return false
        }
        var video: VideoSource?
        var isVideoPaused = false
        switch state.remoteVideoState {
        case .active:
            video = self.privateCallRemoteVideo
        case .paused:
            video = self.privateCallRemoteVideo
            isVideoPaused = true
        case .inactive:
            break
        }
        self.contentView.update(content: CallPictureInPictureContent(
            peer: self.privateCallPeer,
            video: video,
            isScreenShare: false,
            isVideoPaused: isVideoPaused
        ))
        let participants = CallPictureInPictureCoordinator.privateCallParticipants(state: state, accountPeerId: call.context.account.peerId, peerId: call.peerId)
        return CallPictureInPictureSubjectRule.isWindowAvailable(participants: participants, ownCameraIsSending: self.ownCameraIsSending)
    }

    /// The subject the rule picks (a pin, someone else's screen share, the speaker), with its video and, while the
    /// window is open, a request for that video. Returns whether the window is available.
    private func updateGroupCall(_ call: VideoChatCall) -> Bool {
        guard let members = self.groupCallMembers, let myPeerId = self.groupCallMyPeerId else {
            // Until the members come, the window keeps what it shows (the 1:1 call it continues, at an upgrade).
            self.sendVideoRequest(nil)
            return false
        }
        let participants = CallPictureInPictureParticipant.participants(members: members, myPeerId: myPeerId)
        let timestamp = CFAbsoluteTimeGetCurrent()
        if let reevaluateAt = self.subjectRule.update(participants: participants, pinned: self.pinnedSubject, ownCameraIsSending: self.ownCameraIsSending, timestamp: timestamp) {
            self.scheduleReevaluation(after: reevaluateAt - timestamp)
        }

        let subject = self.subjectRule.subject
        if subject != self.groupCallSubject {
            self.groupCallSubject = subject
            Logger.shared.log("CallPiP", "subject: \(subject.map { "\($0.id)\($0.isScreenShare ? " (screen share)" : "")" } ?? "none")")
        }
        let participant = subject.flatMap { subject in
            return members.participants.first(where: { $0.id == subject.id })
        }
        let isScreenShare = subject?.isScreenShare ?? false
        let videoDescription = isScreenShare ? participant?.presentationDescription : participant?.videoDescription

        let endpointId = videoDescription?.endpointId
        if endpointId != self.groupCallVideoEndpointId {
            self.groupCallVideoEndpointId = endpointId
            self.groupCallVideo = endpointId.flatMap { call.video(endpointId: $0) }.map { AdaptedCallVideoSource(videoStreamSignal: $0) }
        }

        self.contentView.update(content: CallPictureInPictureContent(
            peer: participant?.peer,
            video: self.groupCallVideo,
            isScreenShare: isScreenShare,
            isVideoPaused: videoDescription?.isPaused ?? false
        ))

        if self.isWindowActive, let subject, let participant {
            self.sendVideoRequest(subject.videoRequest(participant: participant))
        } else {
            self.sendVideoRequest(nil)
        }

        return CallPictureInPictureSubjectRule.isWindowAvailable(participants: participants, ownCameraIsSending: self.ownCameraIsSending)
    }

    /// The subject's video channel for a group call while the window is open (spec "Keeping one group video coming"),
    /// sent only when it changes.
    private func sendVideoRequest(_ request: PresentationGroupCallRequestedVideo?) {
        guard case let .videoChat(call) = self.call, request != self.sentVideoRequest else {
            return
        }
        self.sentVideoRequest = request
        Logger.shared.log("CallPiP", "video request: \(request.map { "\($0.endpointId) up to \($0.maxQuality)" } ?? "none")")
        call.setPictureInPictureVideoRequest(request)
    }

    /// Runs the rule again once a switch held back by `CallPictureInPictureSubjectRule.switchHold` is due, replacing
    /// any earlier one, in case no members update arrives by then.
    private func scheduleReevaluation(after delay: Double) {
        self.reevaluationToken += 1
        let token = self.reevaluationToken
        Queue.mainQueue().after(max(0.0, delay), { [weak self] in
            guard let self, self.reevaluationToken == token else {
                return
            }
            self.update()
        })
    }

    /// The window starts by itself when the app goes to the background only from a visible call screen, and only
    /// with something to show. Availability gates starting only: an open window stays when it drops.
    private func updateAutomaticStart() {
        guard let pictureInPictureController = self.pictureInPictureController else {
            return
        }
        let value = self.isAvailable && self.isScreenVisible && !self.isInvalidated
        if pictureInPictureController.canStartPictureInPictureAutomaticallyFromInline != value {
            pictureInPictureController.canStartPictureInPictureAutomaticallyFromInline = value
        }
    }

    private func setWindowActive(_ value: Bool) {
        self.isWindowActive = value
        self.isWindowActivePromise.set(value)
    }

    // MARK: - The controller

    private func setSourceView(_ sourceView: UIView) {
        guard #available(iOS 16.0, *) else {
            return
        }
        if self.pictureInPictureController != nil && self.sourceView === sourceView {
            return
        }
        self.sourceView = sourceView
        self.pendingSourceView = nil

        let contentController: CallPictureInPictureContentController
        if let current = self.contentController as? CallPictureInPictureContentController {
            contentController = current
        } else {
            contentController = CallPictureInPictureContentController(contentView: self.contentView)
            if let size = self.contentView.currentPreferredContentSize {
                contentController.preferredContentSize = size
            }
            self.contentController = contentController
        }

        let contentSource = AVPictureInPictureController.ContentSource(activeVideoCallSourceView: sourceView, contentViewController: contentController)
        if let pictureInPictureController = self.pictureInPictureController {
            Logger.shared.log("CallPiP", "source view changed")
            pictureInPictureController.contentSource = contentSource
        } else {
            Logger.shared.log("CallPiP", "controller created")
            let pictureInPictureController = AVPictureInPictureController(contentSource: contentSource)
            pictureInPictureController.delegate = self
            pictureInPictureController.canStartPictureInPictureAutomaticallyFromInline = false
            self.pictureInPictureController = pictureInPictureController
        }
        self.updateAutomaticStart()
    }

    // MARK: - AVPictureInPictureControllerDelegate

    public func pictureInPictureControllerWillStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        self.session.willStart()
        Logger.shared.log("CallPiP", "window starting (\(self.session.trigger == .closedScreen ? "closed the call screen" : "left the app"))")
        self.contentView.isRenderingEnabled = true
        self.setWindowActive(true)
        self.update()
    }

    public func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Logger.shared.log("CallPiP", "window started")
    }

    public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        Logger.shared.log("CallPiP", "window failed to start: \(error)")
        if self.isInvalidated {
            self.releaseController()
            return
        }
        self.session.failedToStart()
        self.contentView.isRenderingEnabled = false
        self.setWindowActive(false)
        self.update()
    }

    public func pictureInPictureControllerWillStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Logger.shared.log("CallPiP", "window stopping")
    }

    public func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Logger.shared.log("CallPiP", "window stopped")
        if self.isInvalidated {
            self.releaseController()
            return
        }
        self.session.didStop()
        self.contentView.isRenderingEnabled = false
        self.setWindowActive(false)
        if let pendingSourceView = self.pendingSourceView {
            self.setSourceView(pendingSourceView)
        }
        self.update()
    }

    public func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        Logger.shared.log("CallPiP", "restore requested (app \(self.isAppActive ? "active" : "not active"))")
        guard self.session.restoresScreenOnStop, !self.isInvalidated, let restoreScreen = self.restoreScreen else {
            Logger.shared.log("CallPiP", "nothing to restore: the call ended or was replaced")
            completionHandler(false)
            return
        }
        restoreScreen(completionHandler)
    }
}
