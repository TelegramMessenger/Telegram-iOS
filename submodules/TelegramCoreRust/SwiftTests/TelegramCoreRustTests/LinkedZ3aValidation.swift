#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3aChannelPeer(_ rawId: Int64) -> TelegramChannel {
    let id = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(rawId))
    return TelegramChannel(
        id: id,
        accessHash: .personal(rawId + 2000),
        title: "Chan",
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

private func z3aUserPeer(_ rawId: Int64) -> TelegramUser {
    let id = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(rawId))
    return TelegramUser(
        id: id,
        accessHash: .personal(rawId + 1000),
        firstName: "User",
        lastName: nil,
        username: nil,
        phone: nil,
        photo: [],
        botInfo: nil,
        restrictionInfo: nil,
        flags: [],
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    )
}

func observeLinkedZ3aValidation(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "revalidates":
        let customTag = ReactionsMessageAttribute.messageTag(reaction: .builtin("x"))
        return [
            "none": historyViewRevalidates(nil),
            "photo": historyViewRevalidates(.tag(.photo)),
            "liveLocation": historyViewRevalidates(.tag(.liveLocation)),
            "custom": historyViewRevalidates(.customTag(customTag, nil))
        ]
    case "completedCleanupOnThreadSwitch":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let channel = z3aChannelPeer(501)
            let channelId = channel.id
            let msg1 = MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 10)
            let msg2 = MessageId(peerId: channelId, namespace: Namespaces.Message.Cloud, id: 20)
            let replyBytes = Data((input["historyReply"] as! [NSNumber]).map { $0.uint8Value })
            engine.enqueue("messages.getHistory", [.value(replyBytes)])
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                updatePeersCustom(transaction: tx, peers: [channel], update: { _, updated in updated })
                tx.setPeerChatState(channelId, state: ChannelState(pts: 5, invalidatedPts: 5, synchronizedUntilMessageId: nil))
                let s1 = StoreMessage(id: msg1, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "a", attributes: [ChannelMessageStateVersionAttribute(pts: 1)], media: [])
                let s2 = StoreMessage(id: msg2, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 99, timestamp: 200, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "b", attributes: [ChannelMessageStateVersionAttribute(pts: 5)], media: [])
                _ = tx.addMessages([s1, s2], location: .Random)
                return true
            })
            let queue = Queue()
            let contexts = HistoryViewStateValidationContexts(
                queue: queue,
                postbox: account.postbox,
                network: account.network,
                accountPeerId: account.peerId
            )
            let cloudNamespaces: MessageIdNamespaces = .not(Set([
                Namespaces.Message.ScheduledCloud,
                Namespaces.Message.ScheduledLocal,
                Namespaces.Message.QuickReplyCloud,
                Namespaces.Message.QuickReplyLocal
            ]))
            let view1 = try host.first(account.postbox.aroundMessageHistoryViewForLocation(
                .peer(peerId: channelId, threadId: nil),
                anchor: .upperBound,
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: Set(),
                count: 20,
                trackHoles: false,
                clipHoles: false,
                fixedCombinedReadStates: nil,
                topTaggedMessageIdNamespaces: Set(),
                tag: nil,
                appendMessagesFromTheSameGroup: false,
                namespaces: cloudNamespaces,
                orderStatistics: [],
                additionalData: [.peerChatState(channelId)]
            ) |> map { $0.0 })
            queue.sync {
                contexts.updateView(id: 1, view: view1, location: .peer(peerId: channelId, threadId: nil))
            }
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline {
                let stamped = try host.first(account.postbox.transaction { tx -> Bool in
                    guard let msg = tx.getMessage(msg1) else { return false }
                    for attr in msg.attributes {
                        if let v = attr as? ChannelMessageStateVersionAttribute, v.pts >= 5 {
                            return true
                        }
                    }
                    return false
                })
                if stamped { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            queue.sync {}
            let view2 = try host.first(account.postbox.aroundMessageHistoryViewForLocation(
                .peer(peerId: channelId, threadId: 99),
                anchor: .upperBound,
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: Set(),
                count: 20,
                trackHoles: false,
                clipHoles: false,
                fixedCombinedReadStates: nil,
                topTaggedMessageIdNamespaces: Set(),
                tag: nil,
                appendMessagesFromTheSameGroup: false,
                namespaces: cloudNamespaces,
                orderStatistics: [],
                additionalData: [.peerChatState(channelId)]
            ) |> map { $0.0 })
            queue.sync {
                contexts.updateView(id: 1, view: view2, location: .peer(peerId: channelId, threadId: 99))
            }
            let msg1Pts = try host.first(account.postbox.transaction { tx -> Int32 in
                guard let msg = tx.getMessage(msg1) else { return -1 }
                for attr in msg.attributes {
                    if let v = attr as? ChannelMessageStateVersionAttribute {
                        return v.pts
                    }
                }
                return 0
            })
            result = [
                "historyRequests": engine.payloads("messages.getHistory").count,
                "msg1Pts": msg1Pts
            ]
        }
        return result
    case "syncCoreEdgePaths":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let channel = z3aChannelPeer(502)
            let user = z3aUserPeer(503)
            let msgId = MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 10)
            let storedMsg = try host.first(account.postbox.transaction { tx -> Message in
                updatePeersCustom(transaction: tx, peers: [channel, user], update: { _, updated in updated })
                let s = StoreMessage(id: msgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [.liveLocation], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "loc", attributes: [], media: [])
                _ = tx.addMessages([s], location: .Random)
                return tx.getMessage(msgId)!
            })
            let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
            let mgrDir = tempRoot.appendingPathComponent("z3a-val-\(UUID().uuidString)")
            let mgr = AccountManager<TelegramAccountManagerTypes>(
                basePath: mgrDir.path,
                isTemporary: true,
                isReadOnly: false,
                useCaches: false,
                removeDatabaseOnError: true,
                accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
            )
            defer {
                host.drainManager(mgr)
                try? FileManager.default.removeItem(at: mgrDir)
            }
            let queue = Queue()
            let impl = AccountStateManager.Impl(
                queue: queue,
                gapWaitTimeout: 1.0,
                accountPeerId: account.peerId,
                accountManager: mgr,
                postbox: account.postbox,
                network: account.network,
                callSessionManager: nil,
                shouldKeepOnlinePresence: .single(false),
                applicationInForeground: .single(false),
                peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods,
                ignoresShortSentMessages: false,
                updateConfigRequested: nil,
                isPremiumUpdated: nil,
                messagesRemovedContext: MessagesRemovedContext(),
                storyReactionContext: StoryReactionContext(),
                storyRefreshContext: StoryRefreshContext(),
                storyViewRefreshContext: StoryViewRefreshContext(),
                syncCoreVariant: .core,
                refsSkeletons: SyncCoreRefsSkeletons()
            )
            let core = impl.core!
            let feedMark = try host.first(account.postbox.transaction { tx -> ForeignFeedMark in
                ForeignFeedMark(transaction: tx, peerId: channel.id)
            })
            let tapped = Atomic<[String]>(value: [])
            let prevTags = Logger.shared.tapTags
            let prevTap = Logger.shared.tap
            Logger.shared.tapTags = ["State"]
            Logger.shared.tap = { _, line in
                let _ = tapped.modify { list in
                    var next = list
                    next.append(line)
                    return next
                }
            }
            defer {
                Logger.shared.tapTags = prevTags
                Logger.shared.tap = prevTap
                queue.sync { core.tearDown() }
            }
            let vThread = SyncCoreHistoryValidation(peerId: channel.id, threadId: 77, tag: .liveLocation, ids: [msgId])
            let vMain = SyncCoreHistoryValidation(peerId: channel.id, threadId: nil, tag: .liveLocation, ids: [msgId])
            let vEmpty = SyncCoreHistoryValidation(peerId: channel.id, threadId: nil, tag: nil, ids: [])
            let boxUser = SyncCoreHistoryValidationBox(
                validation: vMain,
                peer: user,
                previous: [msgId: storedMsg],
                storeMessages: [],
                answerIds: Set(),
                channelPts: nil,
                sentAt: FetchedAnswerAge.now(),
                gapEpoch: 0,
                holeSequence: 0,
                feedMark: feedMark
            )
            let boxEmpty = SyncCoreHistoryValidationBox(
                validation: vEmpty,
                peer: channel,
                previous: [:],
                storeMessages: [],
                answerIds: Set(),
                channelPts: nil,
                sentAt: FetchedAnswerAge.now(),
                gapEpoch: 0,
                holeSequence: 0,
                feedMark: feedMark
            )
            queue.sync {
                impl.syncCoreHistoryValidationSend(core, token: SyncCoreToken(n: 901), validation: vThread)
                impl.syncCoreHistoryValidationSend(core, token: SyncCoreToken(n: 902), validation: vMain)
                impl.syncCoreHistoryValidationConfirm(core, token: SyncCoreToken(n: 903), batch: [10], box: boxUser)
                impl.syncCoreHistoryValidationCommit(core, token: SyncCoreToken(n: 904), box: boxEmpty)
            }
            let deadline = Date().addingTimeInterval(20.0)
            while Date() < deadline {
                let count = tapped.with { $0.filter { $0.contains("the request cannot be built") }.count }
                if count >= 2 { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            queue.sync {}
            let unbuildableCount = tapped.with { $0.filter { $0.contains("the request cannot be built") }.count }
            result = [
                "unbuildableCount": unbuildableCount,
                "getHistoryRequests": engine.payloads("messages.getHistory").count,
                "getMessagesRequests": engine.payloads("channels.getMessages").count
            ]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
