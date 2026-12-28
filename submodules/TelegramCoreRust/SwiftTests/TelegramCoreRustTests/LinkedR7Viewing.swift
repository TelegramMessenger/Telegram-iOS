#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

enum R7ProbeShape {
    case empty
    case labeled(first: Int32, second: String)
    case pair(Int32, Int32)
    case scalar(Int32)
    case wrapped(R7ProbePayload)
}

struct R7ProbePayload {
    let value: Int32
}

private final class R7ProbeClass: TypeConstructorDescription {
    let name: String
    let fields: [(String, ConstructorParameterDescription)]

    init(name: String, fields: [(String, ConstructorParameterDescription)]) {
        self.name = name
        self.fields = fields
    }

    func descriptionFields() -> (String, [(String, ConstructorParameterDescription)]) {
        return (self.name, self.fields)
    }
}

private func r7vDescribe(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let previous = Logger.shared.redactSensitiveData
    defer { Logger.shared.redactSensitiveData = previous }
    Logger.shared.redactSensitiveData = try XCTUnwrap(input["redact"] as? Bool)
    let shapes: [R7ProbeShape] = [
        .empty,
        .labeled(first: 1, second: "two"),
        .pair(3, 4),
        .scalar(7),
        .wrapped(R7ProbePayload(value: 9))
    ]
    let borrowed = Api.Peer.peerUser(.init(userId: 5)).descriptionFields().1 + Api.Peer.peerChat(.init(chatId: 6)).descriptionFields().1
    let classes = [R7ProbeClass(name: "probe", fields: borrowed), R7ProbeClass(name: "bare", fields: [])]
    return [
        "enums": shapes.map { BoxedMessage($0).description },
        "classes": classes.map { BoxedMessage($0).description }
    ]
}

private func r7vReplyInfo(_ account: Account) throws -> Any {
    var tracker: AccountViewTracker? = AccountViewTracker(account: account)
    weak var released = tracker
    let id = MessageId(peerId: PeerId(401), namespace: Namespaces.Message.Cloud, id: 5)
    let entered = DispatchSemaphore(value: 0)
    let gate = DispatchSemaphore(value: 0)
    let first = tracker!.replyInfoForMessageId(id).start(next: { _ in
        entered.signal()
        _ = gate.wait(timeout: .now() + 20.0)
    })
    defer { first.dispose() }
    let blocked = entered.wait(timeout: .now() + 20.0) == .success
    tracker!.updateReplyInfoForMessageId(id, info: AccountViewTracker.UpdatedMessageReplyInfo(timestamp: 1, commentsPeerId: PeerId(402), maxReadIncomingMessageId: nil, maxMessageId: nil))
    let late = tracker!.replyInfoForMessageId(id)
    tracker = nil
    let releasedWhileQueued = released == nil
    gate.signal()
    let finished = DispatchSemaphore(value: 0)
    let answered = Atomic<[Bool]>(value: [])
    let second = late.start(next: { value in
        _ = answered.modify { $0 + [value == nil] }
        finished.signal()
    })
    defer { second.dispose() }
    let delivered = finished.wait(timeout: .now() + 20.0) == .success
    return ["blocked": blocked, "releasedWhileQueued": releasedWhileQueued, "delivered": delivered, "lateIsNil": answered.with { $0 }]
}

private func r7vPending(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws -> Any {
    let release = try XCTUnwrap(input["release"] as? Bool)
    let forward = try XCTUnwrap(input["forward"] as? Bool)
    let method = try XCTUnwrap(input["method"] as? String)
    let reply = Data(try XCTUnwrap(input["reply"] as? [UInt8]))
    try host.seedUsers([401, 402], in: account)
    let gate = DispatchGroup()
    gate.enter()
    engine.route(method, { _ in .after(gate, delay: .milliseconds(0), reply) })
    let localId = MessageId(peerId: PeerId(401), namespace: Namespaces.Message.Local, id: 1)
    let sourceId = MessageId(peerId: PeerId(402), namespace: Namespaces.Message.Cloud, id: 5)
    var attributes: [MessageAttribute] = [OutgoingMessageInfoAttribute(uniqueId: 4242, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)]
    if forward {
        attributes.append(ForwardSourceInfoAttribute(messageId: sourceId))
    }
    _ = try host.first(account.postbox.transaction { transaction -> Bool in
        _ = transaction.addMessages([StoreMessage(id: localId, customStableId: nil, globallyUniqueId: 4242, groupingKey: nil, threadId: nil, timestamp: 7001, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "held", attributes: attributes, media: [])], location: .Random)
        return true
    })
    var manager: PendingMessageManager? = PendingMessageManager(network: account.network, postbox: account.postbox, accountPeerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, stateManager: account.stateManager, localInputActivityManager: PeerInputActivityManager(), messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext)
    weak var released = manager
    manager?.updatePendingMessageIds(Set([localId]))
    func wait(_ condition: () throws -> Bool) rethrows -> Bool {
        let deadline = Date(timeIntervalSinceNow: 25.0)
        while Date() < deadline {
            if try condition() {
                return true
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return false
    }
    func row() throws -> [Any] {
        return try host.first(account.postbox.transaction { transaction -> [Any] in
            guard let message = transaction.getMessage(localId) else {
                return []
            }
            let deferred = message.attributes.compactMap { ($0 as? DeferredCloudIdMessageAttribute)?.id }.first
            return [message.id.namespace, message.id.id, message.timestamp, deferred.map { $0 as Any } ?? NSNull()]
        })
    }
    let requested = wait { engine.payloads(method).count == 1 }
    var deallocated = false
    if release {
        manager = nil
        deallocated = wait { released == nil }
    }
    gate.leave()
    if release {
        for _ in 0 ..< 5 {
            engine.enqueue("help.getNearestDc", [.error("PROBE")])
            _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
            Thread.sleep(forTimeInterval: 0.05)
        }
    } else {
        _ = try wait { try !(row()[3] is NSNull) }
    }
    let result: [String: Any] = ["requested": requested, "deallocated": deallocated, "requests": engine.payloads(method).count, "row": try row()]
    withExtendedLifetime(manager) {}
    return result
}

func observeLinkedR7Viewing(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = try XCTUnwrap(input["kind"] as? String)
    if kind == "describe" {
        return try r7vDescribe(input)
    }
    var result: Any = NSNull()
    try host.withAccount { account, engine in
        switch kind {
        case "reply_info":
            result = try r7vReplyInfo(account)
        case "pending":
            result = try r7vPending(input, host: host, account: account, engine: engine)
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return result
}
#endif
