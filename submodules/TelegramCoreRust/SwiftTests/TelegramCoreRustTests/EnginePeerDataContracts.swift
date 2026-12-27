import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore
import XCTest

final class EnginePeerDataContracts: OfflineAccountCase {
    private typealias P = TelegramEngine.EngineData.Item.Peer
    private typealias DataEngine = TelegramEngine.EngineData

    func testEngineResolvesMainAndRenderedPeersAcrossRealPostboxViews() throws {
        try withAccount { account, _ in
            let primary = channel(81)
            let monoforum = channel(82, flags: [.isMonoforum, .autoTranslateEnabled], linked: primary.id)
            let orphan = channel(83, flags: [.isMonoforum], linked: channelId(84))
            let secret = TelegramSecretChat(
                id: PeerId(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(6)),
                creationDate: 10, regularPeerId: PeerId(11), accessHash: 12, role: .participant,
                embeddedState: .terminated, messageAutoremoveTimeout: nil
            )
            let presence = TelegramUserPresence(status: .present(until: 9999), lastActivity: 123)
            let notifications = TelegramPeerNotificationSettings(
                muteState: .muted(until: Int32.max), messageSound: .none, displayPreviews: .hide, storySettings: .default
            )
            _ = try first(account.postbox.transaction { transaction in
                updatePeersCustom(transaction: transaction, peers: [self.fixtureUser(11), primary, monoforum, orphan, secret], update: { _, updated in updated })
                transaction.updatePeerPresencesInternal(presences: [PeerId(11): presence], merge: { _, updated in updated })
                transaction.updateCurrentPeerNotificationSettings([PeerId(11): notifications])
                transaction.replaceContactPeerIds([PeerId(11)])
            })
            let data = TelegramEngine(account: account).data
            let ids = [PeerId(11), secret.id, monoforum.id, orphan.id, PeerId(404)]
            XCTAssertEqual(try readMany(data, ids, P.Peer.init(id:)).map { $0?.id }, [PeerId(11), secret.id, monoforum.id, orphan.id, nil])
            XCTAssertEqual(try readMany(data, ids, P.MainPeer.init(id:)).map { $0?.id }, [PeerId(11), PeerId(11), monoforum.id, orphan.id, nil])
            let peers = try readMany(data, ids, P.RenderedPeer.init(id:))
            XCTAssertEqual(peers[0]?.peerId, PeerId(11))
            XCTAssertEqual(Set(try XCTUnwrap(peers[1]).peers.keys), [secret.id, PeerId(11)])
            XCTAssertEqual(Set(try XCTUnwrap(peers[2]).peers.keys), [monoforum.id, primary.id])
            XCTAssertEqual(peers[2]?.chatOrMonoforumMainPeer?.id, primary.id)
            XCTAssertNil(peers[3])
            XCTAssertNil(peers[4])
            let presences = try readMany(data, ids, P.Presence.init(id:))
            XCTAssertEqual(presences.map { $0?.lastActivity }, [123, 123, nil, nil, nil])
            XCTAssertEqual(presences[1]?.status, .present(until: 9999))
            let peerSettings = try readMany(data, [PeerId(11), PeerId(404)], P.NotificationSettings.init(id:))
            XCTAssertEqual(peerSettings.map(\.muteState), [.muted(until: Int32.max), .unmuted])
            XCTAssertEqual(peerSettings[0].messageSound, .none)
            XCTAssertEqual(peerSettings[0].displayPreviews, .hide)
            XCTAssertEqual(try readMany(data, [PeerId(11), monoforum.id, PeerId(404)], P.IsContact.init(id:)), [true, false, false])
            XCTAssertEqual(try readMany(data, ids, P.AutoTranslateEnabled.init(id:)), [false, false, true, false, false])
            let missingThread = try first(data.get(P.ThreadNotificationSettings(id: primary.id, threadId: 99)))
            XCTAssertEqual(missingThread.muteState, .unmuted)
            XCTAssertEqual(missingThread.displayPreviews, .default)
        }
    }

    func testChannelAndGroupCacheExposeCountsInvitationCallsAndDiscussionStates() throws {
        try withAccount { account, _ in
            let user = fixtureUser(11)
            let current = channel(81, price: .init(value: 21, nanos: 0))
            let noDiscussion = channel(82)
            let unknownDiscussion = channel(83)
            let legacy = group(61)
            let other = community(91)
            let call = CachedChannelData.ActiveCall(
                id: 9007, accessHash: -42, title: "On air", scheduleTimestamp: 140,
                subscribedToScheduled: true, isStream: false
            )
            let reactions = PeerReactionSettings(allowedReactions: .limited([.builtin("👍")]), maxReactionCount: 2, starsAllowed: false)
            let photo = image(27)
            let channelCache = CachedChannelData()
                .withUpdatedParticipantsSummary(.init(memberCount: 83, adminCount: 3, bannedCount: 2, kickedCount: 1))
                .withUpdatedMigrationReference(.init(maxMessageId: MessageId(peerId: legacy.id, namespace: Namespaces.Message.Cloud, id: 733)))
                .withUpdatedPhoto(photo)
                .withUpdatedAbout("Channel about")
                .withUpdatedChatTheme(.emoticon("🌙"))
                .withUpdatedWallpaper(.color(0x123456))
                .withUpdatedActiveCall(call)
                .withUpdatedCallJoinPeerId(user.id)
                .withUpdatedExportedInvitation(.publicJoinRequest)
                .withUpdatedStatsDatacenterId(4)
                .withUpdatedLinkedDiscussionPeerId(.known(legacy.id))
                .withUpdatedPeerStatusSettings(.init(flags: [.canReport], requestChatTitle: "Request"))
                .withUpdatedReactionSettings(.known(reactions))
                .withUpdatedSendPaidMessageStars(.init(value: 99, nanos: 0))
                .withUpdatedStarGiftsCount(7)
                .withUpdatedMainProfileTab(.posts)
            let groupCache = CachedGroupData()
                .withUpdatedParticipants(.init(participants: [
                    .creator(id: PeerId(17), rank: "Owner"),
                    .admin(id: PeerId(18), invitedBy: PeerId(17), invitedAt: 90, rank: nil),
                    .member(id: user.id, invitedBy: PeerId(18), invitedAt: 91, rank: "Member")
                ], version: 3))
                .withUpdatedAbout(nil)
                .withUpdatedChatTheme(.emoticon("☀️"))
                .withUpdatedActiveCall(call)
                .withUpdatedCallJoinPeerId(PeerId(17))
                .withUpdatedExportedInvitation(.publicJoinRequest)
                .withUpdatedReactionSettings(.known(.init(allowedReactions: .empty, maxReactionCount: nil, starsAllowed: nil)))
                .withUpdatedPeerStatusSettings(.init(flags: [.canBlock]))
            try seed(account, peers: [user, current, noDiscussion, unknownDiscussion, legacy, other], caches: [
                current.id: channelCache, legacy.id: groupCache, noDiscussion.id: CachedChannelData().withUpdatedLinkedDiscussionPeerId(.known(nil)),
                unknownDiscussion.id: CachedChannelData(), user.id: CachedUserData().withUpdatedAbout("User about").withUpdatedChatTheme(.emoticon("☁️"))
            ])
            let data = TelegramEngine(account: account).data
            let ids = [current.id, legacy.id, user.id, other.id, PeerId(404)]
            XCTAssertNotNil(try first(data.get(P.CachedData(id: current.id))))
            XCTAssertNil(try first(data.get(P.CachedData(id: PeerId(404)))))
            XCTAssertEqual(try readMany(data, ids, P.ParticipantCount.init(id:)), [83, 3, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.MigratedFromGroupId.init(id:)), [legacy.id, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.AboutText.init(id:)), [.known("Channel about"), .known(nil), .known("User about"), .unknown, .unknown])
            XCTAssertEqual(try readMany(data, ids, P.ChatTheme.init(id:)), [.emoticon("🌙"), .emoticon("☀️"), .emoticon("☁️"), nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.Wallpaper.init(id:)), [.color(0x123456), nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.Photo.init(id:)), [.known(photo), .known(nil), .unknown, .unknown, .unknown])
            XCTAssertEqual(try readMany(data, ids, P.ExportedInvitation.init(id:)), [.publicJoinRequest, .publicJoinRequest, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.StatsDatacenterId.init(id:)), [4, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.CallJoinAsPeerId.init(id:)), [user.id, PeerId(17), nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.SendPaidMessageStars.init(id:)), [.init(value: 21, nanos: 0), nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.SendMessageToChannelPrice.init(id:)), [.init(value: 21, nanos: 0), nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.StarGiftsCount.init(id:)), [7, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.ProfileMainTab.init(id:)), [.posts, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.AllowedReactions.init(id:)), [.known(.limited([.builtin("👍")])), .known(.empty), .unknown, .unknown, .unknown])
            XCTAssertEqual(try first(data.get(P.ReactionSettings(id: current.id))), .known(reactions))
            XCTAssertEqual(try first(data.get(P.ReactionSettings(id: legacy.id))).knownValue?.allowedReactions, .empty)
            XCTAssertEqual(try readMany(data, [current.id, noDiscussion.id, unknownDiscussion.id, legacy.id], P.LinkedDiscussionPeerId.init(id:)), [
                .known(legacy.id), .known(nil), .unknown, .unknown
            ])
            let statuses = try readMany(data, ids, P.StatusSettings.init(id:))
            XCTAssertEqual(statuses.map { $0?.flags.rawValue }, [2, 8, nil, nil, nil])
            XCTAssertEqual(statuses[0]?.requestChatTitle, "Request")
            XCTAssertEqual(try readMany(data, ids, P.PeerSettings.init(id:)).map { $0?.flags.rawValue }, [2, 8, nil, nil, nil])
            let calls = try readMany(data, ids, P.GroupCallDescription.init(id:))
            XCTAssertEqual(calls.map { $0?.id }, [9007, 9007, nil, nil, nil])
            XCTAssertEqual(calls[0]?.accessHash, -42)
            XCTAssertEqual(calls[1]?.scheduleTimestamp, 140)
            XCTAssertEqual(calls[1]?.subscribedToScheduled, true)
            XCTAssertEqual(calls[1]?.isStream, false)
            XCTAssertEqual(try readMany(data, [legacy.id, current.id, PeerId(404)], P.LegacyGroupParticipants.init(id:)), [
                .known([.creator(id: PeerId(17), rank: "Owner"), .admin(id: PeerId(18), invitedBy: PeerId(17), invitedAt: 90, rank: nil),
                        .member(id: user.id, invitedBy: PeerId(18), invitedAt: 91, rank: "Member")]), .unknown, .unknown
            ])
        }
    }

    func testChannelAndUserCapabilityReadersRemainIndependentAcrossPeerKinds() throws {
        try withAccount { account, _ in
            let current = channel(81, flags: [.copyProtectionEnabled])
            let user = fixtureUser(11)
            let legacy = group(61, flags: [.copyProtectionEnabled])
            let other = community(91)
            let combo: CachedChannelFlags = [
                .canSetStickerSet, .canViewStats, .canViewRevenue, .canViewStarsRevenue, .starGiftsAvailable,
                .paidMediaAllowed, .canDeleteHistory, .antiSpamEnabled, .translationHidden, .adsRestricted
            ]
            let channelCache = CachedChannelData().withUpdatedFlags(combo)
                .withUpdatedStickerPack(pack(7, emoji: false)).withUpdatedEmojiPack(pack(8, emoji: true))
                .withUpdatedBoostsToUnrestrict(4).withUpdatedAppliedBoosts(3)
                .withUpdatedSlowModeTimeout(30).withUpdatedSlowModeValidUntilTimestamp(990)
            let userCache = CachedUserData().withUpdatedFlags([
                .canViewRevenue, .botCanManageEmojiStatus, .adsEnabled, .myCopyProtectionEnabled, .copyProtectionEnabled, .readDatesPrivate
            ])
            try seed(account, peers: [current, user, legacy, other], caches: [
                current.id: channelCache, user.id: userCache, legacy.id: CachedGroupData().withUpdatedFlags([.translationHidden])
            ])
            let data = TelegramEngine(account: account).data
            let ids = [current.id, user.id, legacy.id, other.id, PeerId(404)]
            let channelOnly: [Bool] = [true, false, false, false, false]
            XCTAssertEqual(try readMany(data, ids, P.CanSetStickerPack.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.CanViewStats.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.CanViewStarsRevenue.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.StarGiftsAvailable.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.PaidMediaAllowed.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.CanDeleteHistory.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.AntiSpamEnabled.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.AdsRestricted.init(id:)), channelOnly)
            XCTAssertEqual(try readMany(data, ids, P.CanViewRevenue.init(id:)), [true, true, false, false, false])
            XCTAssertEqual(try readMany(data, ids, P.TranslationHidden.init(id:)), [true, false, true, false, false])
            XCTAssertEqual(try readMany(data, ids, P.CanManageEmojiStatus.init(id:)), [false, true, false, false, false])
            XCTAssertEqual(try readMany(data, ids, P.AdsEnabled.init(id:)), [false, true, false, false, false])
            XCTAssertEqual(try readMany(data, ids, P.CopyProtectionEnabled.init(id:)), [true, true, true, false, false])
            XCTAssertEqual(try readMany(data, ids, P.MyCopyProtectionEnabled.init(id:)), [false, true, false, false, false])
            XCTAssertEqual(try readMany(data, ids, P.MessageReadStatsAreHidden.init(id:)), [false, true, false, false, false])
            XCTAssertEqual(try readMany(data, ids, P.StickerPack.init(id:)).map { $0?.id.id }, [7, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.EmojiPack.init(id:)).map { $0?.id.id }, [8, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.SlowmodeTimeout.init(id:)), [30, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.SlowmodeValidUntilTimeout.init(id:)), [990, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.BoostsToUnrestrict.init(id:)), [4, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.AppliedBoosts.init(id:)), [3, nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.CanAvoidGroupRestrictions.init(id:)), [false, true, true, true, true])
            try seed(account, peers: [], caches: [current.id: channelCache.withUpdatedAppliedBoosts(4)])
            XCTAssertTrue(try first(data.get(P.CanAvoidGroupRestrictions(id: current.id))))
        }
    }

    func testUserCacheDistinguishesAbsentAndKnownEmptyPhotosAndRestrictionStates() throws {
        try withAccount { account, _ in
            let user = fixtureUser(11)
            let unknown = fixtureUser(12)
            let empty = fixtureUser(13)
            let channel = channel(81)
            let photo = image(31)
            let fallback = image(32)
            let verified = PeerVerification(botId: PeerId(17), iconFileId: 55, description: "Approved", descriptionEntities: [])
            let userCache = CachedUserData().withUpdatedIsBlocked(true)
                .withUpdatedFlags([.isBlockedFromStories])
                .withUpdatedVideoCallsAvailable(true).withUpdatedCallsPrivate(true).withUpdatedVoiceMessagesAvailable(false)
                .withUpdatedCommonGroupCount(16)
                .withUpdatedPhoto(.known(photo)).withUpdatedPersonalPhoto(.known(nil)).withUpdatedFallbackPhoto(.known(fallback))
                .withUpdatedBirthday(TelegramBirthday(day: 31, month: 12, year: nil))
                .withUpdatedWallpaper(.color(0x654321))
                .withUpdatedSendPaidMessageStars(.init(value: 19, nanos: 125_000_000))
                .withUpdatedStarGiftsCount(4).withUpdatedMainProfileTab(.music)
                .withUpdatedVerification(verified)
                .withUpdatedDisallowedGifts([.limited, .premium])
                .withUpdatedPersonalChannel(TelegramPersonalChannel(peerId: channel.id, subscriberCount: 50, topMessageId: 13))
            try seed(account, peers: [user, unknown, empty, channel], caches: [
                user.id: userCache, empty.id: CachedUserData().withUpdatedPhoto(.known(nil)),
                channel.id: CachedChannelData().withUpdatedVerification(verified)
            ])
            let data = TelegramEngine(account: account).data
            let ids = [user.id, unknown.id, empty.id, channel.id]
            XCTAssertEqual(try readMany(data, ids, P.Photo.init(id:)), [.known(photo), .unknown, .known(nil), .known(nil)])
            XCTAssertEqual(try readMany(data, ids, P.PersonalPhoto.init(id:)), [.known(nil), .unknown, .unknown, .unknown])
            XCTAssertEqual(try readMany(data, ids, P.PublicPhoto.init(id:)), [.known(fallback), .unknown, .unknown, .unknown])
            XCTAssertEqual(try readMany(data, ids, P.Wallpaper.init(id:)), [.color(0x654321), nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.IsBlocked.init(id:)), [.known(true), .unknown, .known(false), .unknown])
            XCTAssertEqual(try readMany(data, ids, P.IsBlockedFromStories.init(id:)), [.known(true), .unknown, .known(false), .unknown])
            XCTAssertEqual(try readMany(data, [user.id, unknown.id, channel.id], P.AreVideoCallsAvailable.init(id:)), [true, false, false])
            XCTAssertEqual(try readMany(data, [user.id, unknown.id, channel.id], P.AreVoiceCallsAvailable.init(id:)), [false, true, true])
            XCTAssertEqual(try readMany(data, [user.id, unknown.id, channel.id], P.AreVoiceMessagesAvailable.init(id:)), [false, true, true])
            XCTAssertEqual(try readMany(data, ids, P.CommonGroupCount.init(id:)), [16, nil, 0, nil])
            XCTAssertEqual(try readMany(data, ids, P.SendPaidMessageStars.init(id:)), [.init(value: 19, nanos: 125_000_000), nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.SendMessageToChannelPrice.init(id:)), [nil, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.StarGiftsCount.init(id:)), [4, nil, nil, nil])
            XCTAssertEqual(try readMany(data, ids, P.ProfileMainTab.init(id:)), [.music, nil, nil, nil])
            let verification = try ids.map { id in try first(data.get(P.Verification(id: id))) }
            XCTAssertEqual(verification.map { $0?.iconFileId }, [55, nil, nil, 55])
            let disallowed = try ids.map { id in try first(data.get(P.DisallowedGifts(id: id))) }
            XCTAssertEqual(disallowed.map { $0?.rawValue }, [10, nil, nil, nil])
            let birthday = try XCTUnwrap(first(data.get(P.Birthday(id: user.id))))
            XCTAssertEqual(birthday.day, 31)
            XCTAssertEqual(birthday.month, 12)
            XCTAssertNil(birthday.year)
            guard case let .known(personal?) = try first(data.get(P.PersonalChannel(id: user.id))) else {
                return XCTFail("Expected the user's personal channel")
            }
            XCTAssertEqual(personal.peerId, channel.id)
            XCTAssertEqual(personal.subscriberCount, 50)
            XCTAssertEqual(personal.topMessageId, 13)
        }
    }

    func testPremiumMessageRequirementUsesTargetCacheAndCurrentAccountFlag() throws {
        try withAccount { account, _ in
            let owner = fixtureUser(1000)
            let unconfirmed = fixtureUser(11).withUpdatedFlags([.requirePremium])
            let confirmed = fixtureUser(12).withUpdatedFlags([.requirePremium])
            let cleared = fixtureUser(13).withUpdatedFlags([.requirePremium])
            let unflagged = fixtureUser(14)
            let channel = channel(81)
            try seed(account, peers: [owner, unconfirmed, confirmed, cleared, unflagged, channel], caches: [
                confirmed.id: CachedUserData().withUpdatedFlags([.premiumRequired]),
                cleared.id: CachedUserData(),
                unflagged.id: CachedUserData().withUpdatedFlags([.premiumRequired])
            ])
            let data = TelegramEngine(account: account).data
            let ids = [owner.id, unconfirmed.id, confirmed.id, cleared.id, unflagged.id, channel.id, PeerId(404)]
            XCTAssertEqual(try readMany(data, ids, P.IsPremiumRequiredForMessaging.init(id:)), [false, true, true, false, false, false, false])
            try seed(account, peers: [owner.withUpdatedFlags([.isPremium])], caches: [:])
            XCTAssertEqual(try readMany(data, ids, P.IsPremiumRequiredForMessaging.init(id:)), [false, false, false, false, false, false, false])
        }
    }

    func testBusinessAndBotReadersExposeSeededFieldsWithoutFillingOtherPeers() throws {
        try withAccount { account, _ in
            let user = fixtureUser(11)
            let other = fixtureUser(12)
            let recipients = TelegramBusinessRecipients(categories: [.newChats], additionalPeers: [PeerId(15)], excludePeers: [PeerId(16)], exclude: false)
            let bot = BotInfo(
                description: "Fixture bot", photo: nil, video: nil, commands: [.init(text: "open", description: "Open chat", isEphemeral: true)],
                menuButton: .webView(text: "Launch", url: "https://example.test/bot"), privacyPolicyUrl: "https://example.test/privacy",
                appSettings: .init(placeholderData: nil, backgroundColor: 32, backgroundDarkColor: nil, headerColor: 44, headerDarkColor: nil),
                verifierSettings: nil
            )
            let cache = CachedUserData()
                .withUpdatedBusinessHours(.init(timezoneId: "UTC", weeklyTimeIntervals: [.init(startMinute: 90, endMinute: 180)]))
                .withUpdatedBusinessLocation(.init(address: "North", coordinates: .init(latitude: 51.5, longitude: -0.125)))
                .withUpdatedGreetingMessage(.init(shortcutId: 14, recipients: recipients, inactivityDays: 5))
                .withUpdatedAwayMessage(.init(shortcutId: 15, recipients: recipients, schedule: .outsideWorkingHours, sendWhenOffline: true))
                .withUpdatedConnectedBot(.init(id: PeerId(99), recipients: recipients, rights: [.reply, .readMessages], device: "fixture"))
                .withUpdatedBusinessIntro(.init(title: "Welcome", text: "Business profile", stickerFile: nil))
                .withUpdatedPeerStatusSettings(.init(flags: [.canShareContact], managingBot: .init(id: PeerId(98), manageUrl: "https://example.test/manage", isPaused: true, canReply: false)))
                .withUpdatedBotInfo(bot)
                .withUpdatedBotGroupAdminRights(.init(rights: [.canPinMessages]))
                .withUpdatedBotChannelAdminRights(.init(rights: [.canEditMessages]))
                .withUpdatedStarRefProgram(.init(botId: PeerId(99), commissionPermille: 20, durationMonths: 4, endDate: nil, dailyRevenuePerUser: nil))
            try seed(account, peers: [user, other], caches: [user.id: cache])
            let data = TelegramEngine(account: account).data
            let ids = [user.id, other.id]
            let hours = try readMany(data, ids, P.BusinessHours.init(id:))
            XCTAssertEqual(hours[0]?.timezoneId, "UTC")
            XCTAssertEqual(hours[0]?.weeklyTimeIntervals.first?.endMinute, 180)
            XCTAssertNil(hours[1])
            let locations = try readMany(data, ids, P.BusinessLocation.init(id:))
            XCTAssertEqual(locations.map { $0?.address }, ["North", nil])
            XCTAssertEqual(locations[0]?.coordinates?.longitude, -0.125)
            XCTAssertEqual(try readMany(data, ids, P.BusinessGreetingMessage.init(id:)).map { $0?.inactivityDays }, [5, nil])
            XCTAssertEqual(try readMany(data, ids, P.BusinessAwayMessage.init(id:)).map { $0?.schedule }, [.outsideWorkingHours, nil])
            let connected = try readMany(data, ids, P.BusinessConnectedBot.init(id:))
            XCTAssertEqual(connected.map { $0?.id }, [PeerId(99), nil])
            XCTAssertEqual(connected[0]?.rights.rawValue, 3)
            XCTAssertEqual(try readMany(data, ids, P.ChatManagingBot.init(id:)).map { $0?.id }, [PeerId(98), nil])
            guard case let .known(intro?) = try first(data.get(P.BusinessIntro(id: user.id))) else { return XCTFail("Expected a business intro") }
            XCTAssertEqual(intro.title, "Welcome")
            XCTAssertEqual(intro.text, "Business profile")
            XCTAssertEqual(try first(data.get(P.BusinessIntro(id: other.id))), .unknown)
            XCTAssertEqual(try readMany(data, ids, P.BotMenu.init(id:)), [.webView(text: "Launch", url: "https://example.test/bot"), nil])
            XCTAssertEqual(try readMany(data, ids, P.BotAppSettings.init(id:)).map { $0?.headerColor }, [44, nil])
            XCTAssertEqual(try readMany(data, ids, P.BotCommands.init(id:)), [[.init(text: "open", description: "Open chat", isEphemeral: true)], nil])
            XCTAssertEqual(try readMany(data, ids, P.BotPrivacyPolicyUrl.init(id:)), ["https://example.test/privacy", nil])
            XCTAssertEqual(try readMany(data, ids, P.BotGroupAdminRights.init(id:)).map { $0?.rights.rawValue }, [128, nil])
            XCTAssertEqual(try readMany(data, ids, P.BotChannelAdminRights.init(id:)).map { $0?.rights.rawValue }, [4, nil])
            let programs = try ids.map { id in try first(data.get(P.StarRefProgram(id: id))) }
            XCTAssertEqual(programs.map { $0?.commissionPermille }, [20, nil])
        }
    }

    func testEnginePreferencesAndCacheReadersObserveWritesAndFallbacks() throws {
        try withAccount { account, _ in
            let peer = PeerId(11)
            let missing = PeerId(404)
            let data = TelegramEngine(account: account).data
            let globalItem = TelegramEngine.EngineData.Item.NotificationSettings.Global()
            let defaults = try first(data.get(globalItem))
            XCTAssertTrue(defaults.contactsJoined)
            XCTAssertTrue(defaults.privateChats.enabled)
            XCTAssertFalse(try first(data.get(P.DisplaySavedChatsAsTopics())))
            XCTAssertNil(try first(data.get(P.BotBiometricsState(id: peer))))
            XCTAssertNil(try first(data.get(P.BotStorageValue(id: peer, key: "layout"))))
            XCTAssertNil(try first(data.get(P.BusinessChatLinks(id: peer))))
            XCTAssertEqual(try first(data.get(P.StarsReactionDefaultPrivacy())), .default)
            let local = GlobalNotificationSettingsSet(
                privateChats: .init(enabled: false, displayPreviews: false, sound: .none, storySettings: .default),
                groupChats: .defaultSettings, channels: .defaultSettings, reactionSettings: .default, contactsJoined: false
            )
            let reactionKey = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.starsReactionDefaultToPrivate, key: StarsReactionDefaultToPrivateData.key())
            let reaction = try XCTUnwrap(CodableEntry(StarsReactionDefaultToPrivateData(privacy: .anonymous)))
            _ = try first(account.postbox.transaction { transaction in
                transaction.setPreferencesEntry(key: PreferencesKeys.globalNotifications, value: PreferencesEntry(GlobalNotificationSettings(toBeSynchronized: local, remote: .defaultSettings)))
                transaction.setPreferencesEntry(key: PreferencesKeys.displaySavedChatsAsTopics(), value: PreferencesEntry(EngineDisplaySavedChatsAsTopics(value: true)))
                transaction.setPreferencesEntry(key: PreferencesKeys.botBiometricsState(peerId: peer), value: PreferencesEntry(
                    TelegramBotBiometricsState(deviceId: Data([1, 2, 3]), accessRequested: true, accessGranted: false, opaqueToken: nil)
                ))
                transaction.setPreferencesEntry(key: PreferencesKeys.botStorageState(peerId: peer), value: PreferencesEntry(TelegramBotStorageState(data: ["layout": "compact"])))
                transaction.setPreferencesEntry(key: PreferencesKeys.businessLinks(), value: PreferencesEntry(TelegramBusinessChatLinks(links: [
                    .init(url: "https://example.test/chat", message: "Hello", entities: [], title: "Fixture", viewCount: 19)
                ])))
                transaction.putItemCacheEntry(id: reactionKey, entry: reaction)
            })
            let notifications = try first(data.get(globalItem))
            XCTAssertFalse(notifications.contactsJoined)
            XCTAssertFalse(notifications.privateChats.enabled)
            XCTAssertFalse(notifications.privateChats.displayPreviews)
            XCTAssertEqual(notifications.privateChats.sound, .none)
            XCTAssertTrue(notifications.groupChats.enabled)
            XCTAssertTrue(try first(data.get(P.DisplaySavedChatsAsTopics())))
            let biometrics = try XCTUnwrap(first(data.get(P.BotBiometricsState(id: peer))))
            XCTAssertEqual(biometrics.deviceId, Data([1, 2, 3]))
            XCTAssertTrue(biometrics.accessRequested)
            XCTAssertFalse(biometrics.accessGranted)
            XCTAssertNil(try first(data.get(P.BotBiometricsState(id: missing))))
            XCTAssertEqual(try first(data.get(P.BotStorageValue(id: peer, key: "layout"))), "compact")
            XCTAssertNil(try first(data.get(P.BotStorageValue(id: peer, key: "missing"))))
            XCTAssertNil(try first(data.get(P.BotStorageValue(id: missing, key: "layout"))))
            XCTAssertEqual(try first(data.get(P.BusinessChatLinks(id: peer)))?.links.first?.url, "https://example.test/chat")
            XCTAssertEqual(try first(data.get(P.BusinessChatLinks(id: missing)))?.links.first?.viewCount, 19)
            XCTAssertEqual(try first(data.get(P.StarsReactionDefaultPrivacy())), .anonymous)
        }
    }

    private func readMany<Item: TelegramEngineDataItem & TelegramEngineMapKeyDataItem>(
        _ data: DataEngine, _ ids: [PeerId], _ item: (PeerId) -> Item
    ) throws -> [Item.Result] {
        try first(data.get(EngineDataList(ids.map(item))))
    }

    private func seed(_ account: Account, peers: [Peer], caches: [PeerId: CachedPeerData]) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: Set(caches.keys), update: { id, _ in caches[id] })
        })
    }

    private func channelId(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func channel(_ id: Int64, flags: TelegramChannelFlags = [], linked: PeerId? = nil, price: StarsAmount? = nil) -> TelegramChannel {
        TelegramChannel(
            id: channelId(id), accessHash: .personal(1000 + id), title: "Channel \(id)", username: nil, photo: [],
            creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: flags,
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: price, linkedMonoforumId: linked
        )
    }

    private func group(_ id: Int64, flags: TelegramGroupFlags = []) -> TelegramGroup {
        TelegramGroup(
            id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)),
            title: "Group \(id)", photo: [], participantCount: 600, role: .member, membership: .Member, flags: flags,
            defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0
        )
    }

    private func community(_ id: Int64) -> TelegramCommunity {
        TelegramCommunity(
            id: channelId(id), accessHash: .personal(1000 + id), title: "Community \(id)", photo: [],
            creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil
        )
    }

    private func image(_ id: Int64) -> TelegramMediaImage {
        TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []
        )
    }

    private func pack(_ id: Int64, emoji: Bool) -> StickerPackCollectionInfo {
        StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: emoji ? Namespaces.ItemCollection.CloudEmojiPacks : Namespaces.ItemCollection.CloudStickerPacks, id: id),
            flags: emoji ? [.isEmoji] : [], accessHash: 99, title: "Pack", shortName: "fixture", thumbnail: nil,
            thumbnailFileId: nil, immediateThumbnailData: nil, hash: 5, count: 3
        )
    }
}
