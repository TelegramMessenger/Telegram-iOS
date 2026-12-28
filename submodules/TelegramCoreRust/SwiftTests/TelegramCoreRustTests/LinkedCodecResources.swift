#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
import TelegramApi
@testable import TelegramCore

private func linkedLocation(_ location: Api.InputWebFileLocation) -> String {
    let buffer = Buffer()
    location.serialize(buffer, true)
    return linkedHex(buffer.makeData())
}

private func linkedResourceProbe(_ value: Any) -> Any {
    let resource = value as! TelegramMediaResource
    var result: [String: Any] = [
        "id": resource.id.stringRepresentation,
        "size": resource.size.map { $0 as Any } ?? NSNull(),
        "empty": resource.isEqual(to: EmptyMediaResource()),
        "kind": "\(type(of: resource))"
    ]
    if resource is CloudFileMediaResource || resource is CloudDocumentSizeMediaResource || resource is CloudPhotoSizeMediaResource || resource is CloudPeerPhotoSizeMediaResource || resource is CloudStickerPackThumbnailMediaResource || resource is CloudDocumentMediaResource || type(of: resource) == LocalFileMediaResource.self {
        var builder = FlatBufferBuilder(initialSize: 1024)
        let offset = TelegramMediaResource_serialize(resource: resource, flatBuffersBuilder: &builder)!
        builder.finish(offset: offset)
        var buffer = ByteBuffer(data: builder.data)
        let table: TelegramCore_TelegramMediaResource = FlatBuffers_getRoot(byteBuffer: &buffer)
        result["tableId"] = table.id.stringRepresentation
        result["parsedId"] = (try? TelegramMediaResource_parse(flatBuffersData: builder.data))?.id.stringRepresentation ?? "error"
    }
    if let resource = resource as? SecretFileMediaResource {
        result["validKey"] = resource.key.hasValidLength
    }
    if let resource = resource as? WallpaperDataResource {
        result["sameSlugHash"] = WallpaperDataResourceId(slug: resource.slug).hashValue == resource.slug.hashValue
    }
    if let resource = resource as? WebFileReferenceMediaResource {
        result["location"] = linkedLocation(resource.apiInputLocation)
    }
    return result
}

private func linkedResourceCodec<T: TelegramMediaResource>(_ type: T.Type, _ make: @escaping (PostboxDecoder) -> T) -> LinkedCodec {
    var codec = linkedPostbox(T.self, make).probing { (value: T) in linkedResourceProbe(value) }
    codec = linkedFlat(codec, TelegramCore_TelegramMediaResource.self, { (value: T, builder) in
        TelegramMediaResource_serialize(resource: value, flatBuffersBuilder: &builder)
    }, { table in
        try TelegramMediaResource_parse(flatBuffersObject: table) as? T
    })
    return codec
}

private let linkedResourceTypes: [String: LinkedCodec] = [
    "cloudFile": linkedResourceCodec(CloudFileMediaResource.self, { CloudFileMediaResource(decoder: $0) }),
    "photoSize": linkedResourceCodec(CloudPhotoSizeMediaResource.self, { CloudPhotoSizeMediaResource(decoder: $0) }),
    "documentSize": linkedResourceCodec(CloudDocumentSizeMediaResource.self, { CloudDocumentSizeMediaResource(decoder: $0) }),
    "peerPhoto": linkedResourceCodec(CloudPeerPhotoSizeMediaResource.self, { CloudPeerPhotoSizeMediaResource(decoder: $0) }),
    "stickerThumb": linkedResourceCodec(CloudStickerPackThumbnailMediaResource.self, { CloudStickerPackThumbnailMediaResource(decoder: $0) }),
    "document": linkedResourceCodec(CloudDocumentMediaResource.self, { CloudDocumentMediaResource(decoder: $0) }),
    "localFile": linkedResourceCodec(LocalFileMediaResource.self, { LocalFileMediaResource(decoder: $0) }),
    "localReference": linkedPostbox(LocalFileReferenceMediaResource.self, { LocalFileReferenceMediaResource(decoder: $0) }).probing { (value: LocalFileReferenceMediaResource) in linkedResourceProbe(value) },
    "http": linkedPostbox(HttpReferenceMediaResource.self, { HttpReferenceMediaResource(decoder: $0) }).probing { (value: HttpReferenceMediaResource) in linkedResourceProbe(value) },
    "webFile": linkedPostbox(WebFileReferenceMediaResource.self, { WebFileReferenceMediaResource(decoder: $0) }).probing { (value: WebFileReferenceMediaResource) in linkedResourceProbe(value) },
    "secretFile": linkedPostbox(SecretFileMediaResource.self).probing { (value: SecretFileMediaResource) in linkedResourceProbe(value) },
    "empty": linkedPostbox(EmptyMediaResource.self).probing { (value: EmptyMediaResource) in
        ["id": value.id.stringRepresentation, "size": value.size.map { $0 as Any } ?? NSNull(), "empty": value.isEqual(to: EmptyMediaResource()), "hash": EmptyMediaResourceId().hashValue]
    },
    "wallpaper": linkedPostbox(WallpaperDataResource.self).probing { (value: WallpaperDataResource) in linkedResourceProbe(value) },
    "localFileJson": linkedCodable(LocalFileMediaResource.self)
]

private func linkedAlbumCover(_ input: [String: Any]) -> Any {
    let document = input["document"] as? [String: Any]
    var file: FileMediaReference?
    if let document {
        let resource: TelegramMediaResource = document["cloud"] as! Bool
            ? CloudDocumentMediaResource(datacenterId: 2, fileId: 31, accessHash: 32, size: nil, fileReference: (document["reference"] as? String).map(linkedData), fileName: nil)
            : EmptyMediaResource()
        file = .standalone(media: TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 31), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/mpeg", size: nil, attributes: [], alternativeRepresentations: []))
    }
    let cover = AlbumCoverResource(datacenterId: input["datacenter"] as! Int, file: file, title: input["title"] as! String, performer: input["performer"] as! String, isThumbnail: input["thumbnail"] as! Bool)
    let other = AlbumCoverResource(datacenterId: input["datacenter"] as! Int, file: file, title: input["title"] as! String, performer: input["performer"] as! String, isThumbnail: input["thumbnail"] as! Bool)
    return [
        "id": cover.id.stringRepresentation,
        "size": cover.size.map { $0 as Any } ?? NSNull(),
        "reference": cover.fileReference.map { linkedHex($0) as Any } ?? NSNull(),
        "location": linkedLocation(cover.apiInputLocation),
        "same": [cover.isEqual(to: cover), cover.isEqual(to: other)],
        "bytes": linkedHex(linkedRecord { cover.encode($0) })
    ]
}

private func linkedMadeResources(_ input: [String: Any]) -> Any {
    let text = input["text"] as! String
    let number = input["number"] as! Int64
    let key = SecretFileEncryptionKey(aesKey: Data(repeating: 1, count: input["keyLength"] as! Int), aesIv: Data(repeating: 2, count: 32))
    let resources: [TelegramMediaResource] = [
        LocalFileReferenceMediaResource(localFilePath: text, randomId: number),
        HttpReferenceMediaResource(url: text, size: number),
        SecretFileMediaResource(fileId: number, accessHash: number + 1, containerSize: number + 2, decryptedSize: number + 3, datacenterId: 2, key: key),
        WallpaperDataResource(slug: text)
    ]
    return resources.map { resource in
        ["bytes": linkedHex(linkedRecord { resource.encode($0) }), "probe": linkedResourceProbe(resource)] as [String: Any]
    }
}

private func linkedTableIds(_ tables: [String]) -> Any {
    let checked = flatBuffers_checkedGet
    flatBuffers_checkedGet = false
    defer { flatBuffers_checkedGet = checked }
    return tables.map { hex in
        var buffer = ByteBuffer(data: linkedData(hex))
        let table: TelegramCore_TelegramMediaResource = FlatBuffers_getRoot(byteBuffer: &buffer)
        return table.id.stringRepresentation
    }
}

func observeLinkedCodecResources(_ input: [String: Any]) throws -> Any {
    if let made = input["made"] as? [String: Any] {
        return linkedMadeResources(made)
    }
    if let tables = input["tableIds"] as? [String] {
        return linkedTableIds(tables)
    }
    if let cover = input["albumCover"] as? [String: Any] {
        return linkedAlbumCover(cover)
    }
    return try linkedCodecRun(input, linkedResourceTypes)
}
#endif
