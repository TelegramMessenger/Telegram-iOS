import XCTest
import Postbox
import TelegramCore
import PeerInfoPaneNode

/// The kind a peer is classified as (`ProfileV2Kind`): every kind opens the v2 screen since slice 10; a community has
/// no profile.
final class ProfileV2RoutingTests: XCTestCase {
    private let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))

    func test_kind_user() {
        XCTAssertEqual(ProfileV2Kind(peer: .user(makeUser(id: 2)), accountPeerId: self.accountId), .user)
    }

    func test_kind_bot() {
        let bot = makeUser(id: 3, botInfo: BotUserInfo(flags: BotUserInfoFlags(), inlinePlaceholder: nil))
        XCTAssertEqual(ProfileV2Kind(peer: .user(bot), accountPeerId: self.accountId), .bot)
    }

    /// Slice 4a: the viewer's own bot (`.canEdit`) is its own kind, so 4a takes over other bots and leaves own bots to 4b.
    func test_kind_ownBot() {
        let ownBot = makeUser(id: 4, botInfo: BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil))
        XCTAssertEqual(ProfileV2Kind(peer: .user(ownBot), accountPeerId: self.accountId), .ownBot)
    }

    func test_kind_accountPeer() {
        XCTAssertEqual(ProfileV2Kind(peer: .user(makeUser(id: 1)), accountPeerId: self.accountId), .accountPeer)
    }

    func test_kind_secretChat() {
        let secretChat = TelegramSecretChat(
            id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(10)),
            creationDate: 0,
            regularPeerId: makeUser(id: 2).id,
            accessHash: 0,
            role: .creator,
            embeddedState: .active,
            messageAutoremoveTimeout: nil
        )
        XCTAssertEqual(ProfileV2Kind(peer: .secretChat(secretChat), accountPeerId: self.accountId), .secretChat)
    }

    func test_kind_legacyGroup() {
        let group = TelegramGroup(
            id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(51)),
            title: "G",
            photo: [],
            participantCount: 2,
            role: .member,
            membership: .Member,
            flags: TelegramGroupFlags(),
            defaultBannedRights: nil,
            migrationReference: nil,
            creationDate: 0,
            version: 0
        )
        XCTAssertEqual(ProfileV2Kind(peer: .legacyGroup(group), accountPeerId: self.accountId), .legacyGroup)
    }

    func test_kind_supergroupAndForum_areGroup() {
        XCTAssertEqual(ProfileV2Kind(peer: .channel(makeChannel(id: 20, flags: [], isBroadcast: false)), accountPeerId: self.accountId), .group)
        XCTAssertEqual(ProfileV2Kind(peer: .channel(makeChannel(id: 21, flags: [.isForum], isBroadcast: false)), accountPeerId: self.accountId), .group)
    }

    func test_kind_broadcast_isChannel() {
        XCTAssertEqual(ProfileV2Kind(peer: .channel(makeChannel(id: 30, flags: [], isBroadcast: true)), accountPeerId: self.accountId), .channel)
    }

    /// A channel's direct messages (slice 6a): a kind of its own, on today's screen until 6d.
    func test_kind_monoforum() {
        XCTAssertEqual(ProfileV2Kind(peer: .channel(makeChannel(id: 31, flags: [.isMonoforum], isBroadcast: false)), accountPeerId: self.accountId), .monoforum)
    }

    /// A community has no peer info screen today (today's factory returned nil for it), so it has no kind.
    func test_kind_community_hasNoKind() {
        let community = TelegramCommunity(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(40)),
            accessHash: nil,
            title: "Community",
            photo: [],
            creationDate: 0,
            participationStatus: .member,
            flags: TelegramCommunityFlags(),
            collapsedInDialogs: nil,
            adminRights: nil,
            defaultBannedRights: nil
        )
        XCTAssertNil(ProfileV2Kind(peer: .community(community), accountPeerId: self.accountId))
    }
}

private func makeUser(id: Int64, botInfo: BotUserInfo? = nil) -> TelegramUser {
    return TelegramUser(
        id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: nil,
        firstName: "U\(id)",
        lastName: nil,
        username: nil,
        phone: nil,
        photo: [],
        botInfo: botInfo,
        restrictionInfo: nil,
        flags: UserInfoFlags(),
        emojiStatus: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        subscriberCount: nil,
        verificationIconFileId: nil
    )
}

private func makeChannel(id: Int64, flags: TelegramChannelFlags, isBroadcast: Bool) -> TelegramChannel {
    return TelegramChannel(
        id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: nil,
        title: "C\(id)",
        username: nil,
        photo: [],
        creationDate: 0,
        version: 0,
        participationStatus: .member,
        info: isBroadcast ? .broadcast(TelegramChannelBroadcastInfo(flags: TelegramChannelBroadcastFlags())) : .group(TelegramChannelGroupInfo(flags: TelegramChannelGroupFlags())),
        flags: flags,
        restrictionInfo: nil,
        adminRights: nil,
        bannedRights: nil,
        defaultBannedRights: nil,
        usernames: [],
        storiesHidden: nil,
        nameColor: nil,
        backgroundEmojiId: nil,
        profileColor: nil,
        profileBackgroundEmojiId: nil,
        emojiStatus: nil,
        approximateBoostLevel: nil,
        subscriptionUntilDate: nil,
        verificationIconFileId: nil,
        sendPaidMessageStars: nil,
        linkedMonoforumId: nil
    )
}
