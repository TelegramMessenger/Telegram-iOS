import Foundation

/// A chat's history anchor in one message namespace (the no-hidden-gap design): the newest id known to have nothing
/// missing below it, in every history space of the chat (its main history, tags and threads): every message the server
/// has at or below it is stored or under a hole of its space. `.none`: nothing is known complete.
public enum MessageHistoryAnchor: Equatable {
    case none
    case id(MessageId.Id)
}

/// The anchors of the chats the seed anchors (`SeedConfiguration.messageHistoryAnchoredNamespaces`), a row per peer and
/// message namespace; a chat without a row takes the seed's initial anchor at its first read (`PostboxImpl`).
final class MessageHistoryAnchorTable: Table {
    static func tableSpec(_ id: Int32) -> ValueBoxTable {
        return ValueBoxTable(id: id, keyType: .binary, compactValuesOnCreation: true)
    }

    /// The rows read or written, nil for one with no row stored.
    private var cached: [PeerIdAndNamespace: MessageHistoryAnchor?] = [:]
    private var updated = Set<PeerIdAndNamespace>()

    private func key(_ key: PeerIdAndNamespace) -> ValueBoxKey {
        let result = ValueBoxKey(length: 8 + 4)
        result.setInt64(0, value: key.peerId.toInt64())
        result.setInt32(8, value: key.namespace)
        return result
    }

    /// The stored anchor, nil when the chat has no row.
    func get(peerId: PeerId, namespace: MessageId.Namespace) -> MessageHistoryAnchor? {
        let key = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
        if let cached = self.cached[key] {
            return cached
        }
        var result: MessageHistoryAnchor?
        if let value = self.valueBox.get(self.table, key: self.key(key)) {
            var kind: Int8 = 0
            value.read(&kind, offset: 0, length: 1)
            if kind == 1 {
                var id: Int32 = 0
                value.read(&id, offset: 0, length: 4)
                result = .id(id)
            } else {
                result = MessageHistoryAnchor.none
            }
        }
        self.cached[key] = .some(result)
        return result
    }

    func set(peerId: PeerId, namespace: MessageId.Namespace, anchor: MessageHistoryAnchor) {
        let key = PeerIdAndNamespace(peerId: peerId, namespace: namespace)
        self.cached[key] = .some(anchor)
        self.updated.insert(key)
    }

    override func clearMemoryCache() {
        self.cached.removeAll()
        self.updated.removeAll()
    }

    override func beforeCommit() {
        for key in self.updated {
            guard let anchor = self.cached[key] ?? nil else {
                continue
            }
            let buffer = WriteBuffer()
            switch anchor {
            case .none:
                var kind: Int8 = 0
                buffer.write(&kind, offset: 0, length: 1)
            case let .id(id):
                var kind: Int8 = 1
                var id = id
                buffer.write(&kind, offset: 0, length: 1)
                buffer.write(&id, offset: 0, length: 4)
            }
            self.valueBox.set(self.table, key: self.key(key), value: buffer)
        }
        self.updated.removeAll()
    }
}
