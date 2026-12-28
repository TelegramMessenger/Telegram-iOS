#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedZ7dMessagesData(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, _ in
        let peerId = PeerId((input["peer"] as! NSNumber).int64Value)
        let combined = try host.first(account.postbox.combinedView(keys: [.unreadCounts(items: [])]))
        let emptyView = combined.views[.unreadCounts(items: [])]!
        let peerState = TelegramEngine.EngineData.Item.Messages.PeerUnreadState(id: peerId).extract(view: emptyView)
        let totalState = TelegramEngine.EngineData.Item.Messages.TotalReadCounters().extract(view: emptyView)
        let counters = totalState._asCounters()
        result = [
            "peerCount": peerState.count,
            "peerMarkedUnread": peerState.isMarkedUnread,
            "totalAbsoluteEmpty": counters.absoluteCounters.isEmpty,
            "totalFilteredEmpty": counters.filteredCounters.isEmpty
        ]
    }
    return result
}
#endif
