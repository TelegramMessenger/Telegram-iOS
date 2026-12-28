#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedInfoFields(_ info: StickerPackCollectionInfo.Accessor) -> [String: Any] {
    [
        "id": linkedDump(info.id),
        "accessHash": info.accessHash,
        "flags": info.flags.rawValue,
        "title": info.title,
        "shortName": info.shortName,
        "hash": info.hash,
        "thumbnail": linkedDump(info.immediateThumbnailData as Any),
        "thumbnailFileId": linkedDump(info.thumbnailFileId as Any),
        "count": info.count,
        "hasThumbnail": info.hasThumbnail,
        "dimensions": info.thumbnailDimensions.map { [$0.width, $0.height] as Any } ?? NSNull()
    ]
}

private func linkedInfoTable(_ value: StickerPackCollectionInfo) -> StickerPackCollectionInfo.Accessor {
    var builder = FlatBufferBuilder(initialSize: 1024)
    let offset = value.encodeToFlatBuffers(builder: &builder)
    builder.finish(offset: offset)
    let data = builder.data
    var buffer = ByteBuffer(data: data)
    return StickerPackCollectionInfo.Accessor(FlatBuffers_getRoot(byteBuffer: &buffer) as TelegramCore_StickerPackCollectionInfo, data)
}

private func linkedPackCodecs() -> [String: LinkedCodec] {
    var info = linkedFlat(
        linkedPostbox(StickerPackCollectionInfo.self),
        TelegramCore_StickerPackCollectionInfo.self,
        { (value: StickerPackCollectionInfo, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try StickerPackCollectionInfo(flatBuffersObject: $0) }
    )
    info.probe = { value, input in
        let value = value as! StickerPackCollectionInfo
        let object = StickerPackCollectionInfo.Accessor(value)
        let table = linkedInfoTable(value)
        let other = StickerPackCollectionInfo(decoder: linkedDecoder(linkedData((input["records"] as! [String])[0])))
        let otherTable = linkedInfoTable(other)
        return [
            "object": linkedInfoFields(object),
            "table": linkedInfoFields(table),
            "parsed": [object._parse() == value, table._parse() == value],
            "accessors": [object == StickerPackCollectionInfo.Accessor(other), table == otherTable, object == otherTable, table == StickerPackCollectionInfo.Accessor(other)],
            "copied": StickerPackCollectionInfoFlags(value.flags).rawValue
        ] as [String: Any]
    }
    var item = linkedPostbox(StickerPackItem.self)
    item.probe = { value, _ in
        let value = value as! StickerPackItem
        return [
            "keys": value.getStringRepresentationsOfIndexKeys(),
            "file": linkedDump(value.file.fileId),
            "placeholder": value.hasMalformedFilePlaceholder
        ] as [String: Any]
    }
    var featured = linkedCodable(FeaturedStickerPackItem.self)
    featured.probe = { value, _ in
        let value = value as! FeaturedStickerPackItem
        return [
            "info": linkedDump(value.info.id),
            "items": value.topItems.map { linkedDump($0.file.fileId) },
            "unread": value.unread
        ] as [String: Any]
    }
    var cached = linkedCodable(CachedStickerPack.self)
    cached.probe = { value, _ in
        let value = value as! CachedStickerPack
        return [
            "info": value.info.map { linkedDump($0.id) } ?? NSNull(),
            "items": value.items.map { linkedDump($0.file.fileId) },
            "hash": value.hash
        ] as [String: Any]
    }
    return ["info": info, "item": item, "featured": featured, "cached": cached]
}

private func linkedKey(_ key: ValueBoxKey) -> String {
    linkedHex(Data(bytes: key.memory, count: key.length))
}

private func linkedPackMade(_ input: [String: Any]) throws -> Any {
    switch input["made"] as! String {
    case "keys":
        let id = (input["id"] as! NSNumber).int64Value
        let featured = FeaturedStickerPackItemId(id)
        let parsed = FeaturedStickerPackItemId(MemoryBuffer(data: linkedData(input["raw"] as! String)))
        return [
            linkedHex(featured.rawValue.makeData()),
            featured.packId,
            parsed.packId,
            linkedKey(CachedStickerPack.cacheKey(ItemCollectionId(namespace: 1, id: id))),
            linkedKey(CachedStickerPack.cacheKey(shortName: "ab"))
        ] as [Any]
    case "rebuilt":
        let records = (input["records"] as! [String]).map(linkedData)
        let item = StickerPackItem(decoder: linkedDecoder(records[0]))
        let info = StickerPackCollectionInfo(decoder: linkedDecoder(records[1]))
        let file = item.file._parse()
        let remade = StickerPackItem(index: item.index, file: file, indexKeys: item.indexKeys)
        let serialized = linkedRecord { remade.encode($0) }
        let table = linkedDecoder(serialized).decodeDataForKey("fd")!
        let fromTable = StickerPackItem(index: item.index, serializedFile: table, indexKeys: item.indexKeys)
        let broken = StickerPackItem(index: item.index, serializedFile: Data([1, 2, 3]), indexKeys: [])
        let featured = FeaturedStickerPackItem(info: StickerPackCollectionInfo.Accessor(info), topItems: [remade], unread: true)
        let cached = CachedStickerPack(info: info, items: [remade], hash: 4)
        let empty = CachedStickerPack(info: nil, items: [], hash: 5)
        let encoder = AdaptedPostboxEncoder()
        return [
            "item": linkedHex(serialized),
            "fromTable": fromTable.map { linkedHex(linkedRecord($0.encode)) as Any } ?? NSNull(),
            "broken": broken == nil,
            "featured": linkedHex(try encoder.encode(featured)),
            "cached": linkedHex(try encoder.encode(cached)),
            "empty": linkedHex(try encoder.encode(empty))
        ] as [String: Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedCodecPacks(_ input: [String: Any]) throws -> Any {
    if input["made"] != nil {
        _ = contractLogger
        initializeAccountManagement()
        return try linkedPackMade(input)
    }
    return try linkedCodecRun(input, linkedPackCodecs())
}
#endif
