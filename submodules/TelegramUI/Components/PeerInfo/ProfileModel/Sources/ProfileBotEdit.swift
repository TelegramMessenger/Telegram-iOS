import Foundation

/// The affiliate program's edit row (slice 4b): the running program's commission, or "Off".
public enum ProfileBotAffiliateEdit: Equatable {
    case running(permille: Int32)
    case off
}

/// The bot's community in edit mode: linked (the account a member or not), or none.
public enum ProfileBotCommunityEdit: Equatable {
    case none
    case linked(isMember: Bool)
}

/// What an own bot's edit rows read (today's `editingItems`' bot branch, `PeerInfoProfileItems.swift:1020-1089`).
public struct ProfileBotEditFacts: Equatable {
    /// The bot's main username.
    public var username: String?
    /// nil where the app configuration does not allow affiliate programs (`starref_program_allowed`).
    public var affiliate: ProfileBotAffiliateEdit?
    /// `botInfo.verifierSettings != nil`.
    public var canVerifyAccounts: Bool
    public var community: ProfileBotCommunityEdit
    /// The bot is in the account's contacts: Delete Contact, as any contact.
    public var isContact: Bool

    public init(username: String?, affiliate: ProfileBotAffiliateEdit?, canVerifyAccounts: Bool, community: ProfileBotCommunityEdit, isContact: Bool) {
        self.username = username
        self.affiliate = affiliate
        self.canVerifyAccounts = canVerifyAccounts
        self.community = community
        self.isContact = isContact
    }
}

/// Today's bot edit rows in their sections (data, verification, BotFather, community), empty sections dropped. Today's
/// Delete Contact follows the BotFather comment in the same list section; v2 gives it a card of its own.
public func profileBotEditSections(_ f: ProfileBotEditFacts) -> [[ProfileEditRow]] {
    var data: [ProfileEditRow] = [.botUsername(f.username)]
    if let affiliate = f.affiliate {
        data.append(.botAffiliate(affiliate))
    }
    var verify: [ProfileEditRow] = []
    if f.canVerifyAccounts {
        verify.append(.botVerifyAccounts)
    }
    let botFather: [ProfileEditRow] = [.botEditIntro, .botEditCommands, .botChangeSettings, .botFatherInfo]
    var contact: [ProfileEditRow] = []
    if f.isContact {
        contact.append(.deleteContact)
    }
    var community: [ProfileEditRow] = []
    switch f.community {
    case let .linked(isMember):
        if isMember {
            community = [.botCommunity, .botRemoveFromCommunity]
        }
    case .none:
        community = [.botAddToCommunity, .botCommunityInfo]
    }
    return [data, verify, botFather, contact, community].filter { !$0.isEmpty }
}

/// The bot's editable name and description (`CachedUserData.editableBotInfo`): Done compares with them.
public struct ProfileBotEditableInfo: Equatable {
    public var name: String
    public var about: String

    public init(name: String, about: String) {
        self.name = name
        self.about = about
    }
}

/// What an own bot's BotFather row opens: its chat with a start payload (Edit Intro, Edit Commands, Change Bot
/// Settings), or the chat itself (the comment's link).
public enum ProfileBotFatherStart: Equatable {
    case intro
    case commands
    case settings
    case chat
}

/// Today's start payloads (`PeerInfoProfileItems.swift:1052-1060`): the bot's username with `-intro` or `-commands`,
/// or alone; none for the plain chat. A bot without a username gets today's empty prefix.
public func profileBotFatherPayload(_ start: ProfileBotFatherStart, username: String?) -> String? {
    let name = username ?? ""
    switch start {
    case .intro:
        return "\(name)-intro"
    case .commands:
        return "\(name)-commands"
    case .settings:
        return name
    case .chat:
        return nil
    }
}

/// What an own bot's edit row does (today's items' actions); nil for the rows that do nothing or are another's.
public func profileBotEditRowAction(_ row: ProfileEditRow) -> ProfileAction? {
    switch row {
    case .botUsername:
        return .openBotUsername
    case .botAffiliate:
        return .openBotAffiliateSetup
    case .botVerifyAccounts:
        return .verifyBotAccounts
    case .botEditIntro:
        return .openBotFather(.intro)
    case .botEditCommands:
        return .openBotFather(.commands)
    case .botChangeSettings:
        return .openBotFather(.settings)
    case .botFatherInfo:
        return .openBotFather(.chat)
    case .botCommunity:
        return .openBotCommunity
    case .botRemoveFromCommunity:
        return .removeBotFromCommunity
    case .botAddToCommunity:
        return .addBotToCommunity
    default:
        return nil
    }
}

/// Today's multi-line description field takes at most 255 characters as typed
/// (`PeerInfoHeaderMultiLineTextFieldNode.swift:206-220`).
public let profileBotDescriptionCap = 255

/// What Done does with a bot's drafts.
public enum ProfileBotSave: Equatable {
    /// Nothing changed: edit mode closes.
    case unchanged
    /// The changed description is over the account's limit: the error haptic, edit mode stays.
    case aboutTooLong
    /// The name is empty: the name field shakes, edit mode stays (today's sends it and swallows the server's refusal).
    case invalidName
    /// Save what changed (nil: unchanged).
    case save(name: String?, about: String?)
}

/// Today's Done for an own bot (`PeerInfoScreen.swift:1846-1902`), compared with `editableBotInfo`'s name and about.
/// Two of today's bugs are not ported (spec §6.2): an unchanged description over the account's limit (a bot's may be
/// longer, set through BotFather) no longer blocks Done, and an empty name is refused instead of sent.
public func profileBotSave(name: String, about: String, originalName: String, originalAbout: String, maxAboutLength: Int) -> ProfileBotSave {
    let nameChanged = name != originalName
    let aboutChanged = about != originalAbout
    if !nameChanged && !aboutChanged {
        return .unchanged
    }
    if aboutChanged && about.count > maxAboutLength {
        return .aboutTooLong
    }
    if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return .invalidName
    }
    return .save(name: nameChanged ? name : nil, about: aboutChanged ? about : nil)
}

/// Which Done an own bot's edit mode takes.
public enum ProfileBotSaveRoute: Equatable {
    case bot
    /// No editable info yet: a contact bot saves its name as a contact.
    case contact
    case leave
}

/// Today's branch order (`PeerInfoScreen.swift:1846, 1903, 2003`): the bot's own save needs `editableBotInfo`.
public func profileBotSaveRoute(hasEditableBotInfo: Bool, isContact: Bool) -> ProfileBotSaveRoute {
    if hasEditableBotInfo {
        return .bot
    }
    return isContact ? .contact : .leave
}
