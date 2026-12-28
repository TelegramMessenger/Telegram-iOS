#if RUST_REFERENCE
import Dispatch
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias UpdateFields = [String: Any]
private typealias UpdateSubscriber = Subscriber<RequestEditMessageResult, RequestEditMessageError>
private let updateEditMethod = "messages.editMessage"

private func updateRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func updateId(_ value: Any?) throws -> MessageId {
    let number: NSNumber = try updateRead(value)
    return MessageId(peerId: PeerId(1301), namespace: Namespaces.Message.Cloud, id: number.int32Value)
}

private func updateErrorName(_ error: RequestEditMessageError) -> String {
    switch error {
    case .generic: return "generic"
    case .restricted: return "restricted"
    case .textTooLong: return "textTooLong"
    case .invalidGrouping: return "invalidGrouping"
    }
}

private func updateError(_ name: String) throws -> RequestEditMessageError {
    switch name {
    case "generic": return .generic
    case "restricted": return .restricted
    case "textTooLong": return .textTooLong
    case "invalidGrouping": return .invalidGrouping
    default: throw CocoaError(.featureUnsupported)
    }
}

private func updateResultName(_ result: PendingUpdateMessageResult) -> String {
    switch result {
    case .applied: return "applied"
    case .unconfirmed: return "unconfirmed"
    case let .failed(error): return "failed " + updateErrorName(error)
    case .cancelled: return "cancelled"
    case .superseded: return "superseded"
    case .interrupted: return "interrupted"
    }
}

private func updateFile(_ id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil,
        resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
        mimeType: "application/octet-stream", size: 3, attributes: [], alternativeRepresentations: [])
}

private func updateMedia(_ value: Any?) throws -> RequestEditMessageMedia {
    guard let value = value as? NSNumber else { return .keep }
    return .update(.standalone(media: updateFile(value.int64Value)))
}

private func updateEntities(_ value: Any?) -> TextEntitiesMessageAttribute? {
    guard let count = (value as? NSNumber)?.intValue else { return nil }
    return TextEntitiesMessageAttribute(entities: (0 ..< count).map { MessageTextEntity(range: $0 ..< $0 + 1, type: .Bold) })
}

private func updateRich(_ value: Any?) -> RichTextMessageAttribute? {
    guard let text = value as? String else { return nil }
    return RichTextMessageAttribute(instantPage: InstantPage(blocks: [.paragraph(.plain(text))], rawMedia: [:], isComplete: true,
        rtl: false, url: "", views: nil), fullInstantPage: nil)
}

private func updateDescribe(_ values: [MessageId: ChatUpdatingMessageMedia]) -> [Any] {
    values.sorted { $0.key.id < $1.key.id }.map { id, value in
        var media: Any = "keep"
        if case let .update(reference) = value.media, let mediaId = reference.media.id {
            media = mediaId.id
        }
        var rich: Any = NSNull()
        if let text = value.richText {
            rich = text.instantPage.blocks.count
        }
        return [id.id, value.text, Int((Double(value.progress) * 1000.0).rounded()), media, value.entities?.entities.count ?? -1,
            value.invertMediaAttribute != nil, value.disableUrlPreview, rich] as [Any]
    }
}

private func updateScript(_ actions: [UpdateFields]) throws -> [Any] {
    let queue = Queue()
    let log = Atomic<[Any]>(value: [])
    let subscribers = Atomic<[UpdateSubscriber]>(value: [])
    func append(_ value: Any) {
        _ = log.modify { $0 + [value] }
    }
    func drain() {
        for _ in 0 ..< 3 {
            queue.sync {}
        }
    }
    var manager: PendingUpdateMessageManagerImpl?
    var values: Disposable?
    var errors: Disposable?
    queue.sync {
        let impl = PendingUpdateMessageManagerImpl(queue: queue, makeRequest: { request, transform in
            Signal { subscriber in
                let index = subscribers.with { $0.count }
                _ = subscribers.modify { $0 + [subscriber] }
                append(["start", index, request.messageId.id, request.value.text, request.inlineStickers.keys.map { $0.id }.sorted(),
                    request.webpagePreviewAttribute?.leadingPreview ?? NSNull(), transform != nil] as [Any])
                return ActionDisposable {
                    append(["dispose", index] as [Any])
                }
            }
        })
        values = impl.updatingMessageMedia.start(next: { value in
            append(["values", updateDescribe(value)] as [Any])
        })
        errors = impl.errors.start(next: { id, error in
            append(["error", id.id, updateErrorName(error)] as [Any])
        })
        manager = impl
    }
    defer {
        values?.dispose()
        errors?.dispose()
    }
    var label = 0
    for action in actions {
        let op: String = try updateRead(action["op"])
        switch op {
        case "add":
            let id = try updateId(action["id"])
            let media = try updateMedia(action["media"])
            let current = label
            label += 1
            queue.sync {
                manager?.add(messageId: id, text: action["text"] as? String ?? "", media: media, entities: updateEntities(action["entities"]),
                    richText: updateRich(action["rich"]),
                    inlineStickers: (action["stickers"] as? [NSNumber] ?? []).reduce(into: [:]) { result, value in
                        let file = updateFile(value.int64Value)
                        result[file.fileId] = file
                    },
                    webpagePreviewAttribute: (action["leading"] as? Bool).map {
                        WebpagePreviewMessageAttribute(leadingPreview: $0, forceLargeMedia: nil, isManuallyAdded: false, isSafe: false)
                    },
                    invertMediaAttribute: (action["invert"] as? Bool) == true ? InvertMediaMessageAttribute() : nil,
                    disableUrlPreview: action["disableUrlPreview"] as? Bool ?? false,
                    completion: { result in append(["completion", current, updateResultName(result)] as [Any]) })
            }
        case "cancel":
            let id = try updateId(action["id"])
            queue.sync { manager?.cancel(messageId: id) }
        case "transform":
            queue.sync { manager?.transformOutgoingMessageMedia = { _, _, _, _ in .single(nil) } }
        case "emit":
            let index = (try updateRead(action["request"]) as NSNumber).intValue
            let subscriber = subscribers.with { $0[index] }
            let value: [Any] = try updateRead(action["value"])
            let kind: String = try updateRead(value[0])
            switch kind {
            case "progress": subscriber.putNext(.progress((try updateRead(value[1]) as NSNumber).floatValue))
            case "done": subscriber.putNext(.done(try updateRead(value[1])))
            case "error": subscriber.putError(try updateError(try updateRead(value[1])))
            case "completed": subscriber.putCompletion()
            default: throw CocoaError(.featureUnsupported)
            }
        case "release":
            queue.sync { manager = nil }
        default:
            throw CocoaError(.featureUnsupported)
        }
        drain()
    }
    queue.sync { manager = nil }
    drain()
    return log.with { $0 }
}

private func updateStoredMessage(_ id: MessageId, account: Account, host: OfflineAccountCase) throws -> Any {
    try host.first(account.postbox.transaction { transaction -> Any in
        guard let message = transaction.getMessage(id) else { return NSNull() }
        let entities = message.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap(\.entities)
        let ranges = entities.map { entity in
            [String(describing: entity.type), entity.range.lowerBound, entity.range.upperBound] as [Any]
        }
        return [message.text, ranges, message.stableVersion] as [Any]
    })
}

private func updateObserveEdit(_ action: UpdateFields, account: Account, network: ScriptedEngine, host: OfflineAccountCase) throws -> UpdateFields {
    let id = try updateId(action["id"])
    let text: String = try updateRead(action["text"])
    let gate = DispatchGroup()
    let reply: ScriptedEngine.Reply
    if let error = action["reply"] as? String {
        reply = .gatedError(gate, 400, error)
    } else {
        let bytes: [UInt8] = try updateRead(action["reply"])
        reply = .after(gate, delay: .milliseconds(0), Data(bytes))
    }

    let manager: PendingUpdateMessageManager = account.pendingUpdateMessageManager
    let events = Atomic<[Any]>(value: [])
    let values = manager.updatingMessageMedia.start(next: { value in
        _ = events.modify { $0 + [["values", updateDescribe(value)] as [Any]] }
    })
    defer { values.dispose() }
    let finished = Promise<Void>()
    let requestCount = network.payloads(updateEditMethod).count
    let before: Any
    do {
        gate.enter()
        defer { gate.leave() }
        network.enqueue(updateEditMethod, [reply])
        manager.add(messageId: id, text: text, media: .keep, entities: updateEntities(action["entities"]), richText: nil, inlineStickers: [:],
            disableUrlPreview: action["disableUrlPreview"] as? Bool ?? false, completion: { result in
                _ = events.modify { $0 + [["completion", updateResultName(result)] as [Any]] }
                finished.set(.single(()))
            })
        _ = try host.first(manager.updatingMessageMedia |> filter { !$0.isEmpty })
        before = try updateStoredMessage(id, account: account, host: host)
    }
    _ = try host.first(finished.get())
    let settled = try host.first(manager.updatingMessageMedia)
    let after = try updateStoredMessage(id, account: account, host: host)
    return ["events": events.with { $0 }, "before": before, "after": after, "settled": updateDescribe(settled),
        "payloads": network.payloads(updateEditMethod).dropFirst(requestCount).map { Array($0) }]
}

private func updateAccount(_ actions: [UpdateFields], replies: UpdateFields, host: OfflineAccountCase) throws -> UpdateFields {
    var result: UpdateFields = [:]
    try host.withAccount { account, network in
        try host.seedUsers([1301], in: account)
        for (method, values) in replies {
            network.enqueue(method, try (updateRead(values) as [Any]).map { .error(try updateRead($0)) })
        }
        let manager: PendingUpdateMessageManager = account.pendingUpdateMessageManager
        let calls = Atomic(value: 0)
        let errors = Atomic<[Any]>(value: [])
        let errorSubscription = manager.errors.start(next: { id, error in
            _ = errors.modify { $0 + [[id.id, updateErrorName(error)] as [Any]] }
        })
        defer { errorSubscription.dispose() }
        var trace: [Any] = []
        for action in actions {
            let op: String = try updateRead(action["op"])
            switch op {
            case "store":
                let id = try updateId(action["id"])
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: 7000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: account.peerId, text: "original", attributes: [], media: [])], location: .Random)
                })
            case "transform":
                manager.transformOutgoingMessageMedia = { _, _, _, _ in
                    _ = calls.modify { $0 + 1 }
                    return .single(nil)
                }
            case "add":
                let id = try updateId(action["id"])
                let text: String = try updateRead(action["text"])
                let media = try updateMedia(action["media"])
                if (action["completion"] as? Bool) == true {
                    let finished = Promise<String>()
                    manager.add(messageId: id, text: text, media: media, entities: nil, richText: nil, inlineStickers: [:],
                        completion: { value in finished.set(.single(updateResultName(value))) })
                    if (action["cancel"] as? Bool) == true {
                        manager.cancel(messageId: id)
                    }
                    trace.append(try host.first(finished.get()))
                } else {
                    manager.add(messageId: id, text: text, media: media, entities: nil, richText: nil, inlineStickers: [:])
                    _ = try host.first(manager.updatingMessageMedia |> filter { $0.isEmpty })
                    trace.append("settled")
                }
            case "observeEdit":
                trace.append(try updateObserveEdit(action, account: account, network: network, host: host))
            case "values":
                trace.append(updateDescribe(try host.first(manager.updatingMessageMedia)))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["errors"] = errors.with { $0 }
        result["calls"] = calls.with { $0 }
        result["requests"] = network.payloads(updateEditMethod).count
    }
    return result
}

func observeLinkedPendingSendUpdates(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if let actions = input["script"] as? [UpdateFields] {
        initializeAccountManagement()
        return try updateScript(actions)
    }
    return try updateAccount(try updateRead(input["account"]), replies: try updateRead(input["replies"]), host: host)
}
#endif
