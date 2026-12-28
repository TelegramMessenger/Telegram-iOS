#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedEncoded(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private struct LinkedImageReferenceBox: Codable {
    let value: TelegramMediaImageReference

    init(_ value: TelegramMediaImageReference) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        self.value = try TelegramMediaImageReference(from: decoder)
    }

    func encode(to encoder: Encoder) throws {
        try self.value.encode(to: encoder)
    }
}

private func linkedImageCodecs() -> [String: LinkedCodec] {
    var image = linkedFlat(
        linkedPostbox(TelegramMediaImage.self),
        TelegramCore_TelegramMediaImage.self,
        { (value: TelegramMediaImage, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaImage(flatBuffersObject: $0) }
    )
    image.probe = { value, input in
        let value = value as! TelegramMediaImage
        let sizes = input["sizes"] as? [[Int]] ?? []
        return [
            "display": sizes.map { size -> Any in
                value.representationForDisplayAtSize(PixelDimensions(width: Int32(size[0]), height: Int32(size[1]))).map { "\($0)" as Any } ?? NSNull()
            },
            "saved": linkedEncoded(value.withUpdatedPartialReference(.savedGif)),
            "cleared": linkedEncoded(value.withUpdatedPartialReference(nil)),
            "id": linkedDump(value.id as Any),
            "peers": value.peerIds.count,
            "operator": value == value,
            "foreign": linkedSame(value, TelegramMediaDice(emoji: "x"))
        ] as [String: Any]
    }
    var representation = linkedFlat(
        linkedPostbox(TelegramMediaImageRepresentation.self),
        TelegramCore_TelegramMediaImageRepresentation.self,
        { (value: TelegramMediaImageRepresentation, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaImageRepresentation(flatBuffersObject: $0) }
    )
    representation.probe = { value, input in
        let value = value as! TelegramMediaImageRepresentation
        let others = (input["records"] as! [String]).map { TelegramMediaImageRepresentation(decoder: linkedDecoder(linkedData($0))) }
        return [
            "text": "\(value)",
            "semantic": String(others.map { value.isSemanticallyEqual(to: $0) ? "1" : "0" })
        ]
    }
    var video = linkedFlat(
        linkedPostbox(TelegramMediaImage.VideoRepresentation.self),
        TelegramCore_VideoRepresentation.self,
        { (value: TelegramMediaImage.VideoRepresentation, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaImage.VideoRepresentation(flatBuffersObject: $0) }
    )
    video.probe = { value, _ in
        let value = value as! TelegramMediaImage.VideoRepresentation
        return value == value
    }
    let markup = linkedFlat(
        linkedPostbox(TelegramMediaImage.EmojiMarkup.self),
        TelegramCore_EmojiMarkup.self,
        { (value: TelegramMediaImage.EmojiMarkup, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaImage.EmojiMarkup(flatBuffersObject: $0) }
    )
    var reference = linkedFlat(
        linkedPostbox(TelegramMediaImageReference.self),
        TelegramCore_TelegramMediaImageReference.self,
        { (value: TelegramMediaImageReference, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try TelegramMediaImageReference(flatBuffersObject: $0) }
    )
    reference.probe = { value, _ in
        linkedHex(try AdaptedPostboxEncoder().encode(LinkedImageReferenceBox(value as! TelegramMediaImageReference)))
    }
    return [
        "image": image,
        "representation": representation,
        "video": video,
        "markup": markup,
        "reference": reference,
        "codableImage": linkedCodable(TelegramMediaImage.self),
        "codableReference": linkedCodable(LinkedImageReferenceBox.self)
    ]
}

func observeLinkedCodecImages(_ input: [String: Any]) throws -> Any {
    try linkedCodecRun(input, linkedImageCodecs())
}
#endif
