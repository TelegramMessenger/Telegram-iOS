#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func requestNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func requestMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func requestPeer(_ value: Any, host: OfflineAccountCase) -> Peer {
    let id = PeerId(requestNumber(value))
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudChannel {
        return TelegramChannel(id: id, accessHash: .personal(raw + 200), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
    return host.fixtureUser(raw)
}

private func requestBold(_ value: Any?) -> [MessageTextEntity] {
    (value as? [[NSNumber]] ?? []).map { MessageTextEntity(range: $0[0].intValue ..< $0[1].intValue, type: .Bold) }
}

private func requestRanges(_ values: [MessageTextEntity]) -> [[Int]] {
    values.map { [$0.range.lowerBound, $0.range.upperBound] }
}

private func requestSummary(_ value: SummarizationMessageAttribute.Summary) -> [Any] {
    [value.text, requestRanges(value.entities)]
}

private func requestMessage(_ message: Message?) -> Any {
    guard let message else {
        return NSNull()
    }
    var summaries: [Any] = []
    for case let attribute as SummarizationMessageAttribute in message.attributes {
        summaries.append([attribute.fromLang, attribute.summary.map(requestSummary) as Any? ?? NSNull(), attribute.translated.sorted(by: { $0.key < $1.key }).map { [$0.key, requestSummary($0.value)] as [Any] }] as [Any])
    }
    var media: [Any] = []
    for item in message.media {
        if let todo = item as? TelegramMediaTodo {
            media.append(["todo", todo.text, todo.items.map { [$0.id, $0.text, requestRanges($0.entities)] as [Any] }, todo.completions.map { [Int64($0.id), Int64($0.date), $0.completedBy.toInt64()] }] as [Any])
        } else {
            media.append(["other"])
        }
    }
    return [message.text, message.attributes.count, summaries, media, message.forwardInfo?.author?.id.toInt64() as Any? ?? NSNull(), message.author?.id.toInt64() as Any? ?? NSNull()] as [Any]
}

private func requestOutcome<T, E>(_ host: OfflineAccountCase, _ signal: Signal<T, E>, completes: Bool, pending: inout [Disposable], _ describe: @escaping (T) -> Any) -> Any {
    let values = Atomic<[Any]>(value: [])
    let terminal = Atomic<Any?>(value: nil)
    let finished = completes ? host.expectation(description: "Signal finished") : nil
    finished?.assertForOverFulfill = false
    pending.append(signal.start(next: { value in
        let described = describe(value)
        let _ = values.modify { $0 + [described] }
    }, error: { error in
        let _ = terminal.swap("error \(error)")
        finished?.fulfill()
    }, completed: {
        let _ = terminal.swap("done")
        finished?.fulfill()
    }))
    if let finished {
        host.wait(for: [finished], timeout: 5.0)
    } else {
        usleep(400000)
    }
    return [values.with { $0 }, terminal.with { $0 } ?? "pending"] as [Any]
}

private func requestWidgetPost(_ fields: Fields) -> EngineLocalWidgetPost {
    let photos = (fields["photos"] as? [Fields] ?? []).map { photo in
        EngineLocalWidgetPost.Photo(png: Data((photo["png"] as! String).utf8), width: Int32(requestNumber(photo["width"])), height: Int32(requestNumber(photo["height"])))
    }
    let html = fields["html"] as! String
    let width = Int32(requestNumber(fields["width"]))
    let height = Int32(requestNumber(fields["height"]))
    let caption = fields["caption"] as! String
    if fields["plain"] as? Bool == true {
        return EngineLocalWidgetPost(html: html, width: width, height: height, caption: caption, photos: photos)
    }
    return EngineLocalWidgetPost(html: html, width: width, height: height, caption: caption, photos: photos, isCopy: true, canQuery: true, backgroundQuery: true, chatData: Data("chat".utf8), publicData: Data("public".utf8), captionAbove: true)
}

private func requestLocalMessage(_ account: Account, _ message: Message, first: Int32) -> Any {
    var media: Any = NSNull()
    if let widget = message.media.first as? TelegramMediaWidget {
        media = ["widget", widget.width, widget.height, Array(widget.payload), widget.isCopy, widget.canQuery, widget.backgroundQuery, widget.chatData.map { String(decoding: $0, as: UTF8.self) } as Any? ?? NSNull(), widget.publicData.map { String(decoding: $0, as: UTF8.self) } as Any? ?? NSNull()] as [Any]
    } else if let image = message.media.first as? TelegramMediaImage, let representation = image.representations.first {
        let stored = account.postbox.mediaBox.completedResourcePath(representation.resource).flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        media = ["image", image.imageId.namespace, representation.dimensions.width, representation.dimensions.height, representation.resource.size ?? -1, stored.map { String(decoding: $0, as: UTF8.self) } as Any? ?? NSNull()] as [Any]
    }
    return [message.id.namespace, message.timestamp - first, message.text, message.threadId as Any? ?? NSNull(), message.flags.contains(.Incoming), message.tags.rawValue, message.globalTags.rawValue, message.author?.id.toInt64() as Any? ?? NSNull(), message.attributes.map { $0 is InvertMediaMessageAttribute ? "invert" : "other" }, media] as [Any]
}

func observeLinkedMessagesMessageRequests(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: Fields = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Any] ?? []).map { requestPeer($0, host: host) }, update: { _, updated in updated })
            if let fields = input["sendAs"] as? [NSNumber] {
                transaction.updatePeerCachedData(peerIds: [PeerId(fields[0].int64Value)], update: { _, _ in
                    return CachedChannelData().withUpdatedSendAsPeerId(PeerId(fields[1].int64Value))
                })
            }
            for message in input["messages"] as? [Fields] ?? [] {
                let id = requestMessageId(message["id"])
                var attributes: [MessageAttribute] = []
                if let summary = message["summary"] as? Fields {
                    var translated: [String: SummarizationMessageAttribute.Summary] = [:]
                    for (language, text) in summary["translated"] as? [String: String] ?? [:] {
                        translated[language] = .init(text: text, entities: [])
                    }
                    attributes.append(SummarizationMessageAttribute(fromLang: summary["from"] as! String, summary: nil, translated: translated))
                }
                var media: [Media] = []
                if let todo = message["todo"] as? Fields {
                    media.append(TelegramMediaTodo(flags: [], text: todo["title"] as! String, textEntities: [], items: (todo["items"] as! [NSNumber]).map { TelegramMediaTodo.Item(text: "item \($0.int32Value)", entities: [], id: $0.int32Value) }, completions: (todo["completed"] as? [[NSNumber]] ?? []).map { TelegramMediaTodo.Completion(id: $0[0].int32Value, date: $0[1].int32Value, completedBy: PeerId($0[2].int64Value)) }))
                }
                if message["image"] as? Bool == true {
                    media.append(TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: Int64(id.id)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
                }
                let forward = (message["forwardedFrom"] as? NSNumber).map { StoreMessageForwardInfo(authorId: PeerId($0.int64Value), sourceId: nil, sourceMessageId: nil, date: 1, authorSignature: nil, psaType: nil, flags: []) }
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: id.peerId.namespace == Namespaces.Peer.CloudUser ? id.peerId : nil, text: message["text"] as? String ?? "", attributes: attributes, media: media)], location: .UpperHistoryBlock)
            }
            return true
        })
        let messages = TelegramEngine(account: account).messages
        var pending: [Disposable] = []
        defer {
            pending.forEach { $0.dispose() }
        }
        for action in input["actions"] as? [Fields] ?? [] {
            let completes = action["pending"] as? Bool != true
            switch action["do"] as! String {
            case "summarize":
                trace.append(requestOutcome(host, messages.summarizeMessage(messageId: requestMessageId(action["message"]), translateToLang: action["language"] as? String), completes: completes, pending: &pending, { _ in "value" }))
            case "complete":
                trace.append(requestOutcome(host, messages.requestUpdateTodoMessageItems(messageId: requestMessageId(action["message"]), completedIds: (action["completed"] as! [NSNumber]).map { $0.int32Value }, incompletedIds: (action["incompleted"] as! [NSNumber]).map { $0.int32Value }), completes: completes, pending: &pending, { _ in "value" }))
            case "append":
                let items = (action["items"] as! [Fields]).map { TelegramMediaTodo.Item(text: $0["text"] as! String, entities: requestBold($0["bold"]), id: Int32(requestNumber($0["id"]))) }
                trace.append(requestOutcome(host, messages.appendTodoMessageItems(messageId: requestMessageId(action["message"]), items: items), completes: completes, pending: &pending, { _ in "value" }))
            case "extended":
                trace.append(requestOutcome(host, messages.updateExtendedMedia(messageIds: (action["messages"] as! [Any]).map(requestMessageId)), completes: completes, pending: &pending, { _ in "value" }))
            case "delivered":
                trace.append(requestOutcome(host, _internal_reportMessageDelivery(postbox: account.postbox, network: account.network, messageIds: (action["messages"] as! [Any]).map(requestMessageId), fromPushNotification: action["push"] as? Bool == true), completes: completes, pending: &pending, { $0 }))
            case "stored":
                let ids = (action["messages"] as! [Any]).map(requestMessageId)
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    ids.map { requestMessage(transaction.getMessage($0)) }
                }))
            case "remember":
                let links = action["links"] as! [[Any]]
                trace.append(try host.first(account.postbox.transaction { transaction -> Int in
                    for link in links {
                        _internal_setNotificationRequestMessageId(transaction: transaction, requestIdentifier: link[0] as! String, messageId: requestMessageId(link[1]))
                    }
                    return links.count
                }))
            case "rememberMany":
                let count = requestNumber(action["count"])
                trace.append(try host.first(account.postbox.transaction { transaction -> Int64 in
                    for index in 0 ..< count {
                        _internal_setNotificationRequestMessageId(transaction: transaction, requestIdentifier: "bulk\(index)", messageId: MessageId(peerId: PeerId(10), namespace: 0, id: Int32(index)))
                    }
                    return count
                }))
            case "recall":
                let identifiers = action["identifiers"] as! [String]
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    identifiers.map { identifier -> Any in
                        _internal_getNotificationRequestMessageId(transaction: transaction, requestIdentifier: identifier).map { [$0.peerId.toInt64(), Int64($0.namespace), Int64($0.id)] } as Any? ?? NSNull() as Any
                    }
                }))
            case "widgets":
                let peerId = PeerId(requestNumber(action["peer"]))
                let posts = (action["posts"] as! [Fields]).map(requestWidgetPost)
                let count = try host.first(messages.debugInsertLocalWidgetMessages(peerId: peerId, posts: posts))
                let stored = try host.first(account.postbox.transaction { transaction -> [Any] in
                    var found: [Message] = []
                    transaction.withAllMessages(peerId: peerId, { message in
                        found.append(message)
                        return true
                    })
                    found.sort { $0.timestamp < $1.timestamp }
                    let first = found.first?.timestamp ?? 0
                    let included: Bool
                    if case .notIncluded = transaction.getPeerChatListInclusion(peerId) {
                        included = false
                    } else {
                        included = true
                    }
                    return [included, found.map { requestLocalMessage(account, $0, first: first) }]
                })
                trace.append([count, stored] as [Any])
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
