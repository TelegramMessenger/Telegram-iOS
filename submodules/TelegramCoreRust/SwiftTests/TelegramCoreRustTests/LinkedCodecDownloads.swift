#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedDownloadMessageId(_ value: Any) -> MessageId {
    let parts = value as! [NSNumber]
    return MessageId(peerId: PeerId(parts[0].int64Value), namespace: Namespaces.Message.Cloud, id: parts[1].int32Value)
}

private func linkedDownloadItem(_ spec: [Any]) -> RecentDownloadItem {
    RecentDownloadItem(messageId: linkedDownloadMessageId(spec[0]), resourceId: spec[1] as! String, timestamp: (spec[2] as! NSNumber).int32Value, isSeen: (spec[3] as! NSNumber).boolValue)
}

private func linkedDownloadFile(_ fileId: Int64, resourceSize: Int64?) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: fileId), partialReference: nil, resource: LocalFileMediaResource(fileId: fileId, size: resourceSize), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "a/b", size: 3, attributes: [], alternativeRepresentations: [])
}

private func linkedDownloadStep(_ step: [Any], account: Account, host: OfflineAccountCase) throws -> Any {
    let postbox = account.postbox
    let downloads = Namespaces.OrderedItemList.RecentDownloads
    switch step[0] as! String {
    case "add":
        return try host.terminal(addRecentDownloadItem(postbox: postbox, item: linkedDownloadItem(step[1] as! [Any])))
    case "seen":
        let items = (step[1] as! [[Any]]).map { (messageId: linkedDownloadMessageId($0[0]), resourceId: $0[1] as! String) }
        return try host.terminal(markRecentDownloadItemsAsSeen(postbox: postbox, items: items))
    case "seenAll":
        return try host.terminal(markAllRecentDownloadItemsAsSeen(postbox: postbox))
    case "clear":
        return try host.terminal(clearRecentDownloadList(postbox: postbox))
    case "junk":
        _ = try host.first(postbox.transaction { transaction in
            transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: downloads, item: OrderedItemListEntry(id: MemoryBuffer(data: linkedData(step[1] as! String)), contents: CodableEntry(data: linkedData(step[2] as! String))), removeTailIfCountExceeds: nil)
        })
        return true
    case "entries":
        return try host.first(postbox.transaction { $0.getOrderedListItems(collectionId: downloads) }).map { [linkedHex($0.id.makeData()), linkedHex($0.contents.data)] }
    case "message":
        let id = linkedDownloadMessageId(step[1])
        let file = linkedDownloadFile((step[2] as! NSNumber).int64Value, resourceSize: step.count > 3 ? (step[3] as! NSNumber).int64Value : nil)
        _ = try host.first(postbox.transaction { transaction in
            _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [file])], location: .Random)
        })
        return true
    case "data":
        postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: (step[1] as! NSNumber).int64Value).id, data: Data([1, 2, 3]))
        return true
    case "rendered":
        return try host.first(recentDownloadItems(postbox: postbox)).map { [$0.message.id.id, $0.timestamp, $0.isSeen, $0.resourceId, $0.size] as [Any] }
    case "versions":
        let id = linkedDownloadMessageId(step[1])
        return try host.first(postbox.transaction { transaction -> [Bool] in
            let before = transaction.getMessage(id)!
            transaction.updateMessage(id, update: { current in
                return .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: current.tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: nil, authorId: nil, text: "edited", attributes: current.attributes, media: current.media))
            })
            let after = transaction.getMessage(id)!
            let rendered = { (message: Message) in RenderedRecentDownloadItem(message: message, timestamp: 1, isSeen: false, resourceId: "r", size: 1) }
            return [rendered(before) == rendered(before), rendered(before) == rendered(after), before.stableVersion != after.stableVersion]
        })
    case "compare":
        let specs = step[1] as! [[Any]]
        let items = specs.map(linkedDownloadItem)
        let rendered = try host.first(postbox.transaction { transaction in
            zip(specs, items).map { spec, item in
                RenderedRecentDownloadItem(message: transaction.getMessage(item.messageId)!, timestamp: item.timestamp, isSeen: item.isSeen, resourceId: item.resourceId, size: (spec[4] as! NSNumber).int64Value)
            }
        })
        return [
            items.map { lhs in String(items.map { rhs -> Character in lhs == rhs ? "1" : "0" }) },
            rendered.map { lhs in String(rendered.map { rhs -> Character in lhs == rhs ? "1" : "0" }) }
        ]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedCodecDownloads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        trace = try (input["steps"] as! [[Any]]).map { try linkedDownloadStep($0, account: account, host: host) }
    }
    return trace
}
#endif
