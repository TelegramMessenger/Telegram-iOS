import Foundation

/// `ChatListNode`'s `forceAllUpdated` (CLN:2862-2869): rows are built from more than their entries (the folders, which
/// draw the folder tags, and Premium), and a row is laid out again only when its content compares unequal. A revision
/// that moves whenever those other inputs change goes into every row's content, so a change of them lays every row out
/// again, entries unchanged. A class: one per page pipeline, read and bumped on its queue.
public final class ChatListV2RowRefresh<Key: Equatable> {
    private var key: Key?
    private var revision: Int = 0

    public init() {
    }

    /// The revision for rows built from `key`: the same while `key` is, one more on every change.
    public func revision(for key: Key) -> Int {
        if let previous = self.key, previous != key {
            self.revision += 1
        }
        self.key = key
        return self.revision
    }
}
