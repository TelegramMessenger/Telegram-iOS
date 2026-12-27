import Postbox
@testable import TelegramCore
import XCTest

final class CachedChannelContractTests: XCTestCase {
    func testEmptyCacheDistinguishesUnknownFieldsFromKnownEmptyValues() {
        let empty = CachedChannelData()
        let persisted = PostboxEncoder()
        empty.encode(persisted)
        let data = persisted.makeData()
        let fields = PostboxDecoder(buffer: MemoryBuffer(data: data))
        let missing = CachedChannelData(decoder: decoder(PostboxEncoder()))
        let restored = CachedChannelData(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))

        for value in [empty, missing, restored] {
            XCTAssertFalse(value.isNotAccessible)
            XCTAssertEqual(value.flags.rawValue, 0)
            XCTAssertEqual(value.participantsSummary, CachedChannelParticipantsSummary(memberCount: nil, adminCount: nil, bannedCount: nil, kickedCount: nil))
            XCTAssertEqual(value.linkedDiscussionPeerId, .unknown)
            XCTAssertEqual(value.autoremoveTimeout, .unknown)
            XCTAssertEqual(value.reactionSettings, .unknown)
            XCTAssertEqual(value.membersHidden, .unknown)
            XCTAssertEqual(value.viewForumAsMessages, .unknown)
            XCTAssertEqual(value.statsDatacenterId, 0)
            XCTAssertFalse(value.hasScheduledMessages)
            XCTAssertTrue(value.peerIds.isEmpty)
            XCTAssertTrue(value.messageIds.isEmpty)
            XCTAssertNil(value.associatedHistoryMessageId)
        }
        for key in ["p.m", "p.a", "p.b", "p.k", "dgi", "pm.p", "pm.n", "pm.i", "reactionSettings", "membersHidden", "viewForumAsMessages", "shareTheme"] {
            XCTAssertTrue(fields.decodeNilForKey(key), key)
        }
    }

    func testLegacyPostboxFieldsRestoreCompatibilityWithoutInventingPartialMessageIDs() {
        let stored = PostboxEncoder()
        stored.encodeInt32(2, forKey: "pcs")
        stored.encodeObject(PeerStatusSettings(flags: [.canBlock]), forKey: "pss")
        stored.encodeInt64(8_589_934_634, forKey: "pm.p")
        stored.encodeInt32(400, forKey: "pm.i")
        stored.encodeInt64(8_589_934_634, forKey: "ma.p")
        stored.encodeInt32(0, forKey: "ma.n")
        stored.encodeInt32(30, forKey: "ma.i")
        stored.encodeInt64(0, forKey: "dgi")
        stored.encodeString("🌙", forKey: "te")
        stored.encodeStringArray(["👍", "🔥"], forKey: "allowedReactions")
        stored.encode(PeerAllowedReactions.all, forKey: "allowedReactionSet")
        let value = CachedChannelData(decoder: decoder(stored))

        XCTAssertEqual(value.peerStatusSettings?.flags.rawValue, 2)
        XCTAssertNil(value.pinnedMessageId)
        XCTAssertTrue(value.messageIds.isEmpty)
        XCTAssertEqual(value.minAvailableMessageId, message(channel(42), 30))
        XCTAssertEqual(value.linkedDiscussionPeerId, .known(nil))
        XCTAssertTrue(value.peerIds.isEmpty)
        XCTAssertEqual(value.chatTheme, .emoticon("🌙"))
        XCTAssertEqual(value.reactionSettings, .known(PeerReactionSettings(
            allowedReactions: .limited([.builtin("👍"), .builtin("🔥")]), maxReactionCount: nil, starsAllowed: nil
        )))

        let oldReactionSet = PostboxEncoder()
        oldReactionSet.encode(PeerAllowedReactions.empty, forKey: "allowedReactionSet")
        let emptyReactions = CachedChannelData(decoder: decoder(oldReactionSet))
        XCTAssertEqual(emptyReactions.reactionSettings, .known(PeerReactionSettings(
            allowedReactions: .empty, maxReactionCount: nil, starsAllowed: nil
        )))
    }

    func testCopyRebuildsPeerAndMessageReferencesAndPreservesOriginal() {
        let original = populatedChannel()
        let cleared = original
            .withUpdatedPinnedMessageId(nil)
            .withUpdatedLinkedDiscussionPeerId(.known(nil))
            .withUpdatedInvitedBy(nil)
            .withUpdatedGuardBotId(user(91))
        let storedCleared = PostboxEncoder()
        cleared.encode(storedCleared)

        XCTAssertFalse(original === cleared)
        XCTAssertEqual(original.peerIds, Set([channel(61), user(66), user(70), user(71)]))
        XCTAssertEqual(original.messageIds, Set([message(channel(42), 400)]))
        XCTAssertEqual(original.associatedHistoryMessageId, message(group(27), 399))
        XCTAssertEqual(cleared.peerIds, Set([user(70), user(91)]))
        XCTAssertTrue(cleared.messageIds.isEmpty)
        XCTAssertEqual(cleared.associatedHistoryMessageId, message(group(27), 399))
        XCTAssertEqual(cleared.sendAsPeerId, channel(74))
        XCTAssertEqual(cleared.callJoinPeerId, user(75))
        XCTAssertEqual(cleared.sendPaidMessageStars, StarsAmount(value: 27, nanos: 125_000_000))
        XCTAssertEqual(cleared.starGiftsCount, 8)
        XCTAssertEqual(decoder(storedCleared).decodeOptionalInt64ForKey("dgi"), 0)
        XCTAssertEqual(CachedChannelData(decoder: decoder(storedCleared)).linkedDiscussionPeerId, .known(nil))
    }

    func testParticipantSummaryCopiesAndStorageKeepZeroSeparateFromUnknown() {
        let original = CachedChannelParticipantsSummary(memberCount: 100, adminCount: 3, bannedCount: nil, kickedCount: 6)
        let changed = original.withUpdatedMemberCount(101).withUpdatedAdminCount(nil).withUpdatedBannedCount(0).withUpdatedKickedCount(7)
        let stored = PostboxEncoder()
        changed.encode(stored)
        let data = decoder(stored)

        XCTAssertEqual(original, CachedChannelParticipantsSummary(memberCount: 100, adminCount: 3, bannedCount: nil, kickedCount: 6))
        XCTAssertEqual(data.decodeOptionalInt32ForKey("p.m"), 101)
        XCTAssertTrue(data.decodeNilForKey("p.a"))
        XCTAssertEqual(data.decodeOptionalInt32ForKey("p.b"), 0)
        XCTAssertEqual(data.decodeOptionalInt32ForKey("p.k"), 7)
        XCTAssertEqual(CachedChannelParticipantsSummary(decoder: decoder(stored)), CachedChannelParticipantsSummary(
            memberCount: 101, adminCount: nil, bannedCount: 0, kickedCount: 7
        ))
    }

    func testRefreshingFullPeerCallKeepsScheduleOnlyForTheSameCall() {
        let previous = CachedChannelData.ActiveCall(
            id: 77, accessHash: -10, title: "Saturday", scheduleTimestamp: 900,
            subscribedToScheduled: true, isStream: true
        )
        let refreshed = CachedChannelData.ActiveCall(fullPeerCallId: 77, accessHash: -12, previous: previous)
        let replaced = CachedChannelData.ActiveCall(fullPeerCallId: 78, accessHash: -13, previous: previous)
        let stored = PostboxEncoder()
        replaced.encode(stored)
        let fields = decoder(stored)

        XCTAssertEqual(refreshed.id, 77)
        XCTAssertEqual(refreshed.accessHash, -12)
        XCTAssertEqual(refreshed.title, "Saturday")
        XCTAssertEqual(refreshed.scheduleTimestamp, 900)
        XCTAssertTrue(refreshed.subscribedToScheduled)
        XCTAssertEqual(refreshed.isStream, true)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("id"), 78)
        XCTAssertEqual(fields.decodeOptionalInt64ForKey("accessHash"), -13)
        XCTAssertTrue(fields.decodeNilForKey("title"))
        XCTAssertTrue(fields.decodeNilForKey("scheduleTimestamp"))
        XCTAssertEqual(fields.decodeOptionalBoolForKey("subscribed"), false)
        XCTAssertTrue(fields.decodeNilForKey("isStream"))
        XCTAssertNil(CachedChannelData.ActiveCall(decoder: decoder(stored)).isStream)
    }

    func testPopulatedPostboxPayloadUsesStableKeysAndRestoresNestedValues() throws {
        let original = populatedChannel()
        let stored = PostboxEncoder()
        original.encode(stored)
        let fields = decoder(stored)
        let decoded = CachedChannelData(decoder: decoder(stored))

        let integers: [String: Int32] = [
            "isNotAccessible": 1, "f": 49_168, "p.m": 120, "p.a": 5, "p.b": 0, "p.k": 3,
            "pm.n": 0, "pm.i": 400, "ma.n": 0, "ma.i": 25, "smt": 30, "smv": 800,
            "sdi": 4, "invOn": 26, "irp": 2, "bu": 5, "ab": 3, "starGiftsCount": 8
        ]
        for (key, expected) in integers {
            XCTAssertEqual(fields.decodeOptionalInt32ForKey(key), expected, key)
        }
        let longs: [String: Int64] = [
            "pm.p": 8_589_934_634, "ma.p": 8_589_934_634, "dgi": 8_589_934_653,
            "invBy": 66, "sendAsPeerId": 8_589_934_666, "callJoinPeerId": 75, "guardBotId": 71
        ]
        for (key, expected) in longs {
            XCTAssertEqual(fields.decodeOptionalInt64ForKey(key), expected, key)
        }
        XCTAssertEqual(fields.decodeOptionalStringForKey("a"), "Channel details")
        XCTAssertEqual(fields.decodeOptionalBoolForKey("hsm"), true)
        XCTAssertEqual(fields.decodeStringArrayForKey("sug"), ["SET_PHOTO", "BOOST"])
        XCTAssertNil(fields.decodeOptionalInt32ForKey("pcs"))
        XCTAssertNil(fields.decodeOptionalStringForKey("te"))
        let geo = try XCTUnwrap(decoded.peerGeoLocation)
        XCTAssertEqual(geo.latitude, 51.5)
        XCTAssertEqual(geo.longitude, -0.125)
        XCTAssertEqual(geo.address, "North gate")
        XCTAssertEqual(decoded.associatedHistoryMessageId, message(group(27), 399))
        XCTAssertEqual(decoded.messageIds, Set([message(channel(42), 400)]))
        XCTAssertEqual(decoded.botInfos.map(\.peerId), [user(70)])
        XCTAssertEqual(decoded.activeCall?.id, 9_007_199_254_740_993)
        XCTAssertEqual(decoded.activeCall?.isStream, false)
        XCTAssertEqual(decoded.autoremoveTimeout, .known(.init(peerValue: 3600)))
        XCTAssertEqual(decoded.chatTheme, .emoticon("🎨"))
        XCTAssertEqual(decoded.reactionSettings, .known(PeerReactionSettings(
            allowedReactions: .limited([.builtin("🔥")]), maxReactionCount: 2, starsAllowed: false
        )))
        XCTAssertEqual(decoded.membersHidden, .known(PeerMembersHidden(value: false)))
        XCTAssertEqual(decoded.viewForumAsMessages, .known(true))
        XCTAssertEqual(decoded.wallpaper, .color(0x123456))
        XCTAssertEqual(decoded.starGiftsCount, 8)
        XCTAssertEqual(decoded.sendPaidMessageStars, StarsAmount(value: 27, nanos: 125_000_000))
        XCTAssertEqual(decoded.mainProfileTab, .posts)
        XCTAssertEqual(decoded.shareTheme, .emojiBackdrop(emojis: [.builtin("🔥")], backdropId: 6))
        XCTAssertTrue(original.isEqual(to: decoded))
    }

    func testEqualityDetectsSingleFieldChanges() {
        let original = populatedChannel()
        let changes: [(String, CachedChannelData)] = [
            ("access", original.withUpdatedIsNotAccessible(false)),
            ("flags", original.withUpdatedFlags([])),
            ("about", original.withUpdatedAbout(nil)),
            ("summary", original.withUpdatedParticipantsSummary(original.participantsSummary.withUpdatedAdminCount(6))),
            ("invitation", original.withUpdatedExportedInvitation(nil)),
            ("bot infos", original.withUpdatedBotInfos([])),
            ("peer status", original.withUpdatedPeerStatusSettings(nil)),
            ("pin", original.withUpdatedPinnedMessageId(nil)),
            ("stickers", original.withUpdatedStickerPack(nil)),
            ("minimum", original.withUpdatedMinAvailableMessageId(nil)),
            ("migration", original.withUpdatedMigrationReference(nil)),
            ("discussion", original.withUpdatedLinkedDiscussionPeerId(.unknown)),
            ("location", original.withUpdatedPeerGeoLocation(nil)),
            ("slow mode", original.withUpdatedSlowModeTimeout(nil)),
            ("slow mode deadline", original.withUpdatedSlowModeValidUntilTimestamp(nil)),
            ("scheduled", original.withUpdatedHasScheduledMessages(false)),
            ("autoremoval", original.withUpdatedAutoremoveTimeout(.known(nil))),
            ("stats center", original.withUpdatedStatsDatacenterId(0)),
            ("inviter", original.withUpdatedInvitedBy(nil)),
            ("invitation date", original.withUpdatedInvitedOn(nil)),
            ("photo", original.withUpdatedPhoto(nil)),
            ("call", original.withUpdatedActiveCall(nil)),
            ("call peer", original.withUpdatedCallJoinPeerId(nil)),
            ("suggestions", original.withUpdatedPendingSuggestions([])),
            ("chat theme", original.withUpdatedChatTheme(nil)),
            ("requests", original.withUpdatedInviteRequestsPending(nil)),
            ("send as", original.withUpdatedSendAsPeerId(nil)),
            ("reaction settings", original.withUpdatedReactionSettings(.unknown)),
            ("members hidden", original.withUpdatedMembersHidden(.unknown)),
            ("forum view", original.withUpdatedViewForumAsMessages(.known(false))),
            ("wallpaper", original.withUpdatedWallpaper(nil)),
            ("required boosts", original.withUpdatedBoostsToUnrestrict(nil)),
            ("applied boosts", original.withUpdatedAppliedBoosts(nil)),
            ("emoji pack", original.withUpdatedEmojiPack(nil)),
            ("verification", original.withUpdatedVerification(nil)),
            ("profile tab", original.withUpdatedMainProfileTab(nil)),
            ("guard bot", original.withUpdatedGuardBotId(nil)),
            ("share theme", original.withUpdatedShareTheme(nil))
        ]
        for (field, changed) in changes {
            XCTAssertFalse(original.isEqual(to: changed), field)
        }
        XCTAssertFalse(original.isEqual(to: CachedGroupData()))
        XCTAssertTrue(original.isEqual(to: original.withUpdatedSlowModeTimeout(30)))
    }

    private func populatedChannel() -> CachedChannelData {
        let bot = BotInfo(description: "Helper", photo: nil, video: nil, commands: [], menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil)
        let photo = TelegramMediaImage(
            imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 31), representations: [],
            immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []
        )
        return CachedChannelData()
            .withUpdatedIsNotAccessible(true)
            .withUpdatedFlags([.canViewStats, .paidMessagesAvailable, .hasWelcomeMessages])
            .withUpdatedAbout("Channel details")
            .withUpdatedParticipantsSummary(CachedChannelParticipantsSummary(memberCount: 120, adminCount: 5, bannedCount: 0, kickedCount: 3))
            .withUpdatedExportedInvitation(.publicJoinRequest)
            .withUpdatedBotInfos([CachedPeerBotInfo(peerId: user(70), botInfo: bot)])
            .withUpdatedPeerStatusSettings(PeerStatusSettings(flags: [.canReport]))
            .withUpdatedPinnedMessageId(message(channel(42), 400))
            .withUpdatedStickerPack(pack(namespace: Namespaces.ItemCollection.CloudStickerPacks, id: 15))
            .withUpdatedMinAvailableMessageId(message(channel(42), 25))
            .withUpdatedMigrationReference(ChannelMigrationReference(maxMessageId: message(group(27), 399)))
            .withUpdatedLinkedDiscussionPeerId(.known(channel(61)))
            .withUpdatedPeerGeoLocation(PeerGeoLocation(latitude: 51.5, longitude: -0.125, address: "North gate"))
            .withUpdatedSlowModeTimeout(30)
            .withUpdatedSlowModeValidUntilTimestamp(800)
            .withUpdatedHasScheduledMessages(true)
            .withUpdatedStatsDatacenterId(4)
            .withUpdatedInvitedBy(user(66))
            .withUpdatedInvitedOn(26)
            .withUpdatedPhoto(photo)
            .withUpdatedActiveCall(.init(id: 9_007_199_254_740_993, accessHash: -42, title: "Call", scheduleTimestamp: 900, subscribedToScheduled: true, isStream: false))
            .withUpdatedCallJoinPeerId(user(75))
            .withUpdatedAutoremoveTimeout(.known(.init(peerValue: 3600)))
            .withUpdatedPendingSuggestions(["SET_PHOTO", "BOOST"])
            .withUpdatedChatTheme(.emoticon("🎨"))
            .withUpdatedInviteRequestsPending(2)
            .withUpdatedSendAsPeerId(channel(74))
            .withUpdatedReactionSettings(.known(PeerReactionSettings(allowedReactions: .limited([.builtin("🔥")]), maxReactionCount: 2, starsAllowed: false)))
            .withUpdatedMembersHidden(.known(PeerMembersHidden(value: false)))
            .withUpdatedViewForumAsMessages(.known(true))
            .withUpdatedWallpaper(.color(0x123456))
            .withUpdatedBoostsToUnrestrict(5)
            .withUpdatedAppliedBoosts(3)
            .withUpdatedEmojiPack(pack(namespace: Namespaces.ItemCollection.CloudEmojiPacks, id: 16))
            .withUpdatedVerification(PeerVerification(botId: user(79), iconFileId: 28, description: "Verified", descriptionEntities: []))
            .withUpdatedStarGiftsCount(8)
            .withUpdatedSendPaidMessageStars(StarsAmount(value: 27, nanos: 125_000_000))
            .withUpdatedMainProfileTab(.posts)
            .withUpdatedGuardBotId(user(71))
            .withUpdatedShareTheme(.emojiBackdrop(emojis: [.builtin("🔥")], backdropId: 6))
    }

    private func pack(namespace: Int32, id: Int64) -> StickerPackCollectionInfo {
        StickerPackCollectionInfo(
            id: ItemCollectionId(namespace: namespace, id: id), flags: [], accessHash: -30,
            title: "Pack", shortName: "pack", thumbnail: nil, thumbnailFileId: nil,
            immediateThumbnailData: nil, hash: 12, count: 3
        )
    }

    private func decoder(_ stored: PostboxEncoder) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: stored.makeData()))
    }

    private func message(_ peer: PeerId, _ id: Int32) -> MessageId {
        MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id)
    }

    private func channel(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id))
    }

    private func group(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id))
    }

    private func user(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id))
    }
}
