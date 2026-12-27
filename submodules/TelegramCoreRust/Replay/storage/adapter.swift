public enum EngineMessage {
    public typealias Id = String
}

enum StorageBox {
    struct Stats {
        struct ContentTypeStats {
            let size: Int64
            let messages: [EngineMessage.Id: Int64]
        }

        let contentTypes: [UInt8: ContentTypeStats]
    }
}

func run(_ x: [String: Any]) -> Any {
    let contentTypes = x["contentTypes"] as! [String: [String: Any]]
    let rawStats = StorageBox.Stats(contentTypes: Dictionary(uniqueKeysWithValues: contentTypes.map { key, value in
        let size = Int64(value["size"] as! String)!
        let messages = (value["messages"] as! [String: String]).mapValues { Int64($0)! }
        return (UInt8(key)!, StorageBox.Stats.ContentTypeStats(size: size, messages: messages))
    }))
    let stats = StorageUsageStats(rawStats)
    return Dictionary(uniqueKeysWithValues: stats.categories.map { key, value in
        let category: [String: Any] = ["size": String(value.size), "messages": value.messages.mapValues { String($0) }]
        return (String(describing: key), category)
    })
}
