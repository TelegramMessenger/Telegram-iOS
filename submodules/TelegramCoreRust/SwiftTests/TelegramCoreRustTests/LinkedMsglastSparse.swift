#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msglastSparseId(_ peer: Any?, _ id: Any?) -> MessageId {
    MessageId(peerId: PeerId(peer as! Int64), namespace: Namespaces.Message.Cloud, id: id as! Int32)
}

private func msglastSparseStore(_ row: [String: Any]) -> StoreMessage {
    let id = msglastSparseId(row["peer"], row["id"])
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: row["date"] as! Int32, flags: [.Incoming], tags: [.photoOrVideo], globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: row["text"] as! String, attributes: [], media: [])
}

private func msglastSparseState(_ state: SparseMessageList.State) -> [String: Any] {
    let items = state.items.map { item -> [Any] in
        switch item.content {
        case let .placeholder(id, _):
            return [item.index, id.id]
        case let .message(message, _):
            return [item.index, message.id.id, message.text]
        }
    }
    return ["total": state.totalCount, "loading": state.isLoading, "items": items]
}

private func msglastSparseWait(_ state: Signal<SparseMessageList.State, NoError>, _ when: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    let total = when["total"] as? Int
    let count = when["items"] as? Int
    let text = when["text"] as? String
    let message = when["message"] as? Int32
    return msglastSparseState(try host.first(state |> filter { value in
        !value.isLoading
            && (total.map { $0 == value.totalCount } ?? true)
            && (count.map { $0 == value.items.count } ?? true)
            && (text.map { wanted in value.items.contains { item in
                if case let .message(found, _) = item.content {
                    return found.text == wanted
                }
                return false
            } } ?? true)
            && (message.map { wanted in value.items.contains { item in
                if case let .message(found, _) = item.content {
                    return found.id.id == wanted
                }
                return false
            } } ?? true)
    }))
}

private final class MsglastSparseFill {
    var completions = 0
}

func observeLinkedMsglastSparse(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    let maximum = FetchedAnswerAge.maximum
    let delay = FetchedAnswerAge.staleRestartDelay
    defer {
        FetchedAnswerAge.maximum = maximum
        FetchedAnswerAge.staleRestartDelay = delay
    }
    try host.withAccount { account, network in
        try host.seedUsers([41], in: account)
        let channelId = PeerId(input["channel"] as! Int64)
        let groupId = PeerId(input["group"] as! Int64)
        let channel = TelegramChannel(id: channelId, accessHash: .personal(2063), title: "Photos", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        let group = TelegramGroup(id: groupId, title: "Album", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        let migrated = input["migrated"] as? Bool == true
        let closedPeers = Set((input["close"] as! [Int64]).map { PeerId($0) })
        let closedRange = (input["floor"] as? Int32 ?? 1) ... (Int32.max - 1)
        _ = try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: [channel, group], update: { _, updated in updated })
            if migrated {
                transaction.updatePeerCachedData(peerIds: [channelId]) { _, _ in
                    CachedChannelData().withUpdatedMigrationReference(ChannelMigrationReference(maxMessageId: MessageId(peerId: groupId, namespace: Namespaces.Message.Cloud, id: 50)))
                }
            }
            for peer in closedPeers {
                transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: closedRange)
            }
        })
        var gates: [String: DispatchGroup] = [:]
        func reply(_ value: Any) -> ScriptedEngine.Reply {
            if let error = value as? String {
                return .error(error)
            }
            if let held = value as? [String: Any] {
                let gate = DispatchGroup()
                gate.enter()
                gates[held["gate"] as! String] = gate
                return .after(gate, delay: .milliseconds(0), Data(held["data"] as! [UInt8]))
            }
            return .value(Data(value as! [UInt8]))
        }
        for (method, values) in input["replies"] as! [String: [Any]] {
            network.enqueue(method, values.map(reply))
        }
        for (method, entries) in input["routes"] as! [String: [[String: Any]]] {
            let matches = Dictionary(uniqueKeysWithValues: entries.map { (Data($0["request"] as! [UInt8]), reply($0["reply"]!)) })
            network.route(method) { matches[$0] ?? .error("UNEXPECTED_REQUEST") }
        }
        var current = account
        var coreManager: AccountManager<TelegramAccountManagerTypes>?
        if input["core"] as? Bool == true {
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/msglast-accounts", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { value, _ in value }, finishInitialization: {}))
            coreManager = manager
            current = Account(accountManager: manager, id: AccountRecordId(rawValue: 2), basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: account.network, networkArguments: account.networkArguments, peerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, supplementary: true, isSupportUser: false, syncCoreVariant: .core)
            current.stateManager.reset()
        }
        defer {
            if let coreManager {
                host.drainManager(coreManager)
            }
            for gate in gates.values {
                gate.leave()
            }
        }
        let messages = TelegramEngine(account: current).messages
        var list: SparseMessageList?
        var state = Signal<SparseMessageList.State, NoError>.never()
        var calendar: SparseMessageCalendar?
        var fills: [String: MsglastSparseFill] = [:]
        func requested(_ method: String, _ count: Int) {
            let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in network.payloads(method).count >= count }, object: nil)
            host.wait(for: [expectation], timeout: 30)
        }
        for action in input["actions"] as! [[String: Any]] {
            switch action["op"] as! String {
            case "store":
                let rows = (action["rows"] as! [[String: Any]]).map(msglastSparseStore)
                let peers = Set(rows.compactMap { row -> PeerId? in
                    if case let .Id(id) = row.id { return id.peerId }
                    return nil
                }).intersection(closedPeers)
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages(rows, location: .Random)
                    for peer in peers {
                        transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: closedRange)
                    }
                })
            case "edit":
                let id = msglastSparseId(action["peer"], action["id"])
                let text = action["text"] as! String
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updateMessage(id) { current in
                        .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: nil, authorId: current.author?.id, text: text, attributes: current.attributes, media: current.media))
                    }
                })
            case "swap":
                let removed = msglastSparseId(action["peer"], action["id"])
                let added = msglastSparseStore(action["row"] as! [String: Any])
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.deleteMessages([removed], forEachMedia: nil)
                    _ = transaction.addMessages([added], location: .Random)
                    if closedPeers.contains(removed.peerId) {
                        transaction.closeHistoryRange(peerId: removed.peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .tag(.photoOrVideo), range: closedRange)
                    }
                })
            case "delete":
                let ids = (action["ids"] as! [Int32]).map { msglastSparseId(action["peer"], $0) }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.deleteMessages(ids, forEachMedia: nil)
                })
            case "unmigrate":
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [channelId]) { _, current in
                        (current as? CachedChannelData)?.withUpdatedMigrationReference(nil)
                    }
                })
            case "list":
                let value = messages.sparseMessageList(peerId: PeerId(action["peer"] as! Int64), threadId: nil, tag: MessageTags(rawValue: action["tags"] as! UInt32), initialMessageIndex: (action["focus"] as? [Int32]).map { focus in
                    MessageIndex(id: msglastSparseId(action["peer"], focus[0]), timestamp: focus[1])
                })
                list = value
                state = value.state
            case "drop":
                list = nil
            case "reset":
                current.stateManager.resetHistoryPeer(PeerId(action["peer"] as! Int64))
            case "state":
                trace.append(try msglastSparseWait(state, action["when"] as! [String: Any], host: host))
            case "fill":
                let fill = MsglastSparseFill()
                fills[action["name"] as! String] = fill
                list!.loadHole(anchor: msglastSparseId(action["peer"], action["id"]), direction: .around) {
                    fill.completions += 1
                }
            case "completed":
                let fill = fills[action["name"] as! String]!
                let count = action["count"] as! Int
                let expectation = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in fill.completions >= count }, object: nil)
                host.wait(for: [expectation], timeout: 30)
                trace.append(fill.completions)
            case "completions":
                trace.append(fills[action["name"] as! String]!.completions)
            case "requested":
                requested(action["method"] as! String, action["count"] as! Int)
            case "release":
                gates.removeValue(forKey: action["gate"] as! String)!.leave()
            case "stale":
                FetchedAnswerAge.maximum = -1
                FetchedAnswerAge.staleRestartDelay = { _ in
                    FetchedAnswerAge.maximum = maximum
                    return 0.01
                }
            case "calendar":
                calendar = messages.sparseMessageCalendar(peerId: PeerId(action["peer"] as! Int64), threadId: nil, tag: .photoOrVideo, displayMedia: true)
            case "days":
                let value = try host.first(calendar!.state |> filter { !$0.messagesByDay.isEmpty })
                trace.append(value.messagesByDay.sorted { $0.key < $1.key }.map { [Int($0.key), $0.value.count, Int($0.value.message.id.id)] })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            payloads[method] = network.payloads(method).map { Array($0) }
        }
        withExtendedLifetime(list) {}
        withExtendedLifetime(calendar) {}
    }
    return ["trace": trace, "rpc": payloads]
}
#endif
