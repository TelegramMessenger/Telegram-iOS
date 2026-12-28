#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private final class R8UnreadablePeer: Peer {
    let id: PeerId
    let indexName: PeerIndexNameRepresentation = .title(title: "Unreadable", addressNames: [])
    let associatedPeerId: PeerId? = nil
    let notificationSettingsPeerId: PeerId? = nil
    let associatedMediaIds: [MediaId]? = nil
    let timeoutAttribute: UInt32? = nil

    init(id: PeerId) {
        self.id = id
    }

    init(decoder: PostboxDecoder) {
        self.id = PeerId(decoder.decodeInt64ForKey("i", orElse: 0))
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.id.toInt64(), forKey: "i")
    }

    func isEqual(_ other: Peer) -> Bool {
        return (other as? R8UnreadablePeer)?.id == self.id
    }
}

private final class R8KeyProbe {
    let names: [String]
    var seen: [String: Any] = [:]

    init(names: [String]) {
        self.names = names
    }
}

private struct R8ProbeDecoder: Decoder {
    let probe: R8KeyProbe
    let codingPath: [CodingKey] = []
    let userInfo: [CodingUserInfoKey: Any] = [:]

    func container<Key: CodingKey>(keyedBy type: Key.Type) throws -> KeyedDecodingContainer<Key> {
        return KeyedDecodingContainer(R8ProbeContainer<Key>(probe: self.probe))
    }

    func unkeyedContainer() throws -> UnkeyedDecodingContainer {
        throw CocoaError(.featureUnsupported)
    }

    func singleValueContainer() throws -> SingleValueDecodingContainer {
        throw CocoaError(.featureUnsupported)
    }
}

private struct R8ProbeContainer<Key: CodingKey>: KeyedDecodingContainerProtocol {
    let probe: R8KeyProbe
    let codingPath: [CodingKey] = []

    var allKeys: [Key] {
        let keys = self.probe.names.compactMap { Key(stringValue: $0) }
        self.probe.seen = [
            "numbered": Key(intValue: 7).map { $0.stringValue as Any } ?? NSNull(),
            "numbers": keys.map { key in key.intValue.map { $0 as Any } ?? NSNull() }
        ]
        return keys
    }

    private func unsupported<T>() throws -> T {
        throw CocoaError(.featureUnsupported)
    }

    func contains(_ key: Key) -> Bool { return false }
    func decodeNil(forKey key: Key) throws -> Bool { return try unsupported() }
    func decode(_ type: Bool.Type, forKey key: Key) throws -> Bool { return try unsupported() }
    func decode(_ type: String.Type, forKey key: Key) throws -> String { return try unsupported() }
    func decode(_ type: Double.Type, forKey key: Key) throws -> Double { return try unsupported() }
    func decode(_ type: Float.Type, forKey key: Key) throws -> Float { return try unsupported() }
    func decode(_ type: Int.Type, forKey key: Key) throws -> Int { return try unsupported() }
    func decode(_ type: Int8.Type, forKey key: Key) throws -> Int8 { return try unsupported() }
    func decode(_ type: Int16.Type, forKey key: Key) throws -> Int16 { return try unsupported() }
    func decode(_ type: Int32.Type, forKey key: Key) throws -> Int32 { return try unsupported() }
    func decode(_ type: Int64.Type, forKey key: Key) throws -> Int64 { return try unsupported() }
    func decode(_ type: UInt.Type, forKey key: Key) throws -> UInt { return try unsupported() }
    func decode(_ type: UInt8.Type, forKey key: Key) throws -> UInt8 { return try unsupported() }
    func decode(_ type: UInt16.Type, forKey key: Key) throws -> UInt16 { return try unsupported() }
    func decode(_ type: UInt32.Type, forKey key: Key) throws -> UInt32 { return try unsupported() }
    func decode(_ type: UInt64.Type, forKey key: Key) throws -> UInt64 { return try unsupported() }
    func decode<T: Decodable>(_ type: T.Type, forKey key: Key) throws -> T { return try unsupported() }
    func nestedContainer<NestedKey: CodingKey>(keyedBy type: NestedKey.Type, forKey key: Key) throws -> KeyedDecodingContainer<NestedKey> { return try unsupported() }
    func nestedUnkeyedContainer(forKey key: Key) throws -> UnkeyedDecodingContainer { return try unsupported() }
    func superDecoder() throws -> Decoder { return try unsupported() }
    func superDecoder(forKey key: Key) throws -> Decoder { return try unsupported() }
}

private func r8Passcode(_ input: [String: Any]) -> [String: Any] {
    let probe = R8KeyProbe(names: input["keys"] as! [String])
    let value: String
    do {
        value = try PostboxAccessChallengeData(from: R8ProbeDecoder(probe: probe)) == .none ? "none" : "other"
    } catch DecodingError.dataCorrupted(let context) {
        value = context.debugDescription
    } catch {
        value = "\(error)"
    }
    return ["value": value, "probe": probe.seen]
}

private func r8Store(_ peer: Peer, postbox: Postbox, host: OfflineAccountCase) throws {
    _ = try host.first(postbox.transaction { transaction in
        transaction.updatePeersInternal([peer], update: { _, updated in updated })
    })
}

private func r8WithPostbox(basePath: String, host: OfflineAccountCase, _ body: (Postbox) throws -> Void) throws {
    let path = basePath + "/r8-account-postbox"
    let seed = SeedConfiguration(globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (topLevel: nil, groups: nil), messageHoles: [:], upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil }, existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [], peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: { _, _ in [] }, peerSummaryIsThreadBased: { _, _ in (false, false) }, additionalChatListIndexNamespace: nil, messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:], chatMessagesNamespaces: [], getGlobalNotificationSettings: { _ in nil }, defaultGlobalNotificationSettings: telegramPostboxSeedConfiguration.defaultGlobalNotificationSettings, mergeMessageAttributes: { _, _, _, _ in }, decodeMessageThreadInfo: { _ in nil }, decodeAutoremoveTimeout: { _ in nil }, decodeDisplayPeerAsRegularChat: { _ in false }, isPeerUpgradeMessage: { _ in false }, automaticThreadIndexInfo: { _, _ in nil }, customTagsFromAttributes: { _ in [] }, displaySavedMessagesAsTopicListPreferencesKey: telegramPostboxSeedConfiguration.displaySavedMessagesAsTopicListPreferencesKey)
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
    let postbox = try host.first(openPostbox(basePath: path, seedConfiguration: seed, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    try body(postbox)
}

private func r8ForumLoad(_ input: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    let lost = input["lost"] as! Bool
    var out: [String: Any] = [:]
    try host.withAccount { account, engine in
        try r8WithPostbox(basePath: account.basePath, host: host) { postbox in
            let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(5))
            let channel = TelegramChannel(id: channelId, accessHash: .personal(105), title: "Forum", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(TelegramChannelGroupInfo(flags: [])), flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            try r8Store(channel, postbox: postbox, host: host)
            engine.enqueue("messages.getForumTopics", [.error("R8_FORUM")])

            let gate = DispatchSemaphore(value: 0)
            let held = postbox.transaction { _ -> Void in
                _ = gate.wait(timeout: .now() + 20)
            }.start()
            defer { held.dispose() }

            var outcome = "waiting"
            let ended = host.expectation(description: "forum")
            let subscription = _internal_requestMessageHistoryThreads(accountPeerId: account.peerId, postbox: postbox, network: account.network, peerId: channelId, query: nil, offsetIndex: nil, limit: 20).start(next: { result in
                outcome = "page \(result.items.count)"
            }, error: { error in
                outcome = "\(error)"
                ended.fulfill()
            }, completed: {
                ended.fulfill()
            })
            defer { subscription.dispose() }
            var replaced: Disposable?
            defer { replaced?.dispose() }
            if lost {
                replaced = postbox.transaction { transaction in
                    transaction.updatePeersInternal([R8UnreadablePeer(id: channelId)], update: { _, updated in updated })
                }.start()
                postbox.clearCaches()
            }
            gate.signal()
            host.wait(for: [ended], timeout: 20)
            out = ["outcome": outcome, "asked": engine.payloads("messages.getForumTopics").count]
        }
    }
    return out
}

private func r8SavedSearch(_ input: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    let lost = input["lost"] as! Bool
    let reply = Data(input["reply"] as! [UInt8])
    var out: [String: Any] = [:]
    try host.withAccount { harness, engine in
        try r8WithPostbox(basePath: harness.basePath, host: host) { postbox in
            let network = Network.makeForTesting(engine: engine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: harness.basePath + "/r8-search-accounts", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
            var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 83), basePath: harness.basePath, testingEnvironment: true, postbox: postbox, network: network, networkArguments: harness.networkArguments, peerId: harness.peerId, auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
            defer {
                account = nil
                host.drainManager(manager)
            }
            try r8Store(host.fixtureUser(harness.peerId.id._internalGetInt64Value()), postbox: postbox, host: host)
            let group = DispatchGroup()
            group.enter()
            engine.enqueue("messages.getSavedDialogs", [.after(group, delay: .milliseconds(0), reply)])

            var found: [Any] = []
            let ended = host.expectation(description: "search")
            let subscription = _internal_searchForumTopics(account: account!, peerId: harness.peerId, query: nil).start(next: { items in
                found = items.map { item -> Any in
                    if case let .forum(threadId) = item.id {
                        return threadId
                    }
                    return NSNull()
                }
            }, completed: {
                ended.fulfill()
            })
            defer { subscription.dispose() }
            let asked = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads("messages.getSavedDialogs").count == 1 }, object: nil)
            host.wait(for: [asked], timeout: 20)
            if lost {
                try r8Store(R8UnreadablePeer(id: harness.peerId), postbox: postbox, host: host)
                postbox.clearCaches()
                _ = try host.first(postbox.transaction { _ in true })
            }
            group.leave()
            host.wait(for: [ended], timeout: 20)
            out = ["threads": found]
        }
    }
    return out
}

func observeLinkedR8Account(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    switch input["kind"] as! String {
    case "passcode":
        return r8Passcode(input)
    case "forumLoad":
        return try r8ForumLoad(input, host: host)
    case "savedSearch":
        return try r8SavedSearch(input, host: host)
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
