import XCTest
@testable import ProfileModel

/// A group's More menu and a member's menu (slice 5b), as today's (M §4a, `PeerInfoScreenPerformButtonAction.swift:922-1280`;
/// M §5, `PeerInfoScreenOpenMember.swift:15-97`).
final class ProfileGroupMenusTests: XCTestCase {
    private func kinds(_ entries: [ProfileMenuEntry]) -> [String] {
        return entries.map { entry in
            switch entry {
            case .separator:
                return "-"
            case let .item(item):
                return "\(item.kind)\(item.isDestructive ? "!" : "")"
            }
        }
    }

    private func supergroup(isOwner: Bool = false, isAdmin: Bool = false, isMember: Bool = true, hasCachedData: Bool = true, canEditStories: Bool = false, canViewStats: Bool = false, translationHidden: Bool = false, canSetAutoDelete: Bool = false, canClearForMe: Bool = true, canClearForEveryone: Bool = false, leaveInHeader: Bool = false, canDeleteHistory: Bool = false) -> ProfileGroupMenuInput {
        return ProfileGroupMenuInput(isLegacy: false, isOwner: isOwner, isAdmin: isAdmin, isMember: isMember, hasCachedData: hasCachedData, canEditStories: canEditStories, canViewStats: canViewStats, translationHidden: translationHidden, canSetAutoDelete: canSetAutoDelete, autoDeleteSeconds: nil, canClearForMe: canClearForMe, canClearForEveryone: canClearForEveryone, leaveInHeader: leaveInHeader, canDeleteHistory: canDeleteHistory)
    }

    private func legacyGroup(isOwner: Bool = false, isAdmin: Bool = false, isMember: Bool = true, translationHidden: Bool = false, canSetAutoDelete: Bool = true, canClearForEveryone: Bool = false) -> ProfileGroupMenuInput {
        return ProfileGroupMenuInput(isLegacy: true, isOwner: isOwner, isAdmin: isAdmin, isMember: isMember, hasCachedData: true, canEditStories: false, canViewStats: false, translationHidden: translationHidden, canSetAutoDelete: canSetAutoDelete, autoDeleteSeconds: nil, canClearForMe: true, canClearForEveryone: canClearForEveryone, leaveInHeader: false, canDeleteHistory: false)
    }

    // MARK: Supergroup

    /// A member with Leave in the header: Boost, Report, Clear Messages; no Leave in the menu.
    func test_groupMoreMenu_memberWithLeaveInHeader() {
        let menu = profileGroupMoreMenu(self.supergroup(leaveInHeader: true))
        XCTAssertEqual(self.kinds(menu), ["boostGroup", "report", "clearMessages"])
    }

    /// Five buttons fold Leave into More: after a separator, in the primary colour (today's supergroup Leave).
    func test_groupMoreMenu_memberWithLeaveFolded() {
        let menu = profileGroupMoreMenu(self.supergroup(leaveInHeader: false))
        XCTAssertEqual(self.kinds(menu), ["boostGroup", "report", "clearMessages", "-", "leaveGroup"])
    }

    /// An admin: no Report; Archived Stories and Statistics with their rights; Leave folded (an admin's always is).
    func test_groupMoreMenu_admin() {
        let menu = profileGroupMoreMenu(self.supergroup(isAdmin: true, canEditStories: true, canViewStats: true, canSetAutoDelete: true))
        XCTAssertEqual(self.kinds(menu), ["boostGroup", "archivedStories", "statistics", "autoDelete(current: nil)", "clearMessages", "-", "leaveGroup"])
    }

    /// The owner: Delete Group after Leave when the server lets them delete the history.
    func test_groupMoreMenu_ownerDeletes() {
        let menu = profileGroupMoreMenu(self.supergroup(isOwner: true, isAdmin: true, canSetAutoDelete: true, canClearForEveryone: true, canDeleteHistory: true))
        XCTAssertEqual(self.kinds(menu), ["boostGroup", "autoDelete(current: nil)", "clearMessages", "-", "leaveGroup", "deleteGroup!"])
    }

    /// A non-member (or a removed one): Boost and Report; no Leave; a public group's history cannot be cleared.
    func test_groupMoreMenu_nonMember() {
        let menu = profileGroupMoreMenu(self.supergroup(isMember: false, canClearForMe: false))
        XCTAssertEqual(self.kinds(menu), ["boostGroup", "report"])
    }

    /// Translate where the group's translation was hidden, after Statistics.
    func test_groupMoreMenu_translate() {
        let menu = profileGroupMoreMenu(self.supergroup(canViewStats: true, translationHidden: true, leaveInHeader: true))
        XCTAssertEqual(self.kinds(menu), ["boostGroup", "statistics", "translate", "report", "clearMessages"])
    }

    /// The items that read the cached data wait for it (Boost, Archived, Statistics, Translate, Delete Group).
    func test_groupMoreMenu_beforeCachedData() {
        let menu = profileGroupMoreMenu(self.supergroup(isOwner: true, isAdmin: true, hasCachedData: false, canEditStories: true, canViewStats: true, canDeleteHistory: true))
        XCTAssertEqual(self.kinds(menu), ["clearMessages", "-", "leaveGroup"])
    }

    /// Clear Messages' submenu: Back, the group's title, then for everyone and for me as the history allows.
    func test_groupClearMenu() {
        guard case let .item(clear)? = profileGroupMoreMenu(self.supergroup(canClearForEveryone: true, leaveInHeader: true)).last else {
            return XCTFail("no Clear Messages")
        }
        XCTAssertEqual(self.kinds(clear.submenu ?? []), ["back", "-", "clearGroupConfirmationTitle", "deleteMessagesForEveryone!", "deleteForMe!"])
        guard case let .item(clearForMe)? = profileGroupMoreMenu(self.supergroup(leaveInHeader: true)).last else {
            return XCTFail("no Clear Messages")
        }
        XCTAssertEqual(self.kinds(clearForMe.submenu ?? []), ["back", "-", "clearGroupConfirmationTitle", "deleteForMe!"])
    }

    // MARK: Legacy group

    /// A legacy group's member: Auto-Delete first, Report, Clear Messages, a destructive Leave.
    func test_legacyMoreMenu_member() {
        let menu = profileGroupMoreMenu(self.legacyGroup())
        XCTAssertEqual(self.kinds(menu), ["autoDelete(current: nil)", "report", "clearMessages", "-", "leaveGroup!"])
    }

    /// Its admin can report (only the creator cannot); its creator also deletes.
    func test_legacyMoreMenu_adminReports_ownerDeletes() {
        XCTAssertEqual(self.kinds(profileGroupMoreMenu(self.legacyGroup(isAdmin: true))), ["autoDelete(current: nil)", "report", "clearMessages", "-", "leaveGroup!"])
        XCTAssertEqual(self.kinds(profileGroupMoreMenu(self.legacyGroup(isOwner: true, canClearForEveryone: true))), ["autoDelete(current: nil)", "clearMessages", "-", "leaveGroup!", "deleteGroup!"])
    }

    func test_legacyMoreMenu_translateAfterAutoDelete() {
        XCTAssertEqual(self.kinds(profileGroupMoreMenu(self.legacyGroup(translationHidden: true))), ["autoDelete(current: nil)", "translate", "report", "clearMessages", "-", "leaveGroup!"])
    }

    // MARK: Members

    func test_memberMenu_otherMemberAsOwner() {
        let menu = profileMemberMenu(ProfileMemberMenuInput(peerId: 7, isSelf: false, role: .member, hasRank: false, canEditRank: true, canPromote: true, canRestrict: true, isChannelGroup: true))
        XCTAssertEqual(self.kinds(menu), ["memberSendMessage", "memberAddRank", "memberPromote", "memberRestrict", "memberRemove!"])
        guard case let .item(remove)? = menu.last else {
            return XCTFail("no Remove")
        }
        XCTAssertEqual(remove.action, .memberRemove(7))
    }

    /// An admin's rank is the admin rank; Promote reads Edit Admin.
    func test_memberMenu_adminAsOwner() {
        let menu = profileMemberMenu(ProfileMemberMenuInput(peerId: 7, isSelf: false, role: .admin, hasRank: true, canEditRank: true, canPromote: true, canRestrict: true, isChannelGroup: true))
        XCTAssertEqual(self.kinds(menu), ["memberSendMessage", "memberEditAdminRank", "memberEditAdmin", "memberRestrict", "memberRemove!"])
    }

    /// A member with a rank: Edit Rank.
    func test_memberMenu_rankedMember() {
        let menu = profileMemberMenu(ProfileMemberMenuInput(peerId: 7, isSelf: false, role: .member, hasRank: true, canEditRank: true, canPromote: false, canRestrict: false, isChannelGroup: true))
        XCTAssertEqual(self.kinds(menu), ["memberSendMessage", "memberEditRank"])
    }

    /// A legacy group: Remove without Restrict, no Promote (today's channel-only items).
    func test_memberMenu_legacyGroup() {
        let menu = profileMemberMenu(ProfileMemberMenuInput(peerId: 7, isSelf: false, role: .member, hasRank: false, canEditRank: false, canPromote: true, canRestrict: true, isChannelGroup: false))
        XCTAssertEqual(self.kinds(menu), ["memberSendMessage", "memberRemove!"])
    }

    /// The viewer's own row: no Send Message; nothing at all without rank rights (the gesture is cancelled).
    func test_memberMenu_self() {
        XCTAssertEqual(self.kinds(profileMemberMenu(ProfileMemberMenuInput(peerId: 1, isSelf: true, role: .member, hasRank: false, canEditRank: true, canPromote: false, canRestrict: false, isChannelGroup: true))), ["memberAddRank"])
        XCTAssertEqual(profileMemberMenu(ProfileMemberMenuInput(peerId: 1, isSelf: true, role: .member, hasRank: false, canEditRank: false, canPromote: false, canRestrict: false, isChannelGroup: true)), [])
    }

    // MARK: A forum root's Mute (M §4b)

    /// A forum root always opens the menu (today's `isForumOrMonoForum` without a thread), muted or not; muted, it
    /// offers Unmute where Mute Forever was, and no sound toggle.
    func test_muteButton_forumRootMutedOpensMenuWithUnmute() {
        let state = ProfileNotificationState(isMuted: true, isSoundEnabled: true, alwaysOpensMenu: true)
        guard case let .menu(entries) = profileMuteButton(state) else {
            return XCTFail("a forum root opens the menu")
        }
        XCTAssertEqual(self.kinds(entries), ["muteFor", "-", "customizeNotifications", "unmute"])
    }

    /// A user's muted chat still unmutes at once.
    func test_muteButton_mutedChatUnmutesAtOnce() {
        XCTAssertEqual(profileMuteButton(ProfileNotificationState(isMuted: true, isSoundEnabled: true)), .perform(.unmute))
    }

    /// The topic exceptions' item, after a separator, when the forum has any.
    func test_muteMenu_topicExceptions() {
        let state = ProfileNotificationState(isMuted: false, isSoundEnabled: true, alwaysOpensMenu: true, topicExceptionCount: 3)
        guard case let .menu(entries) = profileMuteButton(state) else {
            return XCTFail("a forum root opens the menu")
        }
        XCTAssertEqual(self.kinds(entries), ["muteFor", "-", "disableSound", "customizeNotifications", "muteForever!", "-", "topicNotificationExceptions(count: 3)"])
        guard case let .item(item)? = entries.last else {
            return XCTFail("no exceptions item")
        }
        XCTAssertEqual(item.action, .openTopicExceptions)
    }

    // MARK: A member's row and Add Members (slice 5b Task 4)

    /// Another member's row opens their profile; its long press is the member menu.
    func test_memberRow_othersTapOpensProfile() {
        let input = ProfileMemberMenuInput(peerId: 7, isSelf: false, role: .member, hasRank: false, canEditRank: false, canPromote: false, canRestrict: true, isChannelGroup: true)
        let interaction = profileMemberRowInteraction(input)
        XCTAssertEqual(interaction.tap, .perform(.openMember(7)))
        XCTAssertEqual(self.kinds(interaction.menu), ["memberSendMessage", "memberRestrict", "memberRemove!"])
    }

    /// The viewer's own row opens the rank screen where ranks are editable (today's `isAccountPeer` action).
    func test_memberRow_selfTapEditsRankWhenAllowed() {
        let input = ProfileMemberMenuInput(peerId: 1, isSelf: true, role: .member, hasRank: false, canEditRank: true, canPromote: false, canRestrict: false, isChannelGroup: true)
        let interaction = profileMemberRowInteraction(input)
        XCTAssertEqual(interaction.tap, .perform(.memberEditRank(1)))
        XCTAssertEqual(self.kinds(interaction.menu), ["memberAddRank"])
    }

    /// Where ranks are not editable, the viewer's own row does nothing and has no menu.
    func test_memberRow_selfTapNothingWhenNotAllowed() {
        let input = ProfileMemberMenuInput(peerId: 1, isSelf: true, role: .member, hasRank: false, canEditRank: false, canPromote: false, canRestrict: false, isChannelGroup: true)
        XCTAssertEqual(profileMemberRowInteraction(input), ProfileRowInteraction(tap: .none, menu: []))
    }

    /// Add Members' row adds members.
    func test_addMembersRow_tapAddsMembers() {
        XCTAssertEqual(profileSectionRowInteraction(.addMembers), ProfileRowInteraction(tap: .perform(.addMembers), menu: []))
    }

    // MARK: Which member an action names (slice 5b review I2)

    /// The current short list's member wins over one recorded earlier (a menu opened in the tab, an older list).
    func test_memberResolve_currentBeforeRecorded() {
        XCTAssertEqual(profileResolveMember(7, current: [7: "fresh"], recorded: [7: "stale"]), "fresh")
    }

    /// A member no longer in the short list (it became the tab) is the one recorded when its menu opened.
    func test_memberResolve_recordedWhenNotCurrent() {
        XCTAssertEqual(profileResolveMember(7, current: [:], recorded: [7: "recorded"]), "recorded")
        XCTAssertNil(profileResolveMember(8, current: [7: "a"], recorded: [7: "b"]))
    }
}
