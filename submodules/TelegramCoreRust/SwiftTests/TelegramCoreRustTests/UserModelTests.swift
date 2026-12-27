import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class UserModelTests: XCTestCase {
    func testDisplayNamesFallBackFromNamesToPhone() {
        let full = makeUser()
        let firstOnly = makeUser(lastName: nil)
        let lastOnly = makeUser(firstName: nil)
        let phoneOnly = makeUser(firstName: nil, lastName: nil)
        let empty = makeUser(firstName: nil, lastName: nil, phone: "")
        let explicitEmptyFirstName = makeUser(firstName: "")

        XCTAssertEqual(full.nameOrPhone, "Renée 森")
        XCTAssertEqual(full.shortNameOrPhone, "Renée")
        XCTAssertEqual(firstOnly.nameOrPhone, "Renée")
        XCTAssertEqual(firstOnly.shortNameOrPhone, "Renée")
        XCTAssertEqual(lastOnly.nameOrPhone, "森")
        XCTAssertEqual(lastOnly.shortNameOrPhone, "森")
        XCTAssertEqual(phoneOnly.nameOrPhone, "+12025550134")
        XCTAssertEqual(phoneOnly.shortNameOrPhone, "+12025550134")
        XCTAssertEqual(empty.nameOrPhone, "")
        XCTAssertEqual(empty.shortNameOrPhone, "")
        XCTAssertEqual(explicitEmptyFirstName.nameOrPhone, " 森")
        XCTAssertEqual(explicitEmptyFirstName.shortNameOrPhone, "")
    }

    func testIndexNameUsesOrderedAliasesAndFallsBackToLegacyUsername() {
        let aliases = [
            TelegramPeerUsername(flags: .isActive, username: "public_name"),
            TelegramPeerUsername(flags: .isEditable, username: "reserved_name")
        ]
        let user = makeUser(firstName: nil, usernames: aliases)
        let withoutAliases = user.withUpdatedUsernames([])
        let withoutAnyUsername = withoutAliases.withUpdatedUsername(nil)

        XCTAssertEqual(user.indexName, .personName(first: "", last: "森", addressNames: ["public_name", "reserved_name"], phoneNumber: "+12025550134"))
        XCTAssertEqual(withoutAliases.indexName, .personName(first: "", last: "森", addressNames: ["legacy_name"], phoneNumber: "+12025550134"))
        XCTAssertEqual(withoutAnyUsername.indexName, .personName(first: "", last: "森", addressNames: [], phoneNumber: "+12025550134"))
        XCTAssertEqual(user.username, "legacy_name")
        XCTAssertEqual(user.usernames.map(\.username), ["public_name", "reserved_name"])
    }

    func testUserAndBotFlagsKeepTheirIndependentStoredBits() {
        let userFlags: [UserInfoFlags] = [.isVerified, .isSupport, .isScam, .isFake, .isPremium, .isCloseFriend, .requirePremium, .mutualContact, .requireStars]
        let botFlags: [BotUserInfoFlags] = [
            .hasAccessToChatHistory, .worksWithGroups, .requiresGeolocationForInlineRequests, .canBeAddedToAttachMenu,
            .canEdit, .isBusiness, .hasWebApp, .hasForum, .forumManagedByUser, .canManageBots, .isGuestChat, .isGuardBot, .forumSidebar
        ]

        XCTAssertEqual(UserInfoFlags().rawValue, 0)
        XCTAssertEqual(BotUserInfoFlags().rawValue, 0)
        XCTAssertEqual(userFlags.map(\.rawValue), [1, 2, 4, 8, 16, 32, 64, 128, 256])
        XCTAssertEqual(botFlags.map(\.rawValue), [1, 2, 8, 16, 32, 64, 128, 256, 512, 1024, 2048, 4096, 8192])
        XCTAssertEqual(BotUserInfoFlags.displayForumAsSidebar.rawValue, 8192)
        XCTAssertEqual(TelegramPeerUsername.Flags.isEditable.rawValue, 1)
        XCTAssertEqual(TelegramPeerUsername.Flags.isActive.rawValue, 2)
    }

    func testIdentityCopiesPreserveOtherFieldsAndLeaveOriginalUntouched() {
        let original = makeUser()
        let linked = PeerId(8_589_934_673)
        let updated = original.withUpdatedNames(firstName: "Lin", lastName: nil)
            .withUpdatedPhone(nil)
            .withUpdatedUsername("lin_new")
            .withUpdatedLinkedCommunityId(linked)
        let unlinked = updated.withUpdatedLinkedCommunityId(nil)

        XCTAssertFalse(original === updated)
        XCTAssertEqual(updated.firstName, "Lin")
        XCTAssertNil(updated.lastName)
        XCTAssertNil(updated.phone)
        XCTAssertEqual(updated.username, "lin_new")
        XCTAssertEqual(updated.containerPeerId, linked)
        XCTAssertNil(unlinked.linkedCommunityId)
        XCTAssertEqual(unlinked.username, "lin_new")
        XCTAssertEqual(updated.id, PeerId(420))
        XCTAssertEqual(updated.accessHash, .genericPublic(-9_000_000_000))
        XCTAssertEqual(updated.flags.rawValue, 17)
        XCTAssertEqual(updated.verificationIconFileId, 67)
        XCTAssertEqual(original.firstName, "Renée")
        XCTAssertEqual(original.lastName, "森")
        XCTAssertEqual(original.phone, "+12025550134")
        XCTAssertEqual(original.username, "legacy_name")
        XCTAssertNil(original.linkedCommunityId)
    }

    func testProfileCopiesSupportClearingOptionalsAndPreserveIdentity() {
        let original = makeUser()
        let avatar = TelegramMediaImageRepresentation(
            dimensions: PixelDimensions(width: 40, height: 50), resource: EmptyMediaResource(),
            progressiveSizes: [42], immediateThumbnailData: nil
        )
        let changed = original.withUpdatedPhoto([avatar])
            .withUpdatedEmojiStatus(PeerEmojiStatus(content: .emoji(fileId: 501), expirationDate: -4))
            .withUpdatedFlags([.isCloseFriend, .requireStars])
            .withUpdatedStoriesHidden(nil)
            .withUpdatedNameColor(.preset(.pink))
            .withUpdatedBackgroundEmojiId(nil)
            .withUpdatedProfileColor(nil)
            .withUpdatedProfileBackgroundEmojiId(502)

        XCTAssertEqual(changed.photo.first?.dimensions, PixelDimensions(width: 40, height: 50))
        XCTAssertEqual(changed.photo.first?.progressiveSizes, [42])
        XCTAssertEqual(changed.flags.rawValue, 288)
        XCTAssertNil(changed.storiesHidden)
        XCTAssertEqual(changed.nameColor, .preset(.pink))
        XCTAssertNil(changed.backgroundEmojiId)
        XCTAssertNil(changed.profileColor)
        XCTAssertEqual(changed.profileBackgroundEmojiId, 502)
        XCTAssertEqual(changed.associatedMediaIds, [MediaId(namespace: 5, id: 501), MediaId(namespace: 5, id: 502)])
        XCTAssertEqual(changed.timeoutAttribute, 0)
        XCTAssertEqual(changed.firstName, "Renée")
        XCTAssertEqual(changed.subscriberCount, 9)
        XCTAssertTrue(original.photo.isEmpty)
        XCTAssertNil(original.emojiStatus)
        XCTAssertEqual(original.flags.rawValue, 17)
        XCTAssertEqual(original.storiesHidden, true)
        XCTAssertEqual(original.backgroundEmojiId, 43)
        XCTAssertEqual(original.profileColor, .green)
        XCTAssertEqual(original.profileBackgroundEmojiId, 59)
    }

    func testPostboxDecodesLegacyAccessHashAndMissingFields() {
        let stored = PostboxEncoder()
        stored.encodeInt64(420, forKey: "i")
        stored.encodeInt64(-9_000_000_001, forKey: "ah")
        stored.encodeString("legacy_only", forKey: "un")
        stored.encodeBool(false, forKey: "sth")
        stored.encodeInt64(8_589_934_673, forKey: "lcid")

        let user = TelegramUser(decoder: PostboxDecoder(buffer: stored.makeReadBufferAndReset()))

        XCTAssertEqual(user.id, PeerId(420))
        XCTAssertEqual(user.accessHash, .personal(-9_000_000_001))
        XCTAssertEqual(user.username, "legacy_only")
        XCTAssertEqual(user.indexName, .personName(first: "", last: "", addressNames: ["legacy_only"], phoneNumber: nil))
        XCTAssertEqual(user.flags.rawValue, 0)
        XCTAssertEqual(user.storiesHidden, false)
        XCTAssertEqual(user.linkedCommunityId, PeerId(8_589_934_673))
        XCTAssertNil(user.firstName)
        XCTAssertNil(user.phone)
        XCTAssertNil(user.botInfo)
        XCTAssertNil(user.nameColor)
        XCTAssertTrue(user.usernames.isEmpty)
    }

    func testPostboxPreservesNestedFieldsAndUnknownFlagBits() {
        initializeAccountManagement()
        let user = makeUser(
            usernames: [TelegramPeerUsername(flags: [.isEditable, .isActive], username: "active_name")],
            botInfo: BotUserInfo(flags: [.hasAccessToChatHistory, .forumSidebar], inlinePlaceholder: "Search updates"),
            flags: UserInfoFlags(rawValue: 0x4000_0011),
            emojiStatus: PeerEmojiStatus(content: .emoji(fileId: 501), expirationDate: 876)
        )
        let encoder = PostboxEncoder()
        user.encode(encoder)
        let buffer = encoder.makeReadBufferAndReset()
        let fields = PostboxDecoder(buffer: buffer)
        let decoded = TelegramUser(decoder: PostboxDecoder(buffer: buffer))

        XCTAssertEqual(fields.decodeOptionalInt32ForKey("aht"), 1)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("fl"), 0x4000_0011)
        XCTAssertEqual(fields.decodeOptionalInt32ForKey("nclr"), 4)
        XCTAssertEqual(decoded.accessHash, .genericPublic(-9_000_000_000))
        XCTAssertEqual(decoded.username, "legacy_name")
        XCTAssertEqual(decoded.nameOrPhone, "Renée 森")
        XCTAssertEqual(decoded.flags.rawValue, 0x4000_0011)
        XCTAssertEqual(decoded.botInfo?.flags.rawValue, 8193)
        XCTAssertEqual(decoded.botInfo?.inlinePlaceholder, "Search updates")
        XCTAssertEqual(decoded.usernames.first?.username, "active_name")
        XCTAssertEqual(decoded.usernames.first?.flags.rawValue, 3)
        XCTAssertEqual(decoded.emojiStatus?.content, .emoji(fileId: 501))
        XCTAssertEqual(decoded.timeoutAttribute, 876)
        XCTAssertEqual(decoded.nameColor, .preset(.cyan))
        XCTAssertEqual(decoded.profileColor, .green)
        XCTAssertEqual(decoded.storiesHidden, true)
    }

    func testLegacyEmojiStatusDecodesAndReencodesAsTaggedContent() throws {
        let payload = Data(#"{"fileId":9007199254740995,"expirationDate":17}"#.utf8)
        let decoded = try JSONDecoder().decode(PeerEmojiStatus.self, from: payload)
        let encoded = try JSONEncoder().encode(decoded)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        let content = try XCTUnwrap(fields["content"] as? [String: Any])

        XCTAssertEqual(decoded.content, .emoji(fileId: 9_007_199_254_740_995))
        XCTAssertEqual(decoded.expirationDate, 17)
        XCTAssertNil(fields["fileId"])
        XCTAssertEqual(content["discriminator"] as? Int, 0)
        XCTAssertEqual(content["fileId"] as? Int64, 9_007_199_254_740_995)
        XCTAssertEqual(fields["expirationDate"] as? Int, 17)
    }

    private func makeUser(
        firstName: String? = "Renée", lastName: String? = "森", phone: String? = "+12025550134",
        usernames: [TelegramPeerUsername] = [], botInfo: BotUserInfo? = nil,
        flags: UserInfoFlags = [.isVerified, .isPremium], emojiStatus: PeerEmojiStatus? = nil
    ) -> TelegramUser {
        TelegramUser(
            id: PeerId(420), accessHash: .genericPublic(-9_000_000_000),
            firstName: firstName, lastName: lastName, username: "legacy_name", phone: phone, photo: [],
            botInfo: botInfo, restrictionInfo: nil, flags: flags, emojiStatus: emojiStatus,
            usernames: usernames, storiesHidden: true, nameColor: .preset(.cyan), backgroundEmojiId: 43,
            profileColor: .green, profileBackgroundEmojiId: 59, subscriberCount: 9, verificationIconFileId: 67
        )
    }
}
