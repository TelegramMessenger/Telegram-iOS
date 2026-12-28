#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private let linkedPackCodec = linkedFlat(
    linkedPostbox(StickerPackReference.self, { StickerPackReference(decoder: $0) }),
    TelegramCore_StickerPackReference.self,
    { (value: StickerPackReference, builder) in value.encodeToFlatBuffers(builder: &builder) },
    { try StickerPackReference(flatBuffersObject: $0) }
)

private let linkedFileAttributeTypes: [String: LinkedCodec] = [
    "pack": linkedPackCodec,
    "packFlat": LinkedCodec(
        decode: { _ in throw CocoaError(.featureUnsupported) },
        encode: { value in
            var builder = FlatBufferBuilder(initialSize: 1024)
            let offset = (value as! StickerPackReference).encodeToFlatBuffers(builder: &builder)
            builder.finish(offset: offset)
            return builder.data
        },
        unflat: linkedPackCodec.unflat
    ),
    "packJson": linkedCodable(StickerPackReference.self),
    "mask": linkedPostbox(StickerMaskCoords.self, { StickerMaskCoords(decoder: $0) }),
    "attribute": linkedFlat(
        linkedPostbox(TelegramMediaFileAttribute.self, { TelegramMediaFileAttribute(decoder: $0) }),
        TelegramCore_TelegramMediaFileAttribute.self,
        { (value: TelegramMediaFileAttribute, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaFileAttribute(flatBuffersObject: $0) }
    ),
    "display": linkedPostbox(TelegramMediaVideoDisplayMetadata.self, { TelegramMediaVideoDisplayMetadata(decoder: $0) })
]

private func linkedPackMatrix(_ tables: [String]) throws -> Any {
    let checked = flatBuffers_checkedGet
    flatBuffers_checkedGet = false
    defer { flatBuffers_checkedGet = checked }
    let values = try tables.map { hex -> StickerPackReference in
        try linkedPackCodec.unflat!(linkedData(hex)) as! StickerPackReference
    }
    return [
        "names": values.map { "\($0)" },
        "matrix": values.map { lhs in values.map { rhs in lhs == rhs ? "1" : "0" }.joined() }
    ]
}

private func linkedAttributeData(_ tables: [String]) -> Any {
    tables.map { hex in
        (try? TelegramMediaFileAttribute(flatBuffersData: linkedData(hex))).map { linkedHex(linkedRecord($0.encode)) } ?? "error"
    }
}

func observeLinkedCodecFileAttributes(_ input: [String: Any]) throws -> Any {
    if let tables = input["packMatrix"] as? [String] {
        return try linkedPackMatrix(tables)
    }
    if let tables = input["attributeData"] as? [String] {
        return linkedAttributeData(tables)
    }
    return try linkedCodecRun(input, linkedFileAttributeTypes)
}
#endif
