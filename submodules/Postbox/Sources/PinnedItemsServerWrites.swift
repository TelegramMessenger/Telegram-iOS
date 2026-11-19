import Foundation

/// The pinned lists this process's syncs wrote on the server, each with the mark of its latest answered write (the truth
/// server's old seed 239; owner, 2026-11-05: "Epoch guard, both (Recommended)"). A reader of the server's pinned chats
/// (an account reset, a chat-list page, a pushed order's batch) reads the mark when its request goes out; when it writes,
/// a write answered after that mark is newer than what it read, so it merges against that write's list instead of its
/// own. In memory: a read in flight does not survive a relaunch, and a read after one is newer than every write answered
/// before it, so nothing needs the marks across a kill. Only the Postbox queue reads or writes it.
final class PinnedItemsServerWrites {
    private(set) var mark: Int64 = 0
    private var writes: [PeerGroupId: (mark: Int64, itemIds: [PinnedItemId])] = [:]

    func note(groupId: PeerGroupId, itemIds: [PinnedItemId]) {
        self.mark += 1
        self.writes[groupId] = (self.mark, itemIds)
    }

    func written(groupId: PeerGroupId, since mark: Int64) -> [PinnedItemId]? {
        guard let write = self.writes[groupId], write.mark > mark else {
            return nil
        }
        return write.itemIds
    }
}
