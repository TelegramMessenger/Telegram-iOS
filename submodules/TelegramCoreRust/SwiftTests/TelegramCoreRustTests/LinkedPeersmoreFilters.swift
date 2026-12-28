#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func peersmoreFilterParse<T>(_ bytes: Any) throws -> T {
    guard let value = Api.parse(Buffer(data: Data(bytes as! [UInt8]))) as? T else { throw CocoaError(.coderReadCorrupt) }
    return value
}

private func peersmoreFilterIds(_ value: Any) -> [PeerId] {
    (value as! [NSNumber]).map { PeerId($0.int64Value) }
}

private func peersmoreFilterSummary(_ filter: ChatListFilter) -> Any {
    switch filter {
    case .allChats:
        return "all"
    case let .filter(id, title, _, data):
        return [id, title.text, data.categories.rawValue, data.includePeers.peers.map { $0.toInt64() },
            data.includePeers.pinnedPeers.map { $0.toInt64() }, data.excludePeers.map { $0.toInt64() }] as [Any]
    }
}

private func peersmoreFilterBuild(_ value: Any) -> ChatListFilter {
    let spec = value as! [Any]
    let data = ChatListFilterData(isShared: false, hasSharedLinks: false,
        categories: ChatListFilterPeerCategories(rawValue: (spec[2] as! NSNumber).int32Value), excludeMuted: false, excludeRead: false,
        excludeArchived: false, includePeers: ChatListFilterIncludePeers(peers: peersmoreFilterIds(spec[3]), pinnedPeers: []),
        excludePeers: peersmoreFilterIds(spec[4]), color: nil)
    return .filter(id: (spec[0] as! NSNumber).int32Value,
        title: ChatFolderTitle(text: spec[1] as! String, entities: [], enableAnimations: true), emoticon: nil, data: data)
}

private func peersmoreFilterOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peersmoreFilterReply(_ value: Any) -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    if let object = value as? [String: Any] {
        return .rpcError((object["code"] as! NSNumber).int32Value, object["error"] as! String)
    }
    return .value(Data(value as! [UInt8]))
}

private struct PeersmoreFilterContent: PostboxCoding {
    let raw: Int32

    init(raw: Int32) {
        self.raw = raw
    }

    init(decoder: PostboxDecoder) {
        self.raw = decoder.decodeInt32ForKey("r", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.raw, forKey: "r")
    }
}

private func peersmoreFilterOperation(_ raw: Int32) -> SynchronizeChatListFiltersOperation {
    let encoder = PostboxEncoder()
    encoder.encodeObject(PeersmoreFilterContent(raw: raw), forKey: "c")
    return SynchronizeChatListFiltersOperation(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
}

func observeLinkedPeersmoreFilters(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    let previousWrites = ProvedHistoryWrites.current
    defer { ProvedHistoryWrites.set(previousWrites) }
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, list) in replies {
            engine.enqueue(method, list.map(peersmoreFilterReply))
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func state() throws -> ChatListFiltersState {
            try transaction { _internal_currentChatListFiltersState(transaction: $0) }
        }
        let watched = Atomic<[[Any]]>(value: [])
        let watchers = DisposableSet()
        defer { watchers.dispose() }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "seed":
                let users: [Api.User] = try (step[1] as! [Any]).map(peersmoreFilterParse)
                let chats: [Api.Chat] = try (step[2] as! [Any]).map(peersmoreFilterParse)
                try transaction { transaction in
                    updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                }
            case "local":
                let fields = step[1] as! [String: Any]
                let filters = (fields["filters"] as! [Any]).map(peersmoreFilterBuild)
                let base = (fields["base"] as? [Any]).map { $0.map(peersmoreFilterBuild) }
                let tags = fields["tags"] as? Bool ?? false
                let remoteTags = fields["remoteTags"] as? Bool
                try transaction { transaction in
                    let _ = updateChatListFiltersState(transaction: transaction, { state in
                        var state = state
                        state.filters = filters
                        state.remoteFilters = base
                        state.displayTags = tags
                        state.remoteDisplayTags = remoteTags
                        return state
                    })
                }
            case "sync", "start":
                let core = step[1] as! String == "channel"
                ProvedHistoryWrites.set(step[2] as! String == "lean" ? .lean : .swift)
                let operation = peersmoreFilterOperation(step.count > 3 ? (step[3] as! NSNumber).int32Value : 0)
                let done: Signal<Bool, NoError> = account.postbox.transaction { transaction -> Signal<Never, NoError> in
                    synchronizeChatListFilters(transaction: transaction, accountPeerId: account.peerId, postbox: account.postbox,
                        network: account.network, operation: operation,
                        channelStates: core ? .channelMachine(account.stateManager) : .written)
                }
                |> switchToLatest
                |> map { _ -> Bool in }
                |> then(.single(true))
                if step[0] as! String == "start" {
                    watchers.add(done.start())
                } else {
                    results.append(try host.first(done))
                }
            case "waitRequests":
                let method = step[1] as! String
                let count = (step[2] as! NSNumber).intValue
                let issued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count >= count }, object: nil)
                results.append(XCTWaiter.wait(for: [issued], timeout: 20) == .completed)
            case "message":
                let id = MessageId(peerId: peersmoreFilterIds([step[1]])[0], namespace: Namespaces.Message.Cloud, id: (step[2] as! NSNumber).int32Value)
                results.append(try transaction { transaction -> Any in
                    guard let message = transaction.getMessage(id) else { return NSNull() }
                    return [message.text, peersmoreFilterOptional(message.threadId)] as [Any]
                })
            case "state":
                let value = try state()
                results.append([
                    "filters": value.filters.map(peersmoreFilterSummary),
                    "base": peersmoreFilterOptional(value.remoteFilters.map { $0.map(peersmoreFilterSummary) }),
                    "tags": value.displayTags, "remoteTags": peersmoreFilterOptional(value.remoteDisplayTags)
                ] as [String: Any])
            case "parse":
                let apiFilter: Api.DialogFilter = try peersmoreFilterParse(step[1])
                let filter = ChatListFilter(apiFilter: apiFilter)
                var flags: Int32 = 0
                if case let .filter(_, _, _, data) = filter {
                    flags = data.categories.apiFlags
                }
                results.append([peersmoreFilterSummary(filter), flags] as [Any])
            case "include":
                var data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false,
                    excludeArchived: false, includePeers: ChatListFilterIncludePeers(peers: peersmoreFilterIds(step[1]), pinnedPeers: peersmoreFilterIds(step[2])),
                    excludePeers: peersmoreFilterIds(step[3]), color: nil)
                let added = peersmoreFilterIds(step[4]).map { data.addIncludePeer(peerId: $0) }
                results.append([added, data.includePeers.peers.map { $0.toInt64() }, data.excludePeers.map { $0.toInt64() }] as [Any])
            case "tags":
                let done: Signal<Bool, NoError> = _internal_updateChatListFiltersDisplayTagsInteractively(postbox: account.postbox, displayTags: step[1] as! Bool)
                |> map { _ -> Bool in }
                |> then(.single(true))
                _ = try host.first(done)
                let value = try state()
                let colors = value.filters.map { filter -> Any in
                    guard case let .filter(id, _, _, data) = filter else { return "all" }
                    return [id, peersmoreFilterOptional(data.color.map { $0.rawValue >= 0 && $0.rawValue <= 7 })] as [Any]
                }
                let operations = try host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 10)).entries.count
                results.append([value.displayTags, colors, operations] as [Any])
            case "watchInfo":
                watchers.add(_internal_updatedChatListFiltersInfo(postbox: account.postbox).start(next: { info in
                    _ = watched.modify { current in
                        current + [[info.filters.map { $0.id }, info.synchronized] as [Any]]
                    }
                }))
                try transaction { _ in }
            case "watched":
                try transaction { _ in }
                results.append(watched.with { $0 })
            case "suggested":
                let outcome = try host.first(synchronizeSuggestedChatListFiltersOnce(postbox: account.postbox, network: account.network))
                let featured = try transaction { transaction -> [String] in
                    let entry = transaction.getPreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState)?.get(ChatListFiltersFeaturedState.self)
                    return entry?.filters.map { $0.title.text + "/" + $0.description } ?? []
                }
                results.append([String(describing: outcome), featured] as [Any])
            case "chats":
                let ids = peersmoreFilterIds(step[1])
                results.append(try transaction { transaction in
                    ids.map { id -> Any in
                        let peer = transaction.getPeer(id)
                        var included = false
                        if case .ifHasMessagesOrOneOf = transaction.getPeerChatListInclusion(id) {
                            included = true
                        }
                        return [peersmoreFilterOptional(peer.map { $0.debugDisplayTitle }), included,
                            peersmoreFilterOptional((transaction.getPeerChatState(id) as? ChannelState)?.pts)] as [Any]
                    }
                })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["results": results, "requests": requests]
}
#endif
