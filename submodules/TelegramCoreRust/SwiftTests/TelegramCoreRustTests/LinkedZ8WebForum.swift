#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class Z8ProgressEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let queue = DispatchQueue(label: "Z8ProgressEngine")
    private let replyData: Data

    init(replyData: Data) {
        self.replyData = replyData
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let data = replyData
        queue.async {
            request.acknowledged?()
            request.progress?(0.25, 512)
            request.progress?(0.5, 2048)
            let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
            if let parsed = request.parse(data) {
                request.completed(.success(.init(result: parsed, info: info)))
            } else {
                request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "PARSE"), info: info)))
            }
        }
        return EmptyDisposable
    }
}

private func z8ForumChannel(_ id: Int64) -> TelegramChannel {
    TelegramChannel(
        id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: .personal(id + 2000),
        title: "Forum",
        username: nil,
        photo: [],
        creationDate: 1,
        version: 1,
        participationStatus: .member,
        info: .group(.init(flags: [])),
        flags: [.isForum],
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil,
        linkedCommunityId: nil
    )
}

func observeLinkedZ8WebForum(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "webpageProgress":
        var events: [Any] = []
        try host.withAccount { harness, _ in
            let progressEngine = Z8ProgressEngine(replyData: Data(input["reply"] as! [UInt8]))
            let net = Network.makeForTesting(engine: progressEngine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
            let mgr = AccountManager<TelegramAccountManagerTypes>(basePath: harness.basePath + "/z8-wp-am", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { c, _ in c }, finishInitialization: {}))
            let aux = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
            var acct: Account? = Account(accountManager: mgr, id: AccountRecordId(rawValue: 93), basePath: harness.basePath, testingEnvironment: true, postbox: harness.postbox, network: net, networkArguments: harness.networkArguments, peerId: harness.peerId, auxiliaryMethods: aux, supplementary: true, isSupportUser: false)
            defer {
                acct = nil
                host.drainManager(mgr)
            }
            let collected = Atomic<[Any]>(value: [])
            let ok = try host.terminal(webpagePreviewWithProgress(account: acct!, urls: ["https://example.com"]) |> beforeNext { item in
                switch item {
                case let .progress(p):
                    _ = collected.modify { $0 + [["progress", Double(p)] as [Any]] }
                case let .result(r):
                    _ = collected.modify { $0 + [["result", r == nil] as [Any]] }
                }
            })
            events = collected.with { $0 } + [ok]
        }
        return events
    case "forumOps":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let channel = z8ForumChannel(701)
            let channelId = channel.id
            let missingChannelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(799))
            let boolUpdates = Data(input["updatesReply"] as! [UInt8])
            let topicsReply = Data(input["topicsReply"] as! [UInt8])
            let topicsReplyForMissing = Data(input["topicsReply"] as! [UInt8])
            let initialThreadData = MessageHistoryThreadData(
                creationDate: 100,
                isOwnedByMe: true,
                author: account.peerId,
                info: EngineMessageHistoryThread.Info(title: "General", icon: nil, iconColor: 0),
                incomingUnreadCount: 0,
                isMarkedUnread: false,
                maxIncomingReadId: 0,
                maxKnownMessageId: 0,
                maxOutgoingReadId: 0,
                isClosed: false,
                isHidden: false,
                notificationSettings: TelegramPeerNotificationSettings.defaultSettings,
                isMessageFeeRemoved: false
            )
            let editGate = DispatchGroup()
            editGate.enter()
            engine.enqueue("messages.editForumTopic", [.after(editGate, delay: .milliseconds(0), boolUpdates)])
            let searchGate = DispatchGroup()
            searchGate.enter()
            engine.enqueue("messages.getForumTopics", [.value(topicsReply), .after(searchGate, delay: .milliseconds(0), topicsReplyForMissing)])

            _ = try host.terminal(account.postbox.transaction { tx in
                updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
                let msg = StoreMessage(
                    id: MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 1),
                    customStableId: nil,
                    globallyUniqueId: nil,
                    groupingKey: nil,
                    threadId: 1,
                    timestamp: 100,
                    flags: [],
                    tags: [],
                    globalTags: [],
                    localTags: [],
                    forwardInfo: nil,
                    authorId: account.peerId,
                    text: "hi",
                    attributes: [],
                    media: []
                )
                _ = tx.addMessages([msg], location: .Random)
                if let entry = StoredMessageHistoryThreadInfo(initialThreadData) {
                    tx.setMessageHistoryThreadInfo(peerId: channelId, threadId: 1, info: entry)
                }
            })

            let hiddenDoneAtom = Atomic<Bool?>(value: nil)
            let editDisp = _internal_setForumChannelTopicHidden(account: account, id: channelId, threadId: 1, isHidden: true).start(error: { _ in
                _ = hiddenDoneAtom.swap(false)
            }, completed: {
                _ = hiddenDoneAtom.swap(true)
            })
            defer { editDisp.dispose() }
            let editDeadline = Date().addingTimeInterval(20)
            while engine.payloads("messages.editForumTopic").isEmpty && Date() < editDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            _ = try host.terminal(account.postbox.transaction { tx in
                if let entry = StoredMessageHistoryThreadInfo(initialThreadData) {
                    tx.setMessageHistoryThreadInfo(peerId: channelId, threadId: 1, info: entry)
                }
            })
            editGate.leave()
            while hiddenDoneAtom.with({ $0 }) == nil && Date() < editDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            let hiddenDone = hiddenDoneAtom.with { $0 } ?? false
            let nowHidden = try host.first(account.postbox.transaction { tx -> Bool in
                tx.getMessageHistoryThreadInfo(peerId: channelId, threadId: 1)?.data.get(MessageHistoryThreadData.self)?.isHidden ?? false
            })
            out["hiddenDone"] = hiddenDone
            out["nowHidden"] = nowHidden

            let autoResults = try host.first(account.postbox.transaction { tx -> [Bool] in
                let idx = StoredPeerThreadCombinedState.Index(timestamp: 1, threadId: 500, messageId: 1)
                let combined = PeerThreadCombinedState(validIndexBoundary: nil)
                let savedRes = LoadMessageHistoryThreadsResult(
                    peerId: account.peerId,
                    items: [LoadMessageHistoryThreadsResult.Item(threadId: 500, data: nil, topMessage: 0, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: idx, threadPeer: nil)],
                    messages: [],
                    pinnedThreadIds: [],
                    combinedState: combined,
                    users: [],
                    chats: [],
                    pts: 1
                )
                let forumRes = LoadMessageHistoryThreadsResult(
                    peerId: channelId,
                    items: [LoadMessageHistoryThreadsResult.Item(threadId: 501, data: nil, topMessage: 0, unreadMentionsCount: 0, unreadReactionsCount: 0, unreadPollVoteCount: 0, index: idx, threadPeer: nil)],
                    messages: [],
                    pinnedThreadIds: [],
                    combinedState: combined,
                    users: [],
                    chats: [],
                    pts: 1
                )
                applyLoadMessageHistoryThreadsResultMerging(accountPeerId: account.peerId, transaction: tx, result: savedRes, removed: [], fetchStartedAt: 0)
                applyLoadMessageHistoryThreadsResultMerging(accountPeerId: account.peerId, transaction: tx, result: forumRes, removed: [], fetchStartedAt: 0)
                applyLoadMessageHistoryThreadsResults(accountPeerId: account.peerId, transaction: tx, results: [savedRes, forumRes], counterWrite: .page)
                return [
                    tx.getMessageHistoryThreadInfo(peerId: account.peerId, threadId: 500) != nil,
                    tx.getMessageHistoryThreadInfo(peerId: channelId, threadId: 501) != nil,
                ]
            })
            out["autoResults"] = autoResults

            let missingErr = try host.terminal(_internal_requestMessageHistoryThreads(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peerId: missingChannelId, query: nil, offsetIndex: nil, limit: 10))
            out["missingPeerDone"] = missingErr

            let searched = try host.first(_internal_searchForumTopics(account: account, peerId: channelId, query: "x"))
            out["searchedCount"] = searched.count

            let searchedVanished = Atomic<Int?>(value: nil)
            let searchDisp = _internal_searchForumTopics(account: account, peerId: channelId, query: "y").start(next: { items in
                _ = searchedVanished.swap(items.count)
            })
            defer { searchDisp.dispose() }
            let searchDeadline = Date().addingTimeInterval(20)
            while engine.payloads("messages.getForumTopics").count < 2 && Date() < searchDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            searchGate.leave()
            while searchedVanished.with({ $0 }) == nil && Date() < searchDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            out["searchedCount2"] = searchedVanished.with { $0 } ?? -1
        }
        return out
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
