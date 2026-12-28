#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Z5EqFields = [String: Any]

private func z5EqInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func z5EqInt32(_ value: Any?) -> Int32 {
    (value as! NSNumber).int32Value
}

private func z5EqBytes(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func z5EqWait(_ condition: () -> Bool) throws {
    let deadline = Date(timeIntervalSinceNow: 25.0)
    while !condition() {
        if Date() > deadline { throw CocoaError(.executableRuntimeMismatch) }
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private func z5EqCloudPhoto(_ id: Int64) -> TelegramMediaImage {
    let ref = Data([1, 2, 3])
    let resource = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m", size: 3, fileReference: ref)
    let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [rep], immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id + 500, fileReference: ref), partialReference: nil, flags: [])
}

private func z5EqDescribeButtons(_ markup: ReplyMarkupMessageAttribute?) -> Any {
    guard let markup else { return NSNull() }
    return markup.rows.map { row in
        row.buttons.map { button -> [Any] in
            switch button.action {
            case let .url(url):
                return ["url", button.title, url]
            case let .urlAuth(url, buttonId):
                return ["urlAuth", button.title, url, buttonId]
            case let .switchInline(samePeer, query, _):
                return ["switchInline", button.title, samePeer, query]
            default:
                return ["other", button.title]
            }
        }
    }
}

private func z5EqForwardScenario(_ input: Z5EqFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let peerA = PeerId(z5EqInt(input["peerA"]))
    let peerB = PeerId(z5EqInt(input["peerB"]))
    let msgA = MessageId(peerId: peerA, namespace: Namespaces.Message.Cloud, id: 10)
    let msgB = MessageId(peerId: peerA, namespace: Namespaces.Message.Cloud, id: 11)
    let msgC = MessageId(peerId: peerA, namespace: Namespaces.Message.Cloud, id: 12)
    let keepMarkup = ReplyMarkupMessageAttribute(rows: [
        ReplyMarkupRow(buttons: [
            ReplyMarkupButton(title: "Link", titleWhenForwarded: nil, action: .url("https://t.me"), style: nil),
            ReplyMarkupButton(title: "Auth", titleWhenForwarded: nil, action: .urlAuth(url: "https://auth.t.me", buttonId: 7), style: nil),
            ReplyMarkupButton(title: "Orig", titleWhenForwarded: "Fwd", action: .switchInline(samePeer: true, query: "q", peerTypes: []), style: nil)
        ])
    ], flags: [], placeholder: nil)
    let dropMarkup = ReplyMarkupMessageAttribute(rows: [
        ReplyMarkupRow(buttons: [
            ReplyMarkupButton(title: "Link", titleWhenForwarded: nil, action: .url("https://t.me"), style: nil),
            ReplyMarkupButton(title: "Cb", titleWhenForwarded: nil, action: .callback(requiresPassword: false, data: MemoryBuffer(data: Data([1]))), style: nil)
        ])
    ], flags: [], placeholder: nil)
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        _ = transaction.addMessages([
            StoreMessage(id: msgA, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerA, text: "keep", attributes: [InlineBotMessageAttribute(peerId: peerB, title: "bot"), keepMarkup], media: []),
            StoreMessage(id: msgB, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1001, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerA, text: "drop", attributes: [dropMarkup], media: []),
            StoreMessage(id: msgC, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1002, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerA, text: "sched", attributes: [], media: [])
        ], location: .Random)
    })
    let sameIds = try host.first(enqueueMessages(account: account, peerId: peerA, messages: [.forward(source: msgA, threadId: nil, grouping: .none, attributes: [], correlationId: nil)]))
    let otherIds = try host.first(enqueueMessages(account: account, peerId: peerB, messages: [.forward(source: msgA, threadId: nil, grouping: .none, attributes: [], correlationId: nil)]))
    let droppedIds = try host.first(enqueueMessages(account: account, peerId: peerB, messages: [.forward(source: msgB, threadId: nil, grouping: .none, attributes: [], correlationId: nil)]))
    let schedIds = try host.first(enqueueMessages(account: account, peerId: peerB, messages: [.forward(source: msgC, threadId: nil, grouping: .none, attributes: [OutgoingScheduleInfoMessageAttribute(scheduleTime: 9000, repeatPeriod: nil)], correlationId: nil)]))
    return try host.first(account.postbox.transaction { transaction -> Z5EqFields in
        func inspect(_ id: MessageId?) -> Z5EqFields {
            guard let id, let msg = transaction.getMessage(id) else { return ["found": false] }
            let markup = msg.attributes.compactMap { $0 as? ReplyMarkupMessageAttribute }.first
            return ["found": true, "ns": msg.id.namespace, "text": msg.text, "buttons": z5EqDescribeButtons(markup)]
        }
        return [
            "same": inspect(sameIds.first ?? nil),
            "other": inspect(otherIds.first ?? nil),
            "dropped": inspect(droppedIds.first ?? nil),
            "scheduled": inspect(schedIds.first ?? nil)
        ]
    })
}

private func z5EqUpdateManagerScenario() -> Z5EqFields {
    let queue = Queue()
    let messageId = MessageId(peerId: PeerId(1501), namespace: Namespaces.Message.Cloud, id: 5)
    let results = Atomic<[String]>(value: [])
    let errors = Atomic<Int>(value: 0)
    var impl: PendingUpdateMessageManagerImpl?
    let mode = Atomic<String>(value: "progress")
    let emitted = DispatchSemaphore(value: 0)
    queue.sync {
        let manager = PendingUpdateMessageManagerImpl(queue: queue, makeRequest: { _, _ in
            let currentMode = mode.with { $0 }
            return Signal { subscriber in
                DispatchQueue.global().async {
                    if currentMode == "progress" {
                        subscriber.putNext(.progress(0.5))
                    } else {
                        subscriber.putError(.generic)
                    }
                    emitted.signal()
                }
                return EmptyDisposable
            }
        })
        impl = manager
        _ = manager.errors.start(next: { _ in _ = errors.modify { $0 + 1 } })
        manager.add(messageId: messageId, text: "a", media: .keep, entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, invertMediaAttribute: nil, disableUrlPreview: false, completion: { r in
            _ = results.modify { $0 + [String(describing: r)] }
        })
        emitted.wait()
        manager.cancel(messageId: messageId)
    }
    queue.sync {}
    _ = mode.swap("error")
    queue.sync {
        impl?.add(messageId: messageId, text: "b", media: .keep, entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, invertMediaAttribute: nil, disableUrlPreview: false, completion: { r in
            _ = results.modify { $0 + [String(describing: r)] }
        })
        emitted.wait()
        impl?.cancel(messageId: messageId)
    }
    queue.sync {}
    queue.sync { impl = nil }
    return ["results": results.with { $0 }, "errors": errors.with { $0 }]
}

private func z5EqPeerMediaScenario(_ input: Z5EqFields, account: Account, host: OfflineAccountCase) throws -> Z5EqFields {
    let item1 = PeerMediaUploadingItem(content: .wallpaper(wallpaper: .color(1), forBoth: false), messageId: MessageId(peerId: PeerId(1501), namespace: 1, id: 1), progress: 0.0)
    let item2 = PeerMediaUploadingItem(content: .wallpaper(wallpaper: .color(1), forBoth: false), messageId: MessageId(peerId: PeerId(1501), namespace: 1, id: 2), progress: 0.0)
    let item3 = PeerMediaUploadingItem(content: .wallpaper(wallpaper: .color(1), forBoth: false), messageId: MessageId(peerId: PeerId(1501), namespace: 1, id: 1), progress: 0.0)
    let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(77))
    var localManager: PendingPeerMediaUploadManager? = PendingPeerMediaUploadManager(postbox: account.postbox, network: account.network, stateManager: account.stateManager, accountPeerId: account.peerId)
    let seen = Atomic<Bool>(value: false)
    let sub = localManager!.uploadingPeerMedia.start(next: { value in
        if value[secretId]?.messageId != nil {
            _ = seen.swap(true)
        }
    })
    localManager!.add(peerId: secretId, content: .wallpaper(wallpaper: .color(0x112233), forBoth: false))
    try z5EqWait { seen.with { $0 } }
    sub.dispose()
    localManager = nil
    return ["eqDiffId": item1 == item2, "eqSame": item1 == item3, "secretSeen": seen.with { $0 }]
}

private func z5EqEditScenario(_ input: Z5EqFields, account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Z5EqFields {
    let peerId = PeerId(z5EqInt(input["peer"]))
    let msgImg = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 20)
    let msgMapSched = MessageId(peerId: peerId, namespace: Namespaces.Message.ScheduledCloud, id: 21)
    let msgAction = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 22)
    let msgWelcome = MessageId(peerId: peerId, namespace: Namespaces.Message.WelcomeMessageCloud, id: 23)
    let msgRich = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 24)
    let photo = z5EqCloudPhoto(601)
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        _ = transaction.addMessages([
            StoreMessage(id: msgImg, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "img", attributes: [], media: [photo]),
            StoreMessage(id: msgMapSched, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 8000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "map", attributes: [], media: [TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil)]),
            StoreMessage(id: msgAction, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1002, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "act", attributes: [], media: []),
            StoreMessage(id: msgWelcome, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1003, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "wel", attributes: [], media: []),
            StoreMessage(id: msgRich, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1004, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "old", attributes: [], media: [])
        ], location: .Random)
    })
    func runEdit(_ signal: Signal<RequestEditMessageResult, RequestEditMessageError>) throws -> Z5EqFields {
        let vals = Atomic<[String]>(value: [])
        let err = Atomic<String?>(value: nil)
        let ok = try host.terminal(signal |> beforeNext { v in
            switch v {
            case let .progress(p): _ = vals.modify { $0 + ["p:\(Int((p * 100).rounded()))"] }
            case let .done(applied): _ = vals.modify { $0 + ["done:\(applied)"] }
            }
        } |> mapError { e -> RequestEditMessageError in
            _ = err.swap(String(describing: e))
            return e
        })
        return ["ok": ok, "vals": vals.with { $0 }, "err": err.with { $0 } ?? NSNull()]
    }
    let rImg = try runEdit(requestEditMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, mediaReferenceRevalidationContext: account.mediaReferenceRevalidationContext, messageId: msgImg, text: "", media: .keep, entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, disableUrlPreview: false, scheduleInfoAttribute: nil, invertMediaAttribute: nil))
    let rSched = try runEdit(requestEditMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, mediaReferenceRevalidationContext: account.mediaReferenceRevalidationContext, messageId: msgMapSched, text: "", media: .keep, entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, disableUrlPreview: false, scheduleInfoAttribute: OutgoingScheduleInfoMessageAttribute(scheduleTime: 8500, repeatPeriod: nil), invertMediaAttribute: nil))
    let rAct = try runEdit(requestEditMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, mediaReferenceRevalidationContext: account.mediaReferenceRevalidationContext, messageId: msgAction, text: "act2", media: .update(.standalone(media: TelegramMediaAction(action: .historyScreenshot))), entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: WebpagePreviewMessageAttribute(leadingPreview: true, forceLargeMedia: nil, isManuallyAdded: false, isSafe: true), disableUrlPreview: false, scheduleInfoAttribute: nil, invertMediaAttribute: InvertMediaMessageAttribute()))
    let rWel = try runEdit(requestEditMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, mediaReferenceRevalidationContext: account.mediaReferenceRevalidationContext, messageId: msgWelcome, text: "wel2", media: .update(.standalone(media: photo)), entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, disableUrlPreview: false, scheduleInfoAttribute: nil, invertMediaAttribute: nil))
    let richAttr = RichTextMessageAttribute(instantPage: InstantPage(blocks: [.paragraph(.plain("hi"))], media: [:], isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)
    let rRich = try runEdit(requestEditMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, mediaReferenceRevalidationContext: account.mediaReferenceRevalidationContext, messageId: msgRich, text: "hi", media: .keep, entities: nil, richText: richAttr, inlineStickers: [:], webpagePreviewAttribute: nil, disableUrlPreview: false, scheduleInfoAttribute: nil, invertMediaAttribute: nil))
    return [
        "img": rImg,
        "sched": rSched,
        "act": rAct,
        "wel": rWel,
        "rich": rRich,
        "editCount": engine.payloads("messages.editMessage").count,
        "ephemeralCount": engine.payloads("ephemeral.editMessage").count,
        "ephemeralPayload": engine.payloads("ephemeral.editMessage").map { Array($0) }
    ]
}

func observeLinkedZ5EnqueueEdit(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let op = input["op"] as! String
    if op == "updateManager" {
        return z5EqUpdateManagerScenario()
    }
    var out: Any = NSNull()
    try host.withAccount { account, engine in
        try host.seedUsers((input["users"] as? [NSNumber] ?? []).map { $0.int64Value }, in: account)
        for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, values.map { value in
                if let message = value as? String { return .error(message) }
                return .value(z5EqBytes(value))
            })
        }
        switch op {
        case "forward":
            out = try z5EqForwardScenario(input, account: account, host: host)
        case "peerMedia":
            out = try z5EqPeerMediaScenario(input, account: account, host: host)
        case "edit":
            out = try z5EqEditScenario(input, account: account, engine: engine, host: host)
        default:
            out = NSNull()
        }
    }
    return out
}
#endif
