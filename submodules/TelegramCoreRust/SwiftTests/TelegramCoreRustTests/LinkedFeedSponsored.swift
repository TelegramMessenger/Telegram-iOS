#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func adValue(_ message: EngineMessage) -> Any {
    let ad = message.attributes.first(where: { $0 is AdMessageAttribute }) as! AdMessageAttribute
    let entities = (message.attributes.first(where: { $0 is TextEntitiesMessageAttribute }) as? TextEntitiesMessageAttribute)?.entities.count
    var type = 0
    if case .recommended = ad.messageType {
        type = 1
    }
    let author = message.author.flatMap { peer -> [Any]? in
        guard case let .channel(channel) = peer else { return nil }
        return [channel.title, channel.photo.count, optional(channel.nameColor?.rawValue), optional(channel.backgroundEmojiId)] as [Any]
    }
    return [message.id.id, message.id.namespace, message.text, Array(ad.opaqueId), type, ad.url, ad.buttonText, optional(ad.sponsorInfo), optional(ad.additionalInfo),
            ad.canReport, ad.hasContentMedia, optional(ad.minDisplayDuration), optional(ad.maxDisplayDuration), optional(entities), message.media.count,
            optional(author)] as [Any]
}

private func stateValue(_ state: FeedSponsoredMessagesContext.State) -> Any {
    [state.generation, optional(state.firstAfterPosts), optional(state.postsBetween), state.messages.map(adValue)] as [Any]
}

private func wait(_ condition: () -> Bool, seconds: Double = 20.0) {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedFeedSponsored(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    let method = "feed.getSponsoredMessages"
    try host.withAccount { account, engine in
        let feed = TelegramEngine(account: account).feed
        var context: FeedSponsoredMessagesContext?
        let states = Atomic<[FeedSponsoredMessagesContext.State]>(value: [])
        let observer = MetaDisposable()
        defer { observer.dispose() }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "enqueue":
                engine.enqueue(method, (action[1] as! [Any]).map { value in
                    if let error = value as? String { return .error(error) }
                    return .value(Data(value as! [UInt8]))
                })
            case "seed":
                let entryId = feedSponsoredMessagesEntryId(EngineFeedSponsoredMessagesFeed(rawValue: action[1] as! UInt8)!)
                let entries = (action[3] as! [[Any]]).map { fields in
                    SponsoredMessageEntry(opaqueId: Data(fields[0] as! [UInt8]), messageType: .recommended, title: fields[1] as! String, text: fields[2] as! String,
                        textEntities: [], media: [], contentMedia: [], color: nil, backgroundEmojiId: nil, url: "u", buttonText: "b", sponsorInfo: nil,
                        additionalInfo: nil, canReport: false, minDisplayDuration: nil, maxDisplayDuration: nil)
                }
                let cache = CachedFeedSponsoredMessages(timestamp: action[2] as! Int32, firstAfterPosts: 1, postsBetween: 2, entries: entries)
                _ = try host.terminal(account.postbox.transaction { $0.putItemCacheEntry(id: entryId, entry: CodableEntry(cache)!) })
            case "open":
                _ = states.swap([])
                context = feed.sponsoredMessagesContext(feed: EngineFeedSponsoredMessagesFeed(rawValue: action[1] as! UInt8)!, requestsHeld: action[2] as! Bool)
                observer.set(context!.state.start(next: { state in
                    _ = states.modify { $0 + [state] }
                }))
            case "release": context!.releaseRequests()
            case "refresh": context!.refresh()
            case "remove": context!.remove(opaqueId: Data(action[1] as! [UInt8]))
            case "wait":
                let generation = action[1] as! Int
                wait({ states.with { $0.last?.generation ?? 0 } >= generation })
            case "settle": _ = try host.first(account.postbox.transaction { _ in true } |> deliverOnMainQueue)
            case "states": trace.append(states.swap([]).map(stateValue))
            case "count": trace.append(engine.payloads(method).count)
            case "cache":
                let entryId = feedSponsoredMessagesEntryId(EngineFeedSponsoredMessagesFeed(rawValue: action[1] as! UInt8)!)
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    optional(tx.retrieveItemCacheEntry(id: entryId)?.get(CachedFeedSponsoredMessages.self).map { cache -> Any in
                        [optional(cache.firstAfterPosts), optional(cache.postsBetween), cache.entries.map { Array($0.opaqueId) }] as [Any]
                    })
                }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        requests = engine.payloads(method).map { Array($0) }
        context = nil
        observer.set(nil)
        wait({ false }, seconds: 0.1)
    }
    return ["trace": trace, "requests": requests]
}
#endif
