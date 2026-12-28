#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func wallpaperCollect<T, E>(_ signal: Signal<T, E>) throws -> (values: [T], failed: Bool) {
    let values = Atomic<[T]>(value: [])
    let outcome = Atomic<Bool?>(value: nil)
    let subscription = signal.start(next: { value in
        _ = values.modify { $0 + [value] }
    }, error: { _ in
        _ = outcome.swap(true)
    }, completed: {
        _ = outcome.swap(false)
    })
    defer { subscription.dispose() }
    let deadline = Date().addingTimeInterval(30)
    while outcome.with({ $0 }) == nil && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.002))
    }
    guard let failed = outcome.with({ $0 }) else {
        throw CocoaError(.userCancelled)
    }
    return (values.with { $0 }, failed)
}

private func wallpaperRow(_ wallpaper: TelegramWallpaper) -> Any {
    switch wallpaper {
    case .builtin:
        return "builtin"
    case let .color(color):
        return ["color", color] as [Any]
    case let .file(file):
        return ["file", file.id, file.accessHash, file.slug, file.isDefault] as [Any]
    default:
        return "other"
    }
}

func observeLinkedStateWallpapers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String { return .error(error) }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        setupAccount(account)
        var wallpapers: [TelegramWallpaper] = []
        var trace: [Any] = []
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "list":
                let collected = try wallpaperCollect(_internal_telegramWallpapers(postbox: account.postbox, network: account.network, forceUpdate: (step[1] as! NSNumber).boolValue))
                if let last = collected.values.last, !last.isEmpty {
                    wallpapers = last
                }
                trace.append(collected.values.map { $0.map(wallpaperRow) })
            case "stored":
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let count = transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.CloudWallpapers).count
                    let configuration = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedWallpapersConfiguration, key: ValueBoxKey(length: 0)))?.get(CachedWallpapersConfiguration.self)
                    let hash: Any
                    if let configuration = configuration {
                        hash = configuration.hash
                    } else {
                        hash = NSNull()
                    }
                    return [count, hash]
                }))
            case "corrupt":
                _ = try host.first(account.postbox.transaction { transaction in
                    var index = Int32(1000)
                    let id = MemoryBuffer(data: Data(bytes: &index, count: 4))
                    transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.CloudWallpapers, item: OrderedItemListEntry(id: id, contents: CodableEntry(CachedWallpapersConfiguration(hash: 5))!), removeTailIfCountExceeds: nil)
                })
                trace.append(NSNull())
            case "save", "delete", "install":
                let index = (step[1] as! NSNumber).intValue
                let wallpaper = index < 0 ? TelegramWallpaper.color(1) : wallpapers[index]
                let signal: Signal<Void, NoError>
                switch step[0] as! String {
                case "save":
                    signal = saveWallpaper(account: account, wallpaper: wallpaper)
                case "delete":
                    signal = deleteWallpaper(account: account, wallpaper: wallpaper)
                default:
                    signal = installWallpaper(account: account, wallpaper: wallpaper)
                }
                trace.append(try wallpaperCollect(signal).values.count)
            case "reset":
                trace.append(try wallpaperCollect(resetWallpapers(account: account)).values.count)
            case "upload":
                let resource = LocalFileMediaResource(fileId: (step[1] as! NSNumber).int64Value)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data((step[2] as! [NSNumber]).map { $0.uint8Value }), synchronous: true)
                let collected = try wallpaperCollect(uploadWallpaper(account: account, resource: resource, mimeType: step[3] as! String, settings: WallpaperSettings(blur: true), forChat: (step[4] as! NSNumber).boolValue))
                trace.append([collected.values.map { status -> Any in
                    switch status {
                    case let .progress(progress):
                        return ["progress", progress] as [Any]
                    case let .complete(wallpaper):
                        return wallpaperRow(wallpaper)
                    }
                }, collected.failed] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: (input["methods"] as! [String]).map { method in
            (method, engine.payloads(method).map { [UInt8]($0).map(Int.init) })
        })
    }
    return result
}
#endif
