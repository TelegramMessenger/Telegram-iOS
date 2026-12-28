#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedOptional(_ value: Any?) -> Any {
    value.map(linkedDump) ?? NSNull()
}

private func linkedNames(_ flags: [(String, Bool)]) -> [String] {
    flags.filter { $0.1 }.map { $0.0 }
}

private func linkedFileFacts(_ file: TelegramMediaFile) -> [String: Any] {
    [
        "flags": linkedNames([
            ("sticker", file.isSticker), ("staticSticker", file.isStaticSticker), ("staticEmoji", file.isStaticEmoji),
            ("displayablePass", file.isDisplayablePass), ("pass", file.isPass), ("video", file.isVideo),
            ("instantVideo", file.isInstantVideo), ("animated", file.isAnimated), ("animatedSticker", file.isAnimatedSticker),
            ("premiumSticker", file.isPremiumSticker), ("noPremium", file.noPremium), ("videoSticker", file.isVideoSticker),
            ("customEmoji", file.isCustomEmoji), ("templateEmoji", file.isCustomTemplateEmoji), ("premiumEmoji", file.isPremiumEmoji),
            ("videoEmoji", file.isVideoEmoji), ("linkedStickers", file.hasLinkedStickers), ("music", file.isMusic), ("voice", file.isVoice)
        ]),
        "name": linkedOptional(file.fileName),
        "text": linkedOptional(file.indexableText),
        "preload": linkedOptional(file.preloadSize),
        "effect": linkedOptional(file.premiumEffect?.resource.id.stringRepresentation)
    ]
}

private func linkedAccessorFacts(_ file: TelegramMediaFile.Accessor) -> [String: Any] {
    [
        "flags": linkedNames([
            ("sticker", file.isSticker), ("staticSticker", file.isStaticSticker), ("staticEmoji", file.isStaticEmoji),
            ("video", file.isVideo), ("instantVideo", file.isInstantVideo), ("animated", file.isAnimated),
            ("animatedSticker", file.isAnimatedSticker), ("premiumSticker", file.isPremiumSticker), ("noPremium", file.noPremium),
            ("videoSticker", file.isVideoSticker), ("customEmoji", file.isCustomEmoji), ("templateEmoji", file.isCustomTemplateEmoji),
            ("hardcodedTemplate", file.internal_isHardcodedTemplateEmoji), ("premiumEmoji", file.isPremiumEmoji),
            ("videoEmoji", file.isVideoEmoji), ("linkedStickers", file.hasLinkedStickers), ("music", file.isMusic), ("voice", file.isVoice)
        ]),
        "id": linkedDump(file.id),
        "name": linkedOptional(file.fileName),
        "preload": linkedOptional(file.preloadSize),
        "effect": linkedOptional(file.premiumEffect?.resource.id.stringRepresentation),
        "alt": linkedOptional(file.customEmojiAlt),
        "display": linkedOptional(file.stickerDisplayText),
        "dimensions": linkedOptional(file.dimensions.map { [$0.width, $0.height] }),
        "thumbnail": linkedOptional(file.immediateThumbnailData)
    ]
}

private func linkedTableAccessor(_ file: TelegramMediaFile) -> TelegramMediaFile.Accessor {
    var builder = FlatBufferBuilder(initialSize: 1024)
    let offset = file.encodeToFlatBuffers(builder: &builder)
    builder.finish(offset: offset)
    let data = builder.data
    var buffer = ByteBuffer(data: data)
    let table: TelegramCore_TelegramMediaFile = FlatBuffers_getRoot(byteBuffer: &buffer)
    return TelegramMediaFile.Accessor(table, data)
}

private func linkedFileProbe(_ file: TelegramMediaFile, _ input: [String: Any]) throws -> Any {
    var builder = FlatBufferBuilder(initialSize: 1024)
    let offset = file.encodeToFlatBuffers(builder: &builder)
    builder.finish(offset: offset)
    var buffer = ByteBuffer(data: builder.data)
    let table = linkedTableAccessor(file)
    let verified = TelegramMediaFile.Accessor(verifying: &buffer, data: builder.data, source: "codec")!
    let wrapped = TelegramMediaFile.Accessor(file)
    let copy = TelegramMediaFile(decoder: linkedDecoder(linkedRecord { file.encode($0) }))
    return [
        "file": linkedFileFacts(file),
        "wrapped": linkedAccessorFacts(wrapped),
        "table": linkedAccessorFacts(table),
        "verified": linkedAccessorFacts(verified),
        "parsed": linkedHex(linkedRecord { table._parse().encode($0) }),
        "parsedWrapped": wrapped._parse() === file,
        "foreign": [
            file.isEqual(to: TelegramMediaImage(imageId: file.fileId, representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])),
            file.isSemanticallyEqual(to: TelegramMediaImage(imageId: file.fileId, representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
        ],
        "accessorSame": [
            wrapped == wrapped,
            wrapped == TelegramMediaFile.Accessor(copy),
            table == linkedTableAccessor(copy),
            table == wrapped,
            wrapped == table
        ]
    ]
}

private func linkedFileUpdates(_ file: TelegramMediaFile) -> Any {
    [
        file.withUpdatedPartialReference(.savedGif),
        file.withUpdatedResource(EmptyMediaResource()),
        file.withUpdatedSize(5),
        file.withUpdatedSize(nil),
        file.withUpdatedPreviewRepresentations([]),
        file.withUpdatedAttributes([.Animated]),
        file.withUpdatedVideoCover(nil),
        file.withUpdatedImmediateThumnailData(nil)
    ].map { value in linkedHex(linkedRecord { value.encode($0) }) }
}

private var linkedFileTypes: [String: LinkedCodec] {
    var file = linkedFlat(
        linkedPostbox(TelegramMediaFile.self, { TelegramMediaFile(decoder: $0) }),
        TelegramCore_TelegramMediaFile.self,
        { (value: TelegramMediaFile, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaFile(flatBuffersObject: $0) }
    )
    file.probe = { value, input in try linkedFileProbe(value as! TelegramMediaFile, input) }
    var updates = file
    updates.probe = { value, _ in linkedFileUpdates(value as! TelegramMediaFile) }
    let thumbnail = linkedFlat(
        linkedPostbox(TelegramMediaFile.VideoThumbnail.self, { TelegramMediaFile.VideoThumbnail(decoder: $0) }),
        TelegramCore_VideoThumbnail.self,
        { (value: TelegramMediaFile.VideoThumbnail, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaFile.VideoThumbnail(flatBuffersObject: $0) }
    )
    var identity = thumbnail
    identity.probe = { value, _ in
        let thumbnail = value as! TelegramMediaFile.VideoThumbnail
        return thumbnail == thumbnail
    }
    return ["file": file, "updates": updates, "thumbnail": identity, "fileJson": linkedCodable(TelegramMediaFile.self)]
}

private func linkedVerify(_ hexes: [String]) -> Any {
    _ = contractLogger
    return hexes.map { hex -> Any in
        let data = linkedData(hex)
        var buffer = ByteBuffer(data: data)
        let first = TelegramMediaFile.Accessor(verifying: &buffer, data: data, source: "codec")
        var again = ByteBuffer(data: data)
        let second = TelegramMediaFile.Accessor(verifying: &again, data: data, source: "codec")
        return [first.map { linkedDump($0.fileId) } ?? NSNull(), second.map { linkedDump($0.fileId) } ?? NSNull()]
    }
}

func observeLinkedCodecFiles(_ input: [String: Any]) throws -> Any {
    if let hexes = input["verify"] as? [String] {
        return linkedVerify(hexes)
    }
    return try linkedCodecRun(input, linkedFileTypes)
}
#endif
