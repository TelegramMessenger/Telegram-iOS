import Foundation

/// The counter keys whose membership or count changed in this process, each with the mark of its latest change (in
/// memory: a page in flight does not survive a relaunch, so nothing needs it after one). A chat-list or topic page reads
/// the mark when its request goes out and writes nothing to a key changed after it: its answer can predate the change. A
/// change is seen once its transaction commits, so the page's own stores, in the transaction that writes it, are not a
/// race. Only the Postbox queue reads or writes it.
final class MessageCounterChanges {
    private(set) var mark: Int64 = 0
    private var changes: [MessageCounterKey: Int64] = [:]
    private var pending: [MessageCounterKey: Int64] = [:]

    func note(_ key: MessageCounterKey) {
        self.mark += 1
        self.pending[key] = self.mark
    }

    func changed(_ key: MessageCounterKey, since mark: Int64) -> Bool {
        guard let change = self.changes[key] else {
            return false
        }
        return change > mark
    }

    /// The transaction's changes, seen from the next one.
    func commit() {
        for (key, mark) in self.pending {
            self.changes[key] = mark
        }
        self.pending.removeAll()
    }
}
