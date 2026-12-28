#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func z5tEvictionSettings(_ spec: [String: NSNumber]) -> CacheStorageSettings {
    var timeouts: [CacheStorageSettings.PeerStorageCategory: Int32] = [:]
    for (key, value) in spec {
        timeouts[CacheStorageSettings.PeerStorageCategory(rawValue: key)!] = value.int32Value
    }
    return CacheStorageSettings(defaultCacheStorageTimeout: Int32.max, defaultCacheStorageLimitGigabytes: Int32.max, categoryStorageTimeout: timeouts)
}

private func z5tEvictionPump(_ condition: () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25.0)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.005))
    }
}

func observeLinkedZ5tEviction(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("z5t-eviction-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false,
        key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!,
        salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path,
        seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption,
        timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false,
        useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path,
        isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true,
        accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let mediaBox = postbox.mediaBox

    func store(_ spec: [String: NSNumber]) throws {
        let settings = z5tEvictionSettings(spec)
        _ = try host.first(manager.transaction { transaction in
            transaction.updateSharedData(SharedDataKeys.cacheStorageSettings, { _ in PreferencesEntry(settings) })
        })
    }
    let idle = input["idle"] as! [String: NSNumber]
    let eager = input["eager"] as! [String: NSNumber]
    try store(idle)

    let story = (input["story"] as! NSNumber).boolValue
    let peer = (input["peer"] as! NSNumber).int64Value
    let names = (0 ..< (input["count"] as! NSNumber).intValue).map { "z5t-resource-\($0)" }
    let age = (input["age"] as! NSNumber).doubleValue
    for name in names {
        let id = MediaResourceId(name)
        mediaBox.storeResourceData(id, data: Data(name.utf8), synchronous: true)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: mediaBox.completedResourcePath(id: id)!)
        mediaBox.storageBox.add(reference: StorageBox.Reference(peerId: peer, messageNamespace: 0, messageId: 1),
            to: Data(name.utf8), contentType: (story ? MediaResourceUserContentType.story : MediaResourceUserContentType.other).rawValue)
    }
    let ids = names.map { Data($0.utf8) }
    func indexed() -> Int {
        return (try? host.first(mediaBox.storageBox.get(ids: ids)).count) ?? -1
    }
    func stored() -> Int {
        return names.filter { mediaBox.completedResourcePath(id: MediaResourceId($0)) != nil }.count
    }

    let lines = Atomic<[String]>(value: [])
    Logger.shared.tapTags = ["AutomaticCacheEviction"]
    Logger.shared.tap = { _, line in _ = lines.modify { $0 + [line] } }
    defer { Logger.shared.tap = nil }

    let context = AutomaticCacheEvictionContext(postbox: postbox, accountManager: manager)
    let contextQueue = Mirror(reflecting: context).descendant("queue") as! Queue
    contextQueue.sync {}
    let box = Mirror(reflecting: context).descendant("impl")!
    let implementation = Mirror(reflecting: box).descendant("valueRef", "some", "_value")!
    let processingQueue = Mirror(reflecting: implementation).descendant("processingQueue") as! Queue

    func drain() throws {
        for _ in 0 ..< 3 {
            AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
            contextQueue.sync {}
            _ = try host.first(mediaBox.storageBox.allPeerIds())
            _ = try host.first(postbox.transaction { _ in true })
            _ = try host.first(mediaBox.storageBox.allPeerIds())
            contextQueue.sync {}
        }
    }

    try drain()
    processingQueue.sync {}
    let gate = DispatchSemaphore(value: 0)
    processingQueue.async { gate.wait() }
    try store(eager)
    try drain()
    try store(idle)
    try drain()
    gate.signal()
    processingQueue.sync {}
    try drain()
    processingQueue.sync {}
    let cancelled: [String: Any] = ["indexed": indexed(), "stored": stored(), "lines": lines.with { $0 }]

    try store(eager)
    z5tEvictionPump { indexed() == 0 && stored() == 0 }
    let cleaned: [String: Any] = ["indexed": indexed(), "stored": stored(), "lines": lines.with { $0 }]
    return withExtendedLifetime(context) {
        ["cancelled": cancelled, "cleaned": cleaned] as [String: Any]
    }
}
#endif
