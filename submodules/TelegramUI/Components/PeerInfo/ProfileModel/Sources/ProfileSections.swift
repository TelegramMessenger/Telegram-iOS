import Foundation

/// The cards after the info card (slice 4a), as today's list sections (`InfoSection`, `PeerInfoProfileItems.swift:41-55`):
/// each has an optional header, its rows and an optional footer, in today's order. One stack of views draws them.
public struct ProfileSection: Equatable {
    public var id: ProfileSectionId
    public var header: ProfileSectionHeader?
    public var rows: [ProfileSectionRow]
    /// Under the card; a section with no rows is only its footer (a contact's verification).
    public var footer: ProfileSectionFooter?

    public init(id: ProfileSectionId, header: ProfileSectionHeader?, rows: [ProfileSectionRow], footer: ProfileSectionFooter?) {
        self.id = id
        self.header = header
        self.rows = rows
        self.footer = footer
    }
}

/// Today's sections after `peerInfo`, by name.
public enum ProfileSectionId: Equatable {
    /// The user's actions (slice 1's actions card); for a bot, today's `.peerInfo` rows after the info card, or
    /// `.peerInfoTrailing` once a footer moved the cursor.
    case actions
    case agentProviders
    /// A bot's balances (slice 4b): between the providers and the permissions.
    case balances
    case permissions
    case affiliate
    /// An own bot's Invite to Bot card, after its other cards.
    case botInvite
    /// A group's or channel's settings card for its admins (`.peerSettings`, slice 5a): Balance, Group Settings.
    case peerSettings
    /// A group's short member list (`.peerMembers`): Add Members and up to five members.
    case members
    /// A channel's `.peerMembers` (slice 6a): Administrators, Subscribers, Member Requests, Balance, Channel Settings.
    case channelMembers
    /// A channel's direct messages card (`.channelMonoforum`).
    case directMessages
}

public enum ProfileSectionHeader: Equatable {
    /// `PeerInfo_Permissions_Title`.
    case permissions
    /// `PeerInfo_BotBalance_Title`.
    case balance
}

public enum ProfileSectionRow: Equatable {
    /// An info row moved after a footer (today's cursor).
    case info(ProfileInfoRow)
    case action(ProfileActionRow)
    /// `Bot_AddToChat` (accent).
    case addToGroup
    /// `PeerInfo_InviteToBot` (accent, an own bot): the owner invites users to a chat with the bot.
    case inviteToBot
    case agentProvider(ProfileAgentProviderRow)
    /// `Agent_AddAnotherProvider`.
    case agentAddProvider
    /// A web app permission's switch.
    case permission(ProfileBotPermissionKind, isOn: Bool)
    /// `PeerInfo_ItemAffiliateProgram_Title` with the commission's badge.
    case affiliate(permille: Int32)
    /// An own bot's Bot Settings (`Bot_Settings`): edit mode (slice 4b).
    case botSettings
    /// The bot's TON and Stars balances (`PeerInfo_BotBalance_Ton`, `_Stars`).
    case balanceTon
    case balanceStars
    /// A group's or channel's Balance (`PeerInfo_Bot_Balance`, the revenue the account may view; slice 5a).
    case peerBalance
    /// `Group_Info_Settings`: edit mode (5c).
    case groupSettings
    /// `GroupInfo_AddParticipant` (accent, add-person icon): Add Members (5b).
    case addMembers
    /// A member of the short list, by peer id; the screen draws today's member row.
    case member(peerId: Int64)
    /// A channel's rows (slice 6a): counts as today's labels show them.
    case channelAdmins(count: Int?)
    case channelSubscribers(count: Int?)
    case memberRequests(count: Int)
    case channelSettings
    /// The channel's direct messages as a chat-list row (today's `PeerInfoScreenPersonalChannelItem`).
    case directMessagesCard
}

/// A comment under a card (today's `PeerInfoScreenCommentItem`s).
public enum ProfileSectionFooter: Equatable {
    /// The user's verification (item 9004).
    case verification
    /// `PeerInfo_AppFooter`, under a web app's about.
    case appFooter
    /// `PeerInfo_AppFooterAdmin`, under an own bot's about (slice 4b).
    case appFooterAdmin
    /// `Agent_AddKeyInfo`, under an agent's Add Key.
    case agentAddKeyInfo
    /// `Agent_ProvidersInfo`.
    case agentProvidersInfo
    /// `PeerInfo_ItemAffiliateProgram_Footer(name, permille)`.
    case affiliate(permille: Int32)
    /// `Bot_AddToChatInfo`.
    case addToGroupInfo
    /// `PeerInfo_ManagedBotFooter(name)`, with the managed-bot icon; its link opens the managing bot.
    case managedBy(name: String)
    /// `PeerInfo_PrivateShareLinkInfo`, under a private group's topic link (slice 5d).
    case privateShareLinkInfo
}
