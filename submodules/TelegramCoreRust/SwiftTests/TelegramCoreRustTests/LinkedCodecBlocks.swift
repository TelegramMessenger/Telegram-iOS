#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private var linkedBlockTypes: [String: LinkedCodec] {
    [
        "block": linkedFlat(
            linkedPostbox(InstantPageBlock.self),
            TelegramCore_InstantPageBlock.self,
            { (value: InstantPageBlock, builder) in value.encodeToFlatBuffers(builder: &builder) },
            { try InstantPageBlock(flatBuffersObject: $0) }
        )
    ]
}

func observeLinkedCodecBlocks(_ input: [String: Any]) throws -> Any {
    if input["made"] != nil {
        let caption = InstantPageCaption(text: .empty, credit: .empty)
        let post = InstantPageBlock.postEmbed(url: "u", webpageId: nil, avatarId: nil, author: "a", date: 1, blocks: [], caption: caption)
        return linkedHex(linkedRecord { post.encode($0) })
    }
    return try linkedCodecRun(input, linkedBlockTypes)
}
#endif
