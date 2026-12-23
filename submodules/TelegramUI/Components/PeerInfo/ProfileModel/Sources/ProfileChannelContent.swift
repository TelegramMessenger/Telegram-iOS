import Foundation

/// What a broadcast channel's profile reads beyond the header (slice 6a, N §3), as plain values from the screen's
/// adapter, each read as today's `infoItems` reads it (`PeerInfoProfileItems.swift:630-884`).
public struct ProfileChannelSnapshot: Equatable {
    /// The channel's cached data is loaded: today's description and warnings wait for it.
    public var hasCachedData: Bool
    /// A public channel's usernames (`https://t.me/<main>`, "also @…"); nil for a private channel.
    public var link: ProfileUsernames?
    public var description: String?
    /// Linked to a community the viewer belongs to (today's community card).
    public var showsCommunityCard: Bool
    /// The owner or an admin who may ban users: Administrators, Subscribers and Member Requests (PIT:783-804).
    public var canViewMembers: Bool
    public var adminCount: Int?
    public var memberCount: Int?
    /// Pending join requests (loaded for the owner and admins who invite).
    public var requestCount: Int
    /// The owner or any admin, with revenue the account may view above zero overall (PIT:809-855).
    public var showsBalance: Bool
    /// The owner or any admin: Channel Settings (PIT:857-866).
    public var showsSettings: Bool
    /// `manageDirect` on a channel with direct messages and their data loaded (PIT:869-882).
    public var showsDirectMessagesCard: Bool
    /// The More menu's facts (slice 6b).
    public var menu: ProfileGroupMenuInput?
    /// Edit mode's inputs (slice 6c): nil for a viewer who may not edit.
    public var edit: ProfileChannelEdit?

    public init(hasCachedData: Bool = true, link: ProfileUsernames? = nil, description: String? = nil, showsCommunityCard: Bool = false, canViewMembers: Bool = false, adminCount: Int? = nil, memberCount: Int? = nil, requestCount: Int = 0, showsBalance: Bool = false, showsSettings: Bool = false, showsDirectMessagesCard: Bool = false) {
        self.hasCachedData = hasCachedData
        self.link = link
        self.description = description
        self.showsCommunityCard = showsCommunityCard
        self.canViewMembers = canViewMembers
        self.adminCount = adminCount
        self.memberCount = memberCount
        self.requestCount = requestCount
        self.showsBalance = showsBalance
        self.showsSettings = showsSettings
        self.showsDirectMessagesCard = showsDirectMessagesCard
    }
}

/// A channel's content in today's order (`InfoSection`, PIT:42-56): the community card; the info card (link,
/// description or a fake or scam warning) with the verification comment under it; `.peerMembers` (Administrators,
/// Subscribers, Member Requests, Balance, Channel Settings); `.channelMonoforum` (the Direct Messages card).
func profileChannelContent(_ s: ProfileSnapshot, channel: ProfileChannelSnapshot) -> ProfileContent {
    var leadingCards: [ProfileLeadingCard] = []
    if channel.showsCommunityCard {
        leadingCards.append(.community)
    }
    var infoRows: [ProfileInfoRow] = []
    if let link = channel.link, !link.main.isEmpty {
        infoRows.append(.groupLink(main: link.main, additional: link.additional))
    }
    if channel.hasCachedData {
        let hasDescription = !(channel.description ?? "").isEmpty
        if s.isFake {
            infoRows.append(.fakeChannelWarning(canCopy: hasDescription))
        } else if s.isScam {
            infoRows.append(.scamChannelWarning(canCopy: hasDescription))
        } else if let description = channel.description, !description.isEmpty {
            infoRows.append(.channelDescription(description))
        }
    }
    var sections: [ProfileSection] = []
    // Today's are all inside `if let cachedData` (PIT:783-866); a zero count shows nothing (`count == 0 ? ""`).
    var memberRows: [ProfileSectionRow] = []
    if channel.hasCachedData {
        if channel.canViewMembers {
            memberRows.append(.channelAdmins(count: channel.adminCount.flatMap { $0 == 0 ? nil : $0 }))
            memberRows.append(.channelSubscribers(count: channel.memberCount.flatMap { $0 == 0 ? nil : $0 }))
            if channel.requestCount > 0 {
                memberRows.append(.memberRequests(count: channel.requestCount))
            }
        }
        if channel.showsBalance {
            memberRows.append(.peerBalance)
        }
        if channel.showsSettings {
            memberRows.append(.channelSettings)
        }
    }
    if !memberRows.isEmpty {
        sections.append(ProfileSection(id: .channelMembers, header: nil, rows: memberRows, footer: nil))
    }
    // Today's card is inside `if let cachedData` too (PIT:869-882).
    if channel.hasCachedData && channel.showsDirectMessagesCard {
        sections.append(ProfileSection(id: .directMessages, header: nil, rows: [.directMessagesCard], footer: nil))
    }
    return ProfileContent(leadingCards: leadingCards, infoRows: infoRows, infoFooter: s.hasVerification ? .verification : nil, sections: sections)
}
