public struct PeerId: Hashable {
    let namespace: Int32
    let id: Int64

    init(_ token: String) {
        let parts = token.split(separator: ":", maxSplits: 1)
        namespace = Int32(parts[0])!
        id = Int64(parts[1])!
    }

    var token: String {
        "\(namespace):\(id)"
    }
}

enum Namespaces {
    enum Peer {
        static let SecretChat: Int32 = 3
    }
}

public enum PeerGroupId: String, Hashable {
    case root
    case archive
}

enum PinnedItemId: Equatable {
    case peer(PeerId)

    init(_ token: String) {
        self = .peer(PeerId(token))
    }

    var token: String {
        switch self {
        case let .peer(peer):
            return peer.token
        }
    }
}

struct Signal<Value, Failure> {
    let value: Value
}

enum NoError {}

class Peer {
    let isPremium: Bool

    init(isPremium: Bool = false) {
        self.isPremium = isPremium
    }
}

final class TelegramCommunity: Peer {
    let collapsedInDialogs: Bool?

    init(collapsedInDialogs: Bool?) {
        self.collapsedInDialogs = collapsedInDialogs
        super.init()
    }
}

struct AppConfiguration {
    let data: [String: Any]?
    static let defaultValue = AppConfiguration(data: nil)
}

enum PreferencesKeys {
    case appConfiguration
}

struct PreferencesEntry {
    let value: Any

    func get<T>(_ type: T.Type) -> T? {
        value as? T
    }
}

struct ChatListFilterData {
    var includePeers: ChatListFilterIncludePeers
}

enum ChatListFilter {
    case allChats
    case filter(id: Int32, title: String, emoticon: String?, data: ChatListFilterData)

    var id: Int32 {
        switch self {
        case .allChats:
            return 0
        case let .filter(id, _, _, _):
            return id
        }
    }

    var state: [String: Any] {
        switch self {
        case .allChats:
            return ["id": id]
        case let .filter(_, _, _, data):
            return [
                "id": id,
                "peers": data.includePeers.peers.map(\.token),
                "pinned": data.includePeers.pinnedPeers.map(\.token)
            ]
        }
    }
}

final class Transaction {
    var peers: [PeerId: Peer] = [:]
    var pins: [PeerGroupId: [PinnedItemId]] = [:]
    var filters: [ChatListFilter] = []
    var configuration: AppConfiguration?
    var pinEffects: [[String: Any]] = []

    func getPeer(_ id: PeerId) -> Peer? {
        peers[id]
    }

    func getPreferencesEntry(key: PreferencesKeys) -> PreferencesEntry? {
        configuration.map { PreferencesEntry(value: $0) }
    }

    func getPinnedItemIds(groupId: PeerGroupId) -> [PinnedItemId] {
        pins[groupId] ?? []
    }

    func setPinnedItemIds(groupId: PeerGroupId, itemIds: [PinnedItemId]) {
        pins[groupId] = itemIds
        pinEffects.append(["kind": "write", "group": groupId.rawValue, "pins": itemIds.map(\.token)])
    }
}

struct Postbox {
    let context: Transaction

    func transaction<Value>(_ body: (Transaction) -> Value) -> Signal<Value, NoError> {
        Signal(value: body(context))
    }
}

func addSynchronizePinnedChatsOperation(transaction: Transaction, groupId: PeerGroupId) {
    transaction.pinEffects.append([
        "kind": "sync",
        "group": groupId.rawValue,
        "pins": transaction.getPinnedItemIds(groupId: groupId).map(\.token)
    ])
}

func _internal_updateChatListFiltersInteractively(transaction: Transaction, _ body: ([ChatListFilter]) -> [ChatListFilter]) {
    transaction.filters = body(transaction.filters)
}

func run(_ x: [String: Any]) -> Any {
    if x["operation"] as? String == "readLimits" {
        let limits = UserLimitsConfiguration(appConfiguration: AppConfiguration(data: (x["limits"] as! [String: Any])), isPremium: x["premium"] as! Bool)
        return ["animated": limits.maxAnimatedEmojisInText, "pinned": limits.maxPinnedChatCount, "saved": limits.maxPinnedSavedChatCount]
    }
    let transaction = Transaction()
    let accountId = PeerId("0:999")
    if let premium = x["premium"] as? Bool {
        transaction.peers[accountId] = Peer(isPremium: premium)
    }
    if let limits = x["limits"] as? [String: Any] {
        transaction.configuration = AppConfiguration(data: limits)
    }
    for community in x["communities"] as? [[String: Any]] ?? [] {
        let id = PeerId(community["peer"] as! String)
        transaction.peers[id] = TelegramCommunity(collapsedInDialogs: community["collapsed"] as? Bool)
    }
    transaction.pins[.root] = (x["root"] as? [String] ?? []).map(PinnedItemId.init)
    transaction.pins[.archive] = (x["archive"] as? [String] ?? []).map(PinnedItemId.init)
    transaction.filters = (x["folders"] as? [[String: Any]] ?? []).map { input in
        let id = Int32(input["id"] as! Int)
        guard id != 0 else {
            return .allChats
        }
        let peers = (input["peers"] as! [String]).map(PeerId.init)
        let pins = (input["pinned"] as! [String]).map(PeerId.init)
        let included = ChatListFilterIncludePeers(peers: peers, pinnedPeers: pins)
        return .filter(id: id, title: "", emoticon: nil, data: ChatListFilterData(includePeers: included))
    }

    let location: TogglePeerChatPinnedLocation
    if let folder = x["folder"] as? Int {
        location = .filter(Int32(folder))
    } else {
        location = .group(PeerGroupId(rawValue: x["group"] as? String ?? "root")!)
    }

    let result: Any
    switch x["operation"] as? String ?? "toggle" {
    case "toggle":
        let item = PinnedItemId(x["peer"] as! String)
        let response = _internal_toggleItemPinned(postbox: Postbox(context: transaction), accountPeerId: accountId, location: location, itemId: item).value
        switch response {
        case .done:
            result = ["kind": "done"]
        case let .limitExceeded(count, limit):
            result = ["kind": "limitExceeded", "count": count, "limit": limit]
        }
    case "get":
        result = _internal_getPinnedItemIds(transaction: transaction, location: location).map(\.token)
    case "reorder":
        let items = (x["order"] as! [String]).map(PinnedItemId.init)
        result = _internal_reorderPinnedItemIds(transaction: transaction, location: location, itemIds: items)
    default:
        preconditionFailure("Unknown pin operation")
    }
    return [
        "result": result,
        "root": transaction.getPinnedItemIds(groupId: .root).map(\.token),
        "archive": transaction.getPinnedItemIds(groupId: .archive).map(\.token),
        "folders": transaction.filters.map(\.state),
        "pinEffects": transaction.pinEffects
    ]
}
