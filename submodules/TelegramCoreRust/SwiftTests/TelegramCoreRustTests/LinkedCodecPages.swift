#if RUST_REFERENCE
import Foundation
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedPageAccessor(_ page: InstantPage) -> InstantPage.Accessor {
    var builder = FlatBufferBuilder(initialSize: 1024)
    builder.finish(offset: page.encodeToFlatBuffers(builder: &builder))
    let data = builder.data
    var buffer = ByteBuffer(data: data)
    let root: TelegramCore_InstantPage = FlatBuffers_getRoot(byteBuffer: &buffer)
    return InstantPage.Accessor(root, data)
}

private func linkedAccessorFacts(_ accessor: InstantPage.Accessor) -> Any {
    var media: [(MediaId, Bool)] = []
    for (id, value) in accessor.media {
        media.append((id, value.id == id))
    }
    media.sort { $0.0 < $1.0 }
    return [
        "isComplete": accessor.isComplete,
        "views": accessor.views.map { $0 as Any } ?? NSNull(),
        "url": accessor.url,
        "rtl": accessor.rtl,
        "media": media.map { [linkedDump($0.0), $0.1] }
    ] as [String: Any]
}

private func linkedPageProbe(_ page: InstantPage, _ input: [String: Any]) -> Any {
    let wrapped = InstantPage.Accessor(page)
    let table = linkedPageAccessor(page)
    var result: [String: Any] = [
        "plainText": page.plainText,
        "allMedia": page.allMedia().map { linkedDump($0.id!) },
        "mediaIds": page.media.values.map { $0._asMedia().id! }.sorted().map { linkedDump($0) },
        "wrapped": linkedAccessorFacts(wrapped),
        "table": linkedAccessorFacts(table),
        "parsedSame": [wrapped._parse() == page, table._parse() == page]
    ]
    if let hex = input["other"] as? String {
        let other = InstantPage(decoder: linkedDecoder(linkedData(hex)))
        let otherWrapped = InstantPage.Accessor(other)
        let otherTable = linkedPageAccessor(other)
        result["equal"] = [
            wrapped == otherWrapped,
            table == otherTable,
            wrapped == otherTable,
            table == otherWrapped,
            page == other
        ]
    }
    return result
}

private var linkedPageTypes: [String: LinkedCodec] {
    [
        "item": linkedFlat(
            linkedPostbox(InstantPageListItem.self),
            TelegramCore_InstantPageListItem.self,
            { (value: InstantPageListItem, builder) in value.encodeToFlatBuffers(builder: &builder) },
            { try InstantPageListItem(flatBuffersObject: $0) }
        ),
        "caption": linkedPostbox(InstantPageCaption.self),
        "cell": linkedPostbox(InstantPageTableCell.self),
        "row": linkedPostbox(InstantPageTableRow.self),
        "article": linkedPostbox(InstantPageRelatedArticle.self),
        "page": {
            var codec = linkedFlat(
                linkedPostbox(InstantPage.self),
                TelegramCore_InstantPage.self,
                { (value: InstantPage, builder) in value.encodeToFlatBuffers(builder: &builder) },
                { try InstantPage(flatBuffersObject: $0) }
            )
            codec.probe = { value, input in linkedPageProbe(value as! InstantPage, input) }
            return codec
        }()
    ]
}

func observeLinkedCodecPages(_ input: [String: Any]) throws -> Any {
    if input["made"] != nil {
        let article = InstantPageRelatedArticle(url: "u", webpageId: MediaId(namespace: 6, id: 7), title: "t", description: nil, photoId: nil, author: nil, date: 9)
        return linkedHex(linkedRecord { article.encode($0) })
    }
    return try linkedCodecRun(input, linkedPageTypes)
}
#endif
