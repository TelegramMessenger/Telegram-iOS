#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func z7fData(_ value: Any?) throws -> Data {
    Data(try XCTUnwrap(value as? [UInt8]))
}

private struct Z7FilterContent: PostboxCoding {
    let raw: Int32
    init(raw: Int32) { self.raw = raw }
    init(decoder: PostboxDecoder) { self.raw = decoder.decodeInt32ForKey("r", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.raw, forKey: "r") }
}

private func z7fOperation(_ raw: Int32 = 0) -> SynchronizeChatListFiltersOperation {
    let encoder = PostboxEncoder()
    encoder.encodeObject(Z7FilterContent(raw: raw), forKey: "c")
    return SynchronizeChatListFiltersOperation(decoder: PostboxDecoder(buffer: encoder.makeReadBufferAndReset()))
}

private func z7fFilter(_ id: Int32, _ title: String, isShared: Bool = false) -> ChatListFilter {
    .filter(
        id: id,
        title: ChatFolderTitle(text: title, entities: [], enableAnimations: true),
        emoticon: nil,
        data: ChatListFilterData(
            isShared: isShared,
            hasSharedLinks: false,
            categories: .contacts,
            excludeMuted: false,
            excludeRead: false,
            excludeArchived: false,
            includePeers: ChatListFilterIncludePeers(),
            excludePeers: [],
            color: nil
        )
    )
}

private func z7fWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
}

func observeLinkedZ7Filters(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    switch kind {
    case "missing_input_peers":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let filtersReply = try z7fData(input["filtersReply"])
            let usersReply = try z7fData(input["usersReply"])
            let dialogsReply = try z7fData(input["dialogsReply"])
            engine.enqueue("messages.getDialogFilters", [.value(filtersReply)])
            engine.enqueue("users.getUsers", [.value(usersReply)])
            engine.enqueue("messages.getPeerDialogs", [.value(dialogsReply)])
            let done: Signal<Bool, NoError> = account.postbox.transaction { tx -> Signal<Never, NoError> in
                synchronizeChatListFilters(
                    transaction: tx,
                    accountPeerId: account.peerId,
                    postbox: account.postbox,
                    network: account.network,
                    operation: z7fOperation(),
                    channelStates: .written
                )
            }
            |> switchToLatest
            |> map { _ -> Bool in }
            |> then(.single(true))
            _ = try host.first(done)
            let state = try host.first(account.postbox.transaction { tx in
                _internal_currentChatListFiltersState(transaction: tx)
            })
            out = [
                "result": ["count": state.filters.count, "tags": state.displayTags] as [String: Any],
                "usersRequests": engine.payloads("users.getUsers").map { [UInt8]($0) },
                "dialogsRequests": engine.payloads("messages.getPeerDialogs").count
            ]
        }
        return out
    case "generate_id_collision":
        var existing: [ChatListFilter] = []
        for id in Int32(2) ... Int32(253) {
            existing.append(z7fFilter(id, "F\(id)"))
        }
        let generated = _internal_generateNewChatListFilterId(filters: existing)
        return ["addedId": generated]
    case "sync_reorder_and_transient_retry":
        var out: [String: Any] = [:]
        let previousWrites = ProvedHistoryWrites.current
        ProvedHistoryWrites.set(.lean)
        defer { ProvedHistoryWrites.set(previousWrites) }
        try host.withAccount { account, engine in
            let prevLog = Logger.shared.logToConsole
            Logger.shared.logToConsole = true
            defer { Logger.shared.logToConsole = prevLog }
            let filtersReply = try z7fData(input["filtersReply"])
            let boolTrue = try z7fData(input["boolTrue"])
            engine.enqueue("messages.getDialogFilters", [.value(filtersReply)])
            engine.enqueue("messages.updateDialogFilter", [
                .rpcError(500, "INTERNAL"),
                .value(boolTrue),
                .value(boolTrue),
                .value(boolTrue)
            ])
            engine.enqueue("messages.updateDialogFiltersOrder", [.value(boolTrue)])
            let f2 = z7fFilter(2, "Two")
            let f3 = z7fFilter(3, "Three")
            let f4 = z7fFilter(4, "Four")
            let f5 = z7fFilter(5, "Five")
            let f10 = z7fFilter(10, "Ten")
            let f11 = z7fFilter(11, "Eleven")
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                _ = updateChatListFiltersState(transaction: transaction, { state in
                    var state = state
                    state.filters = [f3, f2]
                    state.remoteFilters = [f10, f11, f2, f3]
                    return state
                })
                requestChatListFiltersSync(transaction: transaction)
                return true
            })
            let sub = managedChatListFilters(
                postbox: account.postbox,
                network: account.network,
                accountPeerId: account.peerId,
                stateManager: account.stateManager
            ).start()
            defer { sub.dispose() }
            z7fWait {
                (try? host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 1)).entries.isEmpty) ?? false
            }
            let afterReorder = try host.first(account.postbox.transaction { tx -> [Int32] in
                _internal_currentChatListFiltersState(transaction: tx).filters.map(\.id)
            })

            let gate = DispatchGroup()
            gate.enter()
            engine.enqueue("messages.getDialogFilters", [.after(gate, delay: .milliseconds(0), try z7fData(input["filtersReply2"]))])
            engine.enqueue("messages.updateDialogFilter", [.value(boolTrue), .value(boolTrue)])
            engine.enqueue("messages.updateDialogFiltersOrder", [.value(boolTrue)])
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                _ = updateChatListFiltersState(transaction: transaction, { state in
                    var state = state
                    state.filters = [f2, f3, f4, f5]
                    state.remoteFilters = [f2, f3]
                    return state
                })
                requestChatListFiltersSync(transaction: transaction)
                return true
            })
            z7fWait { engine.payloads("messages.getDialogFilters").count >= 2 }
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                _ = updateChatListFiltersState(transaction: transaction, { state in
                    var state = state
                    state.remoteFilters = [f4, f5, f2, f3]
                    return state
                })
                return true
            })
            gate.leave()
            z7fWait {
                (try? host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 1)).entries.isEmpty) ?? false
            }
            let afterSecond = try host.first(account.postbox.transaction { tx -> [Int32] in
                _internal_currentChatListFiltersState(transaction: tx).filters.map(\.id)
            })
            out = [
                "afterReorder": afterReorder,
                "afterSecond": afterSecond,
                "orderCount": engine.payloads("messages.updateDialogFiltersOrder").count,
                "updateCount": engine.payloads("messages.updateDialogFilter").count
            ]
        }
        return out
    case "folder_updates_missing_folder":
        var isNil = false
        try host.withAccount { account, _ in
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                var state = ChatListFiltersState.default
                state.filters = [z7fFilter(2, "Other", isShared: true)]
                state.updates = [ChatListFiltersState.ChatListFilterUpdates(folderId: 7, timestamp: 100, peerIds: [], memberCounts: [])]
                transaction.setPreferencesEntry(key: PreferencesKeys.chatListFilters, value: PreferencesEntry(state))
                return true
            })
            let result = try host.first(_internal_subscribedChatFolderUpdates(account: account, folderId: 7))
            isNil = (result == nil)
        }
        return isNil
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
