import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi


public struct ChatListFilterPeerCategories: OptionSet, Hashable {
    public var rawValue: Int32
    
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
    
    public static let contacts = ChatListFilterPeerCategories(rawValue: 1 << 0)
    public static let nonContacts = ChatListFilterPeerCategories(rawValue: 1 << 1)
    public static let groups = ChatListFilterPeerCategories(rawValue: 1 << 2)
    public static let channels = ChatListFilterPeerCategories(rawValue: 1 << 3)
    public static let bots = ChatListFilterPeerCategories(rawValue: 1 << 4)
    
    public static let all: ChatListFilterPeerCategories = [
        .contacts,
        .nonContacts,
        .groups,
        .channels,
        .bots
    ]
}

private struct ChatListFilterPeerApiCategories: OptionSet {
    var rawValue: Int32
    
    init(rawValue: Int32) {
        self.rawValue = rawValue
    }
    
    static let contacts = ChatListFilterPeerApiCategories(rawValue: 1 << 0)
    static let nonContacts = ChatListFilterPeerApiCategories(rawValue: 1 << 1)
    static let groups = ChatListFilterPeerApiCategories(rawValue: 1 << 2)
    static let channels = ChatListFilterPeerApiCategories(rawValue: 1 << 3)
    static let bots = ChatListFilterPeerApiCategories(rawValue: 1 << 4)
}

extension ChatListFilterPeerCategories {
    init(apiFlags: Int32) {
        let flags = ChatListFilterPeerApiCategories(rawValue: apiFlags)
        var result: ChatListFilterPeerCategories = []
        if flags.contains(.contacts) {
            result.insert(.contacts)
        }
        if flags.contains(.nonContacts) {
            result.insert(.nonContacts)
        }
        if flags.contains(.groups) {
            result.insert(.groups)
        }
        if flags.contains(.channels) {
            result.insert(.channels)
        }
        if flags.contains(.bots) {
            result.insert(.bots)
        }
        self = result
    }
    
    var apiFlags: Int32 {
        var result: ChatListFilterPeerApiCategories = []
        if self.contains(.contacts) {
            result.insert(.contacts)
        }
        if self.contains(.nonContacts) {
            result.insert(.nonContacts)
        }
        if self.contains(.groups) {
            result.insert(.groups)
        }
        if self.contains(.channels) {
            result.insert(.channels)
        }
        if self.contains(.bots) {
            result.insert(.bots)
        }
        return result.rawValue
    }
}

public struct ChatListFilterIncludePeers: Equatable, Hashable {
    public private(set) var peers: [PeerId]
    public private(set) var pinnedPeers: [PeerId]
    
    public init() {
        self.peers = []
        self.pinnedPeers = []
    }
    
    init(peers: [PeerId], pinnedPeers: [PeerId]) {
        self.peers = peers
        self.pinnedPeers = pinnedPeers
    }
    
    public mutating func reorderPinnedPeers(_ pinnedPeers: [PeerId]) {
        if Set(self.pinnedPeers) == Set(pinnedPeers) {
            self.pinnedPeers = pinnedPeers
        }
    }
    
    public mutating func addPinnedPeer(_ peerId: PeerId) -> Bool {
        if self.pinnedPeers.contains(peerId) {
            return false
        }
        if self.peers.contains(peerId) || isLocalOnlyChatListFilterPeer(peerId) {
            // A local-only peer is deliberately not added to `peers`: it is already in the folder
            // implicitly, the server can never be told about it, and making it an explicit member
            // would both surface it in the folder editor and consume a chats-per-folder slot.
            self.pinnedPeers.insert(peerId, at: 0)
            return true
        } else {
            self.peers.insert(peerId, at: 0)
            self.pinnedPeers.insert(peerId, at: 0)
            return true
        }
    }
    
    public mutating func removePinnedPeer(_ peerId: PeerId) {
        if self.pinnedPeers.contains(peerId) {
            self.pinnedPeers.removeAll(where: { $0 == peerId })
        }
    }
    
    public mutating func addPeer(_ peerId: PeerId) -> Bool {
        if self.pinnedPeers.contains(peerId) {
            return false
        }
        if self.peers.contains(peerId) {
            return false
        }
        
        self.peers.insert(peerId, at: 0)
        return true
    }
    
    public mutating func removePeer(_ peerId: PeerId) -> Bool {
        var found = false
        if let index = self.pinnedPeers.firstIndex(of: peerId) {
            self.pinnedPeers.remove(at: index)
            found = true
        }
        if let index = self.peers.firstIndex(of: peerId) {
            self.peers.remove(at: index)
            found = true
        }
        return found
    }
    
    public mutating func setPeers(_ peers: [PeerId]) {
        self.peers = peers
        // Local-only peers are pinned without being members, and the chat pickers that produce
        // `peers` cannot represent them, so they must survive a membership edit.
        self.pinnedPeers = self.pinnedPeers.filter { peers.contains($0) || isLocalOnlyChatListFilterPeer($0) }
    }
}

extension ChatListFilterIncludePeers {
    init(rawPeers: [PeerId], rawPinnedPeers: [PeerId]) {
        self.peers = rawPinnedPeers + rawPeers.filter { !rawPinnedPeers.contains($0) }
        self.pinnedPeers = rawPinnedPeers
    }
}

// Secret chats have no Api.InputPeer representation, so apiInputPeer(_:) drops them from every
// filter we upload and the server can never send one back. A secret chat that a filter references
// locally (currently only by being pinned inside the folder) therefore has to be re-grafted onto
// every server-sourced copy of that filter, or it is silently lost the next time the folder syncs.
// This mirrors what synchronizePinnedChats does for the root chat list's pinned order.
func isLocalOnlyChatListFilterPeer(_ peerId: PeerId) -> Bool {
    return peerId.namespace == Namespaces.Peer.SecretChat
}

private func mergingLocalOnlyPeerIds(remote: [PeerId], local: [PeerId]) -> [PeerId] {
    let localOnly = local.enumerated().filter { isLocalOnlyChatListFilterPeer($0.element) }
    if localOnly.isEmpty {
        return remote.filter { !isLocalOnlyChatListFilterPeer($0) }
    }
    var result = remote.filter { !isLocalOnlyChatListFilterPeer($0) }
    for (index, peerId) in localOnly {
        result.insert(peerId, at: min(index, result.count))
    }
    return result
}

extension ChatListFilter {
    /// Returns `self` (a filter as the server knows it) with the local-only peers of `localFilter`
    /// restored at their previous positions. Returns `self` unchanged when there are none.
    func withLocalOnlyPeers(from localFilter: ChatListFilter?) -> ChatListFilter {
        guard case let .filter(id, title, emoticon, data) = self else {
            return self
        }
        guard let localFilter, case let .filter(_, _, _, localData) = localFilter else {
            return self
        }
        var updatedData = data
        updatedData.includePeers = ChatListFilterIncludePeers(
            peers: mergingLocalOnlyPeerIds(remote: data.includePeers.peers, local: localData.includePeers.peers),
            pinnedPeers: mergingLocalOnlyPeerIds(remote: data.includePeers.pinnedPeers, local: localData.includePeers.pinnedPeers)
        )
        updatedData.excludePeers = mergingLocalOnlyPeerIds(remote: data.excludePeers, local: localData.excludePeers)
        if updatedData == data {
            return self
        }
        return .filter(id: id, title: title, emoticon: emoticon, data: updatedData)
    }
}

public struct ChatListFilterData: Equatable, Hashable {
    public var isShared: Bool
    public var hasSharedLinks: Bool
    public var categories: ChatListFilterPeerCategories
    public var excludeMuted: Bool
    public var excludeRead: Bool
    public var excludeArchived: Bool
    public var includePeers: ChatListFilterIncludePeers
    public var excludePeers: [PeerId]
    public var color: PeerNameColor?
    
    public init(
        isShared: Bool,
        hasSharedLinks: Bool,
        categories: ChatListFilterPeerCategories,
        excludeMuted: Bool,
        excludeRead: Bool,
        excludeArchived: Bool,
        includePeers: ChatListFilterIncludePeers,
        excludePeers: [PeerId],
        color: PeerNameColor?
    ) {
        self.isShared = isShared
        self.hasSharedLinks = hasSharedLinks
        self.categories = categories
        self.excludeMuted = excludeMuted
        self.excludeRead = excludeRead
        self.excludeArchived = excludeArchived
        self.includePeers = includePeers
        self.excludePeers = excludePeers
        self.color = color
    }
    
    public mutating func addIncludePeer(peerId: PeerId) -> Bool {
        if self.includePeers.peers.contains(peerId) || self.includePeers.pinnedPeers.contains(peerId) {
            return false
        }
        if self.includePeers.addPeer(peerId) {
            self.excludePeers.removeAll(where: { $0 == peerId })
            return true
        } else {
            return false
        }
    }
    
    public mutating func addExcludePeer(peerId: PeerId) -> Bool {
        if self.excludePeers.contains(peerId) {
            return false
        }
 
        let _ = self.includePeers.removePeer(peerId)
        self.excludePeers.append(peerId)
        
        return true
    }
}

public struct ChatFolderTitle: Codable, Equatable {
    public let text: String
    public let entities: [MessageTextEntity]
    public var enableAnimations: Bool
    
    public init(text: String, entities: [MessageTextEntity], enableAnimations: Bool) {
        self.text = text
        self.entities = entities
        self.enableAnimations = enableAnimations
    }
    
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        self.text = try container.decode(String.self, forKey: "text")
        self.entities = try container.decode([MessageTextEntity].self, forKey: "entities")
        self.enableAnimations = try container.decodeIfPresent(Bool.self, forKey: "enableAnimations") ?? true
    }
    
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        
        try container.encode(self.text, forKey: "text")
        try container.encode(self.entities, forKey: "entities")
        try container.encode(self.enableAnimations, forKey: "enableAnimations")
    }
}

public enum ChatListFilter: Codable, Equatable {
    case allChats
    case filter(id: Int32, title: ChatFolderTitle, emoticon: String?, data: ChatListFilterData)
    
    public var id: Int32 {
        switch self {
            case .allChats:
                return 0
            case let .filter(id, _, _, _):
                return id
        }
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        
        let type = try container.decodeIfPresent(Int32.self, forKey: "t") ?? 1
        if type == 0 {
            self = .allChats
        } else {
            let id = try container.decode(Int32.self, forKey: "id")
            
            let title: ChatFolderTitle
            if let titleWithEntities = try container.decodeIfPresent(ChatFolderTitle.self, forKey: "titleWithEntities") {
                title = titleWithEntities
            } else {
                title = ChatFolderTitle(text: try container.decode(String.self, forKey: "title"), entities: [], enableAnimations: true)
            }
            
            let emoticon = try container.decodeIfPresent(String.self, forKey: "emoticon")
            
            let data = ChatListFilterData(
                isShared: try container.decodeIfPresent(Bool.self, forKey: "isShared") ?? false,
                hasSharedLinks: try container.decodeIfPresent(Bool.self, forKey: "hasSharedLinks") ?? false,
                categories: ChatListFilterPeerCategories(rawValue: try container.decode(Int32.self, forKey: "categories")),
                excludeMuted: (try container.decode(Int32.self, forKey: "excludeMuted")) != 0,
                excludeRead: (try container.decode(Int32.self, forKey: "excludeRead")) != 0,
                excludeArchived: (try container.decode(Int32.self, forKey: "excludeArchived")) != 0,
                includePeers: ChatListFilterIncludePeers(
                    peers: (try container.decode([Int64].self, forKey: "includePeers")).map(PeerId.init),
                    pinnedPeers: (try container.decode([Int64].self, forKey: "pinnedPeers")).map(PeerId.init)
                ),
                excludePeers: (try container.decode([Int64].self, forKey: "excludePeers")).map(PeerId.init),
                color: (try container.decodeIfPresent(Int32.self, forKey: "color")).flatMap(PeerNameColor.init(rawValue:))
            )
            self = .filter(id: id, title: title, emoticon: emoticon, data: data)
        }
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        switch self {
            case .allChats:
                let type: Int32 = 0
                try container.encode(type, forKey: "t")
            case let .filter(id, title, emoticon, data):
                let type: Int32 = 1
                try container.encode(type, forKey: "t")
               
                try container.encode(id, forKey: "id")
                try container.encode(title, forKey: "titleWithEntities")
                try container.encodeIfPresent(emoticon, forKey: "emoticon")
            
                try container.encode(data.isShared, forKey: "isShared")
                try container.encode(data.hasSharedLinks, forKey: "hasSharedLinks")
                try container.encode(data.categories.rawValue, forKey: "categories")
                try container.encode((data.excludeMuted ? 1 : 0) as Int32, forKey: "excludeMuted")
                try container.encode((data.excludeRead ? 1 : 0) as Int32, forKey: "excludeRead")
                try container.encode((data.excludeArchived ? 1 : 0) as Int32, forKey: "excludeArchived")
                try container.encode(data.includePeers.peers.map { $0.toInt64() }, forKey: "includePeers")
                try container.encode(data.includePeers.pinnedPeers.map { $0.toInt64() }, forKey: "pinnedPeers")
                try container.encode(data.excludePeers.map { $0.toInt64() }, forKey: "excludePeers")
                try container.encodeIfPresent(data.color?.rawValue, forKey: "color")
        }
    }
}

extension ChatListFilter {
    init(apiFilter: Api.DialogFilter) {
        switch apiFilter {
        case .dialogFilterDefault:
            self = .allChats
        case let .dialogFilter(dialogFilterData):
            let (flags, id, title, emoticon, color, pinnedPeers, includePeers, excludePeers) = (dialogFilterData.flags, dialogFilterData.id, dialogFilterData.title, dialogFilterData.emoticon, dialogFilterData.color, dialogFilterData.pinnedPeers, dialogFilterData.includePeers, dialogFilterData.excludePeers)
            let titleText: String
            let titleEntities: [MessageTextEntity]
            switch title {
            case let .textWithEntities(textWithEntitiesData):
                let (text, entities) = (textWithEntitiesData.text, textWithEntitiesData.entities)
                titleText = text
                titleEntities = messageTextEntitiesFromApiEntities(entities)
            }
            let disableTitleAnimations = (flags & (1 << 28)) != 0
            self = .filter(
                id: id,
                title: ChatFolderTitle(text: titleText, entities: titleEntities, enableAnimations: !disableTitleAnimations),
                emoticon: emoticon,
                data: ChatListFilterData(
                    isShared: false,
                    hasSharedLinks: false,
                    categories: ChatListFilterPeerCategories(apiFlags: flags),
                    excludeMuted: (flags & (1 << 11)) != 0,
                    excludeRead: (flags & (1 << 12)) != 0,
                    excludeArchived: (flags & (1 << 13)) != 0,
                    includePeers: ChatListFilterIncludePeers(rawPeers: includePeers.compactMap { peer -> PeerId? in
                        switch peer {
                        case let .inputPeerUser(inputPeerUserData):
                            let userId = inputPeerUserData.userId
                            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                        case let .inputPeerChat(inputPeerChatData):
                            let chatId = inputPeerChatData.chatId
                            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                        case let .inputPeerChannel(inputPeerChannelData):
                            let channelId = inputPeerChannelData.channelId
                            return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                        default:
                            return nil
                        }
                    }, rawPinnedPeers: pinnedPeers.compactMap { peer -> PeerId? in
                        switch peer {
                        case let .inputPeerUser(inputPeerUserData):
                            let userId = inputPeerUserData.userId
                            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                        case let .inputPeerChat(inputPeerChatData):
                            let chatId = inputPeerChatData.chatId
                            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                        case let .inputPeerChannel(inputPeerChannelData):
                            let channelId = inputPeerChannelData.channelId
                            return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                        default:
                            return nil
                        }
                    }),
                    excludePeers: excludePeers.compactMap { peer -> PeerId? in
                        switch peer {
                        case let .inputPeerUser(inputPeerUserData):
                            let userId = inputPeerUserData.userId
                            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                        case let .inputPeerChat(inputPeerChatData):
                            let chatId = inputPeerChatData.chatId
                            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                        case let .inputPeerChannel(inputPeerChannelData):
                            let channelId = inputPeerChannelData.channelId
                            return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                        default:
                            return nil
                        }
                    },
                    color: color.flatMap(PeerNameColor.init(rawValue:))
                )
            )
        case let .dialogFilterChatlist(dialogFilterChatlistData):
            let (flags, id, title, emoticon, color, pinnedPeers, includePeers) = (dialogFilterChatlistData.flags, dialogFilterChatlistData.id, dialogFilterChatlistData.title, dialogFilterChatlistData.emoticon, dialogFilterChatlistData.color, dialogFilterChatlistData.pinnedPeers, dialogFilterChatlistData.includePeers)
            let titleText: String
            let titleEntities: [MessageTextEntity]
            switch title {
            case let .textWithEntities(textWithEntitiesData):
                let (text, entities) = (textWithEntitiesData.text, textWithEntitiesData.entities)
                titleText = text
                titleEntities = messageTextEntitiesFromApiEntities(entities)
            }
            let disableTitleAnimations = (flags & (1 << 28)) != 0

            self = .filter(
                id: id,
                title: ChatFolderTitle(text: titleText, entities: titleEntities, enableAnimations: !disableTitleAnimations),
                emoticon: emoticon,
                data: ChatListFilterData(
                    isShared: true,
                    hasSharedLinks: (flags & (1 << 26)) != 0,
                    categories: [],
                    excludeMuted: false,
                    excludeRead: false,
                    excludeArchived: false,
                    includePeers: ChatListFilterIncludePeers(rawPeers: includePeers.compactMap { peer -> PeerId? in
                        switch peer {
                        case let .inputPeerUser(inputPeerUserData):
                            let userId = inputPeerUserData.userId
                            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                        case let .inputPeerChat(inputPeerChatData):
                            let chatId = inputPeerChatData.chatId
                            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                        case let .inputPeerChannel(inputPeerChannelData):
                            let channelId = inputPeerChannelData.channelId
                            return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                        default:
                            return nil
                        }
                    }, rawPinnedPeers: pinnedPeers.compactMap { peer -> PeerId? in
                        switch peer {
                        case let .inputPeerUser(inputPeerUserData):
                            let userId = inputPeerUserData.userId
                            return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                        case let .inputPeerChat(inputPeerChatData):
                            let chatId = inputPeerChatData.chatId
                            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                        case let .inputPeerChannel(inputPeerChannelData):
                            let channelId = inputPeerChannelData.channelId
                            return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                        default:
                            return nil
                        }
                    }),
                    excludePeers: [],
                    color: color.flatMap(PeerNameColor.init(rawValue:))
                )
            )
        }
    }

    private func apiInputPeerForIncludedFilterPeer(peerId: PeerId, transaction: Transaction) -> Api.InputPeer? {
        guard let peer = transaction.getPeer(peerId) else {
            return nil
        }
        if let community = peer as? TelegramCommunity, community.collapsedInDialogs != true {
            return nil
        }
        return apiInputPeer(peer)
    }

    func apiFilter(transaction: Transaction) -> Api.DialogFilter? {
        switch self {
        case .allChats:
            return nil
        case let .filter(id, title, emoticon, data):
            if data.isShared {
                var flags: Int32 = 0
                if emoticon != nil {
                    flags |= 1 << 25
                }
                if data.color != nil {
                    flags |= 1 << 27
                }
                if !title.enableAnimations {
                    flags |= 1 << 28
                }
                return .dialogFilterChatlist(.init(flags: flags, id: id, title: .textWithEntities(.init(text: title.text, entities: apiEntitiesFromMessageTextEntities(title.entities, associatedPeers: SimpleDictionary()))), emoticon: emoticon, color: data.color?.rawValue, pinnedPeers: data.includePeers.pinnedPeers.compactMap { peerId -> Api.InputPeer? in
                    return self.apiInputPeerForIncludedFilterPeer(peerId: peerId, transaction: transaction)
                }, includePeers: data.includePeers.peers.compactMap { peerId -> Api.InputPeer? in
                    if data.includePeers.pinnedPeers.contains(peerId) {
                        return nil
                    }
                    return self.apiInputPeerForIncludedFilterPeer(peerId: peerId, transaction: transaction)
                }))
            } else {
                var flags: Int32 = 0
                if data.excludeMuted {
                    flags |= 1 << 11
                }
                if data.excludeRead {
                    flags |= 1 << 12
                }
                if data.excludeArchived {
                    flags |= 1 << 13
                }
                flags |= data.categories.apiFlags
                if emoticon != nil {
                    flags |= 1 << 25
                }
                if data.color != nil {
                    flags |= 1 << 27
                }
                if !title.enableAnimations {
                    flags |= 1 << 28
                }
                return .dialogFilter(.init(flags: flags, id: id, title: .textWithEntities(.init(text: title.text, entities: apiEntitiesFromMessageTextEntities(title.entities, associatedPeers: SimpleDictionary()))), emoticon: emoticon, color: data.color?.rawValue, pinnedPeers: data.includePeers.pinnedPeers.compactMap { peerId -> Api.InputPeer? in
                    return self.apiInputPeerForIncludedFilterPeer(peerId: peerId, transaction: transaction)
                }, includePeers: data.includePeers.peers.compactMap { peerId -> Api.InputPeer? in
                    if data.includePeers.pinnedPeers.contains(peerId) {
                        return nil
                    }
                    return self.apiInputPeerForIncludedFilterPeer(peerId: peerId, transaction: transaction)
                }, excludePeers: data.excludePeers.compactMap { peerId -> Api.InputPeer? in
                    return transaction.getPeer(peerId).flatMap(apiInputPeer)
                }))
            }
        }
    }
}

public enum RequestUpdateChatListFilterError {
    case generic
}

/// `retryingTransientErrors`: the folders' sync asks a transient error again with the account's backoff, so only a
/// definite answer fails it (M6's O-6); an interactive call fails on any error, as before.
func _internal_requestUpdateChatListFilter(postbox: Postbox, network: Network, id: Int32, filter: ChatListFilter?, retryingTransientErrors: Bool = false, once: SyncCoreOutboxAttempt? = nil) -> Signal<Never, RequestUpdateChatListFilterError> {
    return postbox.transaction { transaction -> Api.DialogFilter? in
        return filter?.apiFilter(transaction: transaction)
    }
    |> castError(RequestUpdateChatListFilterError.self)
    |> mapToSignal { inputFilter -> Signal<Never, RequestUpdateChatListFilterError> in
        var flags: Int32 = 0
        if inputFilter != nil {
            flags |= 1 << 0
        }
        var request = network.request(Api.functions.messages.updateDialogFilter(flags: flags, id: id, filter: inputFilter))
        if retryingTransientErrors {
            request = requestRetryingTransientErrors(request, once: once, logTag: "SynchronizeChatListFilters", describe: {
                return "messages.updateDialogFilter \(id)"
            })
        }
        return request
        |> mapError { _ -> RequestUpdateChatListFilterError in
            return .generic
        }
        |> mapToSignal { _ -> Signal<Never, RequestUpdateChatListFilterError> in
            return .complete()
        }
    }
}

public enum RequestUpdateChatListFilterOrderError {
    case generic
}

func _internal_requestUpdateChatListFilterOrder(account: Account, ids: [Int32]) -> Signal<Never, RequestUpdateChatListFilterOrderError> {
    return account.network.request(Api.functions.messages.updateDialogFiltersOrder(order: ids))
    |> mapError { _ -> RequestUpdateChatListFilterOrderError in
        return .generic
    }
    |> mapToSignal { _ -> Signal<Never, RequestUpdateChatListFilterOrderError> in
        return .complete()
    }
}

/// Who writes the state of a channel a folder's dialogs (`messages.getPeerDialogs` for its missing chats) list without
/// one (phase C4h).
enum FolderChannelStates {
    /// The old path: the folders' sync writes it, the dialog's top its anchor (`setNewChannelStateFromDialogTop`).
    case written
    /// The core path: a channel's state is the channel machine's, as a chat-list page's (M4); the write leaves it out and
    /// hands the channel over after it (`AccountStateManager.channelsListedWithoutState`).
    case channelMachine(AccountStateManager)
}

private enum RequestChatListFiltersError {
    case generic
}

private func requestChatListFilters(accountPeerId: PeerId, postbox: Postbox, network: Network, channelStates: FolderChannelStates, once: SyncCoreOutboxAttempt? = nil) -> Signal<([ChatListFilter], Bool), RequestChatListFiltersError> {
    // The folders' sync's own fetch: a transient error is asked again with the backoff, a definite answer ends the sync,
    // logged (M6's O-6).
    return requestRetryingTransientErrors(network.request(Api.functions.messages.getDialogFilters()), once: once, logTag: "SynchronizeChatListFilters", describe: { "messages.getDialogFilters" })
    |> mapError { _ -> RequestChatListFiltersError in
        return .generic
    }
    |> mapToSignal { result -> Signal<([ChatListFilter], Bool), RequestChatListFiltersError> in
        return postbox.transaction { transaction -> ([ChatListFilter], [Api.InputPeer], [Api.InputPeer], Bool) in
            switch result {
            case let .dialogFilters(dialogFiltersData):
                let (flags, apiFilters) = (dialogFiltersData.flags, dialogFiltersData.filters)
                let tagsEnabled = (flags & (1 << 0)) != 0
                
                var filters: [ChatListFilter] = []
                var missingPeers: [Api.InputPeer] = []
                var missingChats: [Api.InputPeer] = []
                var missingPeerIds = Set<PeerId>()
                var missingChatIds = Set<PeerId>()
                for apiFilter in apiFilters {
                    let filter = ChatListFilter(apiFilter: apiFilter)
                    filters.append(filter)
                    switch apiFilter {
                    case .dialogFilterDefault:
                        break
                    case let .dialogFilter(dialogFilterData):
                        let (pinnedPeers, includePeers, excludePeers) = (dialogFilterData.pinnedPeers, dialogFilterData.includePeers, dialogFilterData.excludePeers)
                        for peer in pinnedPeers + includePeers + excludePeers {
                            var peerId: PeerId?
                            switch peer {
                            case let .inputPeerUser(inputPeerUserData):
                                let userId = inputPeerUserData.userId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                            case let .inputPeerChat(inputPeerChatData):
                                let chatId = inputPeerChatData.chatId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                            case let .inputPeerChannel(inputPeerChannelData):
                                let channelId = inputPeerChannelData.channelId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                            default:
                                break
                            }
                            if let peerId = peerId {
                                if transaction.getPeer(peerId) == nil && !missingPeerIds.contains(peerId) {
                                    missingPeerIds.insert(peerId)
                                    missingPeers.append(peer)
                                }
                            }
                        }

                        for peer in pinnedPeers {
                            var peerId: PeerId?
                            switch peer {
                            case let .inputPeerUser(inputPeerUserData):
                                let userId = inputPeerUserData.userId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                            case let .inputPeerChat(inputPeerChatData):
                                let chatId = inputPeerChatData.chatId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                            case let .inputPeerChannel(inputPeerChannelData):
                                let channelId = inputPeerChannelData.channelId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                            default:
                                break
                            }
                            if let peerId = peerId, !missingChatIds.contains(peerId) {
                                if transaction.getPeerChatListIndex(peerId) == nil {
                                    missingChatIds.insert(peerId)
                                    missingChats.append(peer)
                                }
                            }
                        }
                    case let .dialogFilterChatlist(dialogFilterChatlistData):
                        let (pinnedPeers, includePeers) = (dialogFilterChatlistData.pinnedPeers, dialogFilterChatlistData.includePeers)
                        for peer in pinnedPeers + includePeers {
                            var peerId: PeerId?
                            switch peer {
                            case let .inputPeerUser(inputPeerUserData):
                                let userId = inputPeerUserData.userId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                            case let .inputPeerChat(inputPeerChatData):
                                let chatId = inputPeerChatData.chatId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                            case let .inputPeerChannel(inputPeerChannelData):
                                let channelId = inputPeerChannelData.channelId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                            default:
                                break
                            }
                            if let peerId = peerId {
                                if transaction.getPeer(peerId) == nil && !missingPeerIds.contains(peerId) {
                                    missingPeerIds.insert(peerId)
                                    missingPeers.append(peer)
                                }
                            }
                        }

                        for peer in pinnedPeers {
                            var peerId: PeerId?
                            switch peer {
                            case let .inputPeerUser(inputPeerUserData):
                                let userId = inputPeerUserData.userId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(userId))
                            case let .inputPeerChat(inputPeerChatData):
                                let chatId = inputPeerChatData.chatId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(chatId))
                            case let .inputPeerChannel(inputPeerChannelData):
                                let channelId = inputPeerChannelData.channelId
                                peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
                            default:
                                break
                            }
                            if let peerId = peerId, !missingChatIds.contains(peerId) {
                                if transaction.getPeerChatListIndex(peerId) == nil {
                                    missingChatIds.insert(peerId)
                                    missingChats.append(peer)
                                }
                            }
                        }
                    }
                }
                return (filters, missingPeers, missingChats, tagsEnabled)
            }
        }
        |> castError(RequestChatListFiltersError.self)
        |> mapToSignal { filtersAndMissingPeers -> Signal<([ChatListFilter], Bool), RequestChatListFiltersError> in
            let (filters, missingPeers, missingChats, tagsEnabled) = filtersAndMissingPeers
            
            var missingUsers: [Api.InputUser] = []
            var missingChannels: [Api.InputChannel] = []
            var missingGroups: [Int64] = []
            for peer in missingPeers {
                switch peer {
                case let .inputPeerUser(inputPeerUserData):
                    let (userId, accessHash) = (inputPeerUserData.userId, inputPeerUserData.accessHash)
                    missingUsers.append(.inputUser(.init(userId: userId, accessHash: accessHash)))
                case .inputPeerSelf:
                    missingUsers.append(.inputUserSelf)
                case let .inputPeerChannel(inputPeerChannelData):
                    let (channelId, accessHash) = (inputPeerChannelData.channelId, inputPeerChannelData.accessHash)
                    missingChannels.append(.inputChannel(.init(channelId: channelId, accessHash: accessHash)))
                case let .inputPeerChat(inputPeerChatData):
                    let id = inputPeerChatData.chatId
                    missingGroups.append(id)
                case .inputPeerEmpty:
                    break
                case .inputPeerUserFromMessage:
                    break
                case .inputPeerChannelFromMessage:
                    break
                }
            }
            
            let resolveMissingUsers: Signal<Never, NoError>
            if !missingUsers.isEmpty {
                resolveMissingUsers = network.request(Api.functions.users.getUsers(id: missingUsers))
                |> `catch` { _ -> Signal<[Api.User], NoError> in
                    return .single([])
                }
                |> mapToSignal { users -> Signal<Never, NoError> in
                    return postbox.transaction { transaction -> Void in
                        updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(users: users))
                    }
                    |> ignoreValues
                }
            } else {
                resolveMissingUsers = .complete()
            }
            
            let resolveMissingChannels: Signal<Never, NoError>
            if !missingChannels.isEmpty {
                resolveMissingChannels = network.request(Api.functions.channels.getChannels(id: missingChannels))
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.messages.Chats?, NoError> in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Never, NoError> in
                    return postbox.transaction { transaction -> Void in
                        if let result = result {
                            let parsedPeers: AccumulatedPeers
                            switch result {
                            case let .chats(chatsData):
                                let chats = chatsData.chats
                                parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: [])
                            case let .chatsSlice(chatsSliceData):
                                let chats = chatsSliceData.chats
                                parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: [])
                            }
                            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                        }
                    }
                    |> ignoreValues
                }
            } else {
                resolveMissingChannels = .complete()
            }
            
            let resolveMissingGroups: Signal<Never, NoError>
            if !missingGroups.isEmpty {
                resolveMissingGroups = network.request(Api.functions.messages.getChats(id: missingGroups))
                |> map(Optional.init)
                |> `catch` { _ -> Signal<Api.messages.Chats?, NoError> in
                    return .single(nil)
                }
                |> mapToSignal { result -> Signal<Never, NoError> in
                    return postbox.transaction { transaction -> Void in
                        if let result = result {
                            let parsedPeers: AccumulatedPeers
                            switch result {
                            case let .chats(chatsData):
                                let chats = chatsData.chats
                                parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: [])
                            case let .chatsSlice(chatsSliceData):
                                let chats = chatsSliceData.chats
                                parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: [])
                            }
                            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
                        }
                    }
                    |> ignoreValues
                }
            } else {
                resolveMissingGroups = .complete()
            }
            
            let loadMissingChats: Signal<Never, NoError>
            if !missingChats.isEmpty {
                loadMissingChats = loadAndStorePeerChatInfos(accountPeerId: accountPeerId, postbox: postbox, network: network, peers: missingChats, channelStates: channelStates)
            } else {
                loadMissingChats = .complete()
            }
            
            return (
                resolveMissingUsers
            )
            |> then(
                resolveMissingChannels
            )
            |> then(
                resolveMissingGroups
            )
            |> then(
                loadMissingChats
            )
            |> castError(RequestChatListFiltersError.self)
            |> mapToSignal { _ -> Signal<([ChatListFilter], Bool), RequestChatListFiltersError> in
            }
            |> then(
                Signal<([ChatListFilter], Bool), RequestChatListFiltersError>.single((filters, tagsEnabled))
            )
        }
    }
}

private func loadAndStorePeerChatInfos(accountPeerId: PeerId, postbox: Postbox, network: Network, peers: [Api.InputPeer], channelStates folderChannelStates: FolderChannelStates) -> Signal<Never, NoError> {
    // The counter changes noted before the request goes out: a key changed since takes nothing from the answer.
    let counterMark = Atomic<Int64?>(value: nil)
    return postbox.transaction { transaction -> [Api.InputDialogPeer] in
        let _ = counterMark.swap(transaction.messageCounterChangeMark())
        return peers.map { peer -> Api.InputDialogPeer in
            if case let .inputPeerChannel(inputPeerChannelData) = peer {
                let peerId = peerIdFromApiCommunityId(inputPeerChannelData.channelId)
                if let peer = transaction.getPeer(peerId) as? TelegramCommunity, let inputChannel = apiInputChannel(peer) {
                    return .inputDialogPeerCommunity(.init(community: inputChannel))
                }
            }
            return .inputDialogPeer(.init(peer: peer))
        }
    }
    |> mapToSignal { inputDialogPeers -> Signal<Api.messages.PeerDialogs?, NoError> in
        return network.request(Api.functions.messages.getPeerDialogs(peers: inputDialogPeers))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.messages.PeerDialogs?, NoError> in
            return .single(nil)
        }
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        guard let result = result else {
            return .complete()
        }
        
        return postbox.transaction { transaction -> [(peerId: PeerId, pts: Int32, reachable: Bool)] in
            var notificationSettings: [PeerId: PeerNotificationSettings] = [:]
            var ttlPeriods: [PeerId: CachedPeerAutoremoveTimeout] = [:]
            var channelStates: [PeerId: Int32] = [:]
            // The channels this answer gives their first state: written once their tops are stored (R1).
            var newChannelStates: [PeerId: (pts: Int32, top: Int32)] = [:]
            // On the core path, the channels it lists without a state instead: handed to the channel machine after it.
            var listedWithoutState: [(peerId: PeerId, pts: Int32, reachable: Bool)] = []
            
            let parsedPeers: AccumulatedPeers
            
            switch result {
            case let .peerDialogs(peerDialogsData):
                let (dialogs, messages, chats, users, _) = (peerDialogsData.dialogs, peerDialogsData.messages, peerDialogsData.chats, peerDialogsData.users, peerDialogsData.state)
                parsedPeers = AccumulatedPeers(transaction: transaction, chats: chats, users: users)
                
                var topMessageIds = Set<MessageId>()
                
                for dialog in dialogs {
                    switch dialog {
                    case let .dialog(dialogData):
                        let (peer, topMessage, readInboxMaxId, readOutboxMaxId, unreadCount, unreadMentionsCount, unreadReactionsCount, unreadPollVoteCount, notifySettings, pts, folderId, ttlPeriod) = (dialogData.peer, dialogData.topMessage, dialogData.readInboxMaxId, dialogData.readOutboxMaxId, dialogData.unreadCount, dialogData.unreadMentionsCount, dialogData.unreadReactionsCount, dialogData.unreadPollVotesCount, dialogData.notifySettings, dialogData.pts, dialogData.folderId, dialogData.ttlPeriod)
                        let peerId = peer.peerId
                        
                        if topMessage != 0 {
                            topMessageIds.insert(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: topMessage))
                        }
                        
                        var isExcludedFromChatList = false
                        for chat in chats {
                            if chat.peerId == peerId {
                                if let groupOrChannel = parseTelegramGroupOrChannel(chat: chat) {
                                    if let group = groupOrChannel as? TelegramGroup {
                                        if group.flags.contains(.deactivated) {
                                            isExcludedFromChatList = true
                                        } else {
                                            switch group.membership {
                                            case .Member:
                                                break
                                            default:
                                                isExcludedFromChatList = true
                                            }
                                        }
                                    } else if let channel = groupOrChannel as? TelegramChannel {
                                        switch channel.participationStatus {
                                        case .member:
                                            break
                                        default:
                                            isExcludedFromChatList = true
                                        }
                                    }
                                }
                                break
                            }
                        }
                        
                        if !isExcludedFromChatList {
                            let groupId = PeerGroupId(rawValue: folderId ?? 0)
                            let currentInclusion = transaction.getPeerChatListInclusion(peerId)
                            var currentPinningIndex: UInt16?
                            var currentMinTimestamp: Int32?
                            switch currentInclusion {
                                case let .ifHasMessagesOrOneOf(currentGroupId, pinningIndex, minTimestamp):
                                    if currentGroupId == groupId {
                                        currentPinningIndex = pinningIndex
                                    }
                                    currentMinTimestamp = minTimestamp
                                default:
                                    break
                            }
                            transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: currentPinningIndex, minTimestamp: currentMinTimestamp))
                        }
                        
                        notificationSettings[peer.peerId] = TelegramPeerNotificationSettings(apiSettings: notifySettings)
                        
                        ttlPeriods[peer.peerId] = .known(ttlPeriod.flatMap(CachedPeerAutoremoveTimeout.Value.init(peerValue:)))
                        
                        // A channel the account is not a member of keeps no read state (NonMemberChannelReadState.swift).
                        if dialogReadStateIsKept(peerId: peerId, responseChats: chats, storedPeer: transaction.getPeer(peerId)) {
                            // A local read the server has not got yet is kept, and pushed (R-3).
                            resetIncomingReadStatesKeepingLocalMarks(transaction: transaction, [peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: readInboxMaxId, maxOutgoingReadId: readOutboxMaxId, maxKnownId: topMessage, count: unreadCount, markedUnread: false)]], context: "chat filter dialogs")
                        }
                        
                        writeServerMessageCounters(transaction: transaction, peerId: peerId, threadId: nil, topMessageId: topMessage, counters: ServerMessageCounters(mentions: unreadMentionsCount, reactions: unreadReactionsCount, pollVotes: unreadPollVoteCount), kind: .page, pageMark: counterMark.with { $0 }, aheadPts: messageCounterAheadPts(transaction: transaction, peerId: peerId, answerPts: pts))
                        
                        if let pts = pts {
                            if transaction.getPeerChatState(peerId) == nil {
                                if case .channelMachine = folderChannelStates {
                                    listedWithoutState.append((peerId, pts, transaction.getPeer(peerId).flatMap { apiInputChannel($0) } != nil))
                                } else {
                                    newChannelStates[peerId] = (pts, topMessage)
                                }
                            }
                            channelStates[peer.peerId] = pts
                        }
                    case let .dialogCommunity(dialogCommunityData):
                        let peerId = peerIdFromApiCommunityId(dialogCommunityData.communityId)
                        notificationSettings[peerId] = TelegramPeerNotificationSettings(apiSettings: dialogCommunityData.notifySettings)
                    case .dialogFolder:
                        assertionFailure()
                        break
                    }
                }
                
                var storeMessages: [StoreMessage] = []
                for message in messages {
                    var peerIsForum = false
                    if let peerId = message.peerId, let peer = parsedPeers.get(peerId), peer.isForumOrMonoForum {
                        peerIsForum = true
                    }
                    if let storeMessage = StoreMessage(apiMessage: message, accountPeerId: accountPeerId, peerIsForum: peerIsForum) {
                        var updatedStoreMessage = storeMessage
                        if case let .Id(id) = storeMessage.id {
                            if let channelPts = channelStates[id.peerId] {
                                var updatedAttributes = storeMessage.attributes
                                updatedAttributes.append(ChannelMessageStateVersionAttribute(pts: channelPts))
                                updatedStoreMessage = updatedStoreMessage.withUpdatedAttributes(updatedAttributes)
                            }
                        }
                        storeMessages.append(updatedStoreMessage)
                    }
                }
                
                // Under the proved writes each chat's dialog top is `writeDialogTop`'s, its view read before the tops are
                // stored, as the chat-list page's (`provedDialogTopsRead`).
                let dialogTops = Dictionary(topMessageIds.map { ($0.peerId, $0.id) }, uniquingKeysWith: max)
                var provedTops: [ProvedDialogTop]?
                if ProvedHistoryWrites.current == .lean {
                    provedTops = provedDialogTopsRead(transaction: transaction, tops: dialogTops, newStates: Set(newChannelStates.filter { $0.value.top != 0 }.keys))
                }
                for message in storeMessages {
                    if case let .Id(id) = message.id {
                        let _ = transaction.addMessages([message], location: topMessageIds.contains(id) ? .UpperHistoryBlock : .Random)
                    }
                }
                if let provedTops {
                    provedDialogTopsApply(transaction: transaction, tops: provedTops)
                }

                for (peerId, state) in newChannelStates {
                    // The dialog's top is the channel's anchor (F-1), its history below unknown (R1). Written after the
                    // top's store, which would otherwise read the anchor as already there and hole nothing below it.
                    if state.top != 0 {
                        if provedTops != nil {
                            // The proved write moved the anchor already; the state mirrors it.
                            setNewChannelStateMirroringAnchor(transaction: transaction, peerId: peerId, pts: state.pts)
                        } else {
                            setNewChannelStateFromDialogTop(transaction: transaction, peerId: peerId, pts: state.pts, topMessageId: state.top)
                        }
                    } else {
                        transaction.setPeerChatState(peerId, state: ChannelState(pts: state.pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                    }
                }
                // A private chat or basic group without an anchor takes its dialog's top (R1).
                if provedTops == nil {
                    setFirstHistoryAnchorsFromDialogTops(transaction: transaction, tops: dialogTops)
                }
            }
            
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
            
            transaction.updateCurrentPeerNotificationSettings(notificationSettings)
            
            for (peerId, autoremoveValue) in ttlPeriods {
                transaction.updatePeerCachedData(peerIds: Set([peerId]), update: { _, current in
                    if peerId.namespace == Namespaces.Peer.CloudUser {
                        let current = (current as? CachedUserData) ?? CachedUserData()
                        return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                    } else if peerId.namespace == Namespaces.Peer.CloudChannel {
                        let current = (current as? CachedChannelData) ?? CachedChannelData()
                        return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                    } else if peerId.namespace == Namespaces.Peer.CloudGroup {
                        let current = (current as? CachedGroupData) ?? CachedGroupData()
                        return current.withUpdatedAutoremoveTimeout(autoremoveValue)
                    } else {
                        return current
                    }
                })
            }
            return listedWithoutState
        }
        |> mapToSignal { listedWithoutState -> Signal<Never, NoError> in
            if case let .channelMachine(stateManager) = folderChannelStates {
                stateManager.channelsListedWithoutState(listedWithoutState)
            }
            return .complete()
        }
    }
}

struct ChatListFiltersState: Codable, Equatable {
    struct ChatListFilterUpdates: Codable, Equatable {
        struct MemberCount: Codable, Equatable {
            var id: PeerId
            var count: Int32
        }
        
        var folderId: Int32
        var timestamp: Int32
        var peerIds: [PeerId]
        var memberCounts: [MemberCount]
        
        init(folderId: Int32, timestamp: Int32, peerIds: [PeerId], memberCounts: [MemberCount]) {
            self.folderId = folderId
            self.timestamp = timestamp
            self.peerIds = peerIds
            self.memberCounts = memberCounts
        }
    }
    
    var filters: [ChatListFilter]
    var remoteFilters: [ChatListFilter]?
    
    var updates: [ChatListFilterUpdates]
    
    var remoteDisplayTags: Bool?
    var displayTags: Bool
    
    static var `default` = ChatListFiltersState(filters: [], remoteFilters: nil, updates: [], remoteDisplayTags: nil, displayTags: false)
    
    fileprivate init(filters: [ChatListFilter], remoteFilters: [ChatListFilter]?, updates: [ChatListFilterUpdates], remoteDisplayTags: Bool?, displayTags: Bool) {
        self.filters = filters
        self.remoteFilters = remoteFilters
        self.updates = updates
        self.remoteDisplayTags = remoteDisplayTags
        self.displayTags = displayTags
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.filters = try container.decode([ChatListFilter].self, forKey: "filters")
        self.remoteFilters = try container.decodeIfPresent([ChatListFilter].self, forKey: "remoteFilters")
        self.updates = try container.decodeIfPresent([ChatListFilterUpdates].self, forKey: "updates") ?? []
        self.remoteDisplayTags = try container.decodeIfPresent(Bool.self, forKey: "remoteDisplayTags")
        self.displayTags = try container.decodeIfPresent(Bool.self, forKey: "displayTags") ?? false
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.filters, forKey: "filters")
        try container.encodeIfPresent(self.remoteFilters, forKey: "remoteFilters")
        try container.encode(self.updates, forKey: "updates")
        try container.encodeIfPresent(self.remoteDisplayTags, forKey: "remoteDisplayTags")
        try container.encode(self.displayTags, forKey: "displayTags")
    }
    
    mutating func normalize() {
        if self.updates.isEmpty {
            return
        }
        self.updates.removeAll(where: { update in !self.filters.contains(where: { $0.id == update.folderId }) })
    }
}

func _internal_generateNewChatListFilterId(filters: [ChatListFilter]) -> Int32 {
    while true {
        let id = Int32(2 + arc4random_uniform(255 - 2))
        if !filters.contains(where: { $0.id == id }) {
            return id
        }
    }
}

func _internal_updateChatListFiltersInteractively(postbox: Postbox, _ f: @escaping ([ChatListFilter]) -> [ChatListFilter]) -> Signal<[ChatListFilter], NoError> {
    return postbox.transaction { transaction -> [ChatListFilter] in
        var updated: [ChatListFilter] = []
        var hasUpdates = false
        transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFilters, { entry in
            var state = entry?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
            let updatedFilters = f(state.filters)
            if updatedFilters != state.filters {
                state.filters = updatedFilters
                hasUpdates = true
            }
            updated = updatedFilters
            
            state.normalize()
            
            return PreferencesEntry(state)
        })
        if hasUpdates {
            requestChatListFiltersSync(transaction: transaction)
        }
        return updated
    }
}

func _internal_updateChatListFiltersDisplayTagsInteractively(postbox: Postbox, displayTags: Bool) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Void in
        var hasUpdates = false
        transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFilters, { entry in
            var state = entry?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
            if displayTags != state.displayTags {
                state.displayTags = displayTags
                
                if state.displayTags {
                    for i in 0 ..< state.filters.count {
                        switch state.filters[i] {
                        case .allChats:
                            break
                        case let .filter(id, title, emoticon, data):
                            if data.color == nil {
                                var data = data
                                data.color = PeerNameColor(rawValue: Int32.random(in: 0 ... 7))
                                state.filters[i] = .filter(id: id, title: title, emoticon: emoticon, data: data)
                            }
                        }
                    }
                }
                
                hasUpdates = true
            }
            
            state.normalize()
            
            return PreferencesEntry(state)
        })
        if hasUpdates {
            requestChatListFiltersSync(transaction: transaction)
        }
    }
    |> ignoreValues
}

func _internal_updateChatListFiltersInteractively(transaction: Transaction, _ f: ([ChatListFilter]) -> [ChatListFilter]) {
    var hasUpdates = false
    transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFilters, { entry in
        var state = entry?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
        let updatedFilters = f(state.filters)
        if updatedFilters != state.filters {
            state.filters = updatedFilters
            hasUpdates = true
        }
        state.normalize()
        return PreferencesEntry(state)
    })
    if hasUpdates {
        requestChatListFiltersSync(transaction: transaction)
    }
}

func _internal_updatedChatListFilters(postbox: Postbox, hiddenIds: Signal<Set<Int32>, NoError> = .single(Set())) -> Signal<[ChatListFilter], NoError> {
    return combineLatest(
        postbox.preferencesView(keys: [PreferencesKeys.chatListFilters]),
        hiddenIds
    )
    |> map { preferences, hiddenIds -> [ChatListFilter] in
        let filtersState = preferences.values[PreferencesKeys.chatListFilters]?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
        return filtersState.filters.filter { filter in
            if hiddenIds.contains(filter.id) {
                return false
            } else {
                return true
            }
        }
    }
    |> distinctUntilChanged
}

func _internal_updatedChatListFiltersState(postbox: Postbox) -> Signal<ChatListFiltersState, NoError> {
    return postbox.preferencesView(keys: [PreferencesKeys.chatListFilters])
    |> map { preferences -> ChatListFiltersState in
        let filtersState = preferences.values[PreferencesKeys.chatListFilters]?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
        return filtersState
    }
    |> distinctUntilChanged
}

func _internal_updatedChatListFiltersInfo(postbox: Postbox) -> Signal<(filters: [ChatListFilter], synchronized: Bool), NoError> {
    return postbox.preferencesView(keys: [PreferencesKeys.chatListFilters])
    |> map { preferences -> (filters: [ChatListFilter], synchronized: Bool) in
        let filtersState = preferences.values[PreferencesKeys.chatListFilters]?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
        return (filtersState.filters, filtersState.remoteFilters != nil)
    }
    |> distinctUntilChanged(isEqual: { lhs, rhs -> Bool in
        if lhs.filters != rhs.filters {
            return false
        }
        if lhs.synchronized != rhs.synchronized {
            return false
        }
        return true
    })
}

func _internal_currentChatListFilters(postbox: Postbox) -> Signal<[ChatListFilter], NoError> {
    return postbox.transaction { transaction -> [ChatListFilter] in
        let settings = transaction.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
        return settings.filters
    }
}

func _internal_currentChatListFilters(transaction: Transaction) -> [ChatListFilter] {
    let settings = transaction.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
    return settings.filters
}

func _internal_currentChatListFiltersState(transaction: Transaction) -> ChatListFiltersState {
    let settings = transaction.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
    return settings
}

func updateChatListFiltersState(transaction: Transaction, _ f: (ChatListFiltersState) -> ChatListFiltersState) -> ChatListFiltersState {
    var result: ChatListFiltersState?
    transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFilters, { entry in
        let settings = entry?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
        var updated = f(settings)
        updated.normalize()
        result = updated
        return PreferencesEntry(updated)
    })
    return result ?? .default
}

/// The account's folders a first launch's batch carried (M8b; the owner, 2026-11-10: "First load the folder tabs in
/// that batch"), so the chat list's folder tabs show with its first page.
struct FirstLaunchFolders {
    let filters: [ChatListFilter]
    let displayTags: Bool

    init(_ answer: Api.messages.DialogFilters) {
        switch answer {
        case let .dialogFilters(data):
            self.filters = data.filters.map(ChatListFilter.init(apiFilter:))
            self.displayTags = (data.flags & (1 << 0)) != 0
        }
    }
}

/// Stores a first launch's folders in its write's transaction, as the folders' sync stores an answer into a store that
/// never synced them (`synchronizeChatListFilters`: the server's folders, and the same as the stored base). A store
/// that synced them, or has folders of its own, is left to that sync, which merges against its base. The peers the
/// folders name are not resolved first: the folders' sync, which still runs, does it.
func storeFirstLaunchFolders(transaction: Transaction, _ folders: FirstLaunchFolders) {
    let _ = updateChatListFiltersState(transaction: transaction, { state in
        guard state.remoteFilters == nil, state.filters.isEmpty else {
            return state
        }
        var state = state
        state.filters = folders.filters
        state.remoteFilters = folders.filters
        state.displayTags = folders.displayTags
        state.remoteDisplayTags = folders.displayTags
        return state
    })
}

public struct ChatListFeaturedFilter: Codable, Equatable {
    public var title: ChatFolderTitle
    public var description: String
    public var data: ChatListFilterData
    
    fileprivate init(
        title: ChatFolderTitle,
        description: String,
        data: ChatListFilterData
    ) {
        self.title = title
        self.description = description
        self.data = data
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        if let title = try container.decodeIfPresent(ChatFolderTitle.self, forKey: "titleWithEntities") {
            self.title = title
        } else {
            self.title = ChatFolderTitle(text: try container.decode(String.self, forKey: "title"), entities: [], enableAnimations: true)
        }
        self.description = try container.decode(String.self, forKey: "description")
        self.data = ChatListFilterData(
            isShared: false,
            hasSharedLinks: false,
            categories: ChatListFilterPeerCategories(rawValue: try container.decode(Int32.self, forKey: "categories")),
            excludeMuted: (try container.decode(Int32.self, forKey: "excludeMuted")) != 0,
            excludeRead: (try container.decode(Int32.self, forKey: "excludeRead")) != 0,
            excludeArchived: (try container.decode(Int32.self, forKey: "excludeArchived")) != 0,
            includePeers: ChatListFilterIncludePeers(
                peers: (try container.decode([Int64].self, forKey: ("includePeers"))).map(PeerId.init),
                pinnedPeers: (try container.decode([Int64].self, forKey: ("pinnedPeers"))).map(PeerId.init)
            ),
            excludePeers: (try container.decode([Int64].self, forKey: ("excludePeers"))).map(PeerId.init),
            color: nil
        )
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.title, forKey: "titleWithEntities")
        try container.encode(self.description, forKey: "description")
        try container.encode(self.data.categories.rawValue, forKey: "categories")
        try container.encode((self.data.excludeMuted ? 1 : 0) as Int32, forKey: "excludeMuted")
        try container.encode((self.data.excludeRead ? 1 : 0) as Int32, forKey: "excludeRead")
        try container.encode((self.data.excludeArchived ? 1 : 0) as Int32, forKey: "excludeArchived")
        try container.encode(self.data.includePeers.peers.map { $0.toInt64() }, forKey: "includePeers")
        try container.encode(self.data.includePeers.pinnedPeers.map { $0.toInt64() }, forKey: "pinnedPeers")
        try container.encode(self.data.excludePeers.map { $0.toInt64() }, forKey: "excludePeers")
    }
}

public struct ChatListFiltersFeaturedState: Codable, Equatable {
    public var filters: [ChatListFeaturedFilter]
    public var isSeen: Bool
    
    fileprivate init(filters: [ChatListFeaturedFilter], isSeen: Bool) {
        self.filters = filters
        self.isSeen = isSeen
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.filters = try container.decode([ChatListFeaturedFilter].self, forKey: "filters")
        self.isSeen = (try container.decode(Int32.self, forKey: "isSeen")) != 0
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.filters, forKey: "filters")
        try container.encode((self.isSeen ? 1 : 0) as Int32, forKey: "isSeen")
    }
}

func _internal_markChatListFeaturedFiltersAsSeen(postbox: Postbox) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Void in
        transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState, { entry in
            guard var state = entry?.get(ChatListFiltersFeaturedState.self) else {
                return entry
            }
            state.isSeen = true
            return PreferencesEntry(state)
        })
    }
    |> ignoreValues
}

func _internal_unmarkChatListFeaturedFiltersAsSeen(transaction: Transaction) {
    transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState, { entry in
        guard var state = entry?.get(ChatListFiltersFeaturedState.self) else {
            return entry
        }
        state.isSeen = false
        return PreferencesEntry(state)
    })
}

/// The suggested folders as the featured state's list, whether they were seen kept.
private func storeChatListFeaturedFilters(transaction: Transaction, result: [Api.DialogFilterSuggested]) {
    transaction.updatePreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState, { entry in
        var state = entry?.get(ChatListFiltersFeaturedState.self) ?? ChatListFiltersFeaturedState(filters: [], isSeen: false)
        state.filters = result.compactMap { item -> ChatListFeaturedFilter? in
            switch item {
            case let .dialogFilterSuggested(dialogFilterSuggestedData):
                let (filter, description) = (dialogFilterSuggestedData.filter, dialogFilterSuggestedData.description)
                let parsedFilter = ChatListFilter(apiFilter: filter)
                if case let .filter(_, title, _, data) = parsedFilter {
                    return ChatListFeaturedFilter(title: title, description: description, data: data)
                } else {
                    return nil
                }
            }
        }
        return PreferencesEntry(state)
    })
}

func _internal_updateChatListFeaturedFilters(postbox: Postbox, network: Network) -> Signal<Never, NoError> {
    return network.request(Api.functions.messages.getSuggestedDialogFilters())
    |> `catch` { _ -> Signal<[Api.DialogFilterSuggested], NoError> in
        return .single([])
    }
    |> mapToSignal { result -> Signal<Never, NoError> in
        return postbox.transaction { transaction -> Void in
            storeChatListFeaturedFilters(transaction: transaction, result: result)
        }
        |> ignoreValues
    }
}

/// One refresh of the suggested folders (launch sync time, Part 4b): `messages.getSuggestedDialogFilters`, stored, then
/// the outcome. Unlike the old path's fetch, an error writes nothing (it stored an empty list).
func synchronizeSuggestedChatListFiltersOnce(postbox: Postbox, network: Network) -> Signal<RefreshOutcome, NoError> {
    return refreshAnswer(network.request(Api.functions.messages.getSuggestedDialogFilters()))
    |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
        switch answer {
        case let .error(error):
            return .single(refreshOutcome(failure: error))
        case let .value(result):
            return postbox.transaction { transaction -> RefreshOutcome in
                storeChatListFeaturedFilters(transaction: transaction, result: result)
                return .answered(nextMillis: nil)
            }
        }
    }
}

private enum SynchronizeChatListFiltersOperationContentType: Int32 {
    case sync
}

private enum SynchronizeChatListFiltersOperationContent: PostboxCoding {
    case sync
    
    public init(decoder: PostboxDecoder) {
        switch decoder.decodeInt32ForKey("r", orElse: 0) {
        case SynchronizeChatListFiltersOperationContentType.sync.rawValue:
            self = .sync
        default:
            //assertionFailure()
            self = .sync
        }
    }
    
    public func encode(_ encoder: PostboxEncoder) {
        switch self {
        case .sync:
            encoder.encodeInt32(SynchronizeChatListFiltersOperationContentType.sync.rawValue, forKey: "r")
        }
    }
}

final class SynchronizeChatListFiltersOperation: PostboxCoding {
    fileprivate let content: SynchronizeChatListFiltersOperationContent
    /// A pull (the loop's start, the state replay asking for one): the server's folders fetched, no local edit to push;
    /// the priority hold keeps it while a catch-up runs (launch sync time, Part 4c). Stored under `pl` only when true, so
    /// an edit's entry is encoded as before and every entry an older build wrote reads as an edit.
    let isPull: Bool
    
    fileprivate init(content: SynchronizeChatListFiltersOperationContent, isPull: Bool = false) {
        self.content = content
        self.isPull = isPull
    }
    
    init(decoder: PostboxDecoder) {
        self.content = decoder.decodeObjectForKey("c", decoder: { SynchronizeChatListFiltersOperationContent(decoder: $0) }) as! SynchronizeChatListFiltersOperationContent
        self.isPull = decoder.decodeOptionalInt32ForKey("pl") == 1
    }
    
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeObject(self.content, forKey: "c")
        if self.isPull {
            encoder.encodeInt32(1, forKey: "pl")
        }
    }
}


private final class ManagedSynchronizeChatListFiltersOperationsHelper {
    var operationDisposables: [Int32: Disposable] = [:]
    
    func update(_ entries: [PeerMergedOperationLogEntry]) -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) {
        var disposeOperations: [Disposable] = []
        var beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)] = []
        
        var hasRunningOperationForPeerId = Set<PeerId>()
        var validMergedIndices = Set<Int32>()
        for entry in entries {
            if !hasRunningOperationForPeerId.contains(entry.peerId) {
                hasRunningOperationForPeerId.insert(entry.peerId)
                validMergedIndices.insert(entry.mergedIndex)
                
                if self.operationDisposables[entry.mergedIndex] == nil {
                    let disposable = MetaDisposable()
                    beginOperations.append((entry, disposable))
                    self.operationDisposables[entry.mergedIndex] = disposable
                }
            }
        }
        
        var removeMergedIndices: [Int32] = []
        for (mergedIndex, disposable) in self.operationDisposables {
            if !validMergedIndices.contains(mergedIndex) {
                removeMergedIndices.append(mergedIndex)
                disposeOperations.append(disposable)
            }
        }
        
        for mergedIndex in removeMergedIndices {
            self.operationDisposables.removeValue(forKey: mergedIndex)
        }
        
        return (disposeOperations, beginOperations)
    }
    
    func reset() -> [Disposable] {
        let disposables = Array(self.operationDisposables.values)
        self.operationDisposables.removeAll()
        return disposables
    }
}

private func withTakenOperation(postbox: Postbox, peerId: PeerId, tag: PeerOperationLogTag, tagLocalIndex: Int32, _ f: @escaping (Transaction, PeerMergedOperationLogEntry?) -> Signal<Never, NoError>) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Signal<Never, NoError> in
        var result: PeerMergedOperationLogEntry?
        transaction.operationLogUpdateEntry(peerId: peerId, tag: tag, tagLocalIndex: tagLocalIndex, { entry in
            if let entry = entry, let _ = entry.mergedIndex, entry.contents is SynchronizeChatListFiltersOperation  {
                result = entry.mergedEntry!
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            } else {
                return PeerOperationLogEntryUpdate(mergedIndex: .none, contents: .none)
            }
        })
        
        return f(transaction, result)
    }
    |> switchToLatest
}

/// Asks for a folders sync. `isPull`: a fetch of the server's folders with no local edit behind it (the loop's start,
/// the state replay's request); an edit's sync replacing a stored pull makes the one entry an edit, and a pull replacing a
/// stored edit leaves it one (launch sync time, Part 4c: the priority hold keeps only a pull).
func requestChatListFiltersSync(transaction: Transaction, isPull: Bool = false) {
    let tag: PeerOperationLogTag = OperationLogTags.SynchronizeChatListFilters
    let peerId = PeerId(0)
    
    var topOperation: (SynchronizeChatListFiltersOperation, Int32)?
    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { entry in
        if let operation = entry.contents as? SynchronizeChatListFiltersOperation {
            topOperation = (operation, entry.tagLocalIndex)
        }
        return false
    })
    
    var keepsAnEdit = false
    if let (topOperation, topLocalIndex) = topOperation, case .sync = topOperation.content {
        keepsAnEdit = !topOperation.isPull
        let _ = transaction.operationLogRemoveEntry(peerId: peerId, tag: tag, tagLocalIndex: topLocalIndex)
    }
    
    transaction.operationLogAddEntry(peerId: peerId, tag: tag, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeChatListFiltersOperation(content: .sync, isPull: isPull && !keepsAnEdit))
}

func _internal_chatListFiltersAreSynced(postbox: Postbox) -> Signal<Bool, NoError> {
    return postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 1)
    |> map { view -> Bool in
        return view.entries.isEmpty
    }
    |> distinctUntilChanged
}

/// On the core path (`stateManager` with the Lean sync core on) the entries go to the outbox's machine, one slot merged
/// against the stored base (M6b); otherwise each runs here.
func managedChatListFilters(postbox: Postbox, network: Network, accountPeerId: PeerId, stateManager: AccountStateManager? = nil) -> Signal<Void, NoError> {
    if let stateManager, stateManager.usesLeanSyncCore {
        return Signal { _ in
            // The suggested folders are the refresh machine's on the core path (`synchronizeSuggestedChatListFiltersOnce`;
            // the main app's `AccountTaskManager` hands the machine its environment and starts this loop).
            let _ = postbox.transaction({ transaction in
                requestChatListFiltersSync(transaction: transaction, isPull: true)
            }).start()
            let disposable = syncCoreOutboxLoop(postbox: postbox, stateManager: stateManager, tag: .chatListFilters, runner: SyncCoreOutboxRunner(pick: .all, isPull: { contents in
                return (contents as? SynchronizeChatListFiltersOperation)?.isPull == true
            }, run: { transaction, entries, carried, attempt in
                let syncEntries = entries.filter { $0.contents is SynchronizeChatListFiltersOperation }
                guard let operation = syncEntries.first?.contents as? SynchronizeChatListFiltersOperation else {
                    return .complete()
                }
                for entry in entries where !(entry.contents is SynchronizeChatListFiltersOperation) {
                    let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: OperationLogTags.SynchronizeChatListFilters, tagLocalIndex: entry.tagLocalIndex)
                }
                carried.narrow(to: syncEntries.map(\.tagLocalIndex))
                return synchronizeChatListFilters(transaction: transaction, accountPeerId: accountPeerId, postbox: postbox, network: network, operation: operation, channelStates: .channelMachine(stateManager), once: attempt)
                |> map { _ -> Void in
                }
            })).start()
            return ActionDisposable {
                disposable.dispose()
            }
        }
    }
    return Signal { _ in
        let updateFeaturedDisposable = _internal_updateChatListFeaturedFilters(postbox: postbox, network: network).start()
        let _ = postbox.transaction({ transaction in
            requestChatListFiltersSync(transaction: transaction, isPull: true)
        }).start()
        
        let tag: PeerOperationLogTag = OperationLogTags.SynchronizeChatListFilters
        
        let helper = Atomic<ManagedSynchronizeChatListFiltersOperationsHelper>(value: ManagedSynchronizeChatListFiltersOperationsHelper())
        
        let disposable = postbox.mergedOperationLogView(tag: tag, limit: 10).start(next: { view in
            let (disposeOperations, beginOperations) = helper.with { helper -> (disposeOperations: [Disposable], beginOperations: [(PeerMergedOperationLogEntry, MetaDisposable)]) in
                return helper.update(view.entries)
            }
            
            for disposable in disposeOperations {
                disposable.dispose()
            }
            
            for (entry, disposable) in beginOperations {
                let signal = withTakenOperation(postbox: postbox, peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex, { transaction, entry -> Signal<Never, NoError> in
                    if let entry = entry {
                        if let operation = entry.contents as? SynchronizeChatListFiltersOperation {
                            return synchronizeChatListFilters(transaction: transaction, accountPeerId: accountPeerId, postbox: postbox, network: network, operation: operation, channelStates: .written)
                        } else {
                            assertionFailure()
                        }
                    }
                    return .complete()
                })
                |> then(
                    postbox.transaction { transaction -> Void in
                    let _ = transaction.operationLogRemoveEntry(peerId: entry.peerId, tag: tag, tagLocalIndex: entry.tagLocalIndex)
                    }
                    |> ignoreValues
                )
                
                disposable.set(signal.start())
            }
        })
        
        return ActionDisposable {
            updateFeaturedDisposable.dispose()
            
            let disposables = helper.with { helper -> [Disposable] in
                return helper.reset()
            }
            for disposable in disposables {
                disposable.dispose()
            }
            disposable.dispose()
        }
    }
}

func synchronizeChatListFilters(transaction: Transaction, accountPeerId: PeerId, postbox: Postbox, network: Network, operation: SynchronizeChatListFiltersOperation, channelStates: FolderChannelStates, once: SyncCoreOutboxAttempt? = nil) -> Signal<Never, NoError> {
    switch operation.content {
    case .sync:
        let settings = transaction.getPreferencesEntry(key: PreferencesKeys.chatListFilters)?.get(ChatListFiltersState.self) ?? ChatListFiltersState.default
        let localFilters = settings.filters
        let locallyKnownRemoteFilters = settings.remoteFilters ?? []
        let localDisplayTags = settings.displayTags
        let locallyKnownRemoteDisplayTags = settings.remoteDisplayTags ?? false
        
        return requestChatListFilters(accountPeerId: accountPeerId, postbox: postbox, network: network, channelStates: channelStates, once: once)
        |> `catch` { _ -> Signal<([ChatListFilter], Bool), NoError> in
            return .complete()
        }
        |> mapToSignal { remoteFilters, remoteTagsEnabled -> Signal<Never, NoError> in
            if localFilters == locallyKnownRemoteFilters && localDisplayTags == locallyKnownRemoteDisplayTags {
                return postbox.transaction { transaction -> Void in
                    let _ = updateChatListFiltersState(transaction: transaction, { state in
                        var state = state
                        let currentFilters = state.filters
                        let serverFilters = remoteFilters.map { remoteFilter in
                            return remoteFilter.withLocalOnlyPeers(from: currentFilters.first(where: { $0.id == remoteFilter.id }))
                        }
                        state.filters = chatListFiltersMergedOntoCurrent(current: currentFilters, read: localFilters, merged: serverFilters)
                        state.remoteFilters = serverFilters
                        state.displayTags = remoteTagsEnabled
                        state.remoteDisplayTags = state.displayTags
                        return state
                    })
                }
                |> ignoreValues
            }
            
            let locallyKnownRemoteFilterIds = locallyKnownRemoteFilters.map { $0.id }
            
            let remoteFilterIds = remoteFilters.map { $0.id }
            let remotelyAddedFilters = Set(remoteFilterIds).subtracting(Set(locallyKnownRemoteFilterIds))
            let remotelyRemovedFilters = Set(Set(locallyKnownRemoteFilterIds)).subtracting(remoteFilterIds)
            
            var mergedFilters = localFilters
            
            for id in remotelyRemovedFilters {
                mergedFilters.removeAll(where: { $0.id == id })
            }
            
            for id in remotelyAddedFilters {
                if let filter = remoteFilters.first(where: { $0.id == id }) {
                    if let index = mergedFilters.firstIndex(where: { $0.id == id }) {
                        mergedFilters[index] = filter.withLocalOnlyPeers(from: mergedFilters[index])
                    } else {
                        mergedFilters.append(filter)
                    }
                }
            }

            // A three-way merge against the stored base (the truth server's chat folders, finding A; owner, 2026-11-04:
            // "Three-way merge (Recommended)"): a folder the app did not change (its copy is the base's) takes the
            // server's, and the order is the app's only when the app reordered, otherwise the server's, the folders only
            // the app has after it. The app reordered when its order is not the base's (of the folders it still has)
            // followed by the folders it made, which a new folder is appended as. Merged against the server alone, a
            // sync of any local change sent the app's stale copy of every folder and order changed elsewhere.
            for index in mergedFilters.indices {
                let filter = mergedFilters[index]
                if let base = locallyKnownRemoteFilters.first(where: { $0.id == filter.id }), base == filter, let remote = remoteFilters.first(where: { $0.id == filter.id }) {
                    mergedFilters[index] = remote.withLocalOnlyPeers(from: filter)
                }
            }
            let localFilterIds = localFilters.map { $0.id }
            let reorderedLocally = localFilterIds != locallyKnownRemoteFilterIds.filter { localFilterIds.contains($0) } + localFilterIds.filter { !locallyKnownRemoteFilterIds.contains($0) }
            if !reorderedLocally {
                let remotePosition: (ChatListFilter) -> Int? = { filter in
                    return remoteFilterIds.firstIndex(of: filter.id)
                }
                let onServer = mergedFilters.filter { remotePosition($0) != nil }.sorted(by: { remotePosition($0)! < remotePosition($1)! })
                mergedFilters = onServer + mergedFilters.filter { remotePosition($0) == nil }
            }

            let mergedFilterIds = mergedFilters.map { $0.id }
            
            // What the server has once the calls below have run: only the calls that succeeded move the stored base
            // (`remoteFilters`, `remoteDisplayTags`), so a failed change is sent again by the next sync (M6's O-4: the
            // base was set to the merged result whatever the calls answered, and the change was never retried).
            let succeededDeletions = Atomic<Set<Int32>>(value: Set())
            let succeededUpdates = Atomic<Set<Int32>>(value: Set())
            let reorderSucceeded = Atomic<Bool>(value: false)
            let tagsSucceeded = Atomic<Bool>(value: false)
            var deletedIds = Set<Int32>()
            var updatedIds = Set<Int32>()
            
            // Each answered call moves the stored base at once (the truth server's chat folders, finding K; owner,
            // 2026-11-04: "Store per answer (Recommended)"), so an app killed before the sync's end still knows what the
            // server holds; the last transaction below stores the same base, computed from every answer, as before. The
            // base moved only there, so a kill in between lost every answered call (a folder deleted elsewhere
            // meanwhile was then sent again as new, a local deletion undone).
            let storeAnswered: (@escaping (inout ChatListFiltersState) -> Void) -> Signal<Never, NoError> = { f in
                return postbox.transaction { transaction -> Void in
                    let _ = updateChatListFiltersState(transaction: transaction, { state in
                        var state = state
                        f(&state)
                        return state
                    })
                }
                |> ignoreValues
            }
            
            var deleteSignals: Signal<Never, NoError> = .complete()
            for filter in remoteFilters {
                if !mergedFilterIds.contains(where: { $0 == filter.id }) {
                    let id = filter.id
                    deletedIds.insert(id)
                    deleteSignals = deleteSignals
                    |> then(
                        _internal_requestUpdateChatListFilter(postbox: postbox, network: network, id: filter.id, filter: nil, retryingTransientErrors: true, once: once)
                        |> beforeCompleted {
                            let _ = succeededDeletions.modify { $0.union([id]) }
                        }
                        |> then(storeAnswered({ state in
                            state.remoteFilters = (state.remoteFilters ?? []).filter { $0.id != id }
                        }) |> castError(RequestUpdateChatListFilterError.self))
                        |> `catch` { _ -> Signal<Never, NoError> in
                            return .complete()
                        }
                        |> ignoreValues
                    )
                }
            }
            
            var addSignals: Signal<Never, NoError> = .complete()
            for filter in mergedFilters {
                let updated: Bool
                if let index = remoteFilters.firstIndex(where: { $0.id == filter.id }) {
                    updated = remoteFilters[index].withLocalOnlyPeers(from: filter) != filter
                } else {
                    updated = true
                }
                if updated {
                    let id = filter.id
                    updatedIds.insert(id)
                    addSignals = addSignals
                    |> then(
                        _internal_requestUpdateChatListFilter(postbox: postbox, network: network, id: filter.id, filter: filter, retryingTransientErrors: true, once: once)
                        |> beforeCompleted {
                            let _ = succeededUpdates.modify { $0.union([id]) }
                        }
                        |> then(storeAnswered({ state in
                            var base = state.remoteFilters ?? []
                            if let index = base.firstIndex(where: { $0.id == id }) {
                                base[index] = filter
                            } else {
                                base.append(filter)
                            }
                            state.remoteFilters = base
                        }) |> castError(RequestUpdateChatListFilterError.self))
                        |> `catch` { _ -> Signal<Never, NoError> in
                            return .complete()
                        }
                        |> ignoreValues
                    )
                }
            }
            
            let reorderFilters: Signal<Never, NoError>
            let reorderNeeded = mergedFilterIds != remoteFilterIds
            if reorderNeeded {
                reorderFilters = requestRetryingTransientErrors(network.request(Api.functions.messages.updateDialogFiltersOrder(order: mergedFilters.map { $0.id })), once: once, logTag: "SynchronizeChatListFilters", describe: { "messages.updateDialogFiltersOrder" })
                |> ignoreValues
                |> beforeCompleted {
                    let _ = reorderSucceeded.swap(true)
                }
                |> `catch` { _ -> Signal<Never, NoError> in
                    return .complete()
                }
                |> then(deferred { () -> Signal<Never, NoError> in
                    guard reorderSucceeded.with({ $0 }) else {
                        return .complete()
                    }
                    return storeAnswered({ state in
                        let position: (ChatListFilter) -> Int = { filter in
                            return mergedFilterIds.firstIndex(of: filter.id) ?? mergedFilterIds.count
                        }
                        state.remoteFilters = (state.remoteFilters ?? []).enumerated().sorted(by: { lhs, rhs in
                            let lhsPosition = position(lhs.element)
                            let rhsPosition = position(rhs.element)
                            if lhsPosition != rhsPosition {
                                return lhsPosition < rhsPosition
                            }
                            return lhs.offset < rhs.offset
                        }).map { $0.element }
                    })
                })
            } else {
                reorderFilters = .complete()
            }
            
            let updateTagsEnabled: Signal<Never, NoError>
            let tagsNeeded = localDisplayTags != remoteTagsEnabled
            if tagsNeeded {
                updateTagsEnabled = requestRetryingTransientErrors(network.request(Api.functions.messages.toggleDialogFilterTags(enabled: localDisplayTags ? .boolTrue : .boolFalse)), once: once, logTag: "SynchronizeChatListFilters", describe: { "messages.toggleDialogFilterTags" })
                |> ignoreValues
                |> beforeCompleted {
                    let _ = tagsSucceeded.swap(true)
                }
                |> `catch` { _ -> Signal<Never, NoError> in
                    return .complete()
                }
            } else {
                updateTagsEnabled = .complete()
            }
            
            // The answer itself moves the base at once (core seed 70 again; owner, 2026-11-04: "Store at answer
            // (Recommended)"): every folder the merge keeps as the server has it takes the server's copy, a folder the
            // server no longer has and the merge drops leaves it, and the base takes the server's order when the merge
            // keeps it. They reached the base only in the last write, so a kill before it left a stale copy, and a later
            // change back to that copy read as no change.
            // The local folders move with it (the merge applied onto them, as the last write does), so a sync stopped
            // after this write leaves the two agreeing: the base alone moved made a folder made elsewhere read as
            // deleted here, and one deleted elsewhere as made here, by the next sync.
            let storeAtAnswer = storeAnswered({ state in
                state.filters = chatListFiltersMergedOntoCurrent(current: state.filters, read: localFilters, merged: mergedFilters)
                var base = state.remoteFilters ?? []
                for remoteFilter in remoteFilters {
                    guard let merged = mergedFilters.first(where: { $0.id == remoteFilter.id }), remoteFilter.withLocalOnlyPeers(from: merged) == merged else {
                        continue
                    }
                    if let index = base.firstIndex(where: { $0.id == remoteFilter.id }) {
                        base[index] = merged
                    } else {
                        base.append(merged)
                    }
                }
                base.removeAll(where: { filter in !remoteFilterIds.contains(filter.id) && !mergedFilterIds.contains(filter.id) })
                if !reorderedLocally {
                    let position: (ChatListFilter) -> Int = { filter in
                        return remoteFilterIds.firstIndex(of: filter.id) ?? remoteFilterIds.count
                    }
                    base = base.enumerated().sorted(by: { lhs, rhs in
                        let lhsPosition = position(lhs.element)
                        let rhsPosition = position(rhs.element)
                        if lhsPosition != rhsPosition {
                            return lhsPosition < rhsPosition
                        }
                        return lhs.offset < rhs.offset
                    }).map { $0.element }
                }
                state.remoteFilters = base
            })
            
            return storeAtAnswer
            |> then(
                deleteSignals
            )
            |> then(
                addSignals
            )
            |> then(
                reorderFilters
            )
            |> then(
                updateTagsEnabled
            )
            |> then(
                postbox.transaction { transaction -> Void in
                    let _ = updateChatListFiltersState(transaction: transaction, { state in
                        var state = state
                        state.filters = chatListFiltersMergedOntoCurrent(current: state.filters, read: localFilters, merged: mergedFilters)
                        state.remoteFilters = chatListFiltersKnownToServer(
                            remoteFilters: remoteFilters,
                            mergedFilters: mergedFilters,
                            deletedIds: deletedIds,
                            succeededDeletions: succeededDeletions.with { $0 },
                            updatedIds: updatedIds,
                            succeededUpdates: succeededUpdates.with { $0 },
                            reordered: !reorderNeeded || reorderSucceeded.with { $0 }
                        )
                        if !tagsNeeded || tagsSucceeded.with({ $0 }) {
                            state.remoteDisplayTags = state.displayTags
                        } else {
                            state.remoteDisplayTags = remoteTagsEnabled
                        }
                        return state
                    })
                }
                |> ignoreValues
            )
        }
    }
}

/// The folders the sync stores: its merge (`merged`, made from the local folders it read, `read`) applied onto the local
/// folders as they are now (`current`), so a change the app made while the sync was out is kept, and the sync it queued
/// sends it (the truth server's chat folders, core seed 70; owner, 2026-11-04: "Merge onto current (Recommended)"). A
/// folder unchanged since the read takes the merge's (and is gone if the merge dropped it: a deletion wins); one changed
/// or made since keeps the app's; one deleted since stays deleted; the order is the merge's unless the app added,
/// deleted or reordered folders since, then the app's, the merge's new folders after it. The sync stored its merge over
/// the change, and the queued sync found nothing to send.
func chatListFiltersMergedOntoCurrent(current: [ChatListFilter], read: [ChatListFilter], merged: [ChatListFilter]) -> [ChatListFilter] {
    if current == read {
        return merged
    }
    let currentIds = current.map { $0.id }
    let readIds = read.map { $0.id }
    let sequence: [Int32]
    if currentIds != readIds {
        sequence = currentIds + merged.map { $0.id }.filter { !currentIds.contains($0) && !readIds.contains($0) }
    } else {
        sequence = merged.map { $0.id }
    }
    var result: [ChatListFilter] = []
    for id in sequence {
        let currentFilter = current.first(where: { $0.id == id })
        let readFilter = read.first(where: { $0.id == id })
        let mergedFilter = merged.first(where: { $0.id == id })
        if let currentFilter {
            if let readFilter {
                if readFilter == currentFilter {
                    if let mergedFilter {
                        result.append(mergedFilter)
                    }
                } else if mergedFilter != nil {
                    result.append(currentFilter)
                }
            } else {
                result.append(currentFilter)
            }
        } else if readFilter == nil, let mergedFilter {
            result.append(mergedFilter)
        }
    }
    return result
}

/// The server's folders after a sync sent `deletedIds` (deletions), `updatedIds` (updates and additions) and, when
/// needed, a reorder to `mergedFilters`, of which only the `succeeded…` ones (and the reorder when `reordered`) were
/// answered: the stored base of the next sync's three-way merge (M6's O-4). With every call answered it is
/// `mergedFilters`, as before; otherwise a failed deletion keeps the server's folder, a failed update keeps the server's
/// version (a failed addition leaves the folder out), and a failed reorder keeps the server's order, so the next sync
/// finds the difference and sends it again.
func chatListFiltersKnownToServer(remoteFilters: [ChatListFilter], mergedFilters: [ChatListFilter], deletedIds: Set<Int32>, succeededDeletions: Set<Int32>, updatedIds: Set<Int32>, succeededUpdates: Set<Int32>, reordered: Bool) -> [ChatListFilter] {
    if deletedIds.isSubset(of: succeededDeletions) && updatedIds.isSubset(of: succeededUpdates) && reordered {
        return mergedFilters
    }
    var result: [ChatListFilter] = []
    for remoteFilter in remoteFilters {
        if deletedIds.contains(remoteFilter.id) {
            if !succeededDeletions.contains(remoteFilter.id) {
                result.append(remoteFilter)
            }
        } else if let mergedFilter = mergedFilters.first(where: { $0.id == remoteFilter.id }), !updatedIds.contains(remoteFilter.id) || succeededUpdates.contains(remoteFilter.id) {
            result.append(mergedFilter)
        } else {
            result.append(remoteFilter)
        }
    }
    for mergedFilter in mergedFilters {
        if !remoteFilters.contains(where: { $0.id == mergedFilter.id }) && succeededUpdates.contains(mergedFilter.id) {
            result.append(mergedFilter)
        }
    }
    if reordered {
        let mergedFilterIds = mergedFilters.map { $0.id }
        let position: (ChatListFilter) -> Int = { filter in
            return mergedFilterIds.firstIndex(of: filter.id) ?? mergedFilterIds.count
        }
        result = result.enumerated().sorted(by: { lhs, rhs in
            let lhsPosition = position(lhs.element)
            let rhsPosition = position(rhs.element)
            if lhsPosition != rhsPosition {
                return lhsPosition < rhsPosition
            }
            return lhs.offset < rhs.offset
        }).map { $0.element }
    }
    return result
}
