#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func z8cSticker(_ reference: [UInt8]?) -> TelegramMediaFile {
    TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 41),
        partialReference: nil,
        resource: CloudDocumentMediaResource(datacenterId: 2, fileId: 41, accessHash: 5, size: 10, fileReference: reference.map { Data($0) }, fileName: nil),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "image/webp",
        size: 10,
        attributes: [],
        alternativeRepresentations: []
    )
}

func observeLinkedZ8cStickerAttached(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observed: [String: Any] = [:]
    try host.withAccount { account, engine in
        let saved = z8cSticker(input["saved"] as? [UInt8])
        _ = try host.terminal(account.postbox.transaction { transaction in
            let entry = CodableEntry(SavedStickerItem(file: saved, stringRepresentations: []))!
            transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: [OrderedItemListEntry(id: RecentMediaItemId(saved.fileId).rawValue, contents: entry)])
        })
        engine.enqueue("messages.getAttachedStickers", [.error("FILE_REFERENCE_EXPIRED")] + (input["attached"] as! [[UInt8]]).map { .value(Data($0)) })
        engine.enqueue("messages.getFavedStickers", [.value(Data(input["faved"] as! [UInt8]))])
        let media = FileMediaReference.savedSticker(media: z8cSticker([1])).abstract
        let references = try host.first(TelegramEngine(account: account).stickers.stickerPacksAttachedToMedia(media: media))
        observed["sets"] = references.map { reference -> [Any] in
            switch reference {
            case let .id(id, accessHash):
                return [id, accessHash]
            default:
                return []
            }
        }
        observed["attached"] = engine.payloads("messages.getAttachedStickers").map { Array($0) }
        observed["refreshes"] = engine.payloads("messages.getFavedStickers").count
    }
    return observed
}
#endif
