#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias TranslateMoreFields = [String: Any]
private typealias Style = TelegramComposeAIMessageMode.CloudStyle

private final class ScriptedLocalTranslation: ExperimentalInternalTranslationService {
    let answers: [String: String]?
    let calls = Atomic<[[Any]]>(value: [])

    init(answers: [String: String]?) {
        self.answers = answers
    }

    func translate(texts: [AnyHashable: String], fromLang: String, toLang: String) -> Signal<[AnyHashable: String]?, NoError> {
        let rows = texts.map { key, text in (key.base as! MessageId, text) }.sorted { $0.0.id < $1.0.id }
        _ = self.calls.modify { $0 + [[rows.map { [$0.0.id, $0.1] as [Any] }, fromLang, toLang]] }
        guard let answers = self.answers else {
            return .single(nil)
        }
        var result: [AnyHashable: String] = [:]
        for (id, _) in rows {
            if let answer = answers["\(id.id)"] {
                result[AnyHashable(id)] = answer
            }
        }
        return .single(result)
    }
}

private func translateMoreOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func translateMoreId(_ value: Style.Id) -> [Any] {
    switch value {
    case let .standard(type): return ["standard", type]
    case let .custom(id): return ["custom", id]
    case let .slug(slug): return ["slug", slug]
    }
}

private func translateMoreReference(_ value: Style.Reference) -> [Any] {
    switch value {
    case let .standard(type): return ["standard", type]
    case let .custom(id, accessHash): return ["custom", id, accessHash]
    case let .slug(slug): return ["slug", slug]
    }
}

private func translateMoreStyleId(_ value: TelegramComposeAIMessageMode.StyleId) -> [Any] {
    switch value {
    case .neutral: return ["neutral"]
    case .prompt: return ["prompt"]
    case let .style(id): return ["style"] + translateMoreId(id)
    }
}

private func translateMoreStyle(_ value: TranslateMoreFields) -> Style {
    if let row = value["standard"] as? [Any] {
        return Style(content: .standard(Style.Standard(type: row[0] as! String, title: row[1] as! String,
            emojiFileId: (row[2] as? NSNumber)?.int64Value)))
    }
    let row = value["custom"] as! [Any]
    return Style(content: .custom(Style.Custom(isCreator: row[0] as! Bool, id: (row[1] as! NSNumber).int64Value,
        accessHash: (row[2] as! NSNumber).int64Value, slug: row[3] as! String, emojiFileId: (row[4] as? NSNumber)?.int64Value,
        title: row[5] as! String, prompt: row[6] as? String, userCount: (row[7] as? NSNumber)?.intValue,
        authorId: (row[8] as? NSNumber).map { PeerId($0.int64Value) })))
}

private struct StoredStyleContent: Codable {
    let d: Int32
}

private func translateMoreError(_ error: TranslationError) -> String {
    String(describing: error)
}

func observeLinkedMsgmoreTranslate(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        try host.seedUsers([31], in: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String {
                    return .error(error)
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        let userId = PeerId(31)
        let messageId: (Int32) -> MessageId = { MessageId(peerId: userId, namespace: Namespaces.Message.Cloud, id: $0) }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "peers":
                let group = TelegramGroup(id: PeerId((action[1] as! NSNumber).int64Value), title: "Group", photo: [], participantCount: 2,
                    role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1,
                    version: 1)
                let channel = TelegramChannel(id: PeerId((action[2] as! NSNumber).int64Value), accessHash: .personal(2051), title: "Channel",
                    username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])),
                    flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
                    storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                    emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                    sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [group, channel], update: { _, updated in updated })
                })
            case "message":
                let id = messageId((action[1] as! NSNumber).int32Value)
                let attributes: [MessageAttribute] = (action[3] as! Bool)
                    ? [RichTextMessageAttribute(instantPage: InstantPage(blocks: [], media: [:], isComplete: true, rtl: false, url: "", views: nil), fullInstantPage: nil)]
                    : []
                try host.first(account.postbox.transaction { transaction in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: 100 + id.id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: userId, text: action[2] as! String, attributes: attributes, media: [])], location: .Random)
                })
            case "local":
                let service = ScriptedLocalTranslation(answers: action[2] as? [String: String])
                let previous = engineExperimentalInternalTranslationService
                engineExperimentalInternalTranslationService = service
                defer {
                    engineExperimentalInternalTranslationService = previous
                }
                let ids = (action[1] as! [NSNumber]).map { messageId($0.int32Value) }
                let outcome = try host.first(_internal_translateMessages(account: account, messageIds: ids, fromLang: action[3] as? String,
                    toLang: "en", enableLocalIfPossible: true)
                    |> map { _ -> String in }
                    |> then(.single("done"))
                    |> `catch` { error -> Signal<String, NoError> in
                        .single(translateMoreError(error))
                    })
                trace.append([outcome, service.calls.with { $0 }] as [Any])
            case "translations":
                let ids = (action[1] as! [NSNumber]).map { messageId($0.int32Value) }
                trace.append(try host.first(account.postbox.transaction { transaction in
                    ids.map { id -> Any in
                        let attribute = transaction.getMessage(id)?.attributes.compactMap { $0 as? TranslationMessageAttribute }.first
                        return translateMoreOptional(attribute.map { [$0.text, $0.toLang, $0.instantPage != nil] as [Any] })
                    }
                }))
            case "byId":
                let outcome = try host.first(_internal_translate(network: account.network, text: action[1] as! String, toLang: "en",
                    peer: .inputPeerUser(.init(userId: 31, accessHash: 1031)), messageId: (action[2] as! NSNumber).int32Value)
                    |> map { result -> Any in translateMoreOptional(result.map { $0.0 }) }
                    |> `catch` { error -> Signal<Any, NoError> in
                        .single(translateMoreError(error))
                    })
                trace.append(outcome)
            case "richUnstored":
                let ids = (action[1] as! [NSNumber]).map { messageId($0.int32Value) }
                let outcome = try host.first(_internal_translateRichMessages(account: account,
                    inputPeer: .inputPeerUser(.init(userId: 31, accessHash: 1031)), messageIds: ids, toLang: "en", storeTranslation: false)
                    |> map { pages -> Any in pages.keys.map { $0.id }.sorted() }
                    |> `catch` { error -> Signal<Any, NoError> in
                        .single(translateMoreError(error))
                    })
                trace.append(outcome)
            case "cached":
                let peerId = PeerId((action[1] as! NSNumber).int64Value)
                let kind = action[2] as! String
                let hidden = action[3] as! Bool
                try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peerId], update: { _, current in
                        if let current {
                            return current
                        }
                        switch kind {
                        case "group": return CachedGroupData()
                        case "channel": return CachedChannelData()
                        default: return CachedSecretChatData(peerStatusSettings: nil)
                        }
                    })
                })
                _ = try host.terminal(_internal_togglePeerMessagesTranslationHidden(account: account, peerId: peerId, hidden: hidden))
                let flags = try host.first(account.postbox.transaction { transaction -> Any in
                    let data = transaction.getPeerCachedData(peerId: peerId)
                    if let data = data as? CachedGroupData {
                        return data.flags.rawValue
                    } else if let data = data as? CachedChannelData {
                        return data.flags.rawValue
                    } else {
                        return translateMoreOptional(data.map { _ in "other" })
                    }
                })
                trace.append(flags)
            case "styles":
                trace.append((action[1] as! [TranslateMoreFields]).map { value -> [Any] in
                    let style = translateMoreStyle(value)
                    let reference = style.reference
                    let decoded = CodableEntry(style)?.get(Style.self)
                    return [translateMoreStyleId(style.id), translateMoreReference(reference), translateMoreId(reference.id),
                        translateMoreStyleId(TelegramComposeAIMessageMode.StyleReference.style(reference).id), decoded == style]
                })
                trace.append([translateMoreStyleId(TelegramComposeAIMessageMode.StyleReference.neutral.id),
                    translateMoreStyleId(TelegramComposeAIMessageMode.StyleReference.prompt("p").id),
                    translateMoreId(Style.Reference.slug("s").id)] as [Any])
            case "stylesEqual":
                trace.append((action[1] as! [[TranslateMoreFields]]).map { pair in
                    translateMoreStyle(pair[0]) == translateMoreStyle(pair[1])
                })
            case "unknownStyle":
                let data = CodableEntry(StoredStyleContent(d: (action[1] as! NSNumber).int32Value))!
                trace.append(data.get(Style.Content.self) == nil)
            case "seedStyles":
                let hash = (action[1] as! NSNumber).int64Value
                try host.first(account.postbox.transaction { transaction in
                    _internal_setCachedCloudAITextStyles(transaction: transaction, styles: CachedCloudAITextStyles(items: [], hash: hash))
                })
            case "managed":
                let target = (action[1] as! NSNumber).int64Value
                let disposable = managedSynchronizeCloudAITextStyles(postbox: account.postbox, network: account.network).start()
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: 0)
                let view = PostboxViewKey.cachedItem(ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedCloudAITextStyles, key: key))
                let stored = try host.first(account.postbox.combinedView(keys: [view])
                    |> map { views in (views.views[view] as? CachedItemView)?.value?.get(CachedCloudAITextStyles.self) }
                    |> filter { $0?.hash == target })
                disposable.dispose()
                trace.append([stored!.hash, stored!.items.map { translateMoreStyleId($0.id) }] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
