import XCTest
import Postbox
@testable import TelegramCore

/// Removing a chat or a bot from its community (`TelegramEngine.Peers.unlinkCommunityPeer`): the server's answer carries
/// no updated peer, so the local link is cleared from the peer itself, a bot's as a channel's.
final class CommunityUnlinkTests: XCTestCase {
    private let communityId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(77))

    private func bot(linkedCommunityId: PeerId?) -> TelegramUser {
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(42)), accessHash: nil, firstName: "Bot", lastName: nil, username: "testbot", phone: nil, photo: [], botInfo: BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil, linkedCommunityId: linkedCommunityId)
    }

    private func channel(linkedCommunityId: PeerId?) -> TelegramChannel {
        return TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1234)), accessHash: nil, title: "Channel", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .broadcast(TelegramChannelBroadcastInfo(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: linkedCommunityId)
    }

    func testUnlinkClearsABotsLink() {
        let unlinked = communityUnlinkedPeer(self.bot(linkedCommunityId: self.communityId)) as? TelegramUser
        XCTAssertNotNil(unlinked)
        XCTAssertNil(unlinked?.linkedCommunityId)
        XCTAssertEqual(unlinked?.firstName, "Bot")
        XCTAssertEqual(unlinked?.botInfo?.flags.contains(.canEdit), true)
    }

    func testUnlinkClearsAChannelsLink() {
        let unlinked = communityUnlinkedPeer(self.channel(linkedCommunityId: self.communityId)) as? TelegramChannel
        XCTAssertNotNil(unlinked)
        XCTAssertNil(unlinked?.linkedCommunityId)
    }

    func testUnlinkLeavesOtherPeersAlone() {
        let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(5)), title: "Group", photo: [], participantCount: 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
        XCTAssertNil(communityUnlinkedPeer(group))
    }
}
