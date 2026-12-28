import Foundation
import SwiftSignalKit
@testable import Postbox

private func viewChecksAfterClose(_ directory: String) -> [Any] {
    var client: Postbox? = first(openPostbox(basePath: directory + "/view-checks", seedConfiguration: seed,
        encryptionParameters: encryption.withForceEncryptionIfNoSet(false), timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: false, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true,
        removeDatabaseOnError: false) |> mapToSignal { state -> Signal<Postbox, NoError> in
            switch state {
            case .error: fatalError("view checks could not open Postbox")
            case .upgrading: return .complete()
            case let .postbox(client):
                return combineLatest(client.mediaBox.storageBox.totalSize(), client.mediaBox.cacheStorageBox.totalSize()) |> map { _ in client }
            }
        })
    let queue = client!.queue
    let peer = PeerId(21901)
    let id = MessageId(peerId: peer, namespace: 0, id: 1)
    let location = ChatLocationInput.peer(peerId: peer, threadId: nil)
    let (transaction, exists, histories, hidden) = first(client!.transaction { tx in
        let impl = tx.postboxImpl!
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: nil, timestamp: 10, flags: [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: nil, text: "history", attributes: [], media: [])
        _ = tx.addMessages([message], location: .Random)
        let interest = impl.aroundMessageOfInterestHistoryViewForChatLocation(location,
            ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 4,
            topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
            namespaces: .all, orderStatistics: [], customUnreadMessageId: nil, additionalData: [], useRootInterfaceStateForThread: false)
        let byId = impl.aroundIdMessageHistoryViewForLocation(location,
            ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 4, messageId: id,
            topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
            namespaces: .all, orderStatistics: [])
        let byAnchor = impl.aroundMessageHistoryViewForLocation(location,
            ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], anchor: .upperBound, count: 4,
            fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil,
            appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [])
        return (tx, tx.messageExists(id: id), [interest, byId, byAnchor], impl.addHiddenChatFilterAndChatIds(peerIds: [peer]))
    })
    let wasHidden = first(client!.transaction { $0.postboxImpl!.isChatHidden(peerId: peer) })
    client = nil
    var results: [Any] = []
    queue.sync {
        let released = transaction.postboxImpl == nil
        let closedHistories = histories.map { history in
            var events: [String] = []
            let subscription = history.start(next: { _ in events.append("next") }, completed: { events.append("complete") })
            subscription.dispose()
            return events
        }
        hidden.dispose()
        results = [exists, wasHidden, released, transaction.messageExists(id: id), closedHistories]
    }
    queue.sync {}
    return results
}

private func viewChecksContactIdentity(_ box: Postbox) -> [Any] {
    let identity = PeerId(21902)
    let associated = PeerId(21903)
    func peer(_ title: String) -> FixturePeer {
        FixturePeer(id: associated, title: title, associatedPeerId: identity, associatedPeerOverridesIdentity: true)
    }
    first(box.transaction { tx in
        tx.updatePeersInternal([FixturePeer(id: identity, title: "Identity"), peer("Original")]) { _, updated in updated }
    })
    first(box.transaction { tx in
        tx.updatePeersInternal([peer("Renamed")]) { _, updated in updated }
        tx.replaceContactPeerIds([identity])
    })
    return first(box.transaction { tx in
        let related = tx.getAssociatedPeerIds(identity).map { $0.toInt64() }.sorted()
        return [tx.isPeerContact(peerId: identity), tx.isPeerContact(peerId: associated),
                (tx.getPeer(associated) as? FixturePeer)?.title as Any, related]
    })
}

private func viewChecksChatRows(_ box: Postbox) -> [Any] {
    func rule(_ value: PeerChatListInclusion) -> [Any] {
        switch value {
        case .notIncluded: return ["none"]
        case let .ifHasMessagesOrOneOf(group, pin, floor): return ["conditional", group.rawValue, pin as Any, floor as Any]
        }
    }
    let peer = PeerId(21904)
    let inclusion = PeerChatListInclusion.ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil)
    let initial = first(box.transaction { tx in
        let table = tx.postboxImpl!.chatListIndexTable
        let previous = table.get(peerId: peer)
        let current = table.setInclusion(peerId: peer, inclusion: inclusion)
        return [rule(previous.inclusion), rule(current.inclusion), current.includedIndex(peerId: peer) != nil] as [Any]
    })
    let persisted = first(box.transaction { tx in
        let table = tx.postboxImpl!.chatListIndexTable
        table.clearMemoryCache()
        return rule(table.get(peerId: peer).inclusion)
    })

    first(box.transaction { tx in
        tx.replaceAdditionalChatListItems([ProbeFolderItem([Int64(21905), true])])
    })
    let extras = first(box.transaction { tx in
        let impl = tx.postboxImpl!
        let table = impl.additionalChatListItemsTable
        let trailingKey = ValueBoxKey(length: 4)
        trailingKey.setInt32(0, value: 1)
        impl.valueBox.set(table.table, key: trailingKey, value: MemoryBuffer(data: Data(repeating: 0, count: 8)))
        table.clearMemoryCache()
        let items = table.get().map { [$0.peerId.toInt64(), $0.includeIfNoHistory] as [Any] }
        impl.valueBox.remove(table.table, key: trailingKey, secure: false)
        return items
    })
    return [initial, persisted, extras]
}

func viewChecks(_ op: [Any], _ box: Postbox, _ directory: String) -> [Any] {
    switch op[1] as! String {
    case "after-close": return viewChecksAfterClose(directory)
    case "contact-identity": return viewChecksContactIdentity(box)
    case "chat-rows": return viewChecksChatRows(box)
    default: fatalError("unknown view checks operation")
    }
}
