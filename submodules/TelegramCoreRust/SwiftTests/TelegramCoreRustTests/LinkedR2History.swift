#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func r2HistoryWait(_ label: String, _ condition: () -> Bool) throws {
    let limit = Date().addingTimeInterval(30)
    while !condition() {
        if Date() > limit {
            throw NSError(domain: label, code: 1)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func r2HistoryPump(_ seconds: Double) {
    let limit = Date().addingTimeInterval(seconds)
    while Date() < limit {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func r2HistoryMessage(_ peer: PeerId, id: Int32?, text: String) -> StoreMessage {
    if let id {
        return StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer, text: text, attributes: [], media: [])
    }
    return StoreMessage(peerId: peer, namespace: Namespaces.Message.Cloud, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer, text: text, attributes: [], media: [])
}

private func r2HistoryTexts(_ transaction: Transaction, _ peer: PeerId) -> [String] {
    var texts: [String] = []
    transaction.withAllMessages(peerId: peer, { message in
        texts.append(message.text)
        return true
    })
    return texts.sorted()
}

private func r2HistoryFill(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws -> Any {
    let user = (input["peer"] as! NSNumber).int64Value
    let peerId = PeerId(user)
    try host.seedUsers([user], in: account)
    let texts = input["texts"] as! [String]
    let store = try host.first(account.postbox.transaction { transaction -> (StoredMessageConfirmation?) -> Signal<FetchMessageHistoryHoleResult?, NoError> in
        let answer = HistoryFillAnswer(storeMessages: [r2HistoryMessage(peerId, id: nil, text: texts[0]), r2HistoryMessage(peerId, id: 5, text: texts[1])], parsedPeers: AccumulatedPeers(), ids: [5], fullIds: [MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 5)], serverCount: nil, serverOffsetIdOffset: nil, serverInexact: false, responseTopics: [], channelPts: nil)
        return historyFillStore(transaction: transaction, postbox: account.postbox, source: .network(account.network), accountPeerId: account.peerId, peer: transaction.getPeer(peerId)!, peerInput: .direct(peerId: peerId, threadId: nil), namespace: Namespaces.Message.Cloud, space: .everywhere, answer: answer, filledRange: 1 ... Int32.max - 1, closedRange: 1 ... Int32.max - 1, closedStrictFilledIndices: IndexSet(), reconciliation: nil, sentAt: FetchedAnswerAge.now(), answeredAt: FetchedAnswerAge.now(), newestAtSend: nil, pendingReferences: nil)
    })
    let result = try host.first(store(nil))
    let stored = try host.first(account.postbox.transaction { r2HistoryTexts($0, peerId) })
    return ["filled": result != nil, "stored": stored] as [String: Any]
}

private func r2HistoryValidation(_ input: [String: Any], host: OfflineAccountCase, account: Account) throws -> Any {
    let user = (input["peer"] as! NSNumber).int64Value
    let peerId = PeerId(user)
    try host.seedUsers([user], in: account)
    let texts = input["texts"] as! [String]
    let stored = try host.first(account.postbox.transaction { transaction -> [String] in
        let box = SyncCoreHistoryValidationBox(validation: SyncCoreHistoryValidation(peerId: peerId, threadId: nil, tag: nil, ids: []), peer: transaction.getPeer(peerId)!, previous: [:], storeMessages: [r2HistoryMessage(peerId, id: nil, text: texts[0]), r2HistoryMessage(peerId, id: 5, text: texts[1])], answerIds: [], channelPts: nil, sentAt: FetchedAnswerAge.now(), gapEpoch: 0, holeSequence: 0, feedMark: ForeignFeedMark(transaction: transaction, peerId: peerId))
        box.foundMessages = [r2HistoryMessage(peerId, id: nil, text: texts[2]), r2HistoryMessage(peerId, id: 6, text: texts[3])]
        syncCoreHistoryValidationWrite(transaction: transaction, postbox: account.postbox, box: box)
        return r2HistoryTexts(transaction, peerId)
    })
    return ["stored": stored]
}

private func r2HistoryPreload(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws -> Any {
    let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value((input["channel"] as! NSNumber).int64Value))
    let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value((input["group"] as! NSNumber).int64Value))
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: nil, invalidatedChannels: []))
        let channel = TelegramChannel(id: channelId, accessHash: .personal(1), title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let group = TelegramGroup(id: groupId, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        updatePeersCustom(transaction: transaction, peers: [channel, group], update: { _, updated in updated })
        transaction.updatePeerCachedData(peerIds: Set([channelId]), update: { _, _ in
            CachedChannelData().withUpdatedMigrationReference(ChannelMigrationReference(maxMessageId: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 100)))
        })
        transaction.closeHistoryRange(peerId: channelId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
    })
    engine.route("messages.getHistory") { _ in
        .after(DispatchGroup(), delay: .seconds(600), Data())
    }
    let logged = Atomic<[String]>(value: [])
    let previousTags = Logger.shared.tapTags
    let previousTap = Logger.shared.tap
    Logger.shared.tapTags = ["HistoryPreload"]
    Logger.shared.tap = { _, line in
        let _ = logged.modify { $0 + [line] }
    }
    defer {
        Logger.shared.tapTags = previousTags
        Logger.shared.tap = previousTap
    }
    let network = ValuePromise<AccountNetworkState>(.waitingForNetwork)
    var manager: ChatHistoryPreloadManager? = ChatHistoryPreloadManager(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, networkState: network.get(), preloadItemsSignal: .single([]))
    var handles: [Disposable] = []
    defer {
        handles.forEach { $0.dispose() }
        manager = nil
        r2HistoryPump(0.2)
    }
    manager!.start()
    let added: () -> Int = {
        logged.with { $0.filter { $0.hasPrefix("update from nil") }.count }
    }
    handles.append(manager!.addAdditionalPeerId(peerId: channelId))
    try r2HistoryWait("channel hole", { added() == 1 })
    handles.append(manager!.addAdditionalPeerId(peerId: groupId))
    try r2HistoryWait("group hole", { added() == 2 })
    if input["releaseFirst"] as! Bool {
        handles[0].dispose()
        try r2HistoryWait("channel released", { logged.with { $0.contains { $0.hasPrefix("update from Optional") && $0.contains("to nil") } } })
    }
    network.set(.online(proxy: nil))
    if !(input["releaseFirst"] as! Bool) {
        try r2HistoryWait("history requested", { !engine.payloads("messages.getHistory").isEmpty })
    }
    r2HistoryPump(1.5)
    return ["holesAdded": added(), "requests": engine.payloads("messages.getHistory").count] as [String: Any]
}

func observeLinkedR2History(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        switch input["kind"] as! String {
        case "fill":
            output = try r2HistoryFill(input, host: host, account: account, engine: engine)
        case "validation":
            output = try r2HistoryValidation(input, host: host, account: account)
        default:
            output = try r2HistoryPreload(input, host: host, account: account, engine: engine)
        }
    }
    return output
}
#endif
