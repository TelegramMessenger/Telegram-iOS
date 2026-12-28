#if RUST_REFERENCE
import CryptoKit
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Z5UpFields = [String: Any]

private func z5UpBytes(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func z5UpStore(_ postbox: Postbox, basePath: String, resource: TelegramMediaResource, data: Data) throws {
    let tmpPath = basePath + "/z5up-\(UUID().uuidString)"
    try data.write(to: URL(fileURLWithPath: tmpPath))
    postbox.mediaBox.moveResourceData(resource.id, fromTempPath: tmpPath)
    postbox.mediaBox.dataQueue.sync {}
}

private func z5UpLocalImage(_ id: Int64, resource: TelegramMediaResource, video: TelegramMediaFile? = nil) -> TelegramMediaImage {
    let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil)
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [rep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [], video: video)
}

private func z5UpCloudImage(_ id: Int64) -> TelegramMediaImage {
    let ref = Data([1, 2, 3])
    let res = CloudPhotoSizeMediaResource(datacenterId: 2, photoId: id, accessHash: id + 500, sizeSpec: "m", size: 3, fileReference: ref)
    let rep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: res, progressiveSizes: [], immediateThumbnailData: nil)
    return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [rep], immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: id + 500, fileReference: ref), partialReference: nil, flags: [])
}

private func z5UpLocalFile(_ id: Int64, resource: TelegramMediaResource, size: Int64? = 3, partial: PartialMediaReference? = nil, preview: [TelegramMediaImageRepresentation] = [], videoCover: TelegramMediaImage? = nil, attrs: [TelegramMediaFileAttribute] = [.FileName(fileName: "a.bin")]) -> TelegramMediaFile {
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: partial, resource: resource, previewRepresentations: preview, videoThumbnails: [], videoCover: videoCover, immediateThumbnailData: nil, mimeType: "application/octet-stream", size: size, attributes: attrs, alternativeRepresentations: [])
}

private func z5UpObserve(_ signal: Signal<PendingMessageUploadedContentResult, PendingMessageUploadError>, host: OfflineAccountCase) throws -> Z5UpFields {
    let progressCount = Atomic<Int>(value: 0)
    let contentKind = Atomic<String?>(value: nil)
    let errText = Atomic<String?>(value: nil)
    let ok = try host.terminal(signal |> beforeNext { v in
        switch v {
        case .progress:
            _ = progressCount.modify { $0 + 1 }
        case let .content(c):
            switch c.content {
            case .text: _ = contentKind.swap("text")
            case .media: _ = contentKind.swap("media")
            case .forward: _ = contentKind.swap("forward")
            case .chatContextResult: _ = contentKind.swap("chatContextResult")
            case .secretMedia: _ = contentKind.swap("secretMedia")
            case .messageScreenshot: _ = contentKind.swap("messageScreenshot")
            case .richMessage: _ = contentKind.swap("richMessage")
            }
        }
    } |> mapError { e -> PendingMessageUploadError in
        _ = errText.swap(String(describing: e))
        return e
    })
    return ["ok": ok, "hasProgress": progressCount.with { $0 > 0 }, "kind": contentKind.with { $0 } ?? NSNull(), "err": errText.with { $0 } ?? NSNull()]
}

private func z5UpRichScenario(_ account: Account, host: OfflineAccountCase) throws -> Z5UpFields {
    let peerId = PeerId(1501)
    let img1 = z5UpCloudImage(101)
    let img2 = z5UpCloudImage(102)
    let map = TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil)
    let res3 = LocalFileMediaResource(fileId: 103)
    try z5UpStore(account.postbox, basePath: account.basePath, resource: res3, data: Data([7, 8, 9]))
    let img3 = z5UpLocalImage(103, resource: res3)
    let page1 = InstantPage(blocks: [.paragraph(.plain("a"))], media: [
        MediaId(namespace: Namespaces.Media.CloudImage, id: 102): EngineMedia(img2),
        MediaId(namespace: Namespaces.Media.CloudImage, id: 101): EngineMedia(img1),
        MediaId(namespace: Namespaces.Media.LocalImage, id: 999): EngineMedia(map)
    ], isComplete: true, rtl: false, url: "", views: nil)
    let r1 = try z5UpObserve(richMessageContentToUpload(network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, messageMediaPreuploadManager: account.messageMediaPreuploadManager, forceReupload: false, peerId: peerId, instantPage: page1), host: host)
    let page2 = InstantPage(blocks: [.paragraph(.plain("b"))], media: [
        MediaId(namespace: Namespaces.Media.LocalImage, id: 103): EngineMedia(img3)
    ], isComplete: true, rtl: false, url: "", views: nil)
    let r2 = try z5UpObserve(richMessageContentToUpload(network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, messageMediaPreuploadManager: account.messageMediaPreuploadManager, forceReupload: true, peerId: peerId, instantPage: page2), host: host)
    let page3 = InstantPage(blocks: [.paragraph(.plain("c"))], media: [
        MediaId(namespace: Namespaces.Media.LocalImage, id: 998): EngineMedia(map)
    ], isComplete: true, rtl: false, url: "", views: nil)
    let r3 = try z5UpObserve(richMessageContentToUpload(network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, messageMediaPreuploadManager: account.messageMediaPreuploadManager, forceReupload: false, peerId: peerId, instantPage: page3), host: host)
    return ["r1": r1, "r2": r2, "r3": r3]
}

private func z5UpPaidAndRevalScenario(_ account: Account, host: OfflineAccountCase) throws -> Z5UpFields {
    let peerId = PeerId(1501)
    let map = TelegramMediaMap(latitude: 1.0, longitude: 2.0, heading: nil, accuracyRadius: nil, venue: nil)
    let paidRes = LocalFileMediaResource(fileId: 201)
    try z5UpStore(account.postbox, basePath: account.basePath, resource: paidRes, data: Data([1, 2, 3]))
    let paidImg = z5UpLocalImage(201, resource: paidRes)
    let paid = TelegramMediaPaidContent(amount: 5, extendedMedia: [.full(media: map), .full(media: paidImg)])
    let rPaid = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: paid, text: "p", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: nil, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)
    let cloudRes = CloudDocumentMediaResource(datacenterId: 2, fileId: 202, accessHash: 702, size: 3, fileReference: nil, fileName: "f.bin")
    let cloudFile = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 202), partialReference: nil, resource: cloudRes, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 3, attributes: [], alternativeRepresentations: [])
    let rReval = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: true, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: cloudFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: nil, attributes: [], mediaReference: .standalone(media: cloudFile), explicitPartialReference: nil)!, host: host)
    return ["paid": rPaid, "reval": rReval]
}

private func z5UpImageScenario(_ account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Z5UpFields {
    let peerId = PeerId(1501)
    let missingRes = LocalFileMediaResource(fileId: 300)
    account.postbox.mediaBox.fetchResource = { _, _, _ in
        return .fail(.generic)
    }
    let rFetchErr = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: z5UpLocalImage(300, resource: missingRes), text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: nil, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)
    account.postbox.mediaBox.fetchResource = nil

    let imgBytes = Data([11, 12, 13])
    let res1 = LocalFileMediaResource(fileId: 301)
    try z5UpStore(account.postbox, basePath: account.basePath, resource: res1, data: imgBytes)
    let localImg1 = z5UpLocalImage(301, resource: res1)
    let otherImg = z5UpCloudImage(302)
    let hash1 = Data(Insecure.MD5.hash(data: imgBytes))
    let msgId = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 10)
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        storeCachedSentMediaReference(transaction: transaction, key: .image(hash: hash1), media: localImg1)
        let paid = TelegramMediaPaidContent(amount: 5, extendedMedia: [.full(media: otherImg), .full(media: localImg1)])
        _ = transaction.addMessages([StoreMessage(id: msgId, customStableId: nil, globallyUniqueId: 301, groupingKey: nil, threadId: nil, timestamp: 1000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "", attributes: [OutgoingMessageInfoAttribute(uniqueId: 301, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)], media: [paid])], location: .Random)
    })
    let rCacheAndPaid = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: { _, _, ref, _ in .single(ref) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: localImg1, text: "sp", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: msgId, attributes: [MediaSpoilerMessageAttribute()], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let emptyImg = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 303), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    let rEmptyTransform = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: { _, _, _, _ in .single(.standalone(media: emptyImg)) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: true, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: localImg1, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: msgId, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let resPhoto = LocalFileMediaResource(fileId: 304)
    let resVideo = LocalFileMediaResource(fileId: 305)
    var photoBytes = Data(repeating: 21, count: 16 * 1024)
    photoBytes.append(Data([22, 23, 24]))
    var videoBytes = Data(repeating: 31, count: 16 * 1024)
    videoBytes.append(Data([32, 33, 34]))
    try z5UpStore(account.postbox, basePath: account.basePath, resource: resPhoto, data: photoBytes)
    try z5UpStore(account.postbox, basePath: account.basePath, resource: resVideo, data: videoBytes)
    let vidFile = z5UpLocalFile(305, resource: resVideo, size: Int64(videoBytes.count))
    let livePhoto = z5UpLocalImage(304, resource: resPhoto, video: vidFile)
    let rLivePhoto = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: true, isGrouped: true, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: livePhoto, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: nil, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let rBadReply = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: true, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: localImg1, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: nil, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    return ["fetchErr": rFetchErr, "cacheAndPaid": rCacheAndPaid, "emptyTransform": rEmptyTransform, "livePhoto": rLivePhoto, "badReply": rBadReply]
}

private func z5UpFileScenario(_ account: Account, host: OfflineAccountCase) throws -> Z5UpFields {
    let peerId = PeerId(1501)
    let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(55))
    let coverRes = LocalFileMediaResource(fileId: 401)
    let thumbRes = LocalFileMediaResource(fileId: 402)
    try z5UpStore(account.postbox, basePath: account.basePath, resource: coverRes, data: Data([41, 42, 43]))
    try z5UpStore(account.postbox, basePath: account.basePath, resource: thumbRes, data: Data([44, 45, 46]))
    let coverImg = z5UpLocalImage(401, resource: coverRes)
    let thumbRep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: thumbRes, progressiveSizes: [], immediateThumbnailData: nil)

    let filePath = account.basePath + "/z5-ref-file.bin"
    try Data([51, 52, 53]).write(to: URL(fileURLWithPath: filePath))
    let refRes = LocalFileReferenceMediaResource(localFilePath: filePath, randomId: 403, size: 3)
    try z5UpStore(account.postbox, basePath: account.basePath, resource: refRes, data: Data([51, 52, 53]))

    let cloudCachedFile = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 404), partialReference: .savedGif, resource: CloudDocumentMediaResource(datacenterId: 2, fileId: 404, accessHash: 904, size: 3, fileReference: Data([9]), fileName: "c.bin"), previewRepresentations: [], videoThumbnails: [], videoCover: coverImg, immediateThumbnailData: nil, mimeType: "video/mp4", size: 3, attributes: [], alternativeRepresentations: [])
    let localNonCloudFile = z5UpLocalFile(405, resource: refRes, size: nil, partial: .savedGif, preview: [thumbRep], videoCover: coverImg, attrs: [.FileName(fileName: "big.bin"), .hintFileIsLarge])

    let hashCached = Data([1, 1, 1, 1])
    let hashNonCloud = Data([2, 2, 2, 2])
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        storeCachedSentMediaReference(transaction: transaction, key: .file(hash: hashCached), media: cloudCachedFile)
        storeCachedSentMediaReference(transaction: transaction, key: .file(hash: hashNonCloud), media: localNonCloudFile)
    })

    let auxCached = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(hashCached) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    let rCachedCoverPartial = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: auxCached, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: localNonCloudFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: nil, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let auxNonCloud = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(hashNonCloud) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    let rNonCloudHintPartial = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: auxNonCloud, transformOutgoingMessageMedia: { _, _, _, _ in .single(nil) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: true, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: localNonCloudFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: AutoclearTimeoutMessageAttribute(timeout: 15, countdownBeginTime: nil), messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 20), attributes: [OutgoingMessageInfoAttribute(uniqueId: 405, flags: [.transformedMedia], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let msgPaid1 = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 21)
    let msgPaid2 = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 22)
    let otherFile = z5UpLocalFile(406, resource: refRes)
    let plainFile = z5UpLocalFile(407, resource: refRes)
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        let paidWithPreview = TelegramMediaPaidContent(amount: 5, extendedMedia: [.full(media: otherFile), .full(media: plainFile), .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)])
        let paidFull = TelegramMediaPaidContent(amount: 5, extendedMedia: [.full(media: plainFile)])
        _ = transaction.addMessages([
            StoreMessage(id: msgPaid1, customStableId: nil, globallyUniqueId: 406, groupingKey: nil, threadId: nil, timestamp: 1000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "", attributes: [OutgoingMessageInfoAttribute(uniqueId: 406, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)], media: [paidWithPreview]),
            StoreMessage(id: msgPaid2, customStableId: nil, globallyUniqueId: 407, groupingKey: nil, threadId: nil, timestamp: 1001, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "", attributes: [OutgoingMessageInfoAttribute(uniqueId: 407, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil)], media: [paidFull])
        ], location: .Random)
    })

    let rPaidPreview = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: { _, _, ref, _ in .single(ref) |> delay(0.15, queue: Queue.concurrentDefaultQueue()) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: plainFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: msgPaid1, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let rPaidFull = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: { _, _, ref, _ in .single(ref) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: plainFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: msgPaid2, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let rTransformNil = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: { _, _, _, _ in .single(nil) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: plainFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: msgPaid2, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let rTransformNonFile = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: { _, _, _, _ in .single(.standalone(media: coverImg)) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: plainFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: msgPaid2, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let rSecretPending = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: account.auxiliaryMethods, transformOutgoingMessageMedia: { _, _, _, _ in .single(nil) |> delay(0.15, queue: Queue.concurrentDefaultQueue()) }, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: secretId, media: plainFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: msgPaid2, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    let rNonCloudFallback = try z5UpObserve(mediaContentToUpload(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, auxiliaryMethods: auxNonCloud, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, revalidationContext: account.mediaReferenceRevalidationContext, forceReupload: false, isGrouped: false, passFetchProgress: false, forceNoBigParts: false, peerId: peerId, media: plainFile, text: "", autoremoveMessageAttribute: nil, autoclearMessageAttribute: nil, messageId: nil, attributes: [], mediaReference: nil, explicitPartialReference: nil)!, host: host)

    return [
        "cachedCoverPartial": rCachedCoverPartial,
        "nonCloudHintPartial": rNonCloudHintPartial,
        "paidPreview": rPaidPreview,
        "paidFull": rPaidFull,
        "transformNil": rTransformNil,
        "transformNonFile": rTransformNonFile,
        "secretPending": rSecretPending,
        "nonCloudFallback": rNonCloudFallback
    ]
}

func observeLinkedZ5UploadedContent(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var out: Any = NSNull()
    try host.withAccount { account, engine in
        try host.seedUsers((input["users"] as? [NSNumber] ?? []).map { $0.int64Value }, in: account)
        for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, values.map { value in
                if let message = value as? String { return .error(message) }
                return .value(z5UpBytes(value))
            })
        }
        if input["acceptParts"] as? Bool == true {
            let slowBytes = (input["slowPart"] as? [NSNumber]).map { Data($0.map { $0.uint8Value }) }
            let medBytes = (input["medPart"] as? [NSNumber]).map { Data($0.map { $0.uint8Value }) }
            for method in ["upload.saveFilePart", "upload.saveBigFilePart"] {
                engine.route(method) { payload in
                    let ok = Data([0xb5, 0x75, 0x72, 0x99])
                    if let slowBytes, payload.range(of: slowBytes) != nil {
                        return .after(DispatchGroup(), delay: .milliseconds(450), ok)
                    }
                    if let medBytes, payload.range(of: medBytes) != nil {
                        return .after(DispatchGroup(), delay: .milliseconds(200), ok)
                    }
                    return .value(ok)
                }
            }
        }
        switch input["op"] as! String {
        case "rich":
            out = try z5UpRichScenario(account, host: host)
        case "paidReval":
            out = try z5UpPaidAndRevalScenario(account, host: host)
        case "image":
            out = try z5UpImageScenario(account, engine: engine, host: host)
        case "file":
            out = try z5UpFileScenario(account, host: host)
        default:
            out = NSNull()
        }
    }
    return out
}
#endif
