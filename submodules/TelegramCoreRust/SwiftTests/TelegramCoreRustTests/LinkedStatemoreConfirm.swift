#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func confirmPeer(_ value: Any) -> PeerId {
    let pair = value as! [NSNumber]
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(pair[0].int32Value), id: PeerId.Id._internalFromInt64Value(pair[1].int64Value))
}

private func confirmId(_ value: Any) -> MessageId {
    let entry = value as! [Any]
    return MessageId(peerId: confirmPeer(entry[0]), namespace: (entry[1] as! NSNumber).int32Value, id: (entry[2] as! NSNumber).int32Value)
}

private func confirmIdValue(_ id: MessageId) -> [Any] {
    [[id.peerId.namespace._internalGetInt32Value(), id.peerId.id._internalGetInt64Value()] as [Any], id.namespace, id.id]
}

private func confirmStore(_ spec: [String: Any], transaction: Transaction) {
    let id = confirmId(spec["id"]!)
    var attributes: [MessageAttribute] = []
    if let deferred = spec["deferred"] as? [Any] {
        attributes.append(DeferredCloudIdMessageAttribute(id: (deferred[0] as! NSNumber).int32Value, pts: (deferred[1] as? NSNumber)?.int32Value))
    }
    var media: [Media] = []
    if let resource = (spec["file"] as? NSNumber)?.int64Value {
        media.append(TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: resource),
            partialReference: nil, resource: LocalFileMediaResource(fileId: resource), previewRepresentations: [],
            videoThumbnails: [], immediateThumbnailData: nil, mimeType: "text/plain", size: 3, attributes: [], alternativeRepresentations: []))
    }
    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
        timestamp: 100 + id.id, flags: [], tags: [], globalTags: [],
        localTags: (spec["tagged"] as? Bool) == true ? [.DeferredCloudId] : [], forwardInfo: nil, authorId: nil,
        text: spec["text"] as? String ?? "s", attributes: attributes, media: media)], location: .Random)
}

private func confirmSeed(_ input: [String: Any], transaction: Transaction) {
    var peers: [Peer] = []
    for value in input["forumBots"] as? [NSNumber] ?? [] {
        peers.append(TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(value.int64Value)),
            accessHash: .personal(9), firstName: "Bot", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }
    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
    for spec in input["messages"] as? [[String: Any]] ?? [] {
        confirmStore(spec, transaction: transaction)
    }
}

private func confirmationValue(_ confirmation: StoredMessageConfirmation) -> [String: Any] {
    let existing = confirmation.existing.map { message -> [Any] in
        guard case let .Id(id) = message.id else {
            return []
        }
        return [confirmIdValue(id), message.text, message.threadId.map { $0 as Any } ?? NSNull()]
    }
    return ["existing": existing, "missing": confirmation.missing.sorted().map(confirmIdValue)]
}

private func confirmState(_ transaction: Transaction, _ peers: [PeerId]) -> [Any] {
    var result: [Any] = []
    for peerId in peers {
        for namespace in [Namespaces.Message.Cloud, Namespaces.Message.Local] {
            for id in transaction.messageIdsInRange(peerId: peerId, namespace: namespace, range: 1 ... Int32.max - 1, limit: 100) {
                guard let message = transaction.getMessage(id) else {
                    continue
                }
                result.append([confirmIdValue(id), message.text, message.localTags.contains(.DeferredCloudId),
                    message.attributes.contains { $0 is DeferredCloudIdMessageAttribute }] as [Any])
            }
        }
    }
    return result
}

func observeLinkedStatemoreConfirm(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: [Any] = []
    try host.withAccount { account, engine in
        for reply in input["replies"] as? [[Any]] ?? [] {
            let scripts = (reply[1] as! [Any]).map { value -> ScriptedEngine.Reply in
                if let error = value as? String {
                    return .error(error)
                }
                return .value(Data((value as! [NSNumber]).map(\.uint8Value)))
            }
            engine.enqueue(reply[0] as! String, scripts)
        }
        try host.first(account.postbox.transaction { confirmSeed(input, transaction: $0) })
        for step in input["steps"] as! [[Any]] {
            let name = step[0] as! String
            switch name {
            case "confirm", "once":
                let ids = (step[1] as! [Any]).map(confirmId)
                if name == "confirm" {
                    let result = Atomic<StoredMessageConfirmation?>(value: nil)
                    let request = confirmStoredMessages(accountPeerId: account.peerId, postbox: account.postbox,
                        source: .network(account.network), ids: ids).start(next: { value in let _ = result.swap(value) })
                    defer { request.dispose() }
                    let deadline = Date().addingTimeInterval(30)
                    while result.with({ $0 == nil }) && Date() < deadline {
                        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                    }
                    guard let confirmation = result.with({ $0 }) else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    output.append(confirmationValue(confirmation))
                } else {
                    let outcome = try host.first(confirmStoredMessagesOnce(accountPeerId: account.peerId, postbox: account.postbox,
                        source: .network(account.network), ids: ids)
                        |> map { value -> [String: Any] in confirmationValue(value) }
                        |> `catch` { error -> Signal<[String: Any], NoError> in
                            .single(["error": error.errorDescription ?? ""])
                        })
                    output.append(outcome)
                }
            case "payloads":
                output.append(engine.payloads(step[1] as! String).map { [UInt8]($0) })
            case "apply":
                let ids = (step[1] as! [Any]).map(confirmId)
                let versioned = Set((step[2] as! [Any]).map(confirmId))
                let file = step[3] as! NSNumber
                let resource = LocalFileMediaResource(fileId: file.int64Value)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data("abc".utf8), synchronous: true)
                let cached = account.postbox.mediaBox.completedResourcePath(resource) != nil
                let deleted = try host.first(account.postbox.transaction { transaction -> [Any] in
                    var versions: [MessageId: UInt32] = [:]
                    for id in ids {
                        if versioned.contains(id), let message = transaction.getMessage(id) {
                            versions[id] = message.stableVersion
                        }
                    }
                    let confirmation = StoredMessageConfirmation(existing: [], peers: AccumulatedPeers(), missing: Set(ids))
                    return applyStoredMessageConfirmation(transaction: transaction, accountPeerId: account.peerId,
                        mediaBox: account.postbox.mediaBox, confirmation: confirmation, versions: versions).map(confirmIdValue)
                })
                let deadline = Date().addingTimeInterval(20)
                while account.postbox.mediaBox.completedResourcePath(resource) != nil && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                }
                output.append([cached, deleted, account.postbox.mediaBox.completedResourcePath(resource) != nil] as [Any])
            case "ghost":
                let chats = (step[1] as! [Any]).map(confirmPeer)
                var tops: [PeerId: MessageId] = [:]
                for id in (step[2] as! [Any]).map(confirmId) {
                    tops[id.peerId] = id
                }
                let stored = (step[3] as! [Any]).map(confirmId).map { id in
                    StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1,
                        flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [])
                }
                var groups: [PeerId: PeerGroupId] = [:]
                for value in step[4] as! [Any] {
                    groups[confirmPeer(value)] = .group(1)
                }
                let fetched = FetchedChatList(chatPeerIds: chats, peers: AccumulatedPeers(), notificationSettings: [:], ttlPeriods: [:],
                    viewForumAsMessages: [:], readStates: [:], mentionTagSummaries: [:], reactionTagSummaries: [:],
                    pollVoteTagSummaries: [:], channelStates: [:], storeMessages: stored, topMessageIds: tops, lowerNonPinnedIndex: nil,
                    pinnedItemIds: nil, folderSummaries: [:], peerGroupIds: groups, threadInfos: [:], inputStates: [])
                let limit = StoredMessageConfirmation.ghostTailPageLimit
                StoredMessageConfirmation.ghostTailPageLimit = (step[5] as! NSNumber).intValue
                defer { StoredMessageConfirmation.ghostTailPageLimit = limit }
                output.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    [fetchedChatTopMessageIds(fetched).sorted { $0.key < $1.key }.map { confirmIdValue(MessageId(peerId: $0.key, namespace: Namespaces.Message.Cloud, id: $0.value)) },
                        storedCloudMessagesAboveTopMessages(transaction: transaction, fetchedChats: fetched).map(confirmIdValue)]
                }))
            case "deferred":
                let peerId = confirmPeer(step[1])
                let holes = step[2] as! [[NSNumber]]
                let pts = (step[3] as! NSNumber).int32Value
                output.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let state = transaction.getState() as? AuthorizedAccountState ?? AuthorizedAccountState(isTestingEnvironment: true,
                        masterDatacenterId: 2, peerId: account.peerId, state: nil, invalidatedChannels: [])
                    transaction.setState(state.changedState(AuthorizedAccountState.State(pts: pts, qts: 0, date: 1, seq: 0)))
                    transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere,
                        range: 1 ... Int32.max - 1)
                    for hole in holes {
                        transaction.addHole(peerId: peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere,
                            range: hole[0].int32Value ... hole[1].int32Value)
                    }
                    let probes = (step[4] as! [[Any]]).map { probe -> Bool in
                        sentMessageCloudIdIsInPlace(transaction: transaction, peerId: peerId, cloudId: (probe[0] as! NSNumber).int32Value,
                            ptsBefore: (probe[1] as? NSNumber)?.int32Value)
                    }
                    let references = (step[5] as! [Any]).map(confirmId).map { confirmIdValue(sentMessageReferenceId(transaction: transaction, messageId: $0)) }
                    applyDeferredCloudIds(transaction: transaction)
                    return [probes, references, confirmState(transaction, [peerId])]
                }))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return output
}
#endif
