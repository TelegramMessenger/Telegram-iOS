import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

private typealias SignalKitTimer = SwiftSignalKit.Timer

/// The Lean sync core's host on the core path (`AccountStateManager.init(…, useLeanSyncCore: true)`; the M2a plan's
/// decision 2, `docs/state-sync.md`, "The core path"). It owns the account machine (`SyncCore/Account/`) and runs it on
/// the manager's queue: every input goes to `feed`, which steps the machine once per input, in order, and performs
/// each effect it returns before the next input. So `step` calls never overlap, Lean objects stay on one thread, and
/// an input fed while effects run (a completion that arrives inline on the queue) waits for them, as an operation
/// added during `startFirstOperation` does. Timers and the barrier's subscribers live here; every other effect is an
/// executor of the Impl (SyncCoreExecutors.swift), which feeds the answer back.
///
/// The channel machine (`SyncCore/Channels/`, M3) runs beside the account's on the same inbox, as `Sync.step` routes
/// them: each numbers its own tokens, so each has its own tables of what runs. The host is the coordinator between
/// them: the channels a getDifference slice named (`askChannelResets`) are asked for as soon as the slice commits
/// (`resetAsked … true`), beside the chain's next slice (the owner, 2026-11-02: "Start after first slice"); the chain's
/// end is taken while one of them is still resetting (`channelContextPending`), and the account's context then ends
/// when the channel machine settles it (`resetsSettled` → `channelResetsEnded`).
///
/// The priority machine (`SyncCore/Priority/`, M7) runs beside them too, the app's only: every poll the account machine
/// starts (launch, `updatesTooLong`, a gap, a new session) is a catch-up, which holds `background` until the first
/// chat-list page is current (`chatListCurrent`) or the 10 s cap. While it is held the host keeps the background wants
/// it would give the history, read-state and outbox machines (`withheldHistory`, `withheldReadStates`,
/// `withheldOutbox`) and the start of a reset of a channel off the first page (`heldChannelEffects`), and gives each at
/// the release as it stands then.
///
/// Owned by `Impl` and held by nothing else: completions hold it weakly, and it holds the Impl weakly (as
/// `ChannelResetCoordinator.cycleEnded` does), so `Impl.deinit` runs while effects are in flight and tears it down.
final class SyncCoreHost {
    private enum Pending {
        case account(SyncCoreInput)
        case channel(SyncCoreChannelInput)
        case chatList(SyncCoreChatListInput)
        case history(SyncCoreHistoryInput)
        case topicList(SyncCoreTopicListInput)
        case readState(SyncCoreReadStateInput)
        case outbox(SyncCoreOutboxInput)
        case priority(SyncCorePriorityInput)
        case refs(SyncCoreRefsInput)
        case counters(SyncCoreCountersInput)
        case refresh(SyncCoreRefreshInput)
    }

    private let queue: Queue
    weak var impl: AccountStateManager.Impl?
    /// The app's core, or the notification extension's (`standalonePollDifference`), which polls only.
    let kind: SyncCorePolicyKind
    private let core: SyncCoreStateRef
    private let channels: SyncCoreChannelMachineRef
    /// The chat-list machine (`SyncCore/ChatList/`, M4): the app's only (the extension fills no chat list).
    private let chatList: SyncCoreChatListMachineRef
    /// The history machine (`SyncCore/History/`, M5): the app's only (the extension fills no history).
    private let history: SyncCoreHistoryMachineRef
    /// The topic lists' machine (`SyncCore/TopicList/`, M5c): the app's only (the extension fills no topic list).
    private let topicList: SyncCoreTopicListMachineRef
    /// The read state's machine (`SyncCore/ReadState/`, M6a): the app's only (the extension pushes no read state).
    private let readState: SyncCoreReadStateMachineRef
    /// The outbox's machine (`SyncCore/Outbox/`, M6b): the app's only (the share extension and Siri keep their loops,
    /// A5).
    private let outbox: SyncCoreOutboxMachineRef
    /// The priority machine (`SyncCore/Priority/`, M7): inert on the extension's core (decision 10).
    private let priority: SyncCorePriorityMachineRef
    /// The reference follow-ups' machine (`SyncCore/Refs/`, M7b): the app's only (the extension resolves inline, A6).
    private let refs: SyncCoreRefsMachineRef
    /// The unread counters' machine (`SyncCore/Counters/`, unread counters plan 3): the app's only (the extension shows no
    /// counter, jumps nowhere and reads nothing all).
    private let counters: SyncCoreCountersMachineRef
    private var countersInFlight: [UInt64: MetaDisposable] = [:]
    private var countersTimers: [UInt64: SignalKitTimer] = [:]
    /// The counter keys on screen by context (`showMessageCounters`), and the confirmed bit last fed for each.
    private var shownCounterKeys: [Int: Set<MessageCounterKey>] = [:]
    private var toldCounterStats: [MessageCounterKey: Bool] = [:]
    private let counterStatsDisposable = MetaDisposable()
    /// The jumps waiting for their key's fill to end (`fillMessageCounter`).
    private var counterFillWaiters: [MessageCounterKey: [() -> Void]] = [:]
    /// The fills of a key that raced in a row (`counterFillRaced`, forgotten when a fill of it ends): its next fill goes
    /// out `messageCounterRaceBackoff` of it later (`syncCoreCountersSend`). The machine wants it again at once; the
    /// network may answer any request that much later, so the machine's guarantees hold.
    private var counterFillRaces: [MessageCounterKey: Int] = [:]
    /// A forum's topic confirmations that have not ended, by the token of their request and then of their commit (its
    /// keys, which are its request's, carry it over: no two running requests share a key), and the chat confirmations
    /// held while a peer of theirs has one (`performCounters`): a topic's answer stores its top message, which inside the
    /// chat key's hole would unconfirm a chat key confirmed just before, as on the old path (`MessageCounterConfirmations`
    /// asks topics first).
    private var counterTopicConfirms: [UInt64: (peerId: PeerId, keys: Set<MessageCounterKey>)] = [:]
    private var heldCounterConfirms: [(token: SyncCoreToken, request: SyncCoreCountersRequest)] = []
    /// The read-alls the logs hold, by key (`showStoredReadAlls`), and the one each running read-all request covers (read
    /// in the transaction it went out from, for its commit).
    private var storedReadAlls: [MessageCounterKey: MessageCounterStoredReadAll] = [:]
    private var counterReadAllsSent: [MessageCounterKey: MessageCounterStoredReadAll] = [:]
    private var refsInFlight: [UInt64: MetaDisposable] = [:]
    private var refsTimers: [UInt64: SignalKitTimer] = [:]
    /// The refresh machine (`SyncCore/Refresh/`, launch sync time Part 4): the main app's pull syncs, launched once the
    /// account hands over what their executors need (`enableRefresh`, from `AccountTaskManager`): a core without it (the
    /// extension's, a supplementary account's, a test's that does not ask) runs none.
    private let refresh: SyncCoreRefreshMachineRef
    private var refreshEnabled = false
    private var refreshLaunched = false
    private var refreshInFlight: [UInt64: MetaDisposable] = [:]
    /// What a refresh still runs after its outcome (an entry's downloads), by its token: removed when it ends, disposed
    /// by `tearDown()`. Not in flight: the machine's slot is free and the host settled without it.
    private var refreshTails: [UInt64: MetaDisposable] = [:]
    /// Each timer with its wall-clock deadline and its length: at the foreground one that passed fires, the others run
    /// on to their deadline.
    private var refreshTimers: [UInt64: (timer: SignalKitTimer, deadline: Double, seconds: Double)] = [:]
    /// The leases that passed while the network was not connected, with their length: armed again, whole, at the
    /// connection (`refreshTimerFired`).
    private var parkedLeases: [UInt64: Double] = [:]
    /// Held from the foreground until the resume's catch-up releases (the priority machine's release) or the cap passes
    /// without one: what came due while the app was away waits for the resume's poll, as the launch's does.
    private var resumeHold = false
    private var resumeHoldTimer: SignalKitTimer?
    /// Tests scale the machine's periods and backoffs (`priorityCapMillis` likewise).
    static var refreshTimeScale: Double = 1.0
    /// The wall clock refresh timers keep their deadlines in (tests move it).
    static var refreshClock: () -> Double = { CFAbsoluteTimeGetCurrent() }
    /// The persisted follow-ups as last read (`pendingSyncReferences`, `pendingForumThreadInfos`), each with its key and
    /// the generation it was fed at; each key's latest generation.
    private var refsWork: [SyncCoreRefsIdentity: (slot: SyncCoreRefsSlot, gen: UInt64, work: SyncCoreRefsWork)] = [:]
    private var refsGen: [SyncCoreRefsSlot: UInt64] = [:]
    /// Kept while `background` is held: the keys of refs-class wants, given at the release.
    private var withheldRefs = Set<SyncCoreRefsSlot>()
    private let refsDisposable = MetaDisposable()
    /// The skeletons of sources waiting for a reference (the bubbles read them), shared with the manager.
    let refsSkeletons: SyncCoreRefsSkeletons
    /// The last 4096 inputs and their effects, structure only (`SyncCoreRecorder`), for a bug report.
    let recorder: SyncCoreRecorder

    private var inbox: [Pending] = []
    private var isDraining = false
    private var isTornDown = false
    /// The first `reset()` has run. Before it nothing is pushed (decision 9): the launch's poll covers it, as for
    /// `addUpdates` before it (Q8).
    private(set) var isLaunched = false
    /// The machines other than the account's and the priority machine run from the first stored state the host learns
    /// of (M8a): the poll's read finding one, a reset's result, or the read below. Before it, as in the model's world,
    /// they do not run: a first launch sends nothing but getState and its reset's page. Their inputs wait in
    /// `beforeStart`, in order (a view's want, a user's outbox change and a watch are kept, never dropped); a channel
    /// push is dropped, as one before a launch is, and the getDifference after the first state names the channels that
    /// moved. The extension's core starts with them: it never installs a state.
    private(set) var othersStarted: Bool
    private var beforeStart: [Pending] = []
    /// The first input kept for them reads whether a state is stored (`syncCoreReadStoredStateForStart`): a core that
    /// is never launched (a supplementary account's, or one the app drops as a duplicate) never reads its poll inputs,
    /// and starts them from that read.
    private var startReadAsked = false

    /// What an effect started and still runs (a read, a request, a commit, the barrier's probe), by the token its
    /// answer carries: removed when that answer is fed, disposed by `tearDown()`.
    private var inFlight: [UInt64: MetaDisposable] = [:]
    private var timers: [UInt64: SignalKitTimer] = [:]
    /// The channel machine's, by its own tokens.
    private var channelInFlight: [UInt64: MetaDisposable] = [:]
    private var channelTimers: [UInt64: SignalKitTimer] = [:]
    /// The chat-list machine's, by its own tokens.
    private var chatListInFlight: [UInt64: MetaDisposable] = [:]
    private var chatListTimers: [UInt64: SignalKitTimer] = [:]
    /// The chat-list holes the views show (`ManagedChatListHoles`' entries), by the key the machine knows them by.
    private(set) var shownChatListHoles: [SyncCoreChatListHoleKey: ChatListHolesEntry] = [:]
    private var topicListInFlight: [UInt64: MetaDisposable] = [:]
    private var topicListTimers: [UInt64: SignalKitTimer] = [:]
    /// The topic-list holes the views show (`managedForumTopicListHoles`' entries), by the key the machine knows them by.
    private(set) var shownTopicListHoles: [SyncCoreTopicListHoleKey: ForumTopicListHolesEntry] = [:]
    private var readStateInFlight: [UInt64: MetaDisposable] = [:]
    private var readStateTimers: [UInt64: SignalKitTimer] = [:]
    /// The read-state operations the store holds, by slot, as last fed (`managedSynchronizePeerReadStates`: the chats';
    /// `managedThreadReadPushes`: the threads'): only a changed one is fed again.
    private var storedReadStates: [SyncCoreReadStateSlot: SyncCoreReadStateStored] = [:]
    private var outboxInFlight: [UInt64: MetaDisposable] = [:]
    private var outboxTimers: [UInt64: SignalKitTimer] = [:]
    /// The loops running on the core path, each with its request code (`syncCoreOutboxLoop`).
    private var outboxRunners: [SyncCoreOutboxTag: SyncCoreOutboxRunner] = [:]
    /// Each tag's stored entries as last fed, by slot: an entry new here is `added`, a slot gone `removed`.
    private var shownOutbox: [SyncCoreOutboxTag: [SyncCoreOutboxLogSlot: Set<Int32>]] = [:]
    /// The entries this host's commits remove: a slot that goes because of them is not `removed`.
    private var outboxCommitRemovals: [SyncCoreOutboxLogSlot: Set<Int32>] = [:]
    /// The host's record of each answer, by its request's token, until the commit that names it (ruling 2).
    private var outboxRecords: [UInt64: SyncCoreOutboxRecord] = [:]
    /// The pre-send delay each slot waits on, by its timer's token (the app log's flush fires it early).
    private var outboxDelayTimers: [SyncCoreOutboxLogSlot: UInt64] = [:]
    /// The outbox input whose effects are being performed (a `startTimer` while an entry is added is its delay).
    private var outboxStepInput: SyncCoreOutboxInput?
    /// The history machine's, by its own tokens.
    private var historyInFlight: [UInt64: MetaDisposable] = [:]
    private var historyTimers: [UInt64: SignalKitTimer] = [:]
    /// The history holes the views show (`ManagedMessageHistoryHoles`' entries), by the entry the machine knows them by.
    private var shownHistoryEntries: [SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry] = [:]
    /// The entries the views show now, kept for a show that waits for its users' forum flags.
    private var latestHistoryEntries = Set<MessageHistoryHolesViewEntry>()
    /// The preloader's holes (`ChatHistoryPreloadManager`, its first three, count 60), by the machine's entry, and as
    /// it last gave them.
    private var shownPreloadEntries: [SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry] = [:]
    private var latestPreloadEntries: [MessageHistoryHolesViewEntry] = []
    /// The open threads' holes (`ReplyThreadHistoryContext`: each its first hole of its peer and thread, H-f), by the
    /// context, and by the machine's entry.
    private var shownThreadEntries: [SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry] = [:]
    private var latestThreadEntries: [Int: MessageHistoryHolesViewEntry] = [:]
    /// Entries a source stopped showing, by when their unwant is due: an entry shown again before then is never
    /// unwanted (`historyUnwantGrace`). Until then the entry stays in the source's shown entries, so its fill can still
    /// be sent and its end reported.
    private var pendingViewUnwants: [SyncCoreHistoryEntryKey: Double] = [:]
    private var pendingPreloadUnwants: [SyncCoreHistoryEntryKey: Double] = [:]
    private var pendingThreadUnwants: [SyncCoreHistoryEntryKey: Double] = [:]
    /// The channel views' revalidation batches (`HistoryViewStateValidationContexts` on the core path, M5b), by view and
    /// by the entry the machine knows them by: views showing the same batch share its want and its fill (V-6).
    private var latestValidations: [Int32: [SyncCoreHistoryValidation]] = [:]
    /// The awaited fills (M5b): the thread opener's (decision 2) and the shared-media list's (decision 4), by the entry
    /// the machine knows them by, with their source and who waits for each, given the fill's result once it commits (nil
    /// when it ends for good).
    private var shownOpenerEntries: [SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry] = [:]
    private var awaitedSources: [SyncCoreHistoryEntryKey: SyncCoreHistorySource] = [:]
    private var openerWaiters: [SyncCoreHistoryEntryKey: [(FetchMessageHistoryHoleResult?) -> Void]] = [:]
    private var shownValidations: [SyncCoreHistoryEntryKey: SyncCoreHistoryValidation] = [:]
    private var pendingValidationUnwants: [SyncCoreHistoryEntryKey: Double] = [:]
    private var historyUnwantTimer: SignalKitTimer?
    /// The spaces of the holes seen in this session, with their namespace: a key's space is its index here.
    private var historySpaces: [SyncCoreHistorySpace] = []
    /// Whether each user read so far is a bot with a forum (its history never reconciles).
    private var historyUserForums: [PeerId: Bool] = [:]
    private var historyUserForumsReading = Set<PeerId>()
    /// Called when a fill of the entry ends (its commit, applied, stale or guarded, or a definite failure, or a request
    /// that cannot be built): `Tests/StateSync`' truth sessions.
    private var historyCommitWaiters: [(entry: MessageHistoryHolesViewEntry, f: () -> Void)] = []
    /// The entry each history effect in flight was for, by its token: a definite failure ends that entry's fill.
    private var historyTokenEntries: [UInt64: SyncCoreHistoryEntryKey] = [:]
    /// Where the history fills register what their messages reference (the views draw it as loading).
    private(set) var historyPendingReferences: PendingMessageReferences?
    /// The owed channels (`invalidatedChannels`) already asked for in this core's life: a record another process wrote
    /// (an earlier launch, the extension, the old path) is reset once; a failed reset is retried by the machine itself.
    private var askedOwedChannels = Set<Int64>()
    /// Store reads that end in channel inputs (a push's channel part, polls a commit asked for, the owed resets).
    private var channelReads = 0
    /// Called once the channel machine has nothing running, queued or read (`channelWorkSettled`): `Tests/StateSync`.
    private var channelSettledWaiters: [(includingTimers: Bool, f: () -> Void)] = []
    /// The signals of custom operations the machine has queued, by the id its `runCustom` names.
    private var customOperations: [UInt64: Signal<Void, NoError>] = [:]
    /// `pollStateUpdateCompletion`'s subscribers, by the id its barriers name.
    private var barrierSubscribers: [UInt64: ([MessageId]) -> Void] = [:]
    private let foregroundDisposable = MetaDisposable()
    /// The account's network is connected (`Network.connectionStatus` updating or online). The priority cap's timer
    /// starts at the first connection after its hold began (launch sync time, Part 3): offline, what the hold keeps
    /// could not go anyway, and a release then would only queue it all behind the poll.
    private let connectedDisposable = MetaDisposable()
    private var isNetworkConnected = false
    private var deferredCapTimer: (n: UInt64, millis: UInt64)?
    private var lastForeground: Bool?
    /// The extension's polls waiting for the cycle to end.
    private var pollCompletions: [() -> Void] = []

    /// The priority machine's hold of `background` (its `hold` / `release` effects) and its phase (its `status`). The
    /// app's core holds from its first launch (`launch`), before the launch's chain begins (the machine's own hold, with
    /// its cap's timer); a core that is never launched holds nothing else (the owner: "Agree with your guard").
    private(set) var priorityHeld = false
    /// Whether the host keeps what the hold keeps (an outbox pull or an entry of a tag held whole, a read-state
    /// validation): while the priority machine holds, and before the main app's first launch, which holds from its start
    /// (a feed started before it, or the stored-state read starting the machines first, would otherwise send them during
    /// the launch's catch-up; launch sync time, Parts 4c and 4d). A core never launched keeps them withheld.
    private var backgroundHeld: Bool {
        return self.priorityHeld || (self.kind == .mainApp && !self.isLaunched)
    }
    private(set) var priorityPhase: SyncCorePriorityStatus = .catchingUp
    /// The first page's channels: the store's page as last read (`priorityFirstPageRead`) ranked together with the
    /// channels the current catch-up named too long (`syncCoreRankedFirstPage`), and whether it was read.
    private var firstPageChannels: [UInt64] = []
    private var storePageEntries: [SyncCoreFirstPageEntry] = []
    /// The channels the current catch-up's differences named too long (`updateChannelTooLong`), and the top each update
    /// carried (`last_msg_id`, `last_msg_date`; the owner, 2026-11-03: "use the new updateChannelTooLong with the
    /// additional fields"). A named channel is on the first page when its top ranks among the store's first 20 (its
    /// reset not held, `chatListCurrent` waiting for it), otherwise background; one whose update carried no top counts
    /// as on the page (M7a's stopgap, the owner, 2026-11-02: "For now we should play it safe"). In memory only: the
    /// message is not stored before the reset. Resets owed from earlier launches stay background.
    private var chainNamedChannels: [UInt64] = []
    private var chainNamedTops: [UInt64: SyncCoreChannelTop] = [:]
    private var firstPageKnown = false
    /// The first page's channels with work as the priority machine was last told.
    private var lastPending: [UInt64] = []
    /// Counts the chains started: a chain's end, fed after the first page is read again, is dropped when a newer chain
    /// started meanwhile (its `committed` would be the newer chain's).
    private var chainGeneration = 0
    /// A chain runs: from its first poll's read until its end (`endChain`). Its difference slices and the poll after
    /// an account reset read again inside it and start no new catch-up, so the cap counts from the chain's start.
    private var inChain = false
    /// What may start the next chain, for the launch timeline (`syncCoreChainCause`); taken when a chain starts.
    private var pendingChainCause: LaunchSyncChainCause?
    /// Kept while `background` is held: the start of a reset of a channel off the first page; the history machine's
    /// background wants (preload, revalidation), the read-state validations and the background outbox tags' entries,
    /// each given at the release as it stands then.
    private var heldChannelEffects: [SyncCoreChannelEffect] = []
    /// By source and entry: a view's, a thread's or an opener's unwant of the same entry is not a held want's.
    private var withheldHistory: [(key: SyncCoreHistoryEntryKey, source: SyncCoreHistorySource)] = []
    private var withheldReadStates = Set<SyncCoreReadStateSlot>()
    private var withheldOutbox: [(entry: SyncCoreOutboxEntry, pull: Bool)] = []
    /// The account machine's status (`catchingUp` until its `idle`), the one `isUpdating` follows: catching up from the
    /// start, as `isUpdating` is until the first `idle` (a launch's chain emits no `catchingUp` of its own).
    private var accountCatchingUp = true
    /// Entries of the tags whose runner waits for the account to be idle (`syncCoreOutboxTagWaitsForIdle`), kept here
    /// rather than in one of the machine's slots while it catches up (launch sync time, Part 4c's final review: after a
    /// release before the idle, the cap's or a first page settled while channels off it reset), given at its idle.
    private var outboxWaitingForIdle: [(entry: SyncCoreOutboxEntry, pull: Bool)] = []
    private var priorityTimers: [UInt64: SignalKitTimer] = [:]
    /// Holds the cap's timer released: `Tests/StateSync`.
    private(set) var priorityCapReleases = 0
    /// The priority machine's cap (M7 decision 7): a hold ends 10 s after the chain that began it. The tests shorten it.
    static var priorityCapMillis: UInt64 = 10000
    /// The app's core stores first (M7b). The truth timeline's "before" measure turns it off: every commit then resolves
    /// what it references first, as before M7b (C10 included).
    static var storesFirst = true

    /// How the app's or the extension's commits treat what their messages reference.
    var referencePolicy: SyncReferencePolicy {
        if self.kind != .mainApp {
            return .inlineOnce
        }
        return SyncCoreHost.storesFirst ? .storeFirst : .inline
    }

    /// The pts the chain's last difference wrote, for the chain end's log line.
    var chainEndPts: Int32?
    /// The running reset's place in its row (`waitBeforeReset n`), for the reset's log line.
    var resetCount = 0
    /// The first launch's batches' pages (M8b), by the batch's token: what `firstLaunchCommit` writes with the batch's
    /// state. Dropped once committed, when the next batch is sent, and at teardown.
    var firstLaunchPages: [UInt64: SyncCoreFirstLaunchPage] = [:]
    /// The main app's running getDifference (launch sync time, Part 2): its token and request id, from when the request
    /// is handed to the network until its answer or failure is fed. A session reset whose list of valid requests holds
    /// it is pushed as `.coveredReset` (`syncCoreGroups`): that poll's answer comes from the new session and covers what
    /// the reset could have lost.
    var runningPoll: (token: SyncCoreToken, id: NetworkRequestId)?

    init(queue: Queue, gapWaitTimeout: Double, kind: SyncCorePolicyKind = .mainApp, refsSkeletons: SyncCoreRefsSkeletons = SyncCoreRefsSkeletons()) {
        self.queue = queue
        self.refsSkeletons = refsSkeletons
        self.kind = kind
        self.othersStarted = kind != .mainApp
        let policy = SyncCorePolicy(gapWaitMillis: UInt64((gapWaitTimeout * 1000.0).rounded()), kind: kind)
        self.core = syncCoreInitial(policy: policy)
        let channelLimit: UInt64
        #if DEBUG
        channelLimit = 2
        #else
        channelLimit = 100
        #endif
        self.channels = syncCoreChannelInitial(policy: SyncCoreChannelPolicy(limit: channelLimit,
            kind: kind == .notificationExtension ? .notificationExtension : .mainApp))
        self.chatList = syncCoreChatListInitial()
        self.history = syncCoreHistoryInitial()
        self.topicList = syncCoreTopicListInitial()
        self.readState = syncCoreReadStateInitial()
        self.outbox = syncCoreOutboxInitial()
        self.priority = syncCorePriorityInitial(isExtension: kind == .notificationExtension, capMillis: SyncCoreHost.priorityCapMillis)
        self.refs = syncCoreRefsInitial()
        self.counters = syncCoreCountersInitial()
        self.refresh = syncCoreRefreshInitial()
        self.recorder = SyncCoreRecorder(policy: policy)
        LeanSyncCore.logStartup()
    }

    /// `reset()`: a poll replaces the queue (`replaceOperations`), as on the old path. The first one also starts
    /// watching the foreground (`foregroundChanged`).
    /// The first also resets the channels the store still owes a reset (`invalidatedChannels`, from an earlier launch
    /// or the old path), outside any context, as the world's launch does.
    func launch(foreground: Signal<Bool, NoError>, connected: Signal<Bool, NoError> = .single(true)) {
        assert(self.queue.isCurrent())
        let isFirst = !self.isLaunched
        if isFirst {
            self.isLaunched = true
            if self.kind == .mainApp {
                self.priorityHeld = true
            }
            self.connectedDisposable.set((connected
            |> distinctUntilChanged
            |> deliverOn(self.queue)).start(next: { [weak self] value in
                self?.networkConnectedChanged(value)
            }))
            self.foregroundDisposable.set((foreground
            |> distinctUntilChanged
            |> deliverOn(self.queue)).start(next: { [weak self] value in
                self?.foregroundChanged(value)
            }))
        }
        self.feed(.launched)
        if isFirst {
            self.impl?.syncCoreReadOwedChannelResets(self)
            if self.kind == .mainApp {
                self.impl?.syncCoreWatchRefs(self, disposable: self.refsDisposable)
            }
            self.launchRefreshIfReady()
        }
    }

    /// The account handed over what the refresh machine's executors need: it launches with the core (now, if the core
    /// already launched).
    func enableRefresh() {
        assert(self.queue.isCurrent())
        self.refreshEnabled = true
        self.launchRefreshIfReady()
    }

    /// Launched once, with the hold as it stands: its input waits in `beforeStart` until the others start, as every
    /// machine's but the account's does.
    private func launchRefreshIfReady() {
        if self.refreshEnabled && self.isLaunched && !self.refreshLaunched && self.kind == .mainApp && !self.isTornDown {
            self.refreshLaunched = true
            self.feedRefresh(.launched(held: self.priorityHeld || self.resumeHold))
        }
    }

    /// The first stored state the host learns of (M8a): the other machines start, each input kept for them going to its
    /// machine in the order it came (`beforeStart`). An install with a stored state starts them at the launch's read.
    /// After a reset's write, which rebuilt the chat list, `storedChatListHoles` are the holes the store has: a kept want
    /// of a hole the write removed is not given (the model's chat-list machine starts with no want at that write, and a
    /// want the store no longer has is unwanted), so its page is not asked; the views want their new holes as they show
    /// them.
    func startOthers(storedChatListHoles: Set<SyncCoreChatListHoleKey>? = nil) {
        assert(self.queue.isCurrent())
        if self.othersStarted || self.isTornDown {
            return
        }
        self.othersStarted = true
        let kept = self.beforeStart
        self.beforeStart.removeAll()
        Logger.shared.log("State", "SyncCoreHost: a state is stored; the other machines start with \(kept.count) kept inputs")
        for pending in kept {
            if self.isTornDown {
                break
            }
            if let storedChatListHoles, case let .chatList(.wanted(hole)) = pending, !storedChatListHoles.contains(SyncCoreChatListHoleKey(hole)) {
                continue
            }
            self.enqueue(pending)
        }
    }

    private func keepBeforeStart(_ pending: Pending) {
        self.beforeStart.append(pending)
        if !self.startReadAsked {
            self.startReadAsked = true
            self.impl?.syncCoreReadStoredStateForStart(self)
        }
    }

    /// A difference commit's channels on the extension's core: reset at once, outside any context (the extension's
    /// machine emits no `endChain`); its poll waits for them (`syncCoreStandalonePoll`).
    func resetChannelsNow(_ channelIds: [Int64]) {
        assert(self.queue.isCurrent())
        if !channelIds.isEmpty {
            self.feedChannel(.resetAsked(channels: channelIds.map(SyncCoreChannelId.init), fromAccount: false))
        }
    }

    /// The extension's poll (`standalonePollDifference`): a poll replaces the queue, and `completion` runs when the
    /// cycle ends (`status idle`): after the last difference is written, a slice's rest included, after
    /// differenceTooLong, or at once without an inner state.
    func poll(completion: @escaping () -> Void) {
        assert(self.queue.isCurrent())
        self.pollCompletions.append(completion)
        self.feed(.launched)
    }

    /// The poll `token` sent has its answer or failure: a later reset no longer counts on it (`runningPoll`).
    func pollFinished(_ token: SyncCoreToken) {
        assert(self.queue.isCurrent())
        if let runningPoll = self.runningPoll, runningPoll.token.n == token.n {
            self.runningPoll = nil
        }
    }

    /// The account machine takes the push's account part at once; its channel part goes to the channel machine once
    /// the store has said what each channel holds (`syncCoreClassifyChannelPush`), in push order.
    func pushed(_ groups: [UpdateGroup]) {
        assert(self.queue.isCurrent())
        if !self.isLaunched {
            return
        }
        let source = SyncCoreGroupsBox(groups: groups)
        self.feed(.pushed(groups: syncCoreGroups(groups, runningPoll: self.runningPoll?.id), source: source))
        self.impl?.syncCoreClassifyChannelPush(self, source: source)
        if self.refreshLaunched && groups.contains(where: { group in
            if case .reset = group {
                return true
            } else {
                return false
            }
        }) {
            // A session reset, covered or not: a change push without a pts may have been lost with the session.
            self.feedRefresh(.sessionReset)
        }
        self.refreshTriggered(by: groups.flatMap { $0.updates })
    }

    /// Channels the store owes a reset that another process recorded: each is asked for once, outside any context.
    func askOwedChannelResets(_ channelIds: [Int64]) {
        assert(self.queue.isCurrent())
        let fresh = channelIds.filter { self.askedOwedChannels.insert($0).inserted }
        if !fresh.isEmpty {
            self.feedChannel(.resetAsked(channels: fresh.map(SyncCoreChannelId.init), fromAccount: false))
        }
    }

    /// A getDifference commit named these channels for a reset: the channel machine's context takes them at once
    /// (`resetAsked … true`), beside the chain's next slice. Ranked into the first page by the tops their updates carried
    /// (`tops`) first, so that the resets of those on it are not held.
    func askChannelResets(_ channelIds: [Int64], tops: [Int64: SyncCoreChannelTop] = [:]) {
        assert(self.queue.isCurrent())
        if self.kind == .mainApp {
            var changed = false
            for channelId in channelIds {
                let id = UInt64(bitPattern: channelId)
                if !self.chainNamedChannels.contains(id) {
                    self.chainNamedChannels.append(id)
                    changed = true
                }
                if let top = tops[channelId], self.chainNamedTops[id] != top {
                    self.chainNamedTops[id] = top
                    changed = true
                }
            }
            if changed {
                self.updateFirstPageChannels()
            }
        }
        var asked: [Int64] = []
        for channelId in channelIds where !asked.contains(channelId) {
            asked.append(channelId)
        }
        if !asked.isEmpty {
            self.feedChannel(.resetAsked(channels: asked.map(SyncCoreChannelId.init), fromAccount: true))
        }
    }

    /// `endChain`: whether the channel machine's context still waits for a reset the chain's slices started; then the
    /// account waits for it to settle, else the chain ends at once.
    func chainEndTaken() -> Bool {
        assert(self.queue.isCurrent())
        return syncCoreChannelContextPending(channels: self.channels)
    }

    func addCustom(id: Int32, signal: Signal<Void, NoError>) {
        assert(self.queue.isCurrent())
        let key = UInt64(UInt32(bitPattern: id))
        self.customOperations[key] = signal
        self.feed(.customAdded(id: key))
    }

    func addBarrierSubscriber(id: Int32, _ f: @escaping ([MessageId]) -> Void) {
        assert(self.queue.isCurrent())
        let key = UInt64(UInt32(bitPattern: id))
        self.barrierSubscribers[key] = f
        self.feed(.barrierAdded(subscriber: key))
    }

    func removeBarrierSubscriber(id: Int32) {
        assert(self.queue.isCurrent())
        let key = UInt64(UInt32(bitPattern: id))
        if self.barrierSubscribers.removeValue(forKey: key) != nil {
            self.feed(.barrierRemoved(subscriber: key))
        }
    }

    func addPrebuilt(_ finalState: AccountFinalState, completion: @escaping () -> Void) {
        assert(self.queue.isCurrent())
        self.feed(.prebuiltAdded(finalState: SyncCorePrebuiltBox(finalState: finalState, completion: completion)))
    }

    /// The coordinator's `cycleEnded`: nil for no events, as `finishPollCycle` queues none for an empty union.
    func channelResetsEnded(events: AccountFinalStateEvents?) {
        assert(self.queue.isCurrent())
        let box: SyncCoreEventsBox?
        if let events = events, !events.isEmpty {
            box = SyncCoreEventsBox(events: events)
        } else {
            box = nil
        }
        self.feed(.channelResetsEnded(events: box))
    }

    /// The app came to the foreground (`applicationInForeground` from false to true, for every account the app runs;
    /// the first value only sets the baseline): the notification extension may have advanced the stored state
    /// meanwhile, so it is read and the machine's projection follows it (decision 4), and the next push is sequenced
    /// against what the store holds.
    private func foregroundChanged(_ value: Bool) {
        let previous = self.lastForeground
        self.lastForeground = value
        if previous == false && value {
            self.impl?.syncCoreReadStoredState(self)
            if self.kind == .mainApp {
                // What the extension left while the app was away (A6): its writes reach no view of this process.
                self.impl?.syncCoreRereadRefs(self)
            }
            // A refresh period that passed in wall-clock time while the app was away (the timers count uptime): due
            // now, held until the resume's catch-up releases (or the cap passes without one), then paced by the cap of
            // four in flight.
            if self.refreshLaunched {
                self.resumeHold = true
                self.resumeHoldTimer?.invalidate()
                let timer = SignalKitTimer(timeout: Double(SyncCoreHost.priorityCapMillis) / 1000.0, repeat: false, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.resumeHoldTimer = nil
                    self.resumeHold = false
                    self.feedRefreshHold()
                }, queue: self.queue)
                self.resumeHoldTimer = timer
                timer.start()
                self.feedRefreshHold()
            }
            let now = SyncCoreHost.refreshClock()
            for (n, entry) in self.refreshTimers.sorted(by: { $0.key < $1.key }) {
                entry.timer.invalidate()
                self.refreshTimers.removeValue(forKey: n)
                if entry.deadline <= now {
                    self.refreshTimerFired(n, seconds: entry.seconds)
                } else {
                    // An uptime timer does not count the time the device slept: what is left runs to the wall-clock
                    // deadline, or a period could stretch toward twice its length.
                    self.armRefreshTimer(n, after: entry.deadline - now, length: entry.seconds)
                }
            }
        }
    }

    /// A disposable for what an effect starts, held until its token's answer is fed or the host is torn down. Made
    /// before the work starts, so an answer that arrives inline removes it.
    func inFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.inFlight[token.n] = disposable
        return disposable
    }

    /// The same for an effect of the channel machine, by its token.
    func channelInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.channelInFlight[token.n] = disposable
        return disposable
    }

    /// The same for an effect of the chat-list machine, by its token.
    func chatListInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.chatListInFlight[token.n] = disposable
        return disposable
    }

    /// The holes the views show now (`ManagedChatListHoles`, the core path): the new ones are wanted, the gone ones
    /// unwanted.
    func showChatListHoles(_ entries: [ChatListHolesEntry]) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        var shown: [SyncCoreChatListHoleKey: ChatListHolesEntry] = [:]
        for entry in entries {
            shown[SyncCoreChatListHoleKey(entry)] = entry
        }
        let previous = self.shownChatListHoles
        self.shownChatListHoles = shown
        for (key, _) in previous where shown[key] == nil {
            self.feedChatList(.unwanted(hole: key.hole))
        }
        for (key, _) in shown where previous[key] == nil {
            self.feedChatList(.wanted(hole: key.hole))
        }
    }

    /// A hole whose page wrote nothing (its answer was too old to store) is wanted again while a view shows it: the
    /// machine forgot it at the commit.
    func wantChatListHoleAgain(_ hole: SyncCoreChatListHole) {
        assert(self.queue.isCurrent())
        if self.shownChatListHoles[SyncCoreChatListHoleKey(hole)] != nil {
            self.feedChatList(.wanted(hole: hole))
        }
    }

    /// The same for an effect of the topic lists' machine, by its token.
    func topicListInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.topicListInFlight[token.n] = disposable
        return disposable
    }

    /// The topic-list holes the views show now (`managedForumTopicListHoles`, the core path): the new ones are wanted,
    /// the gone ones unwanted.
    func showTopicListHoles(_ entries: [ForumTopicListHolesEntry]) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        var shown: [SyncCoreTopicListHoleKey: ForumTopicListHolesEntry] = [:]
        for entry in entries {
            shown[SyncCoreTopicListHoleKey(entry)] = entry
        }
        let previous = self.shownTopicListHoles
        self.shownTopicListHoles = shown
        for (key, _) in previous where shown[key] == nil {
            self.feedTopicList(.unwanted(hole: key.hole))
        }
        for (key, _) in shown where previous[key] == nil {
            self.feedTopicList(.wanted(hole: key.hole))
        }
    }

    /// A topic-list hole whose page wrote nothing (sent before an account reset, or too old to store) is wanted again
    /// while a view shows it: the machine forgot it at the commit.
    func wantTopicListHoleAgain(_ hole: SyncCoreTopicListHole) {
        assert(self.queue.isCurrent())
        if self.shownTopicListHoles[SyncCoreTopicListHoleKey(hole)] != nil {
            self.feedTopicList(.wanted(hole: hole))
        }
    }

    /// The same for an effect of the read state's machine, by its token.
    func readStateInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.readStateInFlight[token.n] = disposable
        return disposable
    }

    /// The read-state operations the store holds now, the chats' (`threads` false: Postbox's synchronize-read-state
    /// table) or the threads' (`PendingThreadReads`): each new or changed one is fed (a push as `changed`, a validation
    /// as `validate`); the machine merges it into what it has.
    func showReadStates(_ stored: [SyncCoreReadStateSlot: SyncCoreReadStateStored], threads: Bool) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        var updated = self.storedReadStates.filter { ($0.key.threadId != nil) != threads }
        for (slot, value) in stored {
            updated[slot] = value
            if self.storedReadStates[slot] != value {
                self.feedStoredReadState(slot, value)
            }
        }
        self.storedReadStates = updated
    }

    /// A read-state commit ended: the slot's stored operation is fed again on its next change; a superseded commit's
    /// (`stored`, read in the commit's transaction: a newer mark, or what an account reset left), and the validation a
    /// push queued to sync after it leaves, at once.
    func readStateCommitEnded(_ slot: SyncCoreReadStateSlot, stored: SyncCoreReadStateStored?) {
        assert(self.queue.isCurrent())
        self.storedReadStates.removeValue(forKey: slot)
        if let stored {
            self.storedReadStates[slot] = stored
            self.feedStoredReadState(slot, stored)
        }
    }

    private func feedStoredReadState(_ slot: SyncCoreReadStateSlot, _ stored: SyncCoreReadStateStored) {
        if !stored.push && self.backgroundHeld {
            // A validation is background (M7 decision 6): kept, and given at the release as the store holds it then.
            self.withheldReadStates.insert(slot)
            return
        }
        if stored.push {
            self.feedReadState(.changed(key: slot.key, mark: stored.mark))
        } else {
            self.feedReadState(.validate(key: slot.key, mark: stored.mark))
        }
    }

    /// The same for an effect of the outbox's machine, by its token.
    func outboxInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.outboxInFlight[token.n] = disposable
        return disposable
    }

    /// An answer's record, kept for the commit that names its request (ruling 2).
    func recordOutboxAnswer(_ token: SyncCoreToken, _ record: SyncCoreOutboxRecord) {
        assert(self.queue.isCurrent())
        self.outboxRecords[token.n] = record
    }

    /// A loop's log as it stands (`syncCoreOutboxLoop`, main app only): its runner is registered, each entry new since
    /// the last state is `added` (in the log's order), each slot that has no entry left is `removed` unless this host's
    /// commits removed them (an adder coalescing an entry away adds its successor in the same state, which the machine
    /// folds into the slot's want, cancelling a running request where the tag says). `flush`: a delayed slot of the tag
    /// goes now (the app log at 50 entries, or a `.sync`).
    func showOutboxEntries(tag: SyncCoreOutboxTag, entries: [SyncCoreOutboxStoredEntry], flush: Bool, runner: SyncCoreOutboxRunner) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp || self.isTornDown {
            return
        }
        self.outboxRunners[tag] = runner
        let previous = self.shownOutbox[tag] ?? [:]
        var current: [SyncCoreOutboxLogSlot: Set<Int32>] = [:]
        for entry in entries {
            current[entry.slot, default: Set()].insert(entry.tagLocalIndex)
        }
        self.shownOutbox[tag] = current
        for (slot, indices) in previous where current[slot] == nil {
            let removedByCommits = self.outboxCommitRemovals[slot] ?? Set()
            if !indices.isSubset(of: removedByCommits) {
                self.feedOutbox(.removed(slot: slot.lean))
            }
        }
        for (slot, removed) in self.outboxCommitRemovals where slot.tag == tag {
            let left = removed.intersection(current[slot] ?? Set())
            self.outboxCommitRemovals[slot] = left.isEmpty ? nil : left
        }
        for entry in entries {
            if previous[entry.slot]?.contains(entry.tagLocalIndex) == true {
                continue
            }
            let index = UInt64(max(0, entry.tagLocalIndex))
            self.feedOutbox(.added(entry: SyncCoreOutboxEntry(slot: entry.slot.lean, first: index, last: index), pull: entry.pull))
        }
        if flush {
            for slot in current.keys {
                if let n = self.outboxDelayTimers.removeValue(forKey: slot), let timer = self.outboxTimers.removeValue(forKey: n) {
                    timer.invalidate()
                    self.feedOutbox(.timerFired(token: SyncCoreToken(n: n)))
                }
            }
        }
    }

    /// A loop stopped (its manager disposed): its slots are `removed` (their requests cancelled, as the old path's
    /// disposal cancels its runs); its next start feeds the log again.
    func stopOutbox(tag: SyncCoreOutboxTag) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp || self.isTornDown {
            return
        }
        self.outboxRunners.removeValue(forKey: tag)
        if let shown = self.shownOutbox.removeValue(forKey: tag) {
            for slot in shown.keys {
                self.feedOutbox(.removed(slot: slot.lean))
            }
        }
    }

    /// The same for an effect of the history machine, by its token.
    func historyInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.historyInFlight[token.n] = disposable
        return disposable
    }

    private func historySpace(_ space: SyncCoreHistorySpace) -> UInt64 {
        if let index = self.historySpaces.firstIndex(of: space) {
            return UInt64(index)
        }
        self.historySpaces.append(space)
        return UInt64(self.historySpaces.count - 1)
    }

    /// The history holes the views show now (`ManagedMessageHistoryHoles`, the core path): the new ones are wanted by
    /// the view source, the gone ones unwanted. A hole of a user not read yet (a bot may have a forum, which never
    /// reconciles) waits for the user to be read.
    func showHistoryHoles(_ entries: Set<MessageHistoryHolesViewEntry>, pendingReferences: PendingMessageReferences?) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        if let pendingReferences {
            self.historyPendingReferences = pendingReferences
            self.refsSkeletons.setReferences(pendingReferences)
        }
        self.latestHistoryEntries = entries
        self.updateHistoryWants()
    }

    /// The preloader's holes now (`ChatHistoryPreloadManager` on the core path: its first three in its order, none while
    /// offline): wanted by the preload source, which the machine runs in its three slots after the views' and threads'.
    func showPreloadHoles(_ entries: [MessageHistoryHolesViewEntry]) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        self.latestPreloadEntries = entries
        self.updateHistoryWants()
    }

    /// A peer's history was cleared (`resetPeerHoles` on the core path): its entries' pauses end, and what is ready starts.
    func resetHistoryPeer(_ peerId: PeerId) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        self.feedHistory(.resetPeer(peer: UInt64(bitPattern: peerId.toInt64())))
    }

    /// An open thread's hole now (`ReplyThreadHistoryContext` on the core path; nil when it has none or closes): wanted by
    /// the thread source, after the views' and before the preloader's.
    func showThreadHole(context: Int, entry: MessageHistoryHolesViewEntry?) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        self.latestThreadEntries[context] = entry
        self.updateHistoryWants()
    }

    /// The thread opener's fill of `viewEntry` (M5b's decision 2): wanted by the opener source, ranked first; `completion`
    /// gets its result once it commits (`applied`, or `guarded` with nothing closed), or nil once it ends for good (a
    /// definite failure, a request that cannot be built). A raced or stale commit is asked again by the machine. The want
    /// goes when the fill ends. `occupied`: the server reported comments (T-2).
    func fillOpenerHole(_ viewEntry: MessageHistoryHolesViewEntry, occupied: Bool, completion: @escaping (FetchMessageHistoryHoleResult?) -> Void) {
        self.fillAwaitedHole(viewEntry, source: .opener, occupied: occupied, completion: completion)
    }

    /// The shared-media list's fill of `viewEntry` (`SparseMessageList.loadHole`, M5b's decision 4): wanted by the sparse
    /// source, after the views'; awaited as the opener's.
    func fillSparseHole(_ viewEntry: MessageHistoryHolesViewEntry, completion: @escaping (FetchMessageHistoryHoleResult?) -> Void) {
        self.fillAwaitedHole(viewEntry, source: .sparse, occupied: false, completion: completion)
    }

    private func fillAwaitedHole(_ viewEntry: MessageHistoryHolesViewEntry, source: SyncCoreHistorySource, occupied: Bool, completion: @escaping (FetchMessageHistoryHoleResult?) -> Void) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            completion(nil)
            return
        }
        let hole: MessageHistoryViewPeerHole
        switch viewEntry.hole {
        case let .peer(peerHole):
            hole = peerHole
        }
        let space = self.historySpace(SyncCoreHistorySpace(namespace: hole.namespace, space: viewEntry.space))
        let key = SyncCoreHistoryEntryKey(syncCoreHistoryEntry(viewEntry, space: space, userIsForum: false, occupied: occupied))
        self.openerWaiters[key, default: []].append(completion)
        if self.shownOpenerEntries[key] == nil {
            self.shownOpenerEntries[key] = viewEntry
            self.awaitedSources[key] = source
            Logger.shared.log("State", "SyncCoreHost: history wanted by \(source): \(key.historyDescription)")
            self.feedHistory(.wanted(source: source, entry: key.entry))
        }
    }

    /// The opener's fill of `key` ended: its waiters get `result`, and its want goes.
    private func openerFillEnded(_ key: SyncCoreHistoryEntryKey, result: FetchMessageHistoryHoleResult?) {
        guard self.shownOpenerEntries.removeValue(forKey: key) != nil else {
            return
        }
        let source = self.awaitedSources.removeValue(forKey: key) ?? .opener
        Logger.shared.log("State", "SyncCoreHost: history unwanted by \(source): \(key.historyDescription)")
        self.feedHistory(.unwanted(source: source, entry: key.entry))
        for waiter in self.openerWaiters.removeValue(forKey: key) ?? [] {
            waiter(result)
        }
    }

    /// A commit of `entry`'s fill (`syncCoreHistoryCommit`): an opener's fill ends on `applied` and `guarded`.
    func historyFillCommitted(_ entry: SyncCoreHistoryEntry, result: FetchMessageHistoryHoleResult?, committed: SyncCoreHistoryCommitResult) {
        assert(self.queue.isCurrent())
        let key = SyncCoreHistoryEntryKey(entry)
        switch committed {
        case .applied:
            self.openerFillEnded(key, result: result ?? FetchMessageHistoryHoleResult(removedIndices: IndexSet(), strictRemovedIndices: IndexSet(), actualPeerId: nil, actualThreadId: nil, ids: []))
        case .guarded:
            self.openerFillEnded(key, result: FetchMessageHistoryHoleResult(removedIndices: IndexSet(), strictRemovedIndices: IndexSet(), actualPeerId: nil, actualThreadId: nil, ids: []))
        case .raced, .stale:
            break
        }
    }

    /// A channel view's revalidation batches now (`HistoryViewStateValidationContexts` on the core path; empty when the
    /// view goes): wanted by the validation source, ranked last, keyed by the batch's peer, thread and space (M5b, V-6).
    func showHistoryValidations(view: Int32, batches: [SyncCoreHistoryValidation]) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp {
            return
        }
        if batches.isEmpty {
            self.latestValidations.removeValue(forKey: view)
        } else {
            self.latestValidations[view] = batches
        }
        self.updateHistoryWants()
    }

    /// The machine's entries of the views' revalidation batches.
    private func validationKeys() -> [SyncCoreHistoryEntryKey: SyncCoreHistoryValidation] {
        var shown: [SyncCoreHistoryEntryKey: SyncCoreHistoryValidation] = [:]
        for batches in self.latestValidations.values {
            for batch in batches {
                let space = self.historySpace(SyncCoreHistorySpace(namespace: Namespaces.Message.Cloud, space: batch.tag.map { .tag($0) } ?? .everywhere))
                shown[SyncCoreHistoryEntryKey(syncCoreHistoryValidationEntry(batch, space: space))] = batch
            }
        }
        return shown
    }

    /// The machine's entries of `entries`, and the users each waiting one needs read first.
    private func historyKeys<S: Sequence>(_ entries: S) -> ([SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry], Set<PeerId>) where S.Element == MessageHistoryHolesViewEntry {
        var shown: [SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry] = [:]
        var unread = Set<PeerId>()
        for viewEntry in entries {
            let hole: MessageHistoryViewPeerHole
            switch viewEntry.hole {
            case let .peer(peerHole):
                hole = peerHole
            }
            var userIsForum = false
            if hole.peerId.namespace == Namespaces.Peer.CloudUser && hole.threadId == nil {
                guard let isForum = self.historyUserForums[hole.peerId] else {
                    unread.insert(hole.peerId)
                    continue
                }
                userIsForum = isForum
            }
            let space = self.historySpace(SyncCoreHistorySpace(namespace: hole.namespace, space: viewEntry.space))
            shown[SyncCoreHistoryEntryKey(syncCoreHistoryEntry(viewEntry, space: space, userIsForum: userIsForum))] = viewEntry
        }
        return (shown, unread)
    }

    /// How long an entry a source stopped showing stays wanted. A view's holes and a thread context's hole flap for a
    /// moment while a fill's write rewrites them (seen on the simulator: both withdrew a thread's hole and showed it again
    /// within milliseconds), and a key nothing wants cancels its fill (H-b), so the fill was sent again each time.
    static let historyUnwantGrace: Double = 1.0

    /// One source's entries now: one no longer shown is unwanted after the grace unless shown again meanwhile. Returns
    /// the source's entries as the machine has them (the shown ones and those still in grace), and the new ones, which
    /// the caller wants once every source's entries are stored (the machine starts a want at once, and its send looks the
    /// entry up there).
    private func diffHistoryWants<Value>(previous: [SyncCoreHistoryEntryKey: Value], current: [SyncCoreHistoryEntryKey: Value], pending: inout [SyncCoreHistoryEntryKey: Double], now: Double) -> ([SyncCoreHistoryEntryKey: Value], [SyncCoreHistoryEntryKey]) {
        var result = current
        for (key, viewEntry) in previous where current[key] == nil {
            if pending[key] == nil {
                pending[key] = now + SyncCoreHost.historyUnwantGrace
            }
            result[key] = viewEntry
        }
        for key in current.keys {
            pending.removeValue(forKey: key)
        }
        return (result, current.keys.filter { previous[$0] == nil })
    }

    /// Unwants the entries whose grace has passed, and waits for the next.
    private func flushHistoryUnwants() {
        self.historyUnwantTimer = nil
        if self.isTornDown {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        for key in self.pendingThreadUnwants.filter({ $0.value <= now }).map(\.key) {
            self.pendingThreadUnwants.removeValue(forKey: key)
            self.shownThreadEntries.removeValue(forKey: key)
            Logger.shared.log("State", "SyncCoreHost: history unwanted by thread: \(key.historyDescription)")
            self.feedHistory(.unwanted(source: .thread, entry: key.entry))
        }
        for key in self.pendingViewUnwants.filter({ $0.value <= now }).map(\.key) {
            self.pendingViewUnwants.removeValue(forKey: key)
            self.shownHistoryEntries.removeValue(forKey: key)
            Logger.shared.log("State", "SyncCoreHost: history unwanted by view: \(key.historyDescription)")
            self.feedHistory(.unwanted(source: .view, entry: key.entry))
        }
        for key in self.pendingPreloadUnwants.filter({ $0.value <= now }).map(\.key) {
            self.pendingPreloadUnwants.removeValue(forKey: key)
            self.shownPreloadEntries.removeValue(forKey: key)
            Logger.shared.log("State", "SyncCoreHost: history unwanted by preload: \(key.historyDescription)")
            self.feedHistory(.unwanted(source: .preload, entry: key.entry))
        }
        for key in self.pendingValidationUnwants.filter({ $0.value <= now }).map(\.key) {
            self.pendingValidationUnwants.removeValue(forKey: key)
            self.shownValidations.removeValue(forKey: key)
            Logger.shared.log("State", "SyncCoreHost: history unwanted by validation: \(key.historyDescription)")
            self.feedHistory(.unwanted(source: .validation, entry: key.entry))
        }
        self.scheduleHistoryUnwants()
    }

    private func scheduleHistoryUnwants() {
        if self.historyUnwantTimer != nil {
            return
        }
        let due = Array(self.pendingViewUnwants.values) + Array(self.pendingPreloadUnwants.values) + Array(self.pendingThreadUnwants.values) + Array(self.pendingValidationUnwants.values)
        guard let first = due.min() else {
            return
        }
        let timer = SignalKitTimer(timeout: max(0.01, first - CFAbsoluteTimeGetCurrent()), repeat: false, completion: { [weak self] in
            self?.flushHistoryUnwants()
        }, queue: self.queue)
        self.historyUnwantTimer = timer
        timer.start()
    }

    private func updateHistoryWants() {
        let (views, viewsUnread) = self.historyKeys(self.latestHistoryEntries)
        let (preloads, preloadsUnread) = self.historyKeys(self.latestPreloadEntries)
        let (threads, threadsUnread) = self.historyKeys(self.latestThreadEntries.values)
        let now = CFAbsoluteTimeGetCurrent()
        let (shownViews, newViews) = self.diffHistoryWants(previous: self.shownHistoryEntries, current: views, pending: &self.pendingViewUnwants, now: now)
        let (shownPreloads, newPreloads) = self.diffHistoryWants(previous: self.shownPreloadEntries, current: preloads, pending: &self.pendingPreloadUnwants, now: now)
        let (shownThreads, newThreads) = self.diffHistoryWants(previous: self.shownThreadEntries, current: threads, pending: &self.pendingThreadUnwants, now: now)
        let (shownValidations, newValidations) = self.diffHistoryWants(previous: self.shownValidations, current: self.validationKeys(), pending: &self.pendingValidationUnwants, now: now)
        self.shownHistoryEntries = shownViews
        self.shownPreloadEntries = shownPreloads
        self.shownThreadEntries = shownThreads
        self.shownValidations = shownValidations
        for key in newViews {
            Logger.shared.log("State", "SyncCoreHost: history wanted by view: \(key.historyDescription)")
            self.feedHistory(.wanted(source: .view, entry: key.entry))
        }
        for key in newPreloads {
            Logger.shared.log("State", "SyncCoreHost: history wanted by preload: \(key.historyDescription)")
            self.feedHistory(.wanted(source: .preload, entry: key.entry))
        }
        for key in newThreads {
            Logger.shared.log("State", "SyncCoreHost: history wanted by thread: \(key.historyDescription)")
            self.feedHistory(.wanted(source: .thread, entry: key.entry))
        }
        for key in newValidations {
            Logger.shared.log("State", "SyncCoreHost: history wanted by validation: \(key.historyDescription)")
            self.feedHistory(.wanted(source: .validation, entry: key.entry))
        }
        self.scheduleHistoryUnwants()
        let toRead = viewsUnread.union(preloadsUnread).union(threadsUnread).subtracting(self.historyUserForumsReading)
        if !toRead.isEmpty {
            self.historyUserForumsReading.formUnion(toRead)
            self.impl?.syncCoreHistoryReadUserForums(self, peerIds: toRead)
        }
    }

    /// Calls `f` once a fill of `entry` ends: `Tests/StateSync`.
    func whenHistoryFillEnded(_ entry: MessageHistoryHolesViewEntry, _ f: @escaping () -> Void) {
        assert(self.queue.isCurrent())
        self.historyCommitWaiters.append((entry, f))
    }

    /// A fill of `entry` ended: committed (`syncCoreHistoryCommit`), or failed for good (`feedHistory`).
    func historyFillEnded(_ entry: MessageHistoryHolesViewEntry) {
        assert(self.queue.isCurrent())
        var ready: [() -> Void] = []
        self.historyCommitWaiters.removeAll(where: { waiter in
            if waiter.entry == entry {
                ready.append(waiter.f)
                return true
            }
            return false
        })
        for f in ready {
            f()
        }
    }

    /// The users' forum flags read: the holes waiting for them are shown.
    func historyUserForumsRead(_ result: [PeerId: Bool]) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        for (peerId, isForum) in result {
            self.historyUserForums[peerId] = isForum
            self.historyUserForumsReading.remove(peerId)
        }
        self.updateHistoryWants()
    }

    /// A fill read its user again (`syncCoreHistorySend`): a flag that changed since it was read (a bot's forum, which
    /// never reconciles, turned on or off) re-wants the user's holes with the new shape, so the commit's guard
    /// (`historyFillReconciles` on the peer at send) and the machine's plan agree again (the final review's M-1).
    func historyUserForumSeen(_ peerId: PeerId, isForum: Bool) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        guard let known = self.historyUserForums[peerId], known != isForum else {
            return
        }
        Logger.shared.log("State", "SyncCoreHost: \(peerId)'s forum flag is now \(isForum); its holes are wanted again")
        self.historyUserForums[peerId] = isForum
        self.updateHistoryWants()
    }

    func feedHistory(_ input: SyncCoreHistoryInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        var endedEntry: SyncCoreHistoryEntryKey?
        switch input {
        case let .answered(token, answer):
            self.historyInFlight.removeValue(forKey: token.n)
            let key = self.historyTokenEntries.removeValue(forKey: token.n)
            switch answer {
            case .unavailable, .failed(.definite):
                endedEntry = key
            default:
                break
            }
        case let .confirmFailed(token, error):
            self.historyInFlight.removeValue(forKey: token.n)
            let key = self.historyTokenEntries.removeValue(forKey: token.n)
            if case .definite = error {
                endedEntry = key
            }
        case let .candidates(token, _), let .confirmed(token, _), let .committed(token, _), let .timerFired(token):
            self.historyInFlight.removeValue(forKey: token.n)
            self.historyTokenEntries.removeValue(forKey: token.n)
        case let .wanted(source, entry):
            if self.priorityHeld && syncCoreHistorySourceHeld(source: source) {
                // Preload and revalidation are background (M7 decision 6): kept, given at the release.
                let key = SyncCoreHistoryEntryKey(entry)
                if !self.withheldHistory.contains(where: { $0.key == key && $0.source == source }) {
                    self.withheldHistory.append((key, source))
                }
                return
            }
        case let .unwanted(source, entry):
            let key = SyncCoreHistoryEntryKey(entry)
            if let index = self.withheldHistory.firstIndex(where: { $0.key == key && $0.source == source }) {
                self.withheldHistory.remove(at: index)
                return
            }
        case .resetPeer:
            break
        }
        self.enqueue(.history(input))
        if let endedEntry, let viewEntry = self.shownHistoryEntries[endedEntry] ?? self.shownThreadEntries[endedEntry] ?? self.shownPreloadEntries[endedEntry] ?? self.shownOpenerEntries[endedEntry] {
            self.historyFillEnded(viewEntry)
        }
        if let endedEntry {
            self.openerFillEnded(endedEntry, result: nil)
        }
    }

    func feedChatList(_ input: SyncCoreChatListInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        switch input {
        case let .answered(token, _), let .committed(token, _), let .timerFired(token):
            self.chatListInFlight.removeValue(forKey: token.n)
        case .wanted, .unwanted:
            break
        }
        self.enqueue(.chatList(input))
    }

    func feedTopicList(_ input: SyncCoreTopicListInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        switch input {
        case let .answered(token, _), let .confirmed(token, _, _), let .confirmFailed(token, _), let .committed(token, _), let .timerFired(token):
            self.topicListInFlight.removeValue(forKey: token.n)
        case .wanted, .unwanted:
            break
        }
        self.enqueue(.topicList(input))
    }

    func refsInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        assert(self.queue.isCurrent())
        let disposable = MetaDisposable()
        self.refsInFlight[token.n] = disposable
        return disposable
    }

    /// The chats on screen: a view's, a thread's or an opener's holes (A5: their follow-ups are visible).
    var refsOpenPeers: Set<PeerId> {
        var result = Set<PeerId>()
        for entry in self.shownHistoryEntries.values {
            if case let .peer(hole) = entry.hole {
                result.insert(hole.peerId)
            }
        }
        for entry in self.shownThreadEntries.values {
            if case let .peer(hole) = entry.hole {
                result.insert(hole.peerId)
            }
        }
        for entry in self.shownOpenerEntries.values {
            if case let .peer(hole) = entry.hole {
                result.insert(hole.peerId)
            }
        }
        return result
    }

    /// Where the history fills and the follow-ups register skeletons (`AccountViewTracker.pendingMessageReferences`).
    func setPendingMessageReferences(_ references: PendingMessageReferences) {
        assert(self.queue.isCurrent())
        self.historyPendingReferences = references
        self.refsSkeletons.setReferences(references)
    }

    /// The persisted follow-ups now (`pendingSyncReferences` and `pendingForumThreadInfos`): a new item moves its key's
    /// generation up and is fed; a key with nothing left is dropped.
    func refsStoredChanged(_ work: [SyncCoreRefsWork]) {
        assert(self.queue.isCurrent())
        if self.isTornDown || self.kind != .mainApp {
            return
        }
        var current: [SyncCoreRefsIdentity: SyncCoreRefsWork] = [:]
        for item in work {
            current[item.identity] = item
        }
        var gone = Set<SyncCoreRefsSlot>()
        for (identity, known) in self.refsWork where current[identity] == nil {
            self.refsWork.removeValue(forKey: identity)
            gone.insert(known.slot)
        }
        var fresh: [SyncCoreRefsSlot: Bool] = [:]
        for item in work {
            let slot = SyncCoreRefsSlot(peer: item.identity.keyPeer, kind: item.identity.kind)
            if let known = self.refsWork[item.identity] {
                if item.visible && !known.work.visible {
                    self.refsWork[item.identity] = (slot, known.gen, item)
                    fresh[slot] = true
                }
                continue
            }
            fresh[slot] = (fresh[slot] ?? false) || item.visible
        }
        for (slot, _) in fresh.sorted(by: { ($0.key.kind, $0.key.peer) < ($1.key.kind, $1.key.peer) }) {
            let gen = (self.refsGen[slot] ?? 0) + 1
            self.refsGen[slot] = gen
            for item in work where SyncCoreRefsSlot(peer: item.identity.keyPeer, kind: item.identity.kind) == slot {
                if self.refsWork[item.identity] == nil {
                    self.refsWork[item.identity] = (slot, gen, item)
                }
            }
            self.feedRefsWant(slot)
        }
        for slot in gone where !self.refsWork.values.contains(where: { $0.slot == slot }) {
            self.refsGen.removeValue(forKey: slot)
            self.withheldRefs.remove(slot)
            self.feedRefs(.dropped(key: slot.key))
        }
    }

    /// A key's want at its latest generation, visible when any of its items is or its chat is on screen.
    private func feedRefsWant(_ slot: SyncCoreRefsSlot) {
        guard let gen = self.refsGen[slot] else {
            return
        }
        let openPeers = self.refsOpenPeers
        let items = self.refsWork.values.filter { $0.slot == slot }
        let visible = items.contains(where: { $0.work.visible }) || openPeers.contains(PeerId(slot.peer))
        if self.priorityHeld && !visible {
            self.withheldRefs.insert(slot)
        }
        self.feedRefs(.wanted(key: slot.key, gen: gen, visible: visible))
    }

    /// The refresh machine's hold: a catch-up's (`priorityHeld`) or the resume's (`resumeHold`).
    private func feedRefreshHold() {
        if self.refreshLaunched {
            self.feedRefresh(.held(on: self.priorityHeld || self.resumeHold))
        }
    }

    /// Updates the host received (a push, a difference answer): the refresh entries they make due
    /// (`syncCoreRefreshTriggers`).
    func refreshTriggered(by updates: [Api.Update]) {
        assert(self.queue.isCurrent())
        if !self.refreshLaunched {
            return
        }
        for entry in syncCoreRefreshTriggers(updates) {
            self.feedRefresh(.due(entry: entry))
        }
    }

    func refreshInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        assert(self.queue.isCurrent())
        let disposable = MetaDisposable()
        self.refreshInFlight[token.n] = disposable
        return disposable
    }

    /// A refresh's signal ended, after its outcome: nothing of it runs any more.
    func refreshTailEnded(_ token: SyncCoreToken) {
        assert(self.queue.isCurrent())
        self.refreshTails.removeValue(forKey: token.n)
    }

    func feedRefresh(_ input: SyncCoreRefreshInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        switch input {
        case let .answered(token, _), let .failed(token):
            // Not disposed: what the refresh started after its outcome (a reaction's animation files) runs on, until it
            // ends (`refreshTailEnded`) or the host is torn down.
            if let disposable = self.refreshInFlight.removeValue(forKey: token.n) {
                self.refreshTails[token.n] = disposable
            }
            self.parkedLeases.removeValue(forKey: token.n)
        case .launched, .due, .sessionReset, .held, .timerFired:
            break
        }
        self.enqueue(.refresh(input))
    }

    private func performRefresh(_ effect: SyncCoreRefreshEffect) {
        switch effect {
        case let .send(token, entry, sendsHash):
            Logger.shared.log("State", "SyncCoreHost: refresh \(entry)")
            self.impl?.syncCoreRefreshSend(self, token: token, entry: entry, sendsHash: sendsHash)
        case let .startTimer(token, millis):
            let seconds = Double(millis) / 1000.0 * SyncCoreHost.refreshTimeScale
            self.armRefreshTimer(token.n, after: seconds, length: seconds)
        }
    }

    /// Arms timer `n` to fire `delay` seconds from now; `length` is its whole length (a lease parked offline is armed
    /// again for it).
    private func armRefreshTimer(_ n: UInt64, after delay: Double, length: Double) {
        let timer = SignalKitTimer(timeout: delay, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.refreshTimers.removeValue(forKey: n)
            self.refreshTimerFired(n, seconds: length)
        }, queue: self.queue)
        self.refreshTimers[n] = (timer, SyncCoreHost.refreshClock() + delay, length)
        timer.start()
    }

    /// A refresh timer passed. A request's lease (its token names a request still running, launch sync time Part 4e)
    /// counts only connected time: while the network is not connected nothing new could go out (an expiry would only
    /// queue requests behind the reconnect's poll), so it is kept and armed again, whole, at the connection.
    private func refreshTimerFired(_ n: UInt64, seconds: Double) {
        if self.refreshInFlight[n] != nil {
            if !self.isNetworkConnected {
                Logger.shared.log("State", "SyncCoreHost: refresh lease \(n) passed offline; armed again at the connection")
                self.parkedLeases[n] = seconds
                return
            }
            Logger.shared.log("State", "SyncCoreHost: refresh lease \(n) passed; its request runs on outside the cap")
        }
        self.feedRefresh(.timerFired(token: SyncCoreToken(n: n)))
    }

    func feedRefs(_ input: SyncCoreRefsInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        switch input {
        case let .answered(token, _), let .committed(token, _), let .timerFired(token):
            self.refsInFlight.removeValue(forKey: token.n)
        case .wanted, .dropped:
            break
        }
        self.enqueue(.refs(input))
    }

    private func performRefs(_ effect: SyncCoreRefsEffect) {
        switch effect {
        case let .send(token, key, request):
            let slot = SyncCoreRefsSlot(key)
            let items = self.refsWork.values.filter { $0.slot == slot && $0.gen <= request.gen }.map(\.work)
            Logger.shared.log("State", "SyncCoreHost: follow-ups \(slot) up to \(request.gen): \(items.count) asked")
            self.impl?.syncCoreRefsSend(self, token: token, slot: slot, items: items)
        case let .commit(token, plan):
            let key: SyncCoreRefsKey
            let gen: UInt64
            switch plan {
            case let .resolved(planKey, planGen, _):
                key = planKey
                gen = planGen
            case let .rejected(planKey, planGen, _):
                key = planKey
                gen = planGen
            }
            let slot = SyncCoreRefsSlot(key)
            let settled = self.refsWork.values.filter { $0.slot == slot && $0.gen <= gen }.map(\.work)
            self.impl?.syncCoreRefsCommit(self, token: token, plan: plan, settled: settled)
        case let .startTimer(token, millis):
            let n = token.n
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.refsTimers.removeValue(forKey: n)
                self.feedRefs(.timerFired(token: SyncCoreToken(n: n)))
            }, queue: self.queue)
            self.refsTimers[n] = timer
            timer.start()
        case let .cancel(token):
            self.refsInFlight.removeValue(forKey: token.n)?.dispose()
        }
    }

    func feedReadState(_ input: SyncCoreReadStateInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        switch input {
        case let .answered(token, _), let .committed(token, _), let .timerFired(token):
            self.readStateInFlight.removeValue(forKey: token.n)
        case .changed, .validate, .dropped:
            break
        }
        self.enqueue(.readState(input))
    }

    /// The same for an effect of the counters machine, by its token.
    func countersInFlight(_ token: SyncCoreToken) -> MetaDisposable {
        let disposable = MetaDisposable()
        self.countersInFlight[token.n] = disposable
        return disposable
    }

    func feedCounters(_ input: SyncCoreCountersInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        var topicConfirmEnded = false
        switch input {
        case let .answered(token, answer):
            self.countersInFlight.removeValue(forKey: token.n)
            // A failure that is not definite backs the request off with no commit; any other answer is committed.
            if case let .failed(error) = answer {
                switch error {
                case .transient, .floodWait:
                    topicConfirmEnded = self.counterTopicConfirms.removeValue(forKey: token.n) != nil
                case .definite:
                    break
                }
            }
        case let .committed(token, _):
            self.countersInFlight.removeValue(forKey: token.n)
            topicConfirmEnded = self.counterTopicConfirms.removeValue(forKey: token.n) != nil
        case let .timerFired(token):
            self.countersInFlight.removeValue(forKey: token.n)
        case .visible, .stats, .jump, .readAll:
            break
        }
        // Before the machine takes the input: it can start the forum's next topic confirmation in the same step, which
        // would hold the chat again.
        if topicConfirmEnded {
            self.sendHeldCounterConfirms()
        }
        self.enqueue(.counters(input))
    }

    /// The held chat confirmations none of whose peers has a topic confirmation running any more go out, in order.
    private func sendHeldCounterConfirms() {
        let topicPeers = Set(self.counterTopicConfirms.values.map(\.peerId))
        var held: [(token: SyncCoreToken, request: SyncCoreCountersRequest)] = []
        var ready: [(token: SyncCoreToken, request: SyncCoreCountersRequest)] = []
        for entry in self.heldCounterConfirms {
            if case let .confirm(keys) = entry.request, keys.contains(where: { topicPeers.contains(MessageCounterKey($0).peerId) }) {
                held.append(entry)
            } else {
                ready.append(entry)
            }
        }
        self.heldCounterConfirms = held
        for entry in ready {
            self.impl?.syncCoreCountersSend(self, token: entry.token, request: entry.request)
        }
    }

    /// A raced fill of `key`: its next fill waits one step longer (`counterFillRaces`).
    func counterFillRaced(_ key: MessageCounterKey) {
        assert(self.queue.isCurrent())
        self.counterFillRaces[key, default: 0] += 1
    }

    /// How long the next fill of `key` waits: `messageCounterRaceBackoff` of its fills that raced in a row.
    func counterFillDelay(_ key: MessageCounterKey) -> Double {
        assert(self.queue.isCurrent())
        return messageCounterRaceBackoff(races: self.counterFillRaces[key] ?? 0)
    }

    /// The counter keys on screen in `context` (`AccountViewTracker.updateVisibleMessageCounters` on the core path;
    /// none: the context is gone): the machine takes every context's, joined, and the confirmed bit of each as it
    /// changes (a `messageCounterStats` view). The app's only.
    func showMessageCounters(context: Int, keys: Set<MessageCounterKey>) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp || self.isTornDown {
            return
        }
        if keys.isEmpty {
            self.shownCounterKeys.removeValue(forKey: context)
        } else {
            self.shownCounterKeys[context] = keys
        }
        var shown = Set<MessageCounterKey>()
        for (_, keys) in self.shownCounterKeys {
            shown.formUnion(keys)
        }
        self.toldCounterStats = self.toldCounterStats.filter { shown.contains($0.key) }
        self.feedCounters(.visible(keys: syncCoreCounterKeys(shown)))
        guard let postbox = self.impl?.postbox, !shown.isEmpty else {
            self.counterStatsDisposable.set(nil)
            return
        }
        let viewKey = PostboxViewKey.messageCounterStats(keys: shown)
        self.counterStatsDisposable.set((postbox.combinedView(keys: [viewKey])
        |> deliverOn(self.queue)).start(next: { [weak self] view in
            guard let self, let statsView = view.views[viewKey] as? MessageCounterStatsView else {
                return
            }
            for (key, stats) in statsView.stats.sorted(by: { "\($0.key)" < "\($1.key)" }) {
                if self.toldCounterStats[key] != stats.confirmed {
                    self.toldCounterStats[key] = stats.confirmed
                    self.feedCounters(.stats(key: key.syncCoreKey, confirmed: stats.confirmed))
                }
            }
        }))
    }

    /// A jump's fill of `key`'s `range` (its lowest hole, `_internal_nextUnseenMessage` on the core path): `completion`
    /// runs once a fill of the key ends (written, or ended by a definite answer; a raced one is sent again first, after
    /// the account's race backoff).
    func fillMessageCounter(key: MessageCounterKey, range: ClosedRange<Int32>, completion: @escaping () -> Void) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp || self.isTornDown {
            completion()
            return
        }
        self.counterFillWaiters[key, default: []].append(completion)
        self.feedCounters(.jump(key: key.syncCoreKey, lo: UInt64(max(0, range.lowerBound)), hi: UInt64(max(0, range.upperBound))))
    }

    /// The read-alls of `counterKind` the log holds now (`SynchronizeMarkAllUnseen…` on the core path; the app only), each
    /// with the version its read left on the key: a new one is fed (`readAll`), which the machine sends once the key's
    /// running read-all ended (unread counters plan 3, Task 10).
    func showStoredReadAlls(kind counterKind: MessageCounterKind, stored: [MessageCounterKey: MessageCounterStoredReadAll]) {
        assert(self.queue.isCurrent())
        if self.kind != .mainApp || self.isTornDown {
            return
        }
        let previous = self.storedReadAlls
        var updated = previous.filter { $0.key.kind != counterKind }
        var fed: [(MessageCounterKey, MessageCounterStoredReadAll)] = []
        for key in sortedMessageCounterKeys(stored.keys) {
            guard let readAll = stored[key] else {
                continue
            }
            updated[key] = readAll
            if previous[key] != readAll {
                fed.append((key, readAll))
            }
        }
        self.storedReadAlls = updated
        for (key, readAll) in fed {
            self.feedCounters(.readAll(key: key.syncCoreKey, version: readAll.syncCoreVersion))
        }
    }

    /// What a read-all request of `key` covers, recorded when it went out (nil: nothing).
    func recordCounterReadAllSent(_ key: MessageCounterKey, _ stored: MessageCounterStoredReadAll?) {
        assert(self.queue.isCurrent())
        self.counterReadAllsSent[key] = stored
    }

    func takeCounterReadAllSent(_ key: MessageCounterKey) -> MessageCounterStoredReadAll? {
        assert(self.queue.isCurrent())
        return self.counterReadAllsSent.removeValue(forKey: key)
    }

    /// A read-all of `key` ended (its commit removed what its request covered): the log's read-all of the key as that
    /// commit read it (`remaining`; a read-all stored meanwhile, whatever its version) is fed again, so it is sent in its
    /// turn, even when the machine took its first feed for the one running then. The log's views come off Postbox's
    /// serial queue in transaction order, so none newer than that commit has arrived yet.
    func counterReadAllEnded(_ key: MessageCounterKey, remaining: MessageCounterStoredReadAll?) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        self.storedReadAlls[key] = remaining
        if let remaining {
            self.feedCounters(.readAll(key: key.syncCoreKey, version: remaining.syncCoreVersion))
        }
    }

    /// A fill of `key` ended: its jumps go on.
    func counterFillEnded(_ key: MessageCounterKey) {
        assert(self.queue.isCurrent())
        self.counterFillRaces.removeValue(forKey: key)
        for completion in self.counterFillWaiters.removeValue(forKey: key) ?? [] {
            completion()
        }
    }

    func feedOutbox(_ input: SyncCoreOutboxInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        switch input {
        case let .answered(token, _), let .committed(token), let .timerFired(token):
            self.outboxInFlight.removeValue(forKey: token.n)
        case let .added(entry, pull):
            if self.backgroundHeld && syncCoreOutboxEntryHeld(tag: entry.slot.tag, pull: pull) {
                // A pull, or an entry of a tag held whole (the background tags, the installed sticker tags; M7 decision
                // 6, launch sync time Part 4c): kept, given at the release.
                self.withheldOutbox.append((entry: entry, pull: pull))
                return
            }
            if self.accountCatchingUp && syncCoreOutboxTagWaitsForIdle(entry.slot.tag) {
                self.outboxWaitingForIdle.append((entry: entry, pull: pull))
                return
            }
        case let .removed(slot):
            let gone = SyncCoreOutboxLogSlot(slot)
            self.withheldOutbox.removeAll(where: { SyncCoreOutboxLogSlot($0.entry.slot) == gone })
            self.outboxWaitingForIdle.removeAll(where: { SyncCoreOutboxLogSlot($0.entry.slot) == gone })
        }
        self.enqueue(.outbox(input))
    }

    /// Steps the account machine with `input`, then every input fed meanwhile, performing each step's effects in order.
    func feed(_ input: SyncCoreInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        if let token = input.token {
            self.inFlight.removeValue(forKey: token.n)
        }
        self.enqueue(.account(input))
    }

    /// Steps the channel machine with `input`, on the same inbox.
    func feedChannel(_ input: SyncCoreChannelInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        if let token = input.token {
            self.channelInFlight.removeValue(forKey: token.n)
        }
        self.enqueue(.channel(input))
    }

    /// Steps the priority machine with `input`, on the same inbox (the app's core only).
    func feedPriority(_ input: SyncCorePriorityInput) {
        assert(self.queue.isCurrent())
        if self.isTornDown || self.kind != .mainApp {
            return
        }
        if case let .timerFired(token) = input {
            self.priorityTimers.removeValue(forKey: token.n)
        }
        self.enqueue(.priority(input))
    }

    /// The first page as the store holds it now (the root list's top 20, `syncCorePriorityReadFirstPage`): its channels
    /// and whether a chat-list hole lies above its 20th entry. The machine gets it with the new page's channels' work;
    /// a kept reset of a channel now on the page starts.
    func priorityFirstPageRead(entries: [SyncCoreFirstPageEntry], holeAbove: Bool, thenChainEnded: Int? = nil) {
        assert(self.queue.isCurrent())
        if self.isTornDown || self.kind != .mainApp {
            return
        }
        defer {
            if let generation = thenChainEnded, generation == self.chainGeneration {
                self.feedPriority(.chainEnded)
            }
        }
        self.storePageEntries = entries
        self.firstPageKnown = true
        self.updateFirstPageChannels()
        let pending = self.pagePending()
        self.lastPending = pending
        self.feedPriority(.firstPage(channels: self.firstPageChannels.map { SyncCoreChannelId(id: $0) }, holeAbove: holeAbove, pending: pending.map { SyncCoreChannelId(id: $0) }))
        self.performHeldChannelEffects()
    }

    /// The store's first page and the channels the catch-up named, ranked by their tops.
    private func updateFirstPageChannels() {
        let channels = syncCoreRankedFirstPage(store: self.storePageEntries, named: self.chainNamedChannels, tops: self.chainNamedTops)
        if !self.chainNamedChannels.isEmpty && channels != self.firstPageChannels {
            let off = self.chainNamedChannels.filter { !channels.contains($0) }
            Logger.shared.log("State", "SyncCoreHost: first page channels \(channels); named off the page \(off), named without a top \(self.chainNamedChannels.filter { self.chainNamedTops[$0] == nil })")
        }
        self.firstPageChannels = channels
    }

    /// The first page's channels with work in the channel machine.
    private func pagePending() -> [UInt64] {
        if self.firstPageChannels.isEmpty {
            return []
        }
        return syncCoreChannelsPending(channels: self.channels, ids: self.firstPageChannels.map { SyncCoreChannelId(id: $0) }).map(\.id)
    }

    /// After a channel step: the machine hears of a change of the first page's channels' work while it catches up.
    private func refreshPriorityPending(force: Bool = false) {
        if self.kind != .mainApp || !self.firstPageKnown || (self.priorityPhase != .catchingUp && !force) {
            return
        }
        let pending = self.pagePending()
        if pending != self.lastPending || force {
            self.lastPending = pending
            self.stepPriority(.pending(channels: pending.map { SyncCoreChannelId(id: $0) }))
        }
    }

    private func stepPriority(_ input: SyncCorePriorityInput) {
        let effects = syncCorePriorityStep(self.priority, input)
        for effect in effects {
            if self.isTornDown {
                break
            }
            self.performPriority(effect)
        }
    }

    private func performPriority(_ effect: SyncCorePriorityEffect) {
        switch effect {
        case .hold:
            Logger.shared.log("State", "SyncCoreHost: a catch-up holds background work")
            self.priorityHeld = true
            self.feedRefreshHold()
        case let .release(_, capped):
            Logger.shared.log("State", "SyncCoreHost: background work released\(capped ? " by the 10 s cap" : "")")
            self.priorityHeld = false
            self.deferredCapTimer = nil
            if capped {
                self.priorityCapReleases += 1
            }
            self.releaseWithheld()
            // A release ends the resume's wait too: its catch-up (or a running one) is over.
            self.resumeHold = false
            self.resumeHoldTimer?.invalidate()
            self.resumeHoldTimer = nil
            self.feedRefreshHold()
        case let .status(status):
            Logger.shared.log("State", "SyncCoreHost: priority status \(status)")
            self.priorityPhase = status
            self.impl?.syncCorePriorityStatus(status)
        case let .startTimer(token, millis):
            if self.isNetworkConnected {
                self.armPriorityTimer(n: token.n, millis: millis)
            } else {
                // The priority machine runs one cap timer at a time (a new one only after the last fired or a release
                // cleared it), so one slot is enough.
                assert(self.deferredCapTimer == nil, "a second cap timer while one waits for the connection")
                self.deferredCapTimer = (token.n, millis)
            }
        }
    }

    private func armPriorityTimer(n: UInt64, millis: UInt64) {
        let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
            self?.feedPriority(.timerFired(token: SyncCoreToken(n: n)))
        }, queue: self.queue)
        self.priorityTimers[n] = timer
        timer.start()
    }

    /// The account's connection (fed from `launch`'s `connected`): the cap kept while offline starts at the first
    /// connection.
    func networkConnectedChanged(_ connected: Bool) {
        assert(self.queue.isCurrent())
        self.isNetworkConnected = connected
        if connected, let deferred = self.deferredCapTimer {
            self.deferredCapTimer = nil
            if !self.isTornDown {
                self.armPriorityTimer(n: deferred.n, millis: deferred.millis)
            }
        }
        if connected && !self.parkedLeases.isEmpty {
            let parked = self.parkedLeases
            self.parkedLeases.removeAll()
            for (n, seconds) in parked.sorted(by: { $0.key < $1.key }) where self.refreshInFlight[n] != nil && !self.isTornDown {
                self.armRefreshTimer(n, after: seconds, length: seconds)
            }
        }
    }

    /// The kept resets of channels now on the first page start, and at the release all of them.
    private func performHeldChannelEffects() {
        let held = self.heldChannelEffects
        self.heldChannelEffects.removeAll()
        for effect in held {
            if self.isTornDown {
                break
            }
            self.performChannel(effect)
        }
    }

    /// The release: every kept want goes to its machine as it stands now (one withdrawn meanwhile is not given).
    private func releaseWithheld() {
        self.performHeldChannelEffects()
        let history = self.withheldHistory
        self.withheldHistory.removeAll()
        for (key, source) in history {
            self.feedHistory(.wanted(source: source, entry: key.entry))
        }
        let readStates = self.withheldReadStates
        self.withheldReadStates.removeAll()
        for slot in readStates.sorted(by: { "\($0)" < "\($1)" }) {
            if let stored = self.storedReadStates[slot] {
                self.feedStoredReadState(slot, stored)
            }
        }
        let refs = self.withheldRefs
        self.withheldRefs.removeAll()
        for slot in refs.sorted(by: { ($0.kind, $0.peer) < ($1.kind, $1.peer) }) {
            self.feedRefsWant(slot)
        }
        let outbox = self.withheldOutbox
        self.withheldOutbox.removeAll()
        for (entry, pull) in outbox {
            let slot = SyncCoreOutboxLogSlot(entry.slot)
            if syncCoreOutboxStillShown(self.shownOutbox[slot.tag]?[slot], first: entry.first) {
                self.feedOutbox(.added(entry: entry, pull: pull))
            }
        }
    }

    /// A store read whose result becomes channel inputs starts; `endChannelRead` once they are fed.
    func beginChannelRead() {
        assert(self.queue.isCurrent())
        self.channelReads += 1
    }

    func endChannelRead() {
        assert(self.queue.isCurrent())
        self.channelReads -= 1
        self.checkChannelSettled()
    }

    /// `f` once the channel machine has no request, commit or read running and no input queued (at once when it has
    /// none): `AccountStateManager.channelWorkSettled`, for the tests' drain. A timer (a retry's backoff, a view
    /// poll's wait) is not work in flight: a watched channel always has one.
    /// `includingTimers`: a retry's backoff counts as work too (the extension's poll, whose core has no view timers).
    func whenChannelWorkSettled(includingTimers: Bool = false, _ f: @escaping () -> Void) {
        assert(self.queue.isCurrent())
        self.channelSettledWaiters.append((includingTimers, f))
        self.checkChannelSettled()
    }

    private func checkChannelSettled() {
        if self.channelSettledWaiters.isEmpty || self.isDraining {
            return
        }
        if self.channelReads == 0 && self.heldChannelEffects.isEmpty && self.channelInFlight.isEmpty && self.chatListInFlight.isEmpty && self.historyInFlight.isEmpty && self.topicListInFlight.isEmpty && self.readStateInFlight.isEmpty && self.refsInFlight.isEmpty && self.refreshInFlight.isEmpty && self.countersInFlight.isEmpty && self.heldCounterConfirms.isEmpty && self.inbox.isEmpty {
            let timersIdle = self.channelTimers.isEmpty && self.chatListTimers.isEmpty && self.topicListTimers.isEmpty && self.readStateTimers.isEmpty && self.refsTimers.isEmpty && self.countersTimers.isEmpty
            var ready: [() -> Void] = []
            self.channelSettledWaiters.removeAll(where: { waiter in
                if waiter.includingTimers && !timersIdle {
                    return false
                }
                ready.append(waiter.f)
                return true
            })
            for f in ready {
                f()
            }
        }
    }

    private func enqueue(_ pending: Pending) {
        if !self.othersStarted {
            switch pending {
            case .account, .priority:
                break
            case let .channel(input):
                if case .pushed = input {
                    // Dropped, as a push before a launch is (M8a): the getDifference after the first state names the
                    // channels that moved.
                    return
                }
                self.keepBeforeStart(pending)
                return
            default:
                self.keepBeforeStart(pending)
                return
            }
        }
        self.inbox.append(pending)
        if self.isDraining {
            return
        }
        self.isDraining = true
        while !self.inbox.isEmpty && !self.isTornDown {
            switch self.inbox.removeFirst() {
            case let .account(next):
                self.recorder.recordInput(next)
                let effects = syncCoreStep(self.core, next)
                self.recorder.recordEffects(effects)
                if self.kind == .mainApp {
                    if let cause = syncCoreChainCause(next), self.pendingChainCause == nil || cause != .pushGap {
                        self.pendingChainCause = cause
                    }
                    // The priority machine hears of the step's `idle` and of a chain's start (launch,
                    // `updatesTooLong`, a gap, a new session: a catch-up, M7) before any of its effects is performed,
                    // in the effects' order: a `catchingUp` status comes before the poll's read, and what reacts to it
                    // must find the hold on; a step that ends one cycle and starts the next has `idle` first.
                    for effect in effects {
                        switch effect {
                        case .status(.idle):
                            self.stepPriority(.idle)
                        case .readPollInputs:
                            if !self.inChain {
                                self.inChain = true
                                self.chainGeneration += 1
                                // A new catch-up: the channels the last one named are no longer on the page by its name.
                                self.chainNamedChannels.removeAll()
                                self.chainNamedTops.removeAll()
                                self.updateFirstPageChannels()
                                // The launch timeline names what started it (`LaunchSyncTimeline`).
                                self.impl?.network.launchTimeline?.noteChainStart(self.pendingChainCause ?? .restart)
                                self.pendingChainCause = nil
                                self.stepPriority(.chainStarted)
                                if !self.firstPageKnown {
                                    // The launch's: the page decides which owed resets wait. Later chains keep the page
                                    // read last (after chat-list pages, the account reset, the last chain's end) and read it
                                    // again at their own end, where it decides.
                                    self.impl?.syncCorePriorityReadFirstPage(self)
                                }
                            }
                        case .endChain:
                            self.inChain = false
                        default:
                            break
                        }
                    }
                }
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.perform(effect)
                }
            case let .channel(next):
                let effects = syncCoreChannelStep(self.channels, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performChannel(effect)
                }
                self.refreshPriorityPending()
            case let .chatList(next):
                let effects = syncCoreChatListStep(self.chatList, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performChatList(effect)
                }
            case let .history(next):
                let effects = syncCoreHistoryStep(self.history, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performHistory(effect)
                }
            case let .topicList(next):
                let effects = syncCoreTopicListStep(self.topicList, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performTopicList(effect)
                }
            case let .readState(next):
                let effects = syncCoreReadStateStep(self.readState, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performReadState(effect)
                }
            case let .outbox(next):
                let effects = syncCoreOutboxStep(self.outbox, next)
                self.outboxStepInput = next
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performOutbox(effect)
                }
                self.outboxStepInput = nil
            case let .refresh(next):
                let effects = syncCoreRefreshStep(self.refresh, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performRefresh(effect)
                }
            case let .refs(next):
                let effects = syncCoreRefsStep(self.refs, self.priorityHeld, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performRefs(effect)
                }
            case let .counters(next):
                let effects = syncCoreCountersStep(self.counters, next)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performCounters(effect)
                }
            case let .priority(next):
                if case .chainEnded = next {
                    // The chain's commit is judged with the resets its end started (fed before it).
                    self.refreshPriorityPending(force: true)
                }
                self.stepPriority(next)
            }
        }
        self.isDraining = false
        self.checkChannelSettled()
    }

    private func performHistory(_ effect: SyncCoreHistoryHostEffect) {
        switch effect {
        case let .send(token, entry, bounds):
            self.historyTokenEntries[token.n] = SyncCoreHistoryEntryKey(entry)
            if let viewEntry = self.shownOpenerEntries[SyncCoreHistoryEntryKey(entry)] {
                self.impl?.syncCoreHistorySend(self, token: token, viewEntry: viewEntry, bounds: bounds, preload: false)
            } else if let viewEntry = self.shownHistoryEntries[SyncCoreHistoryEntryKey(entry)] {
                self.impl?.syncCoreHistorySend(self, token: token, viewEntry: viewEntry, bounds: bounds, preload: false)
            } else if let viewEntry = self.shownThreadEntries[SyncCoreHistoryEntryKey(entry)] {
                self.impl?.syncCoreHistorySend(self, token: token, viewEntry: viewEntry, bounds: bounds, preload: false)
            } else if let viewEntry = self.shownPreloadEntries[SyncCoreHistoryEntryKey(entry)] {
                self.impl?.syncCoreHistorySend(self, token: token, viewEntry: viewEntry, bounds: bounds, preload: true)
            } else if let validation = self.shownValidations[SyncCoreHistoryEntryKey(entry)] {
                self.impl?.syncCoreHistoryValidationSend(self, token: token, validation: validation)
            } else {
                // Started for a want the views no longer show (its unwant is on its way): nothing to ask.
                self.queue.justDispatch { [weak self] in
                    self?.feedHistory(.answered(token: token, answer: .unavailable))
                }
            }
        case let .readCandidates(token, entry, closed, _, content):
            self.historyTokenEntries[token.n] = SyncCoreHistoryEntryKey(entry)
            if let box = content as? SyncCoreHistoryValidationBox {
                self.impl?.syncCoreHistoryValidationReadCandidates(self, token: token, closed: closed, box: box)
            } else {
                self.impl?.syncCoreHistoryReadCandidates(self, token: token, closed: closed, content: content)
            }
        case let .confirm(token, entry, batch, content):
            self.historyTokenEntries[token.n] = SyncCoreHistoryEntryKey(entry)
            if let box = content as? SyncCoreHistoryValidationBox {
                self.impl?.syncCoreHistoryValidationConfirm(self, token: token, batch: batch, box: box)
            } else {
                self.impl?.syncCoreHistoryConfirm(self, token: token, batch: batch, content: content)
            }
        case let .commit(token, plan):
            if let box = plan.content as? SyncCoreHistoryValidationBox {
                self.impl?.syncCoreHistoryValidationCommit(self, token: token, box: box)
            } else {
                self.impl?.syncCoreHistoryCommit(self, token: token, plan: plan)
            }
        case let .startTimer(token, millis):
            let n = token.n
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.historyTimers.removeValue(forKey: n)
                self.feedHistory(.timerFired(token: SyncCoreToken(n: n)))
            }, queue: self.queue)
            self.historyTimers[n] = timer
            timer.start()
        case let .cancel(token):
            Logger.shared.log("State", "SyncCoreHost: history fill \(token.n) cancelled")
            self.historyInFlight.removeValue(forKey: token.n)?.dispose()
            self.historyTokenEntries.removeValue(forKey: token.n)
        }
    }

    private func performChatList(_ effect: SyncCoreChatListEffect) {
        switch effect {
        case let .send(token, hole):
            if let entry = self.shownChatListHoles[SyncCoreChatListHoleKey(hole)] {
                self.impl?.syncCoreChatListSend(self, token: token, entry: entry)
            } else if let entry = SyncCoreChatListHoleKey(hole).entry {
                self.impl?.syncCoreChatListSend(self, token: token, entry: entry)
            }
        case let .commit(token, plan):
            self.impl?.syncCoreChatListCommit(self, token: token, plan: plan)
        case let .startTimer(token, millis):
            let n = token.n
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.chatListTimers.removeValue(forKey: n)
                self.feedChatList(.timerFired(token: SyncCoreToken(n: n)))
            }, queue: self.queue)
            self.chatListTimers[n] = timer
            timer.start()
        case let .cancel(token):
            self.chatListInFlight.removeValue(forKey: token.n)?.dispose()
        }
    }

    private func performTopicList(_ effect: SyncCoreTopicListEffect) {
        switch effect {
        case let .send(token, hole):
            let key = SyncCoreTopicListHoleKey(hole)
            self.impl?.syncCoreTopicListSend(self, token: token, entry: self.shownTopicListHoles[key] ?? key.entry)
        case let .confirm(token, hole, ids):
            self.impl?.syncCoreTopicListConfirm(self, token: token, hole: hole, ids: ids)
        case let .commit(token, plan):
            self.impl?.syncCoreTopicListCommit(self, token: token, plan: plan)
        case let .startTimer(token, millis):
            let n = token.n
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.topicListTimers.removeValue(forKey: n)
                self.feedTopicList(.timerFired(token: SyncCoreToken(n: n)))
            }, queue: self.queue)
            self.topicListTimers[n] = timer
            timer.start()
        case let .cancel(token):
            self.topicListInFlight.removeValue(forKey: token.n)?.dispose()
        }
    }

    private func performReadState(_ effect: SyncCoreReadStateEffect) {
        switch effect {
        case let .send(token, key, request):
            self.impl?.syncCoreReadStateSend(self, token: token, slot: SyncCoreReadStateSlot(key), request: request)
        case let .commit(token, plan):
            self.impl?.syncCoreReadStateCommit(self, token: token, plan: plan)
        case let .startTimer(token, millis):
            let n = token.n
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.readStateTimers.removeValue(forKey: n)
                self.feedReadState(.timerFired(token: SyncCoreToken(n: n)))
            }, queue: self.queue)
            self.readStateTimers[n] = timer
            timer.start()
        case let .cancel(token):
            self.readStateInFlight.removeValue(forKey: token.n)?.dispose()
        }
    }

    private func performCounters(_ effect: SyncCoreCountersEffect) {
        switch effect {
        case let .send(token, request):
            if case let .confirm(keys) = request {
                let counterKeys = keys.map(MessageCounterKey.init)
                if let topicKey = counterKeys.first(where: { $0.threadId != nil }) {
                    self.counterTopicConfirms[token.n] = (topicKey.peerId, Set(counterKeys))
                } else {
                    let topicPeers = Set(self.counterTopicConfirms.values.map(\.peerId))
                    if counterKeys.contains(where: { topicPeers.contains($0.peerId) }) {
                        self.heldCounterConfirms.append((token, request))
                        return
                    }
                }
            }
            self.impl?.syncCoreCountersSend(self, token: token, request: request)
        case let .commit(token, plan):
            switch plan {
            case let .confirmed(keys, _), let .rejected(.confirm(keys), _):
                let counterKeys = Set(keys.map(MessageCounterKey.init))
                if let request = self.counterTopicConfirms.first(where: { $0.value.keys == counterKeys }) {
                    self.counterTopicConfirms.removeValue(forKey: request.key)
                    self.counterTopicConfirms[token.n] = request.value
                }
            case .filled, .read, .rejected:
                break
            }
            self.impl?.syncCoreCountersCommit(self, token: token, plan: plan)
        case let .startTimer(token, millis):
            let n = token.n
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.countersTimers.removeValue(forKey: n)
                self.feedCounters(.timerFired(token: SyncCoreToken(n: n)))
            }, queue: self.queue)
            self.countersTimers[n] = timer
            timer.start()
        case let .cancel(token):
            self.countersInFlight.removeValue(forKey: token.n)?.dispose()
            self.heldCounterConfirms.removeAll(where: { $0.token.n == token.n })
            if self.counterTopicConfirms.removeValue(forKey: token.n) != nil {
                self.sendHeldCounterConfirms()
            }
        }
    }

    private func performOutbox(_ effect: SyncCoreOutboxEffect) {
        switch effect {
        case let .send(token, entry):
            self.impl?.syncCoreOutboxSend(self, token: token, entry: entry, runner: self.outboxRunners[entry.slot.tag])
        case let .commit(token, request, plan):
            let record = self.outboxRecords.removeValue(forKey: request.n)
            if let record {
                self.outboxCommitRemovals[record.slot, default: Set()].formUnion(record.tagLocalIndices)
            }
            self.impl?.syncCoreOutboxCommit(self, token: token, record: record, plan: plan)
        case let .startTimer(token, millis):
            let n = token.n
            if case let .added(entry, _)? = self.outboxStepInput {
                // A timer started while an entry is added is its slot's pre-send delay (`State.enqueue`).
                self.outboxDelayTimers[SyncCoreOutboxLogSlot(entry.slot)] = n
            }
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.outboxTimers.removeValue(forKey: n)
                self.outboxDelayTimers = self.outboxDelayTimers.filter { $0.value != n }
                self.feedOutbox(.timerFired(token: SyncCoreToken(n: n)))
            }, queue: self.queue)
            self.outboxTimers[n] = timer
            timer.start()
        case let .cancel(token):
            self.outboxRecords.removeValue(forKey: token.n)
            self.outboxInFlight.removeValue(forKey: token.n)?.dispose()
        }
    }

    private func performChannel(_ effect: SyncCoreChannelEffect) {
        switch effect {
        case let .readState(token, channel):
            if self.priorityHeld && !self.firstPageChannels.contains(channel.id) && syncCoreResetRead(channels: self.channels, token: token, channel: channel) {
                // The start of a reset of a channel off the first page is background (M7 decision 6): kept until the
                // release, or until the channel is on the first page.
                Logger.shared.log("State", "SyncCoreHost: channel \(channel.apiChannelId)'s reset waits for the first page")
                self.heldChannelEffects.append(effect)
                return
            }
            self.impl?.syncCoreChannelReadState(self, token: token, channelId: channel.apiChannelId)
        case let .send(token, request):
            self.impl?.syncCoreChannelSend(self, token: token, request: request)
        case let .commit(token, plan):
            self.impl?.syncCoreChannelCommit(self, token: token, plan: plan)
        case let .startTimer(token, millis):
            let n = token.n
            let timer = SignalKitTimer(timeout: Double(millis) / 1000.0, repeat: false, completion: { [weak self] in
                guard let self else {
                    return
                }
                self.channelTimers.removeValue(forKey: n)
                self.feedChannel(.timerFired(token: SyncCoreToken(n: n)))
                self.checkChannelSettled()
            }, queue: self.queue)
            self.channelTimers[n] = timer
            timer.start()
        case .resetsSettled:
            // Each reset delivered its own events when it committed.
            self.feed(.channelResetsEnded(events: nil))
        }
    }

    private func perform(_ effect: SyncCoreEffect) {
        switch effect {
        case let .startTimer(token, millis):
            self.startTimer(token, seconds: Double(millis) / 1000.0)
        case let .runCustom(token, id):
            self.runCustom(token, id: id)
        case let .barrierPassed(subscribers, incoming):
            self.passBarrier(subscribers: subscribers, incoming: incoming)
        case let .readPollInputs(token):
            self.impl?.syncCoreReadPollInputs(self, token: token)
        case let .send(token, request):
            self.impl?.syncCoreSend(self, token: token, request: request)
        case let .commit(token, plan):
            self.impl?.syncCoreCommit(self, token: token, plan: plan)
        case let .replayPrebuilt(token, finalState):
            if let box = finalState as? SyncCorePrebuiltBox {
                self.impl?.syncCoreReplayPrebuilt(self, token: token, box: box)
            } else {
                assertionFailure("replayPrebuilt without a prebuilt state")
            }
        case let .waitBeforeReset(token, n):
            self.impl?.syncCoreWaitBeforeReset(self, token: token, n: n)
        case let .resetAccount(token, pts):
            self.impl?.syncCoreResetAccount(self, token: token, pts: pts)
        case let .firstLaunchCommit(token, batch, state):
            self.impl?.syncCoreFirstLaunchCommit(self, token: token, batch: batch, state: state)
        case let .dispatch(token, events):
            self.impl?.syncCoreDispatch(self, token: token, events: syncCoreEvents(events))
        case let .endChain(token, events):
            self.impl?.syncCoreEndChain(self, token: token, events: syncCoreEvents(events))
            if self.kind == .mainApp {
                // The chain's differences moved the chat list's tops: the first page is read again, and the chain's
                // commit is fed once it is (with the resets its slices started), so it is never judged by the page read
                // at its start.
                self.impl?.syncCorePriorityReadFirstPage(self, thenChainEnded: self.chainGeneration)
            }
        case let .probe(token):
            self.impl?.syncCoreProbe(self, token: token)
        case let .status(status):
            if self.kind == .notificationExtension {
                // The extension shows no progress (its old path never touches `isUpdating`): the cycle's end answers
                // its poll.
                if case .idle = status {
                    let completions = self.pollCompletions
                    self.pollCompletions.removeAll()
                    for completion in completions {
                        completion()
                    }
                }
            } else {
                self.impl?.syncCoreStatus(status)
                switch status {
                case .catchingUp:
                    self.accountCatchingUp = true
                case .idle:
                    self.accountCatchingUp = false
                    // After `isUpdating` went false, so the runners' own wait is over.
                    let waiting = self.outboxWaitingForIdle
                    self.outboxWaitingForIdle.removeAll()
                    for (entry, pull) in waiting {
                        let slot = SyncCoreOutboxLogSlot(entry.slot)
                        if syncCoreOutboxStillShown(self.shownOutbox[slot.tag]?[slot], first: entry.first) {
                            self.feedOutbox(.added(entry: entry, pull: pull))
                        }
                    }
                }
            }
        }
    }

    private func startTimer(_ token: SyncCoreToken, seconds: Double) {
        let n = token.n
        let timer = SignalKitTimer(timeout: seconds, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.timers.removeValue(forKey: n)
            self.feed(.timerFired(token: SyncCoreToken(n: n)))
        }, queue: self.queue)
        self.timers[n] = timer
        timer.start()
    }

    /// `runCustom`: the next operation starts once the signal has ended. Not held, as on the old path: the signal
    /// forwards its caller's, which the caller disposes.
    private func runCustom(_ token: SyncCoreToken, id: UInt64) {
        let n = token.n
        guard let signal = self.customOperations.removeValue(forKey: id) else {
            assertionFailure("runCustom for an unknown custom operation \(id)")
            self.feed(.customDone(token: token))
            return
        }
        let _ = (signal |> deliverOn(self.queue)).start(completed: { [weak self] in
            self?.feed(.customDone(token: SyncCoreToken(n: n)))
        })
    }

    /// `runStateBarrier`'s end: each subscriber, in the order it joined, gets the incoming ids delivered meanwhile.
    private func passBarrier(subscribers: [UInt64], incoming: [AnyObject]) {
        var messageIds: [MessageId] = []
        for box in incoming {
            if let box = box as? SyncCoreIncomingBox {
                messageIds.append(contentsOf: box.messageIds)
            }
        }
        for id in subscribers {
            if let f = self.barrierSubscribers.removeValue(forKey: id) {
                f(messageIds)
            }
        }
    }

    /// From `Impl.deinit`: nothing more is fed or performed, every running effect is cancelled (a held request, a
    /// reset's backoff, a commit's network stage), and the subscribers are dropped uncalled, as the old path drops its
    /// queue.
    func tearDown() {
        self.isTornDown = true
        self.inbox.removeAll()
        for (_, disposable) in self.refreshInFlight {
            disposable.dispose()
        }
        self.refreshInFlight.removeAll()
        for (_, disposable) in self.refreshTails {
            disposable.dispose()
        }
        self.refreshTails.removeAll()
        for (_, entry) in self.refreshTimers {
            entry.timer.invalidate()
        }
        self.refreshTimers.removeAll()
        self.parkedLeases.removeAll()
        self.resumeHoldTimer?.invalidate()
        self.resumeHoldTimer = nil
        self.beforeStart.removeAll()
        self.firstLaunchPages.removeAll()
        for (_, disposable) in self.inFlight {
            disposable.dispose()
        }
        self.inFlight.removeAll()
        for (_, timer) in self.timers {
            timer.invalidate()
        }
        self.timers.removeAll()
        for (_, disposable) in self.channelInFlight {
            disposable.dispose()
        }
        self.channelInFlight.removeAll()
        for (_, timer) in self.channelTimers {
            timer.invalidate()
        }
        self.channelTimers.removeAll()
        for (_, disposable) in self.chatListInFlight {
            disposable.dispose()
        }
        self.chatListInFlight.removeAll()
        for (_, timer) in self.chatListTimers {
            timer.invalidate()
        }
        self.chatListTimers.removeAll()
        self.shownChatListHoles.removeAll()
        for (_, disposable) in self.topicListInFlight {
            disposable.dispose()
        }
        self.topicListInFlight.removeAll()
        for (_, timer) in self.topicListTimers {
            timer.invalidate()
        }
        self.topicListTimers.removeAll()
        self.shownTopicListHoles.removeAll()
        for (_, disposable) in self.readStateInFlight {
            disposable.dispose()
        }
        self.readStateInFlight.removeAll()
        for (_, timer) in self.readStateTimers {
            timer.invalidate()
        }
        self.readStateTimers.removeAll()
        self.storedReadStates.removeAll()
        for (_, disposable) in self.outboxInFlight {
            disposable.dispose()
        }
        self.outboxInFlight.removeAll()
        for (_, timer) in self.outboxTimers {
            timer.invalidate()
        }
        self.outboxTimers.removeAll()
        self.outboxRunners.removeAll()
        self.shownOutbox.removeAll()
        self.outboxCommitRemovals.removeAll()
        self.outboxRecords.removeAll()
        self.outboxDelayTimers.removeAll()
        for (_, disposable) in self.historyInFlight {
            disposable.dispose()
        }
        self.historyInFlight.removeAll()
        for (_, timer) in self.historyTimers {
            timer.invalidate()
        }
        self.historyTimers.removeAll()
        self.shownHistoryEntries.removeAll()
        self.latestHistoryEntries.removeAll()
        self.shownPreloadEntries.removeAll()
        self.latestPreloadEntries.removeAll()
        self.shownThreadEntries.removeAll()
        self.latestThreadEntries.removeAll()
        self.pendingViewUnwants.removeAll()
        self.pendingPreloadUnwants.removeAll()
        self.pendingThreadUnwants.removeAll()
        self.historyUnwantTimer?.invalidate()
        self.historyUnwantTimer = nil
        self.historyCommitWaiters.removeAll()
        self.historyTokenEntries.removeAll()
        for (_, timer) in self.priorityTimers {
            timer.invalidate()
        }
        self.priorityTimers.removeAll()
        self.heldChannelEffects.removeAll()
        self.withheldHistory.removeAll()
        self.withheldReadStates.removeAll()
        self.withheldOutbox.removeAll()
        self.outboxWaitingForIdle.removeAll()
        for (_, disposable) in self.refsInFlight {
            disposable.dispose()
        }
        self.refsInFlight.removeAll()
        for (_, timer) in self.refsTimers {
            timer.invalidate()
        }
        self.refsTimers.removeAll()
        self.refsWork.removeAll()
        self.refsGen.removeAll()
        self.withheldRefs.removeAll()
        for (_, disposable) in self.countersInFlight {
            disposable.dispose()
        }
        self.countersInFlight.removeAll()
        for (_, timer) in self.countersTimers {
            timer.invalidate()
        }
        self.countersTimers.removeAll()
        self.counterStatsDisposable.dispose()
        self.shownCounterKeys.removeAll()
        self.toldCounterStats.removeAll()
        self.storedReadAlls.removeAll()
        self.counterReadAllsSent.removeAll()
        self.counterFillRaces.removeAll()
        self.counterTopicConfirms.removeAll()
        self.heldCounterConfirms.removeAll()
        let counterFillWaiters = self.counterFillWaiters
        self.counterFillWaiters.removeAll()
        for (_, completions) in counterFillWaiters {
            for completion in completions {
                completion()
            }
        }
        self.refsDisposable.dispose()
        self.channelSettledWaiters.removeAll()
        self.foregroundDisposable.dispose()
        self.connectedDisposable.dispose()
        self.deferredCapTimer = nil
        self.customOperations.removeAll()
        self.barrierSubscribers.removeAll()
        self.pollCompletions.removeAll()
    }
}

/// The events behind an effect's handles, as one value: `union(with:)` in order, as the old path builds a chain's.
private func syncCoreEvents(_ handles: [AnyObject]) -> AccountFinalStateEvents {
    var events = AccountFinalStateEvents()
    for handle in handles {
        if let box = handle as? SyncCoreEventsBox {
            events = events.union(with: box.events)
        } else {
            assertionFailure("an event handle that is not a SyncCoreEventsBox")
        }
    }
    return events
}

private extension SyncCoreInput {
    /// The token an answer carries.
    var token: SyncCoreToken? {
        switch self {
        case let .pollInputs(token, _), let .answered(token, _), let .committed(token, _), let .resetDone(token, _),
            let .dispatched(token, _), let .chainEnded(token, _):
            return token
        case let .timerFired(token), let .customDone(token), let .probed(token):
            return token
        case .launched, .storeChanged, .pushed, .channelResetsEnded, .customAdded, .barrierAdded, .barrierRemoved,
            .prebuiltAdded:
            return nil
        }
    }
}

private extension SyncCoreChannelInput {
    /// The token an answer carries.
    var token: SyncCoreToken? {
        switch self {
        case let .stateRead(token, _), let .answered(token, _, _), let .committed(token, _), let .timerFired(token):
            return token
        case .pushed, .resetAsked, .sighted, .watched, .unwatched, .opened, .storeChanged:
            return nil
        }
    }
}

/// Whether a kept outbox entry (`first`, the index the host fed: `max(0, tagLocalIndex)`) is still among the slot's shown
/// log indices. A negative log index was fed as 0, so 0 also matches a negative one (the owner: "Add a guard"): such an
/// entry is still given at the release.
func syncCoreOutboxStillShown(_ shown: Set<Int32>?, first: UInt64) -> Bool {
    guard let shown else {
        return false
    }
    if shown.contains(Int32(clamping: first)) {
        return true
    }
    return first == 0 && shown.contains(where: { $0 < 0 })
}

/// What an account input may start a catch-up chain for (the launch timeline's `chainStart`): only inputs that queue a
/// poll name one, the launch's `launched`, a push with a session reset, any other push (a gap, `updatesTooLong`); nil
/// for the rest (the foreground's `storeChanged` and a custom operation start no poll, so a later chain must not carry
/// them). The host keeps the latest until a chain starts, a push without a reset never replacing another cause; a chain
/// started with none kept is a `restart`. A session reset that queues no poll (one the poll in flight covers, launch
/// sync time Part 2) must name no cause either, or the next unrelated chain would carry it.
func syncCoreChainCause(_ input: SyncCoreInput) -> LaunchSyncChainCause? {
    switch input {
    case .launched:
        return .launch
    case let .pushed(groups, _):
        if groups.contains(where: { group in
            if case .reset = group {
                return true
            } else {
                return false
            }
        }) {
            return .sessionReset
        }
        if !groups.isEmpty && groups.allSatisfy({ group in
            if case .coveredReset = group {
                return true
            } else {
                return false
            }
        }) {
            // A reset the running poll answers queues no poll.
            return nil
        }
        return .pushGap
    default:
        return nil
    }
}
