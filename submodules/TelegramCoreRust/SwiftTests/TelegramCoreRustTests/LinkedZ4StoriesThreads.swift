#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

func observeLinkedZ4StoriesThreads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        try host.seedUsers([41], in: account)
        for (method, values) in input["replies"] as! [String: [[UInt8]]] {
            network.enqueue(method, values.map { .value(Data($0)) })
        }
        let context = SearchStoryListContext(account: account, source: .hashtag(nil, "tag"))
        let loaded = try host.first(context.state |> filter { !$0.isLoading && !$0.items.isEmpty })
        trace.append(loaded.items.map { $0.storyItem.id })
        account.stateManager.injectStoryUpdates(updates: [
            .read(peerId: PeerId(41), maxId: Int32(input["read"] as! Int)),
            .updatePinnedToTopList(peerId: PeerId(41), ids: (input["pinned"] as! [Int]).map(Int32.init)),
            .deleted(peerId: PeerId(41), id: Int32(input["deleted"] as! Int))
        ])
        let after = try host.first(context.state |> filter { $0.items.isEmpty })
        trace.append(after.items.map { $0.storyItem.id })
        withExtendedLifetime(context) {}
    }
    return ["trace": trace]
}
#endif
