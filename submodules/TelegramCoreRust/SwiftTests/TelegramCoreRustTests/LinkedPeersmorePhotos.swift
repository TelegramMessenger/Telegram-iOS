#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias PeersmoreRow = [String: Any]

private func peersmorePhotoOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peersmorePhotoPeer(_ row: PeersmoreRow) throws -> Peer {
    let id = PeerId((row["id"] as! NSNumber).int64Value)
    let number = id.id._internalGetInt64Value()
    let sizes = [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 80, height: 80),
        resource: CloudPeerPhotoSizeMediaResource(datacenterId: 2, photoId: 300 + number % 100, sizeSpec: .small, volumeId: nil, localId: nil),
        progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)]
    let hashed = row["hash"] as? Bool ?? true
    switch row["kind"] as! String {
    case "user", "bot":
        return TelegramUser(id: id, accessHash: hashed ? .personal(number + 1000) : nil, firstName: "User", lastName: nil, username: nil,
            phone: nil, photo: sizes, botInfo: row["kind"] as! String == "bot" ? BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil) : nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: sizes, participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(number + 2000), title: "Channel", username: nil, photo: sizes,
            creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil,
            linkedCommunityId: nil)
    case "community":
        return TelegramCommunity(id: id, accessHash: .personal(number + 2000), title: "Community", photo: sizes, creationDate: 1,
            participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func peersmorePhotoImage(_ video: Int64) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: video), representations: [],
        videoRepresentations: [.init(dimensions: PixelDimensions(width: 320, height: 320), resource: LocalFileMediaResource(fileId: video),
            startTimestamp: nil)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func peersmorePhotoCached(_ value: CachedPeerProfilePhoto) -> Any {
    switch value {
    case .unknown: return "unknown"
    case let .known(image): return peersmorePhotoOptional(image.map { $0.imageId.id })
    }
}

private func peersmorePhotoMode(_ value: Any?) -> SetCustomPeerPhotoMode? {
    switch value as? String {
    case "custom": return .custom
    case "suggest": return .suggest
    case "both": return .customAndSuggest
    default: return nil
    }
}

func observeLinkedPeersmorePhotos(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, list) in replies {
            engine.enqueue(method, list.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let box = account.postbox.mediaBox
        let running = DisposableSet()
        defer { running.dispose() }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func local(_ value: PeersmoreRow) -> LocalFileMediaResource {
            let resource = LocalFileMediaResource(fileId: (value["id"] as! NSNumber).int64Value)
            box.storeResourceData(resource.id, data: Data(value["bytes"] as! [UInt8]), synchronous: true)
            return resource
        }
        for action in input["actions"] as! [PeersmoreRow] {
            func peerId() -> PeerId { PeerId((action["peer"] as! NSNumber).int64Value) }
            switch action["op"] as! String {
            case "seed":
                let peers = try (action["rows"] as! [PeersmoreRow]).map(peersmorePhotoPeer)
                try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                }
            case "cache":
                let data: CachedPeerData
                let video = (action["video"] as? NSNumber).map { peersmorePhotoImage($0.int64Value) }
                switch action["kind"] as! String {
                case "user": data = CachedUserData()
                case "group": data = CachedGroupData().withUpdatedPhoto(video)
                case "channel": data = CachedChannelData().withUpdatedPhoto(video)
                case "community": data = CachedCommunityData()
                default: throw CocoaError(.featureUnsupported)
                }
                let id = peerId()
                try transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in data })
                }
            case "upload", "remove":
                var photo: Signal<UploadedPeerPhotoData, NoError>?
                if let value = action["photo"] as? PeersmoreRow {
                    let resource = local(value)
                    if value["ready"] as? Bool == true {
                        photo = .single(UploadedPeerPhotoData.withResource(resource))
                    } else {
                        photo = _internal_uploadedPeerPhoto(postbox: account.postbox, network: account.network, resource: resource)
                    }
                }
                var video: Signal<UploadedPeerPhotoData?, NoError>?
                if let value = action["video"] as? PeersmoreRow {
                    let manager = value["direct"] as? Bool == true ? nil : account.messageMediaPreuploadManager
                    video = _internal_uploadedPeerVideo(postbox: account.postbox, network: account.network,
                        messageMediaPreuploadManager: manager, resource: local(value))
                    |> map(Optional.init)
                }
                var markup: UploadPeerPhotoMarkup?
                if let emoji = action["emoji"] as? NSNumber {
                    markup = .emoji(fileId: emoji.int64Value, backgroundColors: [1])
                }
                let request = _internal_updatePeerPhoto(postbox: account.postbox, network: account.network, stateManager: nil,
                    accountPeerId: account.peerId, peerId: peerId(), photo: photo, video: video,
                    videoStartTimestamp: action["start"] as? Double, markup: markup, fallback: action["fallback"] as? Bool ?? false,
                    customPeerPhotoMode: peersmorePhotoMode(action["mode"]), mapResourceToAvatarSizes: { _, _ in .single([:]) })
                let values = Atomic<[Any]>(value: [])
                let reported = request |> beforeNext { status in
                    switch status {
                    case let .progress(progress):
                        _ = values.modify { $0 + [Int((progress * 100).rounded())] }
                    case let .complete(sizes):
                        _ = values.modify { $0 + [["complete", sizes.count] as [Any]] }
                    }
                }
                if let wait = action["wait"] as? [Any] {
                    running.add(reported.start())
                    let method = wait[0] as! String
                    let count = (wait[1] as! NSNumber).intValue
                    let issued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count >= count }, object: nil)
                    let requested = XCTWaiter.wait(for: [issued], timeout: 20) == .completed
                    trace.append([requested, values.with { $0 }] as [Any])
                } else {
                    let done = try host.terminal(reported)
                    trace.append([done, values.with { $0 }] as [Any])
                }
            case "existing":
                let values = Atomic<[Any]>(value: [])
                let request = _internal_updatePeerPhotoExisting(account: account,
                    reference: .cloud(imageId: (action["id"] as! NSNumber).int64Value, accessHash: 5, fileReference: nil),
                    representations: [], videoRepresentations: [])
                let done = try host.terminal(request |> beforeNext { image in
                    _ = values.modify { $0 + [peersmorePhotoOptional(image.map { $0.imageId.id })] }
                })
                trace.append([done, values.with { $0 }] as [Any])
            case "read":
                let id = peerId()
                trace.append(try transaction { transaction -> Any in
                    let cached: Any
                    switch transaction.getPeerCachedData(peerId: id) {
                    case let data as CachedUserData:
                        cached = [peersmorePhotoCached(data.photo), peersmorePhotoCached(data.personalPhoto),
                            peersmorePhotoCached(data.fallbackPhoto)] as [Any]
                    case let data as CachedGroupData: cached = ["group", peersmorePhotoOptional(data.photo.map { $0.imageId.id })] as [Any]
                    case let data as CachedChannelData: cached = ["channel", peersmorePhotoOptional(data.photo.map { $0.imageId.id })] as [Any]
                    case .some: cached = "other"
                    case nil: cached = NSNull()
                    }
                    let photos = transaction.getPeer(id).map { peer in
                        peer.profileImageRepresentations.compactMap { ($0.resource as? CloudPeerPhotoSizeMediaResource)?.photoId }
                    }
                    return [cached, peersmorePhotoOptional(photos)] as [Any]
                })
            case "stored":
                let number = (action["id"] as! NSNumber).int64Value
                let id = (action["spec"] as? String).map { spec in
                    CloudPhotoSizeMediaResource(datacenterId: 2, photoId: number, accessHash: number + 1, sizeSpec: spec, size: nil,
                        fileReference: nil).id
                } ?? LocalFileMediaResource(fileId: number).id
                box.dataQueue.sync {}
                if let path = box.completedResourceStoragePath(id: id), let data = MediaBoxContent.read(path: path) {
                    trace.append(Array(data))
                } else {
                    trace.append(NSNull())
                }
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
