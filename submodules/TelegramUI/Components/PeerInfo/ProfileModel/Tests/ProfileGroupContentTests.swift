import CoreGraphics
import XCTest
@testable import ProfileModel

/// A group's rows (slice 5a), as today's (M §3, `PeerInfoProfileItems.swift:630-961`): the community card first, then the
/// link, the description (or a fake or scam warning) and the verification comment, then Balance and Group Settings for a
/// supergroup's admins, then Add Members and the short member list.
final class ProfileGroupContentTests: XCTestCase {
    private func snapshot(isFake: Bool = false, isScam: Bool = false, hasVerification: Bool = false, group: ProfileGroupSnapshot) -> ProfileSnapshot {
        var s = ProfileSnapshot(
            title: "Group",
            statusText: "12 members",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [.mute(isMuted: false), .search, .leave, .more],
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: isFake,
            isScam: isScam,
            isBlocked: false,
            phone: nil,
            usernames: nil,
            birthday: nil,
            about: nil,
            note: nil,
            headerHasMore: true,
            canReport: false,
            hasEncryptionKey: false
        )
        s.hasVerification = hasVerification
        s.group = group
        return s
    }

    private func members(_ section: ProfileSection?) -> [ProfileSectionRow] {
        return section?.rows ?? []
    }

    func test_groupContent_publicGroupRowsInOrder() {
        let group = ProfileGroupSnapshot(link: ProfileUsernames(main: "group", additional: ["other"]), description: "About us")
        let c = profileContent(snapshot(hasVerification: true, group: group))
        XCTAssertEqual(c.infoRows, [.groupLink(main: "group", additional: ["other"]), .groupDescription("About us")])
        XCTAssertEqual(c.infoFooter, .verification)
        XCTAssertEqual(c.leadingCards, [])
        XCTAssertFalse(c.showsVerificationFooter)
    }

    func test_groupContent_fakeWarningReplacesDescription() {
        let c = profileContent(snapshot(isFake: true, group: ProfileGroupSnapshot(description: "About us")))
        XCTAssertEqual(c.infoRows, [.fakeGroupWarning(canCopy: true)])
    }

    func test_groupContent_scamWarningReplacesDescription() {
        let c = profileContent(snapshot(isScam: true, group: ProfileGroupSnapshot(description: "About us")))
        XCTAssertEqual(c.infoRows, [.scamGroupWarning(canCopy: true)])
        XCTAssertEqual(profileContent(snapshot(isScam: true, group: ProfileGroupSnapshot(description: nil))).infoRows, [.scamGroupWarning(canCopy: false)])
    }

    /// Today's description row waits for the cached data, the warnings too (`PeerInfoProfileItems.swift:724`).
    func test_groupContent_noDescriptionBeforeCachedData() {
        let c = profileContent(snapshot(isFake: true, group: ProfileGroupSnapshot(hasCachedData: false, description: "About us")))
        XCTAssertEqual(c.infoRows, [])
    }

    func test_groupContent_emptyDescriptionIsNoRow() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(description: "")))
        XCTAssertEqual(c.infoRows, [])
    }

    func test_groupContent_privateGroupHasNoLink() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(link: nil, description: "About us")))
        XCTAssertEqual(c.infoRows, [.groupDescription("About us")])
    }

    func test_groupContent_communityCardFirst() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(link: ProfileUsernames(main: "g", additional: []), showsCommunityCard: true)))
        XCTAssertEqual(c.leadingCards, [.community])
        XCTAssertEqual(c.infoRows, [.groupLink(main: "g", additional: [])])
    }

    func test_groupContent_balanceAndSettingsForAdmins() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(isAdminOrOwner: true, showsBalance: true)))
        let section = c.sections.first(where: { $0.id == .peerSettings })
        XCTAssertEqual(section?.rows, [.peerBalance, .groupSettings])
        XCTAssertNil(section?.header)
        XCTAssertNil(section?.footer)
    }

    func test_groupContent_settingsWithoutBalance() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(isAdminOrOwner: true, showsBalance: false)))
        XCTAssertEqual(c.sections.first(where: { $0.id == .peerSettings })?.rows, [.groupSettings])
    }

    /// A member has no settings card; a legacy group's admins neither (today's row is the channel branch's only).
    func test_groupContent_noSettingsForLegacyOrMember() {
        XCTAssertNil(profileContent(snapshot(group: ProfileGroupSnapshot(isAdminOrOwner: false))).sections.first(where: { $0.id == .peerSettings }))
        XCTAssertNil(profileContent(snapshot(group: ProfileGroupSnapshot(isLegacy: true, isAdminOrOwner: true, showsBalance: true))).sections.first(where: { $0.id == .peerSettings }))
    }

    /// Balance and Group Settings read the cached data (`PeerInfoProfileItems.swift:809`).
    func test_groupContent_noSettingsBeforeCachedData() {
        XCTAssertNil(profileContent(snapshot(group: ProfileGroupSnapshot(hasCachedData: false, isAdminOrOwner: true))).sections.first(where: { $0.id == .peerSettings }))
    }

    func test_groupContent_shortListRows() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(canAddMembers: true, members: .short([7, 3, 5]))))
        let section = c.sections.first(where: { $0.id == .members })
        XCTAssertEqual(section?.rows, [.addMembers, .member(peerId: 7), .member(peerId: 3), .member(peerId: 5)])
    }

    func test_groupContent_shortListWithoutAdd() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(canAddMembers: false, members: .short([7]))))
        XCTAssertEqual(c.sections.first(where: { $0.id == .members })?.rows, [.member(peerId: 7)])
    }

    /// More than five loaded members: the Members tab, no rows; Add Members is the tab's (5b).
    func test_groupContent_longListNoRows() {
        for members: ProfileGroupMembers in [.long, .unknown] {
            let c = profileContent(snapshot(group: ProfileGroupSnapshot(canAddMembers: true, members: members)))
            XCTAssertNil(c.sections.first(where: { $0.id == .members }), "\(members)")
        }
    }

    /// Today's order (`InfoSection`): `.peerInfo`, `.peerSettings`, `.peerMembers`.
    func test_groupContent_sectionOrder() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot(isAdminOrOwner: true, canAddMembers: true, members: .short([1]))))
        XCTAssertEqual(c.sections.map(\.id), [.peerSettings, .members])
    }

    /// Balance opens the group's revenue (today's `openStats(.monetization)`, slice 5b).
    func test_groupRows_balanceOpensRevenue() {
        XCTAssertEqual(profileSectionRowInteraction(.peerBalance)?.tap, .perform(.openPeerRevenue))
    }

    /// A group's page has none of a user's rows (Add to Contacts, Block, Report; those are a user's or the More menu's).
    func test_groupContent_noUserRows() {
        let c = profileContent(snapshot(group: ProfileGroupSnapshot()))
        XCTAssertEqual(c.actionRows, [])
        XCTAssertNil(c.sections.first(where: { $0.id == .actions }))
    }
}
