import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class PeerDataEdgesContracts: OfflineAccountCase {
    private typealias P = TelegramEngine.EngineData.Item.Peer
    private typealias EngineData = TelegramEngine.EngineData

    func testSecretChatItemsReadTheStoredStateAndEveryLayerPhase() throws {
        try withAccount { account, _ in
            let missing = self.secretId(1)
            let terminated = self.secretId(2)
            let handshake = self.secretId(3)
            let basic = self.secretId(4)
            let sequence = self.secretId(5)
            let user = PeerId(16)
            let fixture = SecretChatKeyFingerprint(sha1: .init(k0: 1, k1: 2, k2: 3), sha256: .init(k0: 4, k1: 5, k2: 6, k3: 7))
            let active = SecretChatSequenceBasedLayerState(
                layerNegotiationState: .init(activeLayer: .layer144, locallyRequestedLayer: 101, remotelyRequestedLayer: 46),
                rekeyState: nil, baseIncomingOperationIndex: 71, baseOutgoingOperationIndex: 29, topProcessedCanonicalIncomingOperationIndex: 7
            )
            let stored: [(PeerId, SecretChatEmbeddedState, SecretChatKeyFingerprint?)] = [
                (terminated, .terminated, nil),
                (handshake, .handshake(.accepting), nil),
                (basic, .basicLayer, fixture),
                (sequence, .sequenceBasedLayer(active), fixture)
            ]
            _ = try self.first(account.postbox.transaction { transaction in
                transaction.setPeerChatState(user, state: RegularChatState(invalidatedPts: 12))
                for (id, phase, fingerprint) in stored {
                    let state = SecretChatState(role: .participant, embeddedState: phase, keychain: .init(keys: []), keyFingerprint: fingerprint, messageAutoremoveTimeout: nil)
                    transaction.setPeerChatState(id, state: state)
                }
            })
            let data = TelegramEngine(account: account).data
            let ids = [missing, terminated, handshake, basic, sequence, user]
            XCTAssertEqual(try self.list(data, ids, P.SecretChatLayer.init(id:)), [nil, nil, nil, 7, 144, nil])
            let fingerprints = try self.list(data, ids, P.SecretChatKeyFingerprint.init(id:))
            XCTAssertEqual(fingerprints, [nil, nil, nil, fixture, fixture, nil])
            XCTAssertEqual(fingerprints[4]?.sha1.k2, 3)
            XCTAssertEqual(fingerprints[4]?.sha256.k3, 7)
            XCTAssertEqual(P.SecretChatLayer(id: sequence).mapKey, sequence)
            XCTAssertEqual(P.SecretChatKeyFingerprint(id: basic).mapKey, basic)

            _ = try self.first(account.postbox.transaction { transaction in
                let negotiated = active.withUpdatedLayerNegotiationState(active.layerNegotiationState.withUpdatedActiveLayer(.layer46))
                let state = SecretChatState(role: .creator, embeddedState: .sequenceBasedLayer(negotiated), keychain: .init(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: 60)
                transaction.setPeerChatState(sequence, state: state)
            })
            XCTAssertEqual(try self.first(data.get(P.SecretChatLayer(id: sequence))), 46)
            XCTAssertNil(try self.first(data.get(P.SecretChatKeyFingerprint(id: sequence))))
        }
    }

    func testThreadDataUsesBothKeyPartsAndNotificationFallbackAfterRemoval() throws {
        try withAccount { account, _ in
            let firstPeer = self.channelId(81)
            let secondPeer = self.channelId(82)
            let longId: Int64 = 4_294_967_372
            let first = P.ThreadData(id: firstPeer, threadId: 76)
            let sameNumberDifferentPeer = P.ThreadData(id: secondPeer, threadId: 76)
            let sameLowBitsDifferentThread = P.ThreadData(id: firstPeer, threadId: longId)
            let missing = P.ThreadData(id: firstPeer, threadId: 77)
            let settings = TelegramPeerNotificationSettings(muteState: .muted(until: 10_200), messageSound: .cloud(fileId: 807), displayPreviews: .hide, storySettings: .default)
            let original = self.thread("Original", author: 31, flags: true, setting: settings)
            let elsewhere = self.thread("Elsewhere", author: 32, flags: false)
            let longThread = self.thread("Long key", author: 33, flags: false)
            let originalRecord = try XCTUnwrap(StoredMessageHistoryThreadInfo(original))
            let elsewhereRecord = try XCTUnwrap(StoredMessageHistoryThreadInfo(elsewhere))
            let longRecord = try XCTUnwrap(StoredMessageHistoryThreadInfo(longThread))
            let unrelated = try XCTUnwrap(CodableEntry(EngineDisplaySavedChatsAsTopics(value: true)))
            let unreadable = StoredMessageHistoryThreadInfo(data: unrelated, summary: .init(totalUnreadCount: 1, isMarkedUnread: true, mutedUntil: 9211, maxOutgoingReadId: 30))
            let messages = [
                self.threadMessage(peer: firstPeer, threadId: 76, id: 101),
                self.threadMessage(peer: secondPeer, threadId: 76, id: 101),
                self.threadMessage(peer: firstPeer, threadId: longId, id: 102),
                self.threadMessage(peer: firstPeer, threadId: 77, id: 103)
            ]
            _ = try self.first(account.postbox.transaction { transaction in
                _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
                transaction.setMessageHistoryThreadInfo(peerId: firstPeer, threadId: 76, info: originalRecord)
                transaction.setMessageHistoryThreadInfo(peerId: secondPeer, threadId: 76, info: elsewhereRecord)
                transaction.setMessageHistoryThreadInfo(peerId: firstPeer, threadId: longId, info: longRecord)
                transaction.setMessageHistoryThreadInfo(peerId: firstPeer, threadId: 77, info: unreadable)
            })
            let data = TelegramEngine(account: account).data
            let items = [first, sameNumberDifferentPeer, sameLowBitsDifferentThread, missing]
            XCTAssertEqual(Set(items.map(\.mapKey)).count, 4)
            let results = try self.first(data.get(EngineDataMap(items)))
            XCTAssertEqual(results[first.mapKey] ?? nil, original)
            XCTAssertEqual(results[sameNumberDifferentPeer.mapKey] ?? nil, elsewhere)
            XCTAssertEqual(results[sameLowBitsDifferentThread.mapKey] ?? nil, longThread)
            XCTAssertNil(results[missing.mapKey] ?? nil)
            XCTAssertEqual(try self.first(data.get(P.ThreadNotificationSettings(id: firstPeer, threadId: 77))).muteState, .unmuted)
            let expected = EnginePeer.NotificationSettings(muteState: .muted(until: 10_200), messageSound: .cloud(fileId: 807), displayPreviews: .hide, storySettings: .default)
            XCTAssertEqual(try self.first(data.get(P.ThreadNotificationSettings(id: firstPeer, threadId: 76))), expected)
            XCTAssertEqual(try self.first(data.get(P.ThreadNotificationSettings(id: secondPeer, threadId: 76))).muteState, .unmuted)

            var changed = original
            changed.info = .init(title: "Renamed", icon: nil, iconColor: 80)
            changed.maxIncomingReadId = 74
            changed.incomingUnreadCount = 0
            changed.isClosed = false
            let updated = try XCTUnwrap(StoredMessageHistoryThreadInfo(changed))
            _ = try self.first(account.postbox.transaction { transaction in
                transaction.setMessageHistoryThreadInfo(peerId: firstPeer, threadId: 76, info: updated)
                transaction.setMessageHistoryThreadInfo(peerId: firstPeer, threadId: longId, info: nil)
            })
            XCTAssertEqual(try self.first(data.get(first))?.info.title, "Renamed")
            XCTAssertEqual(try self.first(data.get(first))?.maxIncomingReadId, 74)
            XCTAssertEqual(try self.first(data.get(sameNumberDifferentPeer))?.info.title, "Elsewhere")
            XCTAssertNil(try self.first(data.get(sameLowBitsDifferentThread)))

            _ = try self.first(account.postbox.transaction {
                $0.setMessageHistoryThreadInfo(peerId: firstPeer, threadId: 76, info: nil)
            })
            XCTAssertNil(try self.first(data.get(first)))
            let defaultSettings = try self.first(data.get(P.ThreadNotificationSettings(id: firstPeer, threadId: 76)))
            XCTAssertEqual(defaultSettings.muteState, .unmuted)
            XCTAssertEqual(defaultSettings.messageSound, .default)
            XCTAssertEqual(defaultSettings.displayPreviews, .default)
        }
    }

    func testStoryStatsDistinguishExactRowsInexactMaxReadAndNoStories() throws {
        try withAccount { account, _ in
            let exact = PeerId(31)
            let inexact = PeerId(32)
            let missing = PeerId(33)
            let rows = try [
                self.story(5, close: false, live: true),
                self.story(6, close: true, live: false),
                self.story(7, close: false, live: false)
            ]
            _ = try self.first(account.postbox.transaction { transaction in
                transaction.setStoryItems(peerId: exact, items: rows)
                transaction.setStoryItemsInexactMaxId(peerId: inexact, id: 13, hasLiveItems: true)
                transaction.setPeerStoryState(peerId: exact, state: Stories.PeerState(maxReadId: 5).postboxRepresentation)
                transaction.setPeerStoryState(peerId: inexact, state: Stories.PeerState(maxReadId: 13).postboxRepresentation)
            })
            let data = TelegramEngine(account: account).data
            let items = [exact, inexact, missing].map(P.StoryStats.init(id:))
            let mapped = try self.first(data.get(EngineDataMap(items)))
            let exactStats = PeerStoryStats(totalCount: 3, unseenCount: 2, hasUnseenCloseFriends: true, hasLiveItems: true)
            let roughStats = PeerStoryStats(totalCount: 1, unseenCount: 0, hasUnseenCloseFriends: false, hasLiveItems: true)
            XCTAssertEqual(items.map(\.mapKey), [exact, inexact, missing])
            XCTAssertEqual(mapped[exact] ?? nil, exactStats)
            XCTAssertEqual(mapped[inexact] ?? nil, roughStats)
            XCTAssertNil(mapped[missing] ?? nil)

            _ = try self.first(account.postbox.transaction { transaction in
                transaction.setPeerStoryState(peerId: exact, state: Stories.PeerState(maxReadId: 6).postboxRepresentation)
                transaction.setStoryItemsInexactMaxId(peerId: inexact, id: 14, hasLiveItems: false)
            })
            XCTAssertEqual(try self.first(data.get(P.StoryStats(id: exact))), .init(totalCount: 3, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: true))
            XCTAssertEqual(try self.first(data.get(P.StoryStats(id: inexact))), .init(totalCount: 1, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false))

            _ = try self.first(account.postbox.transaction { transaction in
                transaction.setStoryItems(peerId: exact, items: [])
                transaction.clearStoryItemsInexactMaxId(peerId: inexact)
            })
            XCTAssertNil(try self.first(data.get(P.StoryStats(id: exact))))
            XCTAssertNil(try self.first(data.get(P.StoryStats(id: inexact))))
        }
    }

    func testParticipantAdaptersPreserveRolesRanksRightsAndDates() {
        let creator = PeerId(51)
        let member = PeerId(52)
        let manager = PeerId(53)
        let blocked = PeerId(54)
        let admin = ChannelParticipantAdminInfo(rights: .init(rights: [.canInviteUsers, .canPinMessages]), promotedBy: creator, canBeEditedByAccountPeer: true)
        let ban = ChannelParticipantBannedInfo(rights: .init(flags: .init(rawValue: 16), untilDate: 9200), restrictedBy: manager, timestamp: 101, isMember: false)
        let values: [ChannelParticipant] = [
            .creator(id: creator, adminInfo: admin, rank: "Owner"),
            .member(id: member, invitedAt: 11, adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: 5500),
            .member(id: blocked, invitedAt: 13, adminInfo: nil, banInfo: ban, rank: "Guest", subscriptionUntilDate: nil)
        ]
        let wrapped = values.map(EngineChannelParticipant.init)
        XCTAssertEqual(wrapped.map(\.peerId), [creator, member, blocked])
        XCTAssertEqual(wrapped.map { $0._asParticipant() }, values)
        XCTAssertEqual(wrapped, [
            .creator(id: creator, adminInfo: admin, rank: "Owner"),
            .member(id: member, invitedAt: 11, adminInfo: admin, banInfo: nil, rank: nil, subscriptionUntilDate: 5500),
            .member(id: blocked, invitedAt: 13, adminInfo: nil, banInfo: ban, rank: "Guest", subscriptionUntilDate: nil)
        ])
        let legacy: [GroupParticipant] = [
            .creator(id: creator, rank: "Original"),
            .admin(id: manager, invitedBy: creator, invitedAt: 11, rank: "Promoted"),
            .member(id: member, invitedBy: manager, invitedAt: 12, rank: nil)
        ]
        let wrappedLegacy = legacy.map(EngineLegacyGroupParticipant.init)
        XCTAssertEqual(wrappedLegacy.map(\.peerId), [creator, manager, member])
        XCTAssertEqual(wrappedLegacy.map(\.rank), ["Original", "Promoted", nil])
        XCTAssertEqual(wrappedLegacy.map { $0._asParticipant() }, legacy)
        XCTAssertNotEqual(wrappedLegacy[1], .admin(id: manager, invitedBy: creator, invitedAt: 12, rank: "Promoted"))
        let knownNil = EnginePeerCachedInfoItem<Int?>.known(nil)
        let unknown = EnginePeerCachedInfoItem<Int?>.unknown
        XCTAssertNotEqual(knownNil, unknown)
        XCTAssertEqual(knownNil.knownValue, .some(nil))
        XCTAssertEqual(unknown.knownValue, nil)
    }

    func testCachedReadersDistinguishKnownEmptyLegacyGroupAndBotPreviewSnapshots() throws {
        try withAccount { account, _ in
            let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(66))
            let unknownGroup = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(67))
            let user = PeerId(68)
            let missing = PeerId(69)
            let previewFile = self.file(97)
            let preview = CachedUserData.BotPreview(items: [.init(media: previewFile, timestamp: 501)], alternativeLanguageCodes: ["ru", "en"])
            let emptyGroup = CachedGroupData().withUpdatedParticipants(.init(participants: [], version: 2))
            let userCache = CachedUserData().withUpdatedBotPreview(preview)
            _ = try self.first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [self.fixtureUser(68)], update: { _, updated in updated })
                transaction.updatePeerCachedData(peerIds: [group, unknownGroup, user]) { id, _ in
                    switch id {
                    case group: return emptyGroup
                    case unknownGroup: return CachedGroupData()
                    default: return userCache
                    }
                }
            })
            let data = TelegramEngine(account: account).data
            let groups = try self.list(data, [group, unknownGroup, user, missing], P.LegacyGroupParticipants.init(id:))
            XCTAssertEqual(groups, [.known([]), .unknown, .unknown, .unknown])
            XCTAssertEqual(groups[0].knownValue, [])
            XCTAssertNil(groups[1].knownValue)
            XCTAssertNotEqual(groups[0], groups[1])
            XCTAssertNotEqual(groups[1], groups[0])
            XCTAssertEqual(try self.list(data, [group, unknownGroup, user, missing], P.ParticipantCount.init(id:)), [0, nil, nil, nil])
            let previews = try self.list(data, [user, group, missing], P.BotPreview.init(id:))
            XCTAssertEqual(previews[0]?.alternativeLanguageCodes, ["ru", "en"])
            XCTAssertEqual(previews[0]?.items.first?.timestamp, 501)
            XCTAssertEqual(previews[0]?.items.first?.media.id?.id, 97)
            XCTAssertNil(previews[1])
            XCTAssertNil(previews[2])
            XCTAssertEqual(P.BotPreview(id: user).mapKey, user)

            let replacement = CachedUserData.BotPreview(items: [.init(media: self.file(98), timestamp: 502)], alternativeLanguageCodes: ["fr"])
            _ = try self.first(account.postbox.transaction {
                $0.updatePeerCachedData(peerIds: [user], update: { _, _ in userCache.withUpdatedBotPreview(replacement) })
            })
            let updated = try self.first(data.get(P.BotPreview(id: user)))
            XCTAssertEqual(updated?.alternativeLanguageCodes, ["fr"])
            XCTAssertEqual(updated?.items.first?.media.id?.id, 98)
            XCTAssertEqual(updated?.items.first?.timestamp, 502)
            _ = try self.first(account.postbox.transaction {
                $0.updatePeerCachedData(peerIds: [user], update: { _, _ in userCache.withUpdatedBotPreview(nil) })
            })
            XCTAssertNil(try self.first(data.get(P.BotPreview(id: user))))
        }
    }

    func testPaidReactionPrivacySupportsNamedPeerAndFallsBackAfterRemoval() throws {
        try withAccount { account, _ in
            let channel = self.channelId(89)
            let item = P.StarsReactionDefaultPrivacy()
            let data = TelegramEngine(account: account).data
            let id = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.starsReactionDefaultToPrivate, key: StarsReactionDefaultToPrivateData.key())
            let specific = try XCTUnwrap(CodableEntry(StarsReactionDefaultToPrivateData(privacy: .peer(channel))))
            let incompatible = try XCTUnwrap(CodableEntry(EngineDisplaySavedChatsAsTopics(value: true)))
            _ = try self.first(account.postbox.transaction { $0.putItemCacheEntry(id: id, entry: specific) })
            XCTAssertEqual(try self.first(data.get(item)), .peer(channel))
            _ = try self.first(account.postbox.transaction { $0.putItemCacheEntry(id: id, entry: incompatible) })
            XCTAssertEqual(try self.first(data.get(item)), .default)
            _ = try self.first(account.postbox.transaction { $0.removeItemCacheEntry(id: id) })
            XCTAssertEqual(try self.first(data.get(item)), .default)
        }
    }

    private func list<Item: TelegramEngineDataItem & TelegramEngineMapKeyDataItem>(
        _ data: EngineData, _ ids: [PeerId], _ item: (PeerId) -> Item
    ) throws -> [Item.Result] {
        return try self.first(data.get(EngineDataList(ids.map(item))))
    }

    private func thread(_ title: String, author: Int64, flags: Bool, setting: TelegramPeerNotificationSettings = .defaultSettings) -> MessageHistoryThreadData {
        return MessageHistoryThreadData(creationDate: 32, isOwnedByMe: flags, author: PeerId(author),
            info: .init(title: title, icon: 9, iconColor: 47), incomingUnreadCount: 4, isMarkedUnread: flags,
            maxIncomingReadId: 23, maxKnownMessageId: 70, maxOutgoingReadId: 40, isClosed: flags, isHidden: flags,
            notificationSettings: setting, isMessageFeeRemoved: flags)
    }

    private func threadMessage(peer: PeerId, threadId: Int64, id: Int32) -> StoreMessage {
        return StoreMessage(id: MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id),
            customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: 7200,
            flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
            text: "Thread fixture", attributes: [], media: [])
    }

    private func story(_ id: Int32, close: Bool, live: Bool) throws -> StoryItemsTableEntry {
        let expiration: Int32 = 2_100_000_000
        let value = Stories.StoredItem.placeholder(.init(id: id, timestamp: 7200, expirationTimestamp: expiration, isCloseFriends: close, isLiveItem: live))
        let entry = try XCTUnwrap(CodableEntry(value))
        return StoryItemsTableEntry(value: entry, id: id, expirationTimestamp: expiration, isCloseFriends: close, isLiveStream: live)
    }

    private func secretId(_ id: Int64) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(id))
    }

    private func channelId(_ id: Int64) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func file(_ id: Int64) -> TelegramMediaFile {
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
            resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "video/mp4", size: 64, attributes: [], alternativeRepresentations: [])
    }
}
