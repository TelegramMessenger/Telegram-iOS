import Postbox
@testable import TelegramCore
import XCTest

final class FolderTests: XCTestCase {
    func testIncludedPeers() throws {
        try replay("chat-list-filter-include-peers") { input in
            let peers = Self.peers(input["peers"])
            let pinned = Self.peers(input["pinned"])
            var state: ChatListFilterIncludePeers
            switch input["initializer"] as? String {
            case "raw":
                state = ChatListFilterIncludePeers(rawPeers: peers, rawPinnedPeers: pinned)
            case "empty":
                state = ChatListFilterIncludePeers()
            default:
                state = ChatListFilterIncludePeers(peers: peers, pinnedPeers: pinned)
            }

            var steps: [[String: Any]] = []
            for operation in input["operations"] as? [[String: Any]] ?? [] {
                var result: Any = NSNull()
                switch operation["kind"] as! String {
                case "addPinnedPeer":
                    result = state.addPinnedPeer(Self.peer(operation["peer"] as! String))
                case "removePinnedPeer":
                    state.removePinnedPeer(Self.peer(operation["peer"] as! String))
                case "addPeer":
                    result = state.addPeer(Self.peer(operation["peer"] as! String))
                case "removePeer":
                    result = state.removePeer(Self.peer(operation["peer"] as! String))
                case "setPeers":
                    state.setPeers(Self.peers(operation["peers"]))
                case "reorderPinnedPeers":
                    state.reorderPinnedPeers(Self.peers(operation["peers"]))
                default:
                    preconditionFailure("Unknown folder peer operation")
                }
                steps.append(["return": result, "peers": Self.tokens(state.peers), "pinned": Self.tokens(state.pinnedPeers)])
            }
            return ["peers": Self.tokens(state.peers), "pinned": Self.tokens(state.pinnedPeers), "steps": steps]
        }
    }

    func testFilterSync() throws {
        try replay("chat-list-filter-sync") { input in
            func filters(_ key: String) -> [ChatListFilter] {
                (input[key] as? [[String: Any]] ?? []).map(Self.filter)
            }

            func ids(_ key: String) -> Set<Int32> {
                Set((input[key] as? [Int] ?? []).map { Int32($0) })
            }

            switch input["operation"] as! String {
            case "mergeOntoCurrent":
                return chatListFiltersMergedOntoCurrent(current: filters("current"), read: filters("read"), merged: filters("merged")).map(Self.fields)
            case "knownToServer":
                return chatListFiltersKnownToServer(
                    remoteFilters: filters("remote"),
                    mergedFilters: filters("merged"),
                    deletedIds: ids("deletions"),
                    succeededDeletions: ids("deleted"),
                    updatedIds: ids("updates"),
                    succeededUpdates: ids("updated"),
                    reordered: input["reordered"] as! Bool
                ).map(Self.fields)
            case "graftLocalPeers":
                let remote = Self.filter(input["remote"] as! [String: Any])
                let local = (input["local"] as? [String: Any]).map(Self.filter)
                return Self.fields(remote.withLocalOnlyPeers(from: local))
            case "editMembership":
                guard case let .filter(id, title, emoticon, initialData) = Self.filter(input["folder"] as! [String: Any]) else {
                    preconditionFailure("Membership edits require a folder")
                }
                var data = initialData
                return (input["edits"] as! [[String: String]]).map { edit -> [String: Any] in
                    let peerId = Self.peer(edit["peer"]!)
                    let changed: Bool
                    switch edit["kind"] {
                    case "include":
                        changed = data.addIncludePeer(peerId: peerId)
                    case "exclude":
                        changed = data.addExcludePeer(peerId: peerId)
                    default:
                        preconditionFailure("Unknown folder membership edit")
                    }
                    let folder = ChatListFilter.filter(id: id, title: title, emoticon: emoticon, data: data)
                    return ["changed": changed, "folder": Self.fields(folder)]
                }
            default:
                preconditionFailure("Unknown folder sync operation")
            }
        }
    }

    private static func peer(_ value: String) -> PeerId {
        let parts = value.split(separator: ":", maxSplits: 1)
        return PeerId(namespace: ._internalFromInt32Value(Int32(parts[0])!), id: ._internalFromInt64Value(Int64(parts[1])!))
    }

    private static func peers(_ value: Any?) -> [PeerId] {
        (value as? [String] ?? []).map(peer)
    }

    private static func tokens(_ peers: [PeerId]) -> [String] {
        peers.map { "\($0.namespace._internalGetInt32Value()):\($0.id._internalGetInt64Value())" }
    }

    private static func filter(_ input: [String: Any]) -> ChatListFilter {
        let id = Int32(input["id"] as! Int)
        guard id != 0 else { return .allChats }
        let text = input["title"] as? String ?? ""
        let entities = (input["entities"] as? [String] ?? []).map { entity -> MessageTextEntity in
            precondition(entity == "bold")
            return MessageTextEntity(range: 0 ..< text.utf16.count, type: .Bold)
        }
        let title = ChatFolderTitle(text: text, entities: entities, enableAnimations: input["animations"] as? Bool ?? true)
        let data = ChatListFilterData(
            isShared: input["shared"] as? Bool ?? false,
            hasSharedLinks: input["sharedLinks"] as? Bool ?? false,
            categories: ChatListFilterPeerCategories(rawValue: Int32(input["categories"] as? Int ?? 0)),
            excludeMuted: input["excludeMuted"] as? Bool ?? false,
            excludeRead: input["excludeRead"] as? Bool ?? false,
            excludeArchived: input["excludeArchived"] as? Bool ?? false,
            includePeers: ChatListFilterIncludePeers(peers: peers(input["peers"]), pinnedPeers: peers(input["pinned"])),
            excludePeers: peers(input["excluded"]),
            color: (input["color"] as? Int).map { PeerNameColor(rawValue: Int32($0)) }
        )
        return .filter(id: id, title: title, emoticon: input["emoticon"] as? String, data: data)
    }

    private static func fields(_ filter: ChatListFilter) -> [String: Any] {
        guard case let .filter(id, title, emoticon, data) = filter else { return ["id": filter.id] }
        var output: [String: Any] = ["id": id]
        if !title.text.isEmpty { output["title"] = title.text }
        if !title.entities.isEmpty {
            output["entities"] = title.entities.map { entity -> String in
                precondition(entity.type == .Bold && entity.range == (0 ..< title.text.utf16.count))
                return "bold"
            }
        }
        if !title.enableAnimations { output["animations"] = false }
        if let emoticon { output["emoticon"] = emoticon }
        if data.isShared { output["shared"] = true }
        if data.hasSharedLinks { output["sharedLinks"] = true }
        if data.categories.rawValue != 0 { output["categories"] = data.categories.rawValue }
        if data.excludeMuted { output["excludeMuted"] = true }
        if data.excludeRead { output["excludeRead"] = true }
        if data.excludeArchived { output["excludeArchived"] = true }
        if !data.includePeers.peers.isEmpty { output["peers"] = tokens(data.includePeers.peers) }
        if !data.includePeers.pinnedPeers.isEmpty { output["pinned"] = tokens(data.includePeers.pinnedPeers) }
        if !data.excludePeers.isEmpty { output["excluded"] = tokens(data.excludePeers) }
        if let color = data.color { output["color"] = color.rawValue }
        return output
    }
}
