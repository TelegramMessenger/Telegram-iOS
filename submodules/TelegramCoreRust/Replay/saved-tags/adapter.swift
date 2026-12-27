public protocol PostboxCoding {}
public typealias SavedReaction = Reaction
public enum MessageReaction {
    public typealias Reaction = SavedReaction
}

func run(_ input: [String: Any]) -> Any {
    func decode(_ value: Any) throws -> SavedMessageTags {
        try JSONDecoder().decode(SavedMessageTags.self, from: JSONSerialization.data(withJSONObject: value))
    }
    do {
        let value = try decode(input["record"]!)
        if let other = input["other"] {
            return try value == decode(other)
        }
        if input["order"] != nil {
            let reactions = value.tags.map(\.reaction)
            return reactions.map { a in reactions.map { b in a < b } }
        }
        let copied = SavedMessageTags(hash: value.hash, tags: value.tags.map {
            SavedMessageTags.Tag(reaction: $0.reaction, title: $0.title, count: $0.count)
        })
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(copied))
    } catch {
        return ["invalid": true]
    }
}
