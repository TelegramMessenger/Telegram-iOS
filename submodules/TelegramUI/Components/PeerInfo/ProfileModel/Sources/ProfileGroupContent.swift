import Foundation

/// A group's members as today's data holds them (`PeerInfoMembersData`, M §0): five loaded members or fewer are rows in
/// the info list (`.shortList`), more open the Members tab (`.longList`); unknown until the members load.
public enum ProfileGroupMembers: Equatable {
    case unknown
    /// The members' peer ids in today's order.
    case short([Int64])
    case long
}

/// What a group's profile reads beyond the header (slice 5a, M §3), as plain values from the screen's adapter: a legacy
/// group, a supergroup, a forum, a gigagroup or a geo group (they differ in their actions and edit rows, not here).
public struct ProfileGroupSnapshot: Equatable {
    /// A legacy (basic) group: no link, no Balance, no Group Settings row.
    public var isLegacy: Bool
    /// A forum: its avatar is a rounded rect (the header's, not a row's).
    public var isForum: Bool
    /// The group's cached data is loaded: today's description, warnings, Balance and Group Settings wait for it.
    public var hasCachedData: Bool
    /// A public supergroup's usernames (`https://t.me/<main>`, "also @…"); nil for a private group and a legacy group.
    public var link: ProfileUsernames?
    public var description: String?
    /// The group is linked to a community the viewer belongs to (today's community card, `PeerInfoProfileItems.swift:767`).
    public var showsCommunityCard: Bool
    /// A supergroup's admin or owner (`adminRights != nil || isCreator`): Balance's and Group Settings' gate.
    public var isAdminOrOwner: Bool
    /// The revenue the account may view is above zero (`canViewRevenue` / `canViewStarsRevenue`, an overall balance).
    public var showsBalance: Bool
    /// Today's Add Members gate (`PeerInfoProfileItems.swift:908-935`).
    public var canAddMembers: Bool
    public var members: ProfileGroupMembers
    /// The More menu's facts (slice 5b); nil until the adapter has them.
    public var menu: ProfileGroupMenuInput?
    /// Edit mode's inputs (slice 5c); nil where the profile does not edit.
    public var edit: ProfileGroupEdit?
    /// A forum topic's profile (slice 5d): its own header, link and Edit; nil for the group's own profile.
    public var topic: ProfileTopic?

    public init(isLegacy: Bool = false, isForum: Bool = false, hasCachedData: Bool = true, link: ProfileUsernames? = nil, description: String? = nil, showsCommunityCard: Bool = false, isAdminOrOwner: Bool = false, showsBalance: Bool = false, canAddMembers: Bool = false, members: ProfileGroupMembers = .unknown) {
        self.isLegacy = isLegacy
        self.isForum = isForum
        self.hasCachedData = hasCachedData
        self.link = link
        self.description = description
        self.showsCommunityCard = showsCommunityCard
        self.isAdminOrOwner = isAdminOrOwner
        self.showsBalance = showsBalance
        self.canAddMembers = canAddMembers
        self.members = members
    }
}

/// A group's content, in today's order (`InfoSection`, M §3 "Order"): the community card; the info card (link,
/// description or a fake or scam warning) with the verification comment under it; `.peerSettings` (Balance, Group
/// Settings); `.peerMembers` (Add Members, the short list).
func profileGroupContent(_ s: ProfileSnapshot, group: ProfileGroupSnapshot) -> ProfileContent {
    // A topic: its link, and for a private group the private-share comment; none of the group's rows (M §7).
    if let topic = group.topic {
        return ProfileContent(infoRows: [.topicLink(topic.link)], infoFooter: topic.isPublic ? nil : .privateShareLinkInfo, sections: [])
    }
    var leadingCards: [ProfileLeadingCard] = []
    if group.showsCommunityCard {
        leadingCards.append(.community)
    }

    var infoRows: [ProfileInfoRow] = []
    if !group.isLegacy, let link = group.link, !link.main.isEmpty {
        infoRows.append(.groupLink(main: link.main, additional: link.additional))
    }
    if group.hasCachedData {
        let hasDescription = !(group.description ?? "").isEmpty
        if s.isFake {
            infoRows.append(.fakeGroupWarning(canCopy: hasDescription))
        } else if s.isScam {
            infoRows.append(.scamGroupWarning(canCopy: hasDescription))
        } else if let description = group.description, !description.isEmpty {
            infoRows.append(.groupDescription(description))
        }
    }

    var sections: [ProfileSection] = []
    if !group.isLegacy, group.hasCachedData, group.isAdminOrOwner {
        var rows: [ProfileSectionRow] = []
        if group.showsBalance {
            rows.append(.peerBalance)
        }
        rows.append(.groupSettings)
        sections.append(ProfileSection(id: .peerSettings, header: nil, rows: rows, footer: nil))
    }
    if case let .short(memberIds) = group.members {
        var rows: [ProfileSectionRow] = []
        if group.canAddMembers {
            rows.append(.addMembers)
        }
        rows.append(contentsOf: memberIds.map { ProfileSectionRow.member(peerId: $0) })
        sections.append(ProfileSection(id: .members, header: nil, rows: rows, footer: nil))
    }

    return ProfileContent(leadingCards: leadingCards, infoRows: infoRows, infoFooter: s.hasVerification ? .verification : nil, sections: sections)
}
