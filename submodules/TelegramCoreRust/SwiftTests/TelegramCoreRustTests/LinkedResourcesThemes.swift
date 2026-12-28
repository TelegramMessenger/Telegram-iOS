#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class ThemeProbe: PostboxCoding {
    let value: Int32

    init(value: Int32) {
        self.value = value
    }

    init(decoder: PostboxDecoder) {
        self.value = decoder.decodeInt32ForKey("v", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.value, forKey: "v")
    }
}

private func themingData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func themingHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func themingChat(_ value: Any) -> ChatTheme? {
    let parsed = Api.parse(TelegramApi.Buffer(data: themingData(value))) as! Api.ChatTheme
    return ChatTheme(apiChatTheme: parsed)
}

private func themingCloud(_ value: Any) -> TelegramTheme {
    TelegramTheme(apiTheme: Api.parse(TelegramApi.Buffer(data: themingData(value))) as! Api.Theme)
}

private func themingPeerId(_ value: [NSNumber]) -> PeerId {
    let namespaces = [Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel, Namespaces.Peer.SecretChat]
    return PeerId(namespace: namespaces[value[0].intValue], id: ._internalFromInt64Value(value[1].int64Value))
}

private func themingPeerValue(_ id: PeerId) -> [Int64] {
    let namespaces = [Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel, Namespaces.Peer.SecretChat]
    return [Int64(namespaces.firstIndex(of: id.namespace)!), id.id._internalGetInt64Value()]
}

private func themingChatValue(_ theme: ChatTheme) -> Any {
    switch theme {
    case let .emoticon(emoji):
        return ["emoji", emoji, theme.isEmpty] as [Any]
    case let .gift(gift, settings):
        switch gift {
        case let .unique(unique):
            return ["gift", theme.id, unique.themePeerId.map(themingPeerValue) as Any, settings.map { $0.accentColor }, theme.isEmpty] as [Any]
        case let .generic(generic):
            return ["generic", generic.id, settings.map { $0.accentColor }, theme.isEmpty] as [Any]
        }
    }
}

private func themingWallpaperValue(_ wallpaper: TelegramWallpaper) -> Any {
    switch wallpaper {
    case .builtin:
        return "builtin"
    case let .color(color):
        return ["color", color] as [Any]
    default:
        return String(describing: wallpaper)
    }
}

private func themingPeer(_ id: PeerId, host: OfflineAccountCase) -> Peer {
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(raw + 1000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    case Namespaces.Peer.SecretChat:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(1000), accessHash: 5, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return host.fixtureUser(raw)
    }
}

func observeLinkedResourcesThemes(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { reply -> ScriptedEngine.Reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(themingData(reply))
            })
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/shared", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let themes = TelegramEngine(account: account).themes
        var context: UniqueGiftChatThemesContext?
        defer { context = nil }

        func collect<T, E>(_ signal: Signal<T, E>, _ map: @escaping (T) -> Any) throws -> [Any] {
            let values = Atomic<[Any]>(value: [])
            let succeeded = try host.terminal(signal |> afterNext { value in
                let mapped = map(value)
                _ = values.modify { $0 + [mapped] }
            })
            return values.with { $0 } + [succeeded ? "completed" : "failed"]
        }

        func wait(_ condition: () throws -> Bool) rethrows {
            let deadline = Date(timeIntervalSinceNow: 8)
            while try !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        func storedChatThemes() throws -> Any {
            try host.first(manager.transaction { transaction -> Any in
                guard let stored = transaction.getSharedData(SharedDataKeys.chatThemes)?.get(ChatThemes.self) else {
                    return NSNull()
                }
                return [stored.hash, stored.chatThemes.map { $0.slug }] as [Any]
            })
        }

        func cloudSlugs(_ values: [TelegramTheme]) -> Any {
            values.map { $0.slug }
        }

        for step in input["steps"] as! [[String: Any]] {
            func peerId() -> PeerId {
                themingPeerId(step["peer"] as! [NSNumber])
            }
            switch step["op"] as! String {
            case "parse":
                observations.append((step["themes"] as! [Any]).map { themingChat($0).map(themingChatValue) as Any })
            case "equal":
                let values = (step["themes"] as! [Any]).map { themingChat($0)! }
                observations.append(values.map { lhs in values.map { lhs == $0 ? 1 : 0 } })
            case "move":
                let theme = themingChat(step["theme"]!)!
                let moved = theme.withThemePeerId((step["peer"] as? [NSNumber]).map(themingPeerId))
                observations.append([themingChatValue(moved), moved == theme] as [Any])
            case "stored":
                let theme = themingChat(step["theme"]!)!
                let encoder = PostboxEncoder()
                theme.encode(encoder)
                let data = encoder.makeData()
                let decoded = ChatTheme(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
                observations.append([themingHex(data), themingChatValue(decoded), decoded == theme] as [Any])
            case "listsEqual":
                let values = (step["lists"] as! [[Any]]).map { list in
                    ChatThemes(chatThemes: (list[1] as! [Any]).map(themingCloud), hash: (list[0] as! NSNumber).int64Value)
                }
                observations.append(values.map { lhs in values.map { lhs == $0 ? 1 : 0 } })
            case "peers":
                let peers = (step["ids"] as! [[NSNumber]]).map { themingPeer(themingPeerId($0), host: host) }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
            case "seed":
                let id = peerId()
                let theme = step["theme"].flatMap(themingChat)
                let wallpaper = (step["color"] as? NSNumber).map { TelegramWallpaper.color($0.uint32Value) }
                let data: CachedPeerData
                switch id.namespace {
                case Namespaces.Peer.CloudGroup:
                    data = CachedGroupData().withUpdatedChatTheme(theme)
                case Namespaces.Peer.CloudChannel:
                    data = CachedChannelData().withUpdatedChatTheme(theme).withUpdatedWallpaper(wallpaper)
                default:
                    data = CachedUserData().withUpdatedChatTheme(theme).withUpdatedWallpaper(wallpaper)
                }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in data })
                })
            case "cached":
                let id = peerId()
                observations.append(try host.first(account.postbox.transaction { transaction -> Any in
                    let data = transaction.getPeerCachedData(peerId: id)
                    if let data = data as? CachedUserData {
                        return ["user", data.chatTheme.map(themingChatValue) as Any, data.wallpaper.map(themingWallpaperValue) as Any] as [Any]
                    }
                    if let data = data as? CachedGroupData {
                        return ["group", data.chatTheme.map(themingChatValue) as Any] as [Any]
                    }
                    if let data = data as? CachedChannelData {
                        return ["channel", data.chatTheme.map(themingChatValue) as Any, data.wallpaper.map(themingWallpaperValue) as Any] as [Any]
                    }
                    return NSNull()
                }))
            case "message":
                let id = peerId()
                let media = TelegramMediaAction(action: .setChatWallpaper(wallpaper: .color((step["color"] as! NSNumber).uint32Value), forBoth: false))
                let message = StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: (step["id"] as! NSNumber).int32Value), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7000, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [media])
                _ = try host.first(account.postbox.transaction { $0.addMessages([message], location: .UpperHistoryBlock) })
            case "setTheme":
                observations.append(try collect(themes.setChatTheme(peerId: peerId(), chatTheme: step["theme"].flatMap(themingChat)), { _ in "next" }))
            case "setWallpaper":
                let wallpaper = (step["color"] as? NSNumber).map { TelegramWallpaper.color($0.uint32Value) }
                observations.append(try collect(themes.setChatWallpaper(peerId: peerId(), wallpaper: wallpaper, forBoth: step["both"] as! Bool), { _ in "next" }))
            case "existing":
                let id = peerId()
                let messageId = MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: (step["id"] as! NSNumber).int32Value)
                observations.append(try collect(themes.setExistingChatWallpaper(messageId: messageId, settings: nil, forBoth: step["both"] as! Bool), { _ in "next" }))
            case "revert":
                observations.append(try collect(themes.revertChatWallpaper(peerId: peerId()), { _ in "next" }))
            case "chatThemes":
                let signal: Signal<[TelegramTheme], NoError>
                if let force = step["force"] as? Bool {
                    signal = themes.getChatThemes(accountManager: manager, forceUpdate: force, onlyCached: step["onlyCached"] as! Bool)
                } else {
                    signal = themes.getChatThemes(accountManager: manager)
                }
                observations.append(try collect(signal, cloudSlugs))
                let expectedHash = (step["stored"] as! NSNumber).int64Value
                try wait { try (storedChatThemes() as? [Any])?.first as? Int64 == expectedHash }
            case "cloudThemes":
                let signal = (step["force"] as? Bool).map { themes.themes(accountManager: manager, forceUpdate: $0) } ?? themes.themes(accountManager: manager)
                observations.append(try collect(signal |> take((step["take"] as! NSNumber).intValue), cloudSlugs))
            case "wallpapers":
                observations.append(try collect((step["force"] as? Bool).map { themes.wallpapers(forceUpdate: $0) } ?? themes.wallpapers(), { $0.map(themingWallpaperValue) }))
            case "sync":
                let signal = synchronizeChatThemesOnce(accountManager: manager, network: account.network, sendsHash: step["hash"] as! Bool, enabled: true)
                observations.append(String(describing: try host.first(signal)))
            case "storedChatThemes":
                observations.append(try storedChatThemes())
            case "poll":
                let delivered = Atomic<Int>(value: 0)
                let finished = Atomic<Bool>(value: false)
                let subscription = managedChatThemesUpdates(accountManager: manager, network: account.network).start(next: { _ in
                    _ = delivered.modify { $0 + 1 }
                }, completed: {
                    _ = finished.swap(true)
                })
                try wait { try !(storedChatThemes() is NSNull) }
                observations.append([try storedChatThemes(), delivered.with { $0 }, finished.with { $0 }, engine.payloads("account.getChatThemes").count] as [Any])
                subscription.dispose()
            case "context":
                context = UniqueGiftChatThemesContext(account: account)
            case "page":
                let count = (step["count"] as! NSNumber).intValue
                let loading = step["loading"] as! Bool
                let state = try host.first(context!.state |> filter { state in
                    (state.dataState == .loading) == loading && state.themes.count == count
                })
                let dataState: Any
                switch state.dataState {
                case .loading:
                    dataState = "loading"
                case let .ready(canLoadMore):
                    dataState = canLoadMore
                }
                observations.append([dataState, state.themes.map(themingChatValue)] as [Any])
            case "cacheWritten":
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: 0)
                let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedChatThemes, key: key)
                func written() throws -> Bool {
                    try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id) != nil })
                }
                try wait(written)
                observations.append(try written())
            case "fileSize":
                let path = account.basePath + "/sized"
                try themingData(step["bytes"]!).write(to: URL(fileURLWithPath: path))
                observations.append([engineFileSize(path) as Any, engineFileSize(path, useTotalFileAllocatedSize: true) as Any, engineFileSize(path + "-missing") as Any] as [Any])
            case "mediaEqual":
                let lists = (step["lists"] as! [[String]]).map { $0.map { TelegramMediaDice(emoji: $0) as EngineRawMedia } }
                observations.append(lists.map { lhs in lists.map { engineAreMediaArraysEqual(lhs, $0) ? 1 : 0 } })
            case "hash":
                observations.append((step["strings"] as! [String]).map { enginePersistentHash32($0) })
            case "declare":
                let encoder = PostboxEncoder()
                encoder.encodeRootObject(ThemeProbe(value: (step["value"] as! NSNumber).int32Value))
                let data = encoder.makeData()
                func decoded() -> Any {
                    (PostboxDecoder(buffer: MemoryBuffer(data: data)).decodeRootObject() as? ThemeProbe)?.value as Any
                }
                let before = decoded()
                engineDeclareEncodable(ThemeProbe.self, f: { ThemeProbe(decoder: $0) })
                observations.append([before, decoded()] as [Any])
            case "requests":
                observations.append(engine.payloads(step["method"] as! String).map(themingHex))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
