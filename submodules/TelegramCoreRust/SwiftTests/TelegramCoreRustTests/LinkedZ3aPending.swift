#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Z3aFields = [String: Any]

private final class Z3aPendingRun {
    let account: Account
    let engine: ScriptedEngine
    let host: OfflineAccountCase
    var manager: PendingMessageManager?
    weak var released: PendingMessageManager?
    let listeners = DisposableSet()
    private let lock = NSLock()
    private var gates: [String: DispatchSemaphore] = [:]
    private var journals: [String: [Any]] = [:]

    init(account: Account, engine: ScriptedEngine, host: OfflineAccountCase) {
        self.account = account
        self.engine = engine
        self.host = host
    }

    func gate(_ name: String) -> DispatchSemaphore {
        lock.lock()
        defer { lock.unlock() }
        if let gate = gates[name] { return gate }
        let gate = DispatchSemaphore(value: 0)
        gates[name] = gate
        return gate
    }

    func openGates() {
        lock.lock()
        let names = gates.keys.filter { $0.hasPrefix("open:") }
        lock.unlock()
        for name in names { gate(name).signal() }
    }

    func append(_ name: String, _ value: Any) -> Int {
        lock.lock()
        defer { lock.unlock() }
        journals[name, default: []].append(value)
        return journals[name]!.count
    }

    func journal(_ name: String) -> [Any] {
        lock.lock()
        defer { lock.unlock() }
        return journals[name] ?? []
    }

    func poll(_ condition: () throws -> Bool) throws {
        let deadline = Date().addingTimeInterval(20)
        while try !condition() {
            guard Date() < deadline else { throw CocoaError(.executableRuntimeMismatch) }
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}

private func z3aPeer(_ value: Any) -> PeerId {
    if let fields = value as? Z3aFields {
        return PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value((fields["secret"] as! NSNumber).int64Value))
    }
    return PeerId((value as! NSNumber).int64Value)
}

private func z3aId(_ value: Any) -> MessageId {
    let parts = value as! [Any]
    return MessageId(peerId: z3aPeer(parts[0]), namespace: (parts[1] as! NSNumber).int32Value, id: (parts[2] as! NSNumber).int32Value)
}

private func z3aIds(_ value: Any?) -> [MessageId] {
    (value as! [Any]).map(z3aId)
}

private func z3aMessage(_ row: Z3aFields, run: Z3aPendingRun) -> StoreMessage {
    let id = z3aId(row["id"]!)
    let random = (row["random"] as! NSNumber).int64Value
    var attributes: [MessageAttribute] = [OutgoingMessageInfoAttribute(uniqueId: random, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)]
    if let source = row["forward"] {
        attributes.append(ForwardSourceInfoAttribute(messageId: z3aId(source)))
    }
    if row["postponed"] as? Bool == true {
        attributes.append(PaidStarsMessageAttribute(stars: StarsAmount(value: 5, nanos: 0), postponeSending: true))
    }
    var media: [Media] = []
    if row["dice"] as? Bool == true {
        media.append(TelegramMediaDice(emoji: "🎲", tonAmount: 1, value: nil))
    }
    if let photo = (row["photo"] as? NSNumber)?.int64Value {
        let resource = LocalFileMediaResource(fileId: photo)
        run.account.postbox.mediaBox.storeResourceData(resource.id, data: Data(repeating: 0x2a, count: 64), synchronous: true)
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 64, height: 64), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        media.append(TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: photo), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
    }
    let thread: Int64? = row["thread"] as? String == "new" ? Message.newTopicThreadId : (row["thread"] as? NSNumber)?.int64Value
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: random, groupingKey: (row["group"] as? NSNumber)?.int64Value, threadId: thread, timestamp: 7000 + id.id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: run.account.peerId, text: row["text"] as! String, attributes: attributes, media: media)
}

private func z3aRow(_ message: Message?) -> Any {
    guard let message else { return NSNull() }
    let info = message.attributes.compactMap { $0 as? OutgoingMessageInfoAttribute }.first
    let reply = message.attributes.compactMap { $0 as? ReplyMessageAttribute }.first
    return [
        "id": message.id.id,
        "flags": message.flags.rawValue,
        "thread": message.threadId.map { $0 as Any } ?? NSNull(),
        "reply": reply.map { $0.messageId.id as Any } ?? NSNull(),
        "error": info?.sendErrorCode.map { $0 as Any } ?? NSNull()
    ] as Z3aFields
}

private func z3aWatch(_ action: Z3aFields, run: Z3aPendingRun) throws {
    let manager = run.manager!
    let name = action["name"] as! String
    let hooks = action["on"] as? [Z3aFields] ?? []
    let record: (Any) -> Void = { [weak run] value in
        guard let run else { return }
        let count = run.append(name, value)
        for hook in hooks where (hook["index"] as! NSNumber).intValue == count {
            for step in hook["actions"] as! [Z3aFields] {
                _ = try? z3aPendingStep(step, run: run)
            }
        }
    }
    switch action["event"] as! String {
    case "status":
        run.listeners.add(manager.pendingMessageStatus(z3aId(action["message"]!)).start(next: { status, failure in
            record([
                status.map { $0.isRunning as Any } ?? NSNull(),
                status.map { Double($0.progress.progress) as Any } ?? NSNull(),
                failure.map { String(describing: $0) as Any } ?? NSNull()
            ])
        }))
    case "failures":
        run.listeners.add(manager.failedMessageErrorEvents(peerId: z3aPeer(action["peer"]!), isScheduled: false).start(next: { record($0) }))
    case "topic":
        run.listeners.add(manager.newTopicEvents(peerId: z3aPeer(action["peer"]!)).start(next: { event in
            switch event {
            case let .willMove(from, to):
                record(["willMove", from == Message.newTopicThreadId, to])
            case let .didMove(from, to):
                record(["didMove", from == Message.newTopicThreadId, to])
            }
        }))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

@discardableResult
private func z3aPendingStep(_ action: Z3aFields, run: Z3aPendingRun) throws -> Any? {
    let postbox = run.account.postbox
    switch action["op"] as! String {
    case "manager":
        let account = run.account
        run.manager = PendingMessageManager(network: account.network, postbox: postbox, accountPeerId: account.peerId, auxiliaryMethods: account.auxiliaryMethods, stateManager: account.stateManager, localInputActivityManager: PeerInputActivityManager(), messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext)
        run.released = run.manager
    case "store":
        let messages = (action["rows"] as! [Z3aFields]).map { z3aMessage($0, run: run) }
        _ = try run.host.first(postbox.transaction { transaction -> Bool in
            _ = transaction.addMessages(messages, location: .Random)
            return true
        })
    case "pending":
        run.manager!.updatePendingMessageIds(Set(z3aIds(action["ids"])))
    case "watch":
        try z3aWatch(action, run: run)
    case "journal":
        let name = action["name"] as! String
        let count = (action["count"] as! NSNumber).intValue
        try run.poll { run.journal(name).count >= count }
        return run.journal(name)
    case "barrier":
        _ = try run.host.first(run.manager!.pendingMessageStatus(MessageId(peerId: run.account.peerId, namespace: 1, id: Int32.max)))
    case "delete":
        let ids = z3aIds(action["ids"])
        let _ = postbox.transaction { transaction -> Void in
            transaction.deleteMessages(ids, forEachMedia: { _ in })
        }.start()
    case "rows":
        let ids = z3aIds(action["ids"])
        return try run.host.first(postbox.transaction { transaction in ids.map { z3aRow(transaction.getMessage($0)) } })
    case "waitFailed":
        let id = z3aId(action["id"]!)
        _ = try run.host.first(postbox.messageView(id) |> filter { $0.message?.flags.contains(.Failed) == true })
    case "block":
        let name = action["name"] as! String
        let entered = run.gate("entered:" + name)
        let open = run.gate("open:" + name)
        let _ = postbox.transaction { _ -> Void in
            entered.signal()
            _ = open.wait(timeout: .now() + 20)
        }.start()
    case "unblock":
        run.gate("open:" + (action["name"] as! String)).signal()
    case "signal":
        run.gate(action["name"] as! String).signal()
    case "wait":
        guard run.gate(action["name"] as! String).wait(timeout: .now() + 20) == .success else {
            throw CocoaError(.executableRuntimeMismatch)
        }
    case "onPostbox":
        let actions = action["actions"] as! [Z3aFields]
        let _ = postbox.transaction { [weak run] _ -> Void in
            guard let run else { return }
            for step in actions {
                _ = try? z3aPendingStep(step, run: run)
            }
        }.start()
    case "onRequest":
        let actions = action["actions"] as! [Z3aFields]
        let error = action["error"] as! String
        run.engine.route(action["method"] as! String) { [weak run] _ in
            if let run {
                for step in actions {
                    _ = try? z3aPendingStep(step, run: run)
                }
            }
            return .error(error)
        }
    case "requests":
        let method = action["method"] as! String
        let count = (action["count"] as! NSNumber).intValue
        try run.poll { run.engine.payloads(method).count >= count }
        return run.engine.payloads(method).map { Array($0) }
    case "awaitRequest":
        let method = action["method"] as! String
        try run.poll { !run.engine.payloads(method).isEmpty }
    case "requestCount":
        return run.engine.payloads(action["method"] as! String).count
    case "draft":
        let key = PeerAndThreadId(peerId: z3aPeer(action["peer"]!), threadId: nil)
        let active = action["active"] as! Bool
        let author = key.peerId
        _ = try run.host.first(postbox.transaction { transaction -> Bool in
            transaction.combineTypingDrafts(locations: [key]) { _, _ in
                active ? (900, Namespaces.Message.Cloud, nil, author, Int32(Date().timeIntervalSince1970), "typing", [], false) : nil
            }
            return true
        })
    case "paidAction":
        let id = z3aId(action["id"]!)
        try run.poll {
            try run.host.first(postbox.transaction { $0.getPendingMessageAction(type: .sendPostponedPaidMessage, id: id) != nil })
        }
    case "commitPaid":
        run.account.stateManager.commitSendPendingPaidMessage(messageId: z3aId(action["id"]!))
    case "release":
        run.listeners.dispose()
        run.manager = nil
        try run.poll { run.released == nil }
        return "released"
    case "settle":
        _ = try run.host.first(postbox.transaction { _ in true })
        Thread.sleep(forTimeInterval: 0.3)
    default:
        throw CocoaError(.featureUnsupported)
    }
    return nil
}

private func z3aDependencyTags() -> Any {
    let first = PeerId(10)
    let second = PeerId(20)
    func tag(_ peer: PeerId, _ namespace: Int32, _ id: Int32) -> PendingMessageRequestDependencyTag {
        PendingMessageRequestDependencyTag(messageId: MessageId(peerId: peer, namespace: namespace, id: id))
    }
    let base = tag(first, Namespaces.Message.Local, 10)
    let others: [NetworkRequestDependencyTag] = [
        tag(first, Namespaces.Message.Local, 5),
        tag(first, Namespaces.Message.Local, 15),
        base,
        tag(first, Namespaces.Message.Cloud, 5),
        tag(second, Namespaces.Message.Local, 5),
        Z3aForeignDependencyTag()
    ]
    return others.map { base.shouldDependOn(other: $0) }
}

private final class Z3aForeignDependencyTag: NetworkRequestDependencyTag {
    func shouldDependOn(other: NetworkRequestDependencyTag) -> Bool { false }
}

func observeLinkedZ3aPending(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if input["kind"] as? String == "dependencyTags" {
        return z3aDependencyTags()
    }
    var trace: [Any] = []
    try host.withAccount { account, engine in
        try host.seedUsers((input["users"] as! [NSNumber]).map(\.int64Value), in: account)
        for (method, values) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data((value as! [NSNumber]).map(\.uint8Value)))
            })
        }
        let run = Z3aPendingRun(account: account, engine: engine, host: host)
        defer {
            run.openGates()
            run.listeners.dispose()
            run.manager = nil
        }
        for action in input["actions"] as! [Z3aFields] {
            if let value = try z3aPendingStep(action, run: run) {
                trace.append(value)
            }
        }
    }
    return trace
}
#endif
