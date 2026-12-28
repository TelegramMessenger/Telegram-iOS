#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

func observeLinkedZ4bEdges(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, network in
        switch input["op"] as! String {
        case "scheduled":
            try z4bEdgesScheduled(input: input, account: account, network: network, host: host, into: &result)
        case "channels":
            try z4bEdgesChannels(input: input, account: account, host: host, into: &result)
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return result
}

private func z4bEdgesWait(_ name: String, _ condition: () throws -> Bool) throws {
    let deadline = Date().addingTimeInterval(20)
    while try !condition() {
        if Date() > deadline {
            throw NSError(domain: "wait timed out: \(name)", code: 1)
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func z4bEdgesScheduled(input: [String: Any], account: Account, network: ScriptedEngine, host: OfflineAccountCase, into result: inout [String: Any]) throws {
    let method = "messages.sendScheduledMessages"
    try host.seedUsers([41], in: account)
    let id = MessageId(peerId: PeerId(41), namespace: Namespaces.Message.ScheduledCloud, id: Int32(input["message"] as! Int))
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "later", attributes: [], media: [])], location: .Random)
        return true
    })
    for (name, error) in input["errors"] as! [String: String] {
        network.enqueue(name, [.error(error)])
    }
    let running = managedApplyPendingScheduledMessagesActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
    defer { running.dispose() }
    func state() throws -> [Bool] {
        try host.first(account.postbox.transaction { transaction -> [Bool] in
            [transaction.getMessage(id) != nil, transaction.getPendingMessageAction(type: .sendScheduledMessageImmediately, id: id) != nil]
        })
    }
    result["initial"] = try state()
    let entered = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let blocker = account.postbox.transaction { _ -> Void in
        entered.signal()
        _ = resume.wait(timeout: .now() + 20.0)
    }.start()
    defer { blocker.dispose() }
    try z4bEdgesWait("postbox blocked") { entered.wait(timeout: .now()) == .success }
    let cleared = Atomic<Bool>(value: false)
    let marking = account.postbox.transaction { transaction -> Void in
        transaction.setPendingMessageAction(type: .sendScheduledMessageImmediately, id: id, action: SendScheduledMessageImmediatelyAction())
    }.start()
    let clearing = account.postbox.transaction { transaction -> Void in
        transaction.setPendingMessageAction(type: .sendScheduledMessageImmediately, id: id, action: nil)
    }.start(completed: { _ = cleared.swap(true) })
    defer {
        marking.dispose()
        clearing.dispose()
    }
    resume.signal()
    try z4bEdgesWait("action cleared") { cleared.with { $0 } }
    result["withdrawn"] = try state()
    result["withdrawnRequests"] = network.payloads(method).count
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        transaction.setPendingMessageAction(type: .sendScheduledMessageImmediately, id: id, action: SendScheduledMessageImmediatelyAction())
        return true
    })
    try z4bEdgesWait("message removed") { try !state()[0] }
    result["sent"] = try state()
    result["rpc"] = network.payloads(method).map { Array($0) }
}

private func z4bEdgesChannels(input: [String: Any], account: Account, host: OfflineAccountCase, into result: inout [String: Any]) throws {
    func channelId(_ value: Int) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(Int64(value)))
    }
    let channels = input["channels"] as! [[Int]]
    let holes = input["holes"] as! [[Int]]
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        for row in channels {
            let info: TelegramChannelInfo = row[2] == 1 ? .broadcast(TelegramChannelBroadcastInfo(flags: [])) : .group(TelegramChannelGroupInfo(flags: []))
            let channel = TelegramChannel(id: channelId(row[0]), accessHash: .personal(1), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
            let groupId: PeerGroupId = row[1] == 0 ? .root : Namespaces.PeerGroup.archive
            transaction.updatePeerChatListInclusion(channel.id, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: nil, minTimestamp: Int32(row[3])))
        }
        for row in holes {
            let groupId: PeerGroupId = row[0] == 0 ? .root : Namespaces.PeerGroup.archive
            transaction.addChatListHole(groupId: groupId, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: channelId(row[1]), namespace: Namespaces.Message.Cloud, id: 1), timestamp: Int32(row[2]))))
        }
        return true
    })
    let listed = try host.first(account.postbox.transaction { transaction -> [[Int64]] in
        [PeerGroupId.root, Namespaces.PeerGroup.archive].map { groupId in
            transaction.chatListGetAllPeerIds(groupId: groupId).map { $0.id._internalGetInt64Value() }
        }
    })
    result["listed"] = listed
    let engine = TelegramEngine(account: account)
    result["channels"] = try (input["counts"] as! [Int]).map { count -> [Int64] in
        try host.first(engine.messages.getAllLocalChannels(count: count)).map { $0.id._internalGetInt64Value() }
    }
}
#endif
