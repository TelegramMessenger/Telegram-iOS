#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedFolderFields = [String: Any]

private func linkedFolderField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedFolderDecoded<T: Decodable>(_ type: T.Type, _ value: Any?) throws -> T {
    let data = try JSONSerialization.data(withJSONObject: [value ?? NSNull()])
    return try JSONDecoder().decode([T].self, from: data)[0]
}

private func linkedFolderJSON<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private struct LinkedFolderLink: Decodable {
    let title: String
    let link: String
    let peers: [Int64]
    let revoked: Bool

    var value: ExportedChatFolderLink {
        ExportedChatFolderLink(title: title, link: link, peerIds: peers.map { PeerId($0) }, isRevoked: revoked)
    }
}

private func linkedFolderLink(_ link: ExportedChatFolderLink) -> LinkedFolderFields {
    ["title": link.title, "link": link.link, "slug": link.slug,
     "peers": link.peerIds.map { $0.toInt64() }, "revoked": link.isRevoked]
}

private func linkedFolderContents(_ contents: ChatFolderLinkContents) throws -> LinkedFolderFields {
    ["id": contents.localFilterId.map { $0 as Any } ?? NSNull(), "title": try linkedFolderJSON(contents.title),
     "peers": contents.peers.map { $0.id.toInt64() }, "members": contents.alreadyMemberPeerIds.map { $0.toInt64() }.sorted(),
     "counts": Dictionary(uniqueKeysWithValues: contents.memberCounts.map { (String($0.key.toInt64()), $0.value) })]
}

private func linkedFolderNetworkValue<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase, encode: (T) throws -> Any) throws -> Any {
    let pair = try host.first(signal
    |> map { (Optional<T>.some($0), Optional<E>.none) }
    |> `catch` { error -> Signal<(T?, E?), NoError> in .single((nil, error)) })
    if let value = pair.0 { return ["value": try encode(value)] }
    guard let error = pair.1 else { throw CocoaError(.fileReadCorruptFile) }
    return ["error": String(describing: error)]
}

private func linkedFolderOperations(_ account: Account, host: OfflineAccountCase) throws -> [SynchronizeChatListFiltersOperation] {
    let view = try host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 10))
    return view.entries.compactMap { $0.contents as? SynchronizeChatListFiltersOperation }
}

private func linkedFolderAction(_ action: LinkedFolderFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let peers = TelegramEngine.Peers(account: account)
    let operation: String = try linkedFolderField(action["op"])
    switch operation {
    case "state":
        let state = try host.first(account.postbox.transaction { _internal_currentChatListFiltersState(transaction: $0) })
        return try linkedFolderJSON(state)
    case "seedState":
        let state = try linkedFolderDecoded(ChatListFiltersState.self, action["state"])
        return try host.terminal(account.postbox.transaction { $0.setPreferencesEntry(key: PreferencesKeys.chatListFilters, value: PreferencesEntry(state)) })
    case "filters":
        return try linkedFolderJSON(host.first(peers.currentChatListFilters()))
    case "replaceFilters":
        let filters = try linkedFolderDecoded([ChatListFilter].self, action["filters"])
        return try linkedFolderJSON(host.first(peers.updateChatListFiltersInteractively { _ in filters }))
    case "remoteUpdate":
        let filter = try linkedFolderDecoded(ChatListFilter?.self, action["filter"])
        return try host.terminal(peers.requestUpdateChatListFilter(id: linkedFolderField(action["id"]), filter: filter))
    case "remoteOrder":
        return try host.terminal(peers.requestUpdateChatListFilterOrder(ids: linkedFolderField(action["ids"])))
    case "requestSync":
        let pull: Bool = try linkedFolderField(action["pull"])
        return try host.terminal(account.postbox.transaction { requestChatListFiltersSync(transaction: $0, isPull: pull) })
    case "operations":
        return try linkedFolderOperations(account, host: host).map(\.isPull)
    case "synced":
        return try host.first(peers.chatListFiltersAreSynced())
    case "info":
        let info = try host.first(peers.updatedChatListFiltersInfo())
        return ["filters": try linkedFolderJSON(info.filters), "synchronized": info.synchronized] as LinkedFolderFields
    case "sync":
        let operations = try linkedFolderOperations(account, host: host)
        let index: Int = try linkedFolderField(action["index"])
        guard operations.indices.contains(index) else { throw CocoaError(.fileReadCorruptFile) }
        let operation = operations[index]
        let sync = account.postbox.transaction { transaction in
            synchronizeChatListFilters(transaction: transaction, accountPeerId: account.peerId, postbox: account.postbox,
                                       network: account.network, operation: operation, channelStates: .written)
        } |> switchToLatest
        return try host.terminal(sync)
    case "displayTags":
        return try host.terminal(_internal_updateChatListFiltersDisplayTagsInteractively(postbox: account.postbox, displayTags: linkedFolderField(action["enabled"])))
    case "visibleFilters":
        let hidden: [Int32] = try linkedFolderField(action["hidden"])
        return try linkedFolderJSON(host.first(_internal_updatedChatListFilters(postbox: account.postbox, hiddenIds: .single(Set(hidden)))))
    case "featured":
        let state = try host.first(account.postbox.transaction {
            $0.getPreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState)?.get(ChatListFiltersFeaturedState.self)
        })
        return try linkedFolderJSON(state)
    case "markFeatured":
        return try host.terminal(peers.markChatListFeaturedFiltersAsSeen())
    case "unmarkFeatured":
        return try host.terminal(peers.unmarkChatListFeaturedFiltersAsSeen())
    case "fetchFeatured":
        return try host.terminal(peers.updateChatListFeaturedFilters())
    case "refreshFeatured":
        switch try host.first(synchronizeSuggestedChatListFiltersOnce(postbox: account.postbox, network: account.network)) {
        case let .answered(nextMillis): return ["answered", nextMillis.map { $0 as Any } ?? NSNull()] as [Any]
        case .refused: return ["refused"]
        case .failed: return ["failed"]
        }
    case "export":
        let ids: [Int64] = try linkedFolderField(action["peers"])
        let signal = peers.exportChatFolder(filterId: try linkedFolderField(action["id"]), title: try linkedFolderField(action["title"]), peerIds: ids.map { PeerId($0) })
        return try linkedFolderNetworkValue(signal, host: host, encode: linkedFolderLink)
    case "exported":
        let links = try host.first(peers.getExportedChatFolderLinks(id: linkedFolderField(action["id"])))
        return links.map { $0.map(linkedFolderLink) as Any } ?? NSNull()
    case "editLink":
        let ids = try linkedFolderDecoded([Int64]?.self, action["peers"])
        let link = try linkedFolderDecoded(LinkedFolderLink.self, action["link"]).value
        let signal = peers.editChatFolderLink(filterId: try linkedFolderField(action["id"]), link: link, title: action["title"] as? String,
                                              peerIds: ids?.map { PeerId($0) }, revoke: try linkedFolderField(action["revoke"]))
        return try linkedFolderNetworkValue(signal, host: host, encode: linkedFolderLink)
    case "deleteLink":
        let link = try linkedFolderDecoded(LinkedFolderLink.self, action["link"]).value
        return try host.terminal(peers.deleteChatFolderLink(filterId: linkedFolderField(action["id"]), link: link))
    case "peerTitle":
        let id: Int64 = try linkedFolderField(action["peer"])
        let title = try host.first(account.postbox.transaction { ($0.getPeer(PeerId(id)) as? TelegramGroup)?.title })
        return title.map { $0 as Any } ?? NSNull()
    case "poll":
        return try host.terminal(_internal_pollChatFolderUpdatesOnce(account: account, folderId: linkedFolderField(action["id"])))
    case "updates":
        let state = try host.first(account.postbox.transaction { _internal_currentChatListFiltersState(transaction: $0) })
        return state.updates.map { update -> LinkedFolderFields in
            ["id": update.folderId, "peers": update.peerIds.map { $0.toInt64() },
             "counts": update.memberCounts.map { [$0.id.toInt64(), Int64($0.count)] }]
        }
    case "subscribed":
        let updates = try host.first(peers.subscribedChatFolderUpdates(folderId: linkedFolderField(action["id"])))
        guard let updates else { return NSNull() }
        return ["available": updates.availableChatsToJoin, "contents": try linkedFolderContents(updates.chatFolderLinkContents)] as LinkedFolderFields
    case "hide":
        return try host.terminal(peers.hideChatFolderUpdates(folderId: linkedFolderField(action["id"])))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedFolderCodec(_ input: LinkedFolderFields) throws -> Any {
    let model: String = try linkedFolderField(input["model"])
    do {
        switch model {
        case "title": return try linkedFolderJSON(linkedFolderDecoded(ChatFolderTitle.self, input["value"]))
        case "filter": return try linkedFolderJSON(linkedFolderDecoded(ChatListFilter.self, input["value"]))
        case "featured": return try linkedFolderJSON(linkedFolderDecoded(ChatListFiltersFeaturedState.self, input["value"]))
        case "state": return try linkedFolderJSON(linkedFolderDecoded(ChatListFiltersState.self, input["value"]))
        default: throw CocoaError(.featureUnsupported)
        }
    } catch let DecodingError.keyNotFound(key, _) {
        return ["error": "keyNotFound", "key": key.stringValue]
    } catch let DecodingError.valueNotFound(_, context) {
        return ["error": "valueNotFound", "key": context.codingPath.last?.stringValue ?? ""]
    } catch let DecodingError.typeMismatch(_, context) {
        return ["error": "typeMismatch", "key": context.codingPath.last?.stringValue ?? ""]
    }
}

func observeLinkedFolders(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind: String = try linkedFolderField(input["kind"])
    switch kind {
    case "codec": return try linkedFolderCodec(input)
    case "account": break
    default: throw CocoaError(.featureUnsupported)
    }
    let users: [Int64] = try linkedFolderField(input["users"])
    let replies: [String: [Any]] = try linkedFolderField(input["replies"])
    let actions: [LinkedFolderFields] = try linkedFolderField(input["actions"])
    let methods: [String] = try linkedFolderField(input["methods"])
    var result: LinkedFolderFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(users, in: account)
        for (method, values) in replies {
            engine.enqueue(method, try values.map { value -> ScriptedEngine.Reply in
                if let error = value as? String { return .error(error) }
                let bytes: [UInt8] = try linkedFolderField(value)
                return .value(Data(bytes))
            })
        }
        let subscriptions = DisposableSet()
        let visible = Atomic<[[ChatListFilter]]>(value: [])
        let syncLog = Atomic<[[Bool?]]>(value: [])
        var hideOwners: [String: Disposable] = [:]
        defer {
            subscriptions.dispose()
            for owner in hideOwners.values { owner.dispose() }
        }
        result["trace"] = try actions.map { action -> Any in
            let operation: String = try linkedFolderField(action["op"])
            switch operation {
            case "watchFilterVisibility":
                subscriptions.add(TelegramEngine.Peers(account: account).updatedChatListFilters().start(next: { filters in
                    _ = visible.modify { $0 + [filters] }
                }))
                subscriptions.add(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 10).start(next: { view in
                    let entries = view.entries.map { ($0.contents as? SynchronizeChatListFiltersOperation)?.isPull }
                    _ = syncLog.modify { $0 + [entries] }
                }))
                return NSNull()
            case "hideFilter":
                let owner: String = try linkedFolderField(action["owner"])
                let id: Int32 = try linkedFolderField(action["id"])
                guard hideOwners[owner] == nil else { throw CocoaError(.fileReadCorruptFile) }
                hideOwners[owner] = account.viewTracker.addHiddenChatListFilterIds([id])
                return NSNull()
            case "disposeFilterHide":
                let owner: String = try linkedFolderField(action["owner"])
                guard let disposable = hideOwners.removeValue(forKey: owner) else { throw CocoaError(.fileReadCorruptFile) }
                disposable.dispose()
                _ = try host.first(Signal<Void, NoError> { subscriber in
                    DispatchQueue.main.async {
                        subscriber.putNext(())
                        subscriber.putCompletion()
                    }
                    return EmptyDisposable
                })
                return NSNull()
            case "filterVisibilityEvents":
                _ = try host.first(account.postbox.transaction { _ in true })
                return ["visible": try linkedFolderJSON(visible.swap([])), "syncLog": try linkedFolderJSON(syncLog.swap([]))] as LinkedFolderFields
            default:
                return try linkedFolderAction(action, account: account, host: host)
            }
        }
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
