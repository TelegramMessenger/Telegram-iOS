import XCTest
@testable import ProfileModel

/// A broadcast channel's edit mode (slice 6c, N §6.1; `PeerInfoProfileItems.swift:1172-1461`, sections PIT:973-985).
final class ProfileChannelEditTests: XCTestCase {
    private var ownerFacts: ProfileChannelEditFacts {
        return ProfileChannelEditFacts(isCreator: true, hasUsername: true, canChangeInfo: true, canBanMembers: true, canManageWelcomeMessages: true, discussion: .add, reactions: .all, autoTranslateLocked: true, directMessages: .off, memberCount: 1200, adminCount: 2, kickedCount: 0)
    }

    /// The owner of a public channel: every row but Invite Links, in today's sections.
    func test_channelEdit_owner_public() {
        XCTAssertEqual(profileChannelEditSections(self.ownerFacts), [
            [.channelType(isPublic: true), .channelDiscussion(.add), .channelReactions(.all), .groupWelcomeMessages(text: nil), .channelAppearance(needsBoost: false), .channelAutoTranslate(isOn: false, isLocked: true), .channelDirectMessages(.off)],
            [.groupAdmins(count: 2), .channelSubscribers(count: 1200), .groupRemovedUsers(count: nil), .groupRecentActions],
            [.channelAddToCommunity, .channelAddToCommunityInfo],
            [.deleteChannel]
        ])
    }

    /// The owner of a private channel: Invite Links after Channel Type.
    func test_channelEdit_owner_private_inviteLinks() {
        var f = self.ownerFacts
        f.hasUsername = false
        f.inviteCount = 3
        XCTAssertEqual(Array(profileChannelEditSections(f)[0].prefix(2)), [.channelType(isPublic: false), .groupInviteLinks(count: 3)])
    }

    /// An admin who may change the info: the settings rows, no members' rows, no Delete, no community.
    func test_channelEdit_adminChangeInfo() {
        let f = ProfileChannelEditFacts(isAdmin: true, canChangeInfo: true, discussion: .title("Chat"), reactions: .limited(3), directMessages: .free)
        XCTAssertEqual(profileChannelEditSections(f), [
            [.channelType(isPublic: false), .channelDiscussion(.title("Chat")), .channelReactions(.limited(3)), .channelAppearance(needsBoost: false), .channelAutoTranslate(isOn: false, isLocked: true), .channelDirectMessages(.free)]
        ])
    }

    /// An admin who may ban: Administrators, Subscribers, Requests (with requests), Removed Users, Recent Actions.
    func test_channelEdit_adminBanUsers() {
        let f = ProfileChannelEditFacts(isAdmin: true, canBanMembers: true, requestCount: 4, memberCount: 10, adminCount: 1, kickedCount: 5)
        XCTAssertEqual(profileChannelEditSections(f), [
            [.groupAdmins(count: 1), .channelSubscribers(count: 10), .groupMemberRequests(count: 4), .groupRemovedUsers(count: 5), .groupRecentActions]
        ])
    }

    /// An admin who may invite: Invite Links, public channel or not (only the owner's depends on the username).
    func test_channelEdit_adminInviteUsers_publicOrNot() {
        for hasUsername in [false, true] {
            let f = ProfileChannelEditFacts(isAdmin: true, hasUsername: hasUsername, adminCanInviteUsers: true)
            XCTAssertEqual(profileChannelEditSections(f), [[.groupInviteLinks(count: 0)]])
        }
    }

    /// An admin who may manage welcome messages only: Welcome alone (6c review M2's pin).
    func test_channelEdit_adminWelcomeOnly() {
        XCTAssertEqual(profileChannelEditSections(ProfileChannelEditFacts(isAdmin: true, canManageWelcomeMessages: true, welcomeText: "Hi")), [[.groupWelcomeMessages(text: "Hi")]])
    }

    /// An admin with only other rights (post, edit, delete, calls, stories, direct): no rows at all.
    func test_channelEdit_adminOtherRightsOnly_noRows() {
        XCTAssertEqual(profileChannelEditSections(ProfileChannelEditFacts(isAdmin: true)), [])
        XCTAssertEqual(profileChannelEditPageSections(ProfileChannelEdit(title: "News", about: nil, canEditInfo: false, facts: ProfileChannelEditFacts(isAdmin: true))), [])
    }

    /// Statistics and Boosts for any role with `canViewStats`, between Requests and Removed Users.
    func test_channelEdit_statisticsAnyRole() {
        XCTAssertEqual(profileChannelEditSections(ProfileChannelEditFacts(isAdmin: true, canViewStats: true)), [[.channelStatistics]])
        var f = self.ownerFacts
        f.canViewStats = true
        XCTAssertEqual(profileChannelEditSections(f)[1], [.groupAdmins(count: 2), .channelSubscribers(count: 1200), .channelStatistics, .groupRemovedUsers(count: nil), .groupRecentActions])
    }

    /// Affiliate Programs with changeInfo and the app configuration's `starref_connect_allowed`, last in its section.
    func test_channelEdit_affiliate() {
        var f = self.ownerFacts
        f.canJoinAffiliate = true
        XCTAssertEqual(profileChannelEditSections(f)[1].last, .channelAffiliatePrograms)
        XCTAssertEqual(profileChannelEditSections(ProfileChannelEditFacts(isAdmin: true, canJoinAffiliate: true)), [])
    }

    /// Today's labels: reactions count Stars as one more ("1" for Stars only); zero counts show nothing.
    func test_channelEdit_labels() {
        XCTAssertEqual(profileChannelReactionsLabel(nil, starsAllowed: true), .unknown)
        XCTAssertEqual(profileChannelReactionsLabel(.all, starsAllowed: true), .all)
        XCTAssertEqual(profileChannelReactionsLabel(.empty, starsAllowed: false), .disabled)
        XCTAssertEqual(profileChannelReactionsLabel(.empty, starsAllowed: true), .limited(1))
        XCTAssertEqual(profileChannelReactionsLabel(.limited(4), starsAllowed: true), .limited(5))
        XCTAssertEqual(profileChannelReactionsLabel(.limited(4), starsAllowed: false), .limited(4))
        let f = ProfileChannelEditFacts(isAdmin: true, canBanMembers: true, memberCount: 0, adminCount: 0, kickedCount: 0)
        XCTAssertEqual(profileChannelEditSections(f)[0][0...1], [.groupAdmins(count: nil), .channelSubscribers(count: nil)])
    }

    /// What each row opens: the group's screens where today's are the same, the channel's own otherwise.
    func test_channelEdit_rowActions() {
        XCTAssertEqual(profileChannelEditRowAction(.channelType(isPublic: true)), .openGroupType)
        XCTAssertEqual(profileChannelEditRowAction(.groupInviteLinks(count: 0)), .openGroupInviteLinks)
        XCTAssertEqual(profileChannelEditRowAction(.channelDiscussion(.add)), .openGroupLinkedChannel)
        XCTAssertEqual(profileChannelEditRowAction(.channelReactions(.all)), .openChannelReactions)
        XCTAssertEqual(profileChannelEditRowAction(.groupWelcomeMessages(text: nil)), .openGroupWelcomeMessages)
        XCTAssertEqual(profileChannelEditRowAction(.channelAppearance(needsBoost: true)), .openGroupAppearance)
        XCTAssertEqual(profileChannelEditRowAction(.channelAutoTranslate(isOn: false, isLocked: false)), .toggleChannelAutoTranslate)
        // Locked, the row only explains (today's captured `isLocked`; the 6c fix wave's review, minor 2).
        XCTAssertEqual(profileChannelEditRowAction(.channelAutoTranslate(isOn: false, isLocked: true)), .showChannelAutoTranslateLocked)
        XCTAssertEqual(profileChannelEditRowAction(.channelDirectMessages(.off)), .openChannelDirectMessagesSettings)
        XCTAssertEqual(profileChannelEditRowAction(.groupAdmins(count: 1)), .openGroupAdmins)
        XCTAssertEqual(profileChannelEditRowAction(.channelSubscribers(count: 1)), .openGroupMembersList)
        XCTAssertEqual(profileChannelEditRowAction(.groupMemberRequests(count: 1)), .openGroupMemberRequests)
        XCTAssertEqual(profileChannelEditRowAction(.channelStatistics), .openGroupStats)
        XCTAssertEqual(profileChannelEditRowAction(.groupRemovedUsers(count: 1)), .openGroupRemovedUsers)
        XCTAssertEqual(profileChannelEditRowAction(.groupRecentActions), .openGroupRecentActions)
        XCTAssertEqual(profileChannelEditRowAction(.channelAffiliatePrograms), .openChannelAffiliatePrograms)
        XCTAssertEqual(profileChannelEditRowAction(.groupCommunity), .openGroupCommunity)
        XCTAssertEqual(profileChannelEditRowAction(.channelRemoveFromCommunity), .removeGroupFromCommunity)
        XCTAssertEqual(profileChannelEditRowAction(.channelAddToCommunity), .addGroupToCommunity)
        XCTAssertEqual(profileChannelEditRowAction(.deleteChannel), .deleteGroupFromEdit)
        XCTAssertNil(profileChannelEditRowAction(.channelAddToCommunityInfo))
    }

    /// The owner's community: the card and Remove once its data loads (nothing before), else Add and its comment.
    func test_channelEdit_communityRows() {
        var f = self.ownerFacts
        f.community = .linked(isLoaded: true)
        XCTAssertEqual(profileChannelEditSections(f)[2], [.groupCommunity, .channelRemoveFromCommunity])
        f.community = .linked(isLoaded: false)
        XCTAssertEqual(profileChannelEditSections(f).count, 3)
        XCTAssertEqual(profileChannelEditSections(f).last, [.deleteChannel])
    }

    /// The direct messages card in edit mode (PIT:1347-1360): changeInfo with the card's data, in its own section after
    /// the settings; it opens the monoforum's chat.
    func test_channelEdit_dmCard() {
        var f = self.ownerFacts
        f.hasDirectMessagesCard = true
        XCTAssertEqual(profileChannelEditSections(f)[1], [.channelDirectMessagesCard])
        XCTAssertEqual(profileChannelEditSections(ProfileChannelEditFacts(isAdmin: true, hasDirectMessagesCard: true)), [])
        XCTAssertEqual(profileChannelEditRowAction(.channelDirectMessagesCard), .openPersonalChannel)
    }

    /// The edit page: the description first where the info may be edited, then the rows.
    func test_channelEdit_page() {
        let edit = ProfileChannelEdit(title: "News", about: "About", canEditInfo: true, facts: self.ownerFacts)
        XCTAssertEqual(profileChannelEditPageSections(edit).first, [.note])
        XCTAssertEqual(profileChannelEditPageSections(nil), [])
    }
}
