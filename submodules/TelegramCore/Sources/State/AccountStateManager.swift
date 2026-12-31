import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

private enum CustomOperationEvent<T, E> {
    case Next(T)
    case Error(E)
    case Completion
}

public enum DeletedMessageId: Hashable {
    case global(Int32)
    case messageId(MessageId)
}

final class MessagesRemovedContext {
    let refusals = ValuePipe<EngineMessageRemovalRefusal>()

    func reportRefusal(_ refusal: EngineMessageRemovalRefusal, error: MTRpcError) {
        if historyFillRequestErrorIsDefinite(error) && error.errorDescription?.hasPrefix("TL_") != true {
            self.refusals.putNext(refusal)
        }
    }

    private var messagesRemovedInteractively = Set<DeletedMessageId>()
    private var messagesRemovedRemotely = Set<DeletedMessageId>()
    private var messagesRemovedInteractivelyLock = NSLock()
    
    func synchronouslyIsMessageDeletedInteractively(ids: [MessageId]) -> [EngineMessage.Id] {
        var result: [EngineMessage.Id] = []
        
        self.messagesRemovedInteractivelyLock.lock()
        for id in ids {
            let mappedId: DeletedMessageId
            if id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup {
                mappedId = .global(id.id)
            } else {
                mappedId = .messageId(id)
            }
            if self.messagesRemovedInteractively.contains(mappedId) {
                result.append(id)
            }
        }
        self.messagesRemovedInteractivelyLock.unlock()
        
        return result
    }
    
    func synchronouslyIsMessageDeletedRemotely(ids: [MessageId]) -> [EngineMessage.Id] {
        var result: [EngineMessage.Id] = []
        
        self.messagesRemovedInteractivelyLock.lock()
        for id in ids {
            let mappedId: DeletedMessageId
            if id.peerId.namespace == Namespaces.Peer.CloudUser || id.peerId.namespace == Namespaces.Peer.CloudGroup {
                mappedId = .global(id.id)
            } else {
                mappedId = .messageId(id)
            }
            if self.messagesRemovedRemotely.contains(mappedId) {
                result.append(id)
            }
        }
        self.messagesRemovedInteractivelyLock.unlock()
        
        return result
    }
    
    func addIsMessagesDeletedInteractively(ids: [DeletedMessageId]) {
        if ids.isEmpty {
            return
        }
        
        self.messagesRemovedInteractivelyLock.lock()
        self.messagesRemovedInteractively.formUnion(ids)
        self.messagesRemovedInteractivelyLock.unlock()
    }
    
    func addIsMessagesDeletedRemotely(ids: [DeletedMessageId]) {
        if ids.isEmpty {
            return
        }
        
        self.messagesRemovedInteractivelyLock.lock()
        self.messagesRemovedRemotely.formUnion(ids)
        self.messagesRemovedInteractivelyLock.unlock()
    }
}

public final class AccountStateManager {
    /// How long a pushed batch with a common pts/qts/seq hole waits before the getDifference that fills it (the
    /// `gapWait` operation queued by `processBatch`) when `init` is not given another `gapWaitTimeout`;
    /// `Tests/StateSync` passes a shorter one. Production: 2 s.
    static let defaultGapWaitTimeout: Double = 2.0

    /// How long the poll waits before the `n`-th differenceTooLong reset in a row of one poll cycle (`n` from
    /// 1; the count starts over after a poll that needed no reset). The first reset runs at once, then 1 s,
    /// doubling up to 60 s (MTContext's reconnect curve), so a server that keeps answering differenceTooLong,
    /// or a reset that keeps getting messages.dialogsNotModified, cannot make the cycle a hot loop. The cycle
    /// never gives up. `Tests/StateSync` replaces it.
    static var consecutiveResetDelay: (Int) -> Double = { n in
        if n <= 1 {
            return 0.0
        }
        return min(60.0, Double(1 << min(n - 2, 6)))
    }

    /// On the core path, changes each write plan before its executor runs, so that `Tests/StateSync` can hand an
    /// executor a plan the machine never makes; nil outside those tests.
    static var syncCorePlanForTesting: ((SyncCoreWritePlan) -> SyncCoreWritePlan)?

    public final class IncomingCallUpdate {
        public let callId: Int64
        public let callAccessHash: Int64
        public let timestamp: Int32
        public let peer: EnginePeer
        public let isVideo: Bool
        public let isConference: Bool
        
        init(
            callId: Int64,
            callAccessHash: Int64,
            timestamp: Int32,
            peer: EnginePeer,
            isVideo: Bool,
            isConference: Bool
        ) {
            self.callId = callId
            self.callAccessHash = callAccessHash
            self.timestamp = timestamp
            self.peer = peer
            self.isVideo = isVideo
            self.isConference = isConference
        }
    }
    
    final class Impl {
        let queue: Queue
        public let accountPeerId: PeerId
        private let accountManager: AccountManager<TelegramAccountManagerTypes>
        public let postbox: Postbox
        public let network: Network
        private let callSessionManager: CallSessionManager?
        let shouldKeepOnlinePresence: Signal<Bool, NoError>
        /// The app in the foreground, for every account it runs (`shouldKeepOnlinePresence` is the primary account's
        /// only).
        let applicationInForeground: Signal<Bool, NoError>
        
        let auxiliaryMethods: AccountAuxiliaryMethods
        private let ignoresShortSentMessages: Bool
        
        #if os(macOS)
        let audioFileTranscriptionUpdatesPipe = ValuePipe<AudioFileTranscription>()
        #endif

        private var updateService: UpdateMessageService?
        private let updateServiceDisposable = MetaDisposable()
        
        /// The operation queue (Sync/StateOperationQueue.swift), which decides where each operation goes. Only its head
        /// runs, started by `startFirstOperation()`.
        private var operations_ = StateOperationQueue()
        var operations: StateOperationQueue {
            get {
                assert(self.queue.isCurrent())
                return self.operations_
            } set(value) {
                assert(self.queue.isCurrent())
                self.operations_ = value
            }
        }
        var operationTimer: SwiftSignalKit.Timer?
        /// How long a `gapWait` waits (`AccountStateManager.defaultGapWaitTimeout`, unless the manager was built with
        /// another).
        let gapWaitTimeout: Double
        
        /// The asynchronous channel resets of the running poll cycle (ChannelResetCoordinator.swift, state-sync spec
        /// 3.5). Built on first use, which is on the queue like every use, from the constants above and `replayer`;
        /// only this Impl holds it, and it holds this Impl only weakly (`cycleEnded`).
        lazy var channelResetCoordinator: ChannelResetCoordinator = ChannelResetCoordinator(
            queue: self.queue,
            accountPeerId: self.accountPeerId,
            postbox: self.postbox,
            network: self.network,
            currentValidityMarker: self.currentValidityMarker,
            replayer: self.replayer,
            cycleEnded: { [weak self] events, startsFirstOperation in
                self?.channelResetsEnded(events: events, startsFirstOperation: startsFirstOperation)
            }
        )

        /// differenceTooLong resets in a row in the running poll cycle, for
        /// `AccountStateManager.consecutiveResetDelay`; a poll that needed no reset sets it back to 0.
        var consecutiveResetCount: Int = 0

        /// The differenceTooLong reset of the running poll, its wait on `consecutiveResetDelay` included. Disposed
        /// only in `deinit`: a reset still waiting (up to 60 s) when the account's manager goes is cancelled
        /// instead of resetting a torn-down account's storage. `reset()` leaves it running, because it keeps the
        /// running poll at the head of the queue and only the reset's completion removes that poll.
        let accountResetDisposable = MetaDisposable()
        /// What an account reset leaves running after its write (the confirmation of what it keeps above a chat's top
        /// past the answer), not awaited by the poll; disposed in `deinit`, so it ends with the account.
        let accountResetFollowUps = DisposableSet()
        /// The account resets the core path has committed, counted inside each reset's transaction: a chat-list page
        /// sent before one commits writes nothing (the reset put its holes back, possibly at the same index).
        let chatListResetEpoch = Atomic<Int>(value: 0)
        /// The channel commits on the core path that wrote a gap into a channel's history (too long, reset), counted
        /// per channel inside each commit's transaction: a history page sent before one writes nothing (H-d).
        let historyGapEpochs = Atomic<[PeerId: Int]>(value: [:])
        /// The carried tops (layer 238's `last_message`) the core path's difference commits stored as new incoming
        /// messages, by channel, written inside each commit's transaction. No read state comes with them, so the
        /// difference's events leave them out (`ReplayPrepass`) and the channel's next difference, too-long or reset
        /// commit notifies one it stores again at the top or in order, against the read state it brings, and drops one
        /// it does not when it stores a newer message so or is the reset (`syncCoreTakeDeferredCarriedTopNotification`);
        /// a channel the machine excludes drops its own. In memory only: a kill before that commit loses the
        /// notification.
        let deferredCarriedTopNotifications = Atomic<[PeerId: MessageId]>(value: [:])
        let pushedChannelPeers = Atomic<[PeerId: Peer]>(value: [:])

        /// The getDifference chain being logged (DifferenceChainLog.swift); nil between poll cycles.
        var differenceChainLog: DifferenceChainLog?
        
        var removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId] = [:]
        
        /// This launch's marker of its `invalidatedChannels` records; never `refusedReplayChannelResetMarker`, which its
        /// polls must read.
        let currentValidityMarker: Int64 = {
            let marker = Int64.random(in: Int64.min ... Int64.max)
            return marker == refusedReplayChannelResetMarker ? marker &+ 1 : marker
        }()

        /// The Lean sync core's host when the manager was built with `useLeanSyncCore` (the core path,
        /// `docs/state-sync.md`); nil on the old path. Ingress then goes to it instead of the operation queue, which
        /// stays empty.
        let core: (any SyncCoreHosting)?
        /// Which core `core` and `extensionCore` are: `SyncCoreHost` (`.core`) or the one machine's `SyncCoreHost2`.
        let syncCoreVariant: LeanSyncCoreVariant
        /// What the refresh machine's executors need (`setRefreshEnvironment`); nil: the core runs no refresh.
        private(set) var refreshEnvironment: SyncCoreRefreshEnvironment?
        /// The transcription models' attempts on the refresh machine.
        let transcriptionModelsSchedule = TranscriptionModelsSchedule()
        private let transcriptionModelsRefreshDisposable = MetaDisposable()
        /// On the core path, the notification extension's core (`standalonePollDifference`, `.notificationExtension`),
        /// made by its first poll and replaced after a poll disposed before its end.
        var extensionCore: (any SyncCoreHosting)?
        /// The runs `extensionCore` serves now (`syncCoreExtensionRun`): it is torn down with the last of them only.
        private var extensionRuns = 0
        
        private var nextId: Int32 = 0
        func getNextId() -> Int32 {
            self.nextId += 1
            return self.nextId
        }
        
        private let isUpdatingValue = ValuePromise<Bool>(true)
        /// Whether a getDifference cycle is running (`isUpdating`). It starts true, is set true when a
        /// `fetchDifference` operation starts, and is set false only in `finishPollCycle`, the cycle's end (spec 3.6).
        var currentIsUpdatingValue = true {
            didSet {
                if self.currentIsUpdatingValue != oldValue {
                    self.isUpdatingValue.set(self.currentIsUpdatingValue)
                }
            }
        }
        public var isUpdating: Signal<Bool, NoError> {
            return self.isUpdatingValue.get()
        }
        /// True once the first `reset()` has launched the account (the core's `launch`, or the old path's first poll).
        private let hasLaunchedValue = ValuePromise<Bool>(false, ignoreRepeated: true)
        var hasLaunched: Signal<Bool, NoError> {
            return self.hasLaunchedValue.get()
        }
        /// On the core path, the priority machine's phase (M7 decision 4): true until the catch-up's first chat-list
        /// page is current (`chatListCurrent`), then false; true again when the next chain starts.
        private let chatListCatchingUpValue = ValuePromise<Bool>(true)
        var currentChatListCatchingUp = true {
            didSet {
                if self.currentChatListCatchingUp != oldValue {
                    self.chatListCatchingUpValue.set(self.currentChatListCatchingUp)
                }
            }
        }
        var chatListCatchingUp: Signal<Bool, NoError> {
            return self.chatListCatchingUpValue.get()
        }
        
        /// The account's event outputs (state-sync spec 3.4, AccountStateEventHub.swift): the pipes, promises and
        /// subscriber contexts every accessor below forwards to, unchanged, and the fan-out of a `dispatchEvents`
        /// operation. Built in `init` and held only here, so it lives exactly as long as this Impl.
        let eventHub: AccountStateEventHub
        /// On the core path, each channel poll the channel machine got an answer to, with the answer's timeout (`?? 30`):
        /// `AccountViewTracker` marks a watched channel polled for that long.
        let channelPolled = ValuePipe<(PeerId, Int32)>()
        /// On the core path, each thread a history commit wrote (F-2): `ReplyThreadHistoryContext` reads its holes again.
        let historyThreadCommitted = ValuePipe<PeerAndBoundThreadId>()
        
        public var notificationMessages: Signal<[([Message], PeerGroupId, Bool, MessageHistoryThreadData?)], NoError> {
            return self.eventHub.notificationMessages
        }
        
        public var reactionNotifications: Signal<[(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)], NoError> {
            return self.eventHub.reactionNotifications
        }
        
        public var displayAlerts: Signal<[(text: String, isDropAuth: Bool)], NoError> {
            return self.eventHub.displayAlerts
        }
        
        public var dismissBotWebViews: Signal<[Int64], NoError> {
            return self.eventHub.dismissBotWebViews
        }

        public var joinChatWebViewDecisions: Signal<[JoinChatWebViewDecision], NoError> {
            return self.eventHub.joinChatWebViewDecisions
        }
        
        var externallyUpdatedPeerIds: Signal<[PeerId], NoError> {
            return self.eventHub.externallyUpdatedPeerIds
        }
        
        public var termsOfServiceUpdate: Signal<TermsOfServiceUpdate?, NoError> {
            return self.eventHub.termsOfServiceUpdate
        }
        
        public var appUpdateInfo: Signal<AppUpdateInfo?, NoError> {
            return self.eventHub.appUpdateInfo
        }
        
        public var contactBirthdays: Signal<[EnginePeer.Id: TelegramBirthday], NoError> {
            return self.eventHub.contactBirthdays
        }
        
        public var appliedIncomingReadMessages: Signal<[MessageId], NoError> {
            return self.eventHub.appliedIncomingReadMessages
        }
        
        var significantStateUpdateCompleted: Signal<Void, NoError> {
            return self.eventHub.significantStateUpdateCompleted
        }
        
        var authorizationListUpdates: Signal<Void, NoError> {
            return self.eventHub.authorizationListUpdates
        }
        
        var threadReadStateUpdates: Signal<(incoming: [PeerAndBoundThreadId: MessageId.Id], outgoing: [PeerAndBoundThreadId: MessageId.Id]), NoError> {
            return self.eventHub.threadReadStateUpdates
        }
        
        public var groupCallParticipantUpdates: Signal<[(Int64, GroupCallParticipantsContext.Update)], NoError> {
            return self.eventHub.groupCallParticipantUpdates
        }
        
        public var groupCallMessageUpdates: Signal<[GroupCallMessageUpdate], NoError> {
            return self.eventHub.groupCallMessageUpdates
        }
        
        public var deletedMessages: Signal<[DeletedMessageId], NoError> {
            return self.eventHub.deletedMessages
        }
        
        let messagesRemovedContext: MessagesRemovedContext
        let storyReactionContext: StoryReactionContext
        let storyStarsInFlight: StoryStarsInFlight
        let storyRefreshContext: StoryRefreshContext
        let storyViewRefreshContext: StoryViewRefreshContext

        /// What every replay of this account's final states needs (seam 5, `FinalStateReplayer.applyReplay`). Built
        /// from the constants above, so it is the same value whenever and wherever it is read.
        var replayer: FinalStateReplayer {
            return FinalStateReplayer(accountManager: self.accountManager, postbox: self.postbox, accountPeerId: self.accountPeerId, encryptionProvider: self.network.encryptionProvider, auxiliaryMethods: self.auxiliaryMethods, messagesRemovedContext: self.messagesRemovedContext, storyReactionContext: self.storyReactionContext, storyStarsInFlight: self.storyStarsInFlight, storyRefreshContext: self.storyRefreshContext, storyViewRefreshContext: self.storyViewRefreshContext)
        }
        
        fileprivate var storyUpdatesPipe: ValuePipe<[InternalStoryUpdate]> {
            return self.eventHub.storyUpdatesPipe
        }
        public var storyUpdates: Signal<[InternalStoryUpdate], NoError> {
            return self.eventHub.storyUpdates
        }

        fileprivate var walletTransferUpdatesPipe: ValuePipe<[WalletTransferUpdate]> {
            return self.eventHub.walletTransferUpdatesPipe
        }
        fileprivate var walletTonConnectUpdatesPipe: ValuePipe<[WalletTonConnectEvent]> {
            return self.eventHub.walletTonConnectUpdatesPipe
        }

        var walletStateUpdates: Signal<Api.WalletState, NoError> {
            return self.eventHub.walletStateUpdates
        }

        var agentSettingsUpdates: Signal<EngineAgentSettings, NoError> {
            return self.eventHub.agentSettingsUpdates
        }
        
        fileprivate var botPreviewUpdatesPipe: ValuePipe<[InternalBotPreviewUpdate]> {
            return self.eventHub.botPreviewUpdatesPipe
        }
        public var botPreviewUpdates: Signal<[InternalBotPreviewUpdate], NoError> {
            return self.eventHub.botPreviewUpdates
        }
        
        fileprivate var forceSendPendingStarsReactionPipe: ValuePipe<MessageId> {
            return self.eventHub.forceSendPendingStarsReactionPipe
        }
        public var forceSendPendingStarsReaction: Signal<MessageId, NoError> {
            return self.eventHub.forceSendPendingStarsReaction
        }
        
        fileprivate var forceSendPendingPaidMessagePipe: ValuePipe<PeerId> {
            return self.eventHub.forceSendPendingPaidMessagePipe
        }
        public var forceSendPendingPaidMessage: Signal<PeerId, NoError> {
            return self.eventHub.forceSendPendingPaidMessage
        }
        
        fileprivate var commitSendPendingPaidMessagePipe: ValuePipe<MessageId> {
            return self.eventHub.commitSendPendingPaidMessagePipe
        }
        public var commitSendPendingPaidMessage: Signal<MessageId, NoError> {
            return self.eventHub.commitSendPendingPaidMessage
        }
        
        public var sentScheduledMessageIds: Signal<Set<MessageId>, NoError> {
            return self.eventHub.sentScheduledMessageIds
        }
        
        fileprivate var starRefBotConnectionEventsPipe: ValuePipe<StarRefBotConnectionEvent> {
            return self.eventHub.starRefBotConnectionEventsPipe
        }
        public var starRefBotConnectionEvents: Signal<StarRefBotConnectionEvent, NoError> {
            return self.eventHub.starRefBotConnectionEvents
        }
        
        fileprivate var installedStickerPacksArchivedEventsPipe: ValuePipe<Int> {
            return self.eventHub.installedStickerPacksArchivedEventsPipe
        }
        var installedStickerPacksArchivedEvents: Signal<Int, NoError> {
            return self.eventHub.installedStickerPacksArchivedEvents
        }
        
        let appliedQtsPromise = Promise<Int32?>(nil)
        private let appliedQtsDisposable = MetaDisposable()
        
        init(
            queue: Queue,
            gapWaitTimeout: Double,
            accountPeerId: PeerId,
            accountManager: AccountManager<TelegramAccountManagerTypes>,
            postbox: Postbox,
            network: Network,
            callSessionManager: CallSessionManager?,
            shouldKeepOnlinePresence: Signal<Bool, NoError>,
            applicationInForeground: Signal<Bool, NoError>,
            peerInputActivityManager: PeerInputActivityManager?,
            auxiliaryMethods: AccountAuxiliaryMethods,
            ignoresShortSentMessages: Bool,
            updateConfigRequested: (() -> Void)?,
            isPremiumUpdated: (() -> Void)?,
            messagesRemovedContext: MessagesRemovedContext,
            storyReactionContext: StoryReactionContext,
            storyStarsInFlight: StoryStarsInFlight,
            storyRefreshContext: StoryRefreshContext,
            storyViewRefreshContext: StoryViewRefreshContext,
            syncCoreVariant: LeanSyncCoreVariant,
            refsSkeletons: SyncCoreRefsSkeletons
        ) {
            self.queue = queue
            self.gapWaitTimeout = gapWaitTimeout
            self.syncCoreVariant = syncCoreVariant
            switch syncCoreVariant {
            case .old:
                self.core = nil
            case .core:
                self.core = SyncCoreHost(queue: queue, gapWaitTimeout: gapWaitTimeout, refsSkeletons: refsSkeletons)
            case .oneMachine:
                self.core = SyncCoreHost2(queue: queue, gapWaitTimeout: gapWaitTimeout, refsSkeletons: refsSkeletons)
            }
            self.accountPeerId = accountPeerId
            self.accountManager = accountManager
            self.postbox = postbox
            self.network = network
            self.callSessionManager = callSessionManager
            self.shouldKeepOnlinePresence = shouldKeepOnlinePresence
            self.applicationInForeground = applicationInForeground
            self.auxiliaryMethods = auxiliaryMethods
            self.ignoresShortSentMessages = ignoresShortSentMessages
            self.messagesRemovedContext = messagesRemovedContext
            self.storyReactionContext = storyReactionContext
            self.storyStarsInFlight = storyStarsInFlight
            self.storyRefreshContext = storyRefreshContext
            self.storyViewRefreshContext = storyViewRefreshContext
            self.eventHub = AccountStateEventHub(
                queue: queue,
                postbox: postbox,
                network: network,
                callSessionManager: callSessionManager,
                peerInputActivityManager: peerInputActivityManager,
                updateConfigRequested: updateConfigRequested,
                isPremiumUpdated: isPremiumUpdated
            )
            self.core?.impl = self
        }
        
        /// The main app's account hands over what the refresh machine's executors need: on the core path its pull syncs
        /// run on the machine from the core's launch (launch sync time, Part 4).
        func setRefreshEnvironment(_ environment: SyncCoreRefreshEnvironment) {
            assert(self.queue.isCurrent())
            guard let core = self.core, self.refreshEnvironment == nil else {
                return
            }
            self.refreshEnvironment = environment
            let schedule = self.transcriptionModelsSchedule
            self.transcriptionModelsRefreshDisposable.set((transcriptionModelsRefreshRequests.signal()
            |> deliverOn(self.queue)).start(next: { [weak core] _ in
                schedule.requestRefresh()
                core?.feedRefresh(.due(entry: .transcriptionModels))
            }))
            core.enableRefresh()
        }
        
        /// A refresh entry due now, for a state event without an update of its own: the account's premium changing
        /// (top reactions), the proxy changing (promo data), a chat-list group flagged for its stats (archive stats), and
        /// tests. The pushed triggers are the host's (`syncCoreRefreshTriggers`). Nothing without the refresh environment,
        /// so nothing on the old path.
        func refreshDue(_ entry: SyncCoreRefreshEntry) {
            assert(self.queue.isCurrent())
            if self.refreshEnvironment != nil {
                self.core?.feedRefresh(.due(entry: entry))
            }
        }
        
        deinit {
            self.transcriptionModelsRefreshDisposable.dispose()
            self.core?.tearDown()
            self.extensionCore?.tearDown()
            self.updateServiceDisposable.dispose()
            self.appliedQtsDisposable.dispose()
            self.accountResetDisposable.dispose()
            self.accountResetFollowUps.dispose()
        }
        
        public func reset() {
            self.queue.async { [self] in
                if self.updateService == nil {
                    self.updateService = UpdateMessageService(peerId: self.accountPeerId, ignoresShortSentMessages: self.ignoresShortSentMessages)
                    self.updateServiceDisposable.set(self.updateService!.pipe.signal().start(next: { [weak self] groups in
                        if let strongSelf = self {
                            strongSelf.addUpdateGroups(groups)
                        }
                    }))
                    self.network.addUpdateSink(self.updateService!)
                }
                if let core = self.core {
                    // The priority cap counts from the account's connection (launch sync time, Part 3).
                    let connected = self.network.connectionStatus
                    |> map { status -> Bool in
                        switch status {
                        case .updating, .online:
                            return true
                        case .waitingForNetwork, .connecting:
                            return false
                        }
                    }
                    core.launch(foreground: self.applicationInForeground, connected: connected)
                } else {
                    self.replaceOperations(with: .fetchDifference(self.getNextId(), AccountFinalStateEvents()))
                    self.startFirstOperation()
                }
                self.hasLaunchedValue.set(true)
                
                let network = self.network
                self.appliedQtsDisposable.set((combineLatest(queue: self.queue, self.shouldKeepOnlinePresence, self.appliedQtsPromise.get())
                |> mapToSignal { shouldKeepOnlinePresence, value -> Signal<Int32, NoError> in
                    guard let value = value else {
                        return .complete()
                    }
                    if !shouldKeepOnlinePresence {
                        return .complete()
                    }
                    return .single(value)
                }
                |> distinctUntilChanged
                |> mapToSignal { value -> Signal<Never, NoError> in
                    if value == 0 {
                        return .complete()
                    } else {
                        return network.request(Api.functions.messages.receivedQueue(maxQts: value))
                        |> ignoreValues
                        |> `catch` { _ -> Signal<Never, NoError> in
                            return .complete()
                        }
                    }
                }).start())
            }
        }
        
        func addUpdates(_ updates: Api.Updates) {
            self.queue.async {
                self.updateService?.addUpdates(updates)
            }
        }
        
        func addUpdateGroups(_ groups: [UpdateGroup]) {
            self.queue.async {
                #if os(macOS)
                for result in audioFileTranscriptionsFromUpdates(groups.flatMap { $0.updates }) {
                    self.audioFileTranscriptionUpdatesPipe.putNext(result)
                }
                #endif
                if let core = self.core {
                    core.pushed(groups)
                } else if self.operations.absorbUpdateGroups(groups) {
                    self.startFirstOperation()
                } else {
                    self.addOperation(.batchUpdates(groups), position: .last)
                }
            }
        }
        
        func addReplayAsynchronouslyBuiltFinalState(_ finalState: AccountFinalState) -> Signal<Bool, NoError> {
            return Signal { subscriber in
                self.queue.async {
                    if let core = self.core {
                        core.addPrebuilt(finalState, completion: {
                            subscriber.putNext(true)
                            subscriber.putCompletion()
                        })
                        return
                    }
                    self.addOperation(.replayPrebuilt(finalState, {
                        subscriber.putNext(true)
                        subscriber.putCompletion()
                    }), position: .last)
                }
                return EmptyDisposable
            }
        }
        
        func addCustomOperation<T, E>(_ f: Signal<T, E>) -> Signal<T, E> {
            let pipe = ValuePipe<CustomOperationEvent<T, E>>()
            return Signal<T, E> { subscriber in
                let disposable = pipe.signal().start(next: { event in
                    switch event {
                    case let .Next(next):
                        subscriber.putNext(next)
                    case let .Error(error):
                        subscriber.putError(error)
                    case .Completion:
                        subscriber.putCompletion()
                    }
                })
                
                let signal = Signal<Void, NoError> { subscriber in
                    return f.start(next: { next in
                        pipe.putNext(.Next(next))
                    }, error: { error in
                        pipe.putNext(.Error(error))
                        subscriber.putCompletion()
                    }, completed: {
                        pipe.putNext(.Completion)
                        subscriber.putCompletion()
                    })
                }
                
                if let core = self.core {
                    core.addCustom(id: self.getNextId(), signal: signal)
                } else {
                    self.addOperation(.custom(self.getNextId(), signal), position: .last)
                }
                
                return disposable
            } |> runOn(self.queue)
        }
        
        func replaceOperations(with content: StateOperation) {
            self.operations.replace(with: content, nextId: { self.getNextId() })
        }
        
        /// Adds `content` and starts the head when the queue says it must. Every caller runs on `queue`: the ingress
        /// blocks after their hop (`addUpdateGroups`, `addReplayAsynchronouslyBuiltFinalState`, `addCustomOperation`),
        /// `addPollCompletion` and `postponeStateBarrier`, and runner completions that run on the queue (after
        /// `deliverOn(queue)`, in `handleResult`'s hop, or on a queue timer). The direct call keeps the order a slice
        /// continuation and a reset follow-up depend on: their next attempt is queued first and started before update
        /// groups whose ingress block is already waiting on the queue.
        func addOperation(_ content: StateOperation, position: StateOperationQueue.Position) {
            assert(self.queue.isCurrent())
            if self.operations.add(content, at: position) {
                self.startFirstOperation()
            }
        }
        
        private func addAsyncResetChannels(peers: [(peer: Peer, pts: Int32?)]) {
            //TODO:pts
            guard let operation = self.operations.first, case .fetchDifference = operation.content else {
                assertionFailure("Invalid state")
                return
            }
            self.channelResetCoordinator.addAsyncResetChannels(peers: peers)
        }
        
        /// The end of a poll cycle whose difference chain ended into pending channel resets
        /// (`ChannelResetCoordinator.cycleEnded`), after the coordinator dropped its context: `events` (the cycle's,
        /// with the resets' replay merged in; nil when the replay returned nothing) end the cycle through
        /// `finishPollCycle`, which finds no context and so queues them, clears isUpdating and fires
        /// significantStateUpdateCompleted. After an asynchronous replay nothing else starts the queue, which may be
        /// idle (Q12), so `startFirstOperation` is true; a context with nothing to replay ends inside the
        /// `finishPollCycle` that handed it the chain's events, whose caller starts the queue.
        private func channelResetsEnded(events: AccountFinalStateEvents?, startsFirstOperation: Bool) {
            if let core = self.core {
                core.channelResetsEnded(events: events)
                return
            }
            self.finishPollCycle(events: events ?? AccountFinalStateEvents())
            if startsFirstOperation {
                self.startFirstOperation()
            }
        }
        
        /// Ends a getDifference cycle, however its chain ended, and is the only place isUpdating goes false (spec 3.6).
        /// A pending channel-reset context takes the events (`ChannelResetCoordinator.endDifferenceChain`); once its
        /// resets are done (replayed, or none were asked for) the coordinator drops it and the cycle ends here after
        /// all (`channelResetsEnded`). Without a context the events are queued, isUpdating goes false and
        /// significantStateUpdateCompleted fires.
        func finishPollCycle(events: AccountFinalStateEvents) {
            if !self.channelResetCoordinator.endDifferenceChain(events: events) {
                if !events.isEmpty {
                    self.insertDispatchEvents(events)
                }
                self.currentIsUpdatingValue = false
                self.eventHub.notifySignificantStateUpdateCompleted()
            }
        }
        
        /// Takes the running poll off the head of the queue once an attempt ended without a differenceTooLong reset,
        /// so the next differenceTooLong is a first one again (`consecutiveResetCount`). Returns false when the head
        /// was not a poll (the count is reset all the same); the caller then acts on nothing it popped, as every
        /// completion does on such a mismatch.
        func removeFinishedPoll() -> Bool {
            self.consecutiveResetCount = 0
            return self.operations.popFetchDifference()
        }
        
        /// Starts the operation at the head of the queue unless it is running already: the one place an operation
        /// starts. Each kind runs in its own `run<Kind>` (AccountStateManager+<Kind>.swift), and every run ends the
        /// same way, on the queue: it takes the operation off the head and checks that it is the one that ran (on a
        /// mismatch it starts nothing, and most kinds assert), does what the outcome asks, and calls this again for the
        /// next one. The state barrier's first step does so at once; every other run ends in the completion of what it
        /// waits for. Two runs differ: a barrier with entries behind it steps aside without a check
        /// (`barrierStepsAside`), and `runReplayPrebuilt` calls `completion()` after a mismatch too.
        func startFirstOperation() {
            guard let operation = self.operations.startHead() else {
                return
            }
            switch operation.content {
            case let .fetchDifference(_, currentEvents):
                self.runFetchDifference(currentEvents: currentEvents)
            case .batchUpdates:
                self.runBatchUpdates()
            case .gapWait:
                self.runGapWait()
            case let .processBatch(groups):
                self.runProcessBatch(groups: groups)
            case let .custom(operationId, signal):
                self.runCustom(operationId: operationId, signal: signal)
            case let .dispatchEvents(operationId, events):
                self.runDispatchEvents(operationId: operationId, events: events)
            case let .stateBarrier(pollId, preMessageIds, preSubscribers):
                self.runStateBarrier(pollId: pollId, preMessageIds: preMessageIds, preSubscribers: preSubscribers)
            case let .replayPrebuilt(finalState, completion):
                self.runReplayPrebuilt(finalState: finalState, completion: completion)
            }
        }
        
        func standaloneReplayAsynchronouslyBuiltFinalState(finalState: AccountFinalState) -> Signal<Never, NoError> {
            if !finalState.state.preCachedResources.isEmpty {
                for (resource, data) in finalState.state.preCachedResources {
                    self.postbox.mediaBox.storeResourceData(resource.id, data: data)
                }
            }
            
            let replayer = self.replayer
            let removePossiblyDeliveredMessagesUniqueIds = self.removePossiblyDeliveredMessagesUniqueIds
            
            let signal = self.postbox.transaction { transaction -> AccountReplayedFinalState? in
                return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, transaction: transaction)
            }
            |> deliverOn(self.queue)
            
            return signal
            |> ignoreValues
        }
        
        /// One getDifference attempt for either poller (spec 3.3; `DifferencePolicy` lists what differs): reads the
        /// stored state, requests the difference from it and replays the answer (`applyDifferenceAnswer`), to one
        /// `DifferenceOutcome`. The stored state and the request are built per policy because their Signal shapes
        /// differ: the app reads its state in one transaction and hops to `queue`, and its `pts_total_limit` is fixed
        /// for the attempt; the extension reads `stateView` once without a hop, and reads the limit again before every
        /// try of the request. The caller delivers the outcome and makes its own hop to `queue` for it (Q13). Called
        /// on `queue`; nothing runs until the returned signal is started.
        func fetchAndApplyDifference(policy: DifferencePolicy) -> Signal<DifferenceOutcome, NoError> {
            let queue = self.queue
            let postbox = self.postbox
            let network = self.network
            let accountPeerId = self.accountPeerId
            let replayer = self.replayer

            switch policy {
            case .mainApp:
                let currentValidityMarker = self.currentValidityMarker

                // The pts_total_limit this poll sends (audit Q14). The state transaction below reads it beside the
                // other app-configuration switches, and the getDifference request it starts sends it.
                let ptsTotalLimitBox = Atomic<Int32?>(value: nil)

                return postbox.transaction { transaction -> (AuthorizedAccountState?, [(peer: Peer, pts: Int32?)], [(peer: Peer, pts: Int32?)], Bool) in
                    let read = MainAppPollRead(transaction: transaction, currentValidityMarker: currentValidityMarker)
                    let _ = ptsTotalLimitBox.swap(read.ptsTotalLimit)
                    return (read.state, read.invalidatedChannels, read.recordedChannels, read.disablesParallelChannelReset)
                }
                |> deliverOn(self.queue)
                |> mapToSignal { [weak self] state, invalidatedChannels, recordedChannels, disableParallelChannelReset -> Signal<DifferenceOutcome, NoError> in
                    if let state = state, let authorizedState = state.state {
                        // pts_total_limit (audit Q14) goes with every getDifference, slices included: a gap larger than the
                        // limit answers differenceTooLong on the first call (`requestDifference` sends it with flags.0).
                        let ptsTotalLimit: Int32? = ptsTotalLimitBox.with { $0 }

                        if let strongSelf = self {
                            if strongSelf.differenceChainLog == nil {
                                strongSelf.differenceChainLog = DifferenceChainLog(startPts: authorizedState.pts, startTime: CFAbsoluteTimeGetCurrent())
                            }
                            strongSelf.differenceChainLog?.noteRequest(pts: authorizedState.pts)
                            if !invalidatedChannels.isEmpty {
                                strongSelf.addAsyncResetChannels(peers: invalidatedChannels)
                            }
                        }
                        // The wall time of this request, for the State log.
                        let requestStartTime = CFAbsoluteTimeGetCurrent()

                        let request = retryingDifferenceRequest(requestDifference(network: network, from: authorizedState, ptsTotalLimit: ptsTotalLimit, policy: policy))

                        return request
                        |> mapToSignal { answer -> Signal<DifferenceOutcome, NoError> in
                            if let difference = answer {
                                logDifferenceAnswer(difference, requestPts: authorizedState.pts, requestStartTime: requestStartTime)
                            }
                            return applyDifferenceAnswer(answer, requestedFrom: authorizedState, policy: policy, accountPeerId: accountPeerId, postbox: postbox, network: network, queue: queue, replayer: replayer, asyncResetChannels: disableParallelChannelReset ? nil : { peers in
                                queue.async {
                                    self?.addAsyncResetChannels(peers: peers)
                                }
                            }, possiblyDeliveredMessagesUniqueIds: {
                                return self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary()
                            })
                            |> mapToSignal { outcome -> Signal<DifferenceOutcome, NoError> in
                                // With the parallel reset off, the channels a refused replay recorded are reset in a step
                                // of their own after the difference (owner, 2026-11-04: "Own inline step (Recommended)").
                                if recordedChannels.isEmpty {
                                    return .single(outcome)
                                }
                                return resetRecordedChannelsInline(accountPeerId: accountPeerId, postbox: postbox, network: network, replayer: replayer, channels: recordedChannels)
                                |> map { _ -> DifferenceOutcome in
                                    return outcome
                                }
                            }
                        }
                    } else {
                        // A fresh login's first sync request on the old path: the launch lead (launch sync time, Part 3).
                        let appliedState = network.request(Api.functions.updates.getState(), asLaunchLead: true)
                        |> retryRequest
                        |> mapToSignal { state in
                            return postbox.transaction { transaction -> DifferenceOutcome in
                                if let currentState = transaction.getState() as? AuthorizedAccountState {
                                    switch state {
                                    case let .state(stateData):
                                        let (pts, qts, date, seq) = (stateData.pts, stateData.qts, stateData.date, stateData.seq)
                                        transaction.setState(currentState.changedState(AuthorizedAccountState.State(pts: pts, qts: qts, date: date, seq: seq)))
                                    }
                                }
                                return .noInnerState
                            }
                        }
                        return appliedState
                    }
                }
            case .notificationExtension:
                return postbox.stateView()
                |> mapToSignal { view -> Signal<AuthorizedAccountState, NoError> in
                    if let state = view.state as? AuthorizedAccountState {
                        return .single(state)
                    } else {
                        return .complete()
                    }
                }
                |> take(1)
                |> mapToSignal { [weak self] state -> Signal<DifferenceOutcome, NoError> in
                    if let authorizedState = state.state {
                        // pts_total_limit (audit Q14): the value the app sends, read before each request. A gap larger than the
                        // limit answers differenceTooLong, which the extension leaves to the app (Q3).
                        let request = retryingDifferenceRequest(postbox.transaction { transaction -> Int32? in
                            return currentPtsTotalLimit(transaction: transaction)
                        }
                        |> castError(MTRpcError.self)
                        |> mapToSignal { ptsTotalLimit -> Signal<Api.updates.Difference, MTRpcError> in
                            return requestDifference(network: network, from: authorizedState, ptsTotalLimit: ptsTotalLimit, policy: policy)
                        })

                        return request
                        |> mapToSignal { answer -> Signal<DifferenceOutcome, NoError> in
                            if let difference = answer, case .differenceTooLong = difference {
                                // Q3: the extension leaves the account reset to the app, whose next poll gets
                                // this answer again because nothing here changes the stored state. Reported as
                                // done, so the extension goes on with the push's own content instead of asking
                                // again until its time budget runs out.
                                Logger.shared.log("State", "standalonePollDifference: differenceTooLong, leaving the reset to the app")
                            }
                            return applyDifferenceAnswer(answer, requestedFrom: authorizedState, policy: policy, accountPeerId: accountPeerId, postbox: postbox, network: network, queue: queue, replayer: replayer, asyncResetChannels: nil, possiblyDeliveredMessagesUniqueIds: {
                                return self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary()
                            })
                        }
                    } else {
                        // No inner state: the extension does not bootstrap it (the app's poll does) and reports done.
                        return .single(.noInnerState)
                    }
                }
            }
        }

        /// The core path's poll of one channel by the notification extension (`syncCoreStandalonePollChannel`).
        func standalonePollChannel(peerId: PeerId) -> Signal<Never, NoError> {
            return self.syncCoreStandalonePollChannel(peerId: peerId)
        }

        public func standalonePollDifference() -> Signal<Bool, NoError> {
            if self.core != nil {
                return self.syncCoreStandalonePoll()
            }
            let queue = self.queue

            return self.fetchAndApplyDifference(policy: .notificationExtension)
            |> mapToSignal { outcome -> Signal<Bool, NoError> in
                // Done, except after an applied slice: the extension then asks again for the rest of the chain. A
                // differenceTooLong is done here too (Q3).
                let result: Bool
                switch outcome {
                case .applied(_, isSlice: true):
                    result = false
                case .applied(_, isSlice: false), .tooLong, .authKeyDuplicated, .stateChangedMeanwhile, .replayRejected, .noInnerState:
                    result = true
                }
                // Q13: the hop to `queue` is made here, inside the last inner signal, with the value and
                // the completion in one block. A `deliverOn(queue)` in front of this mapToSignal could
                // lose the value: after a replay, the chain can complete inline on `queue` (through the
                // `deliverOn(queue)` after `finalStateWithDifference`) while the result, dispatched there
                // from the Postbox thread, is still waiting, and the completed subscriber drops it; the
                // extension then stops paging a differenceSlice early. Here the outer completion cannot
                // end the signal first, because mapToSignal waits for this inner signal to complete.
                return Signal { subscriber in
                    queue.async {
                        subscriber.putNext(result)
                        subscriber.putCompletion()
                    }
                    return EmptyDisposable
                }
            }
        }
        
        /// The core path's extension poll: the extension's core polls to the cycle's end, paging a slice's rest itself,
        /// so the answer is always done (true); the old path answers false after each slice and is called again.
        /// Disposed before the end (the extension's time budget, `NotificationService`'s timeout), what runs is
        /// cancelled (a commit is one Postbox transaction: written whole or not at all) and the next poll starts on a
        /// new core.
        private func syncCoreStandalonePoll() -> Signal<Bool, NoError> {
            return self.syncCoreExtensionRun(value: true, { host, done in
                // The cycle's end, then the channel resets its differences asked for (Task 8).
                host.poll(completion: {
                    host.whenChannelWorkSettled(includingTimers: true, done)
                })
            })
        }

        /// The core path's `standalonePollChannel`: the extension's core polls the channel once (as a too-long push
        /// without a pts) and commits the answer guarded by the channel's state; done once its channel machine has
        /// nothing left, a retry's backoff included. A too-long answer is the channel's own, never an account reset.
        private func syncCoreStandalonePollChannel(peerId: PeerId) -> Signal<Never, NoError> {
            return self.syncCoreExtensionRun(value: Void(), { [weak self] host, done in
                guard let self else {
                    done()
                    return
                }
                self.syncCoreRequestChannelPolls(host, peerIds: [peerId])
                host.whenChannelWorkSettled(includingTimers: true, done)
            })
            |> ignoreValues
        }

        /// Runs `start` on the extension's core (made on first use) and completes with `value` when it calls back.
        /// Disposed before then (the extension's time budget, `NotificationService`'s timeout), what runs is cancelled
        /// (a commit is one Postbox transaction: written whole or not at all) and the next run starts on a new core;
        /// unless another run still uses the core (each notification has its own budget; M2b's minor M5, the owner,
        /// 2026-11-03: "Then do the deferred core items"), which then runs on undisturbed and takes the core with it.
        private func syncCoreExtensionRun<T>(value: T, _ start: @escaping (any SyncCoreHosting, @escaping () -> Void) -> Void) -> Signal<T, NoError> {
            let queue = self.queue
            let host: any SyncCoreHosting
            if let current = self.extensionCore {
                host = current
            } else {
                if self.syncCoreVariant == .oneMachine {
                    host = SyncCoreHost2(queue: queue, gapWaitTimeout: self.gapWaitTimeout, kind: .notificationExtension)
                } else {
                    host = SyncCoreHost(queue: queue, gapWaitTimeout: self.gapWaitTimeout, kind: .notificationExtension)
                }
                host.impl = self
                self.extensionCore = host
            }
            return Signal { [weak self, weak host] subscriber in
                let finished = Atomic<Bool>(value: false)
                // Whether this run counts among the core's runs (`extensionRuns`); it leaves once, finished or not.
                let joined = Atomic<Bool>(value: false)
                let leave: () -> Bool = { [weak self, weak host] in
                    guard joined.swap(false), let self, let host, self.extensionCore === host else {
                        return false
                    }
                    self.extensionRuns -= 1
                    return self.extensionRuns == 0
                }
                queue.async {
                    guard let host else {
                        subscriber.putNext(value)
                        subscriber.putCompletion()
                        return
                    }
                    if let self, self.extensionCore === host {
                        self.extensionRuns += 1
                        let _ = joined.swap(true)
                    }
                    start(host, {
                        if finished.swap(true) {
                            return
                        }
                        let _ = leave()
                        subscriber.putNext(value)
                        subscriber.putCompletion()
                    })
                }
                return ActionDisposable {
                    queue.async {
                        guard !finished.with({ $0 }), let host else {
                            return
                        }
                        if !leave(), let self, self.extensionCore === host {
                            Logger.shared.log("State", "SyncCoreHost: the extension's poll ended before its cycle did; another run keeps the core")
                            return
                        }
                        Logger.shared.log("State", "SyncCoreHost: the extension's poll ended before its cycle did")
                        host.tearDown()
                        if let self, self.extensionCore === host {
                            self.extensionCore = nil
                        }
                    }
                }
            }
        }

        func insertDispatchEvents(_ events: AccountFinalStateEvents) {
            if !events.isEmpty {
                self.operations.insertEvents(id: self.getNextId(), events: events)
            }
        }
        
        func postponeStateBarrier(messageIds: [MessageId], subscribers: [(Int32, ([MessageId]) -> Void)]) {
            self.addOperation(.stateBarrier(self.getNextId(), messageIds, subscribers), position: .last)
            self.operations.assertBarrierIsLast()
        }
        
        private func addPollCompletion(_ f: @escaping ([MessageId]) -> Void) -> Int32 {
            assert(self.queue.isCurrent())
            
            let updatedId: Int32 = self.getNextId()
            
            if let core = self.core {
                core.addBarrierSubscriber(id: updatedId, f)
                return updatedId
            }
            
            if self.operations.addBarrierSubscriber(id: updatedId, f) {
                return updatedId
            }
            
            self.addOperation(.stateBarrier(self.getNextId(), [], [(updatedId, f)]), position: .last)
            
            return updatedId
        }
        
        private func removePollCompletion(_ id: Int32) {
            if let core = self.core {
                core.removeBarrierSubscriber(id: id)
                return
            }
            self.operations.removeBarrierSubscriber(id: id)
        }
        
        public func pollStateUpdateCompletion() -> Signal<[MessageId], NoError> {
            return Signal { [weak self] subscriber in
                let disposable = MetaDisposable()
                if let strongSelf = self {
                    strongSelf.queue.async {
                        let id = strongSelf.addPollCompletion({ messageIds in
                            subscriber.putNext(messageIds)
                            subscriber.putCompletion()
                        })
                        
                        disposable.set(ActionDisposable {
                            if let strongSelf = self {
                                strongSelf.queue.async {
                                    strongSelf.removePollCompletion(id)
                                }
                            }
                        })
                    }
                }
                return disposable
            }
        }
        
        public func updatedWebpage(_ webpageId: MediaId) -> Signal<TelegramMediaWebpage?, NoError> {
            return self.eventHub.updatedWebpage(webpageId)
        }
        
        func notifyAppliedIncomingReadMessages(_ ids: [MessageId]) {
            self.eventHub.notifyAppliedIncomingReadMessages(ids)
        }
        
        func modifyTermsOfServiceUpdate(_ f: @escaping (TermsOfServiceUpdate?) -> (TermsOfServiceUpdate?)) {
            self.eventHub.modifyTermsOfServiceUpdate(f)
        }
        
        func modifyAppUpdateInfo(_ f: @escaping (AppUpdateInfo?) -> (AppUpdateInfo?)) {
            self.eventHub.modifyAppUpdateInfo(f)
        }
        
        func modifyContactBirthdays(_ f: @escaping ([EnginePeer.Id: TelegramBirthday]) -> ([EnginePeer.Id: TelegramBirthday])) {
            self.eventHub.modifyContactBirthdays(f)
        }
                
        public func updatedStarsBalance() -> Signal<[PeerId: StarsAmount], NoError> {
            return self.eventHub.updatedStarsBalance()
        }
                
        public func updatedTonBalance() -> Signal<[PeerId: StarsAmount], NoError> {
            return self.eventHub.updatedTonBalance()
        }
        
        public func updatedStarsRevenueStatus() -> Signal<[PeerId: StarsRevenueStats.Balances], NoError> {
            return self.eventHub.updatedStarsRevenueStatus()
        }
        
        public func updatedStarGiftAuctionState() -> Signal<[Int64: GiftAuctionContext.State.AuctionState], NoError> {
            return self.eventHub.updatedStarGiftAuctionState()
        }
        
        public func updatedStarGiftAuctionMyState() -> Signal<[Int64: GiftAuctionContext.State.MyState], NoError> {
            return self.eventHub.updatedStarGiftAuctionMyState()
        }
                
        func notifyDeletedMessages(messageIds: [MessageId]) {
            self.eventHub.notifyDeletedMessages(messageIds: messageIds)
        }

        func notifyConfirmedDeletions(_ ids: [DeletedMessageId]) {
            self.eventHub.notifyConfirmedDeletions(ids)
        }
        
        public func processIncomingCallUpdate(data: Data, completion: @escaping ((CallSessionRingingState, CallSession)?) -> Void) {
            var rawData = data
            let reader = BufferReader(Buffer(data: data))
            if let signature = reader.readInt32(), signature == 0x3072cfa1 {
                if let compressedData = parseBytes(reader) {
                    if let decompressedData = MTGzip.decompress(compressedData.makeData()) {
                        rawData = decompressedData
                    }
                }
            }
            
            if let updates = Api.parse(Buffer(data: rawData)) as? Api.Updates {
                switch updates {
                case let .updates(updatesData):
                    let updates = updatesData.updates
                    for update in updates {
                        switch update {
                        case let .updatePhoneCall(updatePhoneCallData):
                            let phoneCall = updatePhoneCallData.phoneCall
                            if let callSessionManager = self.callSessionManager {
                                callSessionManager.updateSession(phoneCall, completion: { result in
                                    completion(result)
                                })
                            } else {
                                completion(nil)
                            }
                            return
                        default:
                            break
                        }
                    }
                default:
                    break
                }
            }
            completion(nil)
        }
        
        func removePossiblyDeliveredMessages(uniqueIds: [Int64: PeerId]) {
            self.queue.async {
                self.removePossiblyDeliveredMessagesUniqueIds.merge(uniqueIds, uniquingKeysWith: { _, rhs in rhs })
            }
        }
        
        func addStarRefBotConnectionEvent(event: StarRefBotConnectionEvent) {
            self.eventHub.addStarRefBotConnectionEvent(event: event)
        }
    }
    
    private let impl: QueueLocalObject<Impl>
    
    public let accountPeerId: PeerId
    /// The manager runs on the Lean sync core's path (`useLeanSyncCore`), fixed for its life.
    public let usesLeanSyncCore: Bool
    /// Which path: the old one, the core path (`SyncCoreHost`) or the one machine's (`SyncCoreHost2`), fixed for its life.
    public let syncCoreVariant: LeanSyncCoreVariant
    public let postbox: Postbox
    public let network: Network
    let auxiliaryMethods: AccountAuxiliaryMethods
    
    public var isUpdating: Signal<Bool, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.isUpdating.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    /// True once the first `reset()` has launched the account, on the manager's queue after the core's `launch` (false
    /// before): an account the app never launches (one it drops as a duplicate) never reports it. The main app's
    /// `AccountTaskManager` starts the Outbox's loops and the edit tasks there on the core path (launch sync time,
    /// Part 4d).
    var hasLaunched: Signal<Bool, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.hasLaunched.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    /// What the "Updating…" title waits for (`Account.networkState`): on the core path `isUpdating` until the
    /// catch-up's first chat-list page is current (M7 decision 4: the remaining channel resets run unseen), on the old
    /// path `isUpdating`.
    public var isUpdatingChatList: Signal<Bool, NoError> {
        if !self.usesLeanSyncCore {
            return self.isUpdating
        }
        return self.impl.signalWith { impl, subscriber in
            return (combineLatest(impl.isUpdating, impl.chatListCatchingUp)
            |> map { isUpdating, catchingUp -> Bool in
                return isUpdating && catchingUp
            }
            |> distinctUntilChanged).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    /// The core path's priority machine (M7), for `Tests/StateSync`: whether `background` is held now, its phase, and how
    /// many holds the cap released.
    func priorityProbe() -> Signal<(held: Bool, phase: String, capReleases: Int), NoError> {
        return self.impl.signalWith { impl, subscriber in
            if let core = impl.core {
                subscriber.putNext((core.priorityHeld, "\(core.priorityPhase)", core.priorityCapReleases))
            } else {
                subscriber.putNext((false, "none", 0))
            }
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }
    
    public var notificationMessages: Signal<[([Message], PeerGroupId, Bool, MessageHistoryThreadData?)], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.notificationMessages.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var reactionNotifications: Signal<[(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.reactionNotifications.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var displayAlerts: Signal<[(text: String, isDropAuth: Bool)], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.displayAlerts.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var dismissBotWebViews: Signal<[Int64], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.dismissBotWebViews.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var joinChatWebViewDecisions: Signal<[JoinChatWebViewDecision], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.joinChatWebViewDecisions.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    var externallyUpdatedPeerIds: Signal<[PeerId], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.externallyUpdatedPeerIds.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var termsOfServiceUpdate: Signal<TermsOfServiceUpdate?, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.termsOfServiceUpdate.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var appUpdateInfo: Signal<AppUpdateInfo?, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.appUpdateInfo.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var contactBirthdays: Signal<[EnginePeer.Id: TelegramBirthday], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.contactBirthdays.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var appliedIncomingReadMessages: Signal<[MessageId], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.appliedIncomingReadMessages.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    var significantStateUpdateCompleted: Signal<Void, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.significantStateUpdateCompleted.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    var authorizationListUpdates: Signal<Void, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.authorizationListUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    var threadReadStateUpdates: Signal<(incoming: [PeerAndBoundThreadId: MessageId.Id], outgoing: [PeerAndBoundThreadId: MessageId.Id]), NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.threadReadStateUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var groupCallParticipantUpdates: Signal<[(Int64, GroupCallParticipantsContext.Update)], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.groupCallParticipantUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    var groupCallMessageUpdates: Signal<[GroupCallMessageUpdate], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.groupCallMessageUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var deletedMessages: Signal<[DeletedMessageId], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.deletedMessages.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    var storyUpdates: Signal<[InternalStoryUpdate], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.storyUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func injectStoryUpdates(updates: [InternalStoryUpdate]) {
        self.impl.with { impl in
            impl.storyUpdatesPipe.putNext(updates)
        }
    }
    
    public var installedStickerPacksArchivedEvents: Signal<Int, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.installedStickerPacksArchivedEvents.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func installedStickerPacksArchived(count: Int) {
        self.impl.with { impl in
            impl.installedStickerPacksArchivedEventsPipe.putNext(count)
        }
    }
    
    var botPreviewUpdates: Signal<[InternalBotPreviewUpdate], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.botPreviewUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func injectBotPreviewUpdates(updates: [InternalBotPreviewUpdate]) {
        self.impl.with { impl in
            impl.botPreviewUpdatesPipe.putNext(updates)
        }
    }
    
    var forceSendPendingStarsReaction: Signal<MessageId, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.forceSendPendingStarsReaction.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    var forceSendPendingPaidMessage: Signal<PeerId, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.forceSendPendingPaidMessage.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    var commitSendPendingPaidMessage: Signal<MessageId, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.commitSendPendingPaidMessage.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public var sentScheduledMessageIds: Signal<Set<MessageId>, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.sentScheduledMessageIds.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func forceSendPendingStarsReaction(messageId: MessageId) {
        self.impl.with { impl in
            impl.forceSendPendingStarsReactionPipe.putNext(messageId)
        }
    }
    
    
    func forceSendPendingPaidMessage(peerId: PeerId) {
        self.impl.with { impl in
            impl.forceSendPendingPaidMessagePipe.putNext(peerId)
        }
    }
    
    func commitSendPendingPaidMessage(messageId: MessageId) {
        self.impl.with { impl in
            impl.commitSendPendingPaidMessagePipe.putNext(messageId)
        }
    }
    
    var updateConfigRequested: (() -> Void)?
    var isPremiumUpdated: (() -> Void)?
    
    /// The main app's account hands over what the refresh machine's executors need (`AccountTaskManager`); on the old
    /// path nothing.
    func setRefreshEnvironment(_ environment: SyncCoreRefreshEnvironment) {
        self.impl.with { impl in
            impl.setRefreshEnvironment(environment)
        }
    }
    
    /// A refresh entry due now (tests, state events without an update of their own): fetched again by the refresh
    /// machine on the core path; nothing on the old path.
    func refreshDue(_ entry: SyncCoreRefreshEntry) {
        self.impl.with { impl in
            impl.refreshDue(entry)
        }
    }

    /// Whether the refresh machine runs the pull syncs (the core path, the main app's environment handed over,
    /// `setRefreshEnvironment`), as it stands when asked; `refreshDue` does nothing otherwise.
    var refreshesOnCore: Signal<Bool, NoError> {
        return self.impl.signalWith { impl, subscriber in
            subscriber.putNext(impl.refreshEnvironment != nil)
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }
    
    let messagesRemovedContext = MessagesRemovedContext()
    /// The core path's follow-up skeletons (M7b), shared with its host, for writers outside the host's commits.
    let refsSkeletons = SyncCoreRefsSkeletons()

    /// On the core path, what `messages`, just stored in this transaction by a writer outside the core's commits (the
    /// pinned chats' sync), reference and the store lacks becomes a persisted follow-up (M7b). Nothing on the old path.
    func registerStoredReferences(transaction: Transaction, messages: [StoreMessage]) {
        if self.usesLeanSyncCore {
            syncCoreRegisterReferences(transaction: transaction, messages: messages, openPeers: Set(), skeletons: self.refsSkeletons)
        }
    }
    let storyReactionContext = StoryReactionContext()
    let storyStarsInFlight = StoryStarsInFlight()
    let storyRefreshContext = StoryRefreshContext()
    let storyViewRefreshContext = StoryViewRefreshContext()

    /// This manager's registration with `StoredMessageConfirmationDeletionReporters` (owner decision D1),
    /// disposed in `deinit`.
    private var storedMessageConfirmationDeletionsRegistration: Disposable?
    /// The network's launch timeline (`LaunchSyncTimeline`) fed with `isUpdatingChatList` and the first idle, disposed in
    /// `deinit`.
    private let launchTimelineDisposables = DisposableSet()
    
    public weak var starsContext: StarsContext?
    public weak var tonContext: StarsContext?
    
    init(
        accountPeerId: PeerId,
        accountManager: AccountManager<TelegramAccountManagerTypes>,
        postbox: Postbox,
        network: Network,
        callSessionManager: CallSessionManager?,
        shouldKeepOnlinePresence: Signal<Bool, NoError>,
        applicationInForeground: Signal<Bool, NoError>? = nil,
        peerInputActivityManager: PeerInputActivityManager?,
        auxiliaryMethods: AccountAuxiliaryMethods,
        ignoresShortSentMessages: Bool,
        gapWaitTimeout: Double = AccountStateManager.defaultGapWaitTimeout,
        useLeanSyncCore: Bool = false,
        syncCoreVariant: LeanSyncCoreVariant? = nil
    ) {
        let queue = Queue(name: "AccountStateManager")
        // `syncCoreVariant` names the path; without it `useLeanSyncCore` picks the core path or the old one.
        let syncCoreVariant = syncCoreVariant ?? (useLeanSyncCore ? .core : .old)
        
        self.accountPeerId = accountPeerId
        self.usesLeanSyncCore = syncCoreVariant != .old
        self.syncCoreVariant = syncCoreVariant
        // Which path this manager syncs on, so a log tells the paths apart (values 1 and 2 log alike otherwise:
        // SyncCoreHost2's lines keep SyncCoreHost's prefix).
        Logger.shared.log("State", "AccountStateManager: sync path \(syncCoreVariant.pathName) (ios_lean_sync_core \(syncCoreVariant.rawValue))")
        self.postbox = postbox
        self.network = network
        self.auxiliaryMethods = auxiliaryMethods
        
        let messagesRemovedContext = self.messagesRemovedContext
        let refsSkeletons = self.refsSkeletons
        let storyReactionContext = self.storyReactionContext
        let storyStarsInFlight = self.storyStarsInFlight
        let storyRefreshContext = self.storyRefreshContext
        let storyViewRefreshContext = self.storyViewRefreshContext
        
        var updateConfigRequestedImpl: (() -> Void)?
        var isPremiumUpdatedImpl: (() -> Void)?
        
        self.impl = QueueLocalObject(queue: queue, generate: {
            return Impl(
                queue: queue,
                gapWaitTimeout: gapWaitTimeout,
                accountPeerId: accountPeerId,
                accountManager: accountManager,
                postbox: postbox,
                network: network,
                callSessionManager: callSessionManager,
                shouldKeepOnlinePresence: shouldKeepOnlinePresence,
                applicationInForeground: applicationInForeground ?? shouldKeepOnlinePresence,
                peerInputActivityManager: peerInputActivityManager,
                auxiliaryMethods: auxiliaryMethods,
                ignoresShortSentMessages: ignoresShortSentMessages,
                updateConfigRequested: {
                    updateConfigRequestedImpl?()
                },
                isPremiumUpdated: {
                    isPremiumUpdatedImpl?()
                },
                messagesRemovedContext: messagesRemovedContext,
                storyReactionContext: storyReactionContext,
                storyStarsInFlight: storyStarsInFlight,
                storyRefreshContext: storyRefreshContext,
                storyViewRefreshContext: storyViewRefreshContext,
                syncCoreVariant: syncCoreVariant,
                refsSkeletons: refsSkeletons
            )
        })
        
        updateConfigRequestedImpl = { [weak self] in
            self?.updateConfigRequested?()
        }
        isPremiumUpdatedImpl = { [weak self] in
            self?.isPremiumUpdated?()
        }

        // Owner decision D1: the messages a stored-message confirmation of this account deletes fire this manager's
        // deletion events. Every confirmation is applied with the account Postbox's media box.
        self.storedMessageConfirmationDeletionsRegistration = StoredMessageConfirmationDeletionReporters.shared.register(mediaBox: postbox.mediaBox, report: { [weak self] ids, transaction in
            self?.noteStoredMessageConfirmationDeletions(ids, transaction: transaction)
        })

        if let launchTimeline = network.launchTimeline {
            launchTimeline.setPath(syncCoreVariant.pathName)
            self.launchTimelineDisposables.add(self.isUpdatingChatList.start(next: { isUpdating in
                launchTimeline.noteChatListUpdating(isUpdating)
            }))
            self.launchTimelineDisposables.add((self.isUpdating
            |> filter { !$0 }
            |> take(1)).start(next: { _ in
                launchTimeline.mark(.idle)
            }))
        }
    }

    deinit {
        self.storedMessageConfirmationDeletionsRegistration?.dispose()
        self.launchTimelineDisposables.dispose()
    }
    
    func reset() {
        self.impl.with { impl in
            impl.reset()
        }
    }
    
    func addUpdates(_ updates: Api.Updates) {
        self.impl.with { impl in
            impl.addUpdates(updates)
        }
    }
    
    func addUpdateGroups(_ groups: [UpdateGroup]) {
        self.impl.with { impl in
            impl.addUpdateGroups(groups)
        }
    }
    
    /// On the core path, a view watches the channel: the channel machine polls it while any view does (the first poll
    /// after 1 s, then every answer's `timeout ?? 30` s), and commits what it gets (M3 Task 7).
    func channelWatched(_ peerId: PeerId) {
        self.impl.with { impl in
            impl.core?.feedChannel(.watched(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value())))
        }
    }

    /// On the core path, a channel chat is opened: a sighting (an excluded channel is the account's again) and a poll
    /// at once.
    func channelOpened(_ peerId: PeerId) {
        self.impl.with { impl in
            impl.core?.feedChannel(.opened(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value())))
        }
    }

    /// On the core path, channels a dialogs answer outside the chat-list machine (the pinned chats' sync, a folder's
    /// missing chats) listed without a stored state, each at its dialog's pts, read in the answer's write after it
    /// committed: the channel machine's, as a chat-list page's channels are (M4; phase C4h), handed to it as the page's
    /// executor hands them, a too-long hint, so it polls the channel and its answer writes the state.
    func channelsListedWithoutState(_ channels: [(peerId: PeerId, pts: Int32, reachable: Bool)]) {
        if channels.isEmpty {
            return
        }
        self.impl.with { impl in
            for channel in channels {
                impl.core?.feedChannel(.pushed(group: .tooLong(channel: SyncCoreChannelId(channel.peerId.id._internalGetInt64Value()), stored: nil, reachable: channel.reachable, pts: syncCoreField(channel.pts)), source: SyncCoreGroupsBox(groups: [])))
            }
        }
    }

    /// On the core path, the chat-list holes the views show now (`ManagedChatListHoles`): the chat-list machine fills
    /// them, one page at a time, the highest first (M4).
    func showChatListHoles(_ entries: [ChatListHolesEntry]) {
        self.impl.with { impl in
            impl.core?.showChatListHoles(entries)
        }
    }

    /// On the core path, the topic-list holes the views show now (`managedForumTopicListHoles`): the topic lists'
    /// machine fills them, one page per peer, at most three at once (M5c).
    func showTopicListHoles(_ entries: [ForumTopicListHolesEntry]) {
        self.impl.with { impl in
            impl.core?.showTopicListHoles(entries)
        }
    }

    /// On the core path, the read-state operations the store holds now, the chats' (`managedSynchronizePeerReadStates`)
    /// or the threads' (`managedThreadReadPushes`, `threads`): the read state's machine runs them, at most three at once
    /// (M6a).
    func showReadStates(_ stored: [SyncCoreReadStateSlot: SyncCoreReadStateStored], threads: Bool) {
        self.impl.with { impl in
            impl.core?.showReadStates(stored, threads: threads)
        }
    }

    /// On the core path, the counter keys on screen in `context` (`AccountViewTracker.updateVisibleMessageCounters`): the
    /// counters machine asks them as they come on screen and again while they are unconfirmed (unread counters plan 3).
    func showMessageCounters(context: Int, keys: Set<MessageCounterKey>) {
        self.impl.with { impl in
            impl.core?.showMessageCounters(context: context, keys: keys)
        }
    }

    /// On the core path, the read-alls of `kind` the log holds now (`managedSynchronizeMarkAllUnseen…Operations`), each
    /// with the version its read left on the key: the counters machine sends each once the key's running one ended and
    /// acknowledges it in its commit (unread counters plan 3, Task 10).
    func showStoredReadAlls(kind: MessageCounterKind, stored: [MessageCounterKey: MessageCounterStoredReadAll]) {
        self.impl.with { impl in
            impl.core?.showStoredReadAlls(kind: kind, stored: stored)
        }
    }

    /// On the core path, a jump's fill of `key`'s `range` (its lowest hole) through the counters machine: completes once
    /// a fill of the key ends (immediately without a core).
    func fillMessageCounter(key: MessageCounterKey, range: ClosedRange<Int32>) -> Signal<Void, NoError> {
        return Signal { subscriber in
            self.impl.with { impl in
                let done = {
                    subscriber.putNext(Void())
                    subscriber.putCompletion()
                }
                if let core = impl.core {
                    core.fillMessageCounter(key: key, range: range, completion: done)
                } else {
                    done()
                }
            }
            return EmptyDisposable
        }
    }

    /// On the core path, an operation log's entries as they stand, and the loop's request code (`syncCoreOutboxLoop`):
    /// the outbox's machine runs them, at most three at once (M6b).
    func showOutboxEntries(tag: SyncCoreOutboxTag, entries: [SyncCoreOutboxStoredEntry], flush: Bool, runner: SyncCoreOutboxRunner) {
        self.impl.with { impl in
            impl.core?.showOutboxEntries(tag: tag, entries: entries, flush: flush, runner: runner)
        }
    }

    /// On the core path, an operation log's loop stopped: the outbox's machine forgets its slots (M6b).
    func stopOutbox(tag: SyncCoreOutboxTag) {
        self.impl.with { impl in
            impl.core?.stopOutbox(tag: tag)
        }
    }

    /// The account's `PendingMessageReferences` (`AccountViewTracker`): on the core path the reference follow-ups register
    /// their skeletons there from the first commit on (M7b).
    func setPendingMessageReferences(_ references: PendingMessageReferences) {
        self.impl.with { impl in
            impl.core?.setPendingMessageReferences(references)
        }
    }

    /// On the core path, the history holes the views show now (`ManagedMessageHistoryHoles`): the history machine fills
    /// them (M5).
    func showHistoryHoles(_ entries: Set<MessageHistoryHolesViewEntry>, pendingReferences: PendingMessageReferences?) {
        self.impl.with { impl in
            impl.core?.showHistoryHoles(entries, pendingReferences: pendingReferences)
        }
    }

    /// On the core path, a peer's history was cleared (`resetPeerHoles`): the history machine ends its entries' pauses
    /// (M5, the final review's M-4), as the old path's `ManagedMessageHistoryHolesContext.resetPeer` forgets them.
    func resetHistoryPeer(_ peerId: PeerId) {
        self.impl.with { impl in
            impl.core?.resetHistoryPeer(peerId)
        }
    }

    /// On the core path, the preloader's holes now (`ChatHistoryPreloadManager`): the history machine fills them in its
    /// three preload slots (M5, H-g).
    func showPreloadHoles(_ entries: [MessageHistoryHolesViewEntry]) {
        self.impl.with { impl in
            impl.core?.showPreloadHoles(entries)
        }
    }

    /// On the core path, an open thread's hole now (`ReplyThreadHistoryContext`, by its `context` number; nil when it has
    /// none or closes): the history machine fills it for the thread source (M5, H-f).
    func showThreadHole(context: Int, entry: MessageHistoryHolesViewEntry?) {
        self.impl.with { impl in
            impl.core?.showThreadHole(context: context, entry: entry)
        }
    }

    /// On the core path, the thread opener's fill of `entry` by the history machine (M5b's decision 2): its result once
    /// it commits, nil once it ends for good. `occupied`: the server reported comments in the thread (T-2).
    func fillOpenerHole(_ entry: MessageHistoryHolesViewEntry, occupied: Bool) -> Signal<FetchMessageHistoryHoleResult?, NoError> {
        return self.impl.signalWith { impl, subscriber in
            if let core = impl.core {
                core.fillOpenerHole(entry, occupied: occupied, completion: { result in
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                })
            } else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    /// On the core path, the shared-media list's fill of `entry` by the history machine (M5b's decision 4, the sparse
    /// source): its result once it commits, nil once it ends for good.
    func fillSparseHole(_ entry: MessageHistoryHolesViewEntry) -> Signal<FetchMessageHistoryHoleResult?, NoError> {
        return self.impl.signalWith { impl, subscriber in
            if let core = impl.core {
                core.fillSparseHole(entry, completion: { result in
                    subscriber.putNext(result)
                    subscriber.putCompletion()
                })
            } else {
                subscriber.putNext(nil)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    /// On the core path, a channel view's revalidation batches now (`HistoryViewStateValidationContexts`, by its view id;
    /// empty when the view goes): the history machine validates them for the validation source (M5b).
    func showHistoryValidations(view: Int32, batches: [SyncCoreHistoryValidation]) {
        self.impl.with { impl in
            impl.core?.showHistoryValidations(view: view, batches: batches)
        }
    }

    /// A view stops watching the channel; the last one's leaving stops its polls.
    func channelUnwatched(_ peerId: PeerId) {
        self.impl.with { impl in
            impl.core?.feedChannel(.unwatched(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value())))
        }
    }

    /// On the core path, the channel machine's polls of `peerId` as they are answered: each answer's timeout.
    func channelPolls(peerId: PeerId) -> Signal<Int32, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return (impl.channelPolled.signal()
            |> filter { $0.0 == peerId }
            |> map { $0.1 }).start(next: subscriber.putNext)
        }
    }

    /// On the core path, the history machine's commits that wrote the thread `threadId` of `peerId`: its messages stored,
    /// its holes closed (F-2). The thread's view takes its holes from `ReplyThreadHistoryContext`, which reads them again.
    func historyThreadCommits(peerId: PeerId, threadId: Int64) -> Signal<Void, NoError> {
        let thread = PeerAndBoundThreadId(peerId: peerId, threadId: threadId)
        return self.impl.signalWith { impl, subscriber in
            return (impl.historyThreadCommitted.signal()
            |> filter { $0 == thread }
            |> map { _ in Void() }).start(next: subscriber.putNext)
        }
    }

    func addReplayAsynchronouslyBuiltFinalState(_ finalState: AccountFinalState) -> Signal<Bool, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.addReplayAsynchronouslyBuiltFinalState(finalState).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func standaloneReplayAsynchronouslyBuiltFinalState(finalState: AccountFinalState) -> Signal<Never, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.standaloneReplayAsynchronouslyBuiltFinalState(finalState: finalState).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func notifyAppliedIncomingReadMessages(_ ids: [MessageId]) {
        self.impl.with { impl in
            impl.notifyAppliedIncomingReadMessages(ids)
        }
    }
    
    func modifyAppUpdateInfo(_ f: @escaping (AppUpdateInfo?) -> (AppUpdateInfo?)) {
        self.impl.with { impl in
            impl.modifyAppUpdateInfo(f)
        }
    }
    
    func modifyContactBirthdays(_ f: @escaping ([EnginePeer.Id: TelegramBirthday]) -> ([EnginePeer.Id: TelegramBirthday])) {
        self.impl.with { impl in
            impl.modifyContactBirthdays(f)
        }
    }
    
    public func pollStateUpdateCompletion() -> Signal<[MessageId], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.pollStateUpdateCompletion().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func notifyDeletedMessages(messageIds: [MessageId]) {
        self.impl.with { impl in
            impl.notifyDeletedMessages(messageIds: messageIds)
        }
    }

    /// Owner decision D1: messages `deleteStoredMessagesAsReceivedDeletion` deleted (the account reset's ghost tail,
    /// what a history fill's confirmation found missing) fire the events a received deletion fires, under the names
    /// the replay gives its deletions (`DeletedMessageId(receivedDeletionOf:)`).
    /// `messagesRemovedContext` gets them at once, inside the deleting `transaction`, as the replay adds its
    /// deletions inside its own, so a history view updated by that transaction already finds them there.
    /// `deletedMessages` gets them once that transaction has committed (`afterCommit`), from this manager's queue,
    /// so no receiver hears of a deletion it cannot read yet; a fill is not part of a poll cycle whose events they
    /// could join. Called on the Postbox queue.
    private func noteStoredMessageConfirmationDeletions(_ ids: [MessageId], transaction: Transaction) {
        let deletedIds = ids.map(DeletedMessageId.init(receivedDeletionOf:))
        self.messagesRemovedContext.addIsMessagesDeletedInteractively(ids: deletedIds)
        self.messagesRemovedContext.addIsMessagesDeletedRemotely(ids: deletedIds)
        let impl = self.impl
        transaction.afterCommit {
            impl.with { impl in
                impl.notifyConfirmedDeletions(deletedIds)
            }
        }
    }
    
    func removePossiblyDeliveredMessages(uniqueIds: [Int64: PeerId]) {
        self.impl.with { impl in
            impl.removePossiblyDeliveredMessages(uniqueIds: uniqueIds)
        }
    }
    
    #if os(macOS)
    func audioFileTranscriptionUpdates() -> Signal<AudioFileTranscription, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.audioFileTranscriptionUpdatesPipe.signal().start(next: subscriber.putNext)
        }
    }
    #endif

    public func updatedStarsBalance() -> Signal<[PeerId: StarsAmount], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.updatedStarsBalance().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public func updatedTonBalance() -> Signal<[PeerId: StarsAmount], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.updatedTonBalance().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    func walletTransferUpdates() -> Signal<[WalletTransferUpdate], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.walletTransferUpdatesPipe.signal().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    func walletTonConnectUpdates() -> Signal<[WalletTonConnectEvent], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.walletTonConnectUpdatesPipe.signal().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    func walletStateUpdates() -> Signal<Api.WalletState, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.walletStateUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    func agentSettingsUpdates() -> Signal<EngineAgentSettings, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.agentSettingsUpdates.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public func updatedStarsRevenueStatus() -> Signal<[PeerId: StarsRevenueStats.Balances], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.updatedStarsRevenueStatus().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public func updatedStarGiftAuctionState() -> Signal<[Int64: GiftAuctionContext.State.AuctionState], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.updatedStarGiftAuctionState().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public func updatedStarGiftAuctionMyState() -> Signal<[Int64: GiftAuctionContext.State.MyState], NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.updatedStarGiftAuctionMyState().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func addCustomOperation<T, E>(_ f: Signal<T, E>) -> Signal<T, E> {
        return self.impl.signalWith { impl, subscriber in
            return impl.addCustomOperation(f).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    func modifyTermsOfServiceUpdate(_ f: @escaping (TermsOfServiceUpdate?) -> (TermsOfServiceUpdate?)) {
        self.impl.with { impl in
            impl.modifyTermsOfServiceUpdate(f)
        }
    }
    
    /// The web page's states as they arrive from the update stream; nil when the server resolved
    /// it to `webPageEmpty`, i.e. no preview exists for its URL.
    public func updatedWebpage(_ webpageId: MediaId) -> Signal<TelegramMediaWebpage?, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.updatedWebpage(webpageId).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public func processIncomingCallUpdate(data: Data, completion: @escaping ((CallSessionRingingState, CallSession)?) -> Void) {
        self.impl.with { impl in
            impl.processIncomingCallUpdate(data: data, completion: completion)
        }
    }
    
    /// On the core path, the app's core's recording (`SyncCoreRecorder`) as JSON, structure only, for a bug report;
    /// nil on the old path.
    public func syncCoreRecording() -> Signal<Data?, NoError> {
        return self.impl.signalWith { impl, subscriber in
            subscriber.putNext(impl.core?.recorder.json())
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }

    /// On the core path, completes once the channel machine has no request, commit or read running and nothing queued
    /// (at once on the old path): `Tests/StateSync`'s drain, as the channel machine works beside the operation queue.
    /// `includingTimers`: a retry's backoff (and a view poll's wait) counts as work too.
    func channelWorkSettled(includingTimers: Bool = false) -> Signal<Void, NoError> {
        return self.impl.signalWith { impl, subscriber in
            if let core = impl.core {
                core.whenChannelWorkSettled(includingTimers: includingTimers) {
                    subscriber.putNext(Void())
                    subscriber.putCompletion()
                }
            } else {
                subscriber.putNext(Void())
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    /// Completes once a fill of `entry` by the history machine ends (its commit, applied, stale or guarded, or a definite
    /// failure): `Tests/StateSync`.
    /// On the old path, at once.
    func historyFillEnded(_ entry: MessageHistoryHolesViewEntry) -> Signal<Void, NoError> {
        return self.impl.signalWith { impl, subscriber in
            if let core = impl.core {
                core.whenHistoryFillEnded(entry) {
                    subscriber.putNext(Void())
                    subscriber.putCompletion()
                }
            } else {
                subscriber.putNext(Void())
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }

    /// `f` with the app's core's recorder (nil on the old path), on the manager's queue: `Tests/StateSync`.
    func withSyncCoreRecorder<R>(_ f: @escaping (SyncCoreRecorder?) -> R) -> R {
        return self.impl.syncWith { impl in
            return f(impl.core?.recorder)
        }
    }

    /// The notification extension's poll of one channel: `standalonePollChannelOnce` on the old path; on the core path
    /// the extension's core polls and commits it, never resetting the account (M3 Task 8).
    public func standalonePollChannel(peerId: PeerId) -> Signal<Never, NoError> {
        if !self.usesLeanSyncCore {
            return standalonePollChannelOnce(accountPeerId: self.accountPeerId, postbox: self.postbox, network: self.network, peerId: peerId, stateManager: self)
        }
        return self.impl.signalWith { impl, subscriber in
            return impl.standalonePollChannel(peerId: peerId).start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }

    /// The class of the core's host (`SyncCoreHost`, `SyncCoreHost2`), nil on the old path (`Tests/StateSync`).
    func syncCoreHostName() -> String? {
        return self.impl.syncWith { impl -> String? in
            return impl.core.map { String(describing: type(of: $0)) }
        }
    }

    /// The same of the notification extension's core, once a poll made it.
    func syncCoreExtensionHostName() -> String? {
        return self.impl.syncWith { impl -> String? in
            return impl.extensionCore.map { String(describing: type(of: $0)) }
        }
    }

    public func standalonePollDifference() -> Signal<Bool, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.standalonePollDifference().start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        }
    }
    
    public static func extractIncomingCallUpdate(data: Data) -> IncomingCallUpdate? {
        var rawData = data
        let reader = BufferReader(Buffer(data: data))
        if let signature = reader.readInt32(), signature == 0x3072cfa1 {
            if let compressedData = parseBytes(reader) {
                if let decompressedData = MTGzip.decompress(compressedData.makeData()) {
                    rawData = decompressedData
                }
            }
        }
        
        guard let updates = Api.parse(Buffer(data: rawData)) as? Api.Updates else {
            return nil
        }
        switch updates {
        case let .updates(updatesData):
            let (updates, users) = (updatesData.updates, updatesData.users)
            var peers: [Peer] = []
            for user in users {
                peers.append(TelegramUser(user: user))
            }

            for update in updates {
                switch update {
                case let .updatePhoneCall(updatePhoneCallData):
                    let phoneCall = updatePhoneCallData.phoneCall
                    switch phoneCall {
                    case let .phoneCallRequested(phoneCallRequestedData):
                        let (flags, id, accessHash, date, adminId) = (phoneCallRequestedData.flags, phoneCallRequestedData.id, phoneCallRequestedData.accessHash, phoneCallRequestedData.date, phoneCallRequestedData.adminId)
                        guard let peer = peers.first(where: { $0.id == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(adminId)) }) else {
                            return nil
                        }
                        return IncomingCallUpdate(
                            callId: id,
                            callAccessHash: accessHash,
                            timestamp: date,
                            peer: EnginePeer(peer),
                            isVideo: (flags & (1 << 6)) != 0,
                            isConference: false
                        )
                    default:
                        break
                    }
                default:
                    break
                }
            }
            
            return nil
        default:
            return nil
        }
    }
    
    public func synchronouslyIsMessageDeletedInteractively(ids: [EngineMessage.Id]) -> [EngineMessage.Id] {
        return self.messagesRemovedContext.synchronouslyIsMessageDeletedInteractively(ids: ids)
    }
    
    public func synchronouslyIsMessageDeletedRemotely(ids: [EngineMessage.Id]) -> [EngineMessage.Id] {
        return self.messagesRemovedContext.synchronouslyIsMessageDeletedRemotely(ids: ids)
    }
    
    func starRefBotConnectionEvents() -> Signal<StarRefBotConnectionEvent, NoError> {
        return self.impl.signalWith { impl, subscriber in
            return impl.starRefBotConnectionEventsPipe.signal().start(next: subscriber.putNext)
        }
    }
    
    func addStarRefBotConnectionEvent(event: StarRefBotConnectionEvent) {
        self.impl.with { impl in
            impl.addStarRefBotConnectionEvent(event: event)
        }
    }
}

func resolveNotificationSettings(list: [TelegramPeerNotificationSettings], defaultSettings: MessageNotificationSettings) -> (sound: PeerMessageSound, notify: Bool, displayContents: Bool) {
    var sound: PeerMessageSound = defaultSettings.sound
    
    var notify = defaultSettings.enabled
    var displayContents = defaultSettings.displayPreviews
    
    for item in list.reversed() {
        if case .default = item.messageSound {
        } else {
            sound = item.messageSound
        }
        
        switch item.displayPreviews {
        case .default:
            break
        case .show:
            displayContents = true
        case .hide:
            displayContents = false
        }
        
        switch item.muteState {
        case .default:
            break
        case .unmuted:
            notify = true
        case let .muted(deadline):
            let timestamp = Int32(CFAbsoluteTimeGetCurrent() + NSTimeIntervalSince1970)
            if deadline > timestamp {
                notify = false
            } else {
                notify = true
            }
        }
    }
    
    if case .default = sound {
        sound = defaultCloudPeerNotificationSound
    }
    
    return (sound, notify, displayContents)
}

public func messagesForNotification(transaction: Transaction, id: MessageId, alwaysReturnMessage: Bool) -> (messages: [Message], notify: Bool, sound: PeerMessageSound, displayContents: Bool, threadData: MessageHistoryThreadData?) {
    if id.namespace == Namespaces.Message.EphemeralLocal || Namespaces.Message.allWelcomeMessages.contains(id.namespace) {
        return ([], false, defaultCloudPeerNotificationSound, false, nil)
    }

    guard let message = transaction.getMessage(id) else {
        Logger.shared.log("AccountStateManager", "notification message doesn't exist")
        return ([], false, defaultCloudPeerNotificationSound, false, nil)
    }

    var notify = true
    var muted = false
    var displayContents = true
    var threadData: MessageHistoryThreadData?
    
    for attribute in message.attributes {
        if let attribute = attribute as? NotificationInfoMessageAttribute {
            if attribute.flags.contains(.muted) {
                muted = true
            }
        }
        if let attribute = attribute as? ReplyMessageAttribute {
            if let threadId = attribute.threadMessageId {
                threadData = transaction.getMessageHistoryThreadInfo(peerId: message.id.peerId, threadId: Int64(threadId.id))?.data.get(MessageHistoryThreadData.self)
            }
        }
    }
    if threadData == nil, let threadId = message.threadId {
        threadData = transaction.getMessageHistoryThreadInfo(peerId: message.id.peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self)
    }
    
    for media in message.media {
        if let action = media as? TelegramMediaAction {
            switch action.action {
                case .groupMigratedToChannel, .channelMigratedFromGroup:
                    notify = false
                default:
                    break
            }
        }
    }
    
    var notificationPeerId = id.peerId
    let peer = transaction.getPeer(id.peerId)
    if let peer, peer is TelegramSecretChat, let associatedPeerId = peer.associatedPeerId {
        notificationPeerId = associatedPeerId
    }
    if message.personal, let author = message.author {
        notificationPeerId = author.id
    }
    
    var notificationSettingsStack: [TelegramPeerNotificationSettings] = []
    
    if let peer = peer as? TelegramChannel, peer.isMonoForum {
    } else if let threadId = message.threadId, let threadData = transaction.getMessageHistoryThreadInfo(peerId: message.id.peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self) {
        notificationSettingsStack.append(threadData.notificationSettings)
    }
    
    if let notificationSettings = transaction.getPeerNotificationSettings(id: notificationPeerId) as? TelegramPeerNotificationSettings {
        notificationSettingsStack.append(notificationSettings)
    }
    
    let globalNotificationSettings = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self) ?? GlobalNotificationSettings.defaultSettings
    
    let defaultNotificationSettings: MessageNotificationSettings
    if id.peerId.namespace == Namespaces.Peer.CloudUser {
        defaultNotificationSettings = globalNotificationSettings.effective.privateChats
    } else if id.peerId.namespace == Namespaces.Peer.SecretChat {
        defaultNotificationSettings = globalNotificationSettings.effective.privateChats
        displayContents = false
    } else if id.peerId.namespace == Namespaces.Peer.CloudChannel, let peer = peer as? TelegramChannel, case .broadcast = peer.info {
        defaultNotificationSettings = globalNotificationSettings.effective.channels
    } else {
        defaultNotificationSettings = globalNotificationSettings.effective.groupChats
    }
    
    let (resolvedSound, resolvedNotify, resolvedDisplayContents) = resolveNotificationSettings(list: notificationSettingsStack, defaultSettings: defaultNotificationSettings)
    
    var sound = resolvedSound
    if !resolvedNotify {
        notify = false
    }
    if !resolvedDisplayContents {
        displayContents = false
    }
    
    if muted {
        sound = .none
    }
    
    if let channel = message.peers[message.id.peerId] as? TelegramChannel {
        if !channel.flags.contains(.isForum) {
            threadData = nil
        }
        switch channel.participationStatus {
        case .kicked, .left:
            return ([], false, sound, false, threadData)
        case .member:
            break
        }
    }
    
    var foundReadState = false
    var isUnread = true
    if let readState = transaction.getCombinedPeerReadState(id.peerId) {
        if readState.isIncomingMessageIndexRead(message.index) {
            isUnread = false
        }
        foundReadState = true
    }
    
    if !foundReadState {
        Logger.shared.log("AccountStateManager", "read state for \(id.peerId) is undefined")
    }
    
    var resultMessages: [Message] = [message]
    
    var messageGroup: [Message]?
    if message.forwardInfo != nil && message.sourceReference == nil {
        messageGroup = transaction.getMessageForwardedGroup(message.id)
    } else if message.groupingKey != nil {
        messageGroup = transaction.getMessageGroup(message.id)
    }
    if let messageGroup = messageGroup {
        resultMessages.append(contentsOf: messageGroup.filter({ $0.id != message.id }))
    }
    
    if notify {
        return (resultMessages, isUnread, sound, displayContents, threadData)
    } else {
        return (alwaysReturnMessage ? resultMessages : [], false, sound, displayContents, threadData)
    }
}

/// The channels a refused difference replay recorded (`recordRefusedInlineChannelResets`), reset in a step of their own
/// with `ios_disable_parallel_channel_reset_v2` set, where the main app's poll reads no other record and resets no channel
/// in parallel: one `resetChannels` over a snapshot of them, replayed verified in its own transaction, which also drops
/// their records. Refused (a channel moved meanwhile), it writes nothing and the records stay, so the next poll resets
/// them again: nothing is given up. Old seed 1 of the iterate gate; owner, 2026-11-04: "Own inline step (Recommended)".
/// The reset's events are not delivered (a channel reset's are its read state and messages, which views read from the
/// store).
func resetRecordedChannelsInline(accountPeerId: PeerId, postbox: Postbox, network: Network, replayer: FinalStateReplayer, channels: [(peer: Peer, pts: Int32?)]) -> Signal<Bool, NoError> {
    let peers = channels.map { $0.peer }
    let peerIds = Set(peers.map { $0.id })
    return postbox.transaction { transaction -> AccountMutableState? in
        return initialStateWithPeerIds(transaction, peerIds: peerIds, activeChannelIds: Set(), referencedReplyMessageIds: ReferencedReplyMessageIds(), referencedGeneralMessageIds: Set(), peerIdsRequiringLocalChatState: Set(), locallyGeneratedMessageTimestamps: [:], storedStories: [:])
    }
    |> mapToSignal { state -> Signal<AccountMutableState?, NoError> in
        guard let state = state else {
            return .single(nil)
        }
        return resetChannels(accountPeerId: accountPeerId, postbox: postbox, network: network, peers: peers, state: state)
        |> map(Optional.init)
    }
    |> mapToSignal { state -> Signal<Bool, NoError> in
        guard let state = state else {
            return .single(false)
        }
        return postbox.transaction { transaction -> Bool in
            let replayed = replayer.applyReplay(AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false), policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction)
            if replayed != nil, let accountState = transaction.getState() as? AuthorizedAccountState {
                transaction.setState(accountState.withInvalidatedChannels(accountState.invalidatedChannels.filter { record in
                    return !(record.validityMarker == refusedReplayChannelResetMarker && peerIds.contains(record.peerId))
                }))
            }
            Logger.shared.log("State", "recorded channels \(peerIds.sorted()) reset inline: \(replayed != nil ? "applied" : "refused, kept for the next poll")")
            return replayed != nil
        }
    }
}
