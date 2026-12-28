#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func msgResourcesResource(_ spec: Any?) -> TelegramMediaResource {
    let spec = spec as! [Any]
    let id = (spec[1] as! NSNumber).int64Value
    switch spec[0] as! String {
    case "local":
        return LocalFileMediaResource(fileId: id)
    case "secret":
        return LocalFileMediaResource(fileId: id, isSecretRelated: true)
    case "peerPhoto":
        return CloudPeerPhotoSizeMediaResource(datacenterId: 1, photoId: id, sizeSpec: .fullSize, volumeId: nil, localId: nil)
    default:
        return CloudDocumentMediaResource(datacenterId: 1, fileId: id, accessHash: 0, size: nil, fileReference: nil, fileName: nil)
    }
}

private func msgResourcesRepresentations(_ value: Any?) -> [TelegramMediaImageRepresentation] {
    ((value as? [[Any]]) ?? []).map { item in
        TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: (item[1] as! NSNumber).int32Value, height: (item[2] as! NSNumber).int32Value), resource: msgResourcesResource(item[0]), progressiveSizes: [], immediateThumbnailData: nil)
    }
}

private func msgResourcesFile(_ spec: [String: Any]) -> TelegramMediaFile {
    let thumbnails = ((spec["thumbs"] as? [Any]) ?? []).map { TelegramMediaFile.VideoThumbnail(dimensions: PixelDimensions(width: 1, height: 1), resource: msgResourcesResource($0)) }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: msgResourcesResource(spec["res"]), previewRepresentations: msgResourcesRepresentations(spec["previews"]), videoThumbnails: thumbnails, immediateThumbnailData: nil, mimeType: spec["mime"] as? String ?? "a/b", size: (spec["size"] as? NSNumber)?.int64Value, attributes: [], alternativeRepresentations: [])
}

private func msgResourcesImage(_ spec: [String: Any]) -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 1), representations: msgResourcesRepresentations(spec["reps"]), immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [], video: (spec["video"] as? [String: Any]).map(msgResourcesFile))
}

private func msgResourcesMedia(_ value: Any?) -> Media {
    let spec = value as! [String: Any]
    if let image = spec["image"] as? [String: Any] {
        return msgResourcesImage(image)
    }
    if let file = spec["file"] as? [String: Any] {
        return msgResourcesFile(file)
    }
    if let paid = spec["paid"] as? [Any] {
        return TelegramMediaPaidContent(amount: 1, extendedMedia: paid.map { item in
            item is String ? .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil) : .full(media: msgResourcesMedia(item))
        })
    }
    return TelegramMediaDice(emoji: "d")
}

private func msgResourcesBlock(_ value: Any, media: inout [MediaId: Media]) -> InstantPageBlock {
    let spec = value as! [Any]
    let caption = InstantPageCaption(text: .empty, credit: .empty)
    func register(_ namespace: Int32) -> MediaId {
        let id = MediaId(namespace: namespace, id: Int64(media.count + 1))
        media[id] = msgResourcesMedia(spec[1])
        return id
    }
    func blocks(_ value: Any) -> [InstantPageBlock] {
        (value as! [Any]).map { msgResourcesBlock($0, media: &media) }
    }
    switch spec[0] as! String {
    case "image":
        return .image(id: register(Namespaces.Media.LocalImage), caption: caption, url: nil, webpageId: nil, spoiler: false)
    case "video":
        return .video(id: register(Namespaces.Media.LocalFile), caption: caption, autoplay: false, loop: false, spoiler: false)
    case "audio":
        return .audio(id: register(Namespaces.Media.LocalFile), caption: caption)
    case "document":
        return .document(id: register(Namespaces.Media.LocalFile), caption: caption)
    case "collage":
        return .collage(items: blocks(spec[1]), caption: caption)
    case "slideshow":
        return .slideshow(items: blocks(spec[1]), caption: caption)
    case "details":
        return .details(title: .empty, blocks: blocks(spec[1]), expanded: false)
    case "cover":
        return .cover(msgResourcesBlock(spec[1], media: &media))
    case "postEmbed":
        return .postEmbed(url: "", webpageId: nil, avatarId: nil, author: "", date: 0, blocks: blocks(spec[1]), caption: caption)
    case "quote":
        return .blockQuote(blocks: blocks(spec[1]), caption: .empty, collapsed: false)
    case "list":
        let items = (spec[1] as! [Any]).map { item -> InstantPageListItem in
            if let kind = item as? String {
                return kind == "unknown" ? .unknown : .text(.empty, nil, nil)
            }
            return .blocks(blocks(item), nil, nil)
        }
        return .list(items: items, ordered: false)
    default:
        return .divider
    }
}

private func msgResourcesRich(_ value: Any) -> RichTextMessageAttribute {
    var media: [MediaId: Media] = [:]
    let blocks = (value as! [Any]).map { msgResourcesBlock($0, media: &media) }
    return RichTextMessageAttribute(instantPage: InstantPage(blocks: blocks, rawMedia: media, isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)
}

func observeLinkedMsgResources(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observed: [String] = []
    try host.withAccount { account, _ in
        let mediaBox = account.postbox.mediaBox
        for spec in input["seed"] as! [[Any]] {
            let resource = msgResourcesResource(spec)
            mediaBox.storeResourceData(resource.id, data: Data("\(spec[0]) \(spec[1])".utf8), synchronous: true)
        }
        for spec in (input["frames"] as? [[Any]]) ?? [] {
            let path = mediaBox.cachedRepresentationStoragePath(msgResourcesResource(spec).id, keepDuration: .general, representationId: "first-frame")
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try Data("frame \(spec[1])".utf8).write(to: URL(fileURLWithPath: path))
        }
        let force = input["force"] != nil
        let skip = input["skipPreviews"] != nil
        if let from = input["richFrom"] {
            applyMediaResourceChanges(from: msgResourcesRich(from), to: msgResourcesRich(input["richTo"]!), postbox: account.postbox, force: force, skipPreviews: skip)
        } else {
            applyMediaResourceChanges(from: msgResourcesMedia(input["from"]), to: msgResourcesMedia(input["to"]), postbox: account.postbox, force: force, skipPreviews: skip)
        }
        mediaBox.dataQueue.sync {}
        for spec in input["check"] as! [[Any]] {
            let path = mediaBox.completedResourcePath(msgResourcesResource(spec))
            observed.append(path.flatMap { try? String(contentsOfFile: $0, encoding: .utf8) } ?? "-")
        }
        for spec in (input["frames"] == nil ? [] : input["check"] as! [[Any]]) {
            let path = mediaBox.cachedRepresentationStoragePath(msgResourcesResource(spec).id, keepDuration: .general, representationId: "first-frame")
            observed.append((try? String(contentsOfFile: path, encoding: .utf8)) ?? "-")
        }
    }
    return observed
}
#endif
