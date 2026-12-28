#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias RecentFields = [String: Any]

private func recentSticker(_ spec: RecentFields) -> TelegramMediaFile {
    let id = spec["id"] as! Int64
    var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: "sticker")]
    if let text = spec["text"] as? String {
        attributes.append(.Sticker(displayText: text, packReference: nil, maskData: nil))
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
        immediateThumbnailData: nil, mimeType: spec["mime"] as! String, size: nil, attributes: attributes, alternativeRepresentations: [])
}

private func recentFound(_ items: [FoundStickerItem]) -> [Any] {
    items.map { [$0.file.fileId.id, $0.stringRepresentations] as [Any] }
}

func observeLinkedPacksRecent(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, _ in
        let stickers = TelegramEngine(account: account).stickers
        let recent = (input["recent"] as! [RecentFields]).map(recentSticker)
        let packed = input["pack"] as! [RecentFields]
        _ = try host.first(account.postbox.transaction { transaction in
            let entries = recent.map { file in
                OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: CodableEntry(RecentMediaItem(file))!)
            }
            transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudRecentStickers, items: entries)
            let info = StickerPackCollectionInfo(id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 1), flags: [], accessHash: 2, title: "pack", shortName: "pack", thumbnail: nil, thumbnailFileId: nil, immediateThumbnailData: nil, hash: 1, count: Int32(packed.count))
            transaction.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: [(info.id, info)])
            transaction.replaceItemCollectionItems(collectionId: info.id, items: packed.enumerated().map { index, spec -> ItemCollectionItem in
                let file = recentSticker(spec)
                return StickerPackItem(index: ItemCollectionItemIndex(index: Int32(index), id: file.fileId.id), file: file,
                    indexKeys: [MemoryBuffer(data: Data((spec["text"] as! String).utf8))])
            })
        })
        let emoticon = input["emoticon"] as! [String]
        let plain = try host.first(stickers.searchStickers(query: nil, emoticon: emoticon, scope: [.installed]))
        observations.append(recentFound(plain.items))
        let context = stickers.stickerSearchContext(query: input["query"] as? String, emoticon: emoticon, inputLanguageCode: "", scope: [.installed])
        let state = try host.first(context.state |> filter { !$0.isLoadingMore })
        observations.append(recentFound(state.items))
    }
    return observations
}
#endif
