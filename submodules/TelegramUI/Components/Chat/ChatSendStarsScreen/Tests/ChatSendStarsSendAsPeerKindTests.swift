import XCTest
import TelegramCore
@testable import ChatSendStarsScreen

private func userId(_ id: Int64) -> EnginePeer.Id {
    return EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(id))
}

private func user(_ id: Int64) -> EnginePeer {
    return .user(TelegramUser(
        id: userId(id),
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
    ))
}

private func channel(_ id: Int64, info: TelegramChannelInfo) -> EnginePeer {
    return .channel(TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(id)), accessHash: nil, title: "C\(id)", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil))
}

final class ChatSendStarsSendAsPeerKindTests: XCTestCase {
    func testAccountPeerIsPersonal() {
        XCTAssertEqual(chatSendStarsSendAsPeerKind(user(1), accountPeerId: userId(1)), .personal)
    }

    func testBroadcastChannelIsChannel() {
        let peer = channel(10, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])))
        XCTAssertEqual(chatSendStarsSendAsPeerKind(peer, accountPeerId: userId(1)), .channel)
    }

    // A discussion group is a megagroup: a channel peer whose info is `.group`.
    func testMegagroupIsGroup() {
        let peer = channel(11, info: .group(TelegramChannelGroupInfo(flags: [])))
        XCTAssertEqual(chatSendStarsSendAsPeerKind(peer, accountPeerId: userId(1)), .group)
    }

    func testLegacyGroupIsGroup() {
        let peer: EnginePeer = .legacyGroup(TelegramGroup(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: EnginePeer.Id.Id._internalFromInt64Value(12)), title: "G", photo: [], participantCount: 1, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0))
        XCTAssertEqual(chatSendStarsSendAsPeerKind(peer, accountPeerId: userId(1)), .group)
    }

    func testOtherUserKeepsBotLabel() {
        XCTAssertEqual(chatSendStarsSendAsPeerKind(user(2), accountPeerId: userId(1)), .bot)
    }
}
