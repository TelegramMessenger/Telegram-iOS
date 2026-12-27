public struct MessageId: Hashable {
    let peerNamespace: Int32
    let peerId: Int64
    let namespace: Int32
    let id: Int32
}

public enum EngineMessage {
    public typealias Id = MessageId
}

final class Atomic<Value> {
    private var value: Value

    init(value: Value) {
        self.value = value
    }

    func with<Result>(_ read: (Value) -> Result) -> Result {
        return read(value)
    }

    func modify(_ update: (Value) -> Value) -> Value {
        value = update(value)
        return value
    }

    func swap(_ updated: Value) -> Value {
        let previous = value
        value = updated
        return previous
    }
}

func decodeFixtureMessageId(_ record: [Any]) -> MessageId {
    return MessageId(
        peerNamespace: Int32(record[0] as! Int),
        peerId: Int64(record[1] as! String)!,
        namespace: Int32(record[2] as! Int),
        id: Int32(record[3] as! Int)
    )
}

func run(_ x: [String: Any]) -> Any {
    let steps = x["steps"] as! [[String: Any]]
    let registryNames = Set(steps.map { $0["registry"] as? String ?? "default" })
    let registries = Dictionary(uniqueKeysWithValues: registryNames.map { ($0, PendingMessageReferences()) })
    var registrations: [String: PendingMessageReferences.Registration] = [:]
    var observed: [Any] = []

    for step in steps {
        let registry = registries[step["registry"] as? String ?? "default"]!
        if let token = step["register"] as? String {
            let ids = (step["ids"] as! [[Any]]).map(decodeFixtureMessageId)
            let registration = registry.register(sourceIds: Set(ids))
            registrations[token] = registration
            observed.append(registration != nil)
        } else if let token = step["release"] as? String {
            registry.release(registrations[token]!)
        } else {
            let ids = (step["loading"] as! [[Any]]).map(decodeFixtureMessageId)
            observed.append(ids.map { registry.hasLoadingReferences(messageId: $0) })
        }
    }
    return observed
}
