#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z1ChanTempDir(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z1ChanPeerId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id))
}

private func z1ChanData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func z1ChanReply(_ value: [String: Any], gates: inout [String: DispatchGroup]) -> ScriptedEngine.Reply {
    if let error = value["error"] as? [Any] {
        return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String)
    }
    let data = z1ChanData(value["ok"])
    if let gateName = value["gate"] as? String {
        let group = gates[gateName] ?? {
            let g = DispatchGroup()
            g.enter()
            gates[gateName] = g
            return g
        }()
        return .after(group, delay: .milliseconds(0), data)
    }
    return .value(data)
}

private final class Z1ChainingEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let inner: ScriptedEngine
    private let sent = Atomic<[(WrappedRequestMetadata, Int64)]>(value: [])

    init(_ inner: ScriptedEngine) {
        self.inner = inner
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        var id: Int64 = 0
        var chained: Int64 = 0
        let _ = self.sent.modify { sent in
            id = Int64(1000 + sent.count)
            if let dependsOn = request.dependsOn, let match = sent.last(where: { dependsOn($0.0) }) {
                chained = match.1
            }
            return sent + [(request.metadata, id)]
        }
        return self.inner.add(NetworkEngineRequest(payload: request.payload, metadata: request.metadata, shortMetadata: request.shortMetadata, parse: request.parse, options: request.options, shouldContinueAfterError: { request.shouldContinueAfterError($0) }, dependsOn: request.dependsOn, acknowledged: request.acknowledged, progress: request.progress, completed: { result in
            switch result {
            case let .success(response):
                request.completed(.success(.init(result: response.result, info: .init(timestamp: response.info.timestamp, networkType: 0, duration: 0, answeredMessageId: id, chainedToMessageId: chained))))
            case .failure:
                request.completed(result)
            }
        }))
    }
}

private func z1ChanDropAfterPostbox(_ account: Account, _ queue: Queue, _ body: (SyncCoreHost) -> Void) {
    let done = DispatchSemaphore(value: 0)
    queue.sync {
        var ephemeral: SyncCoreHost? = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
        ephemeral!.startOthers()
        body(ephemeral!)
        let barrier = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            barrier.signal()
        }.start()
        let _ = barrier.wait(timeout: .now() + 10.0)
        ephemeral = nil
        done.signal()
    }
    let _ = done.wait(timeout: .now() + 10.0)
    let drained = DispatchSemaphore(value: 0)
    queue.async {
        drained.signal()
    }
    let _ = drained.wait(timeout: .now() + 10.0)
}

private func z1Prebuilt(pts: Int32) -> AccountFinalState {
    let state = AuthorizedAccountState.State(pts: pts, qts: 1, date: 100, seq: 1)
    let initial = AccountInitialState(state: state, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
    var mutable = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
    mutable.updateState(AuthorizedAccountState.State(pts: pts + 1, qts: 1, date: 100, seq: 1))
    return AccountFinalState(state: mutable, shouldPoll: false, incomplete: false, discard: false)
}

private func observeChannelNoStateAndGuards(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let dir = z1ChanTempDir("z1-chan-nostate")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1ChanNoState")

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
            core?.startOthers()
        }
        defer {
            queue.sync {
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }

        let chanId: Int64 = 701
        let pushPlanNoState = SyncCoreChannelWritePlan(origin: .push, channel: SyncCoreChannelId(chanId), guard: nil, sources: [], messages: [], updates: [], hole: nil, state: SyncCoreChannelState(pts: 5, invalidated: nil))
        let diffPlanMissing = SyncCoreChannelWritePlan(origin: .difference, channel: SyncCoreChannelId(chanId), guard: nil, sources: [SyncCoreChannelDifferenceBox(difference: .channelDifferenceEmpty(.init(flags: 1, pts: 5, timeout: nil)))], messages: [], updates: [], hole: nil, state: SyncCoreChannelState(pts: 5, invalidated: nil))
        let batchPlanNoState = SyncCoreWritePlan(origin: .batch, guard: .unguarded, sources: [], merges: [], messages: [], updates: [], updatesDate: nil, state: nil)
        let diffState = SyncCoreAccountState(pts: 10, qts: 1, date: 100, seq: 1)
        let diffBox = SyncCoreDifferenceBox(difference: .differenceEmpty(.init(date: 101, seq: 1)), sentAt: FetchedAnswerAge.now())
        let acctDiffPlanNoState = SyncCoreWritePlan(origin: .difference, guard: .state(s: diffState), sources: [diffBox], merges: [], messages: [], updates: [], updatesDate: nil, state: diffState)
        let acctDiffPlanBadGuard = SyncCoreWritePlan(origin: .difference, guard: .unguarded, sources: [], merges: [], messages: [], updates: [], updatesDate: nil, state: nil)

        queue.sync {
            impl!.syncCoreReadOwedChannelResets(core!)
            impl!.syncCoreRequestChannelPolls(core!, peerIds: Set([PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))]))
            impl!.syncCoreChannelSend(core!, token: SyncCoreToken(n: 4001), request: .difference(channel: SyncCoreChannelId(chanId), pts: 1, limit: 10))
            impl!.syncCoreChannelCommit(core!, token: SyncCoreToken(n: 4002), plan: pushPlanNoState)
            impl!.syncCoreChannelCommit(core!, token: SyncCoreToken(n: 4003), plan: diffPlanMissing)
            impl!.syncCoreCommit(core!, token: SyncCoreToken(n: 4004), plan: batchPlanNoState)
            impl!.syncCoreCommit(core!, token: SyncCoreToken(n: 4005), plan: acctDiffPlanBadGuard)
            impl!.syncCoreCommit(core!, token: SyncCoreToken(n: 4006), plan: acctDiffPlanNoState)
        }

        let barrier = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            barrier.signal()
        }.start()
        let _ = barrier.wait(timeout: .now() + 10.0)
        let qDrain = DispatchSemaphore(value: 0)
        queue.async {
            qDrain.signal()
        }
        let _ = qDrain.wait(timeout: .now() + 10.0)
        result["ok"] = true
    }
    return result
}

private func observeChannelAndAccountPaths(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        var gates: [String: DispatchGroup] = [:]
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map { z1ChanReply($0, gates: &gates) })
        }
        defer {
            for (_, g) in gates {
                g.leave()
            }
            gates.removeAll()
        }

        let dir = z1ChanTempDir("z1-chan-acct")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let network = Network.makeForTesting(engine: Z1ChainingEngine(engine), basePath: dir.path, encryptionProvider: SessionContractEncryptionProvider())
        network.shouldKeepConnection.set(.single(true))
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1ChanAcct")

        let chanId: Int64 = 710
        let otherChanId: Int64 = 711
        let chanPeer = z1ChanPeerId(chanId)
        let otherChanPeer = z1ChanPeerId(otherChanId)
        let userPeer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(712))
        let chan = TelegramChannel(id: chanPeer, accessHash: .personal(101), title: "C1", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let otherChan = TelegramChannel(id: otherChanPeer, accessHash: .personal(102), title: "C2", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let user = host.fixtureUser(712)

        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [chan, otherChan, user], update: { _, updated in updated })
            transaction.setPeerChatState(chanPeer, state: ChannelState(pts: 20, invalidatedPts: nil, synchronizedUntilMessageId: nil))
            transaction.setPeerChatState(otherChanPeer, state: ChannelState(pts: 1, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        })

        var impl: AccountStateManager.Impl?
        var core: SyncCoreHost?
        queue.sync {
            let instance = AccountStateManager.Impl(queue: queue, gapWaitTimeout: 0.05, accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, updateConfigRequested: nil, isPremiumUpdated: nil, messagesRemovedContext: MessagesRemovedContext(), storyReactionContext: StoryReactionContext(), storyRefreshContext: StoryRefreshContext(), storyViewRefreshContext: StoryViewRefreshContext(), syncCoreVariant: .core, refsSkeletons: SyncCoreRefsSkeletons())
            impl = instance
            core = instance.core as? SyncCoreHost
            core?.startOthers()
        }
        defer {
            queue.sync {
                core = nil
                impl = nil
            }
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: dir)
        }

        let guardMismatchPlan = SyncCoreChannelWritePlan(origin: .push, channel: SyncCoreChannelId(chanId), guard: nil, sources: [], messages: [], updates: [], hole: nil, state: SyncCoreChannelState(pts: 20, invalidated: nil))
        let pollUpdate = Api.Update.updatePinnedForumTopics(.init(flags: 0, peer: .peerChannel(.init(channelId: otherChanId)), order: nil))
        let pollTriggerRecord = SyncCoreUpdateRecord(span: nil, kind: .other, content: SyncCoreUpdateBox(update: pollUpdate))
        let pushTriggerPollPlan = SyncCoreChannelWritePlan(origin: .push, channel: SyncCoreChannelId(chanId), guard: SyncCoreChannelState(pts: 20, invalidated: nil), sources: [], messages: [], updates: [pollTriggerRecord], hole: nil, state: SyncCoreChannelState(pts: 20, invalidated: nil))

        let _ = impl!.deferredCarriedTopNotifications.modify { current in
            var next = current
            next[chanPeer] = MessageId(peerId: chanPeer, namespace: Namespaces.Message.Cloud, id: 50)
            return next
        }
        let emptyDiffBox = SyncCoreChannelDifferenceBox(difference: .channelDifferenceEmpty(.init(flags: 1, pts: 20, timeout: nil)))
        let emptyDiffPlan = SyncCoreChannelWritePlan(origin: .difference, channel: SyncCoreChannelId(chanId), guard: SyncCoreChannelState(pts: 20, invalidated: nil), sources: [emptyDiffBox], messages: [], updates: [], hole: nil, state: SyncCoreChannelState(pts: 20, invalidated: nil))

        let prebuiltDone = DispatchSemaphore(value: 0)
        queue.sync {
            impl!.syncCoreChannelCommit(core!, token: SyncCoreToken(n: 4101), plan: guardMismatchPlan)
            impl!.syncCoreChannelCommit(core!, token: SyncCoreToken(n: 4102), plan: pushTriggerPollPlan)
            impl!.syncCoreChannelCommit(core!, token: SyncCoreToken(n: 4103), plan: emptyDiffPlan)
            impl!.syncCoreReplayPrebuilt(core!, token: SyncCoreToken(n: 4104), box: SyncCorePrebuiltBox(finalState: z1Prebuilt(pts: 999), completion: {
                prebuiltDone.signal()
            }))
        }
        let _ = prebuiltDone.wait(timeout: .now() + 10.0)
        let pollDeadline = Date(timeIntervalSinceNow: 10.0)
        while engine.payloads("updates.getChannelDifference").isEmpty && Date() < pollDeadline {
            usleep(2000)
        }

        let deferredStillWaiting = impl!.deferredCarriedTopNotifications.with { $0[chanPeer]?.id }

        let extHost = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .notificationExtension)
        let missingPeerUpdate = Api.Update.updateChat(.init(chatId: 8888))
        let batchRacePlan = SyncCoreWritePlan(origin: .batch, guard: .state(s: SyncCoreAccountState(pts: 10, qts: 1, date: 100, seq: 1)), sources: [SyncCoreGroupsBox(groups: [.withPts(updates: [missingPeerUpdate], users: [], chats: [])])], merges: [], messages: [], updates: [], updatesDate: nil, state: SyncCoreAccountState(pts: 11, qts: 1, date: 100, seq: 1))
        queue.sync {
            impl!.syncCoreCommit(extHost, token: SyncCoreToken(n: 4105), plan: batchRacePlan)
        }
        let batchRaceDeadline = Date(timeIntervalSinceNow: 10.0)
        while Date() < batchRaceDeadline {
            var done = false
            queue.sync { done = extHost.recorder.recordedCount > 0 }
            if done {
                break
            }
            usleep(2000)
        }
        queue.sync {
            extHost.tearDown()
        }

        queue.sync {
            impl!.syncCoreSend(core!, token: SyncCoreToken(n: 4106), request: .firstPage(rootLimit: 20, archiveLimit: 10))
        }
        let batchDeadline = Date(timeIntervalSinceNow: 10.0)
        while Date() < batchDeadline {
            var hasPage = false
            queue.sync { hasPage = core!.firstLaunchPages[4106] != nil }
            if hasPage {
                break
            }
            usleep(2000)
        }
        var archivedCount = -1
        queue.sync { archivedCount = core!.firstLaunchPages[4106]?.chats.peerGroupIds.count ?? -1 }

        queue.sync {
            impl!.syncCoreResetAccount(core!, token: SyncCoreToken(n: 4107), pts: 50)
        }
        let resetDeadline = Date(timeIntervalSinceNow: 10.0)
        while Date() < resetDeadline {
            let pts = try host.first(account.postbox.transaction { transaction -> Int32? in
                (transaction.getPeerChatState(chanPeer) as? ChannelState)?.pts
            })
            if pts == 55 {
                break
            }
            usleep(2000)
        }

        z1ChanDropAfterPostbox(account, queue) { ephemeral in
            impl!.syncCoreReadOwedChannelResets(ephemeral)
            impl!.syncCoreClassifyChannelPush(ephemeral, source: SyncCoreGroupsBox(groups: [.updateChannelPts(channelId: chanId, pts: 21, ptsCount: 1)]))
            impl!.syncCoreRequestChannelPolls(ephemeral, peerIds: Set([chanPeer]))
            impl!.syncCoreChannelCommit(ephemeral, token: SyncCoreToken(n: 4201), plan: guardMismatchPlan)
            impl!.syncCoreReadPollInputs(ephemeral, token: SyncCoreToken(n: 4202))
            impl!.syncCoreCommit(ephemeral, token: SyncCoreToken(n: 4203), plan: SyncCoreWritePlan(origin: .batch, guard: .state(s: SyncCoreAccountState(pts: 999, qts: 1, date: 100, seq: 1)), sources: [], merges: [], messages: [], updates: [], updatesDate: nil, state: nil))
            impl!.syncCoreCommit(ephemeral, token: SyncCoreToken(n: 4204), plan: SyncCoreWritePlan(origin: .difference, guard: .state(s: SyncCoreAccountState(pts: 999, qts: 1, date: 100, seq: 1)), sources: [SyncCoreDifferenceBox(difference: .differenceEmpty(.init(date: 101, seq: 1)), sentAt: FetchedAnswerAge.now())], merges: [], messages: [], updates: [], updatesDate: nil, state: nil))
            impl!.syncCoreReplayPrebuilt(ephemeral, token: SyncCoreToken(n: 4205), box: SyncCorePrebuiltBox(finalState: z1Prebuilt(pts: 999), completion: {}))
        }

        let dropBatchDone = DispatchSemaphore(value: 0)
        queue.sync {
            var ephemeral: SyncCoreHost? = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            ephemeral!.startOthers()
            impl!.syncCoreSend(ephemeral!, token: SyncCoreToken(n: 4206), request: .firstPage(rootLimit: 20, archiveLimit: 10))
            let deadline = Date(timeIntervalSinceNow: 10.0)
            while engine.payloads("updates.getState").count < 2 && Date() < deadline {
                usleep(2000)
            }
            usleep(50000)
            ephemeral = nil
            dropBatchDone.signal()
        }
        let _ = dropBatchDone.wait(timeout: .now() + 10.0)

        queue.sync {
            var ephemeral: SyncCoreHost? = SyncCoreHost(queue: queue, gapWaitTimeout: 0.05, kind: .mainApp)
            ephemeral!.startOthers()
            impl!.syncCoreResetAccount(ephemeral!, token: SyncCoreToken(n: 4207), pts: 60)
            ephemeral = nil
        }
        let dropResetDeadline = Date(timeIntervalSinceNow: 10.0)
        while Date() < dropResetDeadline {
            let pts = try host.first(account.postbox.transaction { transaction -> Int32? in
                (transaction.getState() as? AuthorizedAccountState)?.state?.pts
            })
            if pts == 60 {
                break
            }
            usleep(2000)
        }
        let barrierAfterReset = DispatchSemaphore(value: 0)
        let _ = account.postbox.transaction { _ in
            barrierAfterReset.signal()
        }.start()
        let _ = barrierAfterReset.wait(timeout: .now() + 10.0)
        let qDrain = DispatchSemaphore(value: 0)
        queue.async {
            qDrain.signal()
        }
        let _ = qDrain.wait(timeout: .now() + 10.0)

        let finalChanPts = try host.first(account.postbox.transaction { transaction -> Int32? in
            (transaction.getPeerChatState(chanPeer) as? ChannelState)?.pts
        })
        result["deferredStillWaiting"] = deferredStillWaiting.map { Int($0) } ?? -1
        result["firstLaunchArchiveCount"] = archivedCount
        result["finalChanPts"] = finalChanPts.map { Int($0) } ?? -1
    }
    return result
}

func observeLinkedZ1ExecChanAcct(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "noState":
        return try observeChannelNoStateAndGuards(input, host: host)
    case "chanAcct":
        return try observeChannelAndAccountPaths(input, host: host)
    default:
        fatalError()
    }
}
#endif
