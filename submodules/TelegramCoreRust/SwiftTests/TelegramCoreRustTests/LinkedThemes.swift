#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ThemeFields = [String: Any]

private func linkedWallpaperSettings(_ f: ThemeFields) -> WallpaperSettings {
    WallpaperSettings(blur: f["blur"] as! Bool, motion: f["motion"] as! Bool, colors: f["colors"] as! [UInt32],
        intensity: f["intensity"] as? Int32, rotation: f["rotation"] as? Int32, emoticon: f["emoticon"] as? String)
}

private func linkedWallpaper(_ f: ThemeFields) -> TelegramWallpaper {
    if let color = f["color"] as? UInt32 { return .color(color) }
    if let emoji = f["emoticon"] as? String { return .emoticon(emoji) }
    return .gradient(.init(id: f["id"] as? Int64, colors: f["colors"] as! [UInt32], settings: linkedWallpaperSettings(f["settings"] as! ThemeFields)))
}

private func wallpaperSnapshot(_ value: TelegramWallpaper) -> Any {
    switch value {
    case let .color(color): return ["color": color]
    case let .emoticon(emoji): return ["emoticon": emoji]
    case let .gradient(g):
        let s = g.settings
        let settings: ThemeFields = ["blur": s.blur, "motion": s.motion, "colors": s.colors, "intensity": s.intensity as Any,
            "rotation": s.rotation as Any, "emoticon": s.emoticon as Any]
        return ["id": g.id as Any, "colors": g.colors, "settings": settings] as ThemeFields
    default: return String(describing: value)
    }
}

private func linkedStyle(_ f: ThemeFields) -> TelegramThemeSettings {
    TelegramThemeSettings(baseTheme: TelegramBaseTheme(rawValue: f["base"] as! Int32)!, accentColor: f["accent"] as! UInt32,
        outgoingAccentColor: f["out"] as? UInt32, messageColors: f["colors"] as! [UInt32], animateMessageColors: f["animate"] as! Bool,
        wallpaper: (f["wallpaper"] as? ThemeFields).map(linkedWallpaper))
}

private func styleSnapshot(_ s: TelegramThemeSettings) -> ThemeFields {
    ["base": s.baseTheme.rawValue, "accent": s.accentColor, "out": s.outgoingAccentColor as Any, "colors": s.messageColors,
        "animate": s.animateMessageColors, "wallpaper": s.wallpaper.map(wallpaperSnapshot) as Any]
}

private func themeSnapshot(_ t: TelegramTheme) -> [Any] {
    [t.id, t.slug, t.title, t.emoticon as Any, t.settings?.map(styleSnapshot) as Any]
}

private func chatSnapshot(_ t: ChatTheme) -> Any {
    if case let .gift(.unique(g), styles) = t {
        return [t.id, g.themePeerId?.toInt64() as Any, styles.map(styleSnapshot)] as [Any]
    }
    return t.id
}

func observeLinkedThemes(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    func event<T, E>(_ signal: Signal<T, E>, _ encode: (T) -> Any) throws -> Any {
        switch try host.first(dematerialize(signal: signal)) {
        case let .Next(value): return encode(value)
        case .Completion: return "completed"
        case let .Error(error): return String(describing: error)
        }
    }
    func lists(_ signal: Signal<[TelegramTheme], NoError>) throws -> [[TelegramTheme]] {
        try host.first(signal |> map { [$0] } |> reduceLeft(value: []) { $0 + $1 })
    }
    try host.withAccount { account, engine in
        let path = account.basePath + "/theme-manager"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: path, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var themes: [Int64: TelegramTheme] = [:]
        var gifts: [String: ChatTheme] = [:]
        var context: UniqueGiftChatThemesContext?
        func mutation(_ result: CreateThemeResult) -> Any {
            switch result {
            case let .progress(value): return value
            case let .result(theme):
                themes[theme.id] = theme
                return themeSnapshot(theme)
            }
        }
        for a in input["actions"] as! [ThemeFields] {
            func peer() -> PeerId { PeerId(a["peer"] as! Int64) }
            func theme() -> TelegramTheme { themes[a["id"] as! Int64]! }
            func messageId() -> MessageId { MessageId(peerId: peer(), namespace: Namespaces.Message.Cloud, id: a["message"] as! Int32) }
            func chat() -> ChatTheme? {
                if let emoji = a["emoji"] as? String { return .emoticon(emoji) }
                return (a["gift"] as? String).map { gifts[$0]! }
            }
            switch a["op"] as! String {
            case "chat":
                let signal = _internal_getChatThemes(accountManager: manager, network: account.network, forceUpdate: a["force"] as! Bool, onlyCached: a["cached"] as! Bool)
                trace.append(try lists(signal).map { $0.map(themeSnapshot) })
            case "chatCache":
                let cache = try host.first(manager.transaction { $0.getSharedData(SharedDataKeys.chatThemes)?.get(ChatThemes.self) })
                trace.append([cache?.hash as Any, cache?.chatThemes.map(themeSnapshot) as Any])
            case "syncChat":
                let signal = synchronizeChatThemesOnce(accountManager: manager, network: account.network, sendsHash: a["hash"] as! Bool, enabled: a["enabled"] as! Bool)
                trace.append(String(describing: try host.first(signal)))
            case "cloud":
                let signal = _internal_telegramThemes(postbox: account.postbox, network: account.network, accountManager: (a["shared"] as! Bool) ? manager : nil, forceUpdate: a["force"] as! Bool)
                let values = try lists(signal |> take(a["take"] as! Int))
                for list in values { for theme in list { themes[theme.id] = theme } }
                trace.append(values.map { $0.map(themeSnapshot) })
            case "cloudCache":
                let key = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedThemesConfiguration, key: ValueBoxKey(length: 0))
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    let hash = tx.retrieveItemCacheEntry(id: key)?.get(CachedThemesConfiguration.self)?.hash
                    let items = tx.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudThemes).compactMap { $0.contents.get(TelegramThemeNativeCodable.self)?.value }
                    return [hash as Any, items.map(themeSnapshot)]
                }))
            case "select":
                let value = theme()
                _ = try host.first(manager.transaction { $0.updateSharedData(SharedDataKeys.themeSettings, { _ in PreferencesEntry(ThemeSettings(currentTheme: value)) }) })
            case "selected":
                let value = try host.first(manager.transaction { $0.getSharedData(SharedDataKeys.themeSettings)?.get(ThemeSettings.self)?.currentTheme })
                trace.append(value.map(themeSnapshot) as Any)
            case "apply":
                trace.append(try host.terminal(applyTheme(accountManager: manager, account: account, theme: (a["id"] as? Int64).map { themes[$0]! }, autoNight: a["night"] as! Bool)))
            case "save": trace.append(try host.terminal(saveThemeInteractively(account: account, accountManager: manager, theme: theme())))
            case "delete": trace.append(try host.terminal(deleteThemeInteractively(account: account, accountManager: manager, theme: theme())))
            case "syncCloud":
                trace.append(String(describing: try host.first(synchronizeCloudThemeOnce(accountManager: manager, postbox: account.postbox, network: account.network))))
            case "actual":
                trace.append(themeSnapshot(try host.first(actualizedTheme(account: account, accountManager: manager, theme: theme()))))
            case "lookup": trace.append(try event(getTheme(account: account, slug: a["slug"] as! String), themeSnapshot))
            case "create":
                let styles = (a["styles"] as? [ThemeFields])?.map(linkedStyle)
                trace.append(try event(createTheme(account: account, title: a["title"] as! String, settings: styles), mutation))
            case "update":
                let styles = (a["styles"] as? [ThemeFields])?.map(linkedStyle)
                let signal = updateTheme(account: account, accountManager: manager, theme: theme(), title: a["title"] as? String, slug: a["slug"] as? String, resource: nil, settings: styles)
                trace.append(try event(signal, mutation))
            case "users": try host.seedUsers(a["ids"] as! [Int64], in: account)
            case "seed":
                let id = peer()
                let cache = CachedUserData().withUpdatedChatTheme(chat())
                _ = try host.first(account.postbox.transaction { $0.updatePeerCachedData(peerIds: [id], update: { _, _ in cache }) })
            case "user":
                let id = peer()
                let cache = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? CachedUserData })
                trace.append([cache?.chatTheme.map(chatSnapshot) as Any, cache?.wallpaper.map(wallpaperSnapshot) as Any])
            case "context": context = UniqueGiftChatThemesContext(account: account)
            case "more": context!.loadMore()
            case "reload": context!.reload()
            case "page":
                let waitForEmpty = a["waitForEmpty"] as! Bool
                let state = try host.first(context!.state |> filter { state in
                    guard case .ready = state.dataState else { return false }
                    return !waitForEmpty || state.themes.isEmpty
                })
                for value in state.themes { gifts[value.id] = value }
                if case let .ready(more) = state.dataState { trace.append([more, state.themes.map(chatSnapshot)] as [Any]) }
            case "giftCache":
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: a["key"] as! Int64)
                let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedChatThemes, key: key)
                trace.append(try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: id) != nil }))
            case "adapted":
                let data = try AdaptedPostboxEncoder().encode(chat()!)
                trace.append(chatSnapshot(try AdaptedPostboxDecoder().decode(ChatTheme.self, from: data)))
            case "postbox":
                let encoder = PostboxEncoder()
                chat()!.encode(encoder)
                trace.append(chatSnapshot(ChatTheme(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))))
            case "setChat": trace.append(try host.terminal(_internal_setChatTheme(account: account, peerId: peer(), chatTheme: chat())))
            case "wall":
                let wall = (a["wall"] as? ThemeFields).map(linkedWallpaper)
                let signal = _internal_setChatWallpaper(postbox: account.postbox, network: account.network, stateManager: account.stateManager,
                    peerId: peer(), wallpaper: wall, forBoth: a["both"] as! Bool, applyUpdates: a["apply"] as! Bool)
                trace.append(try event(signal) { _ in "updates" })
            case "revert":
                trace.append(try event(_internal_revertChatWallpaper(account: account, peerId: peer())) { _ in "next" })
            case "message":
                let media = TelegramMediaAction(action: .setChatWallpaper(wallpaper: linkedWallpaper(a["wall"] as! ThemeFields), forBoth: a["both"] as! Bool))
                let message = StoreMessage(id: messageId(), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                    timestamp: a["timestamp"] as! Int32, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peer(), text: "", attributes: [], media: [media])
                _ = try host.first(account.postbox.transaction { $0.addMessages([message], location: .UpperHistoryBlock) })
            case "existing":
                let settings = (a["settings"] as? ThemeFields).map(linkedWallpaperSettings)
                let signal = _internal_setExistingChatWallpaper(account: account, messageId: messageId(), settings: settings, forBoth: a["both"] as! Bool)
                trace.append(try event(signal) { _ in "next" })
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as ThemeFields
}
#endif
