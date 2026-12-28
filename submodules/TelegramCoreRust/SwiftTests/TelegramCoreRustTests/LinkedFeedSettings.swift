#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func messageId(_ peer: Any, _ id: Any) -> MessageId {
    MessageId(peerId: peerId(peer), namespace: Namespaces.Message.Cloud, id: id as! Int32)
}

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func settingsValue(_ settings: EngineFeedSettings) -> Any {
    [settings.excludeArchive, settings.filterIds, settings.openAdded, optional(settings.forYouTranslateToLanguage),
     settings.forYouDoNotTranslateLanguages] as [Any]
}

private func categoriesValue(_ categories: EngineInterestCategories) -> Any {
    [categories.categories.map { [$0.id, $0.title, optional($0.emoji), optional($0.emojiFileId)] as [Any] }, categories.selectedIds] as [Any]
}

private func outcome<T, E>(_ host: OfflineAccountCase, _ signal: Signal<T, E>, _ encode: @escaping (T) -> Any) throws -> Any {
    try host.first(Signal<Any, NoError> { subscriber in
        let values = Atomic<[Any]>(value: [])
        return signal.start(next: { value in
            let encoded = encode(value)
            _ = values.modify { $0 + [encoded] }
        }, error: { error in
            subscriber.putNext(values.with { $0 } + ["error:\(error)"])
            subscriber.putCompletion()
        }, completed: {
            subscriber.putNext(values.with { $0 } + ["done"])
            subscriber.putCompletion()
        })
    })
}

private func never(_ value: Never) -> Any {
}

private func channel(_ fields: [String: Any]) -> TelegramChannel {
    var info: TelegramChannelInfo = .broadcast(.init(flags: []))
    if fields["group"] as? Bool == true {
        info = .group(.init(flags: []))
    }
    var flags = TelegramChannelFlags()
    if fields["inNews"] as? Bool == true {
        flags.insert(.isInNews)
    }
    return TelegramChannel(id: peerId(fields["peer"]!), accessHash: (fields["hash"] as? Int64).map { .personal($0) }, title: "Channel", username: nil, photo: [],
        creationDate: 1, version: 1, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func filter(_ fields: [String: Any]) -> ChatListFilter {
    let ids = { (key: String) in (fields[key] as? [Any] ?? []).map(peerId) }
    return .filter(id: fields["id"] as! Int32, title: ChatFolderTitle(text: fields["title"] as! String, entities: [], enableAnimations: true), emoticon: nil,
        data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: .init(rawValue: fields["categories"] as! Int32),
            excludeMuted: fields["excludeMuted"] as! Bool, excludeRead: fields["excludeRead"] as! Bool, excludeArchived: fields["excludeArchived"] as! Bool,
            includePeers: ChatListFilterIncludePeers(peers: ids("include"), pinnedPeers: ids("pinned")), excludePeers: ids("exclude"), color: nil))
}

private func countsValue(_ counts: EngineFeedChannelCounts) -> Any {
    [counts.archivedChannelCount, counts.folders.map { [$0.id, $0.title.text, $0.channelCount, $0.showsUnreadOnly] as [Any] }] as [Any]
}

func observeLinkedFeedSettings(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let feed = TelegramEngine(account: account).feed
        let later = Promise<Any>()
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "users": try host.seedUsers(action[1] as! [Int64], in: account)
            case "channels":
                let channels = (action[1] as! [[String: Any]]).map(channel)
                _ = try host.terminal(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: channels, update: { _, updated in updated })
                })
            case "list":
                let id = peerId(action[1])
                let group = PeerGroupId(rawValue: action[2] as! Int32)
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: action[3] as? Int32))
                })
            case "mute":
                let id = peerId(action[1])
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.updateCurrentPeerNotificationSettings([id: TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: Int32.max))])
                })
            case "filters":
                let filters = (action[1] as! [[String: Any]]).map(filter)
                _ = try host.terminal(account.postbox.transaction { tx in
                    _ = updateChatListFiltersState(transaction: tx, { state in
                        var state = state
                        state.filters = [.allChats] + filters
                        return state
                    })
                })
            case "counts": trace.append(countsValue(try host.first(feed.channelCounts())))
            case "enqueue":
                engine.enqueue(action[1] as! String, (action[2] as! [Any]).map { value in
                    if let error = value as? String { return .error(error) }
                    return .value(Data(value as! [UInt8]))
                })
            case "requests":
                let method = action[1] as! String
                requests[method] = engine.payloads(method).map { Array($0) }
            case "settings": trace.append(try host.first(feed.settings() |> map { optional($0.map(settingsValue)) }))
            case "refresh": trace.append(try outcome(host, feed.refreshSettings(), settingsValue))
            case "tab": trace.append(try outcome(host, feed.setSelectedTab(openAdded: action[1] as! Bool), settingsValue))
            case "translation":
                trace.append(try outcome(host, feed.setForYouTranslation(toLanguage: action[1] as? String, doNotTranslateLanguages: action[2] as? [String]), settingsValue))
            case "sources":
                let sources = EngineFeedSourcesSettings(excludeArchive: action[1] as! Bool, filterIds: action[2] as? [Int32])
                trace.append(try outcome(host, feed.saveAddedSources(sources), settingsValue))
            case "hidden":
                trace.append(try host.first(feed.hiddenChannels(query: action[1] as? String, offset: action[2] as! String, limit: action[3] as! Int32) |> map { page -> Any in
                    optional(page.map { page -> Any in
                        [page.count, page.items.map { [$0.peer.id.id._internalGetInt64Value(), $0.hiddenAt, optional($0.subscriberCount)] as [Any] }, optional(page.nextOffset)] as [Any]
                    })
                }))
            case "hide": trace.append(try outcome(host, feed.setChannelHidden(peerId: peerId(action[1]), hidden: action[2] as! Bool), never))
            case "interests": trace.append(try host.first(feed.interestCategories() |> map { optional($0.map(categoriesValue)) }))
            case "refreshInterests": trace.append(try outcome(host, feed.refreshInterestCategories(), never))
            case "setInterests": trace.append(try outcome(host, feed.setInterestCategories(ids: action[1] as! [Int32]), never))
            case "setInterestsLater":
                let signal = feed.setInterestCategories(ids: action[1] as! [Int32])
                later.set(Signal<Any, NoError> { subscriber in
                    signal.start(error: { error in
                        subscriber.putNext(["error:\(error)"])
                    }, completed: {
                        subscriber.putNext(["done"])
                    })
                })
            case "outcome": trace.append(try host.first(later.get()))
            case "like": trace.append(try host.first(feed.likePost(id: messageId(action[1], action[2]))))
            case "dislike": trace.append(try host.first(feed.dislikePost(id: messageId(action[1], action[2]))))
            case "message":
                let id = messageId(action[1], action[2])
                let attributes: [MessageAttribute] = (action[4] as? String).map { [TranslationMessageAttribute(text: "Old", entities: [], toLang: $0)] } ?? []
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7200, flags: [.Incoming],
                    tags: [], globalTags: [], localTags: [], forwardInfo: (action[5] as! Bool) ? StoreMessageForwardInfo(authorId: nil, sourceId: nil, sourceMessageId: nil, date: 71, authorSignature: "Sign", psaType: nil, flags: []) : nil,
                    authorId: id.peerId, text: action[3] as! String, attributes: attributes, media: [])
                _ = try host.terminal(account.postbox.transaction { $0.addMessages([message], location: .Random) })
            case "translate":
                let ids = (action[1] as! [[Any]]).map { messageId($0[0], $0[1]) }
                trace.append(try outcome(host, feed.translatePosts(ids: ids, toLanguage: action[2] as! String), never))
            case "translated":
                let id = messageId(action[1], action[2])
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    guard let message = tx.getMessage(id) else { return NSNull() }
                    let translations = message.attributes.compactMap { $0 as? TranslationMessageAttribute }.map {
                        [$0.text, $0.toLang, $0.entities.map { [$0.range.lowerBound, $0.range.upperBound] }] as [Any]
                    }
                    return [message.text.count, optional(message.forwardInfo?.authorSignature), translations] as [Any]
                }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
