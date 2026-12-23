import Foundation

/// The chats whose chat-list folder changed in this process, by a local move or by the server's folder update, each
/// with the mark of its latest change (in memory: a chat-list page in flight does not survive a relaunch, so nothing
/// needs it after one). A chat-list page reads the mark when its request goes out and writes no folder for a chat
/// changed after it: its answer can predate the change. Only the Postbox queue reads or writes it.
final class ChatListFolderChanges {
    private(set) var mark: Int64 = 0
    private var changes: [PeerId: Int64] = [:]

    func note(_ peerId: PeerId) {
        self.mark += 1
        self.changes[peerId] = self.mark
    }

    func changed(_ peerId: PeerId, since mark: Int64) -> Bool {
        guard let change = self.changes[peerId] else {
            return false
        }
        return change > mark
    }
}
