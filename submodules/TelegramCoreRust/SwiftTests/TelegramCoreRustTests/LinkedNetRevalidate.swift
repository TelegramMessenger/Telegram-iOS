#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedRevalidateBox {
    private let lock = NSLock()
    private var values: [String: Any] = [:]
    private var signals: [String: DispatchSemaphore] = [:]

    func signal(_ name: String) -> DispatchSemaphore {
        lock.lock()
        defer { lock.unlock() }
        if let value = signals[name] {
            return value
        }
        let value = DispatchSemaphore(value: 0)
        signals[name] = value
        return value
    }

    func set(_ name: String, _ value: Any) {
        lock.lock()
        values[name] = value
        lock.unlock()
        signal(name).signal()
    }

    func get(_ name: String) -> Any {
        lock.lock()
        defer { lock.unlock() }
        return values[name] ?? "pending"
    }
}

private func linkedRevalidateLong(_ value: Any?) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func linkedRevalidatePeer(_ value: Any) -> PeerReference {
    let spec = value as! [Any]
    switch spec[0] as! String {
    case "user": return .user(id: linkedRevalidateLong(spec[1]), accessHash: linkedRevalidateLong(spec[2]))
    case "channel": return .channel(id: linkedRevalidateLong(spec[1]), accessHash: linkedRevalidateLong(spec[2]))
    default: return .group(id: linkedRevalidateLong(spec[1]))
    }
}

private func linkedRevalidatePack(_ value: Any) -> StickerPackReference {
    let spec = value as! [Any]
    if spec[0] as! String == "id" {
        return .id(id: linkedRevalidateLong(spec[1]), accessHash: linkedRevalidateLong(spec[2]))
    }
    return .name(spec[1] as! String)
}

private func linkedRevalidateResource(_ value: Any) -> TelegramMediaResource {
    let spec = value as! [Any]
    switch spec[0] as! String {
    case "document":
        return CloudDocumentMediaResource(datacenterId: 2, fileId: linkedRevalidateLong(spec[1]), accessHash: 5, size: nil, fileReference: Data([1]), fileName: nil)
    case "cloudFile":
        return CloudFileMediaResource(datacenterId: 2, volumeId: linkedRevalidateLong(spec[1]), localId: (spec[2] as! NSNumber).int32Value, secret: 3, size: nil, fileReference: Data([1]))
    case "photo":
        return CloudPhotoSizeMediaResource(datacenterId: 2, photoId: linkedRevalidateLong(spec[1]), accessHash: 5, sizeSpec: spec[2] as! String, size: nil, fileReference: Data([1]))
    case "documentSize":
        return CloudDocumentSizeMediaResource(datacenterId: 2, documentId: linkedRevalidateLong(spec[1]), accessHash: 5, sizeSpec: spec[2] as! String, fileReference: Data([1]))
    case "peerPhoto":
        return CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: (spec[2] as? NSNumber)?.int64Value, sizeSpec: spec[1] as! String == "small" ? .small : .fullSize, volumeId: nil, localId: nil)
    default:
        return CloudStickerPackThumbnailMediaResource(datacenterId: 2, thumbVersion: (spec[1] as? NSNumber)?.int32Value, volumeId: nil, localId: nil)
    }
}

private func linkedRevalidatePartial(_ value: [String: Any]) -> PartialMediaReference? {
    switch value["partial"] as? String {
    case "savedGif": return .savedGif
    case "savedSticker": return .savedSticker
    case "stickerPack": return .stickerPack(stickerPack: linkedRevalidatePack(value["partialPack"]!))
    default: return nil
    }
}

private func linkedRevalidateMedia(_ value: Any) -> Media {
    let spec = value as! [String: Any]
    if let image = spec["image"] {
        let reference = linkedRevalidateResource(["photo", image, "x"])
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: linkedRevalidateLong(image)), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: reference, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: linkedRevalidatePartial(spec), flags: [])
    }
    let id = linkedRevalidateLong(spec["file"])
    var attributes: [TelegramMediaFileAttribute] = []
    if let sticker = spec["sticker"] {
        attributes.append(.Sticker(displayText: "s", packReference: (sticker as? [Any]).map(linkedRevalidatePack), maskData: nil))
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: linkedRevalidatePartial(spec), resource: linkedRevalidateResource(["document", id]), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attributes, alternativeRepresentations: [])
}

private func linkedRevalidateMessageId(_ value: [String: Any]) -> MessageId {
    let peer = linkedRevalidatePeer(value["peer"]!)
    return MessageId(peerId: peer.id, namespace: (value["namespace"] as? NSNumber)?.int32Value ?? Namespaces.Message.Cloud, id: (value["id"] as! NSNumber).int32Value)
}

private func linkedRevalidateMessage(_ value: Any) -> MessageReference {
    let spec = value as! [String: Any]
    if spec["none"] != nil {
        return MessageReference(content: .none)
    }
    return MessageReference(content: .message(peer: linkedRevalidatePeer(spec["peer"]!), author: nil, id: linkedRevalidateMessageId(spec), timestamp: 100, incoming: true, secret: spec["secret"] as? Bool ?? false, threadId: (spec["thread"] as? NSNumber)?.int64Value))
}

private func linkedRevalidateReference(_ spec: [String: Any]) -> MediaResourceReference {
    let resource = linkedRevalidateResource(spec["resource"]!)
    let media: () -> Media = { linkedRevalidateMedia(spec["media"]!) }
    let peer: () -> PeerReference = { linkedRevalidatePeer(spec["peer"]!) }
    let any: AnyMediaReference
    switch spec["kind"] as! String {
    case "standalone": return .standalone(resource: resource)
    case "avatar": return .avatar(peer: peer(), resource: resource)
    case "avatarList": return .avatarList(peer: peer(), resource: resource)
    case "messageAuthorAvatar": return .messageAuthorAvatar(message: linkedRevalidateMessage(spec["message"]!), resource: resource)
    case "wallpaper": return .wallpaper(wallpaper: (spec["slug"] as? String).map { .slug($0) }, resource: resource)
    case "stickerPackThumbnail": return .stickerPackThumbnail(stickerPack: linkedRevalidatePack(spec["pack"]!), resource: resource)
    case "theme": return .theme(theme: .slug("t"), resource: resource)
    case "soundList": return .soundList(resource: resource)
    case "standaloneMedia": any = .standalone(media: media())
    case "message": any = .message(message: linkedRevalidateMessage(spec["message"]!), media: media())
    case "webPage": any = .webPage(webPage: WebpageReference(content: (spec["url"] as? String).map { .webPage(id: linkedRevalidateLong(spec["page"]), url: $0) } ?? .none), media: media())
    case "stickerPack": any = .stickerPack(stickerPack: linkedRevalidatePack(spec["pack"]!), media: media())
    case "savedGif": any = .savedGif(media: media())
    case "savedSticker": any = .savedSticker(media: media())
    case "recentSticker": any = .recentSticker(media: media())
    case "avatarListMedia": any = .avatarList(peer: peer(), media: media())
    case "attachBot": any = .attachBot(peer: peer(), media: media())
    case "customEmoji": any = .customEmoji(media: media())
    case "story": any = .story(peer: peer(), id: (spec["story"] as! NSNumber).int32Value, media: media())
    case "starsTransaction":
        let transaction = spec["transaction"] as! [String: Any]
        any = .starsTransaction(transaction: StarsTransactionReference(peerId: linkedRevalidatePeer(transaction["peer"]!).id, ton: transaction["ton"] as! Bool, id: transaction["id"] as! String, isRefund: transaction["refund"] as! Bool), media: media())
    default: any = .savedMusic(peer: peer(), media: media())
    }
    return .media(media: any, resource: resource)
}

private func linkedRevalidateDescribe(_ result: RevalidatedMediaResource) -> [Any] {
    var updated: Any = NSNull()
    if case let .avatar(peer, resource) = result.updatedReference {
        updated = ["avatar", peer.id.id._internalGetInt64Value(), resource.id.stringRepresentation] as [Any]
    } else if result.updatedReference != nil {
        updated = "other"
    }
    let reference = (result.updatedResource as? TelegramCloudMediaResourceWithFileReference)?.fileReference
    return ["ok", result.updatedResource.id.stringRepresentation, reference.map { Array($0) as Any } ?? NSNull(), updated]
}

private func linkedRevalidateStored(_ value: [String: Any]) -> Peer {
    let reference = linkedRevalidatePeer(value["peer"]!)
    let spec = value["peer"] as! [Any]
    switch spec[0] as! String {
    case "user":
        return TelegramUser(id: reference.id, accessHash: .personal(linkedRevalidateLong(spec[2])), firstName: "Stored", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "channel":
        return TelegramChannel(id: reference.id, accessHash: .personal(linkedRevalidateLong(spec[2])), title: "Stored", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    default:
        return TelegramGroup(id: reference.id, title: "Stored", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    }
}

private func linkedRevalidateReply(_ value: Any) -> ScriptedEngine.Reply {
    if let text = value as? String {
        return .error(text)
    }
    if let bytes = value as? [UInt8] {
        return .value(Data(bytes))
    }
    let value = value as! [String: Any]
    let group = DispatchGroup()
    return .after(group, delay: .milliseconds(value["delay"] as! Int), Data(value["bytes"] as! [UInt8]))
}

func observeLinkedNetRevalidate(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let box = LinkedRevalidateBox()
        let context = MediaReferenceRevalidationContext()
        var disposables: [String: Disposable] = [:]
        defer { disposables.values.forEach { $0.dispose() } }
        func settle(_ seconds: Double) throws {
            Thread.sleep(forTimeInterval: seconds)
            _ = try host.first(account.postbox.transaction { _ in true })
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "reply":
                engine.enqueue(a[1] as! String, (a[2] as! [Any]).map(linkedRevalidateReply))
            case "store":
                let peer = linkedRevalidateStored(["peer": a[1]])
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    updatePeersCustom(transaction: transaction, peers: [peer], update: { _, new in new })
                    return true
                })
            case "message":
                let id = linkedRevalidateMessageId(a[1] as! [String: Any])
                let media = linkedRevalidateMedia(a[2])
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "kept", attributes: [], media: [media])], location: .Random)
                    return true
                })
            case "read":
                let id = linkedRevalidateMessageId(a[1] as! [String: Any])
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    return (transaction.getMessage(id)?.media ?? []).map { media -> Any in
                        guard let file = media as? TelegramMediaFile else {
                            return "other"
                        }
                        let validated = file.attributes.filter { attribute in
                            if case .hintIsValidated = attribute {
                                return true
                            }
                            return false
                        }.count
                        let reference = (file.resource as? CloudDocumentMediaResource)?.fileReference
                        return ["file", file.fileId.id, validated, reference.map { Array($0) as Any } ?? NSNull()] as [Any]
                    }
                }))
            case "start":
                let name = a[1] as! String
                let spec = a[2] as! [String: Any]
                let reference = linkedRevalidateReference(spec)
                let info = TelegramCloudMediaResourceFetchInfo(reference: reference, preferBackgroundReferenceRevalidation: spec["background"] as? Bool ?? false, continueInBackground: false)
                disposables[name] = revalidateMediaResourceReference(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: context, info: info, resource: reference.resource).start(next: { result in
                    box.set(name, linkedRevalidateDescribe(result))
                }, error: { _ in
                    box.set(name, ["failed"])
                })
            case "wait":
                let name = a[1] as! String
                if box.signal(name).wait(timeout: .now() + 20) == .timedOut {
                    trace.append("timeout")
                } else {
                    trace.append(box.get(name))
                }
            case "peek":
                try settle(0.3)
                trace.append(box.get(a[1] as! String))
            case "cancel":
                disposables.removeValue(forKey: a[1] as! String)?.dispose()
                try settle(0.15)
            case "settle":
                try settle(a[1] as! Double)
            case "requests":
                trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            case "count":
                trace.append(engine.payloads(a[1] as! String).count)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
