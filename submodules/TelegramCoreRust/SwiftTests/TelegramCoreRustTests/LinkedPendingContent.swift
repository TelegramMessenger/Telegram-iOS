#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PendingFields = [String: Any]

private func pendingId(_ raw: Any?) -> MessageId {
    let id = raw as! [Int64]
    return MessageId(peerId: PeerId(id[0]), namespace: Int32(id[1]), id: Int32(id[2]))
}

private func pendingBold(_ row: PendingFields) -> [MessageTextEntity] {
    (row["bold"] as! [[Int]]).map { MessageTextEntity(range: $0[0]..<$0[1], type: .Bold) }
}

private func pendingMedia(_ row: PendingFields) throws -> Media {
    func id() -> MediaId { MediaId(namespace: row["namespace"] as! Int32, id: row["id"] as! Int64) }
    switch row["kind"] as! String {
    case "screenshot": return TelegramMediaAction(action: .historyScreenshot)
    case "contact":
        return TelegramMediaContact(firstName: row["first"] as! String, lastName: row["last"] as! String,
            phoneNumber: row["phone"] as! String, peerId: nil, vCardData: nil)
    case "map":
        let venue = (row["venue"] as? PendingFields).map {
            MapVenue(title: $0["title"] as! String, address: $0["address"] as? String, provider: $0["provider"] as? String,
                id: $0["id"] as? String, type: $0["type"] as? String)
        }
        return TelegramMediaMap(latitude: row["lat"] as! Double, longitude: row["lon"] as! Double, heading: row["heading"] as? Int32,
            accuracyRadius: row["accuracy"] as? Double, venue: venue, liveBroadcastingTimeout: row["timeout"] as? Int32,
            liveProximityNotificationRadius: row["radius"] as? Int32)
    case "todo":
        return TelegramMediaTodo(flags: .init(rawValue: row["flags"] as! Int32), text: row["text"] as! String,
            textEntities: pendingBold(row), items: (row["items"] as! [PendingFields]).map {
                .init(text: $0["text"] as! String, entities: pendingBold($0), id: $0["id"] as! Int32)
            })
    case "widget":
        let width = row["width"] as! Int32
        let height = row["height"] as! Int32
        let payload: Data
        if let html = row["html"] as? String {
            guard let packed = TelegramMediaWidget(html: html, width: width, height: height) else { throw CocoaError(.fileWriteUnknown) }
            payload = packed.payload
        } else {
            payload = Data(row["payload"] as! [UInt8])
        }
        return TelegramMediaWidget(width: width, height: height, payload: payload,
            chatData: (row["chat"] as? String).map { Data($0.utf8) }, publicData: (row["public"] as? String).map { Data($0.utf8) })
    case "dice": return TelegramMediaDice(emoji: row["emoji"] as! String, tonAmount: row["amount"] as? Int64)
    case "story":
        return TelegramMediaStory(storyId: StoryId(peerId: PeerId(row["peer"] as! Int64), id: row["id"] as! Int32), isMention: row["mention"] as! Bool)
    case "web":
        let content = TelegramMediaWebpageLoadedContent(url: row["url"] as! String, displayUrl: row["display"] as! String,
            hash: row["hash"] as! Int32, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil,
            embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: false, imageIsVideoCover: false, image: nil,
            file: nil, story: nil, attributes: [], instantPage: nil)
        return TelegramMediaWebpage(webpageId: id(), content: .Loaded(content))
    case "image":
        let resource: TelegramMediaResource
        var reference: TelegramMediaImageReference?
        if let cloud = row["cloud"] as? Int64 {
            let hash = row["hash"] as! Int64
            let data = Data(row["reference"] as! [UInt8])
            resource = CloudPhotoSizeMediaResource(datacenterId: row["dc"] as! Int32, photoId: cloud, accessHash: hash,
                sizeSpec: row["spec"] as! String, size: row["size"] as? Int64, fileReference: data)
            reference = .cloud(imageId: cloud, accessHash: hash, fileReference: data)
        } else {
            resource = LocalFileMediaResource(fileId: row["resource"] as! Int64)
        }
        let dimensions = PixelDimensions(width: row["width"] as! Int32, height: row["height"] as! Int32)
        let rep = TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
        return TelegramMediaImage(imageId: id(), representations: [rep], immediateThumbnailData: nil, reference: reference, partialReference: nil, flags: [])
    case "file":
        let resource: TelegramMediaResource
        if let cloud = row["cloud"] as? Int64 {
            resource = CloudDocumentMediaResource(datacenterId: row["dc"] as! Int, fileId: cloud, accessHash: row["hash"] as! Int64,
                size: row["size"] as? Int64, fileReference: Data(row["reference"] as! [UInt8]), fileName: nil)
        } else {
            resource = LocalFileMediaResource(fileId: row["resource"] as! Int64)
        }
        var attributes: [TelegramMediaFileAttribute] = []
        if let name = row["name"] as? String { attributes.append(.FileName(fileName: name)) }
        if let pack = row["pack"] as? [Int64] {
            attributes.append(.Sticker(displayText: row["display"] as! String, packReference: .id(id: pack[0], accessHash: pack[1]), maskData: nil))
        }
        return TelegramMediaFile(fileId: id(), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: row["mime"] as! String, size: row["size"] as? Int64, attributes: attributes, alternativeRepresentations: [])
    case "paid":
        return TelegramMediaPaidContent(amount: row["amount"] as! Int64,
            extendedMedia: try (row["children"] as! [PendingFields]).map { .full(media: try pendingMedia($0)) })
    case "poll":
        let options = try (row["options"] as! [PendingFields]).map { item in
            TelegramMediaPollOption(text: item["text"] as! String, entities: pendingBold(item), opaqueIdentifier: Data(item["bytes"] as! [UInt8]),
                media: try (item["media"] as? PendingFields).map(pendingMedia), date: nil, addedBy: nil)
        }
        let solution = try (row["solution"] as? PendingFields).map { item in
            TelegramMediaPollResults.Solution(text: item["text"] as! String, entities: pendingBold(item),
                media: try (item["media"] as? PendingFields).map(pendingMedia))
        }
        let results = TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: solution, hasUnseenVotes: nil, canViewStats: false)
        let multiple = row["multiple"] as! Bool
        return TelegramMediaPoll(pollId: id(), publicity: .init(rawValue: row["publicity"] as! Int32)!,
            kind: (row["quiz"] as! Bool) ? .quiz(multipleAnswers: multiple) : .poll(multipleAnswers: multiple),
            text: row["text"] as! String, textEntities: pendingBold(row), options: options,
            correctAnswers: (row["answers"] as? [[UInt8]])?.map { Data($0) }, results: results, isClosed: row["closed"] as! Bool,
            deadlineTimeout: row["timeout"] as? Int32, deadlineDate: row["date"] as? Int32, pollHash: row["hash"] as! Int64,
            openAnswers: row["open"] as! Bool, revotingDisabled: row["noRevote"] as! Bool, shuffleAnswers: row["shuffle"] as! Bool,
            hideResultsUntilClose: row["hide"] as! Bool, attachedMedia: try (row["attached"] as? PendingFields).map(pendingMedia),
            restrictToSubscribers: row["subscribers"] as! Bool, countries: row["countries"] as! [String])
    default: throw CocoaError(.featureUnsupported)
    }
}

private func pendingEvent(_ event: PendingMessageUploadedContentResult) -> [Any] {
    switch event {
    case let .progress(value): return ["progress", value.progress, value.mediaProgress.count, String(describing: value.phase)]
    case let .content(result):
        let body: [Any]
        switch result.content {
        case .messageScreenshot: body = ["screenshot"]
        case let .text(text): body = ["text", text]
        case let .media(_, text): body = ["media", text]
        case let .forward(value):
            body = ["forward", value.messageId.peerId.toInt64(), value.messageId.namespace, value.messageId.id]
        case let .chatContextResult(value): body = ["bot", value.queryId, value.id, value.hideVia, value.webpageUrl as Any]
        case .richMessage: body = ["rich"]
        case .secretMedia: body = ["secret"]
        }
        return [body, result.reuploadInfo != nil, result.cacheReferenceKey != nil]
    }
}

private func pendingPrepare(_ row: PendingFields, account: Account, host: OfflineAccountCase, calls: Atomic<Int>) throws -> [Any] {
    let id = row["message"].map { pendingId($0) }
    var media = try (row["media"] as! [PendingFields]).map(pendingMedia)
    var attributes: [MessageAttribute] = []
    if row["stored"] as! Bool {
        let stored = try host.first(account.postbox.transaction { $0.getMessage(id!) })
        media = stored?.media ?? []
        attributes = stored?.attributes ?? []
    }
    for item in row["attributes"] as! [PendingFields] {
        switch item["kind"] as! String {
        case "forward": attributes.append(ForwardSourceInfoAttribute(messageId: pendingId(item["id"])))
        case "bot":
            attributes.append(OutgoingChatContextResultMessageAttribute(queryId: item["query"] as! Int64, id: item["id"] as! String,
                hideVia: item["hide"] as! Bool, webpageUrl: item["url"] as? String))
        case "ttl": attributes.append(AutoclearTimeoutMessageAttribute(timeout: item["seconds"] as! Int32, countdownBeginTime: nil))
        case "spoiler": attributes.append(MediaSpoilerMessageAttribute())
        default: throw CocoaError(.featureUnsupported)
        }
    }
    var transform: TransformOutgoingMessageMedia?
    if let replacement = row["transform"] as? PendingFields {
        let value = try pendingMedia(replacement)
        transform = { _, _, _, _ in
            _ = calls.modify { $0 + 1 }
            return .single(.standalone(media: value))
        }
    }
    let prepared = messageContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox,
        auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: transform, messageMediaPreuploadManager: account.messageMediaPreuploadManager,
        revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: row["force"] as! Bool, isGrouped: row["grouped"] as! Bool,
        passFetchProgress: row["progress"] as! Bool, forceNoBigParts: row["small"] as! Bool, peerId: PeerId(row["peer"] as! Int64),
        messageId: id, attributes: attributes, text: row["text"] as! String, media: media)
    let type = String(describing: prepared.type)
    switch prepared {
    case let .immediate(value, _): return ["immediate", type, [pendingEvent(value)]]
    case let .signal(signal, _):
        let events = Atomic<[[Any]]>(value: [])
        let success = try host.terminal(signal |> beforeNext { value in _ = events.modify { $0 + [pendingEvent(value)] } })
        return ["signal", type, success, events.with { $0 }]
    }
}

private func pendingRich(_ row: PendingFields) throws -> RichTextMessageAttribute {
    let media = try (row["media"] as! [PendingFields]).map(pendingMedia)
    let blocks = try (row["blocks"] as! [PendingFields]).map { block -> InstantPageBlock in
        let caption = InstantPageCaption(text: .empty, credit: .empty)
        switch block["kind"] as! String {
        case "plain": return .paragraph(.plain(block["text"] as! String))
        case "mention": return .paragraph(.textMentionName(text: .plain(block["text"] as! String), peerId: block["peer"] as! Int64))
        case "image":
            return .image(id: media[block["index"] as! Int].id!, caption: caption, url: nil, webpageId: nil, spoiler: block["spoiler"] as! Bool)
        case "video":
            return .video(id: media[block["index"] as! Int].id!, caption: caption, autoplay: block["autoplay"] as! Bool,
                loop: block["loop"] as! Bool, spoiler: block["spoiler"] as! Bool)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let page = InstantPage(blocks: blocks, rawMedia: Dictionary(uniqueKeysWithValues: media.map { ($0.id!, $0) }),
        isComplete: row["complete"] as! Bool, rtl: row["rtl"] as! Bool, url: row["url"] as! String, views: row["views"] as? Int32)
    return RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
}

func observeLinkedPendingContent(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: PendingFields = [:]
    try host.withAccount { account, network in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let scripts = input["replies"] as! [String: [Any]]
        for (method, replies) in scripts {
            network.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        if let route = input["route"] as? PendingFields {
            let offset = route["offset"] as! Int
            let size = route["size"] as! Int
            let replies = Dictionary(uniqueKeysWithValues: (route["cases"] as! [PendingFields]).map {
                (Data($0["key"] as! [UInt8]), Data($0["bytes"] as! [UInt8]))
            })
            network.route(route["method"] as! String) { request in
                let key = Data(request.dropFirst(offset).prefix(size))
                if let data = replies[key] { return .value(data) }
                return .error(route["fallback"] as! String)
            }
        }
        let calls = Atomic(value: 0)
        var trace: [Any] = []
        for row in input["actions"] as! [PendingFields] {
            switch row["op"] as! String {
            case "prepare": trace.append(try pendingPrepare(row, account: account, host: host, calls: calls))
            case "send":
                let entries = try (row["media"] as! [PendingFields]).map { item in
                    StandaloneSendEnqueueMessage(content: .arbitraryMedia(media: .standalone(media: try pendingMedia(item)),
                        text: .init(string: row["text"] as! String, entities: [])), replyToMessageId: nil)
                }
                let signal = standaloneSendEnqueueMessages(accountPeerId: account.peerId, postbox: account.postbox, network: account.network,
                    stateManager: account.stateManager, auxiliaryMethods: account.auxiliaryMethods, peerId: PeerId(row["peer"] as! Int64),
                    threadId: row["thread"] as? Int64, messages: entries)
                let events = Atomic<[Any]>(value: [])
                let success = try host.terminal(signal |> beforeNext { event in
                    switch event {
                    case .done: _ = events.modify { $0 + ["done"] }
                    case let .progress(value): _ = events.modify { $0 + [value] }
                    }
                })
                trace.append([success, events.with { $0 }] as [Any])
            case "resource":
                let resource = LocalFileMediaResource(fileId: row["id"] as! Int64)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data(row["bytes"] as! [UInt8]), synchronous: true)
            case "store":
                let message = StoreMessage(id: pendingId(row["message"]), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                    threadId: nil, timestamp: row["date"] as! Int32, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                    authorId: PeerId(row["author"] as! Int64), text: row["text"] as! String, attributes: [],
                    media: try (row["media"] as! [PendingFields]).map(pendingMedia))
                _ = try host.first(account.postbox.transaction { tx in _ = tx.addMessages([message], location: .Random) })
            case "edit":
                let signal = TelegramEngine(account: account).messages.requestEditMessage(messageId: pendingId(row["message"]),
                    text: row["text"] as! String, media: .keep, entities: nil, richText: try pendingRich(row), inlineStickers: [:])
                let events = Atomic<[Any]>(value: [])
                let success = try host.terminal(signal |> beforeNext { event in
                    switch event {
                    case let .done(value): _ = events.modify { $0 + [value] }
                    case let .progress(value): _ = events.modify { $0 + [value] }
                    }
                })
                trace.append([success, events.with { $0 }] as [Any])
            case "read":
                let stored = try host.first(account.postbox.transaction { $0.getMessage(pendingId(row["message"])) })
                let image = stored?.media.first as? TelegramMediaImage
                let flags = stored?.attributes.compactMap { ($0 as? OutgoingMessageInfoAttribute)?.flags.rawValue }
                trace.append([stored?.text as Any, image?.representations.map { [$0.dimensions.width, $0.dimensions.height] } as Any,
                    flags as Any, calls.with { $0 }] as [Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, network.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
