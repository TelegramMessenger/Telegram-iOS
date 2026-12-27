import Foundation
import SwiftSignalKit
@testable import Postbox

private typealias WindowUpdate = (MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?)

private func windowMetadata(_ entry: AdditionalMessageHistoryViewDataEntry) -> Any {
    switch entry {
    case let .peer(_, value): return (value as? FixturePeer)?.title as Any
    case let .peerIsContact(_, value): return value
    case let .message(_, messages): return messages.map { $0.id.id }
    case let .cachedPeerDataPeers(_, peers): return peers.values.map { $0.id.toInt64() }.sorted()
    case let .cacheEntry(_, value): return value.map { hex($0.data) } as Any
    case let .preferencesEntry(_, value): return observed(value)
    default: fatalError("unexpected additional history data")
    }
}

private func windowSnapshot(_ update: WindowUpdate, mode: String, peer: PeerId) -> [Any] {
    let (view, type, initial) = update
    let ids = view.entries.map { $0.message.id.id }
    let kind = String(describing: type)
    func unread(_ state: MessageHistoryViewReadState?) -> Int32? {
        guard case let .peer(states)? = state else { return nil }
        return states[peer]?.count
    }
    let anchor: Any
    switch view.anchorIndex {
    case let .message(index): anchor = index.id.id
    case .upperBound: anchor = "upper"
    case .lowerBound: anchor = "lower"
    }
    switch mode {
    case "interest":
        return [kind, anchor, ids, view.isAddedToChatList, view.maxReadIndex?.id.id as Any,
            (initial?.peer as? FixturePeer)?.title as Any,
            initial?.storedInterfaceState?.historyScrollMessageIndex?.id.id as Any,
            initial?.associatedMessages.keys.map { $0.id }.sorted() as Any]
    case "read":
        return [kind, ids, view.entries.map { $0.isRead }, unread(view.fixedReadStates) as Any,
                unread(view.transientReadStates) as Any, view.maxReadIndex?.id.id as Any]
    case "details":
        return [kind, view.additionalData.map(windowMetadata)]
    case "positions":
        let rows = view.entries.map { entry -> [Any] in
            [entry.index.id.peerId.toInt64(), entry.index.id.id, entry.location?.index as Any,
                entry.location?.count as Any, entry.attributes.authorIsContact]
        }
        return [kind, rows]
    case "grouped":
        return [kind, ids, view.entries.map { $0.message.groupingKey as Any },
                view.entries.map { $0.message.groupInfo != nil }]
    case "anchorText":
        return [kind, anchor, view.entries.map { $0.message.text }, view.isLoading, view.isAnchorOnlyWhileLoading]
    case "clip", "anchor":
        return [kind, anchor, ids, view.isLoading, view.isAnchorOnlyWhileLoading, view.maxReadIndex?.id.id as Any]
    default: fatalError("unknown history window")
    }
}

func windowsProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId(namespace: ._internalFromInt32Value(op[1] as! Int32), id: ._internalFromInt64Value(600))
    let old = PeerId(601)
    let cache = ItemCacheEntryId(collectionId: 7, key: key("aa"))
    let pref = key("ba")
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func index(_ n: Int32) -> MessageIndex { MessageIndex(id: id(n), timestamp: 1000 + n) }
    func state(_ fields: [Int32]) -> PeerReadState {
        .idBased(maxIncomingReadId: fields[0], maxOutgoingReadId: fields[1],
                 maxKnownId: fields[2], count: fields[3], markedUnread: false)
    }
    func mutate(_ actions: [[Any]]) {
        first(box.transaction { tx -> Void in
            for action in actions {
                let name = action[0] as! String
                switch name {
                case "peers":
                    tx.updatePeersInternal([FixturePeer(id: peer, title: "chat", containerPeerId: PeerId(602)),
                        FixturePeer(id: old, title: "group"), FixturePeer(id: PeerId(602), title: "container"),
                        FixturePeer(id: PeerId(603), title: "author"), FixturePeer(id: PeerId(604), title: "alias",
                            associatedPeerId: PeerId(603), associatedPeerOverridesIdentity: true)]) { _, new in new }
                case "title":
                    tx.updatePeersInternal([FixturePeer(id: PeerId(603), title: action[1] as! String)]) { _, new in new }
                case "contacts":
                    tx.replaceContactPeerIds(Set((action[1] as! [Int64]).map { PeerId($0) }))
                case "related":
                    let refs = Set((action[1] as! [Int64]).map { PeerId($0) })
                    let previous = (action[2] as? Int32).map { MessageId(peerId: old, namespace: 0, id: $0) }
                    tx.updatePeerCachedData(peerIds: [peer]) { _, _ in
                        FixtureCachedPeerData(peerIds: refs, associatedHistoryMessageId: previous)
                    }
                case "pref":
                    tx.setPreferencesEntry(key: pref, value: PreferencesEntry(data: bytes(action[1] as! String)))
                case "cache":
                    if let value = action[1] as? String {
                        tx.putItemCacheEntry(id: cache, entry: CodableEntry(data: bytes(value)))
                    } else {
                        tx.removeItemCacheEntry(id: cache)
                    }
                case "put", "old", "edit":
                    let owner = name == "old" ? old : peer
                    let messages = action.dropFirst().map { item -> StoreMessage in
                        let fields = item as! [Any]
                        let n = fields[0] as! Int32
                        let messageId = MessageId(peerId: owner, namespace: 0, id: n)
                        return StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil,
                            groupingKey: fields[2] as? Int64, threadId: nil, timestamp: (name == "old" ? 100 : 1000) + n,
                            flags: fields[1] as! Bool ? [.Incoming] : [], tags: MessageTags(rawValue: fields[3] as! UInt32),
                            globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(603),
                            text: fields.count > 4 ? fields[4] as! String : String(n), attributes: [], media: [])
                    }
                    if name == "edit" {
                        let fields = action[1] as! [Any]
                        tx.updateMessage(id(fields[0] as! Int32)) { _ in .update(messages[0]) }
                    } else {
                        _ = tx.addMessages(messages, location: .Random)
                    }
                case "delete", "deleteOld":
                    let owner = name == "deleteOld" ? old : peer
                    tx.deleteMessages([MessageId(peerId: owner, namespace: 0, id: action[1] as! Int32)], forEachMedia: nil)
                case "include":
                    tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root,
                        pinningIndex: nil, minTimestamp: nil))
                case "scroll":
                    tx.setPeerChatInterfaceState(peer, state: .init(overrideChatTimestamp: nil,
                        historyScrollMessageIndex: index(action[1] as! Int32),
                        associatedMessageIds: (action[2] as! [Int32]).map(id), data: Data([17])))
                case "read":
                    tx.resetIncomingReadStates([peer: [0: state(action[1] as! [Int32])]])
                case "hole", "close":
                    let range = (action[1] as! Int32)...(action[2] as! Int32)
                    if name == "hole" {
                        tx.addHole(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: range)
                    } else {
                        tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: 0, space: .everywhere, range: range)
                    }
                default: fatalError("unknown window action")
                }
            }
        })
    }
    let mode = op[2] as! String
    if mode == "tx" {
        mutate(op.dropFirst(3).map { $0 as! [Any] })
        return []
    }
    let params = op[3] as! [String: Any]
    let location = ChatLocationInput.peer(peerId: peer, threadId: nil)
    let count = params["count"] as? Int ?? 20
    let signal: Signal<WindowUpdate, NoError>
    if mode == "interest" {
        signal = box.aroundMessageOfInterestHistoryViewForChatLocation(location, ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [], count: count, topTaggedMessageIdNamespaces: [], tag: nil,
            appendMessagesFromTheSameGroup: false, namespaces: .just([0]), orderStatistics: [],
            customUnreadMessageId: (params["custom"] as? Int32).map(id), additionalData: [],
            useRootInterfaceStateForThread: false)
    } else if mode == "anchor" || mode == "anchorText" {
        signal = box.aroundIdMessageHistoryViewForLocation(location, ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [], count: count, messageId: id(params["id"] as! Int32),
            topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
            namespaces: .just([0]), orderStatistics: [], includeAnchorWhileLoading: true)
    } else {
        let anchor: HistoryViewInputAnchor = (params["id"] as? Int32).map { .index(index($0)) } ?? .upperBound
        let fixed = (params["fixed"] as? [Int32]).map {
            MessageHistoryViewReadState.peer([peer: CombinedPeerReadState(states: [(0, state($0))])])
        }
        let additional: [AdditionalMessageHistoryViewData] = mode == "details" ? [
            .peer(PeerId(603)), .peerIsContact(PeerId(603)), .peerIsContact(PeerId(604)),
            .cachedPeerDataPeers(peer), .message(id(3)), .preferencesEntry(pref), .cacheEntry(cache)
        ] : []
        let tagged = mode == "grouped" || mode == "positions"
        signal = box.aroundMessageHistoryViewForLocation(location, anchor: anchor,
            ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: count,
            ignoreRelatedChats: params["single"] as? Bool ?? false, fixedCombinedReadStates: fixed,
            topTaggedMessageIdNamespaces: [], tag: tagged ? .tag(MessageTags(rawValue: 1)) : nil,
            appendMessagesFromTheSameGroup: params["expand"] as? Bool ?? false, namespaces: .just([0]),
            orderStatistics: mode == "positions" ? .combinedLocation : [], additionalData: additional,
            keepingMessageIdsUnderHoles: Set((params["keep"] as? [Int32] ?? []).map(id)))
    }
    let ready = DispatchSemaphore(value: 0)
    let updates = Atomic<[[Any]]>(value: [])
    let subscription = signal.start(next: { update in
        let row = windowSnapshot(update, mode: mode, peer: peer)
        _ = updates.modify { $0 + [row] }
        ready.signal()
    })
    defer { subscription.dispose() }
    guard ready.wait(timeout: .now() + 15) == .success else { fatalError("window subscription timeout") }
    var batches: [Any] = [updates.swap([])]
    for actions in op.dropFirst(4) {
        mutate(actions as! [[Any]])
        barrier()
        batches.append(updates.swap([]))
    }
    return batches
}
