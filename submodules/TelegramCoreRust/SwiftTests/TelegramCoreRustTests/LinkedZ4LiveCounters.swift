#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func z4LcMakeChannel(id: PeerId, flags: TelegramChannelFlags) -> TelegramChannel {
    TelegramChannel(
        id: id,
        accessHash: .personal(id.id._internalGetInt64Value() + 4000),
        title: "Forum",
        username: nil,
        photo: [],
        creationDate: 0,
        version: 1,
        participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: [])),
        flags: flags,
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

func observeLinkedZ4LiveCounters(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, network in
        try host.seedUsers([41, 42, 1000], in: account)
        let forumId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(70))
        let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(80))
        _ = try host.first(account.postbox.transaction { transaction in
            let peers: [Peer] = [
                z4LcMakeChannel(id: forumId, flags: [.isForum]),
                TelegramSecretChat(id: secretId, creationDate: 0, regularPeerId: PeerId(41), accessHash: 500, role: .creator, embeddedState: .terminated, messageAutoremoveTimeout: nil)
            ]
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
        var gates: [String: DispatchGroup] = [:]
        if let replies = input["replies"] as? [String: [Any]] {
            for (method, values) in replies {
                network.enqueue(method, values.map { value in
                    if let err = value as? String {
                        return .error(err)
                    }
                    if let rpcErr = value as? [Any], let code = rpcErr.first as? Int, let text = rpcErr.last as? String {
                        return .rpcError(Int32(code), text)
                    }
                    if let held = value as? [String: Any] {
                        let gate = DispatchGroup()
                        gate.enter()
                        gates[held["gate"] as! String] = gate
                        return .after(gate, delay: .milliseconds(0), Data(held["data"] as! [UInt8]))
                    }
                    return .value(Data(value as! [UInt8]))
                })
            }
        }
        defer {
            for gate in gates.values {
                gate.leave()
            }
        }
        for action in input["actions"] as! [[String: Any]] {
            switch action["op"] as! String {
            case "fillCounterRaced":
                let peerId = PeerId(action["peer"] as! Int64)
                let key = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.resetMessageCounter(key, holeUpperBound: 100, count: 2, confirmed: false, answerMessageIds: [])
                })
                let done = host.expectation(description: "fillCounter")
                let disp = _internal_fillMessageCounterHole(account: account, key: key).start(completed: {
                    done.fulfill()
                })
                let req1 = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in network.payloads("messages.getUnreadMentions").count >= 1 }, object: nil)
                host.wait(for: [req1], timeout: 20)
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.touchMessageCounter(key)
                })
                gates.removeValue(forKey: "m1")!.leave()
                host.wait(for: [done], timeout: 20)
                disp.dispose()
                let holesLeft = try host.first(account.postbox.transaction { $0.getMessageCounterHoles(key).count })
                trace.append(holesLeft)
            case "fillCounterPageEdge":
                let peerId = PeerId(action["peer"] as! Int64)
                let key = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
                let msgId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10)
                let members: [Int32] = try host.first(account.postbox.transaction { transaction in
                    let msg = StoreMessage(id: msgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "hi", attributes: [ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false)], media: [])
                    _ = transaction.addMessages([msg], location: .Random)
                    transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: msgId, action: ConsumePersonalMessageAction())
                    transaction.resetMessageCounter(key, holeUpperBound: 100, count: 2, confirmed: false, answerMessageIds: [])
                    fillMessageCounterPage(transaction: transaction, key: key, range: 1 ... 100, pageIds: [99, 10], count: 1)
                    return transaction.getMessageCounterMembers(key, from: 0, limit: 10)
                })
                let nextResult = try host.first(_internal_nextUnseenMessage(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, key: key))
                let nextTag: String
                switch nextResult {
                case .none: nextTag = "none"
                case .loading: nextTag = "loading"
                case let .message(id): nextTag = "msg:\(id.id)"
                }
                trace.append([members, nextTag] as [Any])
            case "liveLocationChecks":
                let peerId = PeerId(41)
                let noMapMsg = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 5), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "plain", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let revalidateEmpty = liveLocationMessageIdsToRevalidate([noMapMsg], accountPeerId: account.peerId, timestamp: 10000)
                let secretMsgId = MessageId(peerId: secretId, namespace: Namespaces.Message.Cloud, id: 6)
                let userMsgId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 7)
                let userMsgId2 = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 8)
                _ = try host.first(account.postbox.transaction { transaction in
                    let sMsg = StoreMessage(id: secretMsgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "s", attributes: [], media: [])
                    let uMsg = StoreMessage(id: userMsgId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "u", attributes: [], media: [])
                    let uMsg2 = StoreMessage(id: userMsgId2, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "u2", attributes: [], media: [])
                    _ = transaction.addMessages([sMsg, uMsg, uMsg2], location: .Random)
                })
                let prevConsole = Logger.shared.logToConsole
                Logger.shared.logToConsole = true
                defer { Logger.shared.logToConsole = prevConsole }
                let secretDone = try host.terminal(_internal_refreshLiveLocationMessages(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, messageIds: [secretMsgId]))
                let errDone = try host.terminal(_internal_refreshLiveLocationMessages(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, messageIds: [userMsgId]))
                let q = Queue()
                var reval: LiveLocationRevalidations? = LiveLocationRevalidations(queue: q, postbox: account.postbox, network: account.network, accountPeerId: account.peerId)
                reval!.update(observer: 9999, messageIds: [userMsgId2])
                let obs = reval!.addObserver()
                reval!.update(observer: obs, messageIds: [userMsgId2])
                let req = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in network.payloads("messages.getMessages").count >= 3 }, object: nil)
                host.wait(for: [req], timeout: 20)
                q.sync {}
                reval = nil
                gates.removeValue(forKey: "live1")!.leave()
                trace.append([revalidateEmpty.count, secretDone, errDone] as [Any])
            case "interactiveReadActions":
                _ = try host.first(account.postbox.transaction { transaction in
                    let info = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: PeerId(41), info: EngineMessageHistoryThread.Info(title: "T", icon: nil, iconColor: 0), incomingUnreadCount: 1, isMarkedUnread: false, maxIncomingReadId: 1, maxKnownMessageId: 5, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
                    if let entry = StoredMessageHistoryThreadInfo(info) {
                        transaction.setMessageHistoryThreadInfo(peerId: forumId, threadId: 500, info: entry)
                    }
                    let badEntry = StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data()), summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
                    transaction.setMessageHistoryThreadInfo(peerId: forumId, threadId: 501, info: badEntry)
                    let badMsg = StoreMessage(id: MessageId(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 4), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 501, timestamp: 99, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(41), text: "b", attributes: [], media: [])
                    let existing = StoreMessage(id: MessageId(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 5), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 500, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(41), text: "old", attributes: [], media: [])
                    _ = transaction.addMessages([badMsg, existing], location: .Random)
                    transaction.closeHistoryRange(peerId: forumId, threadId: 500, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
                })
                let d1 = _internal_installInteractiveReadMessagesAction(postbox: account.postbox, stateManager: account.stateManager, peerId: forumId, threadId: 500)
                let d2 = _internal_installInteractiveReadReactionsAction(postbox: account.postbox, stateManager: account.stateManager, peerId: PeerId(41), getVisibleRange: {
                    VisibleMessageRange(lowerBound: MessageIndex.lowerBound(peerId: PeerId(41)), upperBound: nil)
                }, didReadReactionsInMessages: { _ in })
                let unreadAfter: Int32 = try host.first(account.postbox.transaction { transaction in
                    let m = StoreMessage(id: MessageId(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 6), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 500, timestamp: 101, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(41), text: "new", attributes: [], media: [])
                    _ = transaction.addMessages([m], location: .Random)
                    let localUnique = StoreMessage(peerId: PeerId(41), namespace: Namespaces.Message.Local, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 102, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(41), text: "loc", attributes: [], media: [])
                    _ = transaction.addMessages([localUnique], location: .Random)
                    return transaction.getMessageHistoryThreadInfo(peerId: forumId, threadId: 500)?.data.get(MessageHistoryThreadData.self)?.incomingUnreadCount ?? -1
                })
                d1.dispose()
                d2.dispose()
                trace.append(unreadAfter)
            case "coreThreadHoleTracker":
                let mgr = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/z4lc-core", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}))
                let coreAccount = Account(accountManager: mgr, id: AccountRecordId(rawValue: 3), basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: account.network, networkArguments: account.networkArguments, peerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, supplementary: true, isSupportUser: false, syncCoreVariant: .core)
                let q = Queue()
                let gotHoles = host.expectation(description: "trackerHoles")
                var tracker: ReplyThreadHoleTracker?
                q.sync {
                    tracker = ReplyThreadHoleTracker(queue: q, postbox: coreAccount.postbox, network: coreAccount.network, accountPeerId: coreAccount.peerId, stateManager: coreAccount.stateManager, pendingReferences: nil, peerId: forumId, threadId: 777, maxMessage: MessageId(peerId: forumId, namespace: Namespaces.Message.Cloud, id: 10), initialFilledHoles: IndexSet(), updated: { _ in
                        gotHoles.fulfill()
                    })
                }
                host.wait(for: [gotHoles], timeout: 20)
                let viewDisp = coreAccount.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: forumId, threadId: 777), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: []).start()
                let waitTick = host.expectation(description: "holeView")
                let holeDisp = coreAccount.postbox.messageHistoryHolesView().start(next: { view in
                    if !view.entries.isEmpty {
                        waitTick.fulfill()
                    }
                })
                host.wait(for: [waitTick], timeout: 20)
                holeDisp.dispose()
                viewDisp.dispose()
                q.sync {
                    tracker?.dispose()
                    tracker = nil
                }
                host.drainManager(mgr)
                trace.append(true)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            payloads[method] = network.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": payloads]
}
#endif
