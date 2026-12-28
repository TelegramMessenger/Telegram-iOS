#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class Z8RawMediaResource: MediaResource {
    var id: MediaResourceId { MediaResourceId("z8-raw") }
    var size: Int64? { nil }
    var streamable: Bool { false }
    var headerSize: Int32 { 0 }
    func isEqual(to: MediaResource) -> Bool { to is Z8RawMediaResource }
}

private func z8StickerFile(id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(
        fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
        partialReference: nil,
        resource: CloudDocumentMediaResource(
            datacenterId: 2,
            fileId: id,
            accessHash: id + 100,
            size: 128,
            fileReference: Data([1, 2, 3]),
            fileName: "s\(id).webp"
        ),
        previewRepresentations: [],
        videoThumbnails: [],
        immediateThumbnailData: nil,
        mimeType: "image/webp",
        size: 128,
        attributes: [.Sticker(displayText: "😀", packReference: nil, maskData: nil)],
        alternativeRepresentations: []
    )
}

func observeLinkedZ8Stickers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "packRef":
        let id = (input["id"] as! NSNumber).int64Value
        let hash = (input["hash"] as! NSNumber).int64Value
        let info = StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: id),
            flags: [],
            accessHash: hash,
            title: "Pack",
            shortName: "pack",
            thumbnail: nil,
            thumbnailFileId: nil,
            immediateThumbnailData: nil,
            hash: 0,
            count: 0
        )
        let ref = StickerPackReference(info)
        if case let .id(outId, outHash) = ref {
            return ["id": outId, "hash": outHash]
        }
        return NSNull()
    case "importNonTelegram":
        let item = ImportSticker(
            resource: .standalone(resource: Z8RawMediaResource()),
            thumbnailResource: nil,
            emojis: ["😀"],
            dimensions: PixelDimensions(width: 512, height: 512),
            duration: nil,
            mimeType: "image/webp",
            keywords: ""
        )
        return item.stickerPackItem == nil
    case "premiumSavedLimit":
        var out: [String: Any] = [:]
        try host.withAccount { account, engine in
            let maxCount = (input["maxCount"] as! NSNumber).intValue
            let existing = (input["existing"] as! NSNumber).intValue
            engine.enqueue("messages.faveSticker", [.value(Data(input["reply"] as! [UInt8]))])
            _ = try host.terminal(account.postbox.transaction { tx in
                let selfUser = TelegramUser(
                    id: account.peerId,
                    accessHash: .personal(7),
                    firstName: "Me",
                    lastName: nil,
                    username: nil,
                    phone: nil,
                    photo: [],
                    botInfo: nil,
                    restrictionInfo: nil,
                    flags: [.isPremium],
                    emojiStatus: nil,
                    usernames: [],
                    storiesHidden: nil,
                    nameColor: nil,
                    backgroundEmojiId: nil,
                    profileColor: nil,
                    profileBackgroundEmojiId: nil,
                    subscriberCount: nil,
                    verificationIconFileId: nil
                )
                updatePeersCustom(transaction: tx, peers: [selfUser], update: { _, updated in updated })
                if let entry = PreferencesEntry(AppConfiguration(data: JSON(dictionary: ["stickers_faved_limit_premium": Double(maxCount)]), hash: 0)) {
                    tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: entry)
                }
                let entries: [OrderedItemListEntry] = (0 ..< existing).compactMap { idx in
                    let file = z8StickerFile(id: Int64(100 + idx))
                    guard let entry = CodableEntry(SavedStickerItem(file: file, stringRepresentations: ["😀"])) else {
                        return nil
                    }
                    return OrderedItemListEntry(id: RecentMediaItemId(file.fileId).rawValue, contents: entry)
                }
                tx.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudSavedStickers, items: entries)
            })
            let file = z8StickerFile(id: 999)
            let res = try host.first(_internal_saveStickerWithResult(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, file: file) |> map(Optional.some) |> `catch` { _ in .single(nil) })!
            switch res.result {
            case .generic:
                out["result"] = ["generic"]
            case let .limitExceeded(cur, max):
                out["result"] = ["limitExceeded", cur, max] as [Any]
            }
            out["locallyApplied"] = res.locallyApplied
        }
        return out
    case "searchNonStickerItem":
        var count = -1
        try host.withAccount { account, _ in
            _ = try host.terminal(account.postbox.transaction { tx in
                let info = StickerPackCollectionInfo(
                    id: ItemCollectionId(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 77),
                    flags: [],
                    accessHash: 88,
                    title: "Mixed",
                    shortName: "mixed",
                    thumbnail: nil,
                    thumbnailFileId: nil,
                    immediateThumbnailData: nil,
                    hash: 0,
                    count: 1
                )
                tx.replaceItemCollectionInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks, itemCollectionInfos: [(info.id, info)])
                let nonSticker = EmojiKeywordItem(index: ItemCollectionItemIndex(index: 0, id: 1), collectionId: 77, keyword: "k", emoticons: ["😀"], indexKeys: [])
                tx.replaceItemCollectionItems(collectionId: info.id, items: [nonSticker])
            })
            let category = EmojiSearchCategories.Group(
                id: 1,
                title: "Premium",
                identifiers: [],
                kind: .premium
            )
            let res = try host.first(_internal_searchStickers(account: account, category: category, scope: [.installed]))
            count = res.items.count
        }
        return count
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
