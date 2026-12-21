import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

private typealias SignalKitTimer = SwiftSignalKit.Timer

/// The one machine's host (`ios_lean_sync_core` 2, `LeanSyncCoreVariant.oneMachine`; the one machine's phase B,
/// `docs/superpowers/specs/2026-11-27-two-way-sync-machine-design.md`): `SyncCoreHost` with its eleven machines replaced
/// by the one step (`SyncCore/One/`, `syncCoreOneStep`), which keeps the inbox in Lean (R4): an input is posted with a
/// tag naming it (`PendingTag`), the inbox's head is read back before it runs (the recorder, the chain's cause, the
/// outbox's step input, as `SyncCoreHost` reads its queue's head) and each `run` steps it by its machine. Everything else
/// is `SyncCoreHost`'s, copied: phase B's tasks 4 to 8 move its glue into the one step, group by group, deleting it
/// here. The test knobs stay `SyncCoreHost`'s statics (`priorityCapMillis`, `refreshTimeScale`, `refreshClock`,
/// `storesFirst`, `historyUnwantGrace`), so a test sets one knob for both hosts.
final class SyncCoreHost2: SyncCoreHosting {
    /// An input as the host posts it, and its tag in the one machine's inbox (read back by `syncCoreOneHead`).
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

        /// `domain`'s timer `token`, fired by the one step (`Head.fired`).
        static func timerFired(_ domain: SyncCoreOneDomain, _ token: SyncCoreToken) -> Pending {
            switch domain {
            case .account:
                return .account(.timerFired(token: token))
            case .channels:
                return .channel(.timerFired(token: token))
            case .chatList:
                return .chatList(.timerFired(token: token))
            case .history:
                return .history(.timerFired(token: token))
            case .topicList:
                return .topicList(.timerFired(token: token))
            case .readState:
                return .readState(.timerFired(token: token))
            case .outbox:
                return .outbox(.timerFired(token: token))
            case .priority:
                return .priority(.timerFired(token: token))
            case .refs:
                return .refs(.timerFired(token: token))
            case .counters:
                return .counters(.timerFired(token: token))
            case .refresh:
                return .refresh(.timerFired(token: token))
            }
        }

        init(_ input: SyncCoreSyncInput) {
            switch input {
            case let .account(input):
                self = .account(input)
            case let .channels(input):
                self = .channel(input)
            case let .chatList(input):
                self = .chatList(input)
            case let .history(input):
                self = .history(input)
            case let .topicList(input):
                self = .topicList(input)
            case let .readState(input):
                self = .readState(input)
            case let .outbox(input):
                self = .outbox(input)
            case let .priority(input):
                self = .priority(input)
            case let .refs(input):
                self = .refs(input)
            case let .counters(input):
                self = .counters(input)
            case let .refresh(input):
                self = .refresh(input)
            }
        }

        var syncInput: SyncCoreSyncInput {
            switch self {
            case let .account(input):
                return .account(input: input)
            case let .channel(input):
                return .channels(input: input)
            case let .chatList(input):
                return .chatList(input: input)
            case let .history(input):
                return .history(input: input)
            case let .topicList(input):
                return .topicList(input: input)
            case let .readState(input):
                return .readState(input: input)
            case let .outbox(input):
                return .outbox(input: input)
            case let .priority(input):
                return .priority(input: input)
            case let .refs(input):
                return .refs(input: input)
            case let .counters(input):
                return .counters(input: input)
            case let .refresh(input):
                return .refresh(input: input)
            }
        }
    }

    private final class PendingTag {
        let pending: Pending

        init(_ pending: Pending) {
            self.pending = pending
        }
    }

    private let queue: Queue
    weak var impl: AccountStateManager.Impl?
    /// The app's core, or the notification extension's (`standalonePollDifference`), which polls only.
    let kind: SyncCorePolicyKind
    /// The one machine (`SyncCore/One/`): the eleven machines, their glue as it moves into Lean, and the inbox.
    private let one: SyncCoreOneMachineRef
    private var countersInFlight: [UInt64: MetaDisposable] = [:]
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
    private var refreshLaunched = false
    private var refreshInFlight: [UInt64: MetaDisposable] = [:]
    /// What a refresh still runs after its outcome (an entry's downloads), by its token: removed when it ends, disposed
    /// by `tearDown()`. Not in flight: the machine's slot is free and the host settled without it.
    private var refreshTails: [UInt64: MetaDisposable] = [:]
    /// The persisted follow-ups as last read (`pendingSyncReferences`, `pendingForumThreadInfos`), each with its key and
    /// the generation it was fed at; each key's latest generation.
    private var refsWork: [SyncCoreRefsIdentity: (slot: SyncCoreRefsSlot, gen: UInt64, work: SyncCoreRefsWork)] = [:]
    private var refsGen: [SyncCoreRefsSlot: UInt64] = [:]
    private let refsDisposable = MetaDisposable()
    /// The skeletons of sources waiting for a reference (the bubbles read them), shared with the manager.
    let refsSkeletons: SyncCoreRefsSkeletons
    /// The last 4096 inputs and their effects, structure only (`SyncCoreRecorder`), for a bug report.
    let recorder: SyncCoreRecorder

    private var isDraining = false
    private var isTornDown = false
    /// The first `reset()` has run. Before it nothing is pushed (decision 9): the launch's poll covers it, as for
    /// `addUpdates` before it (Q8).
    private(set) var isLaunched = false

    /// What an effect started and still runs (a read, a request, a commit, the barrier's probe), by the token its
    /// answer carries: removed when that answer is fed, disposed by `tearDown()`.
    private var inFlight: [UInt64: MetaDisposable] = [:]
    /// The one timer (Task 8): every machine's timers are the one step's (`SyncCore/One/Timers.lean`), which tells the
    /// earliest deadline of each clock when it changes (`wake`); this fires at the earlier of them, the connected one
    /// counted only while connected, and wakes the step.
    private var wakeTimer: SignalKitTimer?
    private var wakeUp: UInt64?
    private var wakeConnected: UInt64?
    /// The channel machine's, by its own tokens.
    private var channelInFlight: [UInt64: MetaDisposable] = [:]
    /// The chat-list machine's, by its own tokens.
    private var chatListInFlight: [UInt64: MetaDisposable] = [:]
    /// The chat-list holes the views show (`ManagedChatListHoles`' entries), by the key the machine knows them by.
    private(set) var shownChatListHoles: [SyncCoreChatListHoleKey: ChatListHolesEntry] = [:]
    private var topicListInFlight: [UInt64: MetaDisposable] = [:]
    /// The topic-list holes the views show (`managedForumTopicListHoles`' entries), by the key the machine knows them by.
    private(set) var shownTopicListHoles: [SyncCoreTopicListHoleKey: ForumTopicListHolesEntry] = [:]
    private var readStateInFlight: [UInt64: MetaDisposable] = [:]
    /// The read-state operations the store holds, by slot, as last fed (`managedSynchronizePeerReadStates`: the chats';
    /// `managedThreadReadPushes`: the threads'): only a changed one is fed again.
    private var storedReadStates: [SyncCoreReadStateSlot: SyncCoreReadStateStored] = [:]
    private var outboxInFlight: [UInt64: MetaDisposable] = [:]
    /// The loops running on the core path, each with its request code (`syncCoreOutboxLoop`).
    private var outboxRunners: [SyncCoreOutboxTag: SyncCoreOutboxRunner] = [:]
    /// Each tag's stored entries as last fed, by slot: an entry new here is `added`, a slot gone `removed`.
    private var shownOutbox: [SyncCoreOutboxTag: [SyncCoreOutboxLogSlot: Set<Int32>]] = [:]
    /// The entries this host's commits remove: a slot that goes because of them is not `removed`.
    private var outboxCommitRemovals: [SyncCoreOutboxLogSlot: Set<Int32>] = [:]
    /// The host's record of each answer, by its request's token, until the commit that names it (ruling 2).
    private var outboxRecords: [UInt64: SyncCoreOutboxRecord] = [:]
    /// The history machine's, by its own tokens.
    private var historyInFlight: [UInt64: MetaDisposable] = [:]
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
    /// Called when a fill of the entry ends (its commit, applied, stale or guarded, or a definite failure, or a request
    /// that cannot be built): `Tests/StateSync`' truth sessions.
    private var historyCommitWaiters: [(entry: MessageHistoryHolesViewEntry, f: () -> Void)] = []
    /// The entry each history effect in flight was for, by its token: a definite failure ends that entry's fill.
    private var historyTokenEntries: [UInt64: SyncCoreHistoryEntryKey] = [:]
    /// Where the history fills register what their messages reference (the views draw it as loading).
    private(set) var historyPendingReferences: PendingMessageReferences?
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
    /// The time connected (the step's `connected` clock): the uptime summed over the connections that ended, and the
    /// uptime the current one began at.
    private var isNetworkConnected = false
    private var connectedBefore: Double = 0.0
    private var connectedSince: Double?
    private var lastForeground: Bool?
    /// The extension's polls waiting for the cycle to end.
    private var pollCompletions: [() -> Void] = []

    /// The one step's hold of `background` (the priority machine's, or the first launch's until the first release:
    /// `SyncCore/One/Hold.lean`), which keeps what it holds.
    var priorityHeld: Bool {
        return syncCoreOneProbe(s: self.one).held
    }
    private(set) var priorityPhase: SyncCorePriorityStatus = .catchingUp
    /// What may start the next chain, for the launch timeline (`syncCoreChainCause`); taken when a chain starts.
    private var pendingChainCause: LaunchSyncChainCause?
    /// Holds the cap's timer released: `Tests/StateSync`.
    private(set) var priorityCapReleases = 0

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
        let policy = SyncCorePolicy(gapWaitMillis: UInt64((gapWaitTimeout * 1000.0).rounded()), kind: kind)
        let channelLimit: UInt64
        #if DEBUG
        channelLimit = 2
        #else
        channelLimit = 100
        #endif
        self.one = syncCoreOneInitial(config: SyncCoreOneConfig(
            kind: kind,
            gapWaitMillis: UInt64((gapWaitTimeout * 1000.0).rounded()),
            channelLimit: channelLimit,
            capMillis: SyncCoreHost.priorityCapMillis,
            refreshScalePerMille: UInt64((SyncCoreHost.refreshTimeScale * 1000.0).rounded())
        ))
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
        // The account's launch; the first holds background work until the first release and may launch the refresh
        // machine (`SyncCore/One/Hold.lean`).
        self.postHost(.launched)
        if isFirst {
            self.impl?.syncCoreReadOwedChannelResets(self)
            if self.kind == .mainApp {
                self.impl?.syncCoreWatchRefs(self, disposable: self.refsDisposable)
            }
        }
    }

    /// The account handed over what the refresh machine's executors need: it launches with the core (now, if the core
    /// already launched).
    func enableRefresh() {
        assert(self.queue.isCurrent())
        self.postHost(.refreshEnabled)
    }

    /// The first stored state the host learns of (M8a): the other machines start, each input the one step kept for them
    /// going to its machine in the order it came, each once the inbox is empty. An install with a stored state starts
    /// them at the launch's read.
    /// After a reset's write, which rebuilt the chat list, `storedChatListHoles` are the holes the store has: a kept want
    /// of a hole the write removed is not given (the model's chat-list machine starts with no want at that write, and a
    /// want the store no longer has is unwanted), so its page is not asked; the views want their new holes as they show
    /// them.
    func startOthers(storedChatListHoles: Set<SyncCoreChatListHoleKey>? = nil) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        if !syncCoreOneProbe(s: self.one).started {
            Logger.shared.log("State", "SyncCoreHost: a state is stored; the other machines start")
        }
        // The one step keeps the inputs and gives them, each when the inbox is empty (`SyncCore/One/Start.lean`).
        let holes = storedChatListHoles.map { keys in
            keys.map { SyncCoreChatListHole(folder: $0.folder, index: SyncCoreChatListHoleIndex(timestamp: $0.timestamp, messageId: $0.messageId, peer: $0.peer)) }
        }
        self.performOne(self.stepOne(.host(x: .storedStateRead(hasState: true, chatListHoles: holes))))
        self.drain()
    }

    /// A difference commit's channels on the extension's core: reset at once, outside any context (the extension's
    /// machine emits no `endChain`); its poll waits for them (`syncCoreStandalonePoll`).
    func resetChannelsNow(_ channelIds: [Int64]) {
        assert(self.queue.isCurrent())
        self.postHost(.namedResets(channels: channelIds.map(SyncCoreChannelId.init), tops: [], fromAccount: false))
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
        // Each asked once in this core's life (`SyncCore/One/Coordinator.lean`).
        self.postHost(.owedResets(channels: channelIds.map(SyncCoreChannelId.init)))
    }

    /// A getDifference commit named these channels for a reset: the channel machine's context takes them at once
    /// (`resetAsked … true`), beside the chain's next slice. Ranked into the first page by the tops their updates carried
    /// (`tops`) first, so that the resets of those on it are not held.
    func askChannelResets(_ channelIds: [Int64], tops: [Int64: SyncCoreChannelTop] = [:]) {
        assert(self.queue.isCurrent())
        // Each once, in the order named, and on the first page by its top (`SyncCore/One/Launch.lean`).
        let ranked = tops.sorted(by: { $0.key < $1.key }).map { channelId, top in
            SyncCoreOneChannelTop(channel: SyncCoreChannelId(channelId), rank: syncCoreOneRank(syncCoreChannelTopIndex(channelId, top)), stored: top.stored)
        }
        self.postHost(.namedResets(channels: channelIds.map(SyncCoreChannelId.init), tops: ranked, fromAccount: true))
    }

    /// The executors hand a page's channel positions over with its commit (`pageCommitted`).
    var observes: Bool {
        return true
    }

    /// A chat-list or topic-list page committed, with the positions of the channels it carried: the one step observes
    /// each, then gives the commit, one at a time (`SyncCore/One/Coordinator.lean`).
    func pageCommitted(_ commit: SyncCoreSyncInput, positions: [SyncCoreOnePosition]) {
        assert(self.queue.isCurrent())
        if self.isTornDown {
            return
        }
        // As `feedChatList` and `feedTopicList` do for a commit: its request is no longer in flight.
        switch commit {
        case let .chatList(input):
            if case let .committed(token, _) = input {
                self.chatListInFlight.removeValue(forKey: token.n)
            }
        case let .topicList(input):
            if case let .committed(token, _) = input {
                self.topicListInFlight.removeValue(forKey: token.n)
            }
        default:
            break
        }
        self.postHost(.pageCommitted(commit: commit, tag: PendingTag(Pending(commit)), positions: positions))
    }

    /// `endChain`: whether the channel machine's context still waits for a reset the chain's slices started (the
    /// shared executor's question; this host has the one step answer it, `chainEnded`).
    func chainEndTaken() -> Bool {
        assert(self.queue.isCurrent())
        return syncCoreOneChannelContextPending(s: self.one)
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
            // The refresh machine held until the resume's catch-up releases (or the cap of connected time passes
            // without one); a refresh period that passed in wall-clock time while the app was away fires, the others
            // run to their wall-clock deadline (the one step's, `SyncCore/One/Step.lean`).
            self.postHost(.foreground)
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
            // Each slot's pre-send delay fires now (the one step keeps which timer is whose).
            self.postHost(.outboxFlush(slots: current.keys.map(\.lean)))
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
        let key = SyncCoreHistoryEntryKey(syncCoreHistoryEntry(viewEntry, space: space, occupied: occupied))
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

    /// The machine's entries of `entries`.
    private func historyKeys<S: Sequence>(_ entries: S) -> [SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry] where S.Element == MessageHistoryHolesViewEntry {
        var shown: [SyncCoreHistoryEntryKey: MessageHistoryHolesViewEntry] = [:]
        for viewEntry in entries {
            let hole: MessageHistoryViewPeerHole
            switch viewEntry.hole {
            case let .peer(peerHole):
                hole = peerHole
            }
            let space = self.historySpace(SyncCoreHistorySpace(namespace: hole.namespace, space: viewEntry.space))
            shown[SyncCoreHistoryEntryKey(syncCoreHistoryEntry(viewEntry, space: space))] = viewEntry
        }
        return shown
    }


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
        let views = self.historyKeys(self.latestHistoryEntries)
        let preloads = self.historyKeys(self.latestPreloadEntries)
        let threads = self.historyKeys(self.latestThreadEntries.values)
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
        case .wanted, .unwanted:
            // Held and withdrawn wants are the one step's (`SyncCore/One/Hold.lean`).
            break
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
        self.feedRefs(.wanted(key: slot.key, gen: gen, visible: visible))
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
        }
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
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
        case .added, .removed:
            // Held entries and those waiting for the account's idle are the one step's (`SyncCore/One/Hold.lean`).
            break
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
        // Ranked with the chain's named channels, given to the priority machine with its channels' work
        // (`SyncCore/One/Launch.lean`); the chain's commit after the kept channel effects, as before.
        let ranked = entries.map { entry in
            SyncCoreOnePageEntry(
                channel: entry.peerId.namespace == Namespaces.Peer.CloudChannel ? SyncCoreChannelId(entry.peerId.id._internalGetInt64Value()) : nil,
                rank: syncCoreOneRank(entry.index)
            )
        }
        self.postHost(.firstPage(entries: ranked, holeAbove: holeAbove))
        if let generation = thenChainEnded {
            self.postHost(.firstPageChainEnd(chain: UInt64(generation)))
        }
    }

    private func performPriority(_ effect: SyncCorePriorityEffect) {
        switch effect {
        case .hold:
            // What it holds is the one step's (`SyncCore/One/Hold.lean`).
            Logger.shared.log("State", "SyncCoreHost: a catch-up holds background work")
        case let .release(_, capped):
            // The release's sequence follows from the one step (`released`).
            Logger.shared.log("State", "SyncCoreHost: background work released\(capped ? " by the 10 s cap" : "")")
        case let .status(status):
            Logger.shared.log("State", "SyncCoreHost: priority status \(status)")
            self.priorityPhase = status
            self.impl?.syncCorePriorityStatus(status)
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
        }
    }

    /// The account's connection (fed from `launch`'s `connected`): the step's connected clock runs while it lasts (the
    /// priority cap and a refresh lease count it), and the one timer counts the connected deadline only then.
    func networkConnectedChanged(_ connected: Bool) {
        assert(self.queue.isCurrent())
        let now = ProcessInfo.processInfo.systemUptime
        if connected, self.connectedSince == nil {
            self.connectedSince = now
        } else if !connected, let since = self.connectedSince {
            self.connectedBefore += max(0.0, now - since)
            self.connectedSince = nil
        }
        self.isNetworkConnected = connected
        if self.isTornDown {
            return
        }
        self.postHost(.connected(on: connected))
        self.armWake()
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
        if self.channelReads == 0 && syncCoreOneProbe(s: self.one).keptChannelEffects == 0 && self.channelInFlight.isEmpty && self.chatListInFlight.isEmpty && self.historyInFlight.isEmpty && self.topicListInFlight.isEmpty && self.readStateInFlight.isEmpty && self.refsInFlight.isEmpty && self.refreshInFlight.isEmpty && self.countersInFlight.isEmpty && self.heldCounterConfirms.isEmpty && syncCoreOneProbe(s: self.one).pendingEmpty {
            let timersIdle = syncCoreOneProbe(s: self.one).settleTimers == 0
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

    /// Posts `pending` (before the first state the one step keeps or drops what is not the account's or the priority
    /// machine's: `SyncCore/One/Start.lean`) and drains the inbox.
    private func enqueue(_ pending: Pending) {
        self.performOne(self.stepOne(.post(x: pending.syncInput, tag: PendingTag(pending))))
        self.drain()
    }

    /// The one step's effects of a post or a host input.
    private func performOne(_ effects: [SyncCoreOneEffect]) {
        for effect in effects {
            if self.isTornDown {
                break
            }
            self.performRun(effect)
        }
    }

    /// `input` to the one step, then the inbox drained.
    private func postHost(_ input: SyncCoreOneHostInput) {
        self.performOne(self.stepOne(.host(x: input)))
        self.drain()
    }

    /// One of the one step's effects: a machine's to its executor, the glue's where the host acts on it.
    private func performRun(_ effect: SyncCoreOneEffect) {
        switch effect {
        case let .machine(machineEffect):
            switch machineEffect {
            case let .account(effect):
                self.perform(effect)
            case let .channels(effect):
                self.performChannel(effect)
            case let .chatList(effect):
                self.performChatList(effect)
            case let .history(effect):
                self.performHistory(effect)
            case let .topicList(effect):
                self.performTopicList(effect)
            case let .readState(effect):
                self.performReadState(effect)
            case let .outbox(effect):
                self.performOutbox(effect)
            case let .priority(effect):
                self.performPriority(effect)
            case let .refs(effect):
                self.performRefs(effect)
            case let .counters(effect):
                self.performCounters(effect)
            case let .refresh(effect):
                self.performRefresh(effect)
            }
        case .more:
            break
        case .readStoredStateForStart:
            // A core that is never launched (a supplementary account's, or one the app drops as a duplicate) never
            // reads its poll inputs, and starts the other machines from this read.
            self.impl?.syncCoreReadStoredStateForStart(self)
        case let .chainEnded(token, taken):
            // The one step read the channel machine's context right after the chain's end (`Coordinator.lean`).
            let endPts = self.chainEndPts.map { "\($0)" } ?? "none"
            Logger.shared.log("State", "SyncCoreHost: chain ended, pts \(endPts), channel resets running \(taken)")
            self.chainEndPts = nil
            self.feed(.chainEnded(token: token, taken: taken))
        case .channelResetsEnded:
            // Each reset delivered its own events when it committed.
            self.feed(.channelResetsEnded(events: nil))
        case .chainStarted:
            // The launch timeline names what started it (`LaunchSyncTimeline`).
            self.impl?.network.launchTimeline?.noteChainStart(self.pendingChainCause ?? .restart)
            self.pendingChainCause = nil
        case let .readFirstPage(chain):
            // The launch's (the page decides which owed resets wait), and every chain's end (then its commit).
            self.impl?.syncCorePriorityReadFirstPage(self, thenChainEnded: chain.map { Int($0) })
        case let .reoffer(x):
            // A kept want, as the store holds it now (one withdrawn meanwhile is not given).
            switch x {
            case let .history(source, entry):
                self.feedHistory(.wanted(source: source, entry: entry))
            case let .readState(key):
                let slot = SyncCoreReadStateSlot(key)
                if let stored = self.storedReadStates[slot] {
                    self.feedStoredReadState(slot, stored)
                }
            case let .refs(key):
                self.feedRefsWant(SyncCoreRefsSlot(key))
            case let .outbox(entry, pull):
                let slot = SyncCoreOutboxLogSlot(entry.slot)
                if syncCoreOutboxStillShown(self.shownOutbox[slot.tag]?[slot], first: entry.first) {
                    self.feedOutbox(.added(entry: entry, pull: pull))
                }
            }
        case let .refreshLaunched(held):
            self.refreshLaunched = true
            self.feedRefresh(.launched(held: held))
        case let .refreshHeld(on):
            self.feedRefresh(.held(on: on))
        case let .released(capped):
            if capped {
                self.priorityCapReleases += 1
            }
        case .wake:
            // Taken by `stepOne`, whatever path performs the step's effects.
            break
        }
    }

    /// Runs the inbox until it is empty, each input's effects performed before the next (an input posted meanwhile
    /// joins the inbox).
    private func drain() {
        if self.isDraining {
            return
        }
        self.isDraining = true
        while !self.isTornDown, let head = self.inboxHead() {
            let pending: Pending
            switch head {
            case let .posted(posted):
                pending = posted
            case let .made(domain):
                self.runMade(domain)
                continue
            }
            switch pending {
            case let .account(next):
                self.recorder.recordInput(next)
                let oneEffects = self.runHeadEffects()
                let effects = oneEffects.compactMap(\.machineEffect).compactMap(\.account)
                self.recorder.recordEffects(effects)
                if self.kind == .mainApp {
                    if let cause = syncCoreChainCause(next), self.pendingChainCause == nil || cause != .pushGap {
                        self.pendingChainCause = cause
                    }
                    // The pre-scan of the step's effects (the priority machine's `idle` and a chain's start, before any
                    // effect is performed) is the one step's (`SyncCore/One/Launch.lean`).
                }
                for effect in oneEffects {
                    if self.isTornDown {
                        break
                    }
                    self.performRun(effect)
                }
            case .channel:
                let effects = self.runHeadEffects()
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performRun(effect)
                }
            case .chatList:
                let effects = self.runHead().compactMap(\.chatList)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performChatList(effect)
                }
            case .history:
                let effects = self.runHead().compactMap(\.history)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performHistory(effect)
                }
            case .topicList:
                let effects = self.runHead().compactMap(\.topicList)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performTopicList(effect)
                }
            case .readState:
                let effects = self.runHead().compactMap(\.readState)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performReadState(effect)
                }
            case .outbox:
                let effects = self.runHead().compactMap(\.outbox)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performOutbox(effect)
                }
            case .refresh:
                let effects = self.runHead().compactMap(\.refresh)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performRefresh(effect)
                }
            case .refs:
                let effects = self.runHead().compactMap(\.refs)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performRefs(effect)
                }
            case .counters:
                let effects = self.runHead().compactMap(\.counters)
                for effect in effects {
                    if self.isTornDown {
                        break
                    }
                    self.performCounters(effect)
                }
            case .priority:
                // A chain's commit is judged with the page's channels' work as it is now: the one step's.
                for effect in self.runHeadEffects() {
                    if self.isTornDown {
                        break
                    }
                    self.performRun(effect)
                }
            }
        }
        self.isDraining = false
        self.checkChannelSettled()
    }

    /// The inbox's head as the host posted it: its own value, read back from its tag.
    /// The inbox's head: an input the host posted (its own value, read back from its tag), or one the step made.
    private enum InboxHead {
        case posted(Pending)
        case made(SyncCoreOneDomain)
    }

    private func inboxHead() -> InboxHead? {
        guard let head = syncCoreOneHead(s: self.one) else {
            return nil
        }
        switch head {
        case let .posted(tag):
            guard let tag = tag as? PendingTag else {
                preconditionFailure("SyncCoreHost2: an inbox tag that is not the host's")
            }
            return .posted(tag.pending)
        case .launched:
            return .posted(.account(.launched))
        case let .made(domain):
            return .made(domain)
        case let .fired(domain, token):
            // As the host posted a fire from its timer before Task 8: the recorder and each domain's performing alike.
            return .posted(.timerFired(domain, token))
        }
    }

    /// Steps the inbox's head by its machine; its machine's effects alone.
    private func runHead() -> [SyncCoreOneMachineEffect] {
        return self.runHeadEffects().compactMap(\.machineEffect)
    }

    /// Steps the inbox's head by its machine; every effect of the step, the glue's among the machine's, in order.
    private func runHeadEffects() -> [SyncCoreOneEffect] {
        return self.stepOne(.run)
    }

    /// An input the step made (a page's observed channel position, a reset the host named, the priority machine's
    /// first page and chain end): its effects, in order.
    private func runMade(_ domain: SyncCoreOneDomain) {
        for effect in self.runHeadEffects() {
            if self.isTornDown {
                break
            }
            self.performRun(effect)
        }
    }

    /// The step's clocks (R1): the wall clock refresh keeps its deadlines in, the uptime, and the time connected (the
    /// uptime summed while `Network.connectionStatus` is updating or online), in milliseconds.
    private func oneClock() -> SyncCoreOneClock {
        let up = ProcessInfo.processInfo.systemUptime
        var connected = self.connectedBefore
        if let since = self.connectedSince {
            connected += max(0.0, up - since)
        }
        return SyncCoreOneClock(
            wall: UInt64(max(0.0, SyncCoreHost.refreshClock()) * 1000.0),
            up: UInt64(up * 1000.0),
            connected: UInt64(connected * 1000.0)
        )
    }

    /// One step of the one machine at the clocks now (every step goes through here): its effects but the wake (the
    /// last, when the earliest deadlines changed), which re-arms the one timer.
    private func stepOne(_ input: SyncCoreOneInput) -> [SyncCoreOneEffect] {
        var effects = syncCoreOneStep(self.one, self.oneClock(), input)
        if case let .wake(up, connected)? = effects.last {
            effects.removeLast()
            self.wakeUp = up
            self.wakeConnected = connected
            self.armWake()
        }
        return effects
    }

    /// The one timer, armed for the earlier of the step's earliest deadlines: uptime's, and connected time's only while
    /// connected (offline it stands still). At its fire the step is woken; when that changes no deadline (one fell due
    /// just after the timer), it is armed again for them.
    private func armWake() {
        self.wakeTimer?.invalidate()
        self.wakeTimer = nil
        if self.isTornDown {
            return
        }
        let clock = self.oneClock()
        var wait: UInt64?
        if let up = self.wakeUp {
            wait = up > clock.up ? up - clock.up : 0
        }
        if self.isNetworkConnected, let connected = self.wakeConnected {
            let left = connected > clock.connected ? connected - clock.connected : 0
            wait = min(wait ?? left, left)
        }
        guard let wait else {
            return
        }
        // A millisecond more: the clocks are whole milliseconds, truncated.
        let timer = SignalKitTimer(timeout: Double(wait + 1) / 1000.0, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.wakeTimer = nil
            self.postHost(.wake)
            if self.wakeTimer == nil {
                self.armWake()
            }
        }, queue: self.queue)
        self.wakeTimer = timer
        timer.start()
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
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
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
        case let .cancel(token):
            self.outboxRecords.removeValue(forKey: token.n)
            self.outboxInFlight.removeValue(forKey: token.n)?.dispose()
        }
    }

    private func performChannel(_ effect: SyncCoreChannelEffect) {
        switch effect {
        case let .readState(token, channel):
            self.impl?.syncCoreChannelReadState(self, token: token, channelId: channel.apiChannelId)
        case let .send(token, request):
            self.impl?.syncCoreChannelSend(self, token: token, request: request)
        case let .commit(token, plan):
            self.impl?.syncCoreChannelCommit(self, token: token, plan: plan)
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
        case .resetsSettled:
            // The one step gives it as `channelResetsEnded` (`SyncCore/One/Coordinator.lean`).
            break
        }
    }

    private func perform(_ effect: SyncCoreEffect) {
        switch effect {
        case .startTimer:
            // Kept by the one step (`SyncCore/One/Timers.lean`): never given to the host.
            break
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
        case .endChain:
            // The chain's `taken` and, on the main app, the first page's read again (then the chain's commit) come from
            // the one step right after this effect (`chainEnded`, `readFirstPage`).
            break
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
                // What waited for the idle is offered after it (`SyncCore/One/Hold.lean`).
                self.impl?.syncCoreStatus(status)
            }
        }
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
        for (_, disposable) in self.refreshInFlight {
            disposable.dispose()
        }
        self.refreshInFlight.removeAll()
        for (_, disposable) in self.refreshTails {
            disposable.dispose()
        }
        self.refreshTails.removeAll()
        self.firstLaunchPages.removeAll()
        for (_, disposable) in self.inFlight {
            disposable.dispose()
        }
        self.inFlight.removeAll()
        self.wakeTimer?.invalidate()
        self.wakeTimer = nil
        for (_, disposable) in self.channelInFlight {
            disposable.dispose()
        }
        self.channelInFlight.removeAll()
        for (_, disposable) in self.chatListInFlight {
            disposable.dispose()
        }
        self.chatListInFlight.removeAll()
        self.shownChatListHoles.removeAll()
        for (_, disposable) in self.topicListInFlight {
            disposable.dispose()
        }
        self.topicListInFlight.removeAll()
        self.shownTopicListHoles.removeAll()
        for (_, disposable) in self.readStateInFlight {
            disposable.dispose()
        }
        self.readStateInFlight.removeAll()
        self.storedReadStates.removeAll()
        for (_, disposable) in self.outboxInFlight {
            disposable.dispose()
        }
        self.outboxInFlight.removeAll()
        self.outboxRunners.removeAll()
        self.shownOutbox.removeAll()
        self.outboxCommitRemovals.removeAll()
        self.outboxRecords.removeAll()
        for (_, disposable) in self.historyInFlight {
            disposable.dispose()
        }
        self.historyInFlight.removeAll()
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
        for (_, disposable) in self.refsInFlight {
            disposable.dispose()
        }
        self.refsInFlight.removeAll()
        self.refsWork.removeAll()
        self.refsGen.removeAll()
        for (_, disposable) in self.countersInFlight {
            disposable.dispose()
        }
        self.countersInFlight.removeAll()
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

private extension SyncCoreOneEffect {
    var machineEffect: SyncCoreOneMachineEffect? {
        if case let .machine(effect) = self {
            return effect
        }
        return nil
    }
}

/// Each machine's effects out of the one step's, in order.
private extension SyncCoreOneMachineEffect {
    var account: SyncCoreEffect? {
        if case let .account(effect) = self {
            return effect
        }
        return nil
    }

    var channels: SyncCoreChannelEffect? {
        if case let .channels(effect) = self {
            return effect
        }
        return nil
    }

    var chatList: SyncCoreChatListEffect? {
        if case let .chatList(effect) = self {
            return effect
        }
        return nil
    }

    var history: SyncCoreHistoryHostEffect? {
        if case let .history(effect) = self {
            return effect
        }
        return nil
    }

    var topicList: SyncCoreTopicListEffect? {
        if case let .topicList(effect) = self {
            return effect
        }
        return nil
    }

    var readState: SyncCoreReadStateEffect? {
        if case let .readState(effect) = self {
            return effect
        }
        return nil
    }

    var outbox: SyncCoreOutboxEffect? {
        if case let .outbox(effect) = self {
            return effect
        }
        return nil
    }

    var priority: SyncCorePriorityEffect? {
        if case let .priority(effect) = self {
            return effect
        }
        return nil
    }

    var refs: SyncCoreRefsEffect? {
        if case let .refs(effect) = self {
            return effect
        }
        return nil
    }

    var counters: SyncCoreCountersEffect? {
        if case let .counters(effect) = self {
            return effect
        }
        return nil
    }

    var refresh: SyncCoreRefreshEffect? {
        if case let .refresh(effect) = self {
            return effect
        }
        return nil
    }
}

/// A chat-list index as the one step ranks it (`SyncCore/One/Launch.lean`, `rankLt`): numbers that compare
/// lexicographically as `ChatListIndex`'s `<` does, pinned entries above the rest (a lower pinning index higher), then
/// the message index's timestamp, namespace, id and peer, each signed value shifted to keep its order.
func syncCoreOneRank(_ index: ChatListIndex) -> [UInt64] {
    let pinned: UInt64 = index.pinningIndex == nil ? 0 : 1
    let pin: UInt64 = index.pinningIndex.map { UInt64(UInt16.max - $0) } ?? 0
    let message = index.messageIndex
    func shifted(_ value: Int32) -> UInt64 {
        return UInt64(UInt32(bitPattern: value) ^ 0x8000_0000)
    }
    return [pinned, pin, shifted(message.timestamp), shifted(message.id.namespace), shifted(message.id.id), UInt64(bitPattern: message.id.peerId.toInt64()) ^ 0x8000_0000_0000_0000]
}

/// The index a named channel's top ranks at (`syncCoreRankedFirstPage`'s).
func syncCoreChannelTopIndex(_ channelId: Int64, _ top: SyncCoreChannelTop) -> ChatListIndex {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
    return ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: top.id), timestamp: top.date))
}
