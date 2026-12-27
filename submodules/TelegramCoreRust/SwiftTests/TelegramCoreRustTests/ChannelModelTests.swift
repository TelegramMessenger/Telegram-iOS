import Postbox
@testable import TelegramCore
import XCTest

final class ChannelModelTests: XCTestCase {
    func testChannelFlagStorageValues() {
        let flags: [(TelegramChannelFlags, Int32)] = [
            (.isVerified, 1), (.isCreator, 2), (.isScam, 4), (.hasGeo, 8),
            (.hasVoiceChat, 16), (.hasActiveVoiceChat, 32), (.isFake, 64), (.isGigagroup, 128),
            (.copyProtectionEnabled, 256), (.joinToSend, 512), (.requestToJoin, 1_024),
            (.isForum, 2_048), (.autoTranslateEnabled, 4_096), (.isMonoforum, 8_192),
            (.displayForumAsTabs, 16_384), (.isInNews, 32_768), (.displayForumAsSidebar, 65_536)
        ]
        for (flag, storedValue) in flags {
            XCTAssertEqual(flag.rawValue, storedValue)
        }
        let broadcast: TelegramChannelBroadcastFlags = [.messagesShouldHaveSignatures, .messagesShouldHaveProfiles, .hasMonoforum]
        XCTAssertEqual(broadcast.rawValue, 13)
        XCTAssertEqual(TelegramChannelGroupFlags.slowModeEnabled.rawValue, 1)
    }

    func testBroadcastPostingAndEditingRequireSeparateRights() {
        let broadcast = TelegramChannelInfo.broadcast(TelegramChannelBroadcastInfo(flags: []))
        let editor = channel(info: broadcast, admin: [.canEditMessages, .canEditStories])
        let author = channel(info: broadcast, admin: [.canPostMessages, .canPostStories])

        XCTAssertTrue(editor.hasPermission(.editAllMessages))
        XCTAssertTrue(editor.hasPermission(.pinMessages))
        XCTAssertTrue(editor.hasPermission(.editStories))
        XCTAssertFalse(editor.hasPermission(.postStories))
        XCTAssertFalse(editor.hasPermission(.sendText))
        XCTAssertFalse(editor.hasPermission(.sendSomething))
        XCTAssertTrue(author.hasPermission(.sendText))
        XCTAssertTrue(author.hasPermission(.sendPhoto))
        XCTAssertTrue(author.hasPermission(.sendVideo))
        XCTAssertTrue(author.hasPermission(.postStories))
        XCTAssertFalse(author.hasPermission(.editAllMessages))
        XCTAssertFalse(author.hasPermission(.pinMessages))
    }

    func testIndividualAndDefaultGroupBansRetainTheirScopeAndExpiry() throws {
        let individual = TelegramChatBannedRights(flags: [.banSendText, .banSendVideos], untilDate: 900)
        let defaults = TelegramChatBannedRights(flags: [.banSendText, .banSendPhotos], untilDate: 17)
        let member = channel(banned: individual, defaults: defaults)

        XCTAssertFalse(member.hasPermission(.sendPhoto))
        XCTAssertTrue(member.hasPermission(.sendPhoto, ignoreDefault: true))
        XCTAssertFalse(member.hasPermission(.sendVideo, ignoreDefault: true))
        XCTAssertFalse(member.hasPermission(.sendText, ignoreDefault: true))
        XCTAssertTrue(member.hasPermission(.sendSomething))
        let defaultBan = try XCTUnwrap(member.hasBannedPermission(.banSendText))
        XCTAssertEqual(defaultBan.0, Int32.max)
        XCTAssertFalse(defaultBan.1)
        let personalBan = try XCTUnwrap(member.hasBannedPermission(.banSendText, ignoreDefault: true))
        XCTAssertEqual(personalBan.0, 900)
        XCTAssertTrue(personalBan.1)
        XCTAssertNil(member.hasBannedPermission(.banSendPhotos, ignoreDefault: true))
    }

    func testGroupSlowModeAndTopicPermissionsDependOnRoleAndSpecificRights() {
        let slowGroup = TelegramChannelInfo.group(TelegramChannelGroupInfo(flags: [.slowModeEnabled]))
        let defaults = TelegramChatBannedRights(flags: [.banManageTopics, .banPinMessages], untilDate: 0)
        let member = channel(info: slowGroup, defaults: defaults)
        let pinAdmin = channel(info: slowGroup, admin: [.canPinMessages], defaults: defaults)
        let topicAdmin = channel(info: slowGroup, admin: [.canManageTopics], defaults: defaults)
        let creator = channel(info: slowGroup, flags: [.isCreator], defaults: defaults)
        let anonymousCreator = channel(info: slowGroup, flags: [.isCreator], admin: [.canBeAnonymous])

        XCTAssertTrue(member.isRestrictedBySlowmode)
        XCTAssertFalse(member.hasPermission(.createTopics, ignoreDefault: true))
        XCTAssertFalse(pinAdmin.isRestrictedBySlowmode)
        XCTAssertTrue(pinAdmin.hasPermission(.pinMessages))
        XCTAssertFalse(pinAdmin.hasPermission(.manageTopics))
        XCTAssertFalse(pinAdmin.hasPermission(.createTopics))
        XCTAssertTrue(topicAdmin.hasPermission(.manageTopics))
        XCTAssertTrue(topicAdmin.hasPermission(.createTopics))
        XCTAssertFalse(topicAdmin.hasPermission(.pinMessages))
        XCTAssertNil(topicAdmin.hasBannedPermission(.banPinMessages))
        XCTAssertFalse(creator.isRestrictedBySlowmode)
        XCTAssertTrue(creator.hasPermission(.addAdmins))
        XCTAssertTrue(creator.hasPermission(.createTopics))
        XCTAssertFalse(creator.hasPermission(.canBeAnonymous))
        XCTAssertTrue(anonymousCreator.hasPermission(.canBeAnonymous))
    }

    func testGroupSendSomethingLeavesAnyUnrestrictedFormatAvailable() {
        let all: TelegramChatBannedRightsFlags = [
            .banSendText, .banSendInstantVideos, .banSendVoice, .banSendPhotos, .banSendVideos,
            .banSendStickers, .banSendPolls, .banSendFiles, .banSendInline, .banSendMusic
        ]
        let defaults = TelegramChatBannedRights(flags: all, untilDate: 0)
        let partial = TelegramChatBannedRights(flags: all.subtracting(.banSendMusic), untilDate: 0)
        let member = channel(defaults: defaults)

        XCTAssertFalse(member.hasPermission(.sendSomething))
        XCTAssertTrue(member.hasPermission(.sendSomething, ignoreDefault: true))
        XCTAssertTrue(channel(defaults: partial).hasPermission(.sendSomething))
        XCTAssertFalse(channel(banned: defaults).hasPermission(.sendSomething, ignoreDefault: true))
        XCTAssertTrue(channel(admin: [], banned: defaults).hasPermission(.sendSomething))
    }

    func testCopyUpdatesPreserveLinksPermissionsAndOriginalValues() {
        let ban = TelegramChatBannedRights(flags: [.banSendVideos], untilDate: 300)
        let original = channel(flags: [.isForum], admin: [.canManageTopics], banned: ban)
        let updated = original
            .withUpdatedFlags([.isMonoforum, .isInNews])
            .withUpdatedLinkedCommunityId(peerId(94))
            .withUpdatedSendPaidMessageStars(StarsAmount(value: 9, nanos: 250_000_000))
            .withUpdatedStoriesHidden(nil)
            .withUpdatedVerificationIconFileId(nil)

        XCTAssertFalse(original === updated)
        XCTAssertEqual(original.flags.rawValue, 2_048)
        XCTAssertNil(original.associatedPeerId)
        XCTAssertEqual(original.additionalAssociatedPeerId, peerId(92))
        XCTAssertEqual(original.containerPeerId, peerId(93))
        XCTAssertEqual(original.storiesHidden, false)
        XCTAssertEqual(original.verificationIconFileId, 52)
        XCTAssertEqual(original.sendPaidMessageStars, StarsAmount(value: 4, nanos: 125_000_000))
        XCTAssertEqual(updated.id, peerId(65))
        XCTAssertEqual(updated.flags.rawValue, 40_960)
        XCTAssertEqual(updated.associatedPeerId, peerId(92))
        XCTAssertEqual(updated.additionalAssociatedPeerId, peerId(92))
        XCTAssertEqual(updated.containerPeerId, peerId(94))
        XCTAssertNil(updated.notificationSettingsPeerId)
        XCTAssertNil(updated.storiesHidden)
        XCTAssertNil(updated.verificationIconFileId)
        XCTAssertEqual(updated.sendPaidMessageStars, StarsAmount(value: 9, nanos: 250_000_000))
        XCTAssertEqual(updated.bannedRights, ban)
        XCTAssertTrue(updated.hasPermission(.manageTopics))
    }

    func testAddressNameCopiesIndexAliasesInOrderAndFallBackToLegacyName() {
        let original = channel()
        let aliases = [
            TelegramPeerUsername(flags: [.isActive], username: "second"),
            TelegramPeerUsername(flags: [], username: "first")
        ]
        let updated = original.withUpdatedAddressName("fallback").withUpdatedAddressNames(aliases)

        XCTAssertEqual(original.indexName, .title(title: "Channel", addressNames: ["legacy"]))
        XCTAssertEqual(updated.indexName, .title(title: "Channel", addressNames: ["second", "first"]))
        XCTAssertEqual(updated.withUpdatedAddressNames([]).indexName, .title(title: "Channel", addressNames: ["fallback"]))
        XCTAssertEqual(original.withUpdatedAddressName("").indexName, .title(title: "Channel", addressNames: []))
    }

    func testPostboxDecodesLegacyChannelDefaults() {
        let stored = PostboxEncoder()
        stored.encodeInt64(8_589_934_657, forKey: "i")
        stored.encodeInt64(-800, forKey: "ah")
        stored.encodeInt32(99, forKey: "ps")
        stored.encodeInt32(5, forKey: "i.f")
        let decoded = TelegramChannel(decoder: PostboxDecoder(buffer: stored.makeReadBufferAndReset()))

        XCTAssertEqual(decoded.id.namespace._internalGetInt32Value(), 2)
        XCTAssertEqual(decoded.id.id._internalGetInt64Value(), 65)
        XCTAssertEqual(decoded.accessHash, .personal(-800))
        XCTAssertEqual(decoded.participationStatus, .left)
        XCTAssertEqual(decoded.title, "")
        XCTAssertNil(decoded.username)
        XCTAssertNil(decoded.storiesHidden)
        XCTAssertNil(decoded.linkedCommunityId)
        guard case let .broadcast(info) = decoded.info else { return XCTFail("Expected legacy broadcast") }
        XCTAssertEqual(info.flags.rawValue, 5)
    }

    func testPostboxPersistsKnownAndUnknownFlagBitsAndOptionalFieldValues() {
        initializeAccountManagement()
        let original = channel(
            info: .group(TelegramChannelGroupInfo(flags: [.slowModeEnabled])),
            flags: TelegramChannelFlags(rawValue: 1_073_784_832),
            admin: [.canManageTopics],
            defaults: TelegramChatBannedRights(flags: [.banSendPhotos], untilDate: 200)
        ).withUpdatedAddressNames([TelegramPeerUsername(flags: [.isActive], username: "public")])
        let encoder = PostboxEncoder()
        original.encode(encoder)
        let data = encoder.makeData()
        let stored = PostboxDecoder(buffer: MemoryBuffer(data: data))
        let decoded = TelegramChannel(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))

        XCTAssertEqual(stored.decodeInt32ForKey("aht", orElse: -1), 1)
        XCTAssertEqual(stored.decodeInt32ForKey("i.t", orElse: -1), 1)
        XCTAssertEqual(stored.decodeInt32ForKey("i.f", orElse: -1), 1)
        XCTAssertEqual(stored.decodeInt32ForKey("fl", orElse: -1), 1_073_784_832)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("lmid"), 8_589_934_684)
        XCTAssertEqual(stored.decodeOptionalInt64ForKey("lcid"), 8_589_934_685)
        XCTAssertEqual(stored.decodeOptionalBoolForKey("sth"), false)
        XCTAssertEqual(decoded.accessHash, .genericPublic(-42))
        XCTAssertEqual(decoded.flags.rawValue, 1_073_784_832)
        XCTAssertEqual(decoded.usernames.map(\.username), ["public"])
        XCTAssertEqual(decoded.defaultBannedRights?.untilDate, 200)
        XCTAssertEqual(decoded.sendPaidMessageStars, StarsAmount(value: 4, nanos: 125_000_000))
        XCTAssertEqual(decoded.containerPeerId, peerId(93))
        guard case let .group(info) = decoded.info else { return XCTFail("Expected stored group") }
        XCTAssertEqual(info.flags.rawValue, 1)
    }

    func testInstantPageFlatBuffersPreserveBroadcastFlagsAndModelFields() throws {
        let original = channel(flags: [.isMonoforum, .isInNews], admin: [.canPostMessages])
            .withUpdatedInfo(.broadcast(TelegramChannelBroadcastInfo(flags: [.hasDiscussionGroup, .hasMonoforum])))
            .withUpdatedBackgroundEmojiId(nil)
            .withUpdatedSubscriptionUntilDate(nil)
        let page = InstantPage(blocks: [.channelBanner(original)], media: [:], isComplete: true, rtl: false, url: "https://example.test/channel", views: nil)
        let content = TelegramMediaWebpageLoadedContent(
            url: page.url, displayUrl: "example.test", hash: 1, type: nil, websiteName: nil, title: nil,
            text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
            isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil,
            attributes: [], instantPage: page
        )
        let encoder = PostboxEncoder()
        content.encode(encoder)
        let data = encoder.makeData()
        let stored = PostboxDecoder(buffer: MemoryBuffer(data: data))
        XCTAssertFalse(try XCTUnwrap(stored.decodeDataForKey("ipd")).isEmpty)
        let decoded = TelegramMediaWebpageLoadedContent(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        let decodedPage = try XCTUnwrap(decoded.instantPage)._parse()
        XCTAssertEqual(decodedPage.blocks.count, 1)
        guard case let .channelBanner(channel) = try XCTUnwrap(decodedPage.blocks.first) else {
            return XCTFail("Expected a channel banner")
        }
        let banner = try XCTUnwrap(channel)
        XCTAssertEqual(banner.id, peerId(65))
        XCTAssertEqual(banner.title, "Channel")
        XCTAssertEqual(banner.flags.rawValue, 40_960)
        XCTAssertTrue(banner.hasPermission(.sendText))
        XCTAssertEqual(banner.associatedPeerId, peerId(92))
        XCTAssertEqual(banner.containerPeerId, peerId(93))
        XCTAssertEqual(banner.storiesHidden, false)
        XCTAssertNil(banner.backgroundEmojiId)
        XCTAssertNil(banner.subscriptionUntilDate)
        XCTAssertEqual(banner.profileBackgroundEmojiId, 51)
        XCTAssertEqual(banner.sendPaidMessageStars, StarsAmount(value: 4, nanos: 125_000_000))
        guard case let .broadcast(info) = banner.info else { return XCTFail("Expected stored broadcast") }
        XCTAssertEqual(info.flags.rawValue, 10)
    }

    private func channel(
        info: TelegramChannelInfo = .group(TelegramChannelGroupInfo(flags: [])),
        flags: TelegramChannelFlags = [],
        admin: TelegramChatAdminRightsFlags? = nil,
        banned: TelegramChatBannedRights? = nil,
        defaults: TelegramChatBannedRights? = nil
    ) -> TelegramChannel {
        TelegramChannel(
            id: peerId(65), accessHash: .genericPublic(-42), title: "Channel", username: "legacy", photo: [],
            creationDate: 100, version: 4, participationStatus: .member, info: info, flags: flags,
            restrictionInfo: nil, adminRights: admin.map { TelegramChatAdminRights(rights: $0) },
            bannedRights: banned, defaultBannedRights: defaults, usernames: [], storiesHidden: false,
            nameColor: .cyan, backgroundEmojiId: 50, profileColor: .other(37), profileBackgroundEmojiId: 51,
            emojiStatus: PeerEmojiStatus(content: .emoji(fileId: 53), expirationDate: 133),
            approximateBoostLevel: 3, subscriptionUntilDate: 4_000, verificationIconFileId: 52,
            sendPaidMessageStars: StarsAmount(value: 4, nanos: 125_000_000),
            linkedMonoforumId: peerId(92), linkedCommunityId: peerId(93)
        )
    }

    private func peerId(_ value: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(value))
    }
}
