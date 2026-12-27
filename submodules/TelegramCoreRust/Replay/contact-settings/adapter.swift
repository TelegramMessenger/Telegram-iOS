public protocol PostboxCoding {}

public struct StarsAmount: Equatable {
    let value: Int64
    let nanos: Int32
}

enum Namespaces {
    enum Peer {
        static let CloudUser: Int32 = 0
    }
}

public struct PeerId: Codable, Equatable {
    public struct Id: Codable, Equatable {
        let value: Int64
        static func _internalFromInt64Value(_ value: Int64) -> Id { Id(value: value) }
        func _internalGetInt64Value() -> Int64 { value }
    }
    let namespace: Int32
    let id: Id
}

enum Api {
    enum PeerSettings {
        struct Fields {
            let flags: Int32
            let geoDistance: Int32?
            let requestChatTitle: String?
            let requestChatDate: Int32?
            let businessBotId: Int64?
            let businessBotManageUrl: String?
            let chargePaidMessageStars: Int64?
            let registrationMonth: String?
            let phoneCountry: String?
            let nameChangeDate: Int32?
            let photoChangeDate: Int32?
            let botInviterId: Int64?
            let botOwnerId: Int64?
        }
        case peerSettings(Fields)
    }
}

func run(_ input: [String: Any]) -> Any {
    if let masks = input["membership"] as? [Int32] {
        var defaults = PeerStatusSettings()
        let initial = defaults == PeerStatusSettings(flags: [])
        let before = defaults.contains(.canReport)
        defaults.flags = .init(rawValue: input["flags"] as! Int32)
        let matches = masks.map { defaults.contains(.init(rawValue: $0)) }
        return ["empty": initial, "reportedBefore": before, "matches": matches] as [String: Any]
    }
    func long(_ key: String) -> Int64? { (input[key] as? String).map { Int64($0)! } }
    let settings = PeerStatusSettings(apiSettings: .peerSettings(.init(
        flags: input["flags"] as! Int32, geoDistance: input["geo"] as? Int32,
        requestChatTitle: input["title"] as? String, requestChatDate: input["date"] as? Int32,
        businessBotId: long("bot"), businessBotManageUrl: input["url"] as? String,
        chargePaidMessageStars: long("stars"), registrationMonth: input["month"] as? String,
        phoneCountry: input["country"] as? String, nameChangeDate: input["nameDate"] as? Int32,
        photoChangeDate: input["photoDate"] as? Int32, botInviterId: long("inviter"), botOwnerId: long("owner")
    )))
    func peer(_ id: PeerId) -> String {
        precondition(id.namespace == Namespaces.Peer.CloudUser)
        return String(id.id._internalGetInt64Value())
    }
    var result: [String: Any] = ["flags": settings.flags.rawValue, "channel": settings.requestChatIsChannel as Any]
    result["title"] = settings.requestChatTitle
    result["date"] = settings.requestChatDate
    result["month"] = settings.registrationDate
    result["country"] = settings.phoneCountry
    result["nameDate"] = settings.nameChangeDate
    result["photoDate"] = settings.photoChangeDate
    result["inviter"] = settings.botInviterId.map(peer)
    result["owner"] = settings.botOwnerId.map(peer)
    if let bot = settings.managingBot {
        result["bot"] = peer(bot.id)
        result["url"] = bot.manageUrl
        result["paused"] = bot.isPaused
        result["canReply"] = bot.canReply
    }
    if let amount = settings.paidMessageStars {
        result["stars"] = String(amount.value)
        result["nanos"] = amount.nanos
    }
    return result
}
