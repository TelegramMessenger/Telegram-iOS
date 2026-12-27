struct PeerId {
    let raw: Int64
    init(_ raw: Int64) { self.raw = raw }
    func toInt64() -> Int64 { raw }
}

public struct MessageId {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}

typealias ValueBoxKey = String

enum Namespaces {
    enum CachedItemCollection {
        static let notificationRequestMessageIds = 1
    }
}

struct ItemCacheEntryId: Hashable {
    let collectionId: Int
    let key: ValueBoxKey
}

struct CodableEntry {
    static var failEncoding = false
    let data: Data

    init(data: Data) { self.data = data }

    init?<T: Encodable>(_ value: T) {
        guard !Self.failEncoding, let data = try? JSONEncoder().encode(value) else { return nil }
        self.data = data
    }

    func get<T: Decodable>(_ type: T.Type) -> T? {
        try? JSONDecoder().decode(type, from: data)
    }
}

public final class Transaction {
    var rows: [ItemCacheEntryId: CodableEntry] = [:]
    var writes = 0

    func retrieveItemCacheEntry(id: ItemCacheEntryId) -> CodableEntry? {
        rows[id]
    }

    func putItemCacheEntry(id: ItemCacheEntryId, entry: CodableEntry) {
        writes += 1
        rows[id] = entry
    }
}

func run(_ x: [String: Any]) -> Any {
    let transaction = Transaction()
    let key = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.notificationRequestMessageIds, key: "links")
    if let rows = x["seed"] as? [[Any]] {
        let links: [[String: Any]] = rows.map {
            ["requestIdentifier": $0[0], "peerId": Int64($0[1] as! String)!, "namespace": $0[2], "id": $0[3]]
        }
        transaction.rows[key] = CodableEntry(data: try! JSONSerialization.data(withJSONObject: ["links": links]))
    } else if x["invalid"] as? Bool == true {
        transaction.rows[key] = CodableEntry(data: Data("{}".utf8))
    }
    CodableEntry.failEncoding = x["failEncoding"] as? Bool ?? false
    for row in x["set"] as! [[Any]] {
        let message = MessageId(peerId: PeerId(Int64(row[1] as! String)!), namespace: row[2] as! Int32, id: row[3] as! Int32)
        _internal_setNotificationRequestMessageId(transaction: transaction, requestIdentifier: row[0] as! String, messageId: message)
    }
    let results: [Any] = (x["get"] as! [String]).map { request -> Any in
        guard let message = _internal_getNotificationRequestMessageId(transaction: transaction, requestIdentifier: request) else { return NSNull() }
        return [String(message.peerId.toInt64()), message.namespace, message.id] as [Any]
    }
    var requests: [String] = []
    if let entry = transaction.rows[key], let object = try? JSONSerialization.jsonObject(with: entry.data) as? [String: Any], let links = object["links"] as? [[String: Any]] {
        requests = links.map { $0["requestIdentifier"] as! String }
    }
    return ["writes": transaction.writes, "requests": requests, "results": results] as [String: Any]
}
