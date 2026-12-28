#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedNetmoreRevalidateBox {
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

private func netmoreRevalidateLong(_ value: Any?) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func netmoreRevalidatePeer(_ value: Any) -> PeerReference {
    let spec = value as! [Any]
    return .user(id: netmoreRevalidateLong(spec[1]), accessHash: netmoreRevalidateLong(spec[2]))
}

private func netmoreRevalidateResource(_ value: Any) -> TelegramMediaResource {
    let spec = value as! [Any]
    switch spec[0] as! String {
    case "document":
        return CloudDocumentMediaResource(datacenterId: 2, fileId: netmoreRevalidateLong(spec[1]), accessHash: 5, size: nil, fileReference: Data([1]), fileName: nil)
    case "cloudFile":
        return CloudFileMediaResource(datacenterId: 2, volumeId: netmoreRevalidateLong(spec[1]), localId: (spec[2] as! NSNumber).int32Value, secret: 3, size: nil, fileReference: Data([1]))
    default:
        return CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: netmoreRevalidateLong(spec[1]), sizeSpec: .small, volumeId: (spec[2] as? NSNumber)?.int64Value, localId: (spec[3] as? NSNumber)?.int32Value)
    }
}

private func netmoreRevalidateFile(_ spec: [String: Any]) -> TelegramMediaFile {
    let id = netmoreRevalidateLong(spec["file"])
    var attributes: [TelegramMediaFileAttribute] = []
    if let pack = spec["sticker"] as? [Any] {
        attributes.append(.Sticker(displayText: "s", packReference: .id(id: netmoreRevalidateLong(pack[0]), accessHash: netmoreRevalidateLong(pack[1])), maskData: nil))
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: netmoreRevalidateResource(["document", id]), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attributes, alternativeRepresentations: [])
}

private func netmoreRevalidateMessageId(_ value: [String: Any]) -> MessageId {
    return MessageId(peerId: netmoreRevalidatePeer(value["peer"]!).id, namespace: Namespaces.Message.Cloud, id: (value["id"] as! NSNumber).int32Value)
}

private func netmoreRevalidateMessage(_ value: [String: Any]) -> MessageReference {
    return MessageReference(content: .message(peer: netmoreRevalidatePeer(value["peer"]!), author: nil, id: netmoreRevalidateMessageId(value), timestamp: 100, incoming: true, secret: false, threadId: nil))
}

private func netmoreRevalidateReference(_ spec: [String: Any]) -> MediaResourceReference {
    let resource = netmoreRevalidateResource(spec["resource"]!)
    let media: () -> TelegramMediaFile = { netmoreRevalidateFile(spec["media"] as! [String: Any]) }
    let peer: () -> PeerReference = { netmoreRevalidatePeer(spec["peer"]!) }
    let any: AnyMediaReference
    switch spec["kind"] as! String {
    case "avatar": return .avatar(peer: peer(), resource: resource)
    case "messageAuthorAvatar": return .messageAuthorAvatar(message: netmoreRevalidateMessage(spec["message"] as! [String: Any]), resource: resource)
    case "stickerPack":
        let pack = spec["pack"] as! [Any]
        any = .stickerPack(stickerPack: .id(id: netmoreRevalidateLong(pack[0]), accessHash: netmoreRevalidateLong(pack[1])), media: media())
    case "savedGif": any = .savedGif(media: media())
    case "savedSticker": any = .savedSticker(media: media())
    case "recentSticker": any = .recentSticker(media: media())
    case "customEmoji": any = .customEmoji(media: media())
    default: any = .story(peer: peer(), id: (spec["story"] as! NSNumber).int32Value, media: media())
    }
    return .media(media: any, resource: resource)
}

private func netmoreRevalidateDescribe(_ result: RevalidatedMediaResource) -> [Any] {
    var updated: Any = NSNull()
    if case let .avatar(peer, resource) = result.updatedReference {
        updated = ["avatar", peer.id.id._internalGetInt64Value(), resource.id.stringRepresentation] as [Any]
    } else if result.updatedReference != nil {
        updated = "other"
    }
    let reference = (result.updatedResource as? TelegramCloudMediaResourceWithFileReference)?.fileReference
    return ["ok", result.updatedResource.id.stringRepresentation, reference.map { Array($0) as Any } ?? NSNull(), updated]
}

private func netmoreRevalidateListItem(_ value: [Any]) -> OrderedItemListEntry? {
    let file = netmoreRevalidateFile(["file": value[1]])
    let entry: CodableEntry?
    if value[0] as! String == "media" {
        entry = CodableEntry(RecentMediaItem(file))
    } else {
        entry = CodableEntry(SavedStickerItem(file: file, stringRepresentations: []))
    }
    return entry.map { OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: $0) }
}

private func netmoreRevalidateCollection(_ name: String) -> Int32 {
    switch name {
    case "gifs": return Namespaces.OrderedItemList.CloudRecentGifs
    case "favorites": return Namespaces.OrderedItemList.CloudSavedStickers
    default: return Namespaces.OrderedItemList.CloudRecentStickers
    }
}

func observeLinkedNetmoreRevalidate(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let box = LinkedNetmoreRevalidateBox()
        let context = MediaReferenceRevalidationContext()
        var disposables: [String: Disposable] = [:]
        defer { disposables.values.forEach { $0.dispose() } }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "reply":
                engine.enqueue(a[1] as! String, (a[2] as! [Any]).map { .value(Data($0 as! [UInt8])) })
            case "storeUser":
                let reference = netmoreRevalidatePeer(a[1])
                let hash = netmoreRevalidateLong((a[1] as! [Any])[2])
                var photo: [TelegramMediaImageRepresentation] = []
                if a.count > 2 {
                    photo.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 80, height: 80), resource: netmoreRevalidateResource(a[2]), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                }
                let user = TelegramUser(id: reference.id, accessHash: .personal(hash), firstName: "Stored", lastName: nil, username: nil, phone: nil, photo: photo, botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    updatePeersCustom(transaction: transaction, peers: [user], update: { _, new in new })
                    return true
                })
            case "list":
                let collection = netmoreRevalidateCollection(a[1] as! String)
                let items = (a[2] as! [[Any]]).compactMap(netmoreRevalidateListItem)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.replaceOrderedItemListItems(collectionId: collection, items: items)
                    return true
                })
            case "message":
                let id = netmoreRevalidateMessageId(a[1] as! [String: Any])
                let media = netmoreRevalidateFile(a[2] as! [String: Any])
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "kept", attributes: [], media: [media])], location: .Random)
                    return true
                })
            case "read":
                let id = netmoreRevalidateMessageId(a[1] as! [String: Any])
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
                let reference = netmoreRevalidateReference(a[2] as! [String: Any])
                let info = TelegramCloudMediaResourceFetchInfo(reference: reference, preferBackgroundReferenceRevalidation: false, continueInBackground: false)
                disposables[name] = revalidateMediaResourceReference(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, revalidationContext: context, info: info, resource: reference.resource).start(next: { result in
                    box.set(name, netmoreRevalidateDescribe(result))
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
            case "requests":
                trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
