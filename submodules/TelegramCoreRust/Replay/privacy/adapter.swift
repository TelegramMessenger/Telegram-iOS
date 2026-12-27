public struct PeerId: Hashable {
    struct Id: Hashable {
        let rawValue: Int64

        static func _internalFromInt64Value(_ value: Int64) -> Id {
            return Id(rawValue: value)
        }
    }

    let namespace: Int
    let id: Id
}

enum Namespaces {
    enum Peer {
        static let CloudUser = 0
        static let CloudGroup = 1
        static let CloudChannel = 2
    }
}

public class Peer {
    let id: PeerId

    init(id: PeerId) {
        self.id = id
    }

    func isEqual(_ other: Peer) -> Bool {
        return id == other.id
    }
}

final class TelegramGroup: Peer {
    let participantCount: Int

    init(id: PeerId, participantCount: Int) {
        self.participantCount = participantCount
        super.init(id: id)
    }
}

public struct EnginePeer {
    let peer: Peer

    func _asPeer() -> Peer {
        return peer
    }
}

enum Api {
    enum PrivacyRule {
        struct Users {
            let users: [Int64]
        }

        struct Chats {
            let chats: [Int64]
        }

        case privacyValueAllowAll
        case privacyValueAllowContacts
        case privacyValueAllowUsers(Users)
        case privacyValueDisallowAll
        case privacyValueDisallowContacts
        case privacyValueDisallowUsers(Users)
        case privacyValueAllowChatParticipants(Chats)
        case privacyValueDisallowChatParticipants(Chats)
        case privacyValueAllowCloseFriends
        case privacyValueAllowPremium
        case privacyValueAllowBots
        case privacyValueDisallowBots
    }
}

private let privacyNamespaceNames = ["user", "group", "channel"]

private func privacyPeerId(_ key: String) -> PeerId {
    let parts = key.split(separator: ":")
    let namespace = privacyNamespaceNames.firstIndex(of: String(parts[0]))!
    return PeerId(namespace: namespace, id: ._internalFromInt64Value(Int64(parts[1])!))
}

private func privacyPeers(_ values: [String: Int32]) -> [PeerId: SelectivePrivacyPeer] {
    return Dictionary(uniqueKeysWithValues: values.map { key, count in
        let id = privacyPeerId(key)
        return (id, SelectivePrivacyPeer(peer: Peer(id: id), participantCount: count))
    })
}

private func enginePrivacyPeer(_ value: [String: Any]) -> SelectivePrivacyPeer {
    let id = privacyPeerId(value["id"] as! String)
    let peer: Peer
    if let groupCount = value["groupCount"] as? Int {
        peer = TelegramGroup(id: id, participantCount: groupCount)
    } else {
        peer = Peer(id: id)
    }
    return SelectivePrivacyPeer(peer: EnginePeer(peer: peer), participantCount: value["participantCount"] as? Int32)
}

private func privacyRule(_ value: Any) -> Api.PrivacyRule {
    if let tag = value as? String {
        switch tag {
        case "allowAll": return .privacyValueAllowAll
        case "allowContacts": return .privacyValueAllowContacts
        case "disallowAll": return .privacyValueDisallowAll
        case "disallowContacts": return .privacyValueDisallowContacts
        case "allowCloseFriends": return .privacyValueAllowCloseFriends
        case "allowPremium": return .privacyValueAllowPremium
        case "allowBots": return .privacyValueAllowBots
        case "disallowBots": return .privacyValueDisallowBots
        default: preconditionFailure("Unknown privacy rule \(tag)")
        }
    }

    let (tag, values) = (value as! [String: [String]]).first!
    let ids = values.map { Int64($0)! }
    switch tag {
    case "allowUsers": return .privacyValueAllowUsers(.init(users: ids))
    case "disallowUsers": return .privacyValueDisallowUsers(.init(users: ids))
    case "allowChats": return .privacyValueAllowChatParticipants(.init(chats: ids))
    case "disallowChats": return .privacyValueDisallowChatParticipants(.init(chats: ids))
    default: preconditionFailure("Unknown privacy rule \(tag)")
    }
}

private func privacySnapshot(_ peers: [PeerId: SelectivePrivacyPeer]) -> [String: Int32] {
    return Dictionary(uniqueKeysWithValues: peers.map { id, peer in
        let key = "\(privacyNamespaceNames[id.namespace]):\(id.id.rawValue)"
        return (key, peer.participantCount!)
    })
}

private func privacySettings(_ x: [String: Any]) -> SelectivePrivacySettings {
    let rules = (x["rules"] as! [Any]).map(privacyRule)
    let peers = privacyPeers(x["peers"] as? [String: Int32] ?? [:])
    var settings = SelectivePrivacySettings(apiRules: rules, peers: peers)

    if let enabled = x["addEnabled"] as? [String: Int32] {
        settings = settings.withEnabledPeers(privacyPeers(enabled))
    }
    if let disabled = x["addDisabled"] as? [String: Int32] {
        settings = settings.withDisabledPeers(privacyPeers(disabled))
    }
    if let closeFriends = x["setCloseFriends"] as? Bool {
        settings = settings.withEnableForCloseFriends(closeFriends)
    }
    if let premium = x["setPremium"] as? Bool {
        settings = settings.withEnableForPremium(premium)
    }
    if let bots = x["setBots"] {
        settings = settings.withEnableForBots(bots as? Bool)
    }
    return settings
}

func run(_ x: [String: Any]) -> Any {
    if let inputs = x["comparePeers"] as? [[String: Any]] {
        let lhs = enginePrivacyPeer(inputs[0])
        let rhs = enginePrivacyPeer(inputs[1])
        return ["equal": lhs == rhs, "leftUserCount": lhs.userCount, "rightUserCount": rhs.userCount] as [String: Any]
    }

    let settings = privacySettings(x)
    if let other = x["compareTo"] as? [String: Any] {
        return settings == privacySettings(other)
    }

    switch settings {
    case let .enableEveryone(disableFor):
        return ["mode": "everyone", "disable": privacySnapshot(disableFor)] as [String: Any]
    case let .enableContacts(enableFor, disableFor, enableForPremium, enableForBots):
        return ["mode": "contacts", "enable": privacySnapshot(enableFor), "disable": privacySnapshot(disableFor), "premium": enableForPremium, "bots": enableForBots] as [String: Any]
    case let .disableEveryone(enableFor, enableForCloseFriends, enableForPremium, enableForBots):
        return ["mode": "nobody", "enable": privacySnapshot(enableFor), "closeFriends": enableForCloseFriends, "premium": enableForPremium, "bots": enableForBots] as [String: Any]
    }
}
