import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class CachedPeerNetworkContracts: OfflineAccountCase {
    private func peerId(_ namespace: PeerId.Namespace, _ id: Int64) -> PeerId {
        PeerId(namespace: namespace, id: ._internalFromInt64Value(id))
    }

    private func group(_ id: Int64) -> TelegramGroup {
        TelegramGroup(id: peerId(Namespaces.Peer.CloudGroup, id), title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    }

    private func channel(_ id: Int64, flags: TelegramChannelFlags = [], hasAccessHash: Bool = true) -> TelegramChannel {
        TelegramChannel(id: peerId(Namespaces.Peer.CloudChannel, id), accessHash: hasAccessHash ? .personal(id + 1000) : nil, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func community(_ id: Int64) -> TelegramCommunity {
        TelegramCommunity(id: peerId(Namespaces.Peer.CloudChannel, id), accessHash: .personal(id + 1000), title: "Community", photo: [], creationDate: 1, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)
    }

    private func secret(_ id: Int64, user: Int64) -> TelegramSecretChat {
        TelegramSecretChat(id: peerId(Namespaces.Peer.SecretChat, id), creationDate: 1, regularPeerId: PeerId(user), accessHash: 142, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }

    private func seed(_ peers: [Peer], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
    }

    private func writeCache(_ data: CachedPeerData, for id: PeerId, in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in data })
        })
    }

    private func cache<Model: CachedPeerData>(_ model: Model.Type, for id: PeerId, in account: Account) throws -> Model {
        try XCTUnwrap(try first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? Model }))
    }

    private func supplemental(_ id: PeerId, in account: Account) -> Signal<Bool, NoError> {
        fetchAndUpdateSupplementalCachedPeerData(peerId: id, accountPeerId: account.peerId, network: account.network, postbox: account.postbox)
    }

    private func full(_ id: PeerId, in account: Account) -> Signal<Bool, NoError> {
        _internal_fetchAndUpdateCachedPeerData(accountPeerId: account.peerId, peerId: id, network: account.network, postbox: account.postbox)
    }

    private func tlText(_ value: String) -> Data {
        let bytes = Array(value.utf8)
        return Data([UInt8(bytes.count)] + bytes + Array(repeating: 0, count: (4 - (bytes.count + 1) % 4) % 4))
    }

    private func peerSettings(_ fields: Data) -> Data {
        wireWords(0x6880b94d, 0x2441c84b) + fields + wireVector([]) + wireVector([])
    }

    private func userFull(_ fields: [Data]) -> Data {
        fields.reduce(wireWords(0x3b6d152e, 0x12c774ad), +) + wireVector([]) + wireVector([])
    }

    private func chatFull(_ fields: [Data]) -> Data {
        fields.reduce(wireWords(0xe5d7d19c), +) + wireVector([]) + wireVector([])
    }

    private func inputUser(_ id: Int64, _ hash: Int64) -> Data {
        wireWords(0xf21158c6) + wireLong(id) + wireLong(hash)
    }

    private func inputChannel(_ id: Int64, _ hash: Int64) -> Data {
        wireWords(0xf35aec28) + wireLong(id) + wireLong(hash)
    }

    private func notification(for id: PeerId, in account: Account) throws -> TelegramPeerNotificationSettings {
        try XCTUnwrap(try first(account.postbox.transaction { $0.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings }))
    }

    func testSupplementalUserStoresRichStatusAndUsesCachedValueOnSecondRefresh() throws {
        try withAccount { account, engine in
            let id = PeerId(71)
            try seedUsers([71], in: account)
            try writeCache(CachedUserData().withUpdatedAbout("Stored bio"), for: id, in: account)
            let fields = [
                wireWords(0x003fff9f), tlText("Approval group"), wireWords(120), wireLong(72),
                tlText("https://example.org/manage"), wireLong(45), tlText("2024-09"), tlText("AE"),
                wireWords(130, 140), wireLong(73), wireLong(74)
            ].reduce(Data(), +)
            engine.enqueue("messages.getPeerSettings", [.value(peerSettings(fields))])

            XCTAssertTrue(try first(supplemental(id, in: account)))
            XCTAssertTrue(try first(supplemental(id, in: account)))
            let stored = try cache(CachedUserData.self, for: id, in: account)
            XCTAssertEqual(stored.about, "Stored bio")
            XCTAssertEqual(stored.peerStatusSettings, PeerStatusSettings(
                flags: [.canReport, .canAddContact, .canBlock, .canShareContact, .addExceptionWhenAddingContact, .autoArchived, .suggestAddMembers, .spam],
                requestChatTitle: "Approval group", requestChatDate: 120, requestChatIsChannel: true,
                managingBot: .init(id: PeerId(72), manageUrl: "https://example.org/manage", isPaused: true, canReply: true),
                paidMessageStars: .init(value: 45, nanos: 0), registrationDate: "2024-09", phoneCountry: "AE",
                nameChangeDate: 130, photoChangeDate: 140, botInviterId: PeerId(73), botOwnerId: PeerId(74)
            ))
            let requests: [Data] = [wireWords(0xefd9a6a2, 0xdde8a54c) + wireLong(71) + wireLong(1071)]
            XCTAssertEqual(engine.payloads("messages.getPeerSettings"), requests)
        }
    }

    func testSupplementalGroupAndChannelStoreTypedSettingsAndSkipSubsequentRPC() throws {
        try withAccount { account, engine in
            let basicGroup = group(40)
            let regularChannel = channel(41)
            try seed([basicGroup, regularChannel], in: account)
            engine.enqueue("messages.getPeerSettings", [.value(peerSettings(wireWords(0x101))), .value(peerSettings(wireWords(0x84)))])

            XCTAssertTrue(try first(supplemental(basicGroup.id, in: account)))
            XCTAssertTrue(try first(supplemental(regularChannel.id, in: account)))
            XCTAssertTrue(try first(supplemental(basicGroup.id, in: account)))
            XCTAssertTrue(try first(supplemental(regularChannel.id, in: account)))
            XCTAssertEqual(try cache(CachedGroupData.self, for: basicGroup.id, in: account).peerStatusSettings?.flags, [.canReport, .suggestAddMembers])
            XCTAssertEqual(try cache(CachedChannelData.self, for: regularChannel.id, in: account).peerStatusSettings?.flags, [.canBlock, .autoArchived])
            let requests: [Data] = [
                wireWords(0xefd9a6a2, 0x35a95cb9) + wireLong(40),
                wireWords(0xefd9a6a2, 0x27bcbbfc) + wireLong(41) + wireLong(1041)
            ]
            XCTAssertEqual(engine.payloads("messages.getPeerSettings"), requests)
        }
    }

    func testFrozenGroupRefreshesPreserveExistingStorage() throws {
        try withAccount { account, engine in
            let basicGroup = group(40)
            try seed([basicGroup], in: account)
            try writeCache(CachedGroupData().withUpdatedAbout("Stored group"), for: basicGroup.id, in: account)
            engine.enqueue("messages.getPeerSettings", [.error("FROZEN_METHOD_INVALID")])
            engine.enqueue("messages.getFullChat", [.error("FROZEN_METHOD_INVALID")])

            XCTAssertFalse(try first(supplemental(basicGroup.id, in: account)))
            XCTAssertFalse(try first(full(basicGroup.id, in: account)))
            let stored = try cache(CachedGroupData.self, for: basicGroup.id, in: account)
            XCTAssertEqual(stored.about, "Stored group")
            XCTAssertNil(stored.peerStatusSettings)
            let settingsRequests: [Data] = [wireWords(0xefd9a6a2, 0x35a95cb9) + wireLong(40)]
            let fullRequests: [Data] = [wireWords(0xaeb00b34) + wireLong(40)]
            XCTAssertEqual(engine.payloads("messages.getPeerSettings"), settingsRequests)
            XCTAssertEqual(engine.payloads("messages.getFullChat"), fullRequests)
        }
    }

    func testIneligiblePeersSkipRequestsAndUnknownPeerWaitsForInsertion() throws {
        try withAccount { account, engine in
            let monoforum = channel(41, flags: [.isMonoforum])
            let linkedCommunity = community(42)
            let orphanSecret = secret(43, user: 73)
            let noHash = channel(44, hasAccessHash: false)
            try seed([monoforum, linkedCommunity, orphanSecret, noHash], in: account)

            for id in [monoforum.id, linkedCommunity.id, orphanSecret.id, noHash.id] {
                XCTAssertFalse(try first(supplemental(id, in: account)))
            }
            for id in [orphanSecret.id, noHash.id] {
                XCTAssertFalse(try first(full(id, in: account)))
            }
            let missing = channel(77, hasAccessHash: false)
            let refreshed = expectation(description: "Both refreshes resume after insertion")
            let subscription = (combineLatest(supplemental(missing.id, in: account), full(missing.id, in: account)) |> take(1)).start(next: { settings, full in
                XCTAssertFalse(settings)
                XCTAssertFalse(full)
                refreshed.fulfill()
            })
            defer { subscription.dispose() }
            XCTAssertTrue(try first(account.postbox.transaction { $0.getPeer(missing.id) == nil }))
            try seed([missing], in: account)
            wait(for: [refreshed], timeout: 5)
            let requests: [Data] = []
            XCTAssertEqual(engine.payloads("messages.getPeerSettings"), requests)
            XCTAssertEqual(engine.payloads("users.getFullUser"), requests)
            XCTAssertEqual(engine.payloads("channels.getFullChannel"), requests)
        }
    }

    func testFullUserMapsFlagsAndKnownFieldsAndStoresNotificationSettings() throws {
        try withAccount { account, engine in
            let id = PeerId(71)
            try seedUsers([71], in: account)
            try writeCache(CachedUserData().withUpdatedFlags([.isBlockedFromStories]), for: id, in: account)
            let payload = userFull([
                wireWords(0x609070f3, 0x078147c0), wireLong(71), tlText("Remote bio"),
                wireWords(0x2441c84b, 0x3),
                wireWords(0x99622c0c, 0x5, 0xbc799737, 9300),
                wireWords(16, 4, 3600), wireLong(81), wireWords(17, 18), wireLong(19), wireLong(82)
            ])
            engine.enqueue("users.getFullUser", [.value(payload)])

            XCTAssertTrue(try first(full(id, in: account)))
            let stored = try cache(CachedUserData.self, for: id, in: account)
            XCTAssertEqual(stored.about, "Remote bio")
            XCTAssertEqual(stored.flags, [.translationHidden, .isBlockedFromStories, .readDatesPrivate, .premiumRequired, .adsEnabled, .canViewRevenue, .botCanManageEmojiStatus, .displayGiftButton, .myCopyProtectionEnabled, .copyProtectionEnabled, .unofficialSecurityRisk])
            XCTAssertTrue(stored.isBlocked)
            XCTAssertTrue(stored.voiceCallsAvailable)
            XCTAssertTrue(stored.videoCallsAvailable)
            XCTAssertTrue(stored.callsPrivate)
            XCTAssertTrue(stored.canPinMessages)
            XCTAssertFalse(stored.voiceMessagesAvailable)
            XCTAssertTrue(stored.hasScheduledMessages)
            XCTAssertEqual(stored.commonGroupCount, 4)
            XCTAssertEqual(stored.pinnedMessageId, MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: 16))
            XCTAssertEqual(stored.autoremoveTimeout, .known(.init(peerValue: 3600)))
            XCTAssertEqual(stored.peerStatusSettings?.flags, [.canReport, .canAddContact])
            XCTAssertEqual(stored.personalChannel, .known(.init(peerId: peerId(Namespaces.Peer.CloudChannel, 81), subscriberCount: nil, topMessageId: 17)))
            XCTAssertEqual(stored.starGiftsCount, 18)
            XCTAssertEqual(stored.sendPaidMessageStars, .init(value: 19, nanos: 0))
            XCTAssertEqual(stored.botManagerId, PeerId(82))
            let settings = try notification(for: id, in: account)
            XCTAssertEqual(settings.muteState, .muted(until: 9300))
            XCTAssertEqual(settings.displayPreviews, .hide)
            let requests: [Data] = [wireWords(0xb60f5918) + inputUser(71, 1071)]
            XCTAssertEqual(engine.payloads("users.getFullUser"), requests)
        }
    }

    func testFullSelfUsesInputSelfAndStoresConnectedBot() throws {
        try withAccount { account, engine in
            let id = account.peerId
            engine.enqueue("users.getFullUser", [.value(userFull([
                wireWords(1 << 29, 0), wireLong(1000), wireWords(0x2441c84b, 0, 0x99622c0c, 0, 2)
            ]))])
            let connectedBot = wireWords(0x033ed001, 7) + wireLong(71)
                + wireWords(0xb88cf373, 5, 0xa0624cf7, 1)
                + tlText("Laptop") + wireWords(7000) + tlText("Dubai")
            engine.enqueue("account.getConnectedBots", [.value(
                wireWords(0x17d7f87b) + wireVector([connectedBot]) + wireVector([])
            )])

            XCTAssertTrue(try first(full(id, in: account)))
            let stored = try cache(CachedUserData.self, for: id, in: account)
            XCTAssertEqual(stored.flags, [])
            XCTAssertTrue(stored.voiceMessagesAvailable)
            XCTAssertEqual(stored.autoremoveTimeout, .known(nil))
            XCTAssertEqual(stored.commonGroupCount, 2)
            let bot = try XCTUnwrap(stored.connectedBot)
            XCTAssertEqual(bot.id, PeerId(71))
            XCTAssertEqual(bot.device, "Laptop")
            XCTAssertEqual(bot.date, 7000)
            XCTAssertEqual(bot.location, "Dubai")
            let fullRequests: [Data] = [wireWords(0xb60f5918, 0xf7c1b13f)]
            let botRequests: [Data] = [wireWords(0x4ea4c80f)]
            XCTAssertEqual(engine.payloads("users.getFullUser"), fullRequests)
            XCTAssertEqual(engine.payloads("account.getConnectedBots"), botRequests)
        }
    }

    func testSecretRefreshesUseRegularUserAndLeaveSecretCacheAlone() throws {
        try withAccount { account, engine in
            let secretChat = secret(43, user: 71)
            let user = PeerId(71)
            try seedUsers([71], in: account)
            try seed([secretChat], in: account)
            let initial = PeerStatusSettings(flags: [.canReport], managingBot: nil)
            try writeCache(CachedSecretChatData(peerStatusSettings: initial), for: secretChat.id, in: account)
            engine.enqueue("messages.getPeerSettings", [.value(peerSettings(wireWords(2)))])
            engine.enqueue("users.getFullUser", [.value(userFull([
                wireWords(2, 0), wireLong(71), tlText("Associated user"),
                wireWords(0x2441c84b, 1, 0x99622c0c, 0, 2)
            ]))])

            XCTAssertTrue(try first(supplemental(secretChat.id, in: account)))
            XCTAssertEqual(try cache(CachedUserData.self, for: user, in: account).peerStatusSettings?.flags, [.canAddContact])
            XCTAssertTrue(try first(full(secretChat.id, in: account)))
            let stored = try cache(CachedUserData.self, for: user, in: account)
            XCTAssertEqual(stored.about, "Associated user")
            XCTAssertEqual(stored.peerStatusSettings?.flags, [.canReport])
            XCTAssertEqual(try cache(CachedSecretChatData.self, for: secretChat.id, in: account).peerStatusSettings, initial)
            let settingsRequests: [Data] = [wireWords(0xefd9a6a2, 0xdde8a54c) + wireLong(71) + wireLong(1071)]
            let fullRequests: [Data] = [wireWords(0xb60f5918) + inputUser(71, 1071)]
            XCTAssertEqual(engine.payloads("messages.getPeerSettings"), settingsRequests)
            XCTAssertEqual(engine.payloads("users.getFullUser"), fullRequests)
        }
    }

    func testFullGroupStoresParticipantsInviterPinThemeAndReactions() throws {
        try withAccount { account, engine in
            let basicGroup = group(40)
            try seed([basicGroup], in: account)
            let member = wireWords(0x38e79fde, 1) + wireLong(1000) + wireLong(71) + wireWords(123) + tlText("Host")
            let creator = wireWords(0xe1f867b8, 0) + wireLong(71)
            let payload = chatFull([
                wireWords(0x2633421b, 0x003741c0), wireLong(40), tlText("Group bio"),
                wireWords(0x3cbc93f8) + wireLong(40) + wireVector([member, creator]) + wireWords(9),
                wireWords(0x99622c0c, 0, 30, 86400), tlText("sun"),
                wireWords(5), wireVector([]), wireWords(0x52928bca, 0, 6)
            ])
            engine.enqueue("messages.getFullChat", [.value(payload)])

            XCTAssertTrue(try first(full(basicGroup.id, in: account)))
            let stored = try cache(CachedGroupData.self, for: basicGroup.id, in: account)
            XCTAssertEqual(stored.about, "Group bio")
            XCTAssertEqual(stored.flags, [.canChangeUsername, .hasWelcomeMessages])
            XCTAssertTrue(stored.hasScheduledMessages)
            XCTAssertEqual(stored.participants?.version, 9)
            XCTAssertEqual(stored.participants?.participants, [
                .member(id: account.peerId, invitedBy: PeerId(71), invitedAt: 123, rank: "Host"),
                .creator(id: PeerId(71), rank: nil)
            ])
            XCTAssertEqual(stored.invitedBy, PeerId(71))
            XCTAssertEqual(stored.pinnedMessageId, MessageId(peerId: basicGroup.id, namespace: Namespaces.Message.Cloud, id: 30))
            XCTAssertEqual(stored.autoremoveTimeout, .known(.init(peerValue: 86400)))
            XCTAssertEqual(stored.chatTheme, .emoticon("sun"))
            XCTAssertEqual(stored.inviteRequestsPending, 5)
            XCTAssertEqual(stored.reactionSettings, .known(.init(allowedReactions: .all, maxReactionCount: 6, starsAllowed: nil)))
            let requests: [Data] = [wireWords(0xaeb00b34) + wireLong(40)]
            XCTAssertEqual(engine.payloads("messages.getFullChat"), requests)
        }
    }

    func testFullChannelMergesParticipantAndStoresCountsAndMinimumMessage() throws {
        try withAccount { account, engine in
            let regularChannel = channel(41)
            try seed([regularChannel], in: account)
            try writeCache(CachedChannelData().withUpdatedIsNotAccessible(true), for: regularChannel.id, in: account)
            let payload = chatFull([
                wireWords(0xc4c4dd40, 0x4118426f, 0x01012247), wireLong(41), tlText("Channel bio"),
                wireWords(100, 6, 4, 5, 0, 0, 0),
                wireWords(0x2331b22d) + wireLong(0), wireWords(0x99622c0c, 0), wireVector([]),
                wireWords(12, 20), wireLong(42), wireWords(7, 3600, 0xeafc32bc, 8, 9)
            ])
            let participant = [wireWords(0xdfb80317, 0xa9478a1a, 1), wireLong(1000), wireLong(71), wireWords(222), wireVector([]), wireVector([])].reduce(Data(), +)
            engine.enqueue("channels.getFullChannel", [.value(payload)])
            engine.enqueue("channels.getParticipant", [.value(participant)])

            XCTAssertTrue(try first(full(regularChannel.id, in: account)))
            let stored = try cache(CachedChannelData.self, for: regularChannel.id, in: account)
            XCTAssertFalse(stored.isNotAccessible)
            XCTAssertEqual(stored.about, "Channel bio")
            XCTAssertEqual(stored.flags, [.canDisplayParticipants, .canChangeUsername, .preHistoryEnabled, .canViewStats, .canDeleteHistory, .antiSpamEnabled, .hasWelcomeMessages])
            XCTAssertEqual(stored.participantsSummary, .init(memberCount: 100, adminCount: 6, bannedCount: 5, kickedCount: 4))
            XCTAssertNil(stored.pinnedMessageId)
            XCTAssertEqual(stored.minAvailableMessageId, MessageId(peerId: regularChannel.id, namespace: Namespaces.Message.Cloud, id: 20))
            XCTAssertEqual(stored.linkedDiscussionPeerId, .known(peerId(Namespaces.Peer.CloudChannel, 42)))
            XCTAssertEqual(stored.autoremoveTimeout, .known(.init(peerValue: 3600)))
            XCTAssertTrue(stored.hasScheduledMessages)
            XCTAssertEqual(stored.invitedBy, PeerId(71))
            XCTAssertEqual(stored.invitedOn, 222)
            XCTAssertEqual(stored.reactionSettings, .known(.init(allowedReactions: .empty, maxReactionCount: 8, starsAllowed: true)))
            XCTAssertEqual(stored.viewForumAsMessages, .known(true))
            XCTAssertEqual(stored.membersHidden, .known(.init(value: true)))
            XCTAssertEqual(stored.boostsToUnrestrict, 9)
            let fullRequests: [Data] = [wireWords(0x08736a09) + inputChannel(41, 1041)]
            let participantRequests: [Data] = [wireWords(0xa0ab6cc6) + inputChannel(41, 1041) + wireWords(0x7da07ec9)]
            XCTAssertEqual(engine.payloads("channels.getFullChannel"), fullRequests)
            XCTAssertEqual(engine.payloads("channels.getParticipant"), participantRequests)
        }
    }

    func testChannelErrorsReplaceCacheAndMonoforumOmitsParticipantRequest() throws {
        try withAccount { account, engine in
            let privateChannel = channel(41)
            let monoforum = channel(42, flags: [.isMonoforum])
            try seed([privateChannel, monoforum], in: account)
            for id in [privateChannel.id, monoforum.id] {
                try writeCache(CachedChannelData().withUpdatedAbout("Stale"), for: id, in: account)
            }
            engine.enqueue("channels.getFullChannel", [.error("CHANNEL_PRIVATE"), .error("CHANNEL_INVALID")])
            engine.enqueue("channels.getParticipant", [.error("USER_NOT_PARTICIPANT")])

            XCTAssertTrue(try first(full(privateChannel.id, in: account)))
            XCTAssertTrue(try first(full(monoforum.id, in: account)))
            for id in [privateChannel.id, monoforum.id] {
                let stored = try cache(CachedChannelData.self, for: id, in: account)
                XCTAssertTrue(stored.isNotAccessible)
                XCTAssertNil(stored.about)
            }
            let fullRequests: [Data] = [
                wireWords(0x08736a09) + inputChannel(41, 1041),
                wireWords(0x08736a09) + inputChannel(42, 1042)
            ]
            let participantRequests: [Data] = [wireWords(0xa0ab6cc6) + inputChannel(41, 1041) + wireWords(0x7da07ec9)]
            XCTAssertEqual(engine.payloads("channels.getFullChannel"), fullRequests)
            XCTAssertEqual(engine.payloads("channels.getParticipant"), participantRequests)
        }
    }

    func testCommunityLinksNotificationsAndErrorReset() throws {
        try withAccount { account, engine in
            let linkedCommunity = community(41)
            try seed([linkedCommunity], in: account)
            let linkedPeers = [
                wireWords(0x76141ebd, 5, 0x997275b5, 0x36c6019a) + wireLong(42),
                wireWords(0x76141ebd, 1, 0xbc799737, 0xa2a5371e) + wireLong(43),
                wireWords(0x76141ebd, 0, 0xa2a5371e) + wireLong(44)
            ]
            let photo = wireWords(0x2331b22d) + wireLong(0)
            engine.enqueue("channels.getFullChannel", [
                .value(chatFull([
                    wireWords(0x706702fb, 15), wireLong(41), tlText("Community bio"), photo,
                    wireVector(linkedPeers), wireWords(0x99622c0c, 4, 9300, 3, 4, 5)
                ])),
                .value(chatFull([wireWords(0x706702fb, 0), wireLong(41), tlText("Updated bio"), photo, wireVector([])])),
                .error("CHANNEL_PRIVATE")
            ])

            XCTAssertTrue(try first(full(linkedCommunity.id, in: account)))
            let stored = try cache(CachedCommunityData.self, for: linkedCommunity.id, in: account)
            XCTAssertEqual(stored.about, "Community bio")
            XCTAssertNil(stored.photo)
            XCTAssertEqual(stored.adminsCount, 3)
            XCTAssertEqual(stored.kickedCount, 4)
            XCTAssertEqual(stored.pendingRequests, 5)
            XCTAssertEqual(stored.linkedPeers, [
                .init(peerId: peerId(Namespaces.Peer.CloudGroup, 42), visible: true, canViewHistory: true),
                .init(peerId: peerId(Namespaces.Peer.CloudChannel, 43), visible: false),
                .init(peerId: peerId(Namespaces.Peer.CloudChannel, 44), visible: nil)
            ])
            XCTAssertEqual(try notification(for: linkedCommunity.id, in: account).muteState, .muted(until: 9300))

            XCTAssertTrue(try first(full(linkedCommunity.id, in: account)))
            let updated = try cache(CachedCommunityData.self, for: linkedCommunity.id, in: account)
            XCTAssertEqual(updated.about, "Updated bio")
            XCTAssertEqual(updated.linkedPeers, [])
            XCTAssertNil(updated.adminsCount)
            XCTAssertNil(updated.kickedCount)
            XCTAssertNil(updated.pendingRequests)
            XCTAssertEqual(try notification(for: linkedCommunity.id, in: account).muteState, .muted(until: 9300))

            XCTAssertTrue(try first(full(linkedCommunity.id, in: account)))
            let reset = try cache(CachedCommunityData.self, for: linkedCommunity.id, in: account)
            XCTAssertNil(reset.about)
            XCTAssertEqual(reset.linkedPeers, [])
            let fullRequests: [Data] = Array(repeating: wireWords(0x08736a09) + inputChannel(41, 1041), count: 3)
            let participantRequests: [Data] = []
            XCTAssertEqual(engine.payloads("channels.getFullChannel"), fullRequests)
            XCTAssertEqual(engine.payloads("channels.getParticipant"), participantRequests)
        }
    }
}
