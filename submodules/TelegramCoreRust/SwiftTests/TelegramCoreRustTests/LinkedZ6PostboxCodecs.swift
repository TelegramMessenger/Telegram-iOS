#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import SimBindRules
@testable import TelegramCore

func observeLinkedZ6PostboxCodecs(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    guard let op = input["op"] as? String else {
        throw CocoaError(.featureUnsupported)
    }
    switch op {
    case "newSessionReviewsSkipsInvalid":
        var result: [[String: Any]] = []
        try host.withAccount { account, _ in
            let corruptEntry = CodableEntry(data: Data([0x01, 0x02, 0x03]))
            let validReview = NewSessionReview(id: 55, device: "Mac", location: "Dubai", timestamp: 1700000000)
            let validEntry = CodableEntry(validReview)!
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.addOrMoveToFirstPositionOrderedItemListItem(
                    collectionId: Namespaces.OrderedItemList.NewSessionReviews,
                    item: OrderedItemListEntry(id: NewSessionReview.Id(id: 99).rawValue, contents: corruptEntry),
                    removeTailIfCountExceeds: 200
                )
                transaction.addOrMoveToFirstPositionOrderedItemListItem(
                    collectionId: Namespaces.OrderedItemList.NewSessionReviews,
                    item: OrderedItemListEntry(id: NewSessionReview.Id(id: 55).rawValue, contents: validEntry),
                    removeTailIfCountExceeds: 200
                )
                return true
            })
            let reviews = try host.first(newSessionReviews(postbox: account.postbox))
            result = reviews.map { review in
                [
                    "id": review.id,
                    "device": review.device,
                    "location": review.location,
                    "timestamp": review.timestamp
                ]
            }
        }
        return ["reviews": result]

    case "allocateSimBindSeqMaxOfSavedAndFresh":
        let savedLastSeq = (input["savedLastSeq"] as? NSNumber)?.int64Value
        let freshLastSeq = (input["freshLastSeq"] as? NSNumber)?.int64Value
        let nowMs = (input["nowMs"] as? NSNumber)?.int64Value ?? 0
        var allocated: Int64 = 0
        var persistedLastSeq: Int64? = nil
        try host.withAccount { account, _ in
            let state = SimBindState(
                bound: true,
                primary: true,
                weak: false,
                untilDate: nil,
                required: false,
                restricted: false,
                limited: false,
                prompt: nil,
                nextCheck: nil,
                lastSeq: savedLastSeq
            )
            _ = try host.terminal(saveSimBindState(postbox: account.postbox, state: state, receivedAt: 1000))
            allocated = try host.first(allocateSimBindSeq(postbox: account.postbox, freshLastSeq: freshLastSeq, nowMilliseconds: nowMs))
            persistedLastSeq = try host.first(simBindLineage(postbox: account.postbox)).lastSeq
        }
        return [
            "allocated": allocated,
            "persistedLastSeq": persistedLastSeq.map { $0 as Any } ?? NSNull()
        ]

    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
