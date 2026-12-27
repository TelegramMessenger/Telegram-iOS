#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PhotoFields = [String: Any]
private typealias PhotoSize = TelegramMediaImageRepresentation

private func photoRows(_ sizes: [PhotoSize]) -> [[Any]] {
    sizes.map { size in
        [(size.resource as? CloudPeerPhotoSizeMediaResource)?.photoId as Any, size.dimensions.width,
         size.progressiveSizes, size.hasVideo, size.immediateThumbnailData.map { Array($0) } as Any]
    }
}

private func photoImageRow(_ image: TelegramMediaImage?) -> Any {
    guard let image else { return NSNull() }
    let specs = image.representations.compactMap { ($0.resource as? CloudPhotoSizeMediaResource)?.sizeSpec }
    return [image.imageId.id, specs, image.videoRepresentations.map { $0.startTimestamp as Any }] as [Any]
}

private func photoCacheRow(_ value: CachedPeerProfilePhoto) -> Any {
    switch value {
    case .unknown: return "unknown"
    case let .known(image): return photoImageRow(image)
    }
}

private func photoLocal(_ row: PhotoFields) -> LocalFileMediaResource {
    LocalFileMediaResource(fileId: row["id"] as! Int64, size: row["size"] as? Int64)
}

private func photoCloud(_ row: PhotoFields) -> CloudPhotoSizeMediaResource {
    CloudPhotoSizeMediaResource(datacenterId: row["dc"] as! Int32, photoId: row["id"] as! Int64,
        accessHash: row["hash"] as! Int64, sizeSpec: row["spec"] as! String, size: nil, fileReference: nil)
}

private func photoSize(_ row: PhotoFields, resource: TelegramMediaResource) -> PhotoSize {
    let width = row["width"] as! Int32
    return PhotoSize(dimensions: PixelDimensions(width: width, height: width), resource: resource,
        progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
}

private func photoPeer(_ row: PhotoFields, host: OfflineAccountCase) throws -> Peer {
    let id = row["peer"] as! Int64
    let sizes = (row["sizes"] as! [PhotoFields]).map { item in
        photoSize(item, resource: CloudPeerPhotoSizeMediaResource(datacenterId: item["dc"] as! Int32,
            photoId: item["id"] as! Int64, sizeSpec: item["small"] as! Bool ? .small : .fullSize, volumeId: nil, localId: nil))
    }
    switch row["kind"] as! String {
    case "user": return host.fixtureUser(id).withUpdatedPhoto(sizes)
    case "bot":
        return TelegramUser(id: PeerId(id), accessHash: .personal(row["hash"] as! Int64), firstName: row["title"] as? String,
            lastName: nil, username: nil, phone: nil, photo: sizes, botInfo: BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil),
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: PeerId(id), title: row["title"] as! String, photo: sizes, participantCount: row["count"] as! Int,
            role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil,
            creationDate: row["date"] as! Int32, version: row["version"] as! Int)
    case "channel":
        return TelegramChannel(id: PeerId(id), accessHash: .personal(row["hash"] as! Int64), title: row["title"] as! String,
            username: nil, photo: sizes, creationDate: row["date"] as! Int32, version: row["version"] as! Int32,
            participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func photoReference(_ row: PhotoFields) -> TelegramMediaImageReference {
    .cloud(imageId: row["id"] as! Int64, accessHash: row["hash"] as! Int64,
        fileReference: (row["bytes"] as? [UInt8]).map { Data($0) })
}

private func photoMarkup(_ row: PhotoFields) -> UploadPeerPhotoMarkup {
    let id = row["id"] as! Int64
    let colors = row["colors"] as! [Int32]
    if let pack = row["pack"] as? Int64 {
        return .sticker(packReference: .id(id: pack, accessHash: row["hash"] as! Int64), fileId: id, backgroundColors: colors)
    }
    return .emoji(fileId: id, backgroundColors: colors)
}

func observeLinkedPeerPhotos(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: PhotoFields = [:]
    try host.withAccount { account, engine in
        let scripts = input["replies"] as! [String: [Any]]
        for (method, replies) in scripts {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let box = account.postbox.mediaBox
        func stored(_ id: MediaResourceId) -> Any {
            box.dataQueue.sync {}
            guard let path = box.completedResourceStoragePath(id: id), let data = MediaBoxContent.read(path: path) else { return NSNull() }
            return Array(data)
        }
        var trace: [Any] = []
        for action in input["actions"] as! [PhotoFields] {
            func peer() -> PeerId { PeerId(action["peer"] as! Int64) }
            let op = action["op"] as! String
            switch op {
            case "seed":
                let peers = try (action["rows"] as! [PhotoFields]).map { try photoPeer($0, host: host) }
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
                })
            case "cache":
                func image(_ id: Int64) -> TelegramMediaImage {
                    TelegramMediaImage(imageId: MediaId(namespace: action["namespace"] as! Int32, id: id),
                        representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                }
                let data: CachedPeerData
                switch action["kind"] as! String {
                case "user":
                    var user = CachedUserData()
                    if let id = action["fallback"] as? Int64 { user = user.withUpdatedFallbackPhoto(.known(image(id))) }
                    if let id = action["personal"] as? Int64 { user = user.withUpdatedPersonalPhoto(.known(image(id))) }
                    data = user
                case "group": data = CachedGroupData()
                case "channel": data = CachedChannelData().withUpdatedPhoto((action["photo"] as? Int64).map(image))
                default: throw CocoaError(.featureUnsupported)
                }
                _ = try host.first(account.postbox.transaction { tx in tx.updatePeerCachedData(peerIds: [peer()], update: { _, _ in data }) })
            case "read":
                let data = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: peer()) })
                switch action["field"] as! String {
                case "primary": trace.append((data as? CachedUserData).map { photoCacheRow($0.photo) } as Any)
                case "personal": trace.append((data as? CachedUserData).map { photoCacheRow($0.personalPhoto) } as Any)
                case "fallback": trace.append((data as? CachedUserData).map { photoCacheRow($0.fallbackPhoto) } as Any)
                case "group": trace.append(photoImageRow((data as? CachedGroupData)?.photo))
                case "channel": trace.append(photoImageRow((data as? CachedChannelData)?.photo))
                default: throw CocoaError(.featureUnsupported)
                }
            case "peer", "files":
                let sizes = try host.first(account.postbox.transaction { $0.getPeer(peer())?.profileImageRepresentations })
                if op == "peer" { trace.append(sizes.map(photoRows) as Any) }
                else { trace.append(sizes?.map { stored($0.resource.id) } as Any) }
            case "store":
                let row = action["resource"] as! PhotoFields
                let id = row["spec"] == nil ? photoLocal(row).id : photoCloud(row).id
                box.storeResourceData(id, data: Data(action["bytes"] as! [UInt8]), synchronous: true)
            case "cloud":
                trace.append((action["resources"] as! [PhotoFields]).map { stored(photoCloud($0).id) })
            case "payloads":
                trace.append(engine.payloads(action["method"] as! String).map { Array($0) })
            case "remove":
                trace.append(try host.terminal(_internal_removeAccountPhoto(account: account,
                    reference: (action["reference"] as? PhotoFields).map(photoReference), fallback: action["fallback"] as! Bool)))
            case "existing":
                let sizes = (action["sizes"] as! [PhotoFields]).map { photoSize($0, resource: photoCloud($0)) }
                let videos = (action["videos"] as! [PhotoFields]).map { row -> TelegramMediaImage.VideoRepresentation in
                    let width = row["width"] as! Int32
                    return .init(dimensions: PixelDimensions(width: width, height: width), resource: photoCloud(row), startTimestamp: row["start"] as? Double)
                }
                let values = Atomic<[Any]>(value: [])
                let request = _internal_updatePeerPhotoExisting(account: account, reference: photoReference(action["reference"] as! PhotoFields),
                    representations: sizes, videoRepresentations: videos)
                let done = try host.terminal(request |> beforeNext { image in _ = values.modify { $0 + [photoImageRow(image)] } })
                trace.append([done, values.with { $0 }] as [Any])
            case "account", "contact", "mutate":
                let resource = (action["resource"] as? PhotoFields).map(photoLocal)
                let video = (action["video"] as? PhotoFields).map(photoLocal)
                let markup = (action["markup"] as? PhotoFields).map(photoMarkup)
                let mapped = Atomic<[Any]>(value: [])
                let mapper: (MediaResource, [PhotoSize]) -> Signal<[Int: Data], NoError> = { source, sizes in
                    let row = [(source as? LocalFileMediaResource)?.fileId as Any, photoRows(sizes)] as [Any]
                    _ = mapped.modify { $0 + [row] }
                    let bytes = action["mapped"] as! [[UInt8]]
                    return .single(Dictionary(uniqueKeysWithValues: bytes.enumerated().map { ($0.offset, Data($0.element)) }))
                }
                let request: Signal<UpdatePeerPhotoStatus, UploadPeerPhotoError>
                switch op {
                case "account":
                    request = _internal_updateAccountPhoto(account: account, resource: resource, videoResource: video,
                        videoStartTimestamp: action["start"] as? Double, markup: markup, fallback: action["fallback"] as! Bool, mapResourceToAvatarSizes: mapper)
                case "contact":
                    let mode: SetCustomPeerPhotoMode
                    switch action["mode"] as! String {
                    case "custom": mode = .custom
                    case "suggest": mode = .suggest
                    case "both": mode = .customAndSuggest
                    default: throw CocoaError(.featureUnsupported)
                    }
                    request = _internal_updateContactPhoto(account: account, peerId: peer(), resource: resource, videoResource: video,
                        videoStartTimestamp: action["start"] as? Double, markup: markup, mode: mode, mapResourceToAvatarSizes: mapper)
                default:
                    request = _internal_updatePeerPhoto(postbox: account.postbox, network: account.network, stateManager: nil,
                        accountPeerId: account.peerId, peerId: peer(), photo: resource.map { .single(UploadedPeerPhotoData.withResource($0)) },
                        markup: markup, mapResourceToAvatarSizes: mapper)
                }
                let values = Atomic<[Any]>(value: [])
                let done = try host.terminal(request |> beforeNext { status in
                    if case let .complete(sizes) = status { _ = values.modify { $0 + [photoRows(sizes)] } }
                })
                trace.append([done, values.with { $0 }, mapped.with { $0 }] as [Any])
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: scripts.keys.map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
