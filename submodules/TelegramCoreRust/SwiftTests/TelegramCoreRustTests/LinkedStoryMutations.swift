#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias StoryMutationFields = [String: Any]

private func storyMutationOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func storyMutationPeer(_ input: StoryMutationFields) -> PeerId {
    PeerId(input["peer"] as! Int64)
}

private func storyMutationStoryId(_ input: StoryMutationFields) -> StoryId {
    StoryId(peerId: storyMutationPeer(input), id: input["id"] as! Int32)
}

private func storyMutationMessageId(_ input: StoryMutationFields) -> MessageId {
    MessageId(peerId: storyMutationPeer(input), namespace: input["namespace"] as! Int32, id: input["id"] as! Int32)
}

private func storyMutationDimensions(_ input: [Int32]) -> PixelDimensions {
    PixelDimensions(width: input[0], height: input[1])
}

private func storyMutationMedia(_ input: StoryMutationFields) throws -> Media {
    switch input["kind"] as! String {
    case "unsupported":
        return TelegramMediaUnsupported()
    case "file":
        let id = input["id"] as! Int64
        let name = input["name"] as! String
        let size = input["size"] as! Int64
        let resource = CloudDocumentMediaResource(datacenterId: input["dc"] as! Int, fileId: id,
            accessHash: input["hash"] as! Int64, size: size,
            fileReference: (input["reference"] as? [UInt8]).map { Data($0) }, fileName: name)
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: input["mime"] as! String, size: size, attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    case "photo":
        let representations = (input["representations"] as! [StoryMutationFields]).map { row in
            let resource = CloudPhotoSizeMediaResource(datacenterId: row["dc"] as! Int32, photoId: row["id"] as! Int64,
                accessHash: row["hash"] as! Int64, sizeSpec: row["spec"] as! String,
                size: row["size"] as! Int64, fileReference: Data(row["reference"] as! [UInt8]))
            return TelegramMediaImageRepresentation(dimensions: storyMutationDimensions(row["dimensions"] as! [Int32]),
                resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        }
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: input["id"] as! Int64),
            representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func storyMutationCoordinates(_ input: StoryMutationFields) -> MediaArea.Coordinates {
    MediaArea.Coordinates(x: input["x"] as! Double, y: input["y"] as! Double, width: input["width"] as! Double,
        height: input["height"] as! Double, rotation: input["rotation"] as! Double, cornerRadius: input["radius"] as? Double)
}

private func storyMutationArea(_ input: StoryMutationFields) throws -> MediaArea {
    let coordinates = storyMutationCoordinates(input["coordinates"] as! StoryMutationFields)
    switch input["kind"] as! String {
    case "link": return .link(coordinates: coordinates, url: input["url"] as! String)
    case "channelMessage": return .channelMessage(coordinates: coordinates, messageId: storyMutationMessageId(input))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func storyMutationEntities(_ rows: [StoryMutationFields]) throws -> [MessageTextEntity] {
    try rows.map { row in
        let values = row["range"] as! [Int]
        let type: MessageTextEntityType
        switch row["kind"] as! String {
        case "bold": type = .Bold
        case "italic": type = .Italic
        default: throw CocoaError(.featureUnsupported)
        }
        return MessageTextEntity(range: values[0]..<values[1], type: type)
    }
}

private func storyMutationPrivacy(_ input: StoryMutationFields) -> EngineStoryPrivacy {
    EngineStoryPrivacy(base: .init(rawValue: input["base"] as! Int32)!,
        additionallyIncludePeers: (input["peers"] as! [Int64]).map(PeerId.init))
}

private func storyMutationTarget(_ input: StoryMutationFields) throws -> Stories.PendingTarget {
    switch input["kind"] as! String {
    case "self": return .myStories
    case "peer": return .peer(storyMutationPeer(input))
    case "bot": return .botPreview(id: storyMutationPeer(input), language: input["language"] as? String)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func storyMutationTargetValue(_ target: Stories.PendingTarget) -> [Any] {
    switch target {
    case .myStories: return ["self"]
    case let .peer(id): return ["peer", id.toInt64()]
    case let .botPreview(id, language): return ["bot", id.toInt64(), storyMutationOptional(language)]
    }
}

private func storyMutationFileValue(_ file: TelegramMediaFile) -> [Any] {
    let resource: [Any]
    if let cloud = file.resource as? CloudDocumentMediaResource {
        resource = ["cloud", cloud.fileId, cloud.accessHash, storyMutationOptional(cloud.fileReference.map { Array($0) })]
    } else if let local = file.resource as? LocalFileMediaResource {
        resource = ["local", local.fileId]
    } else {
        resource = [file.resource.id.stringRepresentation]
    }
    let video = file.attributes.compactMap { attribute -> [Any]? in
        guard case let .Video(duration, dimensions, flags, preload, cover, codec, displayMetadata) = attribute else { return nil }
        return [duration, dimensions.width, dimensions.height, flags.contains(.supportsStreaming), storyMutationOptional(preload),
            storyMutationOptional(cover), storyMutationOptional(codec), displayMetadata != nil]
    }
    return ["file", file.fileId.namespace, resource, file.mimeType, file.previewRepresentations.count, video]
}

private func storyMutationPendingValue(_ item: Stories.PendingItem) throws -> StoryMutationFields {
    let media: Any
    if let image = item.media as? TelegramMediaImage {
        media = ["image", image.imageId.namespace, image.representations.map {
            [$0.dimensions.width, $0.dimensions.height, $0.resource is LocalFileMediaResource] as [Any]
        }] as [Any]
    } else if let file = item.media as? TelegramMediaFile {
        media = storyMutationFileValue(file)
    } else {
        media = NSNull()
    }
    let areas = try JSONSerialization.jsonObject(with: JSONEncoder().encode(item.mediaAreas))
    return [
        "id": item.stableId, "random": item.randomId, "target": storyMutationTargetValue(item.target), "media": media,
        "text": item.text, "areas": areas, "entities": item.entities.map { [$0.range.lowerBound, $0.range.upperBound, String(describing: $0.type)] as [Any] },
        "stickers": item.embeddedStickers.map { $0.fileId.id }, "pin": item.pin,
        "privacy": [item.privacy.base.rawValue, item.privacy.additionallyIncludePeers.map { $0.toInt64() }] as [Any],
        "protected": item.isForwardingDisabled, "period": item.period, "folders": item.folders, "music": storyMutationOptional(item.music?.fileId.id),
        "forward": storyMutationOptional(item.forwardInfo.map { [$0.peerId.toInt64(), $0.storyId, $0.isModified] as [Any] }),
        "upload": storyMutationOptional(item.uploadInfo.map { [$0.groupingId, $0.index, $0.total] })
    ]
}

private func storyMutationReaction(_ input: StoryMutationFields?) throws -> MessageReaction.Reaction? {
    guard let input else { return nil }
    switch input["kind"] as! String {
    case "builtin": return .builtin(input["value"] as! String)
    case "custom": return .custom(input["id"] as! Int64)
    case "stars": return .stars
    default: throw CocoaError(.featureUnsupported)
    }
}

private func storyMutationReactionValue(_ reaction: MessageReaction.Reaction?) -> Any {
    switch reaction {
    case let .builtin(text)?: return ["builtin", text]
    case let .custom(id)?: return ["custom", id] as [Any]
    case .stars?: return ["stars"]
    case nil: return NSNull()
    }
}

private func storyMutationStory(_ input: StoryMutationFields) throws -> Stories.Item {
    let flags = Set(input["flags"] as! [String])
    let reaction = try storyMutationReaction(input["reaction"] as? StoryMutationFields)
    let item = EngineStoryItem(id: input["id"] as! Int32, timestamp: input["timestamp"] as! Int32,
        expirationTimestamp: input["expiration"] as! Int32, media: .unsupported(TelegramMediaUnsupported()),
        alternativeMediaList: [], mediaAreas: [], text: input["text"] as! String, entities: [], views: nil, privacy: nil,
        isPinned: flags.contains("pinned"), isExpired: false, isPublic: flags.contains("public"), isPending: false,
        isCloseFriends: flags.contains("closeFriends"), isContacts: false, isSelectedContacts: false,
        isForwardingDisabled: flags.contains("protected"), isEdited: false, isMy: flags.contains("my"),
        myReaction: reaction, forwardInfo: nil, music: nil, author: nil, folderIds: input["folders"] as? [Int64]).asStoryItem()
    let views = try (input["views"] as? StoryMutationFields).map { view in
        let reactions = try (view["reactions"] as! [StoryMutationFields]).map {
            guard let value = try storyMutationReaction($0) else { throw CocoaError(.coderValueNotFound) }
            return MessageReaction(value: value, count: $0["count"] as! Int32, chosenOrder: $0["chosen"] as? Int)
        }
        return Stories.Item.Views(seenCount: view["seen"] as! Int, reactedCount: view["reacted"] as! Int,
            forwardCount: view["forwards"] as! Int, seenPeerIds: (view["peers"] as! [Int64]).map(PeerId.init),
            reactions: reactions, hasList: view["hasList"] as! Bool)
    }
    return _internal_storyWithReaction(item, isChannel: storyMutationPeer(input).namespace == Namespaces.Peer.CloudChannel,
        reaction: reaction, views: .some(views))
}

private func storyMutationStoryValue(_ entry: CodableEntry?) -> Any {
    guard case let .item(item)? = entry?.get(Stories.StoredItem.self) else { return NSNull() }
    let views = item.views.map { view in
        [view.seenCount, view.reactedCount, view.forwardCount, view.seenPeerIds.map { $0.toInt64() }, view.hasList,
         view.reactions.map { [storyMutationReactionValue($0.value), $0.count, storyMutationOptional($0.chosenOrder)] as [Any] }] as [Any]
    }
    return [item.id, item.timestamp, item.expirationTimestamp, item.text, item.isPublic, storyMutationOptional(item.folderIds),
        storyMutationReactionValue(item.myReaction), storyMutationOptional(views)] as [Any]
}

func observeLinkedStoryMutations(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let scripts = input["replies"] as! [String: [Any]]
        let routes = input["routes"] as? [String: String] ?? [:]
        for (method, values) in scripts {
            engine.enqueue(method, values.map { reply in
                if let error = reply as? String { return .error(error) }
                return .value(Data(reply as! [UInt8]))
            })
        }
        var groups: [String: DispatchGroup] = [:]
        for (method, error) in routes {
            let group = DispatchGroup()
            let first = Atomic<Bool>(value: true)
            group.enter()
            groups[method] = group
            engine.route(method) { _ in
                if first.swap(false) { group.leave() }
                return .error(error)
            }
        }
        let media = try (input["media"] as? [String: StoryMutationFields] ?? [:]).mapValues(storyMutationMedia)
        func file(_ key: String) throws -> TelegramMediaFile {
            guard let value = media[key] as? TelegramMediaFile else { throw CocoaError(.coderValueNotFound) }
            return value
        }
        func inputMedia(_ value: StoryMutationFields) throws -> EngineStoryInputMedia {
            switch value["kind"] as! String {
            case "existing": return .existing(media: media[value["key"] as! String]!)
            case "image":
                return .image(dimensions: storyMutationDimensions(value["dimensions"] as! [Int32]),
                    data: Data(value["bytes"] as! [UInt8]), stickers: try (value["stickers"] as! [String]).map(file))
            case "video":
                let resource = LocalFileMediaResource(fileId: value["resource"] as! Int64)
                return .video(dimensions: storyMutationDimensions(value["dimensions"] as! [Int32]), duration: value["duration"] as! Double,
                    resource: resource, firstFrameFile: nil, stickers: try (value["stickers"] as! [String]).map(file), coverTime: value["cover"] as? Double)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        var uploads: [String: Int32] = [:]
        let reactions = StoryReactionContext()
        var reactionRequests: [String: StoryReactionContext.Request] = [:]
        let reconciliation = StoryReactionReconciliationContext()
        var reconciliationIds: [String: UUID] = [:]
        for action in input["actions"] as! [StoryMutationFields] {
            func peer() -> PeerId { storyMutationPeer(action) }
            func storyId() -> StoryId { storyMutationStoryId(action) }
            func reaction() throws -> MessageReaction.Reaction? { try storyMutationReaction(action["reaction"] as? StoryMutationFields) }
            switch action["op"] as! String {
            case "users":
                try host.seedUsers(action["ids"] as! [Int64], in: account)
            case "channel":
                let channel = TelegramChannel(id: peer(), accessHash: .genericPublic(action["hash"] as! Int64),
                    title: action["title"] as! String, username: nil, photo: [], creationDate: action["created"] as! Int32,
                    version: action["version"] as! Int32, participationStatus: .member,
                    info: action["group"] as! Bool ? .group(.init(flags: [])) : .broadcast(.init(flags: [])),
                    flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
                    storiesHidden: action["hidden"] as? Bool, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                    profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
                    verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
                trace.append(try host.terminal(account.postbox.transaction {
                    updatePeersCustom(transaction: $0, peers: [channel], update: { _, updated in updated })
                }))
            case "seedPreview":
                let id = peer()
                let items = (action["items"] as! [StoryMutationFields]).map {
                    CachedUserData.BotPreview.Item(media: media[$0["key"] as! String]!, timestamp: $0["timestamp"] as! Int32)
                }
                let preview = CachedUserData.BotPreview(items: items, alternativeLanguageCodes: action["languages"] as! [String])
                trace.append(try host.terminal(account.postbox.transaction {
                    $0.updatePeerCachedData(peerIds: [id]) { _, data in
                        (data as? CachedUserData ?? CachedUserData()).withUpdatedBotPreview(preview)
                    }
                }))
            case "preview":
                let id = peer()
                let value = try host.first(account.postbox.transaction { ($0.getPeerCachedData(peerId: id) as? CachedUserData)?.botPreview })
                trace.append(storyMutationOptional(value.map {
                    ["items": $0.items.map { [storyMutationOptional($0.media.id?.id), $0.timestamp] as [Any] },
                     "languages": $0.alternativeLanguageCodes] as StoryMutationFields
                }))
            case "deletePreview":
                let items = (action["items"] as! [String]).map { media[$0]! }
                trace.append(try host.terminal(_internal_deleteBotPreviews(account: account, peerId: peer(), language: action["language"] as? String, media: items)))
            case "deletePreviewLanguage":
                let items = (action["items"] as! [String]).map { media[$0]! }
                trace.append(try host.terminal(_internal_deleteBotPreviewsLanguage(account: account, peerId: peer(), language: action["language"] as! String, media: items)))
            case "upload":
                let forward = (action["forward"] as? StoryMutationFields).map {
                    Stories.PendingForwardInfo(peerId: storyMutationPeer($0), storyId: $0["id"] as! Int32, isModified: $0["modified"] as! Bool)
                }
                let upload = (action["upload"] as? [Int32]).map { StoryUploadInfo(groupingId: $0[0], index: $0[1], total: $0[2]) }
                let id = try host.first(_internal_uploadStory(account: account,
                    target: storyMutationTarget(action["target"] as! StoryMutationFields), media: inputMedia(action["media"] as! StoryMutationFields),
                    mediaAreas: (action["areas"] as! [StoryMutationFields]).map(storyMutationArea), text: action["text"] as! String,
                    entities: storyMutationEntities(action["entities"] as! [StoryMutationFields]), pin: action["pin"] as! Bool,
                    privacy: storyMutationPrivacy(action["privacy"] as! StoryMutationFields), isForwardingDisabled: action["protected"] as! Bool,
                    period: action["period"] as! Int, randomId: action["random"] as! Int64, forwardInfo: forward,
                    folders: action["folders"] as! [Int64], music: (action["music"] as? String).map(file), uploadInfo: upload))
                uploads[action["name"] as! String] = id
                trace.append(id)
            case "cancel":
                let id = (action["name"] as? String).flatMap { uploads[$0] } ?? (action["id"] as! Int32)
                _internal_cancelStoryUpload(account: account, stableId: id)
            case "pending":
                let items = try host.first(account.postbox.transaction { $0.getLocalStoryState()?.get(Stories.LocalState.self)?.items ?? [] })
                trace.append(try items.map(storyMutationPendingValue))
            case "edit":
                let result = try host.first(_internal_editStory(account: account, peerId: peer(), id: action["id"] as! Int32,
                    media: (action["media"] as? StoryMutationFields).map(inputMedia),
                    mediaAreas: (action["areas"] as? [StoryMutationFields]).map { try $0.map(storyMutationArea) },
                    text: action["text"] as? String, entities: (action["entities"] as? [StoryMutationFields]).map(storyMutationEntities),
                    privacy: (action["privacy"] as? StoryMutationFields).map(storyMutationPrivacy)))
                switch result {
                case let .completed(id): trace.append(["completed", storyMutationOptional(id)])
                case let .progress(progress): trace.append(["progress", progress] as [Any])
                }
            case "hide":
                trace.append(try host.terminal(_internal_updatePeerStoriesHidden(account: account, id: peer(), isHidden: action["hidden"] as! Bool)))
            case "hidden":
                let id = peer()
                trace.append(storyMutationOptional(try host.first(account.postbox.transaction { ($0.getPeer(id) as? TelegramChannel)?.storiesHidden })))
            case "setMarker":
                if action["kind"] as! String == "story" {
                    let id = storyId()
                    trace.append(try host.terminal(account.postbox.transaction { _internal_setStoryNotificationWasDisplayed(transaction: $0, id: id) }))
                } else {
                    let id = storyMutationMessageId(action)
                    trace.append(try host.terminal(account.postbox.transaction { _internal_setMessageNotificationWasDisplayed(transaction: $0, id: id) }))
                }
            case "markers":
                let rows = action["rows"] as! [StoryMutationFields]
                trace.append(try host.first(account.postbox.transaction { transaction in
                    rows.map { row in
                        if row["kind"] as! String == "story" {
                            return _internal_getStoryNotificationWasDisplayed(transaction: transaction, id: storyMutationStoryId(row))
                        }
                        return _internal_getMessageNotificationWasDisplayed(transaction: transaction, id: storyMutationMessageId(row))
                    }
                }))
            case "markerCache":
                let id = storyId()
                let key = ValueBoxKey(length: 12)
                key.setInt64(0, value: id.peerId.toInt64())
                key.setInt32(8, value: id.id)
                let collection = action["collection"] as! Int8
                let value = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: collection, key: key)) })
                trace.append(storyMutationOptional(value.map { Array($0.data) }))
            case "seedStory":
                let id = storyId()
                let item = try storyMutationStory(action)
                guard let entry = CodableEntry(Stories.StoredItem.item(item)) else { throw CocoaError(.coderInvalidValue) }
                let row = StoryItemsTableEntry(value: entry, id: item.id, expirationTimestamp: item.expirationTimestamp,
                    isCloseFriends: item.isCloseFriends, isLiveStream: item.isLiveStream)
                trace.append(try host.terminal(account.postbox.transaction {
                    $0.setStoryItems(peerId: id.peerId, items: [row])
                    $0.setStory(id: id, value: entry)
                }))
            case "copies":
                let id = storyId()
                trace.append(try host.first(account.postbox.transaction {
                    [storyMutationStoryValue($0.getStory(id: id)),
                     storyMutationStoryValue($0.getStoryItems(peerId: id.peerId).first { $0.id == id.id }?.value)]
                }))
            case "reaction":
                trace.append(try host.terminal(_internal_setStoryReaction(account: account, peerId: peer(), id: storyId().id, reaction: reaction())))
            case "reactionPending":
                trace.append(account.storyReactionContext.isPending(storyId()))
            case "waitRequest":
                let group = groups[action["method"] as! String]!
                trace.append(try host.first(Signal<Bool, NoError> { subscriber in
                    group.notify(queue: .main) {
                        subscriber.putNext(true)
                        subscriber.putCompletion()
                    }
                    return EmptyDisposable
                }))
            case "trackRequest":
                reactionRequests[action["name"] as! String] = StoryReactionContext.Request(storyId: storyId(), reaction: try reaction())
            case "trackBegin":
                let previous = try storyMutationReaction(action["previous"] as? StoryMutationFields)
                reactions.begin(reactionRequests[action["name"] as! String]!, previousReaction: action["previous"] == nil ? nil : .some(previous))
            case "trackDeleted":
                reactions.markDeleted(storyId())
            case "trackRefresh":
                reactions.requireRefresh(for: storyId())
            case "trackPending":
                trace.append(reactions.isPending(storyId()))
            case "trackFinish":
                let request = reactionRequests[action["name"] as! String]!
                let value = reactions.finish(request, success: action["success"] as! Bool, refreshOnFailure: action["refresh"] as! Bool)
                trace.append(storyMutationOptional(value.map {
                    let next: [Any]
                    if let reaction = $0.reaction { next = ["known", storyMutationReactionValue(reaction)] }
                    else { next = ["unknown"] }
                    return [storyMutationReactionValue($0.expectedReaction), next, $0.needsRefresh] as [Any]
                }))
            case "reconcileBegin":
                let value = reconciliation.begin(storyId())
                reconciliationIds[action["name"] as! String] = value?.0
                trace.append(storyMutationOptional(value?.0.uuidString))
            case "reconcilePending":
                trace.append(reconciliation.isPending(storyId()))
            case "reconcileFinish":
                let uuid = (action["name"] as? String).flatMap { reconciliationIds[$0] } ?? UUID(uuidString: action["uuid"] as! String)!
                trace.append(reconciliation.finish(storyId(), id: uuid))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in Set(scripts.keys).union(routes.keys) { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as StoryMutationFields
}
#endif
