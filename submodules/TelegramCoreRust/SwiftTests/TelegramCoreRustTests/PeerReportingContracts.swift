import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func reportingText(_ value: String) -> Data {
    let bytes = Data(value.utf8)
    precondition(bytes.count < 254)
    return Data([UInt8(bytes.count)]) + bytes + Data(repeating: 0, count: (4 - (bytes.count + 1) % 4) % 4)
}

private func reportingUser(_ id: Int64) -> Data {
    wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
}

private func reportingChannel(_ id: Int64) -> Data {
    wireWords(0x27bcbbfc) + wireLong(id) + wireLong(id + 2000)
}

private let reportingTrue = wireWords(0x997275b5)
private let reportingFalse = wireWords(0xbc799737)

final class PeerReportingContracts: OfflineAccountCase {
    func testReportReasonsAndPhotoUseExactWireAndLeavePeerStatusAlone() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let target = PeerId(31)
            try seedUsers([31], in: account)
            let status = PeerStatusSettings(flags: [.canReport, .canBlock], requestChatTitle: "Retained")
            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(status), for: target, account: account)

            let cases: [(ReportReason, UInt32)] = [
                (.spam, 0x58dbcab8), (.fake, 0xf5ddd6e7), (.violence, 0x1e22c78d), (.porno, 0x2e59d922),
                (.childAbuse, 0xadf44ee3), (.copyright, 0x9b89f93a), (.irrelevantLocation, 0xdbd4feed),
                (.illegalDrugs, 0xa8eb2be), (.personalDetails, 0x9ec7863d), (.custom, 0xc1e4a2b1)
            ]
            engine.enqueue("account.reportPeer", [.value(reportingTrue), .value(reportingFalse), .error("INVALID")]
                + Array(repeating: .value(reportingTrue), count: 7))
            engine.enqueue("account.reportProfilePhoto", [.value(reportingFalse), .error("INVALID")])
            let text = "Review ☃️"
            for (reason, _) in cases {
                XCTAssertTrue(try terminal(peers.reportPeer(peerId: target, reason: reason, message: text)))
            }
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: PeerId(999), reason: .spam, message: "")))
            XCTAssertTrue(try terminal(peers.reportPeerPhoto(peerId: target, reason: .fake, message: "")))
            XCTAssertTrue(try terminal(peers.reportPeerPhoto(peerId: target, reason: .personalDetails, message: text)))
            XCTAssertTrue(try terminal(peers.reportPeerPhoto(peerId: PeerId(999), reason: .fake, message: "")))
            XCTAssertEqual(try reportStatus(target, account: account), status)

            let expectedReports: [Data] = cases.map { wireWords(0xc5ba3d86) + reportingUser(31) + wireWords($0.1) + reportingText(text) }
            let photoPrefix = wireWords(0xfa8cc6f5) + reportingUser(31) + wireWords(0x1cd7bf0d)
            let expectedPhotos: [Data] = [photoPrefix + wireWords(0xf5ddd6e7) + reportingText(""),
                                          photoPrefix + wireWords(0x9ec7863d) + reportingText(text)]
            XCTAssertEqual(engine.payloads("account.reportPeer"), expectedReports)
            XCTAssertEqual(engine.payloads("account.reportProfilePhoto"), expectedPhotos)
        }
    }

    func testSpamReportingClearsFlagsOnBothBooleanRepliesAndPreservesOtherFields() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let user = PeerId(41)
            let group = reportGroup(42)
            let channel = reportChannel(43)
            let secret = reportSecret(44, user: 41)
            try storePeers([fixtureUser(41), group, channel, secret], account: account)
            let initial = PeerStatusSettings(flags: [.spam, .canReport, .canBlock], requestChatTitle: "Keep", botInviterId: PeerId(45))
            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(initial), for: user, account: account)
            try storeCache(CachedGroupData().withUpdatedPeerStatusSettings(initial), for: group.id, account: account)
            try storeCache(CachedChannelData(), for: channel.id, account: account)
            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(initial), for: secret.id, account: account)
            engine.enqueue("messages.reportSpam", [.error("INVALID"), .value(reportingFalse), .value(reportingTrue), .value(reportingTrue)])
            engine.enqueue("messages.reportEncryptedSpam", [.error("INVALID"), .value(reportingFalse)])

            XCTAssertTrue(try terminal(peers.reportPeer(peerId: user)))
            XCTAssertEqual(try reportStatus(user, account: account), initial)
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: user)))
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: group.id)))
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: channel.id)))
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: secret.id)))
            XCTAssertEqual(try reportStatus(secret.id, account: account), initial)
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: secret.id)))
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: PeerId(999))))
            let cleared = PeerStatusSettings(flags: [], requestChatTitle: "Keep", botInviterId: PeerId(45))
            for id in [user, group.id, secret.id] {
                XCTAssertEqual(try reportStatus(id, account: account), cleared)
            }
            XCTAssertEqual(try reportStatus(channel.id, account: account), PeerStatusSettings())

            let expectedReports: [Data] = [reportingUser(41), reportingUser(41), wireWords(0x35a95cb9) + wireLong(42), reportingChannel(43)]
                .map { wireWords(0xcf1592db) + $0 }
            let expectedSecret: [Data] = Array(repeating: wireWords(0x4b0c8c0f, 0xf141b5e1, 44) + wireLong(4044), count: 2)
            XCTAssertEqual(engine.payloads("messages.reportSpam"), expectedReports)
            XCTAssertEqual(engine.payloads("messages.reportEncryptedSpam"), expectedSecret)
        }
    }

    func testBotInvitationReportRequiresInviterAndOnlyConsumesReportFlagOnAcceptance() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let bot = reportUser(51, accessHash: .personal(1051), bot: true)
            let unavailable = reportUser(52, accessHash: nil, bot: true)
            let regular = fixtureUser(53)
            try storePeers([bot, unavailable, regular], account: account)
            let initial = PeerStatusSettings(flags: [.canReport, .canBlock], requestChatTitle: "Retained", botInviterId: PeerId(57))
            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(initial), for: regular.id, account: account)
            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(initial), for: unavailable.id, account: account)
            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(.init(flags: [.canReport])), for: bot.id, account: account)
            XCTAssertFalse(try first(peers.reportBotInvitationSpam(botPeerId: bot.id)))
            XCTAssertFalse(try first(peers.reportBotInvitationSpam(botPeerId: unavailable.id)))
            XCTAssertFalse(try first(peers.reportBotInvitationSpam(botPeerId: regular.id)))
            XCTAssertFalse(try first(peers.reportBotInvitationSpam(botPeerId: PeerId(999))))
            let empty: [Data] = []
            XCTAssertEqual(engine.payloads("messages.reportSpam"), empty)

            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(initial), for: bot.id, account: account)
            engine.enqueue("messages.reportSpam", [.value(reportingFalse), .error("INVALID"), .value(reportingTrue)])
            XCTAssertFalse(try first(peers.reportBotInvitationSpam(botPeerId: bot.id)))
            XCTAssertEqual(try reportStatus(bot.id, account: account), initial)
            XCTAssertFalse(try first(peers.reportBotInvitationSpam(botPeerId: bot.id)))
            XCTAssertEqual(try reportStatus(bot.id, account: account), initial)
            XCTAssertTrue(try first(peers.reportBotInvitationSpam(botPeerId: bot.id)))
            XCTAssertFalse(try first(peers.reportBotInvitationSpam(botPeerId: bot.id)))
            XCTAssertEqual(try reportStatus(bot.id, account: account), PeerStatusSettings(flags: [.canBlock], requestChatTitle: "Retained", botInviterId: PeerId(57)))
            let expected: [Data] = Array(repeating: wireWords(0xcf1592db) + reportingUser(51), count: 3)
            XCTAssertEqual(engine.payloads("messages.reportSpam"), expected)
        }
    }

    func testDismissOptionsKeepsUserSpamMarkAndNotSpamUnarchivesEvenOnRPCError() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let user = PeerId(61)
            let group = reportGroup(62)
            let channel = reportChannel(63)
            let secret = reportSecret(64, user: 61)
            let missing = PeerId(999)
            try storePeers([fixtureUser(61), group, channel, secret], account: account)
            let initial = PeerStatusSettings(flags: [.spam, .autoArchived, .canReport, .canBlock], requestChatTitle: "Keep")
            let other = PeerStatusSettings(flags: [], requestChatTitle: "Keep")
            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(initial), for: user, account: account)
            try storeCache(CachedGroupData().withUpdatedPeerStatusSettings(initial), for: group.id, account: account)
            try storeCache(CachedChannelData().withUpdatedPeerStatusSettings(initial), for: channel.id, account: account)
            try storeCache(CachedSecretChatData(peerStatusSettings: initial), for: secret.id, account: account)
            engine.enqueue("messages.hidePeerSettingsBar", [.error("INVALID"), .value(reportingFalse), .value(reportingTrue)])
            for id in [user, group.id, channel.id, secret.id, missing] {
                XCTAssertTrue(try terminal(peers.dismissPeerStatusOptions(peerId: id)))
            }
            XCTAssertEqual(try reportStatus(user, account: account), PeerStatusSettings(flags: [.spam], requestChatTitle: "Keep"))
            for id in [group.id, channel.id, secret.id] {
                XCTAssertEqual(try reportStatus(id, account: account), other)
            }

            try storeCache(CachedUserData().withUpdatedPeerStatusSettings(initial), for: user, account: account)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerChatListInclusion(user, inclusion: .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: 2, minTimestamp: 300))
                transaction.updateCurrentPeerNotificationSettings([user: TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: Int32.max))])
            })
            engine.enqueue("messages.reportNotSpam", [.error("OFFLINE")])
            for id in [channel.id, missing, user] {
                XCTAssertTrue(try terminal(peers.reportPeerNotSpam(peerId: id)))
            }
            XCTAssertEqual(try first(account.postbox.transaction { $0.getPeerChatListInclusion(user) }), .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 300))
            XCTAssertEqual(try effectiveSettings(user, account: account), .defaultSettings)
            XCTAssertEqual(try reportStatus(user, account: account), PeerStatusSettings(flags: [.canReport, .canBlock], requestChatTitle: "Keep"))
            let hides: [Data] = [reportingUser(61), wireWords(0x35a95cb9) + wireLong(62), reportingChannel(63)].map { wireWords(0x4facb138) + $0 }
            let notSpam: [Data] = [wireWords(0xcbc097bb) + reportingUser(61)]
            let ignored: [Data] = []
            XCTAssertEqual(engine.payloads("messages.hidePeerSettingsBar"), hides)
            XCTAssertEqual(engine.payloads("messages.reportNotSpam"), notSpam)
            XCTAssertEqual(engine.payloads("users.getFullUser"), ignored)
        }
    }

    func testReactionReportsUseSourceMessageAndRepliesRespectCloudNamespace() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let chat = PeerId(71)
            let author = reportUser(72, accessHash: nil)
            try storePeers([fixtureUser(71), author], account: account)
            let message = MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: 99)
            let local = MessageId(peerId: chat, namespace: Namespaces.Message.Local, id: 99)
            let missing = MessageId(peerId: PeerId(999), namespace: Namespaces.Message.Cloud, id: 99)
            let fromMessage = wireWords(0xa87b0a1c) + reportingUser(71) + wireWords(99) + wireLong(72)
            engine.enqueue("messages.reportReaction", [.error("INVALID"), .value(reportingTrue)])
            engine.enqueue("account.reportPeer", [.value(reportingTrue)])
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: author.id, reason: .custom, message: "", sourceMessageId: message)))
            XCTAssertTrue(try terminal(peers.reportPeer(peerId: author.id, reason: .custom, message: "")))
            XCTAssertTrue(try terminal(peers.reportPeerReaction(authorId: author.id, messageId: message)))
            XCTAssertTrue(try terminal(peers.reportPeerReaction(authorId: chat, messageId: message)))
            XCTAssertTrue(try terminal(peers.reportPeerReaction(authorId: author.id, messageId: missing)))
            XCTAssertTrue(try terminal(peers.reportPeerReaction(authorId: PeerId(999), messageId: message)))
            XCTAssertTrue(try terminal(peers.reportPeerMessages(messageIds: [message], reason: .spam, message: "")))
            XCTAssertTrue(try terminal(peers.reportPeerStory(peerId: chat, storyId: 7, reason: .spam, message: "")))

            let updates = wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(0, 0)
            engine.enqueue("contacts.blockFromReplies", [.value(updates), .error("INVALID"), .value(updates), .value(updates)])
            XCTAssertTrue(try terminal(peers.reportRepliesMessage(messageId: local, deleteMessage: true, deleteHistory: true, reportSpam: true)))
            for (delete, history, spam) in [(true, false, false), (false, true, false), (false, false, true), (true, true, true)] {
                XCTAssertTrue(try terminal(peers.reportRepliesMessage(messageId: message, deleteMessage: delete, deleteHistory: history, reportSpam: spam)))
            }
            let reports: [Data] = [wireWords(0xc5ba3d86) + fromMessage + wireWords(0xc1e4a2b1) + reportingText("")]
            let reactions: [Data] = [fromMessage, reportingUser(71)].map { wireWords(0x3f64c076) + reportingUser(71) + wireWords(99) + $0 }
            let replies: [Data] = [1, 2, 4, 7].map { wireWords(0x29a8962c, $0, 99) }
            let empty: [Data] = []
            XCTAssertEqual(engine.payloads("account.reportPeer"), reports)
            XCTAssertEqual(engine.payloads("messages.reportReaction"), reactions)
            XCTAssertEqual(engine.payloads("contacts.blockFromReplies"), replies)
            XCTAssertEqual(engine.payloads("messages.report"), empty)
            XCTAssertEqual(engine.payloads("stories.report"), empty)
        }
    }

    func testPeerMuteUsesGlobalFallbackAndExplicitIntervalsAndPreservesOtherSettings() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let user = PeerId(81)
            let other = PeerId(82)
            let missing = PeerId(999)
            try seedUsers([81, 82], in: account)

            let stories = PeerStoryNotificationSettings(mute: .unmuted, hideSender: .hide, sound: .none)
            let inherited = TelegramPeerNotificationSettings(muteState: .default, messageSound: .cloud(fileId: 704), displayPreviews: .hide, storySettings: stories)
            _ = try first(account.postbox.transaction { $0.updateCurrentPeerNotificationSettings([user: inherited]) })
            try setGlobalNotificationSettings(account: account, messagesEnabled: false, storiesMuted: .default)
            XCTAssertTrue(try terminal(peers.togglePeerMuted(peerId: user, threadId: nil)))
            XCTAssertEqual(try pendingSettings(user, account: account)?.muteState, .unmuted)
            XCTAssertTrue(try terminal(peers.togglePeerMuted(peerId: user, threadId: nil)))
            XCTAssertEqual(try pendingSettings(user, account: account)?.muteState, .muted(until: Int32.max))
            XCTAssertTrue(try terminal(peers.togglePeerMuted(peerId: user, threadId: nil)))
            XCTAssertEqual(try pendingSettings(user, account: account)?.muteState, .unmuted)

            XCTAssertTrue(try terminal(peers.updatePeerMuteSetting(peerId: user, threadId: nil, muteInterval: nil)))
            XCTAssertEqual(try pendingSettings(user, account: account), inherited)
            try setGlobalNotificationSettings(account: account, messagesEnabled: true, storiesMuted: .default)
            XCTAssertTrue(try terminal(peers.togglePeerMuted(peerId: user, threadId: nil)))
            XCTAssertEqual(try pendingSettings(user, account: account)?.muteState, .muted(until: Int32.max))

            let lower = Int32(Date().timeIntervalSince1970) + 180
            XCTAssertTrue(try terminal(peers.updatePeerMuteSetting(peerId: user, threadId: nil, muteInterval: 180)))
            let upper = Int32(Date().timeIntervalSince1970) + 180
            let finite = try XCTUnwrap(pendingSettings(user, account: account))
            guard case let .muted(until) = finite.muteState else { return XCTFail("Expected a finite mute") }
            XCTAssertTrue((lower ... upper).contains(until))
            XCTAssertEqual(finite.messageSound, .cloud(fileId: 704))
            XCTAssertEqual(finite.displayPreviews, .hide)
            XCTAssertEqual(finite.storySettings, stories)

            XCTAssertTrue(try terminal(peers.updatePeerMuteSetting(peerId: user, threadId: nil, muteInterval: 0)))
            XCTAssertEqual(try pendingSettings(user, account: account)?.muteState, .unmuted)
            XCTAssertTrue(try terminal(peers.updateMultiplePeerMuteSettings(peerIds: [user, other, missing], muted: true)))
            XCTAssertEqual(try pendingSettings(other, account: account)?.muteState, .muted(until: Int32.max))
            XCTAssertTrue(try terminal(peers.updateMultiplePeerMuteSettings(peerIds: [user, other], muted: false)))
            for id in [user, other] {
                XCTAssertEqual(try pendingSettings(id, account: account)?.muteState, .default)
            }
            XCTAssertTrue(try terminal(peers.togglePeerMuted(peerId: missing, threadId: nil)))
            XCTAssertNil(try pendingSettings(missing, account: account))
            let empty: [Data] = []
            XCTAssertEqual(engine.payloads("account.updateNotifySettings"), empty)
        }
    }

    func testStoryDefaultsUseOnlyFirstFiveRecentPeersAndExplicitSettingsOverrideThem() throws {
        try withAccount { account, _ in
            let peers = TelegramEngine(account: account).peers
            let user = fixtureUser(91)
            let outsider = fixtureUser(92)
            try storePeers([user, outsider], account: account)
            let top = [PeerId(1), PeerId(2), PeerId(3), PeerId(4), user.id, outsider.id]
            var global = GlobalNotificationSettingsSet.defaultSettings
            XCTAssertFalse(resolvedAreStoriesMuted(globalSettings: global, peer: .user(user), peerSettings: nil, topSearchPeers: top))
            XCTAssertTrue(resolvedAreStoriesMuted(globalSettings: global, peer: .user(outsider), peerSettings: .defaultSettings, topSearchPeers: top))
            global.privateChats.storySettings.mute = .muted
            XCTAssertTrue(resolvedAreStoriesMuted(globalSettings: global, peer: .user(user), peerSettings: nil, topSearchPeers: top))
            let explicit = TelegramPeerNotificationSettings.defaultSettings.withUpdatedStorySettings(.init(mute: .unmuted, hideSender: .hide, sound: .none))
            XCTAssertFalse(resolvedAreStoriesMuted(globalSettings: global, peer: .user(outsider), peerSettings: explicit, topSearchPeers: top))
            global.privateChats.storySettings.mute = .unmuted
            XCTAssertFalse(resolvedAreStoriesMuted(globalSettings: global, peer: .user(outsider), peerSettings: nil, topSearchPeers: []))
            let muted = explicit.withUpdatedStorySettings(.init(mute: .muted, hideSender: .hide, sound: .none))
            XCTAssertTrue(resolvedAreStoriesMuted(globalSettings: global, peer: .user(user), peerSettings: muted, topSearchPeers: top))

            let recent = try XCTUnwrap(CodableEntry(CachedRecentPeers(enabled: true, ids: top)))
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: cachedRecentPeersEntryId(), entry: recent) })
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: user.id)))
            XCTAssertEqual(try pendingSettings(user.id, account: account)?.storySettings.mute, .muted)
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: outsider.id)))
            XCTAssertEqual(try pendingSettings(outsider.id, account: account)?.storySettings.mute, .unmuted)
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: outsider.id)))
            XCTAssertEqual(try pendingSettings(outsider.id, account: account)?.storySettings.mute, .muted)
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: user.id)))
            XCTAssertEqual(try pendingSettings(user.id, account: account)?.storySettings.mute, .unmuted)

            XCTAssertTrue(try terminal(peers.removeCustomStoryNotificationSettings(peerIds: [user.id])))
            let disabled = try XCTUnwrap(CodableEntry(CachedRecentPeers(enabled: false, ids: top)))
            _ = try first(account.postbox.transaction { $0.putItemCacheEntry(id: cachedRecentPeersEntryId(), entry: disabled) })
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: user.id)))
            XCTAssertEqual(try pendingSettings(user.id, account: account)?.storySettings.mute, .unmuted)
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: PeerId(999))))
            XCTAssertNil(try pendingSettings(PeerId(999), account: account))
        }
    }

    func testPeerNotificationPushPersistsCombinedSettingsAndClearsMatchingPendingOnError() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let user = PeerId(101)
            try seedUsers([101], in: account)
            XCTAssertTrue(try terminal(peers.updatePeerMuteSetting(peerId: user, threadId: nil, muteInterval: Int32.max)))
            XCTAssertTrue(try terminal(peers.updatePeerDisplayPreviewsSetting(peerId: user, threadId: nil, displayPreviews: .show)))
            XCTAssertTrue(try terminal(peers.updatePeerNotificationSoundInteractive(peerId: user, threadId: nil, sound: .cloud(fileId: 9_007_199_254_740_993))))
            XCTAssertTrue(try terminal(peers.updatePeerStoriesMutedSetting(peerId: user, mute: .unmuted)))
            XCTAssertTrue(try terminal(peers.updatePeerStoriesHideSenderSetting(peerId: user, hideSender: .hide)))
            XCTAssertTrue(try terminal(peers.updatePeerStorySoundInteractive(peerId: user, sound: .none)))
            let settings = try XCTUnwrap(pendingSettings(user, account: account))
            XCTAssertEqual(settings, TelegramPeerNotificationSettings(
                muteState: .muted(until: Int32.max), messageSound: .cloud(fileId: 9_007_199_254_740_993), displayPreviews: .show,
                storySettings: .init(mute: .unmuted, hideSender: .hide, sound: .none)
            ))
            engine.enqueue("account.updateNotifySettings", [.error("INVALID"), .value(reportingTrue)])
            XCTAssertTrue(try terminal(pushPeerNotificationSettings(postbox: account.postbox, network: account.network, peerId: user, threadId: nil, settings: settings)))
            XCTAssertNil(try pendingSettings(user, account: account))
            XCTAssertEqual(try effectiveSettings(user, account: account), settings)

            XCTAssertTrue(try terminal(peers.removeCustomNotificationSettings(peerIds: [user])))
            XCTAssertEqual(try pendingSettings(user, account: account), TelegramPeerNotificationSettings(
                muteState: .default, messageSound: .default, displayPreviews: .default, storySettings: settings.storySettings
            ))
            XCTAssertTrue(try terminal(peers.removeCustomStoryNotificationSettings(peerIds: [user])))
            let reset = try XCTUnwrap(pendingSettings(user, account: account))
            XCTAssertEqual(reset, TelegramPeerNotificationSettings(muteState: .default, messageSound: .default, displayPreviews: .default, storySettings: .default))
            XCTAssertTrue(try terminal(pushPeerNotificationSettings(postbox: account.postbox, network: account.network, peerId: user, threadId: nil, settings: reset)))
            XCTAssertNil(try pendingSettings(user, account: account))
            XCTAssertEqual(try effectiveSettings(user, account: account), reset)

            let prefix = wireWords(0x84be5b93, 0xb8bc5b0c) + reportingUser(101)
            let expected: [Data] = [
                prefix + wireWords(0xcacb6ae2, 0x1cd, 0x997275b5, 0x7fffffff, 0xff6c8049)
                    + wireLong(9_007_199_254_740_993) + wireWords(0xbc799737, 0x997275b5, 0x6f0c34df),
                prefix + wireWords(0xcacb6ae2, 0x108, 0x97e8bebe, 0x97e8bebe)
            ]
            XCTAssertEqual(engine.payloads("account.updateNotifySettings").map { Array($0) }, expected.map { Array($0) })
        }
    }

    func testSecretNotificationTogglesTargetAssociatedPeerButExplicitEditsStageOnSecret() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let user = PeerId(111)
            let secret = reportSecret(112, user: 111)
            try storePeers([fixtureUser(111), secret], account: account)
            let base = TelegramPeerNotificationSettings(
                muteState: .muted(until: Int32.max), messageSound: .cloud(fileId: 725), displayPreviews: .show,
                storySettings: .init(mute: .muted, hideSender: .show, sound: .none)
            )
            _ = try first(account.postbox.transaction { $0.updateCurrentPeerNotificationSettings([user: base]) })
            XCTAssertTrue(try terminal(peers.togglePeerMuted(peerId: secret.id, threadId: nil)))
            XCTAssertEqual(try pendingSettings(user, account: account), base.withUpdatedMuteState(.unmuted))
            XCTAssertTrue(try terminal(peers.togglePeerStoriesMuted(peerId: secret.id)))
            let direct = try XCTUnwrap(pendingSettings(user, account: account))
            XCTAssertEqual(direct.storySettings, .init(mute: .unmuted, hideSender: .show, sound: .none))
            XCTAssertNil(try pendingSettings(secret.id, account: account))

            XCTAssertTrue(try terminal(peers.updatePeerDisplayPreviewsSetting(peerId: secret.id, threadId: nil, displayPreviews: .hide)))
            XCTAssertEqual(try pendingSettings(secret.id, account: account), direct.withUpdatedDisplayPreviews(.hide))
            XCTAssertTrue(try terminal(peers.updatePeerNotificationSoundInteractive(peerId: secret.id, threadId: nil, sound: .none)))
            XCTAssertEqual(try pendingSettings(secret.id, account: account), direct.withUpdatedMessageSound(.none))
            XCTAssertTrue(try terminal(peers.updatePeerMuteSetting(peerId: secret.id, threadId: nil, muteInterval: Int32.max)))
            XCTAssertEqual(try pendingSettings(secret.id, account: account), direct.withUpdatedMuteState(.muted(until: Int32.max)))
            XCTAssertTrue(try terminal(peers.updatePeerStoriesMutedSetting(peerId: secret.id, mute: .muted)))
            XCTAssertEqual(try pendingSettings(secret.id, account: account)?.storySettings, .init(mute: .muted, hideSender: .show, sound: .none))
            XCTAssertTrue(try terminal(peers.updatePeerStoriesHideSenderSetting(peerId: secret.id, hideSender: .hide)))
            XCTAssertEqual(try pendingSettings(secret.id, account: account)?.storySettings, .init(mute: .unmuted, hideSender: .hide, sound: .none))
            XCTAssertTrue(try terminal(peers.updatePeerStorySoundInteractive(peerId: secret.id, sound: .cloud(fileId: 726))))
            let secretPending = try XCTUnwrap(pendingSettings(secret.id, account: account))
            XCTAssertEqual(secretPending.storySettings, .init(mute: .unmuted, hideSender: .show, sound: .cloud(fileId: 726)))
            XCTAssertEqual(try pendingSettings(user, account: account), direct)
            XCTAssertTrue(try terminal(pushPeerNotificationSettings(postbox: account.postbox, network: account.network, peerId: secret.id, threadId: nil, settings: secretPending)))
            XCTAssertNil(try pendingSettings(secret.id, account: account))
            XCTAssertEqual(try pendingSettings(user, account: account), direct)
            let empty: [Data] = []
            XCTAssertEqual(engine.payloads("account.updateNotifySettings"), empty)
        }
    }

    func testTopicNotificationEditsPersistAndSendEffectiveFlagsAndKeepPeerSettingsSeparate() throws {
        try withAccount { account, engine in
            let peers = TelegramEngine(account: account).peers
            let channel = reportChannel(121)
            let topic: Int64 = 771
            try storePeers([channel], account: account)
            let inherited = TelegramPeerNotificationSettings(muteState: .default, messageSound: .default, displayPreviews: .default, storySettings: .default)
            let thread = MessageHistoryThreadData(
                creationDate: 12, isOwnedByMe: true, author: account.peerId,
                info: .init(title: "Fixture topic", icon: 9, iconColor: 0x123456),
                incomingUnreadCount: 4, isMarkedUnread: true, maxIncomingReadId: 5, maxKnownMessageId: 9,
                maxOutgoingReadId: 8, isClosed: true, isHidden: false,
                notificationSettings: inherited, isMessageFeeRemoved: false
            )
            let entry = try XCTUnwrap(StoredMessageHistoryThreadInfo(thread))
            let opener = StoreMessage(
                id: MessageId(peerId: channel.id, namespace: Namespaces.Message.Cloud, id: Int32(topic)),
                customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: topic,
                timestamp: thread.creationDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                forwardInfo: nil, authorId: nil, text: "Fixture topic", attributes: [], media: []
            )
            _ = try first(account.postbox.transaction { transaction in
                _ = transaction.addMessages([opener], location: .UpperHistoryBlock)
                transaction.setMessageHistoryThreadInfo(peerId: channel.id, threadId: topic, info: entry)
                transaction.updateCurrentPeerNotificationSettings([channel.id: TelegramPeerNotificationSettings.defaultSettings])
            })
            XCTAssertEqual(try XCTUnwrap(topicSettings(channel.id, topic: topic, account: account)), thread)

            try awaitNotifyRequest(engine, reply: .value(reportingTrue), edit: peers.togglePeerMuted(peerId: channel.id, threadId: topic))
            XCTAssertEqual(try topicSettings(channel.id, topic: topic, account: account)?.notificationSettings.muteState, .muted(until: Int32.max))
            try awaitNotifyRequest(engine, reply: .value(reportingFalse), edit: peers.togglePeerMuted(peerId: channel.id, threadId: topic))
            XCTAssertEqual(try topicSettings(channel.id, topic: topic, account: account)?.notificationSettings.muteState, .unmuted)
            try awaitNotifyRequest(engine, reply: .error("INVALID"), edit: peers.updatePeerMuteSetting(peerId: channel.id, threadId: topic, muteInterval: nil))
            XCTAssertEqual(try topicSettings(channel.id, topic: topic, account: account)?.notificationSettings.muteState, .default)
            try awaitNotifyRequest(engine, reply: .value(reportingTrue), edit: peers.updatePeerDisplayPreviewsSetting(peerId: channel.id, threadId: topic, displayPreviews: .hide))
            try awaitNotifyRequest(engine, reply: .value(reportingTrue), edit: peers.updatePeerNotificationSoundInteractive(peerId: channel.id, threadId: topic, sound: .bundledModern(id: 3)))
            XCTAssertTrue(try terminal(peers.updatePeerMuteSetting(peerId: channel.id, threadId: 999, muteInterval: 0)))
            XCTAssertTrue(try terminal(peers.updatePeerDisplayPreviewsSetting(peerId: channel.id, threadId: 999, displayPreviews: .show)))
            XCTAssertTrue(try terminal(peers.togglePeerMuted(peerId: channel.id, threadId: 999)))
            XCTAssertTrue(try terminal(peers.updatePeerNotificationSoundInteractive(peerId: channel.id, threadId: 999, sound: .none)))
            XCTAssertNil(try topicSettings(channel.id, topic: 999, account: account))
            XCTAssertNil(try pendingSettings(channel.id, account: account))
            XCTAssertEqual(try effectiveSettings(channel.id, account: account), .defaultSettings)

            var changed = thread
            changed.notificationSettings = TelegramPeerNotificationSettings(muteState: .default, messageSound: .cloud(fileId: 5078299559046677211), displayPreviews: .hide, storySettings: .default)
            XCTAssertEqual(try topicSettings(channel.id, topic: topic, account: account), changed)
            let prefix = wireWords(0x84be5b93, 0x5c467992) + reportingChannel(121) + wireWords(771, 0xcacb6ae2)
            let expected: [Data] = [
                prefix + wireWords(0x10c, 0x7fffffff, 0x97e8bebe, 0x97e8bebe),
                prefix + wireWords(0x10c, 0, 0x97e8bebe, 0x97e8bebe),
                prefix + wireWords(0x108, 0x97e8bebe, 0x97e8bebe),
                prefix + wireWords(0x109, 0xbc799737, 0x97e8bebe, 0x97e8bebe),
                prefix + wireWords(0x109, 0xbc799737, 0xff6c8049) + wireLong(5078299559046677211) + wireWords(0x97e8bebe)
            ]
            XCTAssertEqual(engine.payloads("account.updateNotifySettings").map { Array($0) }, expected.map { Array($0) })
        }
    }

    private func reportUser(_ id: Int64, accessHash: TelegramPeerAccessHash?, bot: Bool = false) -> TelegramUser {
        TelegramUser(id: PeerId(id), accessHash: accessHash, firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [],
                     botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                     usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                     profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func reportSecret(_ id: Int64, user: Int64) -> TelegramSecretChat {
        TelegramSecretChat(id: namespacedPeer(Namespaces.Peer.SecretChat, id), creationDate: 1, regularPeerId: PeerId(user),
                           accessHash: id + 4000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }

    private func reportGroup(_ id: Int64) -> TelegramGroup {
        TelegramGroup(id: namespacedPeer(Namespaces.Peer.CloudGroup, id), title: "Group", photo: [], participantCount: 2,
                      role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    }

    private func reportChannel(_ id: Int64) -> TelegramChannel {
        TelegramChannel(id: namespacedPeer(Namespaces.Peer.CloudChannel, id), accessHash: .personal(id + 2000), title: "Forum",
                        username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])),
                        flags: [.isForum], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
                        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
                        linkedMonoforumId: nil, linkedCommunityId: nil)
    }

    private func namespacedPeer(_ namespace: PeerId.Namespace, _ id: Int64) -> PeerId {
        PeerId(namespace: namespace, id: ._internalFromInt64Value(id))
    }

    private func storePeers(_ peers: [Peer], account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
    }

    private func storeCache(_ cached: CachedPeerData, for id: PeerId, account: Account) throws {
        _ = try first(account.postbox.transaction { $0.updatePeerCachedData(peerIds: [id], update: { _, _ in cached }) })
    }

    private func reportStatus(_ id: PeerId, account: Account) throws -> PeerStatusSettings? {
        try first(account.postbox.transaction { transaction in
            switch transaction.getPeerCachedData(peerId: id) {
            case let data as CachedUserData: return data.peerStatusSettings
            case let data as CachedGroupData: return data.peerStatusSettings
            case let data as CachedChannelData: return data.peerStatusSettings
            case let data as CachedSecretChatData: return data.peerStatusSettings
            default: return nil
            }
        })
    }

    private func pendingSettings(_ id: PeerId, account: Account) throws -> TelegramPeerNotificationSettings? {
        try first(account.postbox.transaction { $0.getPendingPeerNotificationSettings(id) as? TelegramPeerNotificationSettings })
    }

    private func effectiveSettings(_ id: PeerId, account: Account) throws -> TelegramPeerNotificationSettings? {
        try first(account.postbox.transaction { $0.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings })
    }

    private func topicSettings(_ id: PeerId, topic: Int64, account: Account) throws -> MessageHistoryThreadData? {
        try first(account.postbox.transaction { $0.getMessageHistoryThreadInfo(peerId: id, threadId: topic)?.data.get(MessageHistoryThreadData.self) })
    }

    private func setGlobalNotificationSettings(account: Account, messagesEnabled: Bool, storiesMuted: PeerStoryNotificationSettings.Mute) throws {
        var set = GlobalNotificationSettingsSet.defaultSettings
        set.privateChats.enabled = messagesEnabled
        set.privateChats.storySettings.mute = storiesMuted
        let value = PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: nil, remote: set))
        _ = try first(account.postbox.transaction { $0.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: value) })
    }

    private func awaitNotifyRequest<T>(_ engine: ScriptedEngine, reply: ScriptedEngine.Reply, edit: Signal<T, NoError>,
                                       file: StaticString = #filePath, line: UInt = #line) throws {
        let request = expectation(description: "Topic notification RPC sent")
        engine.route("account.updateNotifySettings") { _ in
            request.fulfill()
            return reply
        }
        XCTAssertTrue(try terminal(edit, file: file, line: line), file: file, line: line)
        wait(for: [request], timeout: 5)
        engine.route("account.updateNotifySettings") { _ in .error("UNEXPECTED") }
    }
}
