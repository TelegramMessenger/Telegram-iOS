#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias AttachFields = [String: Any]

private func linkedAttachBot(_ bot: AttachMenuBot) -> [Any] {
    let icons = bot.icons.sorted { $0.key.rawValue < $1.key.rawValue }.map { name, file -> [Any] in
        let resource = file.resource as? CloudDocumentMediaResource
        return [name.rawValue, file.fileId.id, resource?.accessHash as Any, resource?.fileReference.map { Array($0) } as Any]
    }
    return [bot.peer.id.toInt64(), bot.shortName, bot.peerTypes.rawValue, bot.flags.rawValue, icons]
}

private func linkedAttachCache(_ cache: AttachMenuBots) -> [Any] {
    [cache.hash, cache.bots.map { [$0.peerId.toInt64(), $0.name, $0.peerTypes.rawValue, $0.flags.rawValue] as [Any] }]
}

private func linkedAttachApp(_ app: BotApp) -> [Any] {
    [app.id, app.accessHash, app.shortName, app.title, app.description, app.hash, app.flags.rawValue,
        app.photo?.imageId.id as Any, app.photo?.representations.first?.dimensions.width as Any, app.document?.fileId.id as Any]
}

private func linkedAttachPage(_ page: ChatContextResultCollection) -> [Any] {
    let rows = page.results.map { result -> [Any] in
        let message: Any
        switch result.message {
        case let .text(text, _, _, _, _, _): message = text
        default: message = String(describing: result.message)
        }
        return [result.id, result.queryId, result.type, message]
    }
    return [page.botId.toInt64(), page.peerId.toInt64(), page.query, page.queryId, page.nextOffset as Any,
        page.presentation.rawValue, page.cacheTimeout, page.geoPoint.map { [$0.latitude, $0.longitude] } as Any,
        page.switchPeer.map { [$0.text, $0.startParam] } as Any, page.webView.map { [$0.text, $0.url] } as Any, rows]
}

private func linkedAttachResults(_ value: RequestChatContextResultsResult?) -> Any {
    guard let value else { return NSNull() }
    return [value.isStale, linkedAttachPage(value.results)] as [Any]
}

func observeLinkedAttachBots(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    func event<T, E>(_ signal: Signal<T, E>, _ encode: (T) throws -> Any) throws -> Any {
        switch try host.first(dematerialize(signal: signal)) {
        case let .Next(value): return try encode(value)
        case .Completion: return "completed"
        case let .Error(error): return String(describing: error)
        }
    }
    try host.withAccount { account, engine in
        let box = account.postbox
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let rpc = value as? AttachFields { return .rpcError(rpc["code"] as! Int32, rpc["error"] as! String) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let changes = Promise<[AttachMenuBots?]>()
        for a in input["actions"] as! [AttachFields] {
            func bot() -> PeerId { PeerId(a["bot"] as! Int64) }
            func cacheId() -> ItemCacheEntryId {
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: a["key"] as! Int64)
                return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.attachMenuBots, key: key)
            }
            switch a["op"] as! String {
            case "users": try host.seedUsers(a["ids"] as! [Int64], in: account)
            case "peers":
                let users = (a["rows"] as! [AttachFields]).map { row -> TelegramUser in
                    let info = (row["flags"] as? Int32).map { BotUserInfo(flags: BotUserInfoFlags(rawValue: $0), inlinePlaceholder: nil) }
                    return TelegramUser(id: PeerId(row["id"] as! Int64), accessHash: (row["hash"] as? Int64).map { .personal($0) },
                        firstName: row["name"] as? String, lastName: nil, username: nil, phone: nil, photo: [], botInfo: info, restrictionInfo: nil,
                        flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                        profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                }
                _ = try host.first(box.transaction { updatePeersCustom(transaction: $0, peers: users, update: { _, new in new }) })
            case "names":
                let ids = a["ids"] as! [Int64]
                trace.append(try host.first(box.transaction { tx in ids.map { (tx.getPeer(PeerId($0)) as? TelegramUser)?.firstName } }))
            case "seed":
                let bots = (a["rows"] as! [[Any]]).map { row in
                    AttachMenuBots.Bot(peerId: PeerId(row[0] as! Int64), name: row[1] as! String, icons: [:],
                        peerTypes: .init(rawValue: row[2] as! UInt32), flags: .init(rawValue: row[3] as! Int32))
                }
                let cache = AttachMenuBots(hash: a["hash"] as! Int64, bots: bots)
                _ = try host.first(box.transaction { setCachedAttachMenuBots(transaction: $0, attachMenuBots: cache) })
            case "cache":
                let id = cacheId()
                let value = try host.first(box.transaction { $0.retrieveItemCacheEntry(id: id)?.get(AttachMenuBots.self) })
                trace.append(value.map(linkedAttachCache) as Any)
            case "watch":
                let key = PostboxViewKey.cachedItem(cacheId())
                changes.set(box.combinedView(keys: [key]) |> take(a["count"] as! Int)
                    |> map { [($0.views[key] as? CachedItemView)?.value?.get(AttachMenuBots.self)] }
                    |> reduceLeft(value: [AttachMenuBots?](), f: +))
            case "changes":
                trace.append(try host.first(changes.get()).map { $0.map(linkedAttachCache) as Any })
            case "list": trace.append(try host.first(_internal_attachMenuBots(postbox: box)).map(linkedAttachBot))
            case "updates": trace.append(try host.first(_internal_attachMenuBotsUpdates(postbox: box)).map(linkedAttachBot))
            case "refresh":
                let signal = synchronizeAttachMenuBotsOnce(accountPeerId: account.peerId, postbox: box, network: account.network, force: a["force"] as! Bool)
                trace.append(String(describing: try host.first(signal)))
            case "lookup":
                let signal = _internal_getAttachMenuBot(accountPeerId: account.peerId, postbox: box, network: account.network, botId: bot(), cached: a["cached"] as! Bool)
                trace.append(try event(signal, linkedAttachBot))
            case "accept": trace.append(try host.terminal(_internal_acceptAttachMenuBotDisclaimer(postbox: box, botId: bot())))
            case "add":
                let signal = _internal_addBotToAttachMenu(accountPeerId: account.peerId, postbox: box, network: account.network, botId: bot(), allowWrite: a["write"] as! Bool)
                trace.append(try event(signal) { $0 })
            case "remove":
                let signal = _internal_removeBotFromAttachMenu(accountPeerId: account.peerId, postbox: box, network: account.network, botId: bot())
                trace.append(try host.first(signal |> map { [$0] } |> reduceLeft(value: [Bool](), f: +)))
            case "app":
                let ref: BotAppReference
                if let id = a["id"] as? Int64 { ref = .id(id: id, accessHash: a["hash"] as! Int64) }
                else { ref = .shortName(peerId: bot(), shortName: a["name"] as! String) }
                trace.append(try event(_internal_getBotApp(account: account, reference: ref)) { app in
                    if a["roundTrip"] as? Bool == true {
                        return linkedAttachApp(try JSONDecoder().decode(BotApp.self, from: JSONEncoder().encode(app)))
                    }
                    return linkedAttachApp(app)
                })
            case "pages":
                let signal = requestContextResults(engine: TelegramEngine(account: account), botId: bot(), query: a["query"] as! String,
                    peerId: PeerId(a["peer"] as! Int64), offset: a["offset"] as! String, limit: a["limit"] as! Int)
                trace.append(try host.first(signal |> map { [linkedAttachResults($0)] } |> reduceLeft(value: [Any](), f: +)))
            case "inline":
                let location = (a["location"] as? [Double]).map { ($0[0], $0[1]) }
                let signal = _internal_requestChatContextResults(account: account, botId: bot(), peerId: PeerId(a["peer"] as! Int64),
                    query: a["query"] as! String, location: .single(location), offset: a["offset"] as! String)
                trace.append(try event(signal, linkedAttachResults))
            case "inlineCache":
                let keys = (a["keys"] as! [String]).map { ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedContextResults,
                    key: ValueBoxKey(MemoryBuffer(data: Data($0.utf8)))) }
                let cache = try host.first(box.transaction { tx -> CachedChatContextResult? in
                    guard let entry = keys.lazy.compactMap({ tx.retrieveItemCacheEntry(id: $0) }).first else { return nil }
                    if a["replicate"] as! Bool { for key in keys { tx.putItemCacheEntry(id: key, entry: entry) } }
                    return entry.get(CachedChatContextResult.self)
                })
                trace.append(try cache.map { linkedAttachPage(try JSONDecoder().decode(ChatContextResultCollection.self, from: $0.data)) } as Any)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as AttachFields
}
#endif
