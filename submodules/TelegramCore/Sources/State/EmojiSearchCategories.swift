import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import NetworkPrimitives

public final class EmojiSearchCategories: Equatable, Codable {
    public enum Kind: Int64 {
        case emoji = 0
        case status = 1
        case avatar = 2
        case combinedChatStickers = 3
    }

    public struct Group: Codable, Equatable {
        enum CodingKeys: String, CodingKey {
            case id
            case title
            case identifiers
            case kind
        }
        
        public enum Kind: Int32, Codable {
            case generic
            case greeting
            case premium
        }
        
        public var id: Int64
        public var title: String
        public var identifiers: [String]
        public var kind: Kind

        public init(id: Int64, title: String, identifiers: [String], kind: Kind) {
            self.id = id
            self.title = title
            self.identifiers = identifiers
            self.kind = kind
        }
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            
            self.id = try container.decode(Int64.self, forKey: .id)
            self.title = try container.decode(String.self, forKey: .title)
            self.identifiers = try container.decode([String].self, forKey: .identifiers)
            self.kind = ((try container.decodeIfPresent(Int32.self, forKey: .kind)).flatMap(Kind.init(rawValue:))) ?? .generic
        }
        
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            try container.encode(self.id, forKey: .id)
            try container.encode(self.title, forKey: .title)
            try container.encode(self.identifiers, forKey: .identifiers)
            try container.encode(self.kind.rawValue, forKey: .kind)
        }
    }
    
    private enum CodingKeys: String, CodingKey {
        case newHash
        case groups
    }
    
    public let hash: Int32
    public let groups: [Group]
    
    public init(
        hash: Int32,
        groups: [Group]
    ) {
        self.hash = hash
        self.groups = groups
    }
    
    public static func ==(lhs: EmojiSearchCategories, rhs: EmojiSearchCategories) -> Bool {
        if lhs === rhs {
            return true
        }
        if lhs.hash != rhs.hash {
            return false
        }
        if lhs.groups != rhs.groups {
            return false
        }
        return true
    }
    
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        self.hash = try container.decodeIfPresent(Int32.self, forKey: .newHash) ?? 0
        self.groups = try container.decode([Group].self, forKey: .groups)
    }
    
    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        
        try container.encode(self.hash, forKey: .newHash)
        try container.encode(self.groups, forKey: .groups)
    }
}

func _internal_cachedEmojiSearchCategories(postbox: Postbox, kind: EmojiSearchCategories.Kind) -> Signal<EmojiSearchCategories?, NoError> {
    return postbox.transaction { transaction -> EmojiSearchCategories? in
        return _internal_cachedEmojiSearchCategories(transaction: transaction, kind: kind)
    }
}

func _internal_cachedEmojiSearchCategories(transaction: Transaction, kind: EmojiSearchCategories.Kind) -> EmojiSearchCategories? {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: kind.rawValue)
    
    let cached = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.emojiSearchCategories, key: key))?.get(EmojiSearchCategories.self)
    if let cached = cached {
        return cached
    } else {
        return nil
    }
}

func _internal_setCachedEmojiSearchCategories(transaction: Transaction, categories: EmojiSearchCategories, kind: EmojiSearchCategories.Kind) {
    let key = ValueBoxKey(length: 8)
    key.setInt64(0, value: kind.rawValue)
    
    if let entry = CodableEntry(categories) {
        transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.emojiSearchCategories, key: key), entry: entry)
    }
}

/// One refresh of an emoji group list (launch sync time, Part 4b): the kind's request with the stored hash when
/// `sendsHash`, the answer stored, the groups' icon documents resolved (`messages.getCustomEmojiDocuments` for the unknown
/// ones), then the outcome; the icons' downloads go on in the same signal after it. As the loop always did, an error runs
/// the same follow-up over the cached groups before it reports the failure.
func synchronizeEmojiSearchCategoriesOnce(postbox: Postbox, network: Network, kind: EmojiSearchCategories.Kind, sendsHash: Bool) -> Signal<RefreshOutcome, NoError> {
    return _internal_cachedEmojiSearchCategories(postbox: postbox, kind: kind)
    |> mapToSignal { current -> Signal<RefreshAnswer<Api.messages.EmojiGroups>, NoError> in
        let hash = sendsHash ? (current?.hash ?? 0) : 0
        let signal: Signal<Api.messages.EmojiGroups, MTRpcError>
        switch kind {
        case .emoji:
            signal = network.request(Api.functions.messages.getEmojiGroups(hash: hash))
        case .status:
            signal = network.request(Api.functions.messages.getEmojiStatusGroups(hash: hash))
        case .avatar:
            signal = network.request(Api.functions.messages.getEmojiProfilePhotoGroups(hash: hash))
        case .combinedChatStickers:
            signal = network.request(Api.functions.messages.getEmojiStickerGroups(hash: hash))
        }
        return refreshAnswer(signal)
    }
    |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
        let result: Api.messages.EmojiGroups
        let outcome: RefreshOutcome
        switch answer {
        case let .error(error):
            result = .emojiGroupsNotModified
            outcome = refreshOutcome(failure: error)
        case let .value(value):
            result = value
            outcome = .answered(nextMillis: nil)
        }
        return postbox.transaction { transaction -> [Int64] in
            switch result {
            case let .emojiGroups(emojiGroupsData):
                let (hash, groups) = (emojiGroupsData.hash, emojiGroupsData.groups)
                let categories = EmojiSearchCategories(
                    hash: hash,
                    groups: groups.compactMap { item -> EmojiSearchCategories.Group? in
                        switch item {
                        case let .emojiGroup(emojiGroupData):
                            let (title, iconEmojiId, emoticons) = (emojiGroupData.title, emojiGroupData.iconEmojiId, emojiGroupData.emoticons)
                            return EmojiSearchCategories.Group(
                                id: iconEmojiId,
                                title: title,
                                identifiers: emoticons,
                                kind: .generic
                            )
                        case let .emojiGroupGreeting(emojiGroupGreetingData):
                            let (title, iconEmojiId, emoticons) = (emojiGroupGreetingData.title, emojiGroupGreetingData.iconEmojiId, emojiGroupGreetingData.emoticons)
                            return EmojiSearchCategories.Group(
                                id: iconEmojiId,
                                title: title,
                                identifiers: emoticons,
                                kind: .greeting
                            )
                        case let .emojiGroupPremium(emojiGroupPremiumData):
                            let (title, iconEmojiId) = (emojiGroupPremiumData.title, emojiGroupPremiumData.iconEmojiId)
                            return EmojiSearchCategories.Group(
                                id: iconEmojiId,
                                title: title,
                                identifiers: [],
                                kind: .premium
                            )
                        }
                    }
                )
                _internal_setCachedEmojiSearchCategories(transaction: transaction, categories: categories, kind: kind)
            case .emojiGroupsNotModified:
                break
            }
            
            var fileIds: [Int64] = []
            if let cached = _internal_cachedEmojiSearchCategories(transaction: transaction, kind: kind) {
                for group in cached.groups {
                    fileIds.append(group.id)
                }
            }
            return fileIds
        }
        |> mapToSignal { fileIds -> Signal<RefreshOutcome, NoError> in
            return _internal_resolveInlineStickers(postbox: postbox, network: network, fileIds: fileIds)
            |> mapToSignal { files -> Signal<RefreshOutcome, NoError> in
                var fetchSignals: Signal<Never, NoError> = .complete()
                for (_, file) in files {
                    let signal = fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: file.resource))
                    |> ignoreValues
                    |> `catch` { _ -> Signal<Never, NoError> in
                        return .complete()
                    }
                    fetchSignals = fetchSignals |> then(signal)
                }
                return .single(outcome)
                |> then(refreshQuiet(fetchSignals))
            }
        }
    }
}

func managedSynchronizeEmojiSearchCategories(postbox: Postbox, network: Network, kind: EmojiSearchCategories.Kind) -> Signal<Never, NoError> {
    let poll = synchronizeEmojiSearchCategoriesOnce(postbox: postbox, network: network, kind: kind, sendsHash: true)
    |> ignoreValues
    
    return (
    	poll
    	|> then(
    		.complete()
    		|> suspendAwareDelay(1.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue())
    	)
    )
    |> restart
}
