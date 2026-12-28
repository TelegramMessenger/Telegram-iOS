#if RUST_REFERENCE
import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PendingFields = [String: Any]

private func walletTime(_ value: Int32) -> Any {
    let now = Int64(Date().timeIntervalSince1970)
    return abs(Int64(value) - now - 90) <= 30 ? "now+90" as Any : value as Any
}

private func walletAttribute(_ value: PendingWalletTransferMessageAttribute) -> [Any] {
    [value.operationId, walletTime(value.expiresAt), value.previousMessageId, value.msgHash as Any, value.transactionId as Any,
        value.chainTraceId as Any, value.serverMessageId as Any]
}

private func walletMedia(_ media: [Media]) -> [Any] {
    media.compactMap { media -> [Any]? in
        guard let action = media as? TelegramMediaAction,
              case let .gramTransfer(amount, peerAddress, transactionId, comment, commentEncrypted, _) = action.action else { return nil }
        return [amount, peerAddress, transactionId, comment as Any, commentEncrypted]
    }
}

func observeLinkedWalletPending(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [Any] = []
    try host.withAccount { account, engine in
        let wallet = TelegramEngine.Wallet(account: account)
        for value in input["replies"] as! [Any] {
            if let error = value as? PendingFields {
                engine.enqueue("wallet.sendTransfer", [.rpcError(error["code"] as! Int32, error["text"] as! String)])
            } else {
                engine.enqueue("wallet.sendTransfer", [.value(Data(value as! [UInt8]))])
            }
        }
        var references: [String: WalletPendingTransferMessageReference] = [:]
        var stableIds: [UInt32] = []
        func run<T>(_ f: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(f))
        }
        for a in input["actions"] as! [PendingFields] {
            var peerId: PeerId { PeerId(a["peer"] as! Int64) }
            var reference: WalletPendingTransferMessageReference {
                let value = references[a["ref"] as! String]!
                return (a["as"] as? String).map { WalletPendingTransferMessageReference(id: value.messageId, operationId: $0) } ?? value
            }
            if a["op"] as! String == "dump" || a["op"] as! String == "unresolved" {
                for _ in 0 ..< 4 { try run { _ in } }
            }
            switch a["op"] as! String {
            case "users": try host.seedUsers(a["ids"] as! [Int64], in: account)
            case "bot":
                let id = a["peer"] as! Int64
                let bot = TelegramUser(id: PeerId(id), accessHash: .personal(id + 1000), firstName: "Bot", lastName: nil, username: nil, phone: nil,
                    photo: [], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                    storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                    subscriberCount: nil, verificationIconFileId: nil)
                try run { updatePeersCustom(transaction: $0, peers: [bot], update: { _, updated in updated }) }
            case "create":
                let operation = a["operation"] as! String
                let signal = wallet.createPendingTransferMessage(peerId: peerId, operationId: operation, randomId: a["random"] as! Int64,
                    amount: a["amount"] as! Int64, address: a["address"] as! String, comment: a["comment"] as? String,
                    commentEncrypted: a["encrypted"] as! Bool, timestamp: a["timestamp"] as! Int32)
                let value = try host.first(signal)
                if let value {
                    references[operation] = value
                    if let stableId = try run({ $0.getMessage(value.messageId)?.stableId }) { stableIds.append(stableId) }
                }
                trace.append(value.map { [$0.peerId, $0.localId > 0, $0.operationId] as [Any] } as Any)
            case "accept":
                let transfer = WalletSentTransfer(gasless: false, msgHash: a["hash"] as! String)
                _ = try host.first(wallet.acceptPendingTransferMessage(reference, transfer: transfer, receivedAt: a["received"] as! Int32))
            case "renew":
                _ = try host.first(wallet.updatePendingTransferMessage(reference, amount: a["amount"] as! Int64, address: a["address"] as! String,
                    comment: a["comment"] as? String, commentEncrypted: a["encrypted"] as! Bool, expiresAt: a["expires"] as! Int32))
            case "remove": _ = try host.first(wallet.removePendingTransferMessage(reference))
            case "resolve":
                if let failed = a["failed"] as? Bool {
                    _ = try host.first(wallet.resolvePendingTransferMessage(reference, transactionId: a["tx"] as! String, failed: failed))
                } else {
                    _ = try host.first(wallet.resolvePendingTransferMessage(reference, transactionId: a["tx"] as! String))
                }
            case "chain": _ = try host.first(wallet.resolvePendingTransferMessage(reference, chainTraceId: a["trace"] as! String))
            case "unresolved": trace.append(try host.first(wallet.hasUnresolvedPendingTransferMessage(reference)))
            case "expired":
                let operation = a["operation"] as! String
                let then = a["then"] as! String
                let target = peerId
                let done = XCTestExpectation(description: "Expired receipt handled")
                let disposables = DisposableSet()
                defer { disposables.dispose() }
                let value = try run { transaction -> WalletPendingTransferMessageReference? in
                    guard let value = createPendingWalletTransferMessage(transaction: transaction, accountPeerId: account.peerId, peerId: target,
                        operationId: operation, randomId: a["random"] as! Int64, amount: 7, address: "EQto", comment: nil, commentEncrypted: false,
                        timestamp: a["timestamp"] as! Int32) else { return nil }
                    switch then {
                    case "accept":
                        acceptPendingWalletTransferMessage(transaction: transaction, reference: value, transfer: WalletSentTransfer(gasless: false, msgHash: "h"), receivedAt: a["received"] as! Int32)
                        done.fulfill()
                    case "resolve":
                        resolvePendingWalletTransferMessage(transaction: transaction, reference: value, transactionId: "t", failed: false)
                        done.fulfill()
                    case "chain":
                        disposables.add(wallet.resolvePendingTransferMessage(value, chainTraceId: a["trace"] as! String).start(completed: { done.fulfill() }))
                    default:
                        let id = MessageId(peerId: target, namespace: Namespaces.Message.Cloud, id: a["id"] as! Int32)
                        var attribute = PendingWalletTransferMessageAttribute(operationId: operation, expiresAt: 0, previousMessageId: 0)
                        if let current = transaction.getPendingMessageAction(type: .walletTransfer, id: value.messageId) as? PendingWalletTransferMessageAttribute {
                            attribute = current.resolving(serverMessageId: id.id)
                        }
                        updatePendingWalletTransferMessage(transaction: transaction, id: value.messageId, attribute: attribute)
                        if let message = transaction.getMessage(id) {
                            replacePendingWalletTransferMessage(transaction: transaction, localId: value.messageId, serverMessage: StoreMessage(id: message.id,
                                customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: message.timestamp,
                                flags: StoreMessageFlags(message.flags), tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                                authorId: message.author?.id, text: "", attributes: [], media: message.media))
                        }
                        done.fulfill()
                    }
                    return value
                }
                host.wait(for: [done], timeout: 5)
                references[operation] = value
                trace.append(try run { transaction -> [Any] in
                    let message = value.flatMap { transaction.getMessage($0.messageId) }
                    let action = value.flatMap { transaction.getPendingMessageAction(type: .walletTransfer, id: $0.messageId) }
                    return [message != nil, action != nil]
                })
            case "server":
                let peer = peerId
                let id = MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: a["id"] as! Int32)
                let media: [Media] = (a["tx"] as? String).map {
                    [TelegramMediaAction(action: .gramTransfer(amount: 5, peerAddress: "EQto", transactionId: $0, comment: nil, commentEncrypted: false, onrampProviderName: nil))]
                } ?? []
                let count = a["count"] as? Int32 ?? 1
                let forward = (a["forwarded"] as? Bool ?? false) ? StoreMessageForwardInfo(authorId: peer, sourceId: nil, sourceMessageId: nil, date: 3, authorSignature: "s", psaType: nil, flags: []) : nil
                let messages = (0 ..< count).map { offset in
                    StoreMessage(id: MessageId(peerId: id.peerId, namespace: id.namespace, id: id.id + offset), customStableId: nil, globallyUniqueId: nil,
                        groupingKey: nil, threadId: nil, timestamp: 2_000_000_000 + offset, flags: (a["incoming"] as? Bool ?? false) ? [.Incoming] : [],
                        tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: account.peerId, text: "", attributes: [], media: media)
                }
                try run { _ = $0.addMessages(messages, location: .UpperHistoryBlock) }
            case "mappings":
                let pairs = a["pairs"] as! [[Int64]]
                let mappings = Dictionary(uniqueKeysWithValues: pairs.map { ($0[0], Int32($0[1])) })
                trace.append(try run { applyWalletTransferMessageIds(transaction: $0, mappings: mappings).map { $0.peerId.toInt64() } })
            case "replace":
                let local = reference.messageId
                let id = MessageId(peerId: local.peerId, namespace: Namespaces.Message.Cloud, id: a["id"] as! Int32)
                try run { transaction in
                    guard let message = transaction.getMessage(id) else { return }
                    let store = StoreMessage(id: message.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                        timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: [], globalTags: [], localTags: [],
                        forwardInfo: nil, authorId: message.author?.id, text: "", attributes: [], media: message.media)
                    replacePendingWalletTransferMessage(transaction: transaction, localId: local, serverMessage: store)
                }
            case "dropRaw":
                let id = MessageId(peerId: peerId, namespace: a["namespace"] as! Int32, id: a["id"] as! Int32)
                try run { removePendingWalletTransferMessage(transaction: $0, id: id) }
            case "foreignUpdate":
                let local = reference.messageId
                try run { updatePendingWalletTransferMessage(transaction: $0, id: local,
                    attribute: PendingWalletTransferMessageAttribute(operationId: "foreign", expiresAt: 1, previousMessageId: 0)) }
            case "dump":
                let peer = peerId
                let limit = a["limit"] as? Int ?? 20
                trace.append(try run { transaction -> [Any] in
                    let messages = [Namespaces.Message.Local, Namespaces.Message.Cloud].flatMap { namespace in
                        transaction.getMessages(peerId: peer, namespace: namespace, from: MessageIndex.upperBound(peerId: peer, namespace: namespace),
                            includeFrom: false, to: MessageIndex.lowerBound(peerId: peer, namespace: namespace), limit: 500)
                    }
                    let actions = transaction.getPendingMessageActions(type: .walletTransfer).filter { $0.id.peerId == peer }
                    let rows = messages.filter { !$0.media.isEmpty }.prefix(limit).map { message -> [Any] in
                        let attribute = message.attributes.compactMap { $0 as? PendingWalletTransferMessageAttribute }.first
                        return [message.id.namespace, stableIds.firstIndex(of: message.stableId) as Any, attribute.map(walletAttribute) as Any, walletMedia(message.media)]
                    }
                    let pending = actions.map { entry -> [Any] in
                        [entry.id.namespace, (entry.action as? PendingWalletTransferMessageAttribute).map(walletAttribute) as Any]
                    }.sorted { String(describing: $0) < String(describing: $1) }
                    return [messages.count, rows, pending]
                })
            case "send":
                let normal = Data(repeating: 0xab, count: a["normal"] as! Int)
                let gasless = (a["gasless"] as? Int).map { Data(repeating: 0xcd, count: $0) }
                let recipient = (a["peer"] as? Int64).map { PeerId($0) }
                let pending = (a["ref"] as? String).map { _ in reference }
                let signal: Signal<WalletSendTransferResult, WalletSendTransferError>
                if let pending {
                    signal = wallet.sendTransfer(dataNormal: normal, dataGasless: gasless, recipientPeerId: recipient, randomId: a["random"] as! Int64, pendingMessage: pending)
                } else if recipient != nil || gasless != nil {
                    signal = wallet.sendTransfer(dataNormal: normal, dataGasless: gasless, recipientPeerId: recipient, randomId: a["random"] as! Int64)
                } else {
                    signal = wallet.sendTransfer(dataNormal: normal, randomId: a["random"] as! Int64)
                }
                switch try host.first(dematerialize(signal: signal)) {
                case let .Next(result):
                    let transaction = result.transaction.map { transaction -> [Any] in
                        if case let .user(peer, address, _) = transaction.peer {
                            return [transaction.id, transaction.failed, peer.id.toInt64(), address]
                        }
                        return [transaction.id, transaction.failed]
                    }
                    trace.append([result.transfer.gasless, result.transfer.msgHash, transaction as Any,
                        [result.gaslessInfo.available, result.gaslessInfo.left]] as [Any])
                case .Completion: trace.append("completed")
                case let .Error(error): trace.append(String(describing: error))
                }
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        requests = engine.payloads("wallet.sendTransfer").map { $0.count < 1000 ? Array($0) as Any : $0.count as Any }
    }
    return ["trace": trace, "requests": requests] as PendingFields
}
#endif
