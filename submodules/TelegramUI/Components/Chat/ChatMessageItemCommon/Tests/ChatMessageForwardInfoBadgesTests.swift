import XCTest
import UIKit
import Postbox
import TelegramCore
import ChatMessageItemCommon

/// A forward header's name line badges its source as a bubble's author line does: the third-party verification icon
/// left of the name (after the avatar), the verified check right of it, both the 16pt compact check's size, 3pt from
/// the name.
final class ChatMessageForwardInfoBadgesTests: XCTestCase {
    private let nameFrame = CGRect(x: 20.0, y: 17.0, width: 120.0, height: 17.0)

    private func channel(flags: TelegramChannelFlags = TelegramChannelFlags(), verificationIconFileId: Int64? = nil) -> EnginePeer {
        return EnginePeer(makeChannel(id: 7, info: .broadcast(TelegramChannelBroadcastInfo(flags: TelegramChannelBroadcastFlags())), flags: flags, verificationIconFileId: verificationIconFileId))
    }

    func testMetricsMatchVerifiedCheck() {
        XCTAssertEqual(ChatMessageForwardInfoBadges.iconSize, CGSize(width: 16.0, height: 16.0))
        XCTAssertEqual(ChatMessageForwardInfoBadges.spacing, 3.0)
    }

    func testVerifiedChannelGetsCheck() {
        let content = ChatMessageForwardInfoBadges.content(peer: self.channel(flags: [.isVerified]), hasNameLine: true)
        XCTAssertTrue(content.isVerified)
        XCTAssertNil(content.verificationIconFileId)
    }

    func testVerifiedUserGetsCheck() {
        let user = makeUser(id: 5)
        let verifiedUser = TelegramUser(id: user.id, accessHash: nil, firstName: user.firstName, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [.isVerified], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        XCTAssertTrue(ChatMessageForwardInfoBadges.content(peer: EnginePeer(verifiedUser), hasNameLine: true).isVerified)
        XCTAssertFalse(ChatMessageForwardInfoBadges.content(peer: EnginePeer(user), hasNameLine: true).isVerified)
    }

    func testThirdPartyVerificationIcon() {
        let content = ChatMessageForwardInfoBadges.content(peer: self.channel(verificationIconFileId: 42), hasNameLine: true)
        XCTAssertFalse(content.isVerified)
        XCTAssertEqual(content.verificationIconFileId, 42)
    }

    /// The scam and fake labels already take the check's place, as on a bubble's author line.
    func testScamAndFakeHaveNoCheck() {
        XCTAssertFalse(ChatMessageForwardInfoBadges.content(peer: self.channel(flags: [.isVerified, .isScam]), hasNameLine: true).isVerified)
        XCTAssertFalse(ChatMessageForwardInfoBadges.content(peer: self.channel(flags: [.isVerified, .isFake]), hasNameLine: true).isVerified)
    }

    /// A hidden sender (an author name without a peer) and a header without a name line (a PSA's, whose title holds the
    /// name) carry no badges.
    func testNoPeerOrNoNameLineHasNoBadges() {
        XCTAssertEqual(ChatMessageForwardInfoBadges.content(peer: nil, hasNameLine: true), ChatMessageForwardInfoBadges.Content(verificationIconFileId: nil, isVerified: false))
        let peer = self.channel(flags: [.isVerified], verificationIconFileId: 42)
        XCTAssertEqual(ChatMessageForwardInfoBadges.content(peer: peer, hasNameLine: false), ChatMessageForwardInfoBadges.Content(verificationIconFileId: nil, isVerified: false))
    }

    func testWidths() {
        let none = ChatMessageForwardInfoBadges.Content(verificationIconFileId: nil, isVerified: false)
        XCTAssertEqual(ChatMessageForwardInfoBadges.leadingWidth(none), 0.0)
        XCTAssertEqual(ChatMessageForwardInfoBadges.trailingWidth(none), 0.0)
        let both = ChatMessageForwardInfoBadges.Content(verificationIconFileId: 42, isVerified: true)
        XCTAssertEqual(ChatMessageForwardInfoBadges.leadingWidth(both), 19.0)
        XCTAssertEqual(ChatMessageForwardInfoBadges.trailingWidth(both), 19.0)
    }

    func testNoBadgesKeepName() {
        let layout = ChatMessageForwardInfoBadges.layout(content: ChatMessageForwardInfoBadges.Content(verificationIconFileId: nil, isVerified: false), nameFrame: self.nameFrame, viaWidth: 30.0)
        XCTAssertEqual(layout.name, self.nameFrame)
        XCTAssertNil(layout.verificationIcon)
        XCTAssertNil(layout.verifiedCheck)
    }

    /// The check follows the name (and a "via @bot" after it), centred on the name's line.
    func testCheckFollowsNameAndVia() {
        let content = ChatMessageForwardInfoBadges.Content(verificationIconFileId: nil, isVerified: true)
        let layout = ChatMessageForwardInfoBadges.layout(content: content, nameFrame: self.nameFrame, viaWidth: 0.0)
        XCTAssertEqual(layout.name, self.nameFrame)
        XCTAssertEqual(layout.verifiedCheck, CGRect(x: 143.0, y: 17.0, width: 16.0, height: 16.0))

        let viaLayout = ChatMessageForwardInfoBadges.layout(content: content, nameFrame: self.nameFrame, viaWidth: 30.0)
        XCTAssertEqual(viaLayout.verifiedCheck?.minX, 173.0)
    }

    /// The third-party icon takes the name's place and the name follows it; the check follows the moved name.
    func testIconLeadsName() {
        let content = ChatMessageForwardInfoBadges.Content(verificationIconFileId: 42, isVerified: true)
        let layout = ChatMessageForwardInfoBadges.layout(content: content, nameFrame: self.nameFrame, viaWidth: 0.0)
        XCTAssertEqual(layout.verificationIcon, CGRect(x: 20.0, y: 17.0, width: 16.0, height: 16.0))
        XCTAssertEqual(layout.name, self.nameFrame.offsetBy(dx: 19.0, dy: 0.0))
        XCTAssertEqual(layout.verifiedCheck?.minX, 162.0)
    }
}
