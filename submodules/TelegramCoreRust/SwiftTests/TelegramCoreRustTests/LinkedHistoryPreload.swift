#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedPreloadFields = [String: Any]

private func linkedPreloadRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedPreloadNumber(_ value: Any) throws -> Int64 {
    try linkedPreloadRequire(value as? NSNumber).int64Value
}

private func linkedPreloadOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedPreloadChatIndex(peer: Int64, timestamp: Int32) -> ChatListIndex {
    ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(
        id: MessageId(peerId: PeerId(peer), namespace: Namespaces.Message.Cloud, id: 1), timestamp: timestamp))
}

private func linkedPreloadIndex(_ fields: LinkedPreloadFields) throws -> HistoryPreloadIndex {
    var chat: ChatListIndex?
    if let raw = fields["chat"] as? [NSNumber] {
        chat = linkedPreloadChatIndex(peer: raw[0].int64Value, timestamp: raw[1].int32Value)
    }
    return HistoryPreloadIndex(index: chat, threadId: (fields["thread"] as? NSNumber)?.int64Value,
        hasUnread: fields["unread"] as? Bool ?? false, isMuted: fields["muted"] as? Bool ?? false,
        isPriority: fields["priority"] as? Bool ?? false)
}

private func linkedPreloadItem(_ fields: [Any]) throws -> ChatHistoryPreloadItem {
    ChatHistoryPreloadItem(index: linkedPreloadChatIndex(peer: try linkedPreloadNumber(fields[0]), timestamp: Int32(try linkedPreloadNumber(fields[1]))),
        threadId: (fields[4] as? NSNumber)?.int64Value, isMuted: try linkedPreloadRequire(fields[2] as? Bool),
        hasUnread: try linkedPreloadRequire(fields[3] as? Bool))
}

private func linkedPreloadNetworkState(_ name: String) throws -> AccountNetworkState {
    switch name {
    case "waiting": return .waitingForNetwork
    case "connecting": return .connecting(proxy: nil)
    case "updating": return .updating(proxy: nil)
    case "online": return .online(proxy: nil)
    default: throw CocoaError(.fileReadCorruptFile)
    }
}

private func linkedPreloadPump(seconds: Double) {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedPreloadWait(_ condition: String, _ ready: () -> Bool) throws {
    let deadline = Date().addingTimeInterval(30.0)
    while !ready() {
        if Date() >= deadline {
            throw NSError(domain: "linkedPreloadWait", code: 1, userInfo: [NSLocalizedDescriptionKey: "timed out waiting for \(condition)"])
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedPreloadSeed(_ input: LinkedPreloadFields, account: Account, host: OfflineAccountCase, core: Bool) throws {
    let users = try (input["users"] as? [Any] ?? []).map(linkedPreloadNumber)
    try host.seedUsers(users, in: account)
    var records: [StoreMessage] = []
    for fields in input["messages"] as? [[Any]] ?? [] {
        let peer = PeerId(try linkedPreloadNumber(fields[0]))
        let id = Int32(try linkedPreloadNumber(fields[1]))
        let media: [Media] = try linkedPreloadRequire(fields[3] as? Bool)
            ? [TelegramMediaContact(firstName: "c\(id)", lastName: "", phoneNumber: "\(id)", peerId: nil, vCardData: nil)] : []
        records.append(StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil,
            globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: Int32(try linkedPreloadNumber(fields[2])), flags: [.Incoming],
            tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer, text: "m\(id)", attributes: [], media: media))
    }
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
            state: core ? AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0) : nil, invalidatedChannels: []))
        _ = transaction.addMessages(records, location: .Random)
        for fields in input["closed"] as? [[NSNumber]] ?? [] {
            transaction.closeHistoryRange(peerId: PeerId(fields[0].int64Value), threadId: nil, namespace: Namespaces.Message.Cloud,
                space: .everywhere, range: fields[1].int32Value ... fields[2].int32Value)
        }
        for fields in input["read"] as? [[NSNumber]] ?? [] {
            let state = PeerReadState.idBased(maxIncomingReadId: fields[1].int32Value, maxOutgoingReadId: 0,
                maxKnownId: fields[1].int32Value, count: fields[2].int32Value, markedUnread: false)
            transaction.resetIncomingReadStates([PeerId(fields[0].int64Value): [Namespaces.Message.Cloud: state]])
        }
        return true
    })
}

func observeLinkedHistoryPreload(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: LinkedPreloadFields = [:]
    output["compare"] = try (input["compare"] as? [[LinkedPreloadFields]] ?? []).map { pair -> [Bool] in
        let lhs = try linkedPreloadIndex(pair[0])
        let rhs = try linkedPreloadIndex(pair[1])
        return [lhs < rhs, rhs < lhs, lhs == rhs]
    }
    output["sameItems"] = try (input["sameItems"] as? [[[Any]]] ?? []).map { pair -> [Any] in
        let lhs = try linkedPreloadItem(pair[0])
        let rhs = try linkedPreloadItem(pair[1])
        return [lhs == rhs, Set([lhs, rhs]).count]
    }
    guard let steps = input["steps"] as? [LinkedPreloadFields] else { return output }
    try host.withAccount { account, engine in
        let core = input["core"] as? Bool == true
        try linkedPreloadSeed(input, account: account, host: host, core: core)
        let answers = try (input["answers"] as? [Any] ?? []).map(linkedPreloadNumber)
        var held: [Int64: DispatchGroup] = [:]
        for peer in answers {
            let group = DispatchGroup()
            group.enter()
            held[peer] = group
        }
        defer {
            held.values.forEach { $0.leave() }
        }
        let gates = held
        let page = Data(try linkedPreloadRequire(input["page"] as? [UInt8] ?? []))
        let methods = ["messages.getHistory", "messages.getReplies"]
        for method in methods {
            engine.route(method) { payload in
                for (peer, group) in gates {
                    var value = (peer & 0xffffffff).littleEndian
                    if payload.range(of: withUnsafeBytes(of: &value) { Data($0) }) != nil {
                        return .after(group, delay: .milliseconds(0), page)
                    }
                }
                return .after(DispatchGroup(), delay: .seconds(600), page)
            }
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("history-preload-\(UUID().uuidString)")
        var accountManager: AccountManager<TelegramAccountManagerTypes>?
        var stateManager: AccountStateManager?
        if core {
            account.network.shouldKeepConnection.set(.single(true))
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false,
                removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current },
                finishInitialization: {}))
            accountManager = manager
            stateManager = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network,
                callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, useLeanSyncCore: true)
        }
        let logged = Atomic<[String]>(value: [])
        let previousTags = Logger.shared.tapTags
        let previousTap = Logger.shared.tap
        Logger.shared.tapTags = ["HistoryPreload"]
        Logger.shared.tap = { _, line in
            _ = logged.modify { $0 + [line] }
        }
        defer {
            Logger.shared.tapTags = previousTags
            Logger.shared.tap = previousTap
        }
        let network = ValuePromise<AccountNetworkState>(.waitingForNetwork)
        let items = ValuePromise<[ChatHistoryPreloadItem]>([])
        var manager: ChatHistoryPreloadManager? = ChatHistoryPreloadManager(postbox: account.postbox, network: account.network,
            accountPeerId: account.peerId, networkState: network.get(), preloadItemsSignal: items.get(), stateManager: stateManager)
        let media = Atomic<[ChatHistoryPreloadMediaItem]>(value: [])
        var mediaSubscription: Disposable? = manager?.orderedMedia.start(next: { value in
            _ = media.swap(value)
        })
        var handles: [String: Disposable] = [:]
        defer {
            mediaSubscription?.dispose()
            mediaSubscription = nil
            handles.values.forEach { $0.dispose() }
            manager = nil
            linkedPreloadPump(seconds: 0.2)
            stateManager = nil
            if let accountManager {
                host.drainManager(accountManager)
                try? FileManager.default.removeItem(at: directory)
            }
        }
        manager?.start()
        var seen: [String: Int] = [:]
        var observations: [LinkedPreloadFields] = []
        for step in steps {
            if let raw = step["network"] as? String {
                network.set(try linkedPreloadNetworkState(raw))
            }
            if let raw = step["items"] as? [[Any]] {
                items.set(try raw.map(linkedPreloadItem))
            }
            if let fields = step["delete"] as? [NSNumber] {
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox, ids: [MessageId(
                        peerId: PeerId(fields[0].int64Value), namespace: Namespaces.Message.Cloud, id: fields[1].int32Value)])
                    return true
                })
            }
            if let fields = step["add"] as? [Any] {
                handles[try linkedPreloadRequire(fields[0] as? String)] = try linkedPreloadRequire(manager)
                    .addAdditionalPeerId(peerId: PeerId(try linkedPreloadNumber(fields[1])))
            }
            if let name = step["release"] as? String {
                handles.removeValue(forKey: name)?.dispose()
            }
            if let peer = step["answer"] {
                held.removeValue(forKey: try linkedPreloadNumber(peer))?.leave()
            }
            if let count = step["holes"] as? Int {
                try linkedPreloadWait("\(count) hole updates", { logged.with { $0.filter { $0.hasPrefix("update from ") }.count } >= count })
            }
            if let count = step["await"] as? Int {
                try linkedPreloadWait("\(count) history requests", { methods.map { engine.payloads($0).count }.reduce(0, +) >= count })
            }
            if let expected = step["awaitMedia"] as? [[NSNumber]] {
                try linkedPreloadWait("media \(expected)", {
                    media.with { $0 }.map { [$0.media.index.id.peerId.toInt64(), Int64($0.media.index.id.id)] } == expected.map { $0.map(\.int64Value) }
                })
            }
            if let milliseconds = step["settle"] as? Int {
                linkedPreloadPump(seconds: Double(milliseconds) / 1000.0)
            }
            if let pairs = step["compareMedia"] as? [[Int]] {
                let items = media.with { $0 }
                output["equalMedia"] = try pairs.map { pair -> Bool in
                    guard pair.count == 2, pair.allSatisfy(items.indices.contains) else { throw CocoaError(.fileReadCorruptFile) }
                    return items[pair[0]] == items[pair[1]]
                }
            }
            if step["observe"] as? Bool == true {
                var requests: [[Any]] = []
                for method in methods {
                    let payloads = engine.payloads(method)
                    for payload in payloads.dropFirst(seen[method] ?? 0) {
                        requests.append([method, Array(payload)])
                    }
                    seen[method] = payloads.count
                }
                observations.append(["requests": requests, "media": media.with { $0 }.map { item -> [Any] in
                    [item.media.index.id.peerId.toInt64(), item.media.index.id.id, item.preloadIndex.hasUnread,
                        item.preloadIndex.isMuted, item.preloadIndex.isPriority, linkedPreloadOptional(item.preloadIndex.threadId)]
                }])
            }
        }
        output["observations"] = observations
        output["logged"] = logged.with { $0 }.filter { $0.hasPrefix("update from ") }
    }
    return output
}
#endif
