#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PendingFields = [String: Any]

private func pendingManagerRead<T>(_ input: Any?) throws -> T {
    guard let value = input as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func pendingManagerOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func pendingManagerPeer(_ input: Any?) throws -> PeerId {
    let value: Int64 = try pendingManagerRead(input)
    return PeerId(value)
}

private func pendingManagerId(_ fields: PendingFields) throws -> MessageId {
    try MessageId(peerId: pendingManagerPeer(fields["peer"]), namespace: pendingManagerRead(fields["namespace"]),
        id: pendingManagerRead(fields["id"]))
}

private func pendingManagerIds(_ input: Any?) throws -> [MessageId] {
    let values: [PendingFields] = try pendingManagerRead(input)
    return try values.map(pendingManagerId)
}

private func pendingManagerIdValue(_ id: MessageId) -> [Any] {
    [id.peerId.toInt64(), id.namespace, id.id]
}

private func pendingManagerSubject(_ fields: PendingFields) throws -> EngineMessageReplyInnerSubject {
    switch fields["kind"] as? String {
    case "todo":
        return try .todoItem(pendingManagerRead(fields["id"]))
    case "poll":
        let bytes: [UInt8] = try pendingManagerRead(fields["option"])
        return .pollOption(Data(bytes))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func pendingManagerAttribute(_ fields: PendingFields) throws -> MessageAttribute {
    let kind: String = try pendingManagerRead(fields["kind"])
    switch kind {
    case "reply":
        return try ReplyMessageAttribute(messageId: pendingManagerId(pendingManagerRead(fields["message"])),
            threadMessageId: (fields["threadMessage"] as? PendingFields).map(pendingManagerId), quote: nil,
            isQuote: pendingManagerRead(fields["quoted"]), innerSubject: (fields["subject"] as? PendingFields).map(pendingManagerSubject))
    case "replyStory":
        return try ReplyStoryAttribute(storyId: StoryId(peerId: pendingManagerPeer(fields["peer"]), id: pendingManagerRead(fields["id"])))
    case "notification":
        return try NotificationInfoMessageAttribute(flags: .init(rawValue: pendingManagerRead(fields["flags"])))
    case "content":
        return try OutgoingContentInfoMessageAttribute(flags: .init(rawValue: pendingManagerRead(fields["flags"])))
    case "bold":
        let start: Int = try pendingManagerRead(fields["start"])
        let end: Int = try pendingManagerRead(fields["end"])
        return TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: start..<end, type: .Bold)])
    case "sendAs":
        return try SendAsMessageAttribute(peerId: pendingManagerPeer(fields["peer"]))
    case "effect":
        return try EffectMessageAttribute(id: pendingManagerRead(fields["id"]))
    case "invert":
        return InvertMediaMessageAttribute()
    case "paid":
        let amount = try StarsAmount(value: pendingManagerRead(fields["value"]), nanos: pendingManagerRead(fields["nanos"]))
        return try PaidStarsMessageAttribute(stars: amount, postponeSending: pendingManagerRead(fields["postponed"]))
    case "forwardSource":
        return try ForwardSourceInfoAttribute(messageId: pendingManagerId(pendingManagerRead(fields["message"])))
    case "forwardOptions":
        return try ForwardOptionsMessageAttribute(hideNames: pendingManagerRead(fields["hideNames"]),
            hideCaptions: pendingManagerRead(fields["hideCaptions"]))
    case "forwardVideo":
        return try ForwardVideoTimestampAttribute(timestamp: pendingManagerRead(fields["timestamp"]))
    case "inline":
        return try OutgoingChatContextResultMessageAttribute(queryId: pendingManagerRead(fields["query"]),
            id: pendingManagerRead(fields["id"]), hideVia: pendingManagerRead(fields["hideVia"]), webpageUrl: fields["webpage"] as? String)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func pendingManagerMedia(_ fields: PendingFields) throws -> Media {
    let kind: String = try pendingManagerRead(fields["kind"])
    switch kind {
    case "screenshot":
        return TelegramMediaAction(action: .historyScreenshot)
    case "cloudPhoto":
        let id: Int64 = try pendingManagerRead(fields["id"])
        let hash: Int64 = try pendingManagerRead(fields["hash"])
        let size: Int64 = try pendingManagerRead(fields["size"])
        let bytes: [UInt8] = try pendingManagerRead(fields["reference"])
        let reference = Data(bytes)
        let resource = try CloudPhotoSizeMediaResource(datacenterId: pendingManagerRead(fields["dc"]), photoId: id,
            accessHash: hash, sizeSpec: pendingManagerRead(fields["spec"]), size: size, fileReference: reference)
        let dimensions = try PixelDimensions(width: pendingManagerRead(fields["width"]), height: pendingManagerRead(fields["height"]))
        let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource,
            progressiveSizes: [], immediateThumbnailData: nil)
        let namespace: Int32 = try pendingManagerRead(fields["namespace"])
        return TelegramMediaImage(imageId: MediaId(namespace: namespace, id: id), representations: [representation],
            immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: hash, fileReference: reference),
            partialReference: nil, flags: [])
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func pendingManagerMessage(_ fields: PendingFields) throws -> StoreMessage {
    let random: Int64 = try pendingManagerRead(fields["random"])
    let attributes: [PendingFields] = try pendingManagerRead(fields["attributes"])
    let media: [PendingFields] = try pendingManagerRead(fields["media"])
    let info = try OutgoingMessageInfoAttribute(uniqueId: random, flags: .init(rawValue: pendingManagerRead(fields["infoFlags"])),
        acknowledged: pendingManagerRead(fields["acknowledged"]), correlationId: fields["correlation"] as? Int64,
        bubbleUpEmojiOrStickersets: [], partialReference: nil)
    return try StoreMessage(id: pendingManagerId(fields), customStableId: nil, globallyUniqueId: random,
        groupingKey: fields["group"] as? Int64, threadId: fields["thread"] as? Int64, timestamp: pendingManagerRead(fields["date"]),
        flags: StoreMessageFlags(rawValue: pendingManagerRead(fields["flags"])), tags: [], globalTags: [], localTags: [],
        forwardInfo: nil, authorId: pendingManagerPeer(fields["author"]), text: pendingManagerRead(fields["text"]),
        attributes: [info] + attributes.map(pendingManagerAttribute), media: media.map(pendingManagerMedia))
}

private func pendingManagerRow(_ message: Message?, fields: Set<String>) -> Any {
    guard let message else { return NSNull() }
    let info = message.attributes.compactMap { $0 as? OutgoingMessageInfoAttribute }.first
    let value: PendingFields = ["id": pendingManagerIdValue(message.id), "text": message.text, "date": message.timestamp,
        "flags": message.flags.rawValue, "unsent": message.flags.contains(.Unsent), "failed": message.flags.contains(.Failed),
        "error": pendingManagerOptional(info?.sendErrorCode)]
    return value.filter { fields.contains($0.key) }
}

private func pendingManagerStatus(_ status: PendingMessageStatus?, _ reason: PendingMessageFailureReason?) -> PendingFields {
    ["running": pendingManagerOptional(status?.isRunning), "progressBits": pendingManagerOptional(status?.progress.progress.bitPattern),
        "failure": pendingManagerOptional(reason.map { String(describing: $0) })]
}

private final class PendingManagerObservation {
    private let values = Atomic<[Any]>(value: [])
    let count = ValuePromise<Int>(0)

    func append(_ value: Any) {
        count.set(values.modify { $0 + [value] }.count)
    }

    func read() -> [Any] { values.with { $0 } }
}

private func pendingManagerWatch(_ action: PendingFields, manager: PendingMessageManager) throws -> Signal<Any, NoError> {
    switch action["event"] as? String {
    case "delivery":
        let peer = try pendingManagerPeer(action["peer"])
        return manager.deliveredMessageEvents(peerId: peer) |> map { batch -> Any in
            batch.map { ["id": pendingManagerIdValue($0.id), "silent": $0.isSilent, "pendingProcessing": $0.isPendingProcessing] as PendingFields }
        }
    case "failure":
        let peer = try pendingManagerPeer(action["peer"])
        let scheduled: Bool = try pendingManagerRead(action["scheduled"])
        return manager.failedMessageErrorEvents(peerId: peer, isScheduled: scheduled) |> map { $0 as Any }
    case "status":
        let id = try pendingManagerId(pendingManagerRead(action["message"]))
        return manager.pendingMessageStatus(id) |> map { pendingManagerStatus($0.0, $0.1) as Any }
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func pendingManagerDraft(_ action: PendingFields, account: Account, host: OfflineAccountCase) throws -> Bool {
    let peer = try pendingManagerPeer(action["peer"])
    let draft = PeerAndThreadId(peerId: peer, threadId: action["thread"] as? Int64)
    let entry: (Int64, Int32, Int64?, PeerId, Int32, String, [MessageAttribute], Bool)?
    if let fields = action["entry"] as? PendingFields {
        let offset: Int32 = try pendingManagerRead(fields["clockOffset"])
        let timestamp = Int32(Date().timeIntervalSince1970) + offset
        entry = try (pendingManagerRead(fields["id"]), pendingManagerRead(fields["namespace"]), fields["thread"] as? Int64,
            pendingManagerPeer(fields["author"]), timestamp, pendingManagerRead(fields["text"]), [], pendingManagerRead(fields["stopped"]))
    } else {
        entry = nil
    }
    return try host.terminal(account.postbox.transaction { tx in tx.combineTypingDrafts(locations: [draft]) { _, _ in entry } })
}

private func pendingManagerAction(_ action: PendingFields, account: Account, engine: ScriptedEngine, host: OfflineAccountCase,
    listeners: DisposableSet, observations: inout [String: PendingManagerObservation]) throws -> Any? {
    guard let manager = account.pendingMessageManager else { throw CocoaError(.fileReadUnknown) }
    let postbox = account.postbox
    let op: String = try pendingManagerRead(action["op"])
    switch op {
    case "watch":
        let name: String = try pendingManagerRead(action["name"])
        let observation = PendingManagerObservation()
        let signal = try pendingManagerWatch(action, manager: manager)
        observations[name] = observation
        listeners.add(signal.start(next: observation.append))
    case "events":
        let name: String = try pendingManagerRead(action["name"])
        let observation: PendingManagerObservation = try pendingManagerRead(observations[name])
        if let minimum = action["minimum"] as? Int {
            _ = try host.terminal(observation.count.get() |> filter { $0 >= minimum } |> take(1) |> ignoreValues)
        }
        return observation.read()
    case "status":
        let id = try pendingManagerId(pendingManagerRead(action["message"]))
        var signal = manager.pendingMessageStatus(id)
        if let running = action["running"] as? Bool {
            signal = signal |> filter { $0.0?.isRunning == running }
        }
        let status = try host.first(signal)
        return pendingManagerStatus(status.0, status.1)
    case "count":
        let peer = try pendingManagerPeer(action["peer"])
        let count = action["count"] as? Int
        let value = try host.first(manager.pendingMessageCount |> filter { $0[peer] == count })
        return Dictionary(uniqueKeysWithValues: value.map { (String($0.key.toInt64()), $0.value) })
    case "store":
        let entries: [PendingFields] = try pendingManagerRead(action["rows"])
        let messages = try entries.map(pendingManagerMessage)
        return try host.terminal(postbox.transaction { tx in _ = tx.addMessages(messages, location: .Random) })
    case "delete":
        let ids = try pendingManagerIds(action["ids"])
        return try host.terminal(postbox.transaction { tx in tx.deleteMessages(ids, forEachMedia: { _ in }) })
    case "closeHistory":
        let peer = try pendingManagerPeer(action["peer"])
        let namespace: Int32 = try pendingManagerRead(action["namespace"])
        let first: Int32 = try pendingManagerRead(action["first"])
        let last: Int32 = try pendingManagerRead(action["last"])
        let thread = action["thread"] as? Int64
        return try host.terminal(postbox.transaction { tx in
            tx.closeHistoryRange(peerId: peer, threadId: thread, namespace: namespace, space: .everywhere, range: first...last)
        })
    case "rows":
        let ids = try pendingManagerIds(action["ids"])
        let fields: [String] = try pendingManagerRead(action["fields"])
        let keys = Set(fields)
        return try host.first(postbox.transaction { tx in ids.map { pendingManagerRow(tx.getMessage($0), fields: keys) } })
    case "waitRow":
        let id = try pendingManagerId(pendingManagerRead(action["message"]))
        let flags: UInt32 = try pendingManagerRead(action["flags"])
        let fields: [String] = try pendingManagerRead(action["fields"])
        let value = try host.first(postbox.messageView(id) |> filter { view in
            view.message?.flags.contains(MessageFlags(rawValue: flags)) == true
        })
        return pendingManagerRow(value.message, fields: Set(fields))
    case "correlation":
        let value: Int64 = try pendingManagerRead(action["id"])
        return pendingManagerOptional(manager.synchronouslyLookupCorrelationId(correlationId: value).map(pendingManagerIdValue))
    case "requests":
        let method: String = try pendingManagerRead(action["method"])
        return engine.payloads(method).map { Array($0) }
    case "draft":
        return try pendingManagerDraft(action, account: account, host: host)
    case "startPaidWorker":
        listeners.add(managedApplyPendingPaidMessageActions(postbox: postbox, network: account.network, stateManager: account.stateManager).start())
    case "paidActions":
        let key = PostboxViewKey.pendingMessageActions(type: .sendPostponedPaidMessage)
        let id = try (action["message"] as? PendingFields).map(pendingManagerId)
        let empty = action["empty"] as? Bool
        let view = postbox.combinedView(keys: [key])
        |> map { ($0.views[key] as? PendingMessageActionsView)?.entries ?? [] }
        |> filter { entries in
            (id.map { id in entries.contains { $0.id == id } } ?? true) && (empty.map { $0 == entries.isEmpty } ?? true)
        }
        return try host.first(view).map {
            ["id": pendingManagerIdValue($0.id), "postponedPaid": $0.action is PostponeSendPaidMessageAction] as PendingFields
        }
    case "paidAction":
        let id = try pendingManagerId(pendingManagerRead(action["message"]))
        return try host.first(postbox.transaction {
            $0.getPendingMessageAction(type: .sendPostponedPaidMessage, id: id) is PostponeSendPaidMessageAction
        })
    case "forcePaid":
        let peer = try pendingManagerPeer(action["peer"])
        TelegramEngine(account: account).messages.forceSendPostponedPaidMessage(peerId: peer)
    default:
        throw CocoaError(.featureUnsupported)
    }
    return nil
}

func observeLinkedPendingManager(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: PendingFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try pendingManagerRead(input["users"])
        if !users.isEmpty { try host.seedUsers(users, in: account) }
        let replies: [String: [Any]] = try pendingManagerRead(input["replies"])
        for (method, values) in replies {
            engine.enqueue(method, try values.map { value in
                if let error = value as? String { return .error(error) }
                let bytes: [UInt8] = try pendingManagerRead(value)
                return .value(Data(bytes))
            })
        }
        let listeners = DisposableSet()
        defer { listeners.dispose() }
        var observations: [String: PendingManagerObservation] = [:]
        let actions: [PendingFields] = try pendingManagerRead(input["actions"])
        let trace = try actions.compactMap {
            try pendingManagerAction($0, account: account, engine: engine, host: host, listeners: listeners, observations: &observations)
        }
        let methods: [String] = try pendingManagerRead(input["methods"])
        result = ["trace": trace,
            "payloads": Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { Array($0) }) })]
    }
    return result
}
#endif
