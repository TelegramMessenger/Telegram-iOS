import Foundation
import SwiftSignalKit
@testable import Postbox

func storyGuard(_ name: String, _ box: Postbox) {
    first(box.transaction { tx in
        let store = tx.postboxImpl!
        let peer = PeerId(42)
        switch name {
        case "story_item_stats_bad_length", "story_item_stats_bad_magic",
             "story_item_read_bad_length", "story_item_read_bad_magic":
            let table = store.storyItemsTable
            let key = ValueBoxKey(length: 12)
            key.setInt64(0, value: peer.toInt64())
            key.setInt32(8, value: 1)
            let bytes: [UInt8] = name.hasSuffix("bad_length")
                ? [0x35, 0x12, 0xcd, 0xab, 1, 0, 0, 0]
                : [0, 0, 0, 0]
            table.valueBox.set(table.table, key: key, value: MemoryBuffer(data: Data(bytes)))
            if name.hasPrefix("story_item_stats") {
                _ = table.getStats(peerId: peer, maxSeenId: 0)
            } else {
                _ = table.get(peerId: peer)
            }
        case "story_general_state_bad_prefix":
            let key = ValueBoxKey(length: 1)
            key.setUInt8(0, value: 2)
            _ = StoryGeneralStatesTable.Key(key: key)
        case "story_peer_state_written_prefix":
            let key = StoryPeerStatesTable.Key.peer(peer).asKey()
            _ = StoryPeerStatesTable.Key(key: key)
        case "story_additional_items_clear_pending":
            let table = store.additionalChatListItemsTable
            _ = table.set([ProbeFolderItem([peer.toInt64(), true])])
            table.clearMemoryCache()
        default:
            preconditionFailure(name)
        }
    })
}
