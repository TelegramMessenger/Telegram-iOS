#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ThemeFields = [String: Any]

private func packsThemeStyle(_ accent: UInt32) -> TelegramThemeSettings {
    TelegramThemeSettings(baseTheme: .day, accentColor: accent, outgoingAccentColor: nil, messageColors: [], animateMessageColors: false, wallpaper: nil)
}

private func packsLocalTheme(_ f: ThemeFields) -> TelegramTheme {
    let file = (f["file"] as? Int64).map { id in
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [],
            immediateThumbnailData: nil, mimeType: "application/x-tgtheme-macos", size: nil, attributes: [], alternativeRepresentations: [])
    }
    let id = f["id"] as! Int64
    return TelegramTheme(id: id, accessHash: id + 2000, slug: f["slug"] as! String, emoticon: f["emoji"] as? String,
        title: f["title"] as! String, file: file, settings: (f["accent"] as? UInt32).map { [packsThemeStyle($0)] },
        isCreator: false, isDefault: false, installCount: nil)
}

private func packsThemeSnapshot(_ theme: TelegramTheme) -> [Any] {
    [theme.id, theme.slug, theme.title, theme.emoticon as Any, theme.file?.fileId.id as Any, theme.settings?.map(\.accentColor) as Any]
}

func observeLinkedPacksThemes(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let path = account.basePath + "/theme-manager"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: path, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let gate = DispatchGroup()
        gate.enter()
        var released = false
        defer { if !released { gate.leave() } }
        var methods = Set<String>()
        func script(_ replies: [String: [Any]]) {
            for (method, values) in replies {
                methods.insert(method)
                engine.enqueue(method, values.map { value in
                    if let error = value as? String { return .error(error) }
                    if let held = (value as? ThemeFields)?["held"] as? [UInt8] { return .after(gate, delay: .milliseconds(0), Data(held)) }
                    return .value(Data(value as! [UInt8]))
                })
            }
        }
        script(input["replies"] as! [String: [Any]])
        for (method, value) in input["routes"] as! [String: [UInt8]] {
            methods.insert(method)
            engine.route(method) { _ in .value(Data(value)) }
        }
        var managed: Disposable?
        defer { managed?.dispose() }
        let outcome = Promise<String>()
        var outcomeSubscription: Disposable?
        defer { outcomeSubscription?.dispose() }
        let cloudKey = PostboxViewKey.orderedItemList(id: Namespaces.OrderedItemList.CloudThemes)
        func collect<E>(_ signal: Signal<CreateThemeResult, E>) throws -> Any {
            let values = signal |> map { value -> [Any] in
                switch value {
                case let .progress(progress): return [progress]
                case let .result(theme): return [packsThemeSnapshot(theme)]
                }
            } |> reduceLeft(value: [Any](), f: +)
            switch try host.first(dematerialize(signal: values)) {
            case let .Next(items): return items
            case let .Error(error): return String(describing: error)
            case .Completion: return "completed"
            }
        }
        func resource(_ a: ThemeFields) -> MediaResource? {
            (a["file"] as? Int64).map { LocalFileMediaResource(fileId: $0) }
        }
        func thumbnail(_ a: ThemeFields) -> Data? {
            (a["thumb"] as? [UInt8]).map { Data($0) }
        }
        for a in input["actions"] as! [ThemeFields] {
            let styles = (a["styles"] as? [UInt32])?.map(packsThemeStyle)
            switch a["op"] as! String {
            case "script":
                script(a["replies"] as! [String: [Any]])
            case "store":
                account.postbox.mediaBox.storeResourceData(LocalFileMediaResource(fileId: a["id"] as! Int64).id, data: Data(a["data"] as! [UInt8]), synchronous: true)
            case "create":
                trace.append(try collect(createTheme(account: account, title: a["title"] as! String, resource: resource(a), thumbnailData: thumbnail(a), settings: styles)))
            case "update":
                trace.append(try collect(updateTheme(account: account, accountManager: manager, theme: packsLocalTheme(a["theme"] as! ThemeFields),
                    title: a["title"] as? String, slug: a["slug"] as? String, resource: resource(a), thumbnailData: thumbnail(a), settings: styles)))
            case "cloud":
                let signal = _internal_telegramThemes(postbox: account.postbox, network: account.network, accountManager: manager, forceUpdate: a["force"] as! Bool)
                let values = try host.first(signal |> take(a["take"] as! Int) |> map { [$0] } |> reduceLeft(value: [[TelegramTheme]](), f: +))
                trace.append(values.map { $0.map(packsThemeSnapshot) })
            case "cloudCache":
                let key = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedThemesConfiguration, key: ValueBoxKey(length: 0))
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let hash = transaction.retrieveItemCacheEntry(id: key)?.get(CachedThemesConfiguration.self)?.hash
                    let items = transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudThemes).compactMap { $0.contents.get(TelegramThemeNativeCodable.self)?.value }
                    return [hash as Any, items.map(packsThemeSnapshot)]
                }))
            case "corrupt":
                _ = try host.first(account.postbox.transaction { transaction in
                    var items = transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudThemes)
                    var position = Int32(items.count)
                    items.append(OrderedItemListEntry(id: MemoryBuffer(data: Data(bytes: &position, count: 4)), contents: CodableEntry(CachedThemesConfiguration(hash: 1))!))
                    transaction.replaceOrderedItemListItems(collectionId: Namespaces.OrderedItemList.CloudThemes, items: items)
                })
            case "select":
                let theme = (a["theme"] as? ThemeFields).map(packsLocalTheme)
                _ = try host.first(manager.transaction { $0.updateSharedData(SharedDataKeys.themeSettings, { _ in PreferencesEntry(ThemeSettings(currentTheme: theme)) }) })
            case "selected":
                let value = try host.first(manager.transaction { $0.getSharedData(SharedDataKeys.themeSettings)?.get(ThemeSettings.self)?.currentTheme })
                trace.append(value.map(packsThemeSnapshot) as Any)
            case "actual":
                trace.append(packsThemeSnapshot(try host.first(actualizedTheme(account: account, accountManager: manager, theme: packsLocalTheme(a["theme"] as! ThemeFields)))))
            case "manage":
                managed = managedThemesUpdates(accountManager: manager, postbox: account.postbox, network: account.network).start()
            case "stop":
                managed?.dispose()
            case "sync":
                trace.append(String(describing: try host.first(synchronizeCloudThemeOnce(accountManager: manager, postbox: account.postbox, network: account.network))))
            case "syncStart":
                outcomeSubscription = (synchronizeCloudThemeOnce(accountManager: manager, postbox: account.postbox, network: account.network)
                    |> map { String(describing: $0) }).start(next: { outcome.set(.single($0)) })
            case "release":
                released = true
                gate.leave()
            case "syncWait":
                trace.append(try host.first(outcome.get()))
            case "waitSelected":
                let title = a["title"] as! String
                _ = try host.first(manager.sharedData(keys: [SharedDataKeys.themeSettings])
                    |> map { $0.entries[SharedDataKeys.themeSettings]?.get(ThemeSettings.self)?.currentTheme?.title }
                    |> filter { $0 == title })
            case "waitCloud":
                let titles = a["titles"] as! [String]
                _ = try host.first(account.postbox.combinedView(keys: [cloudKey])
                    |> map { ($0.views[cloudKey] as! OrderedItemListView).items.map { $0.contents.get(TelegramThemeNativeCodable.self)?.value.title ?? "" } }
                    |> filter { $0 == titles })
            case "waitRequests":
                let deadline = Date().addingTimeInterval(10)
                while engine.payloads(a["method"] as! String).count < a["count"] as! Int && Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in methods { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as ThemeFields
}
#endif
