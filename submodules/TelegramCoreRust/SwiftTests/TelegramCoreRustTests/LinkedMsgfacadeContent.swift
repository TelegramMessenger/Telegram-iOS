#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeContentNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeContentInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeContentPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeContentInt(value))
}

private func msgfacadeContentId(_ peer: Any?, _ id: Any?, _ namespace: Int32 = 0) -> MessageId {
    MessageId(peerId: msgfacadeContentPeerId(peer), namespace: namespace, id: Int32(msgfacadeContentInt(id)))
}

private func msgfacadeContentPeer(_ fields: [String: Any]) -> Peer {
    let id = msgfacadeContentPeerId(fields["id"])
    if fields["kind"] as! String == "user" {
        return TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    var info: TelegramChannelInfo = .group(.init(flags: []))
    var flags = TelegramChannelFlags()
    if fields["kind"] as! String == "forum" { flags.insert(.isForum) }
    if fields["kind"] as! String == "monoforum" { flags.insert(.isMonoforum) }
    if fields["kind"] as! String == "broadcast" { info = .broadcast(.init(flags: [])) }
    return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func msgfacadeContentResource(_ id: Int64) -> CloudDocumentMediaResource {
    CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 1, size: 10, fileReference: Data([1, 2]), fileName: nil)
}

private func msgfacadeContentFile(_ id: Int64, preview: Int64?) -> TelegramMediaFile {
    let previews: [TelegramMediaImageRepresentation] = preview.map {
        [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 1, height: 1), resource: LocalFileMediaResource(fileId: $0), progressiveSizes: [], immediateThumbnailData: nil)]
    } ?? []
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: msgfacadeContentResource(id), previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "a/b", size: 10, attributes: [], alternativeRepresentations: [])
}

private func msgfacadeContentMedia(_ fields: [String: Any]) -> Media {
    switch fields["kind"] as! String {
    case "file":
        return msgfacadeContentFile(msgfacadeContentInt(fields["id"]), preview: (fields["preview"] as? NSNumber)?.int64Value)
    case "image":
        let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 2, height: 2), resource: LocalFileMediaResource(fileId: msgfacadeContentInt(fields["resource"])), progressiveSizes: [], immediateThumbnailData: nil)
        let video = (fields["video"] as? NSNumber).map { msgfacadeContentFile($0.int64Value, preview: (fields["videoPreview"] as? NSNumber)?.int64Value) }
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: msgfacadeContentInt(fields["id"])), representations: [representation], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [], video: video)
    case "location":
        return TelegramMediaMap(latitude: 1, longitude: 2, heading: 3, accuracyRadius: 4, venue: nil, liveBroadcastingTimeout: 60, liveProximityNotificationRadius: 5)
    default:
        return TelegramMediaContact(firstName: "c", lastName: "", phoneNumber: "1", peerId: nil, vCardData: nil)
    }
}

private func msgfacadeContentPage(_ paragraphs: [String], media: [MediaId: Media], complete: Bool) -> InstantPage {
    InstantPage(blocks: paragraphs.map { .paragraph(.plain($0)) }, media: media.mapValues { EngineMedia($0) }, isComplete: complete, rtl: false, url: "", views: nil)
}

private func msgfacadeContentRow(_ fields: [String: Any]) -> StoreMessage {
    let peerId = msgfacadeContentPeerId(fields["peer"])
    var attributes: [MessageAttribute] = []
    if let pages = fields["rich"] as? [String: Any] {
        func build(_ value: [[String: Any]]) -> [MediaId: Media] {
            var result: [MediaId: Media] = [:]
            for item in value {
                let media = msgfacadeContentMedia(item)
                result[media.id!] = media
            }
            return result
        }
        let preview = msgfacadeContentPage(["p"], media: build(pages["preview"] as! [[String: Any]]), complete: false)
        let full = (pages["full"] as? [[String: Any]]).map { msgfacadeContentPage(["f"], media: build($0), complete: true) }
        attributes.append(RichTextMessageAttribute(instantPage: preview, fullInstantPage: full))
    }
    let forward = (fields["forward"] as? NSNumber).map {
        StoreMessageForwardInfo(authorId: PeerId($0.int64Value), sourceId: nil, sourceMessageId: nil, date: 55, authorSignature: "sig", psaType: nil, flags: [])
    }
    return StoreMessage(id: msgfacadeContentId(fields["peer"], fields["id"], (fields["namespace"] as? NSNumber)?.int32Value ?? 0), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: (fields["thread"] as? NSNumber)?.int64Value, timestamp: Int32((fields["date"] as? NSNumber)?.int64Value ?? 100),
        flags: StoreMessageFlags(rawValue: UInt32(truncatingIfNeeded: (fields["flags"] as? NSNumber)?.int64Value ?? 0)),
        tags: MessageTags(rawValue: UInt32(truncatingIfNeeded: (fields["tags"] as? NSNumber)?.int64Value ?? 0)),
        globalTags: [], localTags: [], forwardInfo: forward, authorId: peerId, text: fields["text"] as? String ?? "body", attributes: attributes,
        media: (fields["media"] as? [[String: Any]] ?? []).map(msgfacadeContentMedia))
}

private func msgfacadeContentEntities(_ entities: [MessageTextEntity]) -> [[Int]] {
    entities.map { [$0.range.lowerBound, $0.range.upperBound] }
}

private func msgfacadeContentPageText(_ page: InstantPage?) -> Any {
    guard let page else { return NSNull() }
    return [page.blocks.map { block -> String in
        if case let .paragraph(text) = block { return text.plainText }
        return "?"
    }, page.isComplete] as [Any]
}

private func msgfacadeContentEnd<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [String: Any] {
    let values = Atomic<[Any]>(value: [])
    let state = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = state.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = state.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: 5)
    return ["values": values.with { $0 }, "end": state.with { $0 }]
}

func observeLinkedMsgfacadeContent(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let messages = TelegramEngine(account: account).messages
        for (method, values) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let peers = (step[1] as! [[String: Any]]).map(msgfacadeContentPeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated }) }
            case "rows":
                let rows = (step[1] as! [[String: Any]]).map(msgfacadeContentRow)
                _ = try transaction { tx in tx.addMessages(rows, location: .Random) }
            case "tagStats":
                let tags = (step[3] as! [NSNumber]).map { MessageTags(rawValue: UInt32(truncatingIfNeeded: $0.int64Value)) }
                trace.append(msgfacadeContentEnd(messages.refreshMessageTagStats(peerId: msgfacadeContentPeerId(step[1]), threadId: (step[2] as? NSNumber)?.int64Value, tags: tags), { _ in "value" }))
            case "summaries":
                let peerId = msgfacadeContentPeerId(step[1])
                let threadId = (step[2] as? NSNumber)?.int64Value
                let tags = (step[3] as! [NSNumber]).map { MessageTags(rawValue: UInt32(truncatingIfNeeded: $0.int64Value)) }
                trace.append(try transaction { tx -> Any in
                    tags.map { tag -> Any in
                        msgfacadeContentNull(tx.getMessageTagSummary(peerId: peerId, threadId: threadId, tagMask: tag, namespace: Namespaces.Message.Cloud, customTag: nil).map { [$0.count, $0.range.maxId] as [Any] })
                    }
                })
            case "translate":
                let messageId = (step[5] as? [Any]).map { msgfacadeContentId($0[0], $0[1]) }
                let entities = (step[3] as! [[Int]]).map { MessageTextEntity(range: $0[0] ..< $0[1], type: .Bold) }
                trace.append(msgfacadeContentEnd(messages.translate(text: step[1] as! String, toLang: step[2] as! String, entities: entities, tone: TranslationTone(rawValue: step[4] as! String)!, messageId: messageId), { result in
                    msgfacadeContentNull(result.map { [$0.0, msgfacadeContentEntities($0.1)] as [Any] })
                }))
            case "translateRich":
                let id = msgfacadeContentId(step[1], step[2])
                trace.append(msgfacadeContentEnd(messages.translateRichMessage(messageId: id, toLang: step[3] as! String, tone: TranslationTone(rawValue: step[4] as! String)!, storeTranslation: step[5] as! Bool), { msgfacadeContentPageText($0) }))
            case "translation":
                let id = msgfacadeContentId(step[1], step[2])
                trace.append(try transaction { tx -> Any in
                    msgfacadeContentNull(tx.getMessage(id).map { message -> [Any] in
                        message.attributes.compactMap { $0 as? TranslationMessageAttribute }.map { [$0.toLang, $0.text, msgfacadeContentPageText($0.instantPage)] as [Any] }
                    })
                })
            case "music":
                let media = msgfacadeContentMedia(step[1] as! [String: Any]) as! TelegramMediaFile
                trace.append(msgfacadeContentEnd(messages.reportMusicListened(file: .standalone(media: media), duration: Int(msgfacadeContentInt(step[2]))), { _ in "value" }))
            case "setStyles":
                let items = (step[1] as! [[Any]]).map { fields -> TelegramComposeAIMessageMode.CloudStyle in
                    if fields[0] as! String == "standard" {
                        return TelegramComposeAIMessageMode.CloudStyle(content: .standard(.init(type: fields[1] as! String, title: fields[2] as! String, emojiFileId: nil)))
                    }
                    return TelegramComposeAIMessageMode.CloudStyle(content: .custom(.init(isCreator: true, id: msgfacadeContentInt(fields[1]), accessHash: 4, slug: fields[2] as! String, emojiFileId: nil, title: "T", prompt: nil, userCount: nil, authorId: nil)))
                }
                _ = try transaction { tx in _internal_setCachedCloudAITextStyles(transaction: tx, styles: CachedCloudAITextStyles(items: items, hash: 9)) }
            case "styles":
                trace.append(msgfacadeContentEnd(messages.composeAIMessageStyles(), { styles in
                    styles.map { style -> String in
                        switch style.reference {
                        case let .standard(type): return type
                        case let .custom(id, _): return "custom \(id)"
                        case let .slug(slug): return "slug \(slug)"
                        }
                    }
                }))
            case "models":
                trace.append(msgfacadeContentEnd(messages.getTranscriptionModels(version: Int32(msgfacadeContentInt(step[1]))) |> mapError { $0.errorDescription ?? "" }, { models in
                    models.map { [$0.document.fileId.id, $0.languages, $0.version] as [Any] }
                }))
            case "refreshModels":
                setTranscriptionModelsClient(version: Int32(msgfacadeContentInt(step[1])), appBuild: "build")
                defer { setTranscriptionModelsClient(version: 0, appBuild: "") }
                trace.append(msgfacadeContentEnd(messages.refreshTranscriptionModels(), { _ in "value" }))
            case "cachedModels":
                trace.append(try host.first(messages.cachedTranscriptionModels() |> map { models -> Any in
                    msgfacadeContentNull(models.map { $0.models.map { [$0.languages, $0.version] as [Any] } })
                }))
            case "requestRefresh":
                let count = Atomic<Int>(value: 0)
                let disposable = transcriptionModelsRefreshRequests.signal().start(next: { _ in _ = count.modify { $0 + 1 } })
                messages.requestTranscriptionModelsRefresh()
                messages.requestTranscriptionModelsRefresh()
                disposable.dispose()
                trace.append(count.with { $0 })
            case "resources":
                trace.append(try host.first(messages.unsentAndFailedMessageResources()).map { $0.id.stringRepresentation }.sorted())
            case "cancelLive":
                let id = msgfacadeContentId(step[1], step[2])
                trace.append(msgfacadeContentEnd(messages.requestCancelLiveLocation(ids: [id]), { _ in "value" }))
                trace.append(try transaction { tx -> Any in
                    msgfacadeContentNull(tx.getMessage(id).map { message -> [Any] in
                        let forward = msgfacadeContentNull(message.forwardInfo.map { [msgfacadeContentNull($0.author?.id.toInt64()), $0.date, msgfacadeContentNull($0.authorSignature)] as [Any] })
                        let map = message.media.compactMap { $0 as? TelegramMediaMap }.first
                        return [forward, msgfacadeContentNull(map.map { [$0.latitude, $0.longitude, msgfacadeContentNull($0.heading), (($0.liveBroadcastingTimeout ?? -1) > 1_000_000_000), msgfacadeContentNull($0.liveProximityNotificationRadius)] as [Any] })]
                    })
                })
            case "fullRich":
                let id = msgfacadeContentId(step[1], step[2])
                trace.append(msgfacadeContentEnd(messages.requestFullRichText(id: id), { rich in
                    msgfacadeContentNull(rich.map { [msgfacadeContentPageText($0.instantPage), msgfacadeContentPageText($0.fullInstantPage)] as [Any] })
                }))
                trace.append(try transaction { tx -> Any in
                    msgfacadeContentNull(tx.getMessage(id).map { message -> [Any] in
                        [msgfacadeContentNull(message.forwardInfo.map { [msgfacadeContentNull($0.author?.id.toInt64()), $0.date, msgfacadeContentNull($0.authorSignature)] as [Any] }), message.text]
                    })
                })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            payloads[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "payloads": payloads]
}
#endif
