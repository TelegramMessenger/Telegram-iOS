#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private struct StorageEntry: Codable {
    var name: String
}

private func storageNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func storageKey(_ value: Any?) -> ValueBoxKey {
    ValueBoxKey(value as! String)
}

private func storageName(_ entry: CodableEntry?) -> Any {
    entry?.get(StorageEntry.self)?.name as Any? ?? NSNull()
}

private func storageCached(_ account: Account, host: OfflineAccountCase, _ rows: [[Any]]) throws -> [Any] {
    try host.first(account.postbox.transaction { transaction -> [Any] in
        rows.map { row in
            storageName(transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Int8(storageNumber(row[0])), key: storageKey(row[1]))))
        }
    })
}

private func storageList(_ account: Account, host: OfflineAccountCase, _ collectionId: Int32) throws -> [Any] {
    try host.first(account.postbox.transaction { transaction -> [Any] in
        transaction.getOrderedListItems(collectionId: collectionId).map { item -> Any in
            [String(decoding: item.id.makeData(), as: UTF8.self), storageName(item.contents)]
        }
    })
}

private func storageFetched(_ host: OfflineAccountCase, _ signal: Signal<EngineMediaResource.Fetch.Result, EngineMediaResource.Fetch.Error>) throws -> [Any] {
    let values = Atomic<[Any]>(value: [])
    let finished = host.expectation(description: "Buffered fetch finished")
    let disposable = signal.start(next: { value in
        let described: Any
        if case let .moveTempFile(file) = value {
            described = ["file", (try? Data(contentsOf: URL(fileURLWithPath: file.path))).map { Array($0) } as Any? ?? NSNull()] as [Any]
        } else {
            described = "other"
        }
        let _ = values.modify { $0 + [described] }
    }, error: { _ in
        let _ = values.modify { $0 + ["error"] }
        finished.fulfill()
    }, completed: {
        let _ = values.modify { $0 + ["completed"] }
        finished.fulfill()
    })
    host.wait(for: [finished], timeout: 20.0)
    disposable.dispose()
    return values.with { $0 }
}

private func storageSteps(_ steps: [[Any]]) -> Signal<EngineMediaResource.Fetch.Result, EngineMediaResource.Fetch.Error> {
    Signal { subscriber in
        for step in steps {
            switch step[0] as! String {
            case "part":
                let data = Data((step[1] as! String).utf8)
                subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: false))
            case "move":
                let file = TempBox.shared.tempFile(fileName: "moved")
                let _ = try? Data((step[1] as! String).utf8).write(to: URL(fileURLWithPath: file.path))
                subscriber.putNext(.moveTempFile(file: file))
            case "size":
                subscriber.putNext(.resourceSizeUpdated(storageNumber(step[1])))
            case "fail":
                subscriber.putError(.generic)
            default:
                subscriber.putCompletion()
            }
        }
        return EmptyDisposable
    }
}

func observeLinkedEnginemoreStorage(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: Fields = [:]
    try host.withAccount { account, scripted in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            scripted.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        TempBox.initializeShared(basePath: account.basePath, processType: "enginemore-storage", launchSpecificId: 1)
        let engine = TelegramEngine(account: account)
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/enginemore-storage", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let unauthorized = TelegramEngineUnauthorized(account: UnauthorizedAccount(accountManager: manager, networkArguments: account.networkArguments, id: AccountRecordId(rawValue: 7), rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: account.network, shouldKeepAutoConnection: false))
        for action in input["actions"] as? [Fields] ?? [] {
            switch action["do"] as! String {
            case "put":
                let collection = Int8(storageNumber(action["collection"]))
                let item = StorageEntry(name: action["name"] as! String)
                if action["unauthorized"] as? Bool == true {
                    trace.append(try host.terminal(unauthorized.itemCache.put(collectionId: collection, id: storageKey(action["key"]), item: item)))
                } else {
                    trace.append(try host.terminal(engine.itemCache.put(collectionId: collection, id: storageKey(action["key"]), item: item)))
                }
            case "remove":
                let collection = Int8(storageNumber(action["collection"]))
                if action["unauthorized"] as? Bool == true {
                    trace.append(try host.terminal(unauthorized.itemCache.remove(collectionId: collection, id: storageKey(action["key"]))))
                } else {
                    trace.append(try host.terminal(engine.itemCache.remove(collectionId: collection, id: storageKey(action["key"]))))
                }
            case "clear":
                let collections = (action["collections"] as! [NSNumber]).map { $0.int8Value }
                if action["unauthorized"] as? Bool == true {
                    trace.append(try host.terminal(unauthorized.itemCache.clear(collectionIds: collections)))
                } else {
                    trace.append(try host.terminal(engine.itemCache.clear(collectionIds: collections)))
                }
            case "get":
                trace.append(storageName(try host.first(unauthorized.itemCache.get(collectionId: Int8(storageNumber(action["collection"])), id: storageKey(action["key"])))))
            case "cached":
                trace.append(try storageCached(account, host: host, action["rows"] as! [[Any]]))
            case "push":
                let item = StorageEntry(name: action["name"] as! String)
                trace.append(try host.terminal(engine.orderedLists.addOrMoveToFirstPosition(collectionId: Int32(storageNumber(action["collection"])), id: MemoryBuffer(data: Data((action["key"] as! String).utf8)), item: item, removeTailIfCountExceeds: (action["limit"] as? NSNumber)?.intValue)))
            case "drop":
                trace.append(try host.terminal(engine.orderedLists.removeItem(collectionId: Int32(storageNumber(action["collection"])), id: MemoryBuffer(data: Data((action["key"] as! String).utf8)))))
            case "empty":
                trace.append(try host.terminal(engine.orderedLists.clear(collectionId: Int32(storageNumber(action["collection"])))))
            case "list":
                trace.append(try storageList(account, host: host, Int32(storageNumber(action["collection"]))))
            case "store":
                unauthorized.resources.storeResourceData(id: EngineMediaResource.Id(action["id"] as! String), data: Data((action["data"] as! String).utf8), synchronous: true)
                let path = account.postbox.mediaBox.completedResourcePath(id: MediaResourceId(action["id"] as! String))
                trace.append(path.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.map { Array($0) } as Any? ?? NSNull() as Any)
            case "buffer":
                trace.append(try storageFetched(host, bufferedFetch(storageSteps(action["steps"] as! [[Any]]))))
            case "stakingCache":
                trace.append(try host.first(engine.wallet.getCachedStakingInfo(address: action["address"] as! String)) == nil)
            case "items":
                trace.append(try host.first(engine.itemCollections.allItems(namespace: Int32(storageNumber(action["namespace"])))).count)
            case "deepLink":
                trace.append(try host.first(engine.resolve.getDeepLinkInfo(path: action["path"] as! String)).map { $0.message } as Any? ?? NSNull() as Any)
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = scripted.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
