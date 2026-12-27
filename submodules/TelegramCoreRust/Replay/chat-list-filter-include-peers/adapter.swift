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

func run(_ x: [String: Any]) -> Any {
    let peers = (x["peers"] as? [String] ?? []).map(PeerId.init)
    let pinned = (x["pinned"] as? [String] ?? []).map(PeerId.init)
    var state: ChatListFilterIncludePeers
    switch x["initializer"] as? String {
    case "raw":
        state = ChatListFilterIncludePeers(rawPeers: peers, rawPinnedPeers: pinned)
    case "empty":
        state = ChatListFilterIncludePeers()
    default:
        state = ChatListFilterIncludePeers(peers: peers, pinnedPeers: pinned)
    }
    var results: [[String: Any]] = []
    for operation in x["operations"] as? [[String: Any]] ?? [] {
        var returned: Any = NSNull()
        switch operation["kind"] as! String {
        case "addPinnedPeer":
            returned = state.addPinnedPeer(PeerId(operation["peer"] as! String))
        case "removePinnedPeer":
            state.removePinnedPeer(PeerId(operation["peer"] as! String))
        case "addPeer":
            returned = state.addPeer(PeerId(operation["peer"] as! String))
        case "removePeer":
            returned = state.removePeer(PeerId(operation["peer"] as! String))
        case "setPeers":
            state.setPeers((operation["peers"] as! [String]).map(PeerId.init))
        case "reorderPinnedPeers":
            state.reorderPinnedPeers((operation["peers"] as! [String]).map(PeerId.init))
        default:
            preconditionFailure("Unknown folder operation")
        }
        results.append(["return": returned, "peers": state.peers.map(\.token), "pinned": state.pinnedPeers.map(\.token)])
    }
    return ["peers": state.peers.map(\.token), "pinned": state.pinnedPeers.map(\.token), "steps": results]
}
