import Foundation

/// What a bot's profile reads beyond a user's (slice 4a), as plain values from the screen's adapter.
public struct ProfileBotSnapshot: Equatable {
    /// The user's cached data is loaded: today's about block (the about, its button and footer, the agent's providers,
    /// the affiliate program) needs it (`PeerInfoProfileItems.swift:232`).
    public var hasCachedData: Bool
    /// `botInfo.flags ∋ .hasWebApp`: the about's Open App.
    public var hasWebApp: Bool
    /// `botInfo.flags ∋ .worksWithGroups`: Add to Group.
    public var worksWithGroups: Bool
    /// The bot that manages this one (`PeerInfoScreenData.managedByBot`), its compact name.
    public var managedByName: String?
    /// An agent bot's keys, once its settings are loaded (`agentSettingsContext` and `agentState.settings`).
    public var agent: ProfileAgentSnapshot?
    /// The affiliate program's commission, when it has no end date and the app configuration allows joining
    /// (`starref_connect_allowed`).
    public var affiliatePermille: Int32?
    public var permissions: ProfileBotPermissionFacts
    /// The account's own bot (`botInfo.flags ∋ .canEdit`, slice 4b): the admin footer, Bot Settings, no affiliate card
    /// and no Report.
    public var isOwn: Bool
    /// Revenue the account sees (today's balance rows' gates).
    public var revenue: ProfileBotRevenue

    public init(hasCachedData: Bool = true, hasWebApp: Bool = false, worksWithGroups: Bool = false, managedByName: String? = nil, agent: ProfileAgentSnapshot? = nil, affiliatePermille: Int32? = nil, permissions: ProfileBotPermissionFacts = ProfileBotPermissionFacts(), isOwn: Bool = false, revenue: ProfileBotRevenue = ProfileBotRevenue()) {
        self.hasCachedData = hasCachedData
        self.hasWebApp = hasWebApp
        self.worksWithGroups = worksWithGroups
        self.managedByName = managedByName
        self.agent = agent
        self.affiliatePermille = affiliatePermille
        self.permissions = permissions
        self.isOwn = isOwn
        self.revenue = revenue
    }
}

/// A bot's revenue as the account sees it (`PeerInfoProfileItems.swift:501-537`): each balance row shows when its
/// overall revenue is positive (the row then shows the current balance). The data loads for the bots whose revenue the
/// account may view, and Stars' for its own bots too.
public struct ProfileBotRevenue: Equatable {
    public var hasTonRevenue: Bool
    public var hasStarsRevenue: Bool

    public init(hasTonRevenue: Bool = false, hasStarsRevenue: Bool = false) {
        self.hasTonRevenue = hasTonRevenue
        self.hasStarsRevenue = hasStarsRevenue
    }
}

public struct ProfileAgentKey: Equatable {
    public var providerId: String
    /// The provider's title (its id when the provider is not listed).
    public var title: String
    /// The provider's vendor, under the title (empty when the provider is not listed).
    public var vendor: String
    /// The provider's emoji icon.
    public var iconFileId: Int64?

    public init(providerId: String, title: String, vendor: String, iconFileId: Int64?) {
        self.providerId = providerId
        self.title = title
        self.vendor = vendor
        self.iconFileId = iconFileId
    }
}

public struct ProfileAgentSnapshot: Equatable {
    /// The connected providers, in the settings' order; none until a key is added.
    public var keys: [ProfileAgentKey]
    public var activeProviderId: String?
    /// A listed provider is not connected yet: Add Another.
    public var canAddProvider: Bool

    public init(keys: [ProfileAgentKey], activeProviderId: String?, canAddProvider: Bool) {
        self.keys = keys
        self.activeProviderId = activeProviderId
        self.canAddProvider = canAddProvider
    }
}

/// A web app permission's state (`WebAppPermissionsState`).
public struct ProfileBotAccess: Equatable {
    public var isRequested: Bool
    public var isAllowed: Bool

    public init(isRequested: Bool = false, isAllowed: Bool = false) {
        self.isRequested = isRequested
        self.isAllowed = isAllowed
    }
}

public struct ProfileBotPermissionFacts: Equatable {
    /// `CachedUserData.flags ∋ .botCanManageEmojiStatus`.
    public var canManageEmojiStatus: Bool
    public var emojiStatusRequested: Bool
    public var location: ProfileBotAccess
    public var camera: ProfileBotAccess
    public var microphone: ProfileBotAccess

    public init(canManageEmojiStatus: Bool = false, emojiStatusRequested: Bool = false, location: ProfileBotAccess = ProfileBotAccess(), camera: ProfileBotAccess = ProfileBotAccess(), microphone: ProfileBotAccess = ProfileBotAccess()) {
        self.canManageEmojiStatus = canManageEmojiStatus
        self.emojiStatusRequested = emojiStatusRequested
        self.location = location
        self.camera = camera
        self.microphone = microphone
    }
}

/// The button under a bot's about.
public enum ProfileAboutButton: Equatable {
    /// `PeerInfo_OpenAppButton`.
    case openApp
    /// `Agent_AddKey`, an agent bot with no key.
    case addAgentKey
}

public enum ProfileBotPermissionKind: Equatable {
    case emojiStatus
    case location
    case camera
    case microphone
}

/// An agent's connected provider (`PeerInfoScreenAgentProviderItem`).
public struct ProfileAgentProviderRow: Equatable {
    public var providerId: String
    public var title: String
    public var vendor: String
    public var iconFileId: Int64?
    /// The active provider, marked only when there are several.
    public var isActive: Bool
    /// A tap makes it the active provider: only when there are several.
    public var isSelectable: Bool

    public init(providerId: String, title: String, vendor: String, iconFileId: Int64?, isActive: Bool, isSelectable: Bool) {
        self.providerId = providerId
        self.title = title
        self.vendor = vendor
        self.iconFileId = iconFileId
        self.isActive = isActive
        self.isSelectable = isSelectable
    }
}

/// The about's button: Open App, or the agent's connect screen.
public func profileAboutButtonAction(_ button: ProfileAboutButton) -> ProfileAction {
    switch button {
    case .openApp:
        return .openBotApp
    case .addAgentKey:
        return .connectAgent
    }
}

/// A permission's switch, flipped.
public func profileBotPermissionToggle(_ kind: ProfileBotPermissionKind, isOn: Bool) -> ProfileAction {
    return .setBotPermission(kind, isOn: !isOn)
}

/// A bot's own section rows' tap and menu (today's items' `action` and `contextAction`); nil for the info and action
/// rows, which keep their own. A provider's tap makes it active among several, else opens its menu (Delete); a
/// permission's switch takes the tap, the row none.
public func profileSectionRowInteraction(_ row: ProfileSectionRow) -> ProfileRowInteraction? {
    switch row {
    case .info, .action:
        return nil
    case let .agentProvider(provider):
        return ProfileRowInteraction(
            tap: provider.isSelectable ? .perform(.setAgentActiveProvider(provider.providerId)) : .menu,
            menu: [.item(ProfileMenuItem(kind: .deleteAgentProvider, isDestructive: true, action: .disconnectAgentProvider(provider.providerId)))]
        )
    case .agentAddProvider:
        return ProfileRowInteraction(tap: .perform(.connectAgent), menu: [])
    case .affiliate:
        return ProfileRowInteraction(tap: .perform(.openAffiliateProgram), menu: [])
    case .addToGroup:
        return ProfileRowInteraction(tap: .perform(.addBotToGroup), menu: [])
    case .inviteToBot:
        return ProfileRowInteraction(tap: .perform(.inviteUsersToBot), menu: [])
    case .permission:
        return ProfileRowInteraction(tap: .none, menu: [])
    case .botSettings:
        return ProfileRowInteraction(tap: .perform(.editProfile), menu: [])
    case .balanceTon:
        return ProfileRowInteraction(tap: .perform(.openBotRevenue), menu: [])
    case .balanceStars:
        return ProfileRowInteraction(tap: .perform(.openBotStarsRevenue), menu: [])
    case .peerBalance:
        // Today's `openStats(.monetization)` (slice 5b).
        return ProfileRowInteraction(tap: .perform(.openPeerRevenue), menu: [])
    case .addMembers:
        // Today's `openAddMember` (slice 5b).
        return ProfileRowInteraction(tap: .perform(.addMembers), menu: [])
    case .groupSettings:
        // Today's Group Settings enters edit mode (`PeerInfoProfileItems.swift:864`, slice 5c).
        return ProfileRowInteraction(tap: .perform(.editProfile), menu: [])
    case .member:
        // A member's row is `profileMemberRowInteraction`, which reads the member.
        return ProfileRowInteraction(tap: .none, menu: [])
    case .channelAdmins:
        // A channel's (slice 6a): today's screens, through the group's actions.
        return ProfileRowInteraction(tap: .perform(.openGroupAdmins), menu: [])
    case .channelSubscribers:
        return ProfileRowInteraction(tap: .perform(.openGroupMembersList), menu: [])
    case .memberRequests:
        return ProfileRowInteraction(tap: .perform(.openGroupMemberRequests), menu: [])
    case .channelSettings:
        // Today's Channel Settings enters edit mode (`PeerInfoProfileItems.swift:864`).
        return ProfileRowInteraction(tap: .perform(.editProfile), menu: [])
    case .directMessagesCard:
        // Today's card (`openChat(peerId)`, keepStack .always): the personal channel's chat, here the monoforum's; not the
        // Message button's navigation (6d review I1).
        return ProfileRowInteraction(tap: .perform(.openPersonalChannel), menu: [])
    }
}

/// Today's permission switches in their order (`PeerInfoProfileItems.swift:539-591`): the emoji status shows when the
/// bot may manage it or asked to (switched on when it may), the others when asked or allowed (on when allowed). The
/// biometry switch is dead code today and is not ported.
func profileBotPermissionRows(_ facts: ProfileBotPermissionFacts) -> [ProfileSectionRow] {
    var rows: [ProfileSectionRow] = []
    if facts.canManageEmojiStatus || facts.emojiStatusRequested {
        rows.append(.permission(.emojiStatus, isOn: facts.canManageEmojiStatus))
    }
    for (kind, access) in [(ProfileBotPermissionKind.location, facts.location), (.camera, facts.camera), (.microphone, facts.microphone)] {
        if access.isRequested || access.isAllowed {
            rows.append(.permission(kind, isOn: access.isAllowed))
        }
    }
    return rows
}

/// The agent's providers' card: a row per key (active and selectable only among several), Add Another while a listed
/// provider is not connected, the footer.
func profileAgentProvidersSection(_ agent: ProfileAgentSnapshot) -> ProfileSection? {
    if agent.keys.isEmpty {
        return nil
    }
    let isSeveral = agent.keys.count > 1
    var rows: [ProfileSectionRow] = agent.keys.map { key in
        return .agentProvider(ProfileAgentProviderRow(providerId: key.providerId, title: key.title, vendor: key.vendor, iconFileId: key.iconFileId, isActive: isSeveral && agent.activeProviderId == key.providerId, isSelectable: isSeveral))
    }
    if agent.canAddProvider {
        rows.append(.agentAddProvider)
    }
    return ProfileSection(id: .agentProviders, header: nil, rows: rows, footer: .agentProvidersInfo)
}
