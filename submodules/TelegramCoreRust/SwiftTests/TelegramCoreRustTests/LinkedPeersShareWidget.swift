#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func linkedShareNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func linkedShareId(_ value: Any) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: ._internalFromInt32Value(fields[0].int32Value), id: ._internalFromInt64Value(fields[1].int64Value))
}

private func linkedSharePeer(_ fields: [String: Any]) throws -> Peer {
    let id = linkedShareId(fields["id"]!)
    let number = id.id._internalGetInt64Value()
    switch fields["kind"] as! String {
    case "user", "bot":
        return TelegramUser(id: id, accessHash: .personal(number + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: fields["kind"] as! String == "bot" ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [],
            emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(number + 2000), title: "Channel", username: nil, photo: [],
            creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(98)),
            accessHash: 77, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedShareReactions(_ value: Any) -> [MessageReaction.Reaction]? {
    (value as? [Any])?.map { item in
        if let text = item as? String { return .builtin(text) }
        return .custom((item as! NSNumber).int64Value)
    }
}

private func linkedShareDocument(_ id: Int64) -> TelegramMediaFile {
    let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: id + 2000, size: 4, fileReference: Data([1]), fileName: nil)
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource,
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 4, attributes: [], alternativeRepresentations: [])
}

private func linkedShareGift(_ slug: String, files: [Int64] = []) -> StarGift.UniqueGift {
    StarGift.UniqueGift(id: 1, giftId: 2, title: "Gift", number: 3, slug: slug, owner: nil, attributes: files.isEmpty ? [] : [
            .model(name: "Model", file: linkedShareDocument(files[0]), rarity: .permille(1), crafted: false),
            .pattern(name: "Pattern", file: linkedShareDocument(files[1]), rarity: .rare),
            .backdrop(name: "Back", id: 1, innerColor: 2, outerColor: 3, patternColor: 4, textColor: 5, rarity: .epic)
        ],
        availability: .init(issued: 1, total: 2), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
        valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil,
        minOfferStars: nil, craftChancePermille: nil)
}

private func linkedShareTheme(_ value: Any) -> TelegramShareTheme? {
    if value is NSNull { return nil }
    if let name = value as? String {
        return name == "default" ? .default : nil
    }
    let fields = value as! [Any]
    if fields[0] as! String == "gift" {
        let files = fields.count > 2 ? (fields[2] as! [NSNumber]).map(\.int64Value) : []
        return .gift(.unique(linkedShareGift(fields[1] as! String, files: files)))
    }
    return .emojiBackdrop(emojis: linkedShareReactions(fields[1]), backdropId: (fields[2] as? NSNumber)?.int32Value)
}

private func linkedShareValue(_ theme: TelegramShareTheme?) -> Any {
    guard let theme else { return NSNull() }
    switch theme {
    case .default:
        return "default"
    case let .emojiBackdrop(emojis, backdropId):
        let values: Any = linkedShareNull(emojis.map { $0.map { reaction -> Any in
            switch reaction {
            case let .builtin(text): return text
            case let .custom(fileId): return fileId
            case .stars: return "stars"
            }
        } })
        return ["emoji", values, linkedShareNull(backdropId)] as [Any]
    case let .gift(gift):
        if case let .unique(unique) = gift {
            return ["gift", unique.slug] as [Any]
        }
        return "generic-gift"
    }
}

private func linkedShareWidget(_ widget: BotProfileWidget?) -> Any {
    linkedShareNull(widget.map { value in
        [value.canQuery, value.backgroundQuery, Array(value.payload).map(Int.init), linkedShareNull(value.publicData.map { String(decoding: $0, as: UTF8.self) }),
            linkedShareNull(value.publicDataHash), linkedShareNull(value.chatData.map { String(decoding: $0, as: UTF8.self) })] as [Any]
    })
}

func observeLinkedPeersShareWidget(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        var running: [Disposable] = []
        defer { running.forEach { $0.dispose() } }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        setupAccount(account)
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func waitRequests(_ method: String, _ count: Int) -> Int {
            let issued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count >= count }, object: nil)
            _ = XCTWaiter.wait(for: [issued], timeout: 25)
            return engine.payloads(method).count
        }
        func outcome<T, E>(_ signal: Signal<T, E>, _ encode: @escaping (T) -> Any) throws -> Any {
            let result = try host.first(signal
            |> map { value -> [Any]? in ["value", encode(value)] }
            |> `catch` { error -> Signal<[Any]?, NoError> in .single(["error", String(describing: error)]) }
            |> then(.single(nil))
            |> take(1))
            return linkedShareNull(result)
        }
        func cached(_ id: PeerId) throws -> CachedPeerData? {
            try transaction { $0.getPeerCachedData(peerId: id) }
        }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let records = try (step[1] as! [[String: Any]]).map(linkedSharePeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: records, update: { _, updated in updated }) }
            case "cached":
                let id = linkedShareId(step[1])
                let kind = step[2] as! String
                let theme = linkedShareTheme(step[3])
                _ = try transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id]) { _, _ in
                        switch kind {
                        case "user": return CachedUserData().withUpdatedShareTheme(theme)
                        case "channel": return CachedChannelData().withUpdatedShareTheme(theme)
                        default: return CachedGroupData()
                        }
                    }
                }
            case "apiTheme":
                let theme = Api.parse(Buffer(data: Data(step[1] as! [UInt8]))) as! Api.ShareTheme
                trace.append(linkedShareValue(TelegramShareTheme(apiShareTheme: theme)))
            case "local":
                trace.append(try host.first(peers.localShareTheme(peerId: linkedShareId(step[1])) |> map(linkedShareValue)))
            case "get":
                trace.append(try host.first(peers.getShareTheme(peerId: linkedShareId(step[1])) |> map(linkedShareValue)))
            case "set":
                let id = linkedShareId(step[1])
                let update: TelegramShareThemeUpdate
                if step[2] as? String == "default" {
                    update = .default
                } else {
                    let fields = step[2] as! [Any]
                    if fields[0] as! String == "gift" {
                        let reference: StarGiftReference
                        if let slug = fields[2] as? String {
                            reference = .slug(slug: slug)
                        } else {
                            reference = .peer(peerId: linkedShareId(fields[2]), id: 5)
                        }
                        update = .gift(gift: linkedShareGift(fields[1] as! String), reference: reference)
                    } else {
                        update = .emojiBackdrop(emojis: linkedShareReactions(fields[1]), backdropId: (fields[2] as? NSNumber)?.int32Value)
                    }
                }
                let result = Atomic<String?>(value: nil)
                let finished = XCTestExpectation(description: "failed")
                running.append(peers.setShareTheme(peerId: id, theme: update).start(error: { error in
                    _ = result.swap(String(describing: error))
                    finished.fulfill()
                }, completed: {
                    finished.fulfill()
                }))
                if step.count > 3 {
                    let count = waitRequests(step[3] as! String, (step[4] as! NSNumber).intValue)
                    trace.append(count)
                } else {
                    _ = XCTWaiter.wait(for: [finished], timeout: 25)
                    trace.append(linkedShareNull(result.with { $0 }))
                }
                let data = try cached(id)
                let theme = (data as? CachedUserData)?.shareTheme ?? (data as? CachedChannelData)?.shareTheme
                trace.append(linkedShareValue(theme))
            case "backdrops":
                let values = try host.first(peers.shareThemeBackdrops() |> map { next -> [Any] in
                    [next.map { [$0.id, $0.name, $0.centerColor, $0.edgeColor, $0.patternColor, $0.textColor] as [Any] }]
                } |> reduceLeft(value: [Any](), f: { $0 + $1 }))
                trace.append(values)
            case "preload":
                running.append(peers.preloadShareTheme(peerId: linkedShareId(step[1])).start())
                trace.append(waitRequests(step[2] as! String, (step[3] as! NSNumber).intValue))
            case "widget":
                let id = linkedShareId(step[1])
                trace.append(linkedShareWidget((try cached(id) as? CachedUserData)?.botProfileWidget))
            case "seedWidget":
                let id = linkedShareId(step[1])
                _ = try transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id]) { _, _ in
                        CachedUserData().withUpdatedBotProfileWidget(BotProfileWidget(canQuery: true, backgroundQuery: false, payload: Data([1]),
                            publicData: nil, publicDataHash: nil, chatData: nil))
                    }
                }
            case "query":
                let signal = _internal_requestBotProfileWidgetQueryAnswer(account: account, botId: linkedShareId(step[1]), data: Data((step[2] as! String).utf8),
                    queryType: .data(withWallet: step[3] as! Bool), timeout: (step[4] as! NSNumber).doubleValue)
                trace.append(try outcome(signal) { value in linkedShareNull(value.map { String(decoding: $0, as: UTF8.self) }) })
            case "publicData":
                let signal = _internal_requestBotProfileWidgetPublicData(account: account, botId: linkedShareId(step[1]), hash: (step[2] as? NSNumber)?.int64Value)
                trace.append(try outcome(signal) { value -> Any in
                    switch value {
                    case let .notModified(period): return ["notModified", period] as [Any]
                    case let .updated(hash, data, period): return ["updated", hash, String(decoding: data, as: UTF8.self), period] as [Any]
                    }
                })
            case "editData":
                trace.append(try outcome(_internal_editBotProfileWidgetData(account: account, publicData: step[1] as! String,
                    cacheTime: (step[2] as? NSNumber)?.int32Value)) { _ in NSNull() })
            case "editChatData":
                trace.append(try outcome(_internal_editBotProfileWidgetChatData(account: account, userId: linkedShareId(step[1]),
                    chatData: step[2] as! String)) { _ in NSNull() })
            case "pollDelays":
                trace.append((step[1] as! [NSNumber]).map { botProfileWidgetPollDelay(period: $0.int32Value) })
            case "poll":
                let disposable = _internal_pollBotProfileWidgetPublicData(account: account, botId: linkedShareId(step[1])).start()
                trace.append(waitRequests("bots.getProfileWidgetPublicData", (step[2] as! NSNumber).intValue))
                disposable.dispose()
            case "startUpdates":
                _ = try transaction { tx in
                    tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                        state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                }
                account.stateManager.reset()
            case "updates":
                let updates = Api.parse(Buffer(data: Data(step[1] as! [UInt8]))) as! Api.Updates
                account.stateManager.addUpdates(updates)
            case "waitWidget":
                let id = linkedShareId(step[1])
                let expected = step[2] as! NSObject
                let arrived = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    let data = (try? cached(id)) as? CachedUserData
                    return (linkedShareWidget(data?.botProfileWidget) as! NSObject).isEqual(expected)
                }, object: nil)
                _ = XCTWaiter.wait(for: [arrived], timeout: 25)
                trace.append(linkedShareWidget((try cached(id) as? CachedUserData)?.botProfileWidget))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
