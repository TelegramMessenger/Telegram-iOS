#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func r2ReleaseWait(_ label: String, _ condition: () -> Bool) throws {
    let limit = Date().addingTimeInterval(20)
    while !condition() {
        if Date() > limit {
            throw NSError(domain: label, code: 1)
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private final class R2ReleaseTwiceHost: SyncCoreHosting {
    let donePerPoll = Atomic<Int>(value: 0)
    weak var impl: AccountStateManager.Impl?
    var chainEndPts: Int32? { get { fatalError() } set { fatalError() } }
    var firstLaunchPages: [UInt64: SyncCoreFirstLaunchPage] { get { fatalError() } set { fatalError() } }
    var historyPendingReferences: PendingMessageReferences? { fatalError() }
    var kind: SyncCorePolicyKind { fatalError() }
    var priorityCapReleases: Int { fatalError() }
    var priorityHeld: Bool { fatalError() }
    var priorityPhase: SyncCorePriorityStatus { fatalError() }
    var recorder: SyncCoreRecorder { fatalError() }
    var referencePolicy: SyncReferencePolicy { fatalError() }
    var refsOpenPeers: Set<PeerId> { fatalError() }
    var refsSkeletons: SyncCoreRefsSkeletons { fatalError() }
    var resetCount: Int { get { fatalError() } set { fatalError() } }
    var runningPoll: (token: SyncCoreToken, id: NetworkRequestId)? { get { fatalError() } set { fatalError() } }
    func addBarrierSubscriber(id: Int32, _ f: @escaping ([MessageId]) -> Void) { fatalError() }
    func addCustom(id: Int32, signal: Signal<Void, NoError>) { fatalError() }
    func addPrebuilt(_ finalState: AccountFinalState, completion: @escaping () -> Void) { fatalError() }
    func askChannelResets(_ channelIds: [Int64], tops: [Int64: SyncCoreChannelTop]) { fatalError() }
    func askOwedChannelResets(_ channelIds: [Int64]) { fatalError() }
    func beginChannelRead() { fatalError() }
    func chainEndTaken() -> Bool { fatalError() }
    func channelInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func channelResetsEnded(events: AccountFinalStateEvents?) { fatalError() }
    func chatListInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func counterFillDelay(_ key: MessageCounterKey) -> Double { fatalError() }
    func counterFillEnded(_ key: MessageCounterKey) { fatalError() }
    func counterFillRaced(_ key: MessageCounterKey) { fatalError() }
    func counterReadAllEnded(_ key: MessageCounterKey, remaining: MessageCounterStoredReadAll?) { fatalError() }
    func countersInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func enableRefresh() { fatalError() }
    func endChannelRead() { fatalError() }
    func feed(_ input: SyncCoreInput) { fatalError() }
    func feedChannel(_ input: SyncCoreChannelInput) { fatalError() }
    func feedChatList(_ input: SyncCoreChatListInput) { fatalError() }
    func feedCounters(_ input: SyncCoreCountersInput) { fatalError() }
    func feedHistory(_ input: SyncCoreHistoryInput) { fatalError() }
    func feedOutbox(_ input: SyncCoreOutboxInput) { fatalError() }
    func feedReadState(_ input: SyncCoreReadStateInput) { fatalError() }
    func feedRefresh(_ input: SyncCoreRefreshInput) { fatalError() }
    func feedRefs(_ input: SyncCoreRefsInput) { fatalError() }
    func feedTopicList(_ input: SyncCoreTopicListInput) { fatalError() }
    func fillMessageCounter(key: MessageCounterKey, range: ClosedRange<Int32>, completion: @escaping () -> Void) { fatalError() }
    func fillOpenerHole(_ viewEntry: MessageHistoryHolesViewEntry, occupied: Bool, completion: @escaping (FetchMessageHistoryHoleResult?) -> Void) { fatalError() }
    func fillSparseHole(_ viewEntry: MessageHistoryHolesViewEntry, completion: @escaping (FetchMessageHistoryHoleResult?) -> Void) { fatalError() }
    func historyFillCommitted(_ entry: SyncCoreHistoryEntry, result: FetchMessageHistoryHoleResult?, committed: SyncCoreHistoryCommitResult) { fatalError() }
    func historyFillEnded(_ entry: MessageHistoryHolesViewEntry) { fatalError() }
    func historyInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func inFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func launch(foreground: Signal<Bool, NoError>, connected: Signal<Bool, NoError>) { fatalError() }
    func outboxInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func poll(completion: @escaping () -> Void) { completion() }
    func pollFinished(_ token: SyncCoreToken) { fatalError() }
    func priorityFirstPageRead(entries: [SyncCoreFirstPageEntry], holeAbove: Bool, thenChainEnded: Int?) { fatalError() }
    func pushed(_ groups: [UpdateGroup]) { fatalError() }
    func readStateCommitEnded(_ slot: SyncCoreReadStateSlot, stored: SyncCoreReadStateStored?) { fatalError() }
    func readStateInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func recordCounterReadAllSent(_ key: MessageCounterKey, _ stored: MessageCounterStoredReadAll?) { fatalError() }
    func recordOutboxAnswer(_ token: SyncCoreToken, _ record: SyncCoreOutboxRecord) { fatalError() }
    func refreshInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func refreshTailEnded(_ token: SyncCoreToken) { fatalError() }
    func refreshTriggered(by updates: [Api.Update]) { fatalError() }
    func refsInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func refsStoredChanged(_ work: [SyncCoreRefsWork]) { fatalError() }
    func removeBarrierSubscriber(id: Int32) { fatalError() }
    func resetChannelsNow(_ channelIds: [Int64]) { fatalError() }
    func resetHistoryPeer(_ peerId: PeerId) { fatalError() }
    func setPendingMessageReferences(_ references: PendingMessageReferences) { fatalError() }
    func showChatListHoles(_ entries: [ChatListHolesEntry]) { fatalError() }
    func showHistoryHoles(_ entries: Set<MessageHistoryHolesViewEntry>, pendingReferences: PendingMessageReferences?) { fatalError() }
    func showHistoryValidations(view: Int32, batches: [SyncCoreHistoryValidation]) { fatalError() }
    func showMessageCounters(context: Int, keys: Set<MessageCounterKey>) { fatalError() }
    func showOutboxEntries(tag: SyncCoreOutboxTag, entries: [SyncCoreOutboxStoredEntry], flush: Bool, runner: SyncCoreOutboxRunner) { fatalError() }
    func showPreloadHoles(_ entries: [MessageHistoryHolesViewEntry]) { fatalError() }
    func showReadStates(_ stored: [SyncCoreReadStateSlot: SyncCoreReadStateStored], threads: Bool) { fatalError() }
    func showStoredReadAlls(kind counterKind: MessageCounterKind, stored: [MessageCounterKey: MessageCounterStoredReadAll]) { fatalError() }
    func showThreadHole(context: Int, entry: MessageHistoryHolesViewEntry?) { fatalError() }
    func showTopicListHoles(_ entries: [ForumTopicListHolesEntry]) { fatalError() }
    func startOthers(storedChatListHoles: Set<SyncCoreChatListHoleKey>?) { fatalError() }
    func stopOutbox(tag: SyncCoreOutboxTag) { fatalError() }
    func takeCounterReadAllSent(_ key: MessageCounterKey) -> MessageCounterStoredReadAll? { fatalError() }
    func tearDown() {}
    func topicListInFlight(_ token: SyncCoreToken) -> MetaDisposable { fatalError() }
    func wantChatListHoleAgain(_ hole: SyncCoreChatListHole) { fatalError() }
    func wantTopicListHoleAgain(_ hole: SyncCoreTopicListHole) { fatalError() }
    func whenChannelWorkSettled(includingTimers: Bool, _ f: @escaping () -> Void) {
        f()
        let _ = self.donePerPoll.modify { $0 + 1 }
        f()
        let _ = self.donePerPoll.modify { $0 + 1 }
    }
    func whenHistoryFillEnded(_ entry: MessageHistoryHolesViewEntry, _ f: @escaping () -> Void) { fatalError() }
    var observes: Bool { fatalError() }
    func pageCommitted(_ commit: SyncCoreSyncInput, positions: [SyncCoreOnePosition]) { fatalError() }
}

private final class R2ReleaseImpl {
    let queue = Queue(name: "R2ReleaseImpl")
    var impl: AccountStateManager.Impl?

    init(_ account: Account, manager: AccountManager<TelegramAccountManagerTypes>, variant: LeanSyncCoreVariant) {
        self.queue.sync {
            self.impl = AccountStateManager.Impl(queue: self.queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: variant, refsSkeletons: SyncCoreRefsSkeletons())
        }
    }
}

private func r2ReleaseVariant(_ value: Any?) -> LeanSyncCoreVariant {
    switch value as! String {
    case "core":
        return .core
    case "one":
        return .oneMachine
    default:
        return .old
    }
}

private func r2ReleaseManagerCase(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws -> Any {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("r2-release-\(UUID().uuidString)")
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    defer {
        host.drainManager(manager)
        try? FileManager.default.removeItem(at: dir)
    }
    let fixture = R2ReleaseImpl(account, manager: manager, variant: r2ReleaseVariant(input["variant"]))
    defer {
        fixture.queue.sync {
            fixture.impl = nil
        }
    }
    switch input["kind"] as! String {
    case "empty_resets":
        var result: [String: Any] = [:]
        fixture.queue.sync {
            let impl = fixture.impl!
            impl.channelResetCoordinator.addAsyncResetChannels(peers: [])
            let pending = impl.channelResetCoordinator.endDifferenceChain(events: AccountFinalStateEvents())
            let after = impl.channelResetCoordinator.endDifferenceChain(events: AccountFinalStateEvents())
            result = ["contextTookEvents": pending, "contextLeft": after, "updating": impl.currentIsUpdatingValue]
        }
        return result
    case "done_twice":
        let twice = R2ReleaseTwiceHost()
        var signal: Signal<Bool, NoError>?
        fixture.queue.sync {
            fixture.impl!.extensionCore = twice
            signal = fixture.impl!.standalonePollDifference()
        }
        let values = Atomic<[Bool]>(value: [])
        let completions = Atomic<Int>(value: 0)
        let disposable = signal!.start(next: { value in
            let _ = values.modify { $0 + [value] }
        }, completed: {
            let _ = completions.modify { $0 + 1 }
        })
        defer { disposable.dispose() }
        try r2ReleaseWait("both calls made", { twice.donePerPoll.with { $0 } == 2 })
        return ["values": values.with { $0 }, "completions": completions.with { $0 }] as [String: Any]
    case "poll_difference":
        var signal: Signal<Bool, NoError>?
        weak var weakImpl: AccountStateManager.Impl?
        fixture.queue.sync {
            signal = fixture.impl!.standalonePollDifference()
            weakImpl = fixture.impl
            fixture.impl = nil
        }
        let values = Atomic<[Bool]>(value: [])
        let completed = Atomic<Bool>(value: false)
        let disposable = signal!.start(next: { value in
            let _ = values.modify { $0 + [value] }
        }, completed: {
            let _ = completed.swap(true)
        })
        defer { disposable.dispose() }
        try r2ReleaseWait("poll completed", { completed.with { $0 } })
        return ["released": weakImpl == nil, "values": values.with { $0 }, "requests": engine.payloads("updates.getDifference").count] as [String: Any]
    default:
        let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value((input["channel"] as! NSNumber).int64Value))
        var signal: Signal<Never, NoError>?
        var extensionCore: (any SyncCoreHosting)?
        weak var weakImpl: AccountStateManager.Impl?
        fixture.queue.sync {
            signal = fixture.impl!.standalonePollChannel(peerId: channel)
            extensionCore = fixture.impl!.extensionCore
            weakImpl = fixture.impl
            fixture.impl = nil
        }
        let completed = Atomic<Bool>(value: false)
        let disposable = signal!.start(completed: {
            let _ = completed.swap(true)
        })
        defer { disposable.dispose() }
        try r2ReleaseWait("channel poll completed", { completed.with { $0 } })
        let held = extensionCore != nil
        fixture.queue.sync {
            extensionCore = nil
        }
        return ["released": weakImpl == nil, "coreHeld": held, "requests": engine.payloads("updates.getChannelDifference").count] as [String: Any]
    }
}

private func r2ReleaseActivityCase(_ input: [String: Any]) throws -> Any {
    let chat = PeerActivitySpace(peerId: PeerId((input["chat"] as! NSNumber).int64Value), category: .global)
    let user = PeerId((input["user"] as! NSNumber).int64Value)
    var manager: PeerInputActivityManager? = PeerInputActivityManager()
    weak var weakManager = manager
    let notified = Atomic<[Int]>(value: [])
    let subscription = manager!.activities(peerId: chat).start(next: { activities in
        let _ = notified.modify { $0 + [activities.count] }
    })
    defer { subscription.dispose() }
    let all = manager!.allActivities().start()
    let held = manager!.acquireActivity(chatPeerId: chat, peerId: user, activity: .speakingInGroupCall(timestamp: 1))
    try r2ReleaseWait("activity acquired", { notified.with { $0.last == 1 } })
    let before = notified.with { $0.count }
    manager = nil
    Thread.sleep(forTimeInterval: 2.6)
    held.dispose()
    all.dispose()
    Thread.sleep(forTimeInterval: 0.3)
    return ["released": weakManager == nil, "first": notified.with { $0.first ?? -1 }, "added": notified.with { $0.count } - before] as [String: Any]
}

private func r2ReleaseTranscriptionCase(account: Account, engine: ScriptedEngine) throws -> Any {
    let lines = Atomic<Int>(value: 0)
    let entered = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let previousTags = Logger.shared.tapTags
    let previousTap = Logger.shared.tap
    Logger.shared.tapTags = ["TranscriptionModels"]
    Logger.shared.tap = { _, _ in
        if lines.modify({ $0 + 1 }) == 1 {
            entered.signal()
            _ = resume.wait(timeout: .now() + 20)
            finished.signal()
        }
    }
    defer {
        Logger.shared.tapTags = previousTags
        Logger.shared.tap = previousTap
    }
    let disposable = managedSynchronizeTranscriptionModels(postbox: account.postbox, network: account.network).start()
    guard entered.wait(timeout: .now() + 20) == .success else {
        throw NSError(domain: "schedule not reached", code: 1)
    }
    transcriptionModelsRefreshRequests.putNext(Void())
    disposable.dispose()
    resume.signal()
    guard finished.wait(timeout: .now() + 20) == .success else {
        throw NSError(domain: "schedule not resumed", code: 1)
    }
    Thread.sleep(forTimeInterval: 0.3)
    return ["scheduleLines": lines.with { $0 }] as [String: Any]
}

func observeLinkedR2Release(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        switch input["kind"] as! String {
        case "activity":
            output = try r2ReleaseActivityCase(input)
        case "transcription":
            output = try r2ReleaseTranscriptionCase(account: account, engine: engine)
        default:
            output = try r2ReleaseManagerCase(input, host: host, account: account, engine: engine)
        }
    }
    return output
}
#endif
