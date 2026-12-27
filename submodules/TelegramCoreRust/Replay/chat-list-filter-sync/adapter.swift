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

public struct PeerNameColor: Hashable {
    let rawValue: Int32
}

struct ChatFolderTitle: Equatable {
    let text: String
    let entities: [String]
    let enableAnimations: Bool
}

enum ChatListFilter: Equatable {
    case allChats
    case filter(id: Int32, title: ChatFolderTitle, emoticon: String?, data: ChatListFilterData)

    var id: Int32 {
        switch self {
        case .allChats:
            return 0
        case let .filter(id, _, _, _):
            return id
        }
    }

    init(_ input: [String: Any]) {
        let id = Int32(input["id"] as! Int)
        guard id != 0 else {
            self = .allChats
            return
        }
        let title = ChatFolderTitle(
            text: input["title"] as? String ?? "",
            entities: input["entities"] as? [String] ?? [],
            enableAnimations: input["animations"] as? Bool ?? true
        )
        let peers = (input["peers"] as? [String] ?? []).map(PeerId.init)
        let pinned = (input["pinned"] as? [String] ?? []).map(PeerId.init)
        let data = ChatListFilterData(
            isShared: input["shared"] as? Bool ?? false,
            hasSharedLinks: input["sharedLinks"] as? Bool ?? false,
            categories: ChatListFilterPeerCategories(rawValue: Int32(input["categories"] as? Int ?? 0)),
            excludeMuted: input["excludeMuted"] as? Bool ?? false,
            excludeRead: input["excludeRead"] as? Bool ?? false,
            excludeArchived: input["excludeArchived"] as? Bool ?? false,
            includePeers: ChatListFilterIncludePeers(peers: peers, pinnedPeers: pinned),
            excludePeers: (input["excluded"] as? [String] ?? []).map(PeerId.init),
            color: (input["color"] as? Int).map { PeerNameColor(rawValue: Int32($0)) }
        )
        self = .filter(id: id, title: title, emoticon: input["emoticon"] as? String, data: data)
    }

    var fixture: [String: Any] {
        guard case let .filter(id, title, emoticon, data) = self else {
            return ["id": self.id]
        }
        var fields: [String: Any] = ["id": id]
        if !title.text.isEmpty { fields["title"] = title.text }
        if !title.entities.isEmpty { fields["entities"] = title.entities }
        if !title.enableAnimations { fields["animations"] = false }
        if let emoticon { fields["emoticon"] = emoticon }
        if data.isShared { fields["shared"] = true }
        if data.hasSharedLinks { fields["sharedLinks"] = true }
        if data.categories.rawValue != 0 { fields["categories"] = data.categories.rawValue }
        if data.excludeMuted { fields["excludeMuted"] = true }
        if data.excludeRead { fields["excludeRead"] = true }
        if data.excludeArchived { fields["excludeArchived"] = true }
        if !data.includePeers.peers.isEmpty { fields["peers"] = data.includePeers.peers.map(\.token) }
        if !data.includePeers.pinnedPeers.isEmpty { fields["pinned"] = data.includePeers.pinnedPeers.map(\.token) }
        if !data.excludePeers.isEmpty { fields["excluded"] = data.excludePeers.map(\.token) }
        if let color = data.color { fields["color"] = color.rawValue }
        return fields
    }
}

func run(_ x: [String: Any]) -> Any {
    func filters(_ key: String) -> [ChatListFilter] {
        (x[key] as? [[String: Any]] ?? []).map(ChatListFilter.init)
    }

    func ids(_ key: String) -> Set<Int32> {
        Set((x[key] as? [Int] ?? []).map { Int32($0) })
    }

    switch x["operation"] as! String {
    case "mergeOntoCurrent":
        return chatListFiltersMergedOntoCurrent(current: filters("current"), read: filters("read"), merged: filters("merged")).map(\.fixture)
    case "knownToServer":
        return chatListFiltersKnownToServer(
            remoteFilters: filters("remote"),
            mergedFilters: filters("merged"),
            deletedIds: ids("deletions"),
            succeededDeletions: ids("deleted"),
            updatedIds: ids("updates"),
            succeededUpdates: ids("updated"),
            reordered: x["reordered"] as! Bool
        ).map(\.fixture)
    case "graftLocalPeers":
        let remote = ChatListFilter(x["remote"] as! [String: Any])
        let local = (x["local"] as? [String: Any]).map(ChatListFilter.init)
        return remote.withLocalOnlyPeers(from: local).fixture
    case "editMembership":
        let initial = ChatListFilter(x["folder"] as! [String: Any])
        guard case let .filter(id, title, emoticon, initialData) = initial else {
            preconditionFailure("Membership edits require a folder")
        }
        var data = initialData
        var results: [[String: Any]] = []
        for operation in x["edits"] as! [[String: String]] {
            let peer = PeerId(operation["peer"]!)
            let changed: Bool
            switch operation["kind"] {
            case "include":
                changed = data.addIncludePeer(peerId: peer)
            case "exclude":
                changed = data.addExcludePeer(peerId: peer)
            default:
                preconditionFailure("Unknown membership edit")
            }
            let filter = ChatListFilter.filter(id: id, title: title, emoticon: emoticon, data: data)
            results.append(["changed": changed, "folder": filter.fixture])
        }
        return results
    default:
        preconditionFailure("Unknown filter sync operation")
    }
}
