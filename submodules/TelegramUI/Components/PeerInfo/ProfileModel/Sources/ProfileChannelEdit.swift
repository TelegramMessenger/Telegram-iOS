import Foundation

/// A broadcast's Discussion row label (PIT:1220-1239): "..." until the cached data, the group's "@username" or title, or
/// Add.
public enum ProfileChannelDiscussionLabel: Equatable {
    case loading
    case add
    case username(String)
    case title(String)
}

/// A broadcast's Direct Messages row label (PIT:1307-1345): Off without direct messages; the monoforum's price ("*" and
/// the formatted amount) or Free; " " while the monoforum peer is missing.
public enum ProfileChannelDirectMessagesLabel: Equatable {
    case off
    case free
    case stars(String)
    case pending
}

/// A channel's allowed reactions, as the cached `reactionSettings` holds them.
public enum ProfileReactionsSetting: Equatable {
    case all
    case empty
    case limited(Int)
}

/// Today's Reactions label for a broadcast (PIT:1241-1267): All; Disabled, or "1" with Stars reactions only; the count,
/// plus one with Stars reactions; "" before the settings are known.
public func profileChannelReactionsLabel(_ setting: ProfileReactionsSetting?, starsAllowed: Bool) -> ProfileGroupReactionsLabel {
    guard let setting else {
        return .unknown
    }
    switch setting {
    case .all:
        return .all
    case .empty:
        return starsAllowed ? .limited(1) : .disabled
    case let .limited(count):
        return .limited(count + (starsAllowed ? 1 : 0))
    }
}

/// What a broadcast's edit rows read (slice 6c, N §6.1), resolved by the screen's adapter as today's `editingItems`
/// `.broadcast` reads them (not gated on the cached data, as today's).
public struct ProfileChannelEditFacts: Equatable {
    public var isCreator: Bool
    /// `adminRights != nil`.
    public var isAdmin: Bool
    public var hasUsername: Bool
    /// `hasPermission(.changeInfo)`: Type, Discussion, Reactions, Appearance, Auto-Translate, Direct Messages, Affiliate.
    public var canChangeInfo: Bool
    /// A non-owner admin's `canInviteUsers`: Invite Links.
    public var adminCanInviteUsers: Bool
    /// `hasPermission(.banMembers)`: the members' rows (for the owner or an admin).
    public var canBanMembers: Bool
    public var canManageWelcomeMessages: Bool
    /// The cached `.canViewStats`: Statistics and Boosts.
    public var canViewStats: Bool
    public var inviteCount: Int
    public var discussion: ProfileChannelDiscussionLabel
    public var reactions: ProfileGroupReactionsLabel
    public var welcomeText: String?
    /// The "+1" boost badge below level 1.
    public var appearanceNeedsBoost: Bool
    public var autoTranslateOn: Bool
    /// Below the boost level Auto-Translate needs (from the screen's boost status; locked until it is known).
    public var autoTranslateLocked: Bool
    public var directMessages: ProfileChannelDirectMessagesLabel
    /// changeInfo with the direct messages card's data (`personalChannel`, the monoforum's): the card in edit mode.
    public var hasDirectMessagesCard: Bool
    public var requestCount: Int
    public var memberCount: Int?
    public var adminCount: Int?
    public var kickedCount: Int?
    /// The app configuration's `starref_connect_allowed`.
    public var canJoinAffiliate: Bool
    public var community: ProfileGroupCommunityFacts

    public init(isCreator: Bool = false, isAdmin: Bool = false, hasUsername: Bool = false, canChangeInfo: Bool = false, adminCanInviteUsers: Bool = false, canBanMembers: Bool = false, canManageWelcomeMessages: Bool = false, canViewStats: Bool = false, inviteCount: Int = 0, discussion: ProfileChannelDiscussionLabel = .loading, reactions: ProfileGroupReactionsLabel = .unknown, welcomeText: String? = nil, appearanceNeedsBoost: Bool = false, autoTranslateOn: Bool = false, autoTranslateLocked: Bool = true, directMessages: ProfileChannelDirectMessagesLabel = .off, hasDirectMessagesCard: Bool = false, requestCount: Int = 0, memberCount: Int? = nil, adminCount: Int? = nil, kickedCount: Int? = nil, canJoinAffiliate: Bool = false, community: ProfileGroupCommunityFacts = .none) {
        self.isCreator = isCreator
        self.isAdmin = isAdmin
        self.hasUsername = hasUsername
        self.canChangeInfo = canChangeInfo
        self.adminCanInviteUsers = adminCanInviteUsers
        self.canBanMembers = canBanMembers
        self.canManageWelcomeMessages = canManageWelcomeMessages
        self.canViewStats = canViewStats
        self.inviteCount = inviteCount
        self.discussion = discussion
        self.reactions = reactions
        self.welcomeText = welcomeText
        self.appearanceNeedsBoost = appearanceNeedsBoost
        self.autoTranslateOn = autoTranslateOn
        self.autoTranslateLocked = autoTranslateLocked
        self.directMessages = directMessages
        self.hasDirectMessagesCard = hasDirectMessagesCard
        self.requestCount = requestCount
        self.memberCount = memberCount
        self.adminCount = adminCount
        self.kickedCount = kickedCount
        self.canJoinAffiliate = canJoinAffiliate
        self.community = community
    }
}

/// A broadcast's edit mode (slice 6c): the fields' start values, whether the info may be edited (the title, description,
/// photo and the save: `changeInfo`), and the rows' facts.
public struct ProfileChannelEdit: Equatable {
    public var title: String
    public var about: String?
    public var canEditInfo: Bool
    public var facts: ProfileChannelEditFacts

    public init(title: String, about: String?, canEditInfo: Bool, facts: ProfileChannelEditFacts) {
        self.title = title
        self.about = about
        self.canEditInfo = canEditInfo
        self.facts = facts
    }
}

/// A broadcast's edit page: the description where the info may be edited, then the rows.
public func profileChannelEditPageSections(_ edit: ProfileChannelEdit?) -> [[ProfileEditRow]] {
    guard let edit else {
        return []
    }
    return (edit.canEditInfo ? [[.note]] : []) + profileChannelEditSections(edit.facts)
}

/// A broadcast's edit rows in today's sections and order (PIT:973-985, :1172-1461): settings (Type, Invite Links,
/// Discussion, Reactions, Welcome, Appearance, Auto-Translate, Direct Messages); additional settings (Administrators,
/// Subscribers, Requests, Statistics, Removed Users, Recent Actions, Affiliate Programs); the owner's community; the
/// owner's Delete Channel; the direct messages card after the settings (slice 6d). Empty sections are dropped.
public func profileChannelEditSections(_ f: ProfileChannelEditFacts) -> [[ProfileEditRow]] {
    var settings: [ProfileEditRow] = []
    var directMessagesCard: [ProfileEditRow] = []
    var additional: [ProfileEditRow] = []
    var community: [ProfileEditRow] = []
    var actions: [ProfileEditRow] = []
    let nonZero: (Int?) -> Int? = { value in
        return value.flatMap { $0 == 0 ? nil : $0 }
    }
    if f.canChangeInfo {
        settings.append(.channelType(isPublic: f.hasUsername))
    }
    if (f.isCreator && !f.hasUsername) || (!f.isCreator && f.adminCanInviteUsers) {
        settings.append(.groupInviteLinks(count: f.inviteCount))
    }
    if f.canChangeInfo {
        settings.append(.channelDiscussion(f.discussion))
        settings.append(.channelReactions(f.reactions))
    }
    if f.canManageWelcomeMessages {
        settings.append(.groupWelcomeMessages(text: f.welcomeText))
    }
    if f.canChangeInfo {
        settings.append(.channelAppearance(needsBoost: f.appearanceNeedsBoost))
        settings.append(.channelAutoTranslate(isOn: f.autoTranslateOn, isLocked: f.autoTranslateLocked))
        settings.append(.channelDirectMessages(f.directMessages))
        // The card in a section of its own after the settings (`.linkedMonoforum`, PIT:1347-1360).
        if f.hasDirectMessagesCard {
            directMessagesCard.append(.channelDirectMessagesCard)
        }
    }
    let canEditMembers = f.canBanMembers && (f.isAdmin || f.isCreator)
    if canEditMembers {
        additional.append(.groupAdmins(count: nonZero(f.adminCount)))
        additional.append(.channelSubscribers(count: nonZero(f.memberCount)))
        if f.requestCount > 0 {
            additional.append(.groupMemberRequests(count: f.requestCount))
        }
    }
    if f.canViewStats {
        additional.append(.channelStatistics)
    }
    if canEditMembers {
        additional.append(.groupRemovedUsers(count: nonZero(f.kickedCount)))
        additional.append(.groupRecentActions)
    }
    if f.canChangeInfo && f.canJoinAffiliate {
        additional.append(.channelAffiliatePrograms)
    }
    if f.isCreator {
        switch f.community {
        case let .linked(isLoaded):
            if isLoaded {
                community = [.groupCommunity, .channelRemoveFromCommunity]
            }
        case .none:
            community = [.channelAddToCommunity, .channelAddToCommunityInfo]
        }
        actions.append(.deleteChannel)
    }
    return [settings, directMessagesCard, additional, community, actions].filter { !$0.isEmpty }
}

/// What a broadcast's edit row opens: the group's flows where today's screen is the same, the channel's own otherwise;
/// nil for the comment and other kinds' rows.
public func profileChannelEditRowAction(_ row: ProfileEditRow) -> ProfileAction? {
    switch row {
    case .channelType:
        return .openGroupType
    case .channelDiscussion:
        return .openGroupLinkedChannel
    case .channelReactions:
        return .openChannelReactions
    case .channelAppearance:
        return .openGroupAppearance
    case let .channelAutoTranslate(_, isLocked):
        // Locked, the row only explains (today's captured `isLocked`).
        return isLocked ? .showChannelAutoTranslateLocked : .toggleChannelAutoTranslate
    case .channelDirectMessages:
        return .openChannelDirectMessagesSettings
    case .channelDirectMessagesCard:
        // As at rest: today's `openChat(peerId)` with keepStack .always (6d review I1).
        return .openPersonalChannel
    case .channelSubscribers:
        return .openGroupMembersList
    case .channelStatistics:
        return .openGroupStats
    case .channelAffiliatePrograms:
        return .openChannelAffiliatePrograms
    case .channelRemoveFromCommunity:
        return .removeGroupFromCommunity
    case .channelAddToCommunity:
        return .addGroupToCommunity
    case .deleteChannel:
        return .deleteGroupFromEdit
    case .groupInviteLinks, .groupWelcomeMessages, .groupAdmins, .groupMemberRequests, .groupRemovedUsers, .groupRecentActions, .groupCommunity:
        return profileGroupEditRowAction(row)
    default:
        return nil
    }
}
