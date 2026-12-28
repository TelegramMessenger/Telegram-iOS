#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedFetchBoxLog {
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: Any) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    var all: [Any] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }
}

private func linkedFetchBoxLong(_ value: Any?) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func linkedFetchBoxDocument(_ id: Int64) -> CloudDocumentMediaResource {
    return CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 5, size: nil, fileReference: Data([1]), fileName: nil)
}

private func linkedFetchBoxImage(_ id: Int64, video: Int64?) -> TelegramMediaImage {
    let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: linkedFetchBoxDocument(id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    let videos = video.map { [TelegramMediaImage.VideoRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: linkedFetchBoxDocument($0), startTimestamp: nil)] } ?? []
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [representation], videoRepresentations: videos, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func linkedFetchBoxFile(_ id: Int64, preview: Int64? = nil, alternative: Int64? = nil, namespace: Int32 = Namespaces.Media.CloudFile, sticker: Bool? = nil) -> TelegramMediaFile {
    let previews = preview.map { [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: linkedFetchBoxDocument($0), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)] } ?? []
    let alternatives = alternative.map { [linkedFetchBoxFile($0)] } ?? []
    let attributes: [TelegramMediaFileAttribute] = sticker.map { [.Sticker(displayText: "s", packReference: $0 ? .id(id: 600, accessHash: 601) : nil, maskData: nil)] } ?? []
    return TelegramMediaFile(fileId: MediaId(namespace: namespace, id: id), partialReference: nil, resource: linkedFetchBoxDocument(id), previewRepresentations: previews, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attributes, alternativeRepresentations: alternatives)
}

private func linkedFetchBoxMedia(_ value: Any) -> Media {
    let spec = value as! [String: Any]
    func optionalImage(_ row: [String: Any]) -> TelegramMediaImage? {
        return (row["image"] as? NSNumber).map { linkedFetchBoxImage($0.int64Value, video: nil) }
    }
    func optionalFile(_ row: [String: Any]) -> TelegramMediaFile? {
        return (row["file"] as? NSNumber).map { linkedFetchBoxFile($0.int64Value) }
    }
    switch spec["kind"] as! String {
    case "image":
        return linkedFetchBoxImage(linkedFetchBoxLong(spec["image"]), video: (spec["video"] as? NSNumber)?.int64Value)
    case "file":
        return linkedFetchBoxFile(linkedFetchBoxLong(spec["file"]), preview: (spec["preview"] as? NSNumber)?.int64Value, alternative: (spec["alternative"] as? NSNumber)?.int64Value)
    case "web":
        let page = (spec["page"] as? [String: Any]).map { row -> InstantPage in
            var media: [MediaId: Media] = [:]
            if let file = optionalFile(row) {
                media[file.fileId] = file
            }
            return InstantPage(blocks: [], rawMedia: media, isComplete: true, rtl: false, url: "u", views: nil)
        }
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 900), content: .Loaded(TelegramMediaWebpageLoadedContent(url: "u", displayUrl: "d", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: optionalImage(spec), file: optionalFile(spec), story: nil, attributes: [], instantPage: page)))
    case "game":
        return TelegramMediaGame(gameId: 1, accessHash: 2, name: "g", title: "Game", description: "d", image: optionalImage(spec), file: optionalFile(spec))
    case "updated":
        return TelegramMediaAction(action: .photoUpdated(image: optionalImage(spec)))
    case "suggested":
        return TelegramMediaAction(action: .suggestedProfilePhoto(image: optionalImage(spec)))
    case "action":
        return TelegramMediaAction(action: .historyCleared)
    default:
        return TelegramMediaContact(firstName: "a", lastName: "b", phoneNumber: "1", peerId: nil, vCardData: nil)
    }
}

private func linkedFetchBoxReference(_ spec: [String: Any]) -> MediaResourceReference {
    let id = linkedFetchBoxLong(spec["file"])
    let resource = linkedFetchBoxDocument(id)
    let file = linkedFetchBoxFile(id, namespace: spec["secret"] != nil ? Namespaces.Media.CloudSecretFile : Namespaces.Media.CloudFile)
    let peer = PeerReference.user(id: 55, accessHash: 56)
    switch spec["in"] as! String {
    case "message":
        return .media(media: .message(message: MessageReference(content: .message(peer: peer, author: nil, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 8), timestamp: 100, incoming: true, secret: false, threadId: nil)), media: file), resource: resource)
    case "lost":
        return .media(media: .message(message: MessageReference(content: .none), media: file), resource: resource)
    case "gif":
        return .media(media: .savedGif(media: file), resource: resource)
    default:
        return .standalone(resource: resource)
    }
}

private func linkedFetchBoxLocation(_ value: Any?) -> MediaResourceUserLocation {
    if let peer = value as? NSNumber {
        return .peer(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(peer.int64Value)))
    }
    return .other
}

private func linkedFetchBoxRange(_ value: [Any]) -> (Range<Int64>, MediaBoxFetchPriority) {
    let lower = (value[0] as! NSNumber).int64Value
    let upper = (value[1] as? NSNumber)?.int64Value ?? Int64.max
    return (lower ..< upper, .default)
}

func observeLinkedNetFetchBox(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        setupAccount(account)
        let log = LinkedFetchBoxLog()
        var disposables: [Disposable] = []
        defer { disposables.forEach { $0.dispose() } }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "reply":
                engine.enqueue(a[1] as! String, (a[2] as! [Any]).map { .value(Data($0 as! [UInt8])) })
            case "fetch":
                let spec = a[1] as! [String: Any]
                let reference = linkedFetchBoxReference(spec)
                let done = DispatchSemaphore(value: 0)
                let signal: Signal<FetchResourceSourceType, FetchResourceError>
                if let range = spec["range"] as? [Any] {
                    signal = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: linkedFetchBoxLocation(spec["location"]), userContentType: .other, reference: reference, range: linkedFetchBoxRange(range), reportResultStatus: true)
                } else {
                    let ranges = (spec["ranges"] as? [[Any]]).map { $0.map(linkedFetchBoxRange) }
                    signal = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: linkedFetchBoxLocation(spec["location"]), userContentType: .other, reference: reference, ranges: ranges, reportResultStatus: true)
                }
                disposables.append(signal.start(next: { source in
                    switch source {
                    case .local: log.add("local")
                    case .remote: log.add("remote")
                    }
                }, error: { _ in
                    log.add("error")
                    done.signal()
                }, completed: {
                    log.add("completed")
                    done.signal()
                }))
                if done.wait(timeout: .now() + 20) == .timedOut {
                    log.add("timeout")
                }
                trace.append(log.all)
            case "data":
                let resource = linkedFetchBoxDocument(linkedFetchBoxLong(a[1]))
                let data = try host.first(account.postbox.mediaBox.resourceData(resource) |> filter { $0.complete } |> take(1))
                trace.append(Array(try Data(contentsOf: URL(fileURLWithPath: data.path))).map { Int($0) })
            case "requests":
                trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            case "place":
                let spec = a[1] as! [String: Any]
                if let location = MediaResourceStorageLocation(userLocation: linkedFetchBoxLocation(spec["location"]), reference: linkedFetchBoxReference(spec)) {
                    trace.append([location.peerId.id._internalGetInt64Value(), location.messageId.map { $0.id as Any } ?? NSNull()] as [Any])
                } else {
                    trace.append(NSNull())
                }
            case "find":
                let found = findMediaResourceById(media: linkedFetchBoxMedia(a[1]), resourceId: linkedFetchBoxDocument(linkedFetchBoxLong(a[2])).id)
                trace.append(found.map { $0.id.stringRepresentation as Any } ?? NSNull())
            case "findInMessage":
                let media = linkedFetchBoxMedia(a[1])
                let id = MessageId(peerId: account.peerId, namespace: Namespaces.Message.Cloud, id: 3)
                let message = try host.first(account.postbox.transaction { transaction -> EngineMessage in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "m", attributes: [], media: [media])], location: .Random)
                    return EngineMessage(transaction.getMessage(id)!)
                })
                let found = findMediaResourceById(message: message, resourceId: linkedFetchBoxDocument(linkedFetchBoxLong(a[2])).id)
                trace.append(found.map { $0.id.stringRepresentation as Any } ?? NSNull())
            case "pack":
                let file = linkedFetchBoxFile(1, sticker: a[1] as? Bool)
                switch stickerPackFileReference(file) {
                case let .stickerPack(stickerPack, _):
                    if case let .id(id, _) = stickerPack {
                        trace.append(["pack", id] as [Any])
                    }
                case .standalone:
                    trace.append("standalone")
                default:
                    trace.append("other")
                }
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
