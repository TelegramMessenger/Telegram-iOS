#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedBotReview(_ spec: [Any]) -> NewBotConnectionReview {
    NewBotConnectionReview(botId: PeerId((spec[0] as! NSNumber).int64Value), device: spec[1] as? String, location: spec[2] as? String, timestamp: (spec[3] as? NSNumber)?.int32Value)
}

private func linkedSessionReview(_ spec: [Any]) -> NewSessionReview {
    NewSessionReview(id: (spec[0] as! NSNumber).int64Value, device: spec[1] as! String, location: spec[2] as! String, timestamp: (spec[3] as! NSNumber).int32Value)
}

private func linkedNullable<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedMatrix<T: Equatable>(_ values: [T]) -> [String] {
    values.map { lhs in String(values.map { rhs -> Character in lhs == rhs ? "1" : "0" }) }
}

private func linkedIds(_ value: Any) -> [Int64] {
    (value as! [NSNumber]).map { $0.int64Value }
}

private func linkedReviewStep(_ step: [Any], account: Account, host: OfflineAccountCase) throws -> Any {
    let postbox = account.postbox
    let bots = Namespaces.OrderedItemList.NewBotConnectionReviews
    let sessions = Namespaces.OrderedItemList.NewSessionReviews
    switch step[0] as! String {
    case "add":
        return try host.terminal(addNewBotConnectionReview(postbox: postbox, item: linkedBotReview(step[1] as! [Any])))
    case "fill":
        let range = linkedIds(step[1])
        for id in range[0] ... range[1] {
            _ = try host.terminal(addNewBotConnectionReview(postbox: postbox, item: NewBotConnectionReview(botId: PeerId(id), device: nil, location: nil, timestamp: nil)))
        }
        return true
    case "remove":
        return try host.terminal(removeNewBotConnectionReviews(postbox: postbox, botIds: linkedIds(step[1]).map { PeerId($0) }))
    case "junk":
        _ = try host.first(postbox.transaction { transaction in
            transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: bots, item: OrderedItemListEntry(id: MemoryBuffer(data: linkedData(step[1] as! String)), contents: CodableEntry(data: linkedData(step[2] as! String))), removeTailIfCountExceeds: nil)
        })
        return true
    case "list":
        return try host.first(newBotConnectionReviews(postbox: postbox)).map { item in
            [item.botId.toInt64(), linkedNullable(item.device), linkedNullable(item.location), linkedNullable(item.timestamp)] as [Any]
        }
    case "entries":
        return try host.first(postbox.transaction { $0.getOrderedListItems(collectionId: bots) }).map { [linkedHex($0.id.makeData()), linkedHex($0.contents.data)] }
    case "ends":
        let ids = try host.first(newBotConnectionReviews(postbox: postbox)).map { $0.botId.toInt64() }
        return [ids.count, linkedNullable(ids.first), linkedNullable(ids.last)] as [Any]
    case "sessionAdd":
        let review = linkedSessionReview(step[1] as! [Any])
        _ = try host.first(postbox.transaction { transaction in
            transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: sessions, item: OrderedItemListEntry(id: NewSessionReview.Id(id: review.id).rawValue, contents: CodableEntry(review)!), removeTailIfCountExceeds: nil)
        })
        return true
    case "sessionRemove":
        return try host.terminal(removeNewSessionReviews(postbox: postbox, ids: linkedIds(step[1])))
    case "sessions":
        return try host.first(newSessionReviews(postbox: postbox)).map { [$0.id, $0.device, $0.location, $0.timestamp] as [Any] }
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedCodecReviews(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if let bots = input["bots"] as? [[Any]] {
        return [linkedMatrix(bots.map(linkedBotReview)), linkedMatrix((input["sessions"] as! [[Any]]).map(linkedSessionReview))]
    }
    var trace: [Any] = []
    try host.withAccount { account, _ in
        trace = try (input["steps"] as! [[Any]]).map { try linkedReviewStep($0, account: account, host: host) }
    }
    return trace
}
#endif
