#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z1HistTempDir(_ prefix: String) -> URL {
    let base = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    return base.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
}

private func z1HistPeerId(_ value: Any?) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(fields[0].int32Value), id: PeerId.Id._internalFromInt64Value(fields[1].int64Value))
}

private func observeHistoryHelpers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let channelPeer = z1HistPeerId(input["channel"])
        let channel = TelegramChannel(id: channelPeer, accessHash: .personal(42), title: "Chan", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)

        let customTagView = MessageHistoryHolesViewEntry(
            hole: .peer(MessageHistoryViewPeerHole(peerId: channelPeer, namespace: Namespaces.Message.Cloud, threadId: nil)),
            direction: .aroundId(MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 50)),
            space: .customTag(MemoryBuffer(data: Data([1, 2])), nil),
            count: 20,
            userId: nil
        )
        let customEntry = syncCoreHistoryEntry(customTagView, space: 7)
        let customKey = SyncCoreHistoryEntryKey(customEntry)

        let rangeView = MessageHistoryHolesViewEntry(
            hole: .peer(MessageHistoryViewPeerHole(peerId: channelPeer, namespace: Namespaces.Message.Cloud, threadId: 99)),
            direction: .range(start: MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 10), end: MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 30)),
            space: .everywhere,
            count: 25,
            userId: nil
        )
        let rangeKey = SyncCoreHistoryEntryKey(syncCoreHistoryEntry(rangeView, space: 1))

        let liveView = MessageHistoryHolesViewEntry(
            hole: .peer(MessageHistoryViewPeerHole(peerId: channelPeer, namespace: Namespaces.Message.Cloud, threadId: nil)),
            direction: .range(start: MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 1), end: MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 20)),
            space: .tag(.liveLocation),
            count: 20,
            userId: nil
        )
        let emptyAnswer = HistoryFillAnswer(storeMessages: [], parsedPeers: AccumulatedPeers(), ids: [10], fullIds: [], serverCount: nil, serverOffsetIdOffset: nil, serverInexact: false, responseTopics: [], channelPts: 5)
        let liveInvalidated = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.setPeerChatState(channelPeer, state: ChannelState(pts: 20, invalidatedPts: 15, synchronizedUntilMessageId: nil))
            let box = SyncCoreHistoryPageBox(viewEntry: liveView, source: .network(account.network), peer: channel, peerInput: .direct(peerId: channelPeer, threadId: nil), namespace: Namespaces.Message.Cloud, answer: emptyAnswer, filledRange: 1 ... 20, strictFilledIndices: IndexSet(integersIn: 1 ... 20), reconciles: false, sentAt: FetchedAnswerAge.now(), answeredAt: FetchedAnswerAge.now(), gapEpoch: 0, holeSequence: 0, feedMark: ForeignFeedMark(transaction: transaction, peerId: channelPeer), knownTopId: 20, invalidatedPtsAtSend: 10, channelGapsAtSend: 0, newestAtSend: nil)
            return syncCoreHistoryStaleInvalidated(transaction: transaction, box: box, channelGaps: 0)
        })

        let rOutside = syncCoreHistoryStaticGuard(filledRange: 10 ... 20, closedRange: 5 ... 20, reconciles: false, answerIds: [12], candidates: nil, batch: [], confirmed: false)
        let rAbove = syncCoreHistoryStaticGuard(filledRange: 10 ... 20, closedRange: 15 ... 20, reconciles: false, answerIds: [12], candidates: nil, batch: [], confirmed: false)
        let candId = MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 15)
        let rUnconfirmed = syncCoreHistoryStaticGuard(filledRange: 10 ... 20, closedRange: 10 ... 20, reconciles: true, answerIds: [12], candidates: [candId], batch: [], confirmed: false)

        result["customSparseAround"] = customEntry.shape.sparseAround
        result["aroundDesc"] = customKey.historyDescription
        result["rangeDesc"] = rangeKey.historyDescription
        result["liveInvalidated"] = liveInvalidated
        result["outside"] = rOutside == .outsideFilled
        result["above"] = rAbove == .aboveAnswer
        result["unconfirmed"] = rUnconfirmed == .unconfirmed([candId])
    }
    return result
}

private func observeHistoryCommitPaths(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let dir = z1HistTempDir("z1-history")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: dir.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "Z1History")
        let channelPeer = z1HistPeerId(input["channel"])
        let channel = TelegramChannel(id: channelPeer, accessHash: .personal(42), title: "Chan", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)

        try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
            transaction.setPeerChatState(channelPeer, state: ChannelState(pts: 20, invalidatedPts: 15, synchronizedUntilMessageId: nil))
            transaction.addHole(peerId: channelPeer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... 30)
        })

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

        let viewEntry = MessageHistoryHolesViewEntry(
            hole: .peer(MessageHistoryViewPeerHole(peerId: channelPeer, namespace: Namespaces.Message.Cloud, threadId: nil)),
            direction: .range(start: MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 10), end: MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 20)),
            space: .everywhere,
            count: 20,
            userId: nil
        )
        let histEntry = syncCoreHistoryEntry(viewEntry, space: 1)

        queue.sync {
            impl!.syncCoreHistoryReadCandidates(core!, token: SyncCoreToken(n: 5001), closed: SyncCoreHistoryIdRange(lo: 10, hi: 20), content: nil)
            impl!.syncCoreHistoryConfirm(core!, token: SyncCoreToken(n: 5002), batch: [10], content: nil)
            impl!.syncCoreHistoryCommit(core!, token: SyncCoreToken(n: 5003), plan: SyncCoreHistoryHostPlan(entry: histEntry, content: nil, closed: SyncCoreHistoryIdRange(lo: 10, hi: 20), gone: []))
        }

        let feedMark = try host.first(account.postbox.transaction { transaction -> ForeignFeedMark in
            ForeignFeedMark(transaction: transaction, peerId: channelPeer)
        })
        let answer = HistoryFillAnswer(storeMessages: [], parsedPeers: AccumulatedPeers(), ids: [12], fullIds: [], serverCount: nil, serverOffsetIdOffset: nil, serverInexact: false, responseTopics: [], channelPts: 5)
        let nonReconcileBox = SyncCoreHistoryPageBox(viewEntry: viewEntry, source: .network(account.network), peer: channel, peerInput: .direct(peerId: channelPeer, threadId: nil), namespace: Namespaces.Message.Cloud, answer: answer, filledRange: 10 ... 20, strictFilledIndices: IndexSet(integersIn: 10 ... 20), reconciles: false, sentAt: FetchedAnswerAge.now(), answeredAt: FetchedAnswerAge.now(), gapEpoch: -1, holeSequence: 0, feedMark: feedMark, knownTopId: 25, invalidatedPtsAtSend: 10, channelGapsAtSend: 0, newestAtSend: nil)
        let reconcileBox = SyncCoreHistoryPageBox(viewEntry: viewEntry, source: .network(account.network), peer: channel, peerInput: .direct(peerId: channelPeer, threadId: nil), namespace: Namespaces.Message.Cloud, answer: answer, filledRange: 10 ... 20, strictFilledIndices: IndexSet(integersIn: 10 ... 20), reconciles: true, sentAt: FetchedAnswerAge.now(), answeredAt: FetchedAnswerAge.now(), gapEpoch: 0, holeSequence: 0, feedMark: feedMark, knownTopId: 25, invalidatedPtsAtSend: 10, channelGapsAtSend: 0, newestAtSend: nil)
        reconcileBox.candidates = [MessageId(peerId: channelPeer, namespace: Namespaces.Message.Cloud, id: 15)]

        let tooOldBox = SyncCoreHistoryPageBox(viewEntry: viewEntry, source: .network(account.network), peer: channel, peerInput: .direct(peerId: channelPeer, threadId: nil), namespace: Namespaces.Message.Cloud, answer: answer, filledRange: 10 ... 20, strictFilledIndices: IndexSet(integersIn: 10 ... 20), reconciles: false, sentAt: FetchedAnswerAge.now() - FetchedAnswerAge.defaultMaximum - 10.0, answeredAt: FetchedAnswerAge.now() - FetchedAnswerAge.defaultMaximum - 10.0, gapEpoch: 0, holeSequence: 0, feedMark: feedMark, knownTopId: 25, invalidatedPtsAtSend: 10, channelGapsAtSend: 0, newestAtSend: nil)

        queue.sync {
            impl!.syncCoreHistoryCommit(core!, token: SyncCoreToken(n: 5004), plan: SyncCoreHistoryHostPlan(entry: histEntry, content: nonReconcileBox, closed: SyncCoreHistoryIdRange(lo: 5, hi: 20), gone: []))
            impl!.syncCoreHistoryCommit(core!, token: SyncCoreToken(n: 5005), plan: SyncCoreHistoryHostPlan(entry: histEntry, content: nonReconcileBox, closed: SyncCoreHistoryIdRange(lo: 15, hi: 20), gone: []))
            impl!.syncCoreHistoryCommit(core!, token: SyncCoreToken(n: 5006), plan: SyncCoreHistoryHostPlan(entry: histEntry, content: reconcileBox, closed: SyncCoreHistoryIdRange(lo: 10, hi: 20), gone: []))
        }

        let savedWrites = ProvedHistoryWrites.current
        defer {
            ProvedHistoryWrites.set(savedWrites)
        }

        let swiftDone = DispatchSemaphore(value: 0)
        ProvedHistoryWrites.set(.swift)
        queue.sync {
            core!.whenHistoryFillEnded(viewEntry) {
                swiftDone.signal()
            }
            impl!.syncCoreHistoryCommit(core!, token: SyncCoreToken(n: 5007), plan: SyncCoreHistoryHostPlan(entry: histEntry, content: nonReconcileBox, closed: SyncCoreHistoryIdRange(lo: 10, hi: 15), gone: []))
        }
        let _ = swiftDone.wait(timeout: .now() + 10.0)

        let leanDone = DispatchSemaphore(value: 0)
        ProvedHistoryWrites.set(.lean)
        queue.sync {
            core!.whenHistoryFillEnded(viewEntry) {
                leanDone.signal()
            }
            impl!.syncCoreHistoryCommit(core!, token: SyncCoreToken(n: 5008), plan: SyncCoreHistoryHostPlan(entry: histEntry, content: nonReconcileBox, closed: SyncCoreHistoryIdRange(lo: 10, hi: 18), gone: []))
        }
        let _ = leanDone.wait(timeout: .now() + 10.0)

        let tooOldDone = DispatchSemaphore(value: 0)
        ProvedHistoryWrites.set(.swift)
        queue.sync {
            core!.whenHistoryFillEnded(viewEntry) {
                tooOldDone.signal()
            }
            impl!.syncCoreHistoryCommit(core!, token: SyncCoreToken(n: 5009), plan: SyncCoreHistoryHostPlan(entry: histEntry, content: tooOldBox, closed: SyncCoreHistoryIdRange(lo: 10, hi: 20), gone: []))
        }
        let _ = tooOldDone.wait(timeout: .now() + 10.0)

        let remainingHoles = try host.first(account.postbox.transaction { transaction -> [[Int]] in
            transaction.getHoles(peerId: channelPeer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, in: 1 ... 30).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
        })
        result["remainingHoles"] = remainingHoles
    }
    return result
}

func observeLinkedZ1ExecHistory(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["kind"] as! String {
    case "helpers":
        return try observeHistoryHelpers(input, host: host)
    case "commits":
        return try observeHistoryCommitPaths(input, host: host)
    default:
        fatalError()
    }
}
#endif
