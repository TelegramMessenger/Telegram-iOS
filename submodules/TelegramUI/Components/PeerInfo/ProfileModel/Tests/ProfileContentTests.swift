import CoreGraphics
import XCTest
@testable import ProfileModel

final class ProfileContentTests: XCTestCase {
    private func snapshot(
        isContact: Bool = true,
        isSupport: Bool = false,
        isDeleted: Bool = false,
        isBot: Bool = false,
        isFake: Bool = false,
        isScam: Bool = false,
        isBlocked: Bool = false,
        phone: String? = "+44 20 7946 0958",
        usernames: ProfileUsernames? = ProfileUsernames(main: "peter", additional: ["pete"]),
        birthday: ProfileBirthday? = ProfileBirthday(text: "Jun 10, 1990 (36 years old)", isToday: false),
        about: String? = "Hello",
        note: String? = nil,
        headerHasMore: Bool = true,
        canReport: Bool = true,
        hasEncryptionKey: Bool = false
    ) -> ProfileSnapshot {
        return ProfileSnapshot(
            title: "Peter",
            statusText: "online",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [.message, .call, .mute(isMuted: false), .more],
            isContact: isContact,
            isSupport: isSupport,
            isDeleted: isDeleted,
            isBot: isBot,
            isFake: isFake,
            isScam: isScam,
            isBlocked: isBlocked,
            phone: phone,
            usernames: usernames,
            birthday: birthday,
            about: about,
            note: note,
            headerHasMore: headerHasMore,
            canReport: canReport,
            hasEncryptionKey: hasEncryptionKey
        )
    }

    func test_contact_hasInfoRows_noActionRows() {
        let c = profileContent(snapshot(note: "met at the conference"))
        XCTAssertEqual(c.infoRows, [
            .phone("+44 20 7946 0958", isAnonymous: false),
            .username(main: "peter", additional: ["pete"]),
            .birthday("Jun 10, 1990 (36 years old)", isToday: false),
            .bio("Hello"),
            .note("met at the conference"),
        ])
        XCTAssertEqual(c.actionRows, [])
    }

    func test_nonContact_addAndBlock() {
        let c = profileContent(snapshot(isContact: false, phone: nil, birthday: nil))
        XCTAssertEqual(c.infoRows, [.username(main: "peter", additional: ["pete"]), .bio("Hello")])
        XCTAssertEqual(c.actionRows, [.addToContacts, .block])
    }

    func test_secretChatNonContact_reportRowAndEncryptionKey() {
        let c = profileContent(snapshot(isContact: false, phone: nil, birthday: nil, about: nil, headerHasMore: false, canReport: true, hasEncryptionKey: true))
        XCTAssertEqual(c.infoRows, [.username(main: "peter", additional: ["pete"])])
        XCTAssertEqual(c.actionRows, [.addToContacts, .block, .report, .encryptionKey])
    }

    func test_secretChatContact_encryptionKeyOnly() {
        let c = profileContent(snapshot(hasEncryptionKey: true))
        XCTAssertEqual(c.actionRows, [.encryptionKey])
    }

    func test_blocked_unblockInsteadOfBlock() {
        let nonContact = profileContent(snapshot(isContact: false, isBlocked: true))
        XCTAssertEqual(nonContact.actionRows, [.addToContacts, .unblock])
        let contact = profileContent(snapshot(isBlocked: true))
        XCTAssertEqual(contact.actionRows, [.unblock])
    }

    func test_support_noBlockNoReport() {
        let c = profileContent(snapshot(isContact: false, isSupport: true, headerHasMore: false, canReport: false))
        XCTAssertEqual(c.actionRows, [.addToContacts])
    }

    func test_bot_noAddNoBlock() {
        let c = profileContent(snapshot(isContact: false, isBot: true, canReport: false))
        XCTAssertEqual(c.actionRows, [])
        let blocked = profileContent(snapshot(isContact: false, isBot: true, isBlocked: true, canReport: false))
        XCTAssertEqual(blocked.actionRows, [.unblock])
    }

    func test_fake_replacesBio() {
        let c = profileContent(snapshot(isFake: true, isScam: true, note: "a note"))
        XCTAssertEqual(c.infoRows, [
            .phone("+44 20 7946 0958", isAnonymous: false),
            .username(main: "peter", additional: ["pete"]),
            .birthday("Jun 10, 1990 (36 years old)", isToday: false),
            .fakeWarning,
        ])
    }

    func test_scam_replacesBio() {
        let c = profileContent(snapshot(isScam: true, note: "a note"))
        XCTAssertEqual(c.infoRows, [
            .phone("+44 20 7946 0958", isAnonymous: false),
            .username(main: "peter", additional: ["pete"]),
            .birthday("Jun 10, 1990 (36 years old)", isToday: false),
            .scamWarning,
        ])
    }

    func test_emptyAboutAndNote_noBioNoNoteRows() {
        let c = profileContent(snapshot(usernames: nil, birthday: nil, about: "", note: ""))
        XCTAssertEqual(c.infoRows, [.phone("+44 20 7946 0958", isAnonymous: false)])
    }

    func test_anonymousNumber() {
        let c = profileContent(snapshot(phone: "+888 0318 3796", usernames: nil, birthday: nil, about: nil))
        XCTAssertEqual(c.infoRows, [.phone("+888 0318 3796", isAnonymous: true)])
    }

    func test_birthdayToday() {
        let c = profileContent(snapshot(phone: nil, usernames: nil, birthday: ProfileBirthday(text: "Nov 10", isToday: true), about: nil))
        XCTAssertEqual(c.infoRows, [.birthday("Nov 10", isToday: true)])
    }

    func test_deleted_noInfoRows_todaysActionRows() {
        // Today's list has no deleted-account check: a deleted non-contact gets Add to Contacts and Block, and no
        // Report (peerInfoCanReportUser is false for a deleted user).
        let c = profileContent(snapshot(isContact: false, isDeleted: true, phone: nil, usernames: nil, birthday: nil, about: nil, note: nil, canReport: false))
        XCTAssertEqual(c.infoRows, [])
        XCTAssertEqual(c.actionRows, [.addToContacts, .block])
    }

    func test_reactionMode_replacesBlockReportAndKey_keepsAddContact() {
        var s = snapshot(isContact: false, isBlocked: true, headerHasMore: false, canReport: true, hasEncryptionKey: true)
        s.reaction = ProfileReactionState(canDeleteReaction: true)
        XCTAssertEqual(profileContent(s).actionRows, [.addToContacts, .deleteReaction, .banAndReportReaction])
    }

    func test_reactionMode_deleteOnlyWhenAllowed() {
        var s = snapshot()
        s.reaction = ProfileReactionState(canDeleteReaction: false)
        XCTAssertEqual(profileContent(s).actionRows, [.banAndReportReaction])
    }

    func test_leadingCards_todaysOrder() {
        // A §2.1.1: unofficial, community, calls, personal channel.
        var s = snapshot()
        XCTAssertEqual(profileContent(s).leadingCards, [])
        let calls = [
            ProfileCallEntry(timestamp: 100, kind: .outgoing, isVideo: false, isConference: false),
            ProfileCallEntry(timestamp: 200, kind: .missed, isVideo: true, isConference: false)
        ]
        s.isUnofficialRisk = true
        s.callEntries = calls
        s.hasCommunity = true
        s.hasPersonalChannel = true
        XCTAssertEqual(profileContent(s).leadingCards, [.unofficialWarning, .community, .calls(calls), .personalChannel])
    }

    func test_businessRows_afterTheNote() {
        var s = snapshot(note: "Met at the conference")
        s.hasBusinessHours = true
        s.location = ProfileLocationFacts(address: "Main St 1", hasCoordinates: true)
        XCTAssertEqual(Array(profileContent(s).infoRows.suffix(3)), [.note("Met at the conference"), .businessHours, .location(address: "Main St 1", hasMap: true)])
    }

    func test_businessRows_afterAFakeWarning() {
        var s = snapshot(isFake: true, note: "A note")
        s.hasBusinessHours = true
        s.location = ProfileLocationFacts(address: "Main St 1", hasCoordinates: false)
        let rows = profileContent(s).infoRows
        XCTAssertEqual(Array(rows.suffix(3)), [.fakeWarning, .businessHours, .location(address: "Main St 1", hasMap: false)])
        XCTAssertFalse(rows.contains(.bio("Hello")))
        XCTAssertFalse(rows.contains(.note("A note")))
    }

    func test_verificationFooter_notInReactionMode() {
        var s = snapshot()
        XCTAssertFalse(profileContent(s).showsVerificationFooter)
        s.hasVerification = true
        XCTAssertTrue(profileContent(s).showsVerificationFooter)
        s.reaction = ProfileReactionState(canDeleteReaction: false)
        XCTAssertFalse(profileContent(s).showsVerificationFooter)
    }

    func test_wallet_threshold() {
        // 0.1 TON, in nano-TON (today's `balance >= 100_000_000`).
        XCTAssertFalse(profileShowsWalletBalance(balanceNano: nil))
        XCTAssertFalse(profileShowsWalletBalance(balanceNano: 99_999_999))
        XCTAssertTrue(profileShowsWalletBalance(balanceNano: 100_000_000))
    }

    func test_hiddenStatusBadge_premiumDisabled() {
        XCTAssertTrue(profileShowsHiddenStatusBadge(isHiddenStatus: true, isPremiumDisabled: false))
        XCTAssertFalse(profileShowsHiddenStatusBadge(isHiddenStatus: true, isPremiumDisabled: true))
        XCTAssertFalse(profileShowsHiddenStatusBadge(isHiddenStatus: false, isPremiumDisabled: false))
    }

    func test_hiddenCommunityStatus_keepsTheFirstComponent() {
        XCTAssertEqual(profileHiddenCommunityStatusText("last seen recently, 3 mutual"), "last seen recently")
        XCTAssertEqual(profileHiddenCommunityStatusText("online"), "online")
    }

    func test_channelAvatarAction_prefersTheCommunity() {
        XCTAssertEqual(profileChannelAvatarAction(hasCommunity: true, hasStories: true), .community)
        XCTAssertEqual(profileChannelAvatarAction(hasCommunity: true, hasStories: false), .community)
        XCTAssertEqual(profileChannelAvatarAction(hasCommunity: false, hasStories: true), .stories)
        XCTAssertNil(profileChannelAvatarAction(hasCommunity: false, hasStories: false))
    }

    func test_confetti_decidesOnceOnTheFirstBirthday() {
        // Today's decides once per screen, on the first data that has a birthday, whether or not it is today.
        XCTAssertTrue(profileBirthdayConfettiDecision(hasBirthday: false, isToday: false, alreadyDecided: false, isOwnProfile: false) == (false, false))
        XCTAssertTrue(profileBirthdayConfettiDecision(hasBirthday: true, isToday: true, alreadyDecided: false, isOwnProfile: false) == (true, true))
        XCTAssertTrue(profileBirthdayConfettiDecision(hasBirthday: true, isToday: false, alreadyDecided: false, isOwnProfile: false) == (true, false))
        // Never on the account's own profiles (Saved Messages, My Profile: today's `!isMyProfile && !isMediaOnly`, PIS:6475;
        // 7a review I3).
        XCTAssertTrue(profileBirthdayConfettiDecision(hasBirthday: true, isToday: true, alreadyDecided: false, isOwnProfile: true) == (true, false))
        XCTAssertTrue(profileBirthdayConfettiDecision(hasBirthday: true, isToday: true, alreadyDecided: true, isOwnProfile: false) == (false, false))
    }
}
