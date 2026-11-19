import CoreGraphics
import XCTest
@testable import ProfileModel

final class ProfileBadgeTests: XCTestCase {
    private func badges(verified: Bool = false, fake: Bool = false, scam: Bool = false, emojiStatus: Int64? = nil, premium: Bool = false, premiumEnabled: Bool = true, ownPeer: Bool = false, suspicious: Bool = false, verificationIcon: Int64? = nil) -> ProfileBadges {
        return profileBadges(isVerified: verified, isFake: fake, isScam: scam, emojiStatusFileId: emojiStatus, isPremium: premium, isPremiumEnabled: premiumEnabled, isOwnPeer: ownPeer, isSuspiciousPeer: suspicious, verificationIconFileId: verificationIcon)
    }

    // Today's header has three slots (B §1, `PeerInfoHeaderNode`): the verification icon left of the name, then the
    // emoji status and the credibility mark right of it.

    func test_badges_none() {
        XCTAssertEqual(badges(), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: nil, credibility: nil))
    }

    func test_badges_fakeBeforeScamBeforeEmojiStatusBeforePremium() {
        // Fake and scam take the chain: no emoji status beside them.
        XCTAssertEqual(badges(fake: true, scam: true, emojiStatus: 7, premium: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: nil, credibility: .fake))
        XCTAssertEqual(badges(scam: true, emojiStatus: 7, premium: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: nil, credibility: .scam))
        // An emoji status takes the place of the Premium star.
        XCTAssertEqual(badges(emojiStatus: 7, premium: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: 7, credibility: nil))
        XCTAssertEqual(badges(premium: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: nil, credibility: .premium))
    }

    func test_badges_premiumHiddenWhenPremiumDisabled() {
        XCTAssertNil(badges(premium: true, premiumEnabled: false).credibility)
    }

    func test_badges_verifiedKeepsTheEmojiStatus() {
        // Verified overrides only the credibility mark.
        XCTAssertEqual(badges(verified: true, emojiStatus: 7, premium: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: 7, credibility: .verified))
        XCTAssertEqual(badges(verified: true, fake: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: nil, credibility: .verified))
    }

    func test_badges_verificationIconLeft() {
        XCTAssertEqual(badges(emojiStatus: 7, verificationIcon: 9), ProfileBadges(verificationIconFileId: 9, emojiStatusFileId: 7, credibility: nil))
    }

    func test_badges_ownPeer() {
        // Nothing for the own peer outside Settings; verified still shows.
        XCTAssertEqual(badges(fake: true, emojiStatus: 7, premium: true, ownPeer: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: nil, credibility: nil))
        XCTAssertEqual(badges(verified: true, ownPeer: true).credibility, .verified)
    }

    func test_badges_suspiciousPeer_hidesEmojiStatus() {
        XCTAssertEqual(badges(emojiStatus: 7, premium: true, suspicious: true), ProfileBadges(verificationIconFileId: nil, emojiStatusFileId: nil, credibility: .premium))
    }

    func test_nameShift_threeIcons() {
        // A 200 pt line with a 24 pt icon on the left (+4) and two on the right (24 + 6, 30 + 4): the group
        // 28 + 200 + 64 centres on 201, so the line starts at 201 - 146 + 28.
        XCTAssertEqual(profileNameLineMinX(lineWidth: 200.0, leftRoom: 28.0, rightRoom: 64.0, centerX: 201.0), 83.0)
    }

    func test_badges_402Portrait_singleMark_unchanged() {
        // One mark on the right, none on the left: today's v2 placement (the line and its room centred).
        XCTAssertEqual(profileNameLineMinX(lineWidth: 200.0, leftRoom: 0.0, rightRoom: 30.0, centerX: 201.0), 86.0)
    }

    func test_rgb24_negativeInt32_masksTo24Bits() {
        let c = ProfileRGB(rgb24: Int32(bitPattern: 0xFFCA70C6))
        XCTAssertEqual(c, ProfileRGB(r: CGFloat(0xCA) / 255.0, g: CGFloat(0x70) / 255.0, b: CGFloat(0xC6) / 255.0))
        XCTAssertEqual(ProfileRGB(rgb24: 0x9662D4), ProfileRGB(r: CGFloat(0x96) / 255.0, g: CGFloat(0x62) / 255.0, b: CGFloat(0xD4) / 255.0))
    }

    // A tap on the emoji status or the Premium star: a collectible opens its gift, another status the intro with it,
    // the star the plain intro. A status the header hides (a suspicious peer's) is never revealed by the tap.
    func test_badgeTap_hiddenCollectible_opensThePlainIntro() {
        XCTAssertEqual(profileBadgeTap(shownEmojiStatusFileId: nil, uniqueGiftSlug: "ring-1"), .premiumIntro(emojiStatusFileId: nil))
    }

    func test_badgeTap_shownCollectible_opensItsGift() {
        XCTAssertEqual(profileBadgeTap(shownEmojiStatusFileId: 7, uniqueGiftSlug: "ring-1"), .uniqueGift(slug: "ring-1"))
    }

    func test_badgeTap_shownEmojiStatus_opensTheIntroWithIt() {
        XCTAssertEqual(profileBadgeTap(shownEmojiStatusFileId: 7, uniqueGiftSlug: nil), .premiumIntro(emojiStatusFileId: 7))
    }

}
