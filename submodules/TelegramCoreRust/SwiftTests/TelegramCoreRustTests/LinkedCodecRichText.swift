#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private var linkedRichTextTypes: [String: LinkedCodec] {
    [
        "text": linkedFlat(
            linkedPostbox(RichText.self).probing { (value: RichText) in value.plainText },
            TelegramCore_RichText.self,
            { (value: RichText, builder) in value.encodeToFlatBuffers(builder: &builder) },
            { try RichText(flatBuffersObject: $0) }
        ),
        "button": linkedFlat(
            linkedPostbox(InstantPageButton.self),
            TelegramCore_InstantPageButton.self,
            { (value: InstantPageButton, builder) in value.encodeToFlatBuffers(builder: &builder) },
            { try InstantPageButton(flatBuffersObject: $0) }
        )
    ]
}

func observeLinkedCodecRichText(_ input: [String: Any]) throws -> Any {
    if let label = input["made"] as? String {
        let button = InstantPageButton(text: .plain(label), action: .payment, color: nil)
        return linkedHex(linkedRecord { button.encode($0) })
    }
    return try linkedCodecRun(input, linkedRichTextTypes)
}
#endif
