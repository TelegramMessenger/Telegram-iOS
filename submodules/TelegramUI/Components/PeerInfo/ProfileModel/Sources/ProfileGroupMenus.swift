import Foundation

/// What a group's More menu reads (slice 5b, M §4a), resolved by the screen's adapter from today's conditions.
public struct ProfileGroupMenuInput: Equatable {
    public var isLegacy: Bool
    public var isOwner: Bool
    /// A supergroup's admin (`adminRights != nil`), a legacy group's admin role.
    public var isAdmin: Bool
    /// The viewer is a member (`participationStatus == .member`, a legacy group's `.Member`): Leave and Delete need it.
    public var isMember: Bool
    /// A supergroup's items that read `CachedChannelData` wait for it (Boost, Archived Stories, Statistics, Translate,
    /// Delete Group); a legacy group's Translate reads `CachedGroupData`.
    public var hasCachedData: Bool
    public var canEditStories: Bool
    public var canViewStats: Bool
    public var translationHidden: Bool
    /// Today's `canSetupAutoremoveTimeout`: a supergroup's `.changeInfo`, a legacy group's not `banChangeInfo`.
    public var canSetAutoDelete: Bool
    public var autoDeleteSeconds: Int32?
    /// Today's `ClearPeerHistory` for the group: for me (a private group), for everyone (`.canDeleteHistory`).
    public var canClearForMe: Bool
    public var canClearForEveryone: Bool
    /// The header shows Leave (it folds into More with five buttons or for those who manage the group).
    public var leaveInHeader: Bool
    /// A supergroup's `CachedChannelData.flags ∋ .canDeleteHistory` (its owner's Delete Group).
    public var canDeleteHistory: Bool
    /// A broadcast channel's menu (slice 6b, N §4a).
    public var isBroadcast: Bool = false
    /// The channel's cached `.starGiftsAvailable`: Send a Gift.
    public var starGiftsAvailable: Bool = false
    /// The header's Search folded into More (today's two button sets' difference, PBA:452-462).
    public var searchInMore: Bool = false
    /// A linked discussion group the row has no Discuss for (PBA:464-480).
    public var showsViewDiscussion: Bool = false

    public init(isLegacy: Bool, isOwner: Bool, isAdmin: Bool, isMember: Bool, hasCachedData: Bool, canEditStories: Bool, canViewStats: Bool, translationHidden: Bool, canSetAutoDelete: Bool, autoDeleteSeconds: Int32?, canClearForMe: Bool, canClearForEveryone: Bool, leaveInHeader: Bool, canDeleteHistory: Bool) {
        self.isLegacy = isLegacy
        self.isOwner = isOwner
        self.isAdmin = isAdmin
        self.isMember = isMember
        self.hasCachedData = hasCachedData
        self.canEditStories = canEditStories
        self.canViewStats = canViewStats
        self.translationHidden = translationHidden
        self.canSetAutoDelete = canSetAutoDelete
        self.autoDeleteSeconds = autoDeleteSeconds
        self.canClearForMe = canClearForMe
        self.canClearForEveryone = canClearForEveryone
        self.leaveInHeader = leaveInHeader
        self.canDeleteHistory = canDeleteHistory
    }
}

private func groupEntry(_ kind: ProfileMenuItemKind, _ action: ProfileAction?, destructive: Bool = false, submenu: [ProfileMenuEntry]? = nil) -> ProfileMenuEntry {
    return .item(ProfileMenuItem(kind: kind, isDestructive: destructive, action: action, submenu: submenu))
}

/// Clear Messages for a group (today's `openClearHistory` with `ClearPeerHistory`): Back, the group's title, then for
/// everyone and for me as the history allows.
public func profileGroupClearHistoryMenu(canClearForMe: Bool, canClearForEveryone: Bool) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = [groupEntry(.back, nil), .separator, groupEntry(.clearGroupConfirmationTitle, nil)]
    if canClearForEveryone {
        // A group's "Delete for Everyone" (`Conversation_DeleteMessagesForEveryone`), not a user's "Delete for <name>".
        entries.append(groupEntry(.deleteMessagesForEveryone, .clearHistory(forEveryone: true), destructive: true))
    }
    if canClearForMe {
        entries.append(groupEntry(.deleteForMe, .clearHistory(forEveryone: false), destructive: true))
    }
    return entries
}

/// A group's More menu in today's order (`PeerInfoScreenPerformButtonAction.swift:922-1280`). A supergroup: Boost,
/// Archived Stories, Statistics, Translate (with the cached data), Report (not for its admins), Auto-Delete, Clear
/// Messages, then Leave (primary) and Delete Group after a separator when Leave is not in the header. A legacy group:
/// Auto-Delete, Translate, Report (not for its creator), Clear Messages, then Leave (destructive) and its creator's
/// Delete Group.
public func profileGroupMoreMenu(_ input: ProfileGroupMenuInput) -> [ProfileMenuEntry] {
    var items: [ProfileMenuEntry] = []
    // Today's head, before every branch: the header's folded Search, then View Discussion (PBA:452-482).
    if input.searchInMore {
        items.append(groupEntry(.searchInChat, .searchInChat))
    }
    if input.showsViewDiscussion {
        items.append(groupEntry(.viewDiscussion, .openDiscussion))
    }
    let autoDelete = groupEntry(.autoDelete(current: input.autoDeleteSeconds), nil, submenu: profileAutoDeleteMenu(current: input.autoDeleteSeconds, isChannel: input.isBroadcast))
    let clear = groupEntry(.clearMessages, nil, submenu: profileGroupClearHistoryMenu(canClearForMe: input.canClearForMe, canClearForEveryone: input.canClearForEveryone))
    let canClear = input.canClearForMe || input.canClearForEveryone
    if input.isLegacy {
        if input.canSetAutoDelete {
            items.append(autoDelete)
        }
        if input.hasCachedData && input.translationHidden {
            items.append(groupEntry(.translate, .translateChat))
        }
        if !input.isOwner {
            items.append(groupEntry(.report, .report))
        }
        if canClear {
            items.append(clear)
        }
        if input.isMember && !input.leaveInHeader {
            if !items.isEmpty {
                items.append(.separator)
            }
            items.append(groupEntry(.leaveGroup, .leaveGroup, destructive: true))
            if input.isOwner {
                items.append(groupEntry(.deleteGroup, .deleteGroup, destructive: true))
            }
        }
        return items
    }

    if input.isBroadcast {
        // A broadcast (PBA:921-1111): Send a Gift, Boost Channel, Archived Stories, Statistics, Translate (with the
        // cached data); Report (not for its admins or owner); Auto-Delete; Clear (for everyone only); then a destructive
        // Leave Channel. Never Delete Channel (an edit row only).
        if input.hasCachedData {
            if input.starGiftsAvailable {
                items.append(groupEntry(.sendGift, .sendGift))
            }
            items.append(groupEntry(.boostChannel, .openBoost))
            if input.canEditStories {
                items.append(groupEntry(.archivedStories, .openArchivedStories))
            }
            if input.canViewStats {
                items.append(groupEntry(.statistics, .openGroupStats))
            }
            if input.translationHidden {
                items.append(groupEntry(.translate, .translateChat))
            }
        }
        if !input.isAdmin && !input.isOwner {
            items.append(groupEntry(.report, .report))
        }
        if input.canSetAutoDelete {
            items.append(autoDelete)
        }
        if canClear {
            items.append(clear)
        }
        if input.isMember && !input.leaveInHeader {
            if !items.isEmpty {
                items.append(.separator)
            }
            items.append(groupEntry(.leaveChannel, .leaveGroup, destructive: true))
        }
        return items
    }
    if input.hasCachedData {
        items.append(groupEntry(.boostGroup, .openBoost))
        if input.canEditStories {
            items.append(groupEntry(.archivedStories, .openArchivedStories))
        }
        if input.canViewStats {
            items.append(groupEntry(.statistics, .openGroupStats))
        }
        if input.translationHidden {
            items.append(groupEntry(.translate, .translateChat))
        }
    }
    if !input.isAdmin && !input.isOwner {
        items.append(groupEntry(.report, .report))
    }
    if input.canSetAutoDelete {
        items.append(autoDelete)
    }
    if canClear {
        items.append(clear)
    }
    if input.isMember && !input.leaveInHeader {
        if !items.isEmpty {
            items.append(.separator)
        }
        // Today's supergroup Leave is drawn in the primary colour (a legacy group's is destructive).
        items.append(groupEntry(.leaveGroup, .leaveGroup))
        if input.hasCachedData && input.canDeleteHistory {
            items.append(groupEntry(.deleteGroup, .deleteGroup, destructive: true))
        }
    }
    return items
}

/// A member's role in their group, as today's `PeerInfoMemberRole`.
public enum ProfileMemberRole: Equatable {
    case member
    case admin
    case creator
}

/// What a member's menu reads (M §5, `availableActionsForMemberOfPeer` resolved by the screen).
public struct ProfileMemberMenuInput: Equatable {
    public var peerId: Int64
    public var isSelf: Bool
    public var role: ProfileMemberRole
    public var hasRank: Bool
    public var canEditRank: Bool
    public var canPromote: Bool
    /// Today's `.restrict` action: Restrict (a supergroup's) and Remove.
    public var canRestrict: Bool
    /// A supergroup (a channel): Promote and Restrict are its only (today's channel-only items).
    public var isChannelGroup: Bool

    public init(peerId: Int64, isSelf: Bool, role: ProfileMemberRole, hasRank: Bool, canEditRank: Bool, canPromote: Bool, canRestrict: Bool, isChannelGroup: Bool) {
        self.peerId = peerId
        self.isSelf = isSelf
        self.role = role
        self.hasRank = hasRank
        self.canEditRank = canEditRank
        self.canPromote = canPromote
        self.canRestrict = canRestrict
        self.isChannelGroup = isChannelGroup
    }
}

/// A member's menu in today's order (`PeerInfoScreenOpenMember.swift:15-97`): Send Message (not on the viewer's own row),
/// the rank (an admin's or the creator's is the admin rank), Promote or Edit Admin, Restrict, Remove (destructive). Empty:
/// the long press is cancelled.
public func profileMemberMenu(_ input: ProfileMemberMenuInput) -> [ProfileMenuEntry] {
    var items: [ProfileMenuEntry] = []
    if !input.isSelf {
        items.append(groupEntry(.memberSendMessage, .memberSendMessage(input.peerId)))
    }
    if input.canEditRank {
        let kind: ProfileMenuItemKind
        switch input.role {
        case .creator, .admin:
            kind = .memberEditAdminRank
        case .member:
            kind = input.hasRank ? .memberEditRank : .memberAddRank
        }
        items.append(groupEntry(kind, .memberEditRank(input.peerId)))
    }
    if input.canPromote && input.isChannelGroup {
        items.append(groupEntry(input.role == .admin ? .memberEditAdmin : .memberPromote, .memberPromote(input.peerId)))
    }
    if input.canRestrict {
        if input.isChannelGroup {
            items.append(groupEntry(.memberRestrict, .memberRestrict(input.peerId)))
        }
        items.append(groupEntry(.memberRemove, .memberRemove(input.peerId), destructive: true))
    }
    return items
}

/// A member's row (slice 5b, today's `PeerInfoScreenMemberItem`, `PeerInfoProfileItems.swift:937-959`): another
/// member's tap opens their profile; the viewer's own opens the rank screen where ranks are editable, else does nothing.
/// The long press is the member menu.
public func profileMemberRowInteraction(_ input: ProfileMemberMenuInput) -> ProfileRowInteraction {
    let tap: ProfileRowTap
    if input.isSelf {
        tap = input.canEditRank ? .perform(.memberEditRank(input.peerId)) : .none
    } else {
        tap = .perform(.openMember(input.peerId))
    }
    return ProfileRowInteraction(tap: tap, menu: profileMemberMenu(input))
}

/// Which member an action names by id (slice 5b review I2): the current short list's, else the one recorded when its
/// menu opened or an earlier list held it.
public func profileResolveMember<Member>(_ id: Int64, current: [Int64: Member], recorded: [Int64: Member]) -> Member? {
    return current[id] ?? recorded[id]
}
