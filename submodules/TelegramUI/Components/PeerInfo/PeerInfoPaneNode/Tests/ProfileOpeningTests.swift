import XCTest
import Postbox
import TelegramCore
import PeerInfoPaneNode

/// Opening a profile asynchronously (2026-11-12): only the latest open pushes (a double tap opens one profile), and the
/// peers that have a profile screen at all (a community opens its chat instead).
final class ProfileOpeningTests: XCTestCase {
    func test_latestOnlyGate_onlyTheLastBeginIsCurrent() {
        var gate = ProfileLatestOnlyGate()
        let first = gate.begin()
        let second = gate.begin()
        XCTAssertFalse(gate.isCurrent(first))
        XCTAssertTrue(gate.isCurrent(second))
    }

    func test_peerHasInfoController() {
        let user = makeUser(id: 2)
        XCTAssertTrue(profilePeerHasInfoScreen(.user(user)))
        let secretChat = TelegramSecretChat(
            id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(10)),
            creationDate: 0,
            regularPeerId: user.id,
            accessHash: 0,
            role: .creator,
            embeddedState: .active,
            messageAutoremoveTimeout: nil
        )
        XCTAssertTrue(profilePeerHasInfoScreen(.secretChat(secretChat)))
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
        XCTAssertTrue(profilePeerHasInfoScreen(.legacyGroup(group)))
        XCTAssertTrue(profilePeerHasInfoScreen(.channel(makeChannel(id: 20))))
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
        XCTAssertFalse(profilePeerHasInfoScreen(.community(community)))
    }
}

private func makeUser(id: Int64) -> TelegramUser {
    return TelegramUser(
        id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: nil,
        firstName: "U\(id)",
        lastName: nil,
        username: nil,
        phone: nil,
        photo: [],
        botInfo: nil,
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

private func makeChannel(id: Int64) -> TelegramChannel {
    return TelegramChannel(
        id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(id)),
        accessHash: nil,
        title: "C\(id)",
        username: nil,
        photo: [],
        creationDate: 0,
        version: 0,
        participationStatus: .member,
        info: .group(TelegramChannelGroupInfo(flags: TelegramChannelGroupFlags())),
        flags: [],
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
