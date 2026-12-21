import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

/// News's saved settings (`FeedSettings`, layer 237): every answer that carries them is complete, so the cache always
/// holds the server's whole object. Absent fields are part of the contract, not errors: no `open_added` is For you, no
/// translation language is translation off, no exclusions is an empty list.
public struct EngineFeedSettings: Codable, Equatable {
    /// Added leaves out the posts of ordinary archived channels (default false: they are in).
    public var excludeArchive: Bool
    /// The chat folders (2…255) whose channels make up Added; empty: every channel. Channels added to News
    /// (`in_news`) are in Added whatever this says.
    public var filterIds: [Int32]
    /// The tab the user picked last: Added, else For you.
    public var openAdded: Bool
    /// For you's translation: on with a language, off with none.
    public var forYouTranslateToLanguage: String?
    public var forYouDoNotTranslateLanguages: [String]

    public init(excludeArchive: Bool, filterIds: [Int32], openAdded: Bool, forYouTranslateToLanguage: String?, forYouDoNotTranslateLanguages: [String]) {
        self.excludeArchive = excludeArchive
        self.filterIds = filterIds
        self.openAdded = openAdded
        self.forYouTranslateToLanguage = forYouTranslateToLanguage
        self.forYouDoNotTranslateLanguages = forYouDoNotTranslateLanguages
    }

    /// What a client starts from before the server has said anything.
    public static let `default` = EngineFeedSettings(excludeArchive: false, filterIds: [], openAdded: false, forYouTranslateToLanguage: nil, forYouDoNotTranslateLanguages: [])
}

/// Added's sources as a save sends them (`FeedSourcesSettings`): the archive's flag always (absent on the wire is
/// false), the folders when given (nil keeps the saved ones; an empty list clears them, every channel).
public struct EngineFeedSourcesSettings: Equatable {
    public var excludeArchive: Bool
    public var filterIds: [Int32]?

    public init(excludeArchive: Bool, filterIds: [Int32]?) {
        self.excludeArchive = excludeArchive
        self.filterIds = filterIds
    }
}

/// A channel hidden from For you, with when it was hidden.
public struct EngineFeedHiddenChannel: Equatable {
    public let peer: EnginePeer
    public let hiddenAt: Int32
    /// The channel's subscribers as the answer's chat carries them (`participants_count`); nil when it does not.
    public let subscriberCount: Int32?

    public init(peer: EnginePeer, hiddenAt: Int32, subscriberCount: Int32?) {
        self.peer = peer
        self.hiddenAt = hiddenAt
        self.subscriberCount = subscriberCount
    }
}

/// One page of hidden channels, newest first. `nextOffset` nil: the last page.
public struct EngineFeedHiddenChannelsPage: Equatable {
    public let count: Int32
    public let items: [EngineFeedHiddenChannel]
    public let nextOffset: String?

    public init(count: Int32, items: [EngineFeedHiddenChannel], nextOffset: String?) {
        self.count = count
        self.items = items
        self.nextOffset = nextOffset
    }
}

public enum EngineFeedSettingsError: Equatable {
    case generic
    /// The server keeps at most 1000 hidden channels and removes none by itself.
    case hiddenChannelsLimit
}

func storeFeedSettings(transaction: Transaction, _ settings: EngineFeedSettings) {
    if let entry = CodableEntry(settings) {
        transaction.putItemCacheEntry(id: feedSettingsEntryId(), entry: entry)
    }
}

/// The flags of a sources save: bit 0 the archive's exclusion, bit 1 the folders when given.
func feedSourcesSettingsFlags(_ sources: EngineFeedSourcesSettings) -> Int32 {
    var flags: Int32 = 0
    if sources.excludeArchive {
        flags |= 1 << 0
    }
    if sources.filterIds != nil {
        flags |= 1 << 1
    }
    return flags
}

/// The flags of `feed.setForYouSettings`: bit 0 a target language (none turns translation off), bit 1 the exclusions
/// when given (none keeps the saved list; an empty one clears it).
func forYouSettingsFlags(translateToLanguage: String?, doNotTranslateLanguages: [String]?) -> Int32 {
    var flags: Int32 = 0
    if let translateToLanguage, !translateToLanguage.isEmpty {
        flags |= 1 << 0
    }
    if doNotTranslateLanguages != nil {
        flags |= 1 << 1
    }
    return flags
}

/// `feed.translatePosts` takes at most 20 posts of at most 32,000 characters together: the posts in order, cut into
/// batches no larger. A post longer than the limit alone goes in a batch of its own.
func feedTranslationBatches<T>(_ items: [T], length: (T) -> Int, maxCount: Int = 20, maxLength: Int = 32000) -> [[T]] {
    var batches: [[T]] = []
    var current: [T] = []
    var currentLength = 0
    for item in items {
        let itemLength = length(item)
        if !current.isEmpty && (current.count >= maxCount || currentLength + itemLength > maxLength) {
            batches.append(current)
            current = []
            currentLength = 0
        }
        current.append(item)
        currentLength += itemLength
    }
    if !current.isEmpty {
        batches.append(current)
    }
    return batches
}

#if TELEGRAM_NEWS_FEED_API
extension EngineFeedSettings {
    init(apiSettings: Api.FeedSettings) {
        switch apiSettings {
        case let .feedSettings(data):
            let language = data.forYouTranslateToLang.flatMap { $0.isEmpty ? nil : $0 }
            self.init(excludeArchive: (data.flags & (1 << 0)) != 0, filterIds: data.filterIds, openAdded: (data.flags & (1 << 1)) != 0, forYouTranslateToLanguage: language, forYouDoNotTranslateLanguages: data.forYouDoNotTranslateLangs ?? [])
        }
    }
}

extension EngineFeedSourcesSettings {
    var apiSettings: Api.FeedSourcesSettings {
        return .feedSourcesSettings(.init(flags: feedSourcesSettingsFlags(self), filterIds: self.filterIds))
    }
}

private func feedSettingsResult(_ account: Account, _ signal: Signal<Api.FeedSettings, MTRpcError>, label: String) -> Signal<EngineFeedSettings, EngineFeedSettingsError> {
    return signal
    |> mapError { error -> EngineFeedSettingsError in
        Logger.shared.log("FeedSettings", "\(label): \(error.errorDescription ?? "error")")
        return .generic
    }
    |> mapToSignal { result -> Signal<EngineFeedSettings, EngineFeedSettingsError> in
        let settings = EngineFeedSettings(apiSettings: result)
        return account.postbox.transaction { transaction -> EngineFeedSettings in
            storeFeedSettings(transaction: transaction, settings)
            return settings
        }
        |> castError(EngineFeedSettingsError.self)
    }
}
#endif

/// The cached settings (nil before the first answer that carried them) and their changes, read from the device only.
func _internal_feedSettings(account: Account) -> Signal<EngineFeedSettings?, NoError> {
    let key = PostboxViewKey.cachedItem(feedSettingsEntryId())
    return account.postbox.combinedView(keys: [key])
    |> map { views -> EngineFeedSettings? in
        return (views.views[key] as? CachedItemView)?.value?.get(EngineFeedSettings.self)
    }
    |> distinctUntilChanged
}

/// `feed.getSettings`: the whole saved settings without loading a feed, stored.
func _internal_refreshFeedSettings(account: Account) -> Signal<EngineFeedSettings, EngineFeedSettingsError> {
#if TELEGRAM_NEWS_FEED_API
    return feedSettingsResult(account, account.network.request(Api.functions.feed.getSettings()), label: "getSettings")
#else
    // Parked (TELEGRAM_NEWS_FEED_API off): the defaults, nothing sent.
    return .single(.default)
#endif
}

/// `feed.setSelectedTab`: the user's own pick only (paging, search and background refreshes never send it).
func _internal_setFeedSelectedTab(account: Account, openAdded: Bool) -> Signal<EngineFeedSettings, EngineFeedSettingsError> {
#if TELEGRAM_NEWS_FEED_API
    return feedSettingsResult(account, account.network.request(Api.functions.feed.setSelectedTab(openAdded: openAdded ? .boolTrue : .boolFalse)), label: "setSelectedTab")
#else
    return .single(.default)
#endif
}

/// `feed.setForYouSettings`: For you's translation as a whole. `translateToLanguage` nil turns it off (the server reads
/// a missing language as off, so a change of the exclusions alone resends the language); `doNotTranslateLanguages` nil
/// keeps the saved list, an empty one clears it.
func _internal_setForYouTranslation(account: Account, translateToLanguage: String?, doNotTranslateLanguages: [String]?) -> Signal<EngineFeedSettings, EngineFeedSettingsError> {
#if TELEGRAM_NEWS_FEED_API
    let flags = forYouSettingsFlags(translateToLanguage: translateToLanguage, doNotTranslateLanguages: doNotTranslateLanguages)
    let language = (flags & (1 << 0)) != 0 ? translateToLanguage : nil
    return feedSettingsResult(account, account.network.request(Api.functions.feed.setForYouSettings(flags: flags, translateToLang: language, doNotTranslateLangs: doNotTranslateLanguages)), label: "setForYouSettings")
#else
    return .single(.default)
#endif
}

/// Saves Added's sources: only `feed.getFeed` with `settings` does (filter 0, as every request of this client); its
/// answer, modified or not, carries the whole settings, stored. One post is asked for: the Added feed is loaded anew by its
/// caller.
func _internal_saveFeedSources(account: Account, sources: EngineFeedSourcesSettings) -> Signal<EngineFeedSettings, EngineFeedSettingsError> {
#if TELEGRAM_NEWS_FEED_API
    let flags: Int32 = 1 << 4
    return account.network.request(Api.functions.feed.getFeed(flags: flags, filterId: 0, settings: sources.apiSettings, offsetPosition: nil, addOffset: 0, limit: 1, maxPosition: nil, minPosition: nil, hash: 0))
    |> mapError { error -> EngineFeedSettingsError in
        Logger.shared.log("FeedSettings", "getFeed(settings): \(error.errorDescription ?? "error")")
        return .generic
    }
    |> mapToSignal { result -> Signal<EngineFeedSettings, EngineFeedSettingsError> in
        let settings: EngineFeedSettings
        switch parseFeedMessages(result) {
        case let .notModified(value):
            settings = value
        case let .page(page):
            settings = page.settings
        }
        return account.postbox.transaction { transaction -> EngineFeedSettings in
            storeFeedSettings(transaction: transaction, settings)
            return settings
        }
        |> castError(EngineFeedSettingsError.self)
    }
#else
    return .single(.default)
#endif
}

/// `feed.translatePosts`: the stored posts' texts into `toLanguage`, in batches the server takes (20 posts, 32,000
/// characters), each stored on its post as `TranslationMessageAttribute` (a merge keeps it only while the text is
/// unchanged, so an edit drops it). A post the server could not read (an empty result) keeps none. Posts without text
/// are skipped. Completes when every batch was answered or failed.
func _internal_translateFeedPosts(account: Account, messageIds: [EngineMessage.Id], toLanguage: String) -> Signal<Never, NoError> {
#if TELEGRAM_NEWS_FEED_API
    return account.postbox.transaction { transaction -> [(EngineMessage.Id, Api.InputPeer, Int)] in
        var items: [(EngineMessage.Id, Api.InputPeer, Int)] = []
        for id in messageIds {
            guard let message = transaction.getMessage(id), !message.text.isEmpty, let peer = transaction.getPeer(id.peerId), let inputPeer = apiInputPeer(peer) else {
                continue
            }
            if let translation = message.attributes.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute, translation.toLang == toLanguage {
                continue
            }
            items.append((id, inputPeer, message.text.utf16.count))
        }
        return items
    }
    |> mapToSignal { items -> Signal<Never, NoError> in
        let batches = feedTranslationBatches(items, length: { $0.2 })
        let requests = batches.map { batch -> Signal<Never, NoError> in
            let posts = batch.map { Api.InputFeedPost.inputFeedPost(.init(peer: $0.1, msgId: $0.0.id)) }
            return account.network.request(Api.functions.feed.translatePosts(posts: posts, toLang: toLanguage))
            |> map(Optional.init)
            |> `catch` { error -> Signal<Api.messages.TranslatedText?, NoError> in
                Logger.shared.log("FeedSettings", "translatePosts(\(batch.count)): \(error.errorDescription ?? "error")")
                return .single(nil)
            }
            |> mapToSignal { result -> Signal<Never, NoError> in
                guard case let .translateResult(data)? = result else {
                    return .complete()
                }
                return account.postbox.transaction { transaction -> Void in
                    for (index, text) in data.result.enumerated() where index < batch.count {
                        guard case let .textWithEntities(textData) = text, !textData.text.isEmpty else {
                            continue
                        }
                        let attribute = TranslationMessageAttribute(text: textData.text, entities: messageTextEntitiesFromApiEntities(textData.entities), toLang: toLanguage)
                        transaction.updateMessage(batch[index].0, update: { currentMessage in
                            let storeForwardInfo = currentMessage.forwardInfo.flatMap(StoreMessageForwardInfo.init)
                            var attributes = currentMessage.attributes.filter { !($0 is TranslationMessageAttribute) }
                            attributes.append(attribute)
                            return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))
                        })
                    }
                }
                |> ignoreValues
            }
        }
        // One batch after another: the server rations translation.
        return requests.reduce(Signal<Never, NoError>.complete()) { result, request in
            return result |> then(request)
        }
    }
#else
    return .complete()
#endif
}

/// `feed.getHiddenChannels`: one page (`limit` 1…100), newest first; `query` searches titles and usernames first.
func _internal_feedHiddenChannels(account: Account, query: String?, offset: String, limit: Int32) -> Signal<EngineFeedHiddenChannelsPage?, NoError> {
#if TELEGRAM_NEWS_FEED_API
    var flags: Int32 = 0
    if query != nil {
        flags |= 1 << 0
    }
    return account.network.request(Api.functions.feed.getHiddenChannels(flags: flags, query: query, offset: offset, limit: max(1, min(100, limit))))
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.feed.HiddenChannels?, NoError> in
        Logger.shared.log("FeedSettings", "getHiddenChannels: \(error.errorDescription ?? "error")")
        return .single(nil)
    }
    |> mapToSignal { result -> Signal<EngineFeedHiddenChannelsPage?, NoError> in
        guard case let .hiddenChannels(data)? = result else {
            return .single(nil)
        }
        let accountPeerId = account.peerId
        return account.postbox.transaction { transaction -> EngineFeedHiddenChannelsPage in
            let parsedPeers = AccumulatedPeers(transaction: transaction, chats: data.chats, users: data.users)
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: parsedPeers)
            // A channel the user is not in has no cached member count: the answer's chat is where its count is.
            var subscriberCounts: [PeerId: Int32] = [:]
            for chat in data.chats {
                if case let .channel(channelData) = chat, let participantsCount = channelData.participantsCount {
                    subscriberCounts[chat.peerId] = participantsCount
                }
            }
            let items = data.items.compactMap { item -> EngineFeedHiddenChannel? in
                switch item {
                case let .hiddenChannel(itemData):
                    guard let peer = transaction.getPeer(itemData.peer.peerId) else {
                        return nil
                    }
                    return EngineFeedHiddenChannel(peer: EnginePeer(peer), hiddenAt: itemData.hiddenAt, subscriberCount: subscriberCounts[peer.id])
                }
            }
            return EngineFeedHiddenChannelsPage(count: data.count, items: items, nextOffset: data.nextOffset.isEmpty ? nil : data.nextOffset)
        }
    }
#else
    return .single(EngineFeedHiddenChannelsPage(count: 0, items: [], nextOffset: nil))
#endif
}

/// `feed.setChannelHidden`: hidden from For you only (its feed, search included); Added and the subscription stay. An
/// unhidden channel may still not come back at once (the recommendations keep their signals).
func _internal_setFeedChannelHidden(account: Account, peerId: EnginePeer.Id, hidden: Bool) -> Signal<Never, EngineFeedSettingsError> {
#if TELEGRAM_NEWS_FEED_API
    return account.postbox.transaction { transaction -> Api.InputChannel? in
        return transaction.getPeer(peerId).flatMap(apiInputChannel)
    }
    |> castError(EngineFeedSettingsError.self)
    |> mapToSignal { inputChannel -> Signal<Never, EngineFeedSettingsError> in
        guard let inputChannel else {
            return .fail(.generic)
        }
        return account.network.request(Api.functions.feed.setChannelHidden(channel: inputChannel, hidden: hidden ? .boolTrue : .boolFalse))
        |> mapError { error -> EngineFeedSettingsError in
            Logger.shared.log("FeedSettings", "setChannelHidden(\(hidden)): \(error.errorDescription ?? "error")")
            return error.errorDescription == "HIDDEN_CHANNELS_LIMIT" ? .hiddenChannelsLimit : .generic
        }
        |> ignoreValues
    }
#else
    return .complete()
#endif
}
