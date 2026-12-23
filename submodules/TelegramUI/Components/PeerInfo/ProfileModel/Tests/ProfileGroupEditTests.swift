import XCTest
@testable import ProfileModel

/// A group's edit mode (slice 5c, M §6): today's rows (`PeerInfoProfileItems.swift:1462-1884`) and Done
/// (`PeerInfoScreen.swift:2013-2133`).
final class ProfileGroupEditTests: XCTestCase {
    /// A supergroup's facts; by default the owner of a private group with cached data and the app configuration loaded.
    private func sg(isCreator: Bool = true, isAdmin: Bool = false, isForum: Bool = false, isGigagroup: Bool = false, isPublic: Bool = false, adminCanInviteUsers: Bool = false, adminCanChangeInfo: Bool = false, canPinMessages: Bool = true, canBanMembers: Bool = true, canChangeInfo: Bool = true, canManageWelcomeMessages: Bool = false, hasCachedData: Bool = true, canChangeUsername: Bool = true, preHistoryEnabled: Bool = false, linkedDiscussion: ProfileLinkedDiscussion = .none, linkedChannelTitle: String? = nil, requestCount: Int = 0, memberCount: Int? = 250, forumMinParticipants: Int? = 200, community: ProfileGroupCommunityFacts = .none) -> ProfileGroupEditFacts {
        return ProfileGroupEditFacts(
            isLegacy: false,
            isCreator: isCreator,
            isAdmin: isAdmin,
            isForum: isForum,
            isGigagroup: isGigagroup,
            isPublic: isPublic,
            hasUsername: isPublic,
            adminCanInviteUsers: adminCanInviteUsers,
            adminCanChangeInfo: adminCanChangeInfo,
            canPinMessages: canPinMessages,
            canBanMembers: canBanMembers,
            canChangeInfo: canChangeInfo,
            canManageWelcomeMessages: canManageWelcomeMessages,
            hasCachedData: hasCachedData,
            canChangeUsername: canChangeUsername,
            preHistoryEnabled: preHistoryEnabled,
            linkedDiscussion: linkedDiscussion,
            linkedChannelTitle: linkedChannelTitle,
            inviteCount: 2,
            requestCount: requestCount,
            memberCount: memberCount,
            adminCount: 3,
            kickedCount: 1,
            activePermissionCount: 12,
            permissionTotal: 14,
            reactions: .all,
            welcomeText: nil,
            appearanceNeedsBoost: true,
            forumMinParticipants: forumMinParticipants,
            community: community
        )
    }

    /// A legacy group's facts; by default its owner.
    private func lg(isCreator: Bool = true, isAdmin: Bool = false, adminCanInviteUsers: Bool = false, adminCanChangeInfo: Bool = false, canChangeUsername: Bool = true, requestCount: Int = 0, memberCount: Int = 5, forumMinParticipants: Int? = 200) -> ProfileGroupEditFacts {
        var f = sg(isCreator: isCreator, isAdmin: isAdmin, adminCanInviteUsers: adminCanInviteUsers, adminCanChangeInfo: adminCanChangeInfo, canChangeUsername: canChangeUsername, requestCount: requestCount, memberCount: memberCount, forumMinParticipants: forumMinParticipants)
        f.isLegacy = true
        f.adminCount = nil
        f.kickedCount = nil
        return f
    }

    // MARK: Supergroups

    func test_groupEdit_ownerSupergroup_allSections() {
        XCTAssertEqual(profileGroupEditSections(sg(canManageWelcomeMessages: true)), [
            [.groupType(isPublic: false), .groupChatHistory(isVisible: false)],
            [.groupInviteLinks(count: 2), .groupReactions(.all), .groupWelcomeMessages(text: nil), .groupAppearance(needsBoost: true), .groupTopics(isEnabled: false, limit: nil), .groupTopicsInfo],
            [.groupMembers(count: 250), .groupPermissions(active: 12, total: 14), .groupAdmins(count: 3), .groupRemovedUsers(count: 1), .groupRecentActions],
            [.groupAddToCommunity, .groupAddToCommunityInfo],
            [.deleteGroup]
        ])
    }

    func test_groupEdit_publicOwner_noInviteLinksNoHistory() {
        let rows = profileGroupEditSections(sg(isPublic: true)).joined()
        XCTAssertTrue(rows.contains(.groupType(isPublic: true)))
        XCTAssertFalse(rows.contains(where: { if case .groupInviteLinks = $0 { return true } else { return false } }))
        XCTAssertFalse(rows.contains(where: { if case .groupChatHistory = $0 { return true } else { return false } }))
    }

    func test_groupEdit_linkedChannel_forOwnerAndPinningAdmins() {
        let owner = profileGroupEditSections(sg(linkedDiscussion: .linked, linkedChannelTitle: "@news"))
        XCTAssertEqual(owner[1].prefix(2), [.groupInviteLinks(count: 2), .groupLinkedChannel(title: "@news")])
        // A linked channel hides Chat History.
        XCTAssertFalse(owner.joined().contains(where: { if case .groupChatHistory = $0 { return true } else { return false } }))
        let member = profileGroupEditSections(sg(isCreator: false, isAdmin: false, linkedDiscussion: .linked, linkedChannelTitle: "@news"))
        XCTAssertFalse(member.joined().contains(.groupLinkedChannel(title: "@news")))
    }

    /// An admin whose rights are changeInfo alone: Type (pin not banned), Reactions and Appearance, then the admin rows.
    func test_groupEdit_adminChangeInfoOnly() {
        XCTAssertEqual(profileGroupEditSections(sg(isCreator: false, isAdmin: true, adminCanChangeInfo: true, canBanMembers: false)), [
            [.groupType(isPublic: false)],
            [.groupReactions(.all), .groupAppearance(needsBoost: true)],
            [.groupMembers(count: 250), .groupPermissions(active: 12, total: 14), .groupAdmins(count: 3), .groupRemovedUsers(count: 1), .groupRecentActions]
        ])
    }

    func test_groupEdit_adminInviteUsers_inviteLinksAndRequests() {
        let sections = profileGroupEditSections(sg(isCreator: false, isAdmin: true, adminCanInviteUsers: true, canPinMessages: false, canBanMembers: false, canChangeInfo: false, requestCount: 4))
        XCTAssertEqual(sections, [
            [.groupInviteLinks(count: 2)],
            [.groupMembers(count: 250), .groupPermissions(active: 12, total: 14), .groupAdmins(count: 3), .groupMemberRequests(count: 4), .groupRemovedUsers(count: 1), .groupRecentActions]
        ])
    }

    /// A member where the defaults allow changeInfo: Appearance alone (the title, description and photo are fields).
    func test_groupEdit_member_appearanceOnlyWhenDefaultsAllow() {
        XCTAssertEqual(profileGroupEditSections(sg(isCreator: false, canPinMessages: true, canBanMembers: false, canChangeInfo: true)), [[.groupAppearance(needsBoost: true)]])
        XCTAssertEqual(profileGroupEditSections(sg(isCreator: false, canPinMessages: true, canBanMembers: false, canChangeInfo: false)), [])
    }

    func test_groupEdit_forum_noHistory_topicsEnabled() {
        let rows = Array(profileGroupEditSections(sg(isForum: true)).joined())
        XCTAssertFalse(rows.contains(where: { if case .groupChatHistory = $0 { return true } else { return false } }))
        XCTAssertTrue(rows.contains(.groupTopics(isEnabled: true, limit: nil)))
    }

    func test_groupEdit_gigagroup_noPermissions() {
        let rows = Array(profileGroupEditSections(sg(isGigagroup: true)).joined())
        XCTAssertFalse(rows.contains(where: { if case .groupPermissions = $0 { return true } else { return false } }))
        XCTAssertTrue(rows.contains(.groupAdmins(count: 3)))
    }

    /// Today's rows all sit under `if let cachedData = data.cachedData as? CachedChannelData`.
    func test_groupEdit_noCachedData_noRows() {
        XCTAssertEqual(profileGroupEditSections(sg(hasCachedData: false)), [])
    }

    func test_groupEdit_linkedCommunity_cardOnlyWhenLoaded() {
        XCTAssertEqual(profileGroupEditSections(sg(community: .linked(isLoaded: true))).dropLast().last, [.groupCommunity, .groupRemoveFromCommunity])
        // Linked but not loaded: no community rows at all.
        let rows = Array(profileGroupEditSections(sg(community: .linked(isLoaded: false))).joined())
        XCTAssertFalse(rows.contains(.groupCommunity))
        XCTAssertFalse(rows.contains(.groupAddToCommunity))
    }

    func test_groupEdit_topicsDiscussionLimit() {
        XCTAssertTrue(profileGroupEditSections(sg(linkedDiscussion: .linked, linkedChannelTitle: "x")).joined().contains(.groupTopics(isEnabled: false, limit: .discussion)))
    }

    func test_groupEdit_topicsParticipantsLimit() {
        let rows = Array(profileGroupEditSections(sg(memberCount: 12)).joined())
        XCTAssertTrue(rows.contains(.groupTopics(isEnabled: false, limit: .participants(200))))
        // No member count and no linked channel: no Topics row; no app configuration: none either.
        XCTAssertFalse(profileGroupEditSections(sg(memberCount: nil)).joined().contains(where: { if case .groupTopics = $0 { return true } else { return false } }))
        XCTAssertFalse(profileGroupEditSections(sg(forumMinParticipants: nil)).joined().contains(where: { if case .groupTopics = $0 { return true } else { return false } }))
    }

    // MARK: Legacy groups

    func test_groupEdit_legacyOwner() {
        XCTAssertEqual(profileGroupEditSections(lg(requestCount: 1)), [
            [.groupType(isPublic: false), .groupInviteLinks(count: 2), .groupChatHistory(isVisible: false), .groupTopics(isEnabled: false, limit: .participants(200)), .groupTopicsInfo],
            [.groupReactions(.all), .groupPermissions(active: 12, total: 14), .groupAdmins(count: nil), .groupMemberRequests(count: 1)],
            [.groupAddToCommunity, .groupAddToCommunityInfo]
        ])
    }

    /// A legacy group's Topics shows for its owner before the app configuration loads, without a limit.
    func test_groupEdit_legacyOwner_topicsWithoutConfiguration() {
        XCTAssertTrue(profileGroupEditSections(lg(forumMinParticipants: nil)).joined().contains(.groupTopics(isEnabled: false, limit: nil)))
    }

    func test_groupEdit_legacyAdmin_inviteLinksInSettings() {
        XCTAssertEqual(profileGroupEditSections(lg(isCreator: false, isAdmin: true, adminCanInviteUsers: true, adminCanChangeInfo: true)), [
            [.groupReactions(.all), .groupInviteLinks(count: 2), .groupPermissions(active: 12, total: 14), .groupAdmins(count: nil)]
        ])
    }

    func test_groupEdit_legacyMember_nothing() {
        XCTAssertEqual(profileGroupEditSections(lg(isCreator: false)), [])
    }

    // MARK: Actions

    func test_groupEdit_rowActions() {
        XCTAssertEqual(profileGroupEditRowAction(.groupType(isPublic: false)), .openGroupType)
        XCTAssertEqual(profileGroupEditRowAction(.groupChatHistory(isVisible: true)), .openGroupChatHistory)
        XCTAssertEqual(profileGroupEditRowAction(.groupInviteLinks(count: 0)), .openGroupInviteLinks)
        XCTAssertEqual(profileGroupEditRowAction(.groupLinkedChannel(title: "x")), .openGroupLinkedChannel)
        XCTAssertEqual(profileGroupEditRowAction(.groupReactions(.unknown)), .openGroupReactions)
        XCTAssertEqual(profileGroupEditRowAction(.groupWelcomeMessages(text: nil)), .openGroupWelcomeMessages)
        XCTAssertEqual(profileGroupEditRowAction(.groupAppearance(needsBoost: false)), .openGroupAppearance)
        XCTAssertEqual(profileGroupEditRowAction(.groupTopics(isEnabled: true, limit: nil)), .openForumSettings)
        XCTAssertEqual(profileGroupEditRowAction(.groupTopics(isEnabled: false, limit: .participants(200))), .showTopicsLimited(.participants(200)))
        XCTAssertEqual(profileGroupEditRowAction(.groupMembers(count: 1)), .openGroupMembersList)
        XCTAssertEqual(profileGroupEditRowAction(.groupPermissions(active: nil, total: 14)), .openGroupPermissions)
        XCTAssertEqual(profileGroupEditRowAction(.groupAdmins(count: nil)), .openGroupAdmins)
        XCTAssertEqual(profileGroupEditRowAction(.groupMemberRequests(count: 1)), .openGroupMemberRequests)
        XCTAssertEqual(profileGroupEditRowAction(.groupRemovedUsers(count: nil)), .openGroupRemovedUsers)
        XCTAssertEqual(profileGroupEditRowAction(.groupRecentActions), .openGroupRecentActions)
        XCTAssertEqual(profileGroupEditRowAction(.groupCommunity), .openGroupCommunity)
        XCTAssertEqual(profileGroupEditRowAction(.groupRemoveFromCommunity), .removeGroupFromCommunity)
        XCTAssertEqual(profileGroupEditRowAction(.groupAddToCommunity), .addGroupToCommunity)
        XCTAssertEqual(profileGroupEditRowAction(.deleteGroup), .deleteGroupFromEdit)
        XCTAssertNil(profileGroupEditRowAction(.groupTopicsInfo))
        XCTAssertNil(profileGroupEditRowAction(.groupAddToCommunityInfo))
    }

    // MARK: Done

    func test_groupSave_emptyTitle_legacyHaptic() {
        XCTAssertEqual(profileGroupSave(title: "", about: "x", originalTitle: "Qwef", originalAbout: nil, canEditInfo: true, isLegacy: true), .invalidTitle(haptic: true))
    }

    func test_groupSave_emptyTitle_supergroupNoHaptic() {
        XCTAssertEqual(profileGroupSave(title: "", about: "", originalTitle: "G", originalAbout: nil, canEditInfo: true, isLegacy: false), .invalidTitle(haptic: false))
    }

    /// Nothing changed leaves at once; a missing description counts as empty (ruled: today's sends a nil description
    /// and shows the overlay on every Done of a group without one).
    func test_groupSave_unchanged_leaves() {
        XCTAssertEqual(profileGroupSave(title: "G", about: "", originalTitle: "G", originalAbout: nil, canEditInfo: true, isLegacy: false), .leave)
        XCTAssertEqual(profileGroupSave(title: "G", about: "d", originalTitle: "G", originalAbout: "d", canEditInfo: true, isLegacy: true), .leave)
    }

    func test_groupSave_titleAndAbout() {
        XCTAssertEqual(profileGroupSave(title: "New", about: "d2", originalTitle: "G", originalAbout: "d", canEditInfo: true, isLegacy: false), .save(title: "New", about: .some("d2")))
        XCTAssertEqual(profileGroupSave(title: "New", about: "d", originalTitle: "G", originalAbout: "d", canEditInfo: true, isLegacy: false), .save(title: "New", about: nil))
    }

    /// A cleared description is sent as nil (today's `description.isEmpty ? nil : description`).
    func test_groupSave_clearedAbout_sendsNil() {
        XCTAssertEqual(profileGroupSave(title: "G", about: "", originalTitle: "G", originalAbout: "d", canEditInfo: true, isLegacy: false), .save(title: nil, about: .some(nil)))
    }

    /// Without the right to edit the info (an admin whose rights are elsewhere), Done saves nothing.
    func test_groupSave_noEditInfo_leaves() {
        XCTAssertEqual(profileGroupSave(title: "", about: "x", originalTitle: "G", originalAbout: nil, canEditInfo: false, isLegacy: false), .leave)
    }

    // MARK: Entering

    /// The view-mode Group Settings row enters edit mode (today's `PeerInfoProfileItems.swift:864`).
    func test_groupSettingsRow_entersEdit() {
        XCTAssertEqual(profileSectionRowInteraction(.groupSettings), ProfileRowInteraction(tap: .perform(.editProfile), menu: []))
    }

    // MARK: The final review's fixes

    /// A monoforum's own edit page (slice 6d, N §7): no Chat History (today's `!isForumOrMonoForum`), its Topics as a
    /// group's (today's reads `.isForum`).
    func test_groupEdit_monoforum_noChatHistory() {
        var f = self.sg()
        f.isMonoForum = true
        let rows = profileGroupEditSections(f).joined()
        XCTAssertFalse(rows.contains(where: { if case .groupChatHistory = $0 { return true } else { return false } }))
        XCTAssertTrue(rows.contains(.groupTopics(isEnabled: false, limit: nil)))
    }

    /// An admin whose only right is banning members: Chat History, then the admin rows (M §6.1, review Minor 3).
    func test_groupEdit_adminBanMembersOnly_chatHistory() {
        XCTAssertEqual(profileGroupEditSections(sg(isCreator: false, isAdmin: true, canPinMessages: false, canBanMembers: true, canChangeInfo: false)), [
            [.groupChatHistory(isVisible: false)],
            [.groupMembers(count: 250), .groupPermissions(active: 12, total: 14), .groupAdmins(count: 3), .groupRemovedUsers(count: 1), .groupRecentActions]
        ])
    }

    /// The edit page's sections read the live edit inputs (review I1): without them (the rights went mid-edit) the page
    /// has no rows, never a contact's; the description only with the right to edit the info, as it stands now.
    func test_groupEditPage_followsLiveRights() {
        XCTAssertEqual(profileGroupEditPageSections(nil), [])
        let facts = sg(isCreator: false, isAdmin: false, canPinMessages: false, canBanMembers: false, canChangeInfo: true)
        XCTAssertEqual(profileGroupEditPageSections(ProfileGroupEdit(title: "G", about: nil, canEditInfo: true, facts: facts)), [[.note], [.groupAppearance(needsBoost: true)]])
        XCTAssertEqual(profileGroupEditPageSections(ProfileGroupEdit(title: "G", about: nil, canEditInfo: false, facts: facts)), [[.groupAppearance(needsBoost: true)]])
    }
}
