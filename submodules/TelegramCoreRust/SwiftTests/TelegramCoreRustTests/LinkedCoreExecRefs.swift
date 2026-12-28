#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func packedPeer(_ value: Any) -> Int64 {
    (value as? [Int64]).map { coreExecPeerId($0).toInt64() } ?? 0
}

private func unpackedPeer(_ value: Int64) -> Any {
    value == 0 ? NSNull() : coreExecPeerValue(PeerId(value)) as Any
}

private func referenceItem(_ fields: [Any]) -> PendingSyncReferences.Item {
    PendingSyncReferences.Item(kind: Int32(fields[0] as! Int), keyPeer: packedPeer(fields[1]), sourcePeer: packedPeer(fields[2]), sourceNamespace: Namespaces.Message.Cloud, sourceId: Int32(fields[3] as! Int), target: Int64(fields[4] as! Int), targetPeer: packedPeer(fields[5]), visible: fields[6] as! Bool)
}

private func referenceItems(_ driver: CoreExecDriver) throws -> [[Any]] {
    try driver.transaction { transaction in
        (transaction.getPreferencesEntry(key: PreferencesKeys.pendingSyncReferences)?.get(PendingSyncReferences.self)?.items ?? []).map { item -> [Any] in
            [Int(item.kind), unpackedPeer(item.keyPeer), unpackedPeer(item.sourcePeer), Int(item.sourceId), Int(item.target), unpackedPeer(item.targetPeer), item.visible]
        }
    }
}

private func threadInfoItems(_ driver: CoreExecDriver) throws -> [[Any]] {
    try driver.transaction { transaction in
        (transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items ?? []).map { item -> [Any] in
            [unpackedPeer(item.peerId), Int(item.threadId), item.refresh]
        }
    }
}

private func refsOps() -> (CoreExecDriver, [Any]) throws -> Bool {
    let references = PendingMessageReferences()
    return { driver, action in
        switch action[0] as! String {
        case "references":
            driver.manager!.setPendingMessageReferences(references)
        case "loading":
            let peerId = coreExecPeerId(action[1])
            driver.observations.append(references.hasLoadingReferences(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(action[2] as! Int))))
        case "seedRefs":
            let items = (action[1] as! [[Any]]).map(referenceItem)
            try driver.transaction { transaction in
                syncCoreUpdatePendingSyncReferences(transaction: transaction, { $0 + items })
            }
        case "seedRefRange":
            let kind = Int32(action[1] as! Int)
            let source = packedPeer(action[2])
            let first = action[3] as! Int
            let count = action[4] as! Int
            let items = (first ..< first + count).map { target in
                PendingSyncReferences.Item(kind: kind, keyPeer: 0, sourcePeer: source, sourceNamespace: Namespaces.Message.Cloud, sourceId: 1, target: Int64(target), targetPeer: 0, visible: false)
            }
            try driver.transaction { transaction in
                syncCoreUpdatePendingSyncReferences(transaction: transaction, { $0 + items })
            }
        case "seedThreadInfos":
            let items = (action[1] as! [[Any]]).map { fields in
                PendingForumThreadInfos.Item(PeerAndBoundThreadId(peerId: coreExecPeerId(fields[0]), threadId: Int64(fields[1] as! Int)), refresh: fields[2] as! Bool)
            }
            try driver.transaction { transaction in
                transaction.setPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos, value: PreferencesEntry(PendingForumThreadInfos(items: items)))
            }
        case "monoforum":
            let id = coreExecPeerId(action[1])
            let peer = TelegramChannel(id: id, accessHash: .personal(1), title: "Direct", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isMonoforum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            try driver.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            }
        case "refItems":
            driver.observations.append(try referenceItems(driver))
        case "threadInfos":
            driver.observations.append(try threadInfoItems(driver))
        case "waitRefItems":
            let count = action[1] as! Int
            try driver.wait("\(count) reference items") {
                (try? referenceItems(driver).count) == count
            }
        case "waitThreadInfos":
            let count = action[1] as! Int
            try driver.wait("\(count) pending thread infos") {
                (try? threadInfoItems(driver).count) == count
            }
        case "story":
            let storyId = StoryId(peerId: coreExecPeerId(action[1]), id: Int32(action[2] as! Int))
            driver.observations.append(try driver.transaction { transaction -> Any in
                guard let entry = transaction.getStory(id: storyId) else {
                    return NSNull()
                }
                if case let .item(item)? = entry.get(Stories.StoredItem.self) {
                    return ["item", Int(item.id), Int(item.timestamp), Int(item.expirationTimestamp)] as [Any]
                }
                return entry.data.isEmpty ? "empty" : "other"
            })
        case "file":
            let mediaId = MediaId(namespace: Namespaces.Media.CloudFile, id: Int64(action[1] as! Int))
            driver.observations.append(try driver.transaction { transaction -> Any in
                (transaction.getMedia(mediaId) as? TelegramMediaFile).map { $0.mimeType as Any } ?? NSNull()
            })
        case "threadTitle":
            let peerId = coreExecPeerId(action[1])
            let threadId = Int64(action[2] as! Int)
            driver.observations.append(try driver.transaction { transaction -> Any in
                return transaction.getMessageHistoryThreadInfo(peerId: peerId, threadId: threadId)?.data.get(MessageHistoryThreadData.self).map { $0.info.title as Any } ?? NSNull()
            })
        case "waitText":
            let peerId = coreExecPeerId(action[1])
            let id = action[2] as! Int
            let text = action[3] as! String
            try driver.wait("message \(id) \(text)") {
                (try? driver.messages(peerId).contains { $0[0] as! Int == id && $0[1] as! String == text }) == true
            }
        case "pause":
            Thread.sleep(forTimeInterval: 0.3)
            try driver.settle()
        default:
            return false
        }
        return true
    }
}

func observeLinkedCoreExecRefs(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    return try runLinkedCoreExec(input, host: host, extra: refsOps())
}
#endif
