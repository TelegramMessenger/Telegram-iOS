#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias EvictionFields = [String: Any]

private func evictionRead<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func evictionSupergroup(_ raw: Int64, broadcast: Bool) -> TelegramChannel {
    TelegramChannel(id: PeerId(raw), accessHash: .personal(1), title: "c", username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [],
        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
        linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func evictionTimeouts(_ spec: EvictionFields) throws -> [CacheStorageSettings.PeerStorageCategory: Int32] {
    var result: [CacheStorageSettings.PeerStorageCategory: Int32] = [:]
    for (key, value) in spec {
        let category: CacheStorageSettings.PeerStorageCategory = try evictionRead(CacheStorageSettings.PeerStorageCategory(rawValue: key))
        result[category] = (try evictionRead(value) as NSNumber).int32Value
    }
    return result
}

func observeLinkedInputCacheEviction(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("eviction-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false,
        key: try evictionRead(ValueBoxEncryptionParameters.Key(data: Data(count: 32))),
        salt: try evictionRead(ValueBoxEncryptionParameters.Salt(data: Data(count: 16))))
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

    let channels = try (input["channels"] as? [[NSNumber]] ?? []).map { value in
        evictionSupergroup(value[0].int64Value, broadcast: value[1].boolValue)
    }
    _ = try host.first(postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: channels, update: { _, updated in updated })
    })
    if let spec = input["settings"] as? EvictionFields {
        let settings = CacheStorageSettings(defaultCacheStorageTimeout: Int32.max, defaultCacheStorageLimitGigabytes: Int32.max,
            categoryStorageTimeout: try evictionTimeouts(spec))
        _ = try host.first(manager.transaction { transaction in
            transaction.updateSharedData(SharedDataKeys.cacheStorageSettings, { _ in PreferencesEntry(settings) })
        })
    }
    if let values = input["exceptions"] as? [[NSNumber]] {
        let settings = AccountSpecificCacheStorageSettings(peerStorageTimeoutExceptions: values.map {
            .init(key: PeerId($0[0].int64Value), value: $0[1].int32Value)
        })
        _ = try host.first(postbox.transaction { transaction in
            transaction.updatePreferencesEntry(key: PreferencesKeys.accountSpecificCacheStorageSettings, { _ in PreferencesEntry(settings) })
        })
    }

    let resources: [EvictionFields] = try evictionRead(input["resources"])
    let mediaBox = postbox.mediaBox
    var names: [String] = []
    for resource in resources {
        let name: String = try evictionRead(resource["name"])
        names.append(name)
        let id = MediaResourceId(name)
        if let age = resource["age"] as? NSNumber {
            mediaBox.storeResourceData(id, data: Data(name.utf8), synchronous: true)
            let path: String = try evictionRead(mediaBox.completedResourcePath(id: id))
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age.doubleValue)], ofItemAtPath: path)
        }
        let peer: NSNumber = try evictionRead(resource["peer"])
        mediaBox.storageBox.add(reference: StorageBox.Reference(peerId: peer.int64Value, messageNamespace: 0, messageId: 1),
            to: Data(name.utf8), contentType: ((resource["story"] as? Bool) == true ? MediaResourceUserContentType.story : .other).rawValue)
    }
    let ids = names.map { Data($0.utf8) }
    func indexed() throws -> Set<String> {
        Set(try host.first(mediaBox.storageBox.get(ids: ids)).compactMap { String(data: $0.id, encoding: .utf8) })
    }
    _ = try indexed()
    let expected = Set(try evictionRead(input["removed"]) as [String])
    let context = AutomaticCacheEvictionContext(postbox: postbox, accountManager: manager)
    let deadline = Date(timeIntervalSinceNow: 25.0)
    while try !indexed().isDisjoint(with: expected) || expected.contains(where: { mediaBox.completedResourcePath(id: MediaResourceId($0)) != nil }), Date() < deadline {
        Thread.sleep(forTimeInterval: 0.02)
    }
    Thread.sleep(forTimeInterval: 0.5)
    let remaining = try indexed()
    let disk = names.filter { mediaBox.completedResourcePath(id: MediaResourceId($0)) != nil }
    return withExtendedLifetime(context) {
        ["index": remaining.sorted(), "disk": disk.sorted()] as EvictionFields
    }
}
#endif
