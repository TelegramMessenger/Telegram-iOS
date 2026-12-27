#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private typealias FileFields = [String: Any]

private func linkedAttribute(_ fields: FileFields) -> TelegramMediaFileAttribute {
    let encoder = PostboxEncoder()
    for (key, value) in fields {
        switch value {
        case let text as String:
            encoder.encodeString(text, forKey: key)
        case let pack as [Int64]:
            encoder.encodeObject(StickerPackReference.id(id: pack[0], accessHash: pack[1]), forKey: key)
        case let typed as FileFields:
            if let flag = typed["bool"] as? Bool {
                encoder.encodeBool(flag, forKey: key)
            } else {
                encoder.encodeDouble(typed["double"] as! Double, forKey: key)
            }
        default:
            encoder.encodeInt32(value as! Int32, forKey: key)
        }
    }
    return TelegramMediaFileAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
}

private func linkedFile(_ fields: FileFields) -> TelegramMediaFile {
    let thumbnails = (fields["thumbnails"] as! [FileFields]).map { item -> TelegramMediaFile.VideoThumbnail in
        let resource: TelegramMediaResource
        if let spec = item["spec"] as? String {
            resource = CloudDocumentSizeMediaResource(datacenterId: item["dc"] as! Int32, documentId: item["id"] as! Int64, accessHash: item["hash"] as! Int64, sizeSpec: spec, fileReference: nil)
        } else {
            resource = LocalFileMediaResource(fileId: item["id"] as! Int64)
        }
        return TelegramMediaFile.VideoThumbnail(dimensions: PixelDimensions(width: item["w"] as! Int32, height: item["h"] as! Int32), resource: resource)
    }
    return TelegramMediaFile(
        fileId: MediaId(namespace: fields["namespace"] as! Int32, id: fields["id"] as! Int64),
        partialReference: nil, resource: LocalFileMediaResource(fileId: fields["resource"] as! Int64),
        previewRepresentations: [], videoThumbnails: thumbnails, immediateThumbnailData: nil,
        mimeType: fields["mime"] as! String, size: fields["size"] as? Int64,
        attributes: (fields["attributes"] as! [FileFields]).map(linkedAttribute),
        alternativeRepresentations: (fields["alternatives"] as! [FileFields]).map(linkedFile)
    )
}

func observeLinkedFiles(_ input: [String: Any]) throws -> Any {
    let original = linkedFile(input)
    var file = original
    var observations: [Any] = []
    for action in input["actions"] as! [FileFields] {
        switch action["op"] as! String {
        case "size":
            file = file.withUpdatedSize(action["value"] as? Int64)
        case "resource":
            file = file.withUpdatedResource(LocalFileMediaResource(fileId: action["value"] as! Int64))
        case "attributes":
            file = file.withUpdatedAttributes((action["value"] as! [FileFields]).map(linkedAttribute))
        case "thumbnail":
            file = file.withUpdatedImmediateThumnailData(Data(action["value"] as! [UInt8]))
        case "original":
            file = original
        case "initialize":
            initializeAccountManagement()
        case "codable":
            file = try JSONDecoder().decode(TelegramMediaFile.self, from: JSONEncoder().encode(file))
        case "flat":
            let index = ItemCollectionItemIndex(index: action["index"] as! Int32, id: action["id"] as! Int64)
            let encoder = PostboxEncoder()
            StickerPackItem(index: index, file: file, indexKeys: []).encode(encoder)
            let decoder = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
            guard let bytes = decoder.decodeDataForKey("fd"),
                  let item = StickerPackItem(index: index, serializedFile: bytes, indexKeys: []) else {
                return NSNull()
            }
            file = item.file._parse()
        case "pass":
            observations.append([file.fileName as Any, file.indexableText as Any, file.isPass, file.isDisplayablePass] as [Any])
        case "media":
            observations.append([file.isMusic, file.isVoice, file.isVideo, file.isInstantVideo, file.preloadSize as Any, file.duration as Any, file.dimensions.map { [$0.width, $0.height] } as Any] as [Any])
        case "sticker":
            observations.append([file.isSticker, file.isStaticSticker, file.isAnimated, file.isAnimatedSticker, file.isVideoSticker, file.dimensions.map { [$0.width, $0.height] } as Any] as [Any])
        case "display":
            observations.append(file.isValidForDisplay(chatPeerId: PeerId(namespace: ._internalFromInt32Value(action["namespace"] as! Int32), id: ._internalFromInt64Value(action["id"] as! Int64))))
        case "emoji":
            observations.append([file.isCustomEmoji, file.isStaticEmoji, file.isVideoEmoji, file.isVideoSticker, file.isSticker, file.isPremiumEmoji, file.isCustomTemplateEmoji])
        case "effect":
            observations.append([file.noPremium, file.isPremiumSticker, (file.premiumEffect?.resource as? CloudDocumentSizeMediaResource)?.documentId as Any] as [Any])
        case "videos":
            observations.append(file.attributes.compactMap { attribute -> [Any]? in
                guard case let .Video(duration, dimensions, flags, preload, cover, codec, _) = attribute else { return nil }
                return [duration, dimensions.width, dimensions.height, flags.rawValue, preload as Any, cover as Any, codec as Any]
            })
        case "state":
            observations.append([
                file === original, file.fileId.namespace, file.fileId.id, (file.resource as? LocalFileMediaResource)?.fileId as Any,
                file.mimeType, file.size as Any, file.fileName as Any, file.hasLinkedStickers,
                file.immediateThumbnailData.map { Array($0) } as Any,
                file.videoThumbnails.map { [$0.dimensions.width, $0.dimensions.height] },
                file.alternativeRepresentations.map { [$0.fileId.id, $0.fileName as Any] as [Any] }
            ] as [Any])
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return observations
}
#endif
