import Foundation

/// The Reactions row's label (today's `allowedReactions`): all, none, a count, or not loaded (an empty label).
public enum ProfileGroupReactionsLabel: Equatable {
    case all
    case disabled
    case limited(Int)
    case unknown
}

/// Why Topics cannot be turned on yet (today's `TopicsLimitedReason`): a linked channel, or too few members.
public enum ProfileTopicsLimit: Equatable {
    case discussion
    case participants(Int)
}

/// The group's linked discussion channel as the cached data knows it (`linkedDiscussionPeerId`).
public enum ProfileLinkedDiscussion: Equatable {
    case unknown
    case none
    case linked
}

/// The group's community link for the owner's rows: none (offer Add), or linked, with its data loaded or not.
public enum ProfileGroupCommunityFacts: Equatable {
    case none
    case linked(isLoaded: Bool)
}

/// What a group's edit rows read (slice 5c), each read by the adapter as today's `editingItems` reads it
/// (`PeerInfoProfileItems.swift:1462-1884`).
public struct ProfileGroupEditFacts: Equatable {
    public var isLegacy: Bool
    public var isCreator: Bool
    /// `adminRights != nil` (a legacy group: the `.admin` role).
    public var isAdmin: Bool
    public var isForum: Bool
    /// A monoforum's own page (slice 6d): no Chat History, as today's `!isForumOrMonoForum`.
    public var isMonoForum: Bool = false
    public var isGigagroup: Bool
    /// `addressName != nil`: Group Type's label.
    public var isPublic: Bool
    /// A non-empty `addressName`: the owner's Invite Links are shown without one.
    public var hasUsername: Bool
    /// The account's admin rights: `canInviteUsers`, `canChangeInfo`.
    public var adminCanInviteUsers: Bool
    public var adminCanChangeInfo: Bool
    /// `hasPermission(.pinMessages)`, `(.banMembers)`, `(.changeInfo)`, `(.manageWelcomeMessages)`.
    public var canPinMessages: Bool
    public var canBanMembers: Bool
    public var canChangeInfo: Bool
    public var canManageWelcomeMessages: Bool
    /// A supergroup's rows all need its cached data; a legacy group's Group Type needs it.
    public var hasCachedData: Bool
    /// The cached flag `canChangeUsername`.
    public var canChangeUsername: Bool
    /// The cached flag `preHistoryEnabled`.
    public var preHistoryEnabled: Bool
    public var linkedDiscussion: ProfileLinkedDiscussion
    /// The linked channel's "@name", else its title, when loaded.
    public var linkedChannelTitle: String?
    public var inviteCount: Int
    public var requestCount: Int
    /// A supergroup's `participantsSummary.memberCount`; a legacy group's `participantCount`.
    public var memberCount: Int?
    /// A supergroup's admin and kicked counts; nil for a legacy group (no label).
    public var adminCount: Int?
    public var kickedCount: Int?
    /// The permissions on by default, of `permissionTotal` (`allGroupPermissionList`); nil without default rights.
    public var activePermissionCount: Int?
    public var permissionTotal: Int
    public var reactions: ProfileGroupReactionsLabel
    /// The first welcome message's text; nil shows Off.
    public var welcomeText: String?
    /// Below boost level 1: Appearance shows the "+1" badge.
    public var appearanceNeedsBoost: Bool
    /// `forum_upgrade_participants_min` (200 by default); nil until the app configuration loads.
    public var forumMinParticipants: Int?
    public var community: ProfileGroupCommunityFacts

    public init(isLegacy: Bool, isCreator: Bool, isAdmin: Bool, isForum: Bool, isGigagroup: Bool, isPublic: Bool, hasUsername: Bool, adminCanInviteUsers: Bool, adminCanChangeInfo: Bool, canPinMessages: Bool, canBanMembers: Bool, canChangeInfo: Bool, canManageWelcomeMessages: Bool, hasCachedData: Bool, canChangeUsername: Bool, preHistoryEnabled: Bool, linkedDiscussion: ProfileLinkedDiscussion, linkedChannelTitle: String?, inviteCount: Int, requestCount: Int, memberCount: Int?, adminCount: Int?, kickedCount: Int?, activePermissionCount: Int?, permissionTotal: Int, reactions: ProfileGroupReactionsLabel, welcomeText: String?, appearanceNeedsBoost: Bool, forumMinParticipants: Int?, community: ProfileGroupCommunityFacts) {
        self.isLegacy = isLegacy
        self.isCreator = isCreator
        self.isAdmin = isAdmin
        self.isForum = isForum
        self.isGigagroup = isGigagroup
        self.isPublic = isPublic
        self.hasUsername = hasUsername
        self.adminCanInviteUsers = adminCanInviteUsers
        self.adminCanChangeInfo = adminCanChangeInfo
        self.canPinMessages = canPinMessages
        self.canBanMembers = canBanMembers
        self.canChangeInfo = canChangeInfo
        self.canManageWelcomeMessages = canManageWelcomeMessages
        self.hasCachedData = hasCachedData
        self.canChangeUsername = canChangeUsername
        self.preHistoryEnabled = preHistoryEnabled
        self.linkedDiscussion = linkedDiscussion
        self.linkedChannelTitle = linkedChannelTitle
        self.inviteCount = inviteCount
        self.requestCount = requestCount
        self.memberCount = memberCount
        self.adminCount = adminCount
        self.kickedCount = kickedCount
        self.activePermissionCount = activePermissionCount
        self.permissionTotal = permissionTotal
        self.reactions = reactions
        self.welcomeText = welcomeText
        self.appearanceNeedsBoost = appearanceNeedsBoost
        self.forumMinParticipants = forumMinParticipants
        self.community = community
    }
}

/// A group's edit mode (slice 5c): the title and description the fields start from, whether they may be edited
/// (today's `canEditPeerInfo`: the fields, the photo and the save), and the rows' facts.
public struct ProfileGroupEdit: Equatable {
    public var title: String
    /// The cached description (nil: none, or not loaded).
    public var about: String?
    public var canEditInfo: Bool
    public var facts: ProfileGroupEditFacts

    public init(title: String, about: String?, canEditInfo: Bool, facts: ProfileGroupEditFacts) {
        self.title = title
        self.about = about
        self.canEditInfo = canEditInfo
        self.facts = facts
    }
}

/// A group's edit page from the live edit inputs (slice 5c review I1): the description where the info may be edited now,
/// then the rows; none when the inputs are gone (the rights went while editing), never another kind's rows.
public func profileGroupEditPageSections(_ edit: ProfileGroupEdit?) -> [[ProfileEditRow]] {
    guard let edit else {
        return []
    }
    return (edit.canEditInfo ? [[.note]] : []) + profileGroupEditSections(edit.facts)
}

/// A group's edit rows in today's sections and order: public settings, data settings, settings, the community, the
/// owner's Delete. Empty sections are dropped.
public func profileGroupEditSections(_ f: ProfileGroupEditFacts) -> [[ProfileEditRow]] {
    return f.isLegacy ? legacyGroupEditSections(f) : supergroupEditSections(f)
}

/// Today's `.group` branch (`PeerInfoProfileItems.swift:1462-1713`), all under the cached data.
private func supergroupEditSections(_ f: ProfileGroupEditFacts) -> [[ProfileEditRow]] {
    guard f.hasCachedData else {
        return []
    }
    var publicSettings: [ProfileEditRow] = []
    var dataSettings: [ProfileEditRow] = []
    var settings: [ProfileEditRow] = []
    var community: [ProfileEditRow] = []
    var actions: [ProfileEditRow] = []

    let ownerOrPinningAdmin = f.isCreator || (f.isAdmin && f.canPinMessages)
    if ownerOrPinningAdmin && f.canChangeUsername {
        publicSettings.append(.groupType(isPublic: f.isPublic))
    }
    if (f.isCreator && !f.hasUsername) || (!f.isCreator && f.adminCanInviteUsers) {
        dataSettings.append(.groupInviteLinks(count: f.inviteCount))
    }
    if ownerOrPinningAdmin, let title = f.linkedChannelTitle {
        dataSettings.append(.groupLinkedChannel(title: title))
    }
    // Both arms of today's if / else add the same row.
    if f.isCreator || f.adminCanChangeInfo {
        dataSettings.append(.groupReactions(f.reactions))
    }
    if f.canManageWelcomeMessages {
        dataSettings.append(.groupWelcomeMessages(text: f.welcomeText))
    }
    if f.canChangeInfo {
        dataSettings.append(.groupAppearance(needsBoost: f.appearanceNeedsBoost))
    }
    if (f.isCreator || (f.isAdmin && f.canBanMembers)) && !f.isPublic && f.linkedDiscussion == .none && !f.isForum && !f.isMonoForum {
        publicSettings.append(.groupChatHistory(isVisible: f.preHistoryEnabled))
    }
    if f.isCreator, let minParticipants = f.forumMinParticipants {
        var allowed = false
        var limit: ProfileTopicsLimit?
        if f.isForum {
            allowed = true
        } else if f.linkedDiscussion == .linked {
            allowed = true
            limit = .discussion
        } else if let memberCount = f.memberCount {
            allowed = true
            if memberCount < minParticipants {
                limit = .participants(minParticipants)
            }
        }
        if allowed {
            dataSettings.append(.groupTopics(isEnabled: f.isForum, limit: limit))
            dataSettings.append(.groupTopicsInfo)
        }
    }
    if f.isAdmin || f.isCreator {
        settings.append(.groupMembers(count: f.memberCount))
        if !f.isGigagroup {
            settings.append(.groupPermissions(active: f.activePermissionCount, total: f.permissionTotal))
        }
        settings.append(.groupAdmins(count: f.adminCount))
        if f.requestCount > 0 {
            settings.append(.groupMemberRequests(count: f.requestCount))
        }
        settings.append(.groupRemovedUsers(count: f.kickedCount))
        settings.append(.groupRecentActions)
    }
    if f.isCreator {
        switch f.community {
        case let .linked(isLoaded):
            if isLoaded {
                community = [.groupCommunity, .groupRemoveFromCommunity]
            }
        case .none:
            community = [.groupAddToCommunity, .groupAddToCommunityInfo]
        }
        actions.append(.deleteGroup)
    }
    return [publicSettings, dataSettings, settings, community, actions].filter { !$0.isEmpty }
}

/// Today's `.legacyGroup` branch (`PeerInfoProfileItems.swift:1715-1884`): Group Type always "Private", Chat History
/// always "Hidden", Topics always "Disabled" (shown for the owner even before the app configuration loads), Admins
/// without a count; no Members, Removed Users, Recent Actions, Appearance, Linked Channel or Delete.
private func legacyGroupEditSections(_ f: ProfileGroupEditFacts) -> [[ProfileEditRow]] {
    var publicSettings: [ProfileEditRow] = []
    var settings: [ProfileEditRow] = []
    var community: [ProfileEditRow] = []
    var canViewAdmins = false
    if f.isCreator {
        if f.hasCachedData && f.canChangeUsername {
            publicSettings.append(.groupType(isPublic: false))
        }
        if !f.hasUsername {
            publicSettings.append(.groupInviteLinks(count: f.inviteCount))
        }
        publicSettings.append(.groupChatHistory(isVisible: false))
        var limit: ProfileTopicsLimit?
        if let minParticipants = f.forumMinParticipants, let memberCount = f.memberCount, memberCount < minParticipants {
            limit = .participants(minParticipants)
        }
        publicSettings.append(.groupTopics(isEnabled: false, limit: limit))
        publicSettings.append(.groupTopicsInfo)
        settings.append(.groupReactions(f.reactions))
        canViewAdmins = true
    } else if f.isAdmin {
        if f.adminCanChangeInfo {
            settings.append(.groupReactions(f.reactions))
        }
        if f.adminCanInviteUsers {
            settings.append(.groupInviteLinks(count: f.inviteCount))
        }
        canViewAdmins = true
    }
    if f.canManageWelcomeMessages {
        settings.append(.groupWelcomeMessages(text: f.welcomeText))
    }
    if canViewAdmins {
        settings.append(.groupPermissions(active: f.activePermissionCount, total: f.permissionTotal))
        settings.append(.groupAdmins(count: nil))
        if f.requestCount > 0 {
            settings.append(.groupMemberRequests(count: f.requestCount))
        }
    }
    if f.isCreator {
        community = [.groupAddToCommunity, .groupAddToCommunityInfo]
    }
    return [publicSettings, settings, community].filter { !$0.isEmpty }
}

/// What a group's edit row opens (today's items' actions); nil for the comments and the other kinds' rows.
public func profileGroupEditRowAction(_ row: ProfileEditRow) -> ProfileAction? {
    switch row {
    case .groupType:
        return .openGroupType
    case .groupChatHistory:
        return .openGroupChatHistory
    case .groupInviteLinks:
        return .openGroupInviteLinks
    case .groupLinkedChannel:
        return .openGroupLinkedChannel
    case .groupReactions:
        return .openGroupReactions
    case .groupWelcomeMessages:
        return .openGroupWelcomeMessages
    case .groupAppearance:
        return .openGroupAppearance
    case let .groupTopics(_, limit):
        if let limit {
            return .showTopicsLimited(limit)
        }
        return .openForumSettings
    case .groupMembers:
        return .openGroupMembersList
    case .groupPermissions:
        return .openGroupPermissions
    case .groupAdmins:
        return .openGroupAdmins
    case .groupMemberRequests:
        return .openGroupMemberRequests
    case .groupRemovedUsers:
        return .openGroupRemovedUsers
    case .groupRecentActions:
        return .openGroupRecentActions
    case .groupCommunity:
        return .openGroupCommunity
    case .groupRemoveFromCommunity:
        return .removeGroupFromCommunity
    case .groupAddToCommunity:
        return .addGroupToCommunity
    case .deleteGroup:
        return .deleteGroupFromEdit
    default:
        return nil
    }
}

/// How a group's Done ends (today's `PeerInfoScreen.swift:2013-2133`).
public enum ProfileGroupSave: Equatable {
    /// Nothing to save, or no right to: leave edit mode.
    case leave
    /// An empty title: shake it and stay; a legacy group's adds a haptic error.
    case invalidTitle(haptic: Bool)
    /// Save the changed fields together, then leave. `title`: nil when unchanged. `about`: nil when unchanged, `.some(nil)`
    /// to clear it.
    case save(title: String?, about: String??)
}

/// Today's decision. Ruled (slice 5c): a missing description counts as empty, so a Done without changes sends nothing;
/// today's compares the field's "" with a nil description and sends nil behind the overlay on every Done.
public func profileGroupSave(title: String, about: String, originalTitle: String, originalAbout: String?, canEditInfo: Bool, isLegacy: Bool) -> ProfileGroupSave {
    guard canEditInfo else {
        return .leave
    }
    if title.isEmpty {
        return .invalidTitle(haptic: isLegacy)
    }
    let newTitle: String? = title != originalTitle ? title : nil
    var newAbout: String??
    if about != (originalAbout ?? "") {
        newAbout = .some(about.isEmpty ? nil : about)
    }
    if newTitle == nil && newAbout == nil {
        return .leave
    }
    return .save(title: newTitle, about: newAbout)
}
