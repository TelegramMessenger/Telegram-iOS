import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

final class PeerFacadeContracts: OfflineAccountCase {
    func testRecentSearchesMoveExistingPeersToFrontAndKeepTwentyEntries() throws {
        try withAccount { account, _ in
            let peers = TelegramEngine(account: account).peers
            try seedUsers(Array(1 ... 22), in: account)
            XCTAssertTrue(try first(peers.recentlySearchedPeers()).isEmpty)

            for id in 1 ... 22 {
                _ = try first(peers.addRecentlySearchedPeer(peerId: PeerId(Int64(id))))
            }
            XCTAssertEqual(try first(peers.recentlySearchedPeers()).map(\.peer.peerId), (3 ... 22).reversed().map { PeerId(Int64($0)) })

            _ = try first(peers.addRecentlySearchedPeer(peerId: PeerId(9)))
            _ = try first(peers.removeRecentlySearchedPeer(peerId: PeerId(22)))
            _ = try first(peers.removeRecentlySearchedPeer(peerId: PeerId(2)))
            let reordered = try first(peers.recentlySearchedPeers())
            XCTAssertEqual(reordered.map(\.peer.peerId), [9, 21, 20, 19, 18, 17, 16, 15, 14, 13, 12, 11, 10, 8, 7, 6, 5, 4, 3].map { PeerId(Int64($0)) })
            XCTAssertEqual((reordered.first?.peer.peer as? TelegramUser)?.firstName, "Fixture 9")

            _ = try first(peers.clearRecentlySearchedPeers())
            XCTAssertTrue(try first(peers.recentlySearchedPeers()).isEmpty)
        }
    }

    func testRecentSearchReplacesMigratedGroupAndRendersCachedPeerMetadata() throws {
        try withAccount { account, _ in
            let peers = TelegramEngine(account: account).peers
            let channel = fixtureChannel(31)
            let oldId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(35))
            let oldGroup = TelegramGroup(
                id: oldId, title: "Old group", photo: [], participantCount: 4, role: .member, membership: .Member,
                flags: [], defaultBannedRights: nil, migrationReference: .init(peerId: channel.id, accessHash: 1031),
                creationDate: 1, version: 0
            )
            let user = fixtureUser(33)
            try seed([channel, oldGroup, user], in: account)
            let presence = TelegramUserPresence(status: .present(until: 9900), lastActivity: 7200)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [channel.id]) { _, _ in
                    CachedChannelData().withUpdatedParticipantsSummary(.init(memberCount: 42, adminCount: 2, bannedCount: nil, kickedCount: nil))
                }
                transaction.updatePeerPresencesInternal(presences: [user.id: presence], merge: { _, new in new })
                transaction.updateCurrentPeerNotificationSettings([user.id: TelegramPeerNotificationSettings(
                    muteState: .unmuted, messageSound: .none, displayPreviews: .hide, storySettings: .default
                )])
            })
            _ = try first(peers.addRecentlySearchedPeer(peerId: user.id))
            _ = try first(peers.addRecentlySearchedPeer(peerId: oldId))

            let results = try first(peers.recentlySearchedPeers())
            XCTAssertEqual(results.map(\.peer.peerId), [channel.id, user.id])
            let migrated = try XCTUnwrap(results.first)
            XCTAssertEqual((migrated.peer.peer as? TelegramChannel)?.title, "Channel 31")
            XCTAssertEqual(migrated.subpeerSummary?.count, 42)
            XCTAssertNil(migrated.presence)
            let person = try XCTUnwrap(results.last)
            XCTAssertEqual(person.presence?.status, .present(until: 9900))
            XCTAssertEqual(person.presence?.lastActivity, 7200)
            XCTAssertEqual(person.notificationSettings?.displayPreviews, .hide)
            XCTAssertEqual(person.unreadCount, 0)
            XCTAssertNil(person.subpeerSummary)

            _ = try first(peers.removeRecentlySearchedPeer(peerId: channel.id))
            XCTAssertEqual(try first(peers.recentlySearchedPeers()).map(\.peer.peerId), [user.id])
        }
    }

    func testBatchAndIndividualMuteWritesKeepPerPeerNotificationFields() throws {
        try withAccount { account, _ in
            try seedUsers([41, 42, 43], in: account)
            let peers = TelegramEngine(account: account).peers
            let one = PeerId(41)
            let two = PeerId(42)
            let unrelated = PeerId(43)
            let missing = PeerId(44)
            _ = try first(peers.updatePeerDisplayPreviewsSetting(peerId: one, threadId: nil, displayPreviews: .hide))
            _ = try first(peers.updatePeerNotificationSoundInteractive(peerId: one, threadId: nil, sound: .cloud(fileId: 4455)))
            XCTAssertTrue(try terminal(peers.updateMultiplePeerMuteSettings(peerIds: [one, two, missing, one], muted: true)))

            let muted = try XCTUnwrap(pending(one, in: account))
            XCTAssertEqual(muted.muteState, .muted(until: Int32.max))
            XCTAssertEqual(muted.displayPreviews, .hide)
            XCTAssertEqual(muted.messageSound, .cloud(fileId: 4455))
            XCTAssertEqual(try pending(two, in: account)?.muteState, .muted(until: Int32.max))
            XCTAssertNil(try pending(unrelated, in: account))
            XCTAssertNil(try pending(missing, in: account))

            _ = try first(peers.togglePeerMuted(peerId: one, threadId: nil))
            XCTAssertEqual(try pending(one, in: account)?.muteState, .unmuted)
            _ = try first(peers.togglePeerMuted(peerId: one, threadId: nil))
            XCTAssertEqual(try pending(one, in: account)?.muteState, .muted(until: Int32.max))
            _ = try first(peers.updatePeerMuteSetting(peerId: one, threadId: nil, muteInterval: 0))
            XCTAssertEqual(try pending(one, in: account)?.muteState, .unmuted)

            XCTAssertTrue(try terminal(peers.updateMultiplePeerMuteSettings(peerIds: [one, two], muted: false)))
            XCTAssertEqual(try pending(one, in: account)?.muteState, .default)
            XCTAssertEqual(try pending(two, in: account)?.muteState, .default)
            XCTAssertEqual(try pending(one, in: account)?.displayPreviews, .hide)
            XCTAssertEqual(try pending(one, in: account)?.messageSound, .cloud(fileId: 4455))
        }
    }

    func testStorySettingsPersistAlongsideMessageSettings() throws {
        try withAccount { account, _ in
            try seedUsers([51, 52], in: account)
            let peers = TelegramEngine(account: account).peers
            let person = PeerId(51)
            _ = try first(peers.updatePeerMuteSetting(peerId: person, threadId: nil, muteInterval: Int32.max))
            _ = try first(peers.updatePeerStoriesMutedSetting(peerId: person, mute: .muted))
            _ = try first(peers.updatePeerStoriesHideSenderSetting(peerId: person, hideSender: .hide))
            _ = try first(peers.updatePeerStorySoundInteractive(peerId: person, sound: .cloud(fileId: 7788)))
            let beforeToggle = try XCTUnwrap(pending(person, in: account))
            XCTAssertEqual(beforeToggle.storySettings.mute, .muted)
            XCTAssertEqual(beforeToggle.storySettings.hideSender, .hide)
            XCTAssertEqual(beforeToggle.storySettings.sound, .cloud(fileId: 7788))
            XCTAssertEqual(beforeToggle.messageSound, .default)

            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: person)))
            let afterToggle = try XCTUnwrap(pending(person, in: account))
            XCTAssertEqual(afterToggle.storySettings.mute, .unmuted)
            XCTAssertEqual(afterToggle.storySettings.hideSender, .hide)
            XCTAssertEqual(afterToggle.storySettings.sound, .cloud(fileId: 7788))
            XCTAssertEqual(afterToggle.muteState, .muted(until: Int32.max))
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: person)))
            XCTAssertEqual(try pending(person, in: account)?.storySettings.mute, .muted)
            XCTAssertNil(try pending(PeerId(52), in: account))
        }
    }

    func testInteractiveValidationEmitsCheckingOnlyForWellFormedNames() throws {
        try withAccount { account, script in
            let peers = TelegramEngine(account: account).peers
            let invalid = peers.validateAddressNameInteractive(domain: .account, name: "a.bcd")
            XCTAssertEqual(try emissions(invalid), [.invalidFormat(.invalidCharacters)])
            XCTAssertEqual(script.payloads("account.checkUsername"), [])

            script.enqueue("account.checkUsername", [.error("USERNAME_PURCHASE_AVAILABLE"), .value(wireWords(0x997275b5))])
            let validation = peers.validateAddressNameInteractive(domain: .account, name: "Gamma9")
            XCTAssertEqual(try emissions(validation), [.checking, .availability(.purchaseAvailable)])
            XCTAssertEqual(try first(peers.addressNameAvailability(domain: .account, name: "Zeta")), .available)
            XCTAssertEqual(script.payloads("account.checkUsername"), [
                wireWords(0x2714d86c) + Data([6, 71, 97, 109, 109, 97, 57, 0]),
                wireWords(0x2714d86c) + Data([4, 90, 101, 116, 97, 0, 0, 0])
            ])
        }
    }

    func testChannelAntiSpamWrappersUseSelectedChannelAndMapReportResults() throws {
        try withAccount { account, script in
            let peers = TelegramEngine(account: account).peers
            let channel = fixtureChannel(61)
            let user = fixtureUser(62)
            try seed([channel, user], in: account)
            let message = MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: 17)

            script.enqueue("channels.reportAntiSpamFalsePositive", [
                .value(wireWords(0x997275b5)), .value(wireWords(0xbc799737)), .error("CHAT_ADMIN_REQUIRED")
            ])
            XCTAssertTrue(try first(peers.reportAntiSpamFalsePositive(peerId: channel.id, messageId: message)))
            XCTAssertFalse(try first(peers.reportAntiSpamFalsePositive(peerId: channel.id, messageId: message)))
            XCTAssertFalse(try first(peers.reportAntiSpamFalsePositive(peerId: channel.id, messageId: message)))
            XCTAssertEqual(try emissions(peers.reportAntiSpamFalsePositive(peerId: user.id, messageId: message)), [])
            let channelInput = wireWords(0xf35aec28) + wireLong(61) + wireLong(1061)
            XCTAssertEqual(script.payloads("channels.reportAntiSpamFalsePositive"), Array(repeating: wireWords(0xa850a693) + channelInput + wireWords(17), count: 3))

            script.enqueue("channels.toggleAntiSpam", [.value(emptyUpdates), .error("CHAT_ADMIN_REQUIRED")])
            XCTAssertEqual(try emissions(peers.toggleAntiSpamProtection(peerId: channel.id, enabled: true)).count, 1)
            XCTAssertEqual(try emissions(peers.toggleAntiSpamProtection(peerId: channel.id, enabled: false)).count, 0)
            XCTAssertEqual(try emissions(peers.toggleAntiSpamProtection(peerId: user.id, enabled: false)).count, 0)
            XCTAssertEqual(script.payloads("channels.toggleAntiSpam"), [
                wireWords(0x68f3e4eb) + channelInput + wireWords(0x997275b5),
                wireWords(0x68f3e4eb) + channelInput + wireWords(0xbc799737)
            ])
        }
    }

    func testAutoTranslationUsesChannelHashAndIgnoresUnsupportedPeer() throws {
        try withAccount { account, script in
            let peers = TelegramEngine(account: account).peers
            let channel = fixtureChannel(71)
            let user = fixtureUser(72)
            try seed([channel, user], in: account)

            script.enqueue("channels.toggleAutotranslation", [.value(emptyUpdates), .error("CHANNEL_PRIVATE")])
            XCTAssertTrue(try terminal(peers.toggleAutoTranslation(peerId: channel.id, enabled: true)))
            XCTAssertTrue(try terminal(peers.toggleAutoTranslation(peerId: channel.id, enabled: false)))
            XCTAssertTrue(try terminal(peers.toggleAutoTranslation(peerId: user.id, enabled: true)))
            let channelInput = wireWords(0xf35aec28) + wireLong(71) + wireLong(1071)
            XCTAssertEqual(script.payloads("channels.toggleAutotranslation"), [
                wireWords(0x167fc0a1) + channelInput + wireWords(0x997275b5),
                wireWords(0x167fc0a1) + channelInput + wireWords(0xbc799737)
            ])
        }
    }

    private var emptyUpdates: Data {
        wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
    }

    private func emissions<T>(_ signal: Signal<T, NoError>) throws -> [T] {
        let values = Atomic<[T]>(value: [])
        XCTAssertTrue(try terminal(signal |> beforeNext { value in _ = values.modify { $0 + [value] } }))
        return values.with { $0 }
    }

    private func seed(_ peers: [Peer], in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
    }

    private func pending(_ id: PeerId, in account: Account) throws -> TelegramPeerNotificationSettings? {
        try first(account.postbox.transaction { transaction in
            transaction.getPendingPeerNotificationSettings(id) as? TelegramPeerNotificationSettings
        })
    }

    private func fixtureChannel(_ id: Int64) -> TelegramChannel {
        TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
            accessHash: .personal(id + 1000), title: "Channel \(id)", username: nil, photo: [],
            creationDate: 1, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }
}
