import CoreGraphics

/// A header button, mapped from today's `PeerInfoHeaderButtonKey` by the screen's adapter.
public enum ProfileButtonKind: Equatable {
    case message
    case call
    case videoCall
    case voiceChat
    case mute(isMuted: Bool)
    case search
    case more
    case addContact
    /// A bot's, while the bot is not blocked (slice 4a): block it after a toast.
    case stop
    /// A supergroup member's Leave (slice 5a; its action is 5b's).
    case leave
    /// A broadcast's voice chat, labelled Live Stream (slice 6a; its action is 6b's).
    case liveStream
    /// A channel's linked discussion group (slice 6a; its action is 6b's).
    case discussion
}

/// Whether a header button's animated icon plays as its kind changes from `previous` (nil: a new button), rather than
/// showing its last frame: a mute button whose state flips plays the new state's animation once (`anim_profilemute` or
/// `anim_profileunmute`), as today's `PeerInfoHeaderButtonNode` does.
public func profileButtonIconPlays(from previous: ProfileButtonKind?, to kind: ProfileButtonKind) -> Bool {
    if case let .mute(wasMuted)? = previous, case let .mute(isMuted) = kind {
        return wasMuted != isMuted
    }
    return false
}

/// The mark after the name.
public enum ProfileBadge: Equatable {
    case premium
    case verified
    case fake
    case scam
    case emojiStatus(fileId: Int64)
}

/// The marks beside the name, in today's three slots (`PeerInfoHeaderNode`, B §1): a verifier's icon left of the name,
/// then the emoji status and the credibility mark right of it.
public struct ProfileBadges: Equatable {
    public var verificationIconFileId: Int64?
    public var emojiStatusFileId: Int64?
    /// Premium, verified, fake or scam (never `.emojiStatus`).
    public var credibility: ProfileBadge?

    public init(verificationIconFileId: Int64?, emojiStatusFileId: Int64?, credibility: ProfileBadge?) {
        self.verificationIconFileId = verificationIconFileId
        self.emojiStatusFileId = emojiStatusFileId
        self.credibility = credibility
    }
}

/// Today's choice: nothing for the own peer outside Settings, else fake, scam, the emoji status (its own slot) or
/// Premium, in that order; verified then overrides the credibility mark only. A suspicious peer's emoji status is not
/// shown (today strips it). The verifier's icon shows whenever there is one.
public func profileBadges(isVerified: Bool, isFake: Bool, isScam: Bool, emojiStatusFileId: Int64?, isPremium: Bool, isPremiumEnabled: Bool, isOwnPeer: Bool, isSuspiciousPeer: Bool, verificationIconFileId: Int64?) -> ProfileBadges {
    var credibility: ProfileBadge?
    var emojiStatus: Int64?
    if isOwnPeer {
    } else if isFake {
        credibility = .fake
    } else if isScam {
        credibility = .scam
    } else if let emojiStatusFileId, !isSuspiciousPeer {
        emojiStatus = emojiStatusFileId
    } else if isPremium && isPremiumEnabled {
        credibility = .premium
    }
    if isVerified {
        credibility = .verified
    }
    return ProfileBadges(verificationIconFileId: verificationIconFileId, emojiStatusFileId: emojiStatus, credibility: credibility)
}

/// What a tap on the name's emoji status or Premium star opens.
public enum ProfileBadgeTap: Equatable {
    case uniqueGift(slug: String)
    /// With the emoji status the header shows, if any (the intro then presents its pack).
    case premiumIntro(emojiStatusFileId: Int64?)
}

/// Today's: a collectible status opens its gift, another emoji status the Premium intro with it, the Premium star the
/// plain intro. Decided from the status the header shows: one it hides (a suspicious peer's, `profileBadges`) is never
/// revealed by the tap, as today strips it from the peer before the header reads it.
public func profileBadgeTap(shownEmojiStatusFileId: Int64?, uniqueGiftSlug: String?) -> ProfileBadgeTap {
    guard let shownEmojiStatusFileId else {
        return .premiumIntro(emojiStatusFileId: nil)
    }
    if let uniqueGiftSlug {
        return .uniqueGift(slug: uniqueGiftSlug)
    }
    return .premiumIntro(emojiStatusFileId: shownEmojiStatusFileId)
}

/// What the personal channel's avatar does, for VoiceOver's action as for a tap (`ChatListItem`'s avatar tap).
public enum ProfileChannelAvatarAction: Equatable {
    case community
    case stories
}

/// The channel's community first, else its stories; nothing without either.
public func profileChannelAvatarAction(hasCommunity: Bool, hasStories: Bool) -> ProfileChannelAvatarAction? {
    if hasCommunity {
        return .community
    }
    if hasStories {
        return .stories
    }
    return nil
}

public struct ProfileUsernames: Equatable {
    public var main: String
    /// Active usernames other than the main one, shown as "also @a, @b".
    public var additional: [String]

    public init(main: String, additional: [String]) {
        self.main = main
        self.additional = additional
    }
}

/// A business's location (`CachedUserData.businessLocation`).
public struct ProfileLocationFacts: Equatable {
    public var address: String
    /// It has coordinates: a map snapshot and Open.
    public var hasCoordinates: Bool

    public init(address: String, hasCoordinates: Bool) {
        self.address = address
        self.hasCoordinates = hasCoordinates
    }
}

public struct ProfileBirthday: Equatable {
    /// Already formatted, with the age when known.
    public var text: String
    public var isToday: Bool

    public init(text: String, isToday: Bool) {
        self.text = text
        self.isToday = isToday
    }
}

/// Everything the user profile shows, as plain values: built by the screen's adapter from `PeerInfoScreenData`, with
/// every string already resolved, so the model needs neither the account nor the strings.
public struct ProfileSnapshot: Equatable {
    public var title: String
    public var statusText: String
    public var level: Int?
    public var badge: ProfileBadge?
    public var look: ProfileLook
    /// From today's `peerInfoHeaderButtons`, mapped.
    public var buttons: [ProfileButtonKind]
    public var isContact: Bool
    public var isSupport: Bool
    public var isDeleted: Bool
    public var isBot: Bool
    public var isFake: Bool
    public var isScam: Bool
    public var isBlocked: Bool
    /// Formatted.
    public var phone: String?
    public var usernames: ProfileUsernames?
    public var birthday: ProfileBirthday?
    public var about: String?
    public var note: String?
    /// Today's `peerInfoUserHeaderHasMore`: without the More button the list offers Report itself.
    public var headerHasMore: Bool
    /// Today's `peerInfoCanReportUser`.
    public var canReport: Bool
    /// A secret chat's key fingerprint exists.
    public var hasEncryptionKey: Bool
    /// The screen's peer is a secret chat (the snapshot's user is its user).
    public var isSecretChat: Bool
    /// The user signs in from an unofficial client (`CachedUserData.flags.unofficialSecurityRisk`).
    public var isUnofficialRisk: Bool
    /// The calls with the user when opened from Recent Calls.
    public var callEntries: [ProfileCallEntry]
    /// Set when the profile was opened from a reaction.
    public var reaction: ProfileReactionState?
    public var notification: ProfileNotificationState
    public var moreMenu: ProfileMoreMenuInput
    public var rowContext: ProfileRowContext
    /// Edit mode (slice 3a): the name's parts the fields start from, whether Edit is offered (`profileCanEdit`), and
    /// whether Suggest Date of Birth shows (no paid messages, no birthday).
    public var firstName: String = ""
    public var lastName: String = ""
    public var canEdit: Bool = false
    public var canSuggestBirthday: Bool = false
    /// Edit mode's photo rows (slice 3b).
    public var editPhoto = ProfileEditPhotoState(canSuggest: false, hasPersonalPhoto: false, isUploadingCustom: false, originalIsVideo: nil, personalIsVideo: false)
    /// The user's linked community (`PeerInfoScreenData.linkedCommunityData`).
    public var hasCommunity: Bool = false
    /// The user's personal channel (`PeerInfoScreenData.personalChannel`).
    public var hasPersonalChannel: Bool = false
    /// `CachedUserData.businessHours`.
    public var hasBusinessHours: Bool = false
    /// `CachedUserData.businessLocation`.
    public var location: ProfileLocationFacts?
    /// `CachedUserData.verification`: a verification footer under the cards.
    public var hasVerification: Bool = false
    /// The user hides their last seen from the account (`PeerInfoStatusData.isHiddenStatus`).
    public var isHiddenStatus: Bool = false
    /// `CachedUserData.walletCard.balance`, in nano-TON.
    public var walletBalanceNano: Int64?
    /// `CachedUserData.isSuspiciousPeer`: the emoji status and the collectible look are not shown.
    public var isSuspiciousPeer: Bool = false
    /// The user hides their membership of their community: `statusText` carries the prefix, drawn after today's icon.
    public var hasHiddenCommunityPrefix: Bool = false
    /// The emoji status's slot, right of the name before the credibility mark (`badge`).
    public var emojiStatusFileId: Int64?
    /// A verifier's icon, left of the name.
    public var verificationIconFileId: Int64?
    /// A bot's facts (slice 4a); nil for a user.
    public var bot: ProfileBotSnapshot?
    /// An own bot's edit rows' facts and its editable info (slice 4b); nil otherwise, the info nil until loaded.
    public var botEdit: ProfileBotEditFacts?
    public var botEditableInfo: ProfileBotEditableInfo?
    /// The fields' starting texts for an own bot: the editable info's, else the peer's name and the cached about.
    public var botEditName: String = ""
    public var botEditAbout: String = ""
    /// A group's facts (slice 5a); nil for a user or a bot.
    public var group: ProfileGroupSnapshot?
    /// A broadcast channel's facts (slice 6a); nil for any other peer.
    public var channel: ProfileChannelSnapshot?
    /// The account's media-only profiles (slice 7a, today's `isMediaOnly`): Saved Messages and its sub-chats. No cards, no
    /// rows, no buttons; the tabs pinned at once and locked.
    public var isMediaOnly: Bool = false
    /// My Profile (slice 7b, today's `isMyProfile`): the user layout without the contact rows, the rows' own menus.
    public var isMyProfile: Bool = false
    /// A media-only page's title kind (its avatar: Saved Messages' or My Notes' icon, else the saved peer's).
    public var savedMessagesTitle: ProfileSavedMessagesTitle?
    /// A support account's note about the user; nil for ordinary accounts, the account itself and secret chats.
    public var supportInfo: ProfileSupportInfo?

    public init(title: String, statusText: String, level: Int?, badge: ProfileBadge?, look: ProfileLook, buttons: [ProfileButtonKind], isContact: Bool, isSupport: Bool, isDeleted: Bool, isBot: Bool, isFake: Bool, isScam: Bool, isBlocked: Bool, phone: String?, usernames: ProfileUsernames?, birthday: ProfileBirthday?, about: String?, note: String?, headerHasMore: Bool, canReport: Bool, hasEncryptionKey: Bool, isSecretChat: Bool = false, isUnofficialRisk: Bool = false, callEntries: [ProfileCallEntry] = [], reaction: ProfileReactionState? = nil, notification: ProfileNotificationState = ProfileNotificationState(isMuted: false, isSoundEnabled: true), moreMenu: ProfileMoreMenuInput = ProfileMoreMenuInput(isSecretChat: false, isContact: false, isSupport: false, isDeleted: false, isBlocked: false, hasPhone: false, hasEncryptionKey: false, sendsPaidMessages: false, giftsDisallowed: false, walletAvailable: false, canTranslateChat: false, autoDeleteSeconds: nil, sharingDisabled: false, canReport: false), rowContext: ProfileRowContext = ProfileRowContext(accountIsFromUS: false, birthdayGiftAllowed: true, canTranslateBio: false)) {
        self.title = title
        self.statusText = statusText
        self.level = level
        self.badge = badge
        self.look = look
        self.buttons = buttons
        self.isContact = isContact
        self.isSupport = isSupport
        self.isDeleted = isDeleted
        self.isBot = isBot
        self.isFake = isFake
        self.isScam = isScam
        self.isBlocked = isBlocked
        self.phone = phone
        self.usernames = usernames
        self.birthday = birthday
        self.about = about
        self.note = note
        self.headerHasMore = headerHasMore
        self.canReport = canReport
        self.hasEncryptionKey = hasEncryptionKey
        self.isSecretChat = isSecretChat
        self.isUnofficialRisk = isUnofficialRisk
        self.callEntries = callEntries
        self.reaction = reaction
        self.notification = notification
        self.moreMenu = moreMenu
        self.rowContext = rowContext
    }
}

/// A row of the info card.
public enum ProfileInfoRow: Equatable {
    /// `isAnonymous`: a "+888" number, labelled as an anonymous number.
    case phone(String, isAnonymous: Bool)
    case username(main: String, additional: [String])
    case birthday(String, isToday: Bool)
    case fakeWarning
    case scamWarning
    /// A bot's (`UserInfo_FakeBotWarning`, `UserInfo_ScamBotWarning`).
    case fakeBotWarning
    case scamBotWarning
    case bio(String)
    /// A bot's about (`Profile_BotInfo`, no label when empty) with its button (slice 4a).
    case botInfo(String, button: ProfileAboutButton?)
    case note(String)
    /// A support account's note about the user, or the row that adds it.
    case supportInfo(ProfileSupportInfo)
    /// The business's opening hours (drawn from the cached data by the screen).
    case businessHours
    /// The business's address; `hasMap` when it has coordinates.
    case location(address: String, hasMap: Bool)
    /// A public group's link (`Channel_LinkItem`, `https://t.me/<main>`, "also @…") with the QR icon (slice 5a).
    case groupLink(main: String, additional: [String])
    /// A group's description (`Channel_Info_Description`).
    case groupDescription(String)
    /// `GroupInfo_FakeGroupWarning`, `GroupInfo_ScamGroupWarning`: they take the description's place.
    /// A long press copies the description it replaces, when there is one (today's; M quirk 28).
    case fakeGroupWarning(canCopy: Bool)
    case scamGroupWarning(canCopy: Bool)
    /// A forum topic's link (`Channel_LinkItem`, accent, with the QR icon; slice 5d).
    case topicLink(String)
    /// A channel's description (`Channel_Info_Description`, today's public entity set; slice 6a).
    case channelDescription(String)
    /// `ChannelInfo_FakeChannelWarning`, `ChannelInfo_ScamChannelWarning`: they take the description's place. A long press
    /// copies the description, when there is one (`canCopy`; today's bio menu guards on an empty bio).
    case fakeChannelWarning(canCopy: Bool)
    case scamChannelWarning(canCopy: Bool)
}

/// A card before the info card, in today's order (A §2.1.1).
public enum ProfileLeadingCard: Equatable {
    /// The user signs in from an unofficial client.
    case unofficialWarning
    /// The user's linked community.
    case community
    /// The calls with the user (opened from Recent Calls).
    case calls([ProfileCallEntry])
    /// The user's personal channel.
    case personalChannel
}

/// A row after the info rows: an action on the user.
public enum ProfileActionRow: Equatable {
    case addToContacts
    case unblock
    /// A blocked bot's Unblock (`Bot_Unblock`, "Restart Bot"); it also sends /start (slice 4a).
    case restartBot
    case block
    case report
    case encryptionKey
    /// Reaction mode: the reaction can be removed (the user reacted in a channel the account administers).
    case deleteReaction
    /// Reaction mode: block and report the reaction, or report it.
    case banAndReportReaction
}

public struct ProfileContent: Equatable {
    /// The cards before the info card, in today's order.
    public let leadingCards: [ProfileLeadingCard]
    public let infoRows: [ProfileInfoRow]
    /// A comment under the info card (a bot's app or agent footer, slice 4a).
    public let infoFooter: ProfileSectionFooter?
    /// The cards after the info card, in today's order (slice 4a).
    public let sections: [ProfileSection]

    /// The actions section's rows (slice 1's actions card).
    public var actionRows: [ProfileActionRow] {
        guard let section = self.sections.first(where: { $0.id == .actions }) else {
            return []
        }
        return section.rows.compactMap { row in
            if case let .action(action) = row {
                return action
            }
            return nil
        }
    }

    /// The verification footer under the last card (today's comment item 9004).
    public var showsVerificationFooter: Bool {
        return self.sections.contains(where: { $0.footer == .verification })
    }

    public init(leadingCards: [ProfileLeadingCard] = [], infoRows: [ProfileInfoRow], infoFooter: ProfileSectionFooter? = nil, sections: [ProfileSection]) {
        self.leadingCards = leadingCards
        self.infoRows = infoRows
        self.infoFooter = infoFooter
        self.sections = sections
    }

    /// A user's content as slice 1 shaped it: the actions as one section, the verification under it.
    public init(leadingCards: [ProfileLeadingCard] = [], infoRows: [ProfileInfoRow], actionRows: [ProfileActionRow], showsVerificationFooter: Bool = false) {
        self.init(leadingCards: leadingCards, infoRows: infoRows, sections: profileActionSections(actionRows: actionRows, showsVerificationFooter: showsVerificationFooter))
    }
}

/// A user's cards after the info card: the actions, with the verification footer under them; none when there is
/// neither.
func profileActionSections(actionRows: [ProfileActionRow], showsVerificationFooter: Bool) -> [ProfileSection] {
    if actionRows.isEmpty && !showsVerificationFooter {
        return []
    }
    return [ProfileSection(id: .actions, header: nil, rows: actionRows.map { .action($0) }, footer: showsVerificationFooter ? .verification : nil)]
}

/// The rows of a user's (or a secret chat's) profile in today's order (A §2.1.1, `PeerInfoProfileItems.swift`'s user
/// branch). The bot rows come with the bots' slice.
public func profileContent(_ s: ProfileSnapshot) -> ProfileContent {
    // Today's item builders run only under `!isMediaOnly` (PIS:5748-5881).
    if s.isMediaOnly {
        return ProfileContent(leadingCards: [], infoRows: [], infoFooter: nil, sections: [])
    }
    if let group = s.group {
        return profileGroupContent(s, group: group)
    }
    if let channel = s.channel {
        return profileChannelContent(s, channel: channel)
    }
    var infoRows: [ProfileInfoRow] = []
    if let supportInfo = s.supportInfo {
        infoRows.append(.supportInfo(supportInfo))
    }
    if let phone = s.phone, !phone.isEmpty {
        infoRows.append(.phone(phone, isAnonymous: phone.hasPrefix("+888")))
    }
    if let usernames = s.usernames, !usernames.main.isEmpty {
        infoRows.append(.username(main: usernames.main, additional: usernames.additional))
    }
    if let birthday = s.birthday {
        infoRows.append(.birthday(birthday.text, isToday: birthday.isToday))
    }
    // A bot's footer under the info card, or its providers' card, moves the rows after them to the trailing card
    // (today's `currentPeerInfoSection = .peerInfoTrailing`).
    var infoFooter: ProfileSectionFooter?
    var agentSection: ProfileSection?
    var affiliateSection: ProfileSection?
    // As today: a fake or scam warning takes the bio's place, and the note is shown only with neither.
    if s.isFake {
        infoRows.append(s.bot != nil ? .fakeBotWarning : .fakeWarning)
    } else if s.isScam {
        infoRows.append(s.bot != nil ? .scamBotWarning : .scamWarning)
    } else if let bot = s.bot {
        if bot.hasCachedData {
            let botAbout = profileBotAbout(s, bot: bot)
            infoRows.append(contentsOf: botAbout.rows)
            infoFooter = botAbout.footer
            agentSection = botAbout.agentSection
            affiliateSection = botAbout.affiliateSection
        }
    } else {
        if let about = s.about, !about.isEmpty {
            infoRows.append(.bio(about))
        }
        if let note = s.note, !note.isEmpty {
            infoRows.append(.note(note))
        }
    }
    let movesTrailing = infoFooter != nil || agentSection != nil
    // The business rows follow, whatever replaced the bio.
    var businessRows: [ProfileInfoRow] = []
    if s.hasBusinessHours {
        businessRows.append(.businessHours)
    }
    if let location = s.location {
        businessRows.append(.location(address: location.address, hasMap: location.hasCoordinates))
    }
    if !movesTrailing {
        infoRows.append(contentsOf: businessRows)
    }

    var actionRows: [ProfileActionRow] = []
    // My Profile has none of them (today's are under `!isMyProfile`, PIT:446).
    if !s.isMyProfile && !s.isContact && !s.isBot {
        actionRows.append(.addToContacts)
    }
    if s.isMyProfile {
    } else if let reaction = s.reaction {
        // Opened from a reaction: its rows replace block, report and the encryption key, as today.
        if reaction.canDeleteReaction {
            actionRows.append(.deleteReaction)
        }
        actionRows.append(.banAndReportReaction)
    } else {
        if s.isBlocked {
            actionRows.append(s.bot != nil ? .restartBot : .unblock)
        } else if !s.isSupport && !s.isContact && !s.isBot {
            actionRows.append(.block)
        }
        if !s.headerHasMore && s.canReport {
            actionRows.append(.report)
        }
        if s.hasEncryptionKey {
            actionRows.append(.encryptionKey)
        }
    }
    var leadingCards: [ProfileLeadingCard] = []
    if s.isUnofficialRisk {
        leadingCards.append(.unofficialWarning)
    }
    if s.hasCommunity {
        leadingCards.append(.community)
    }
    if !s.callEntries.isEmpty {
        leadingCards.append(.calls(s.callEntries))
    }
    if s.hasPersonalChannel {
        leadingCards.append(.personalChannel)
    }
    // Today's comment item, the last of the section; not when opened from a reaction (whose rows replace the trailing
    // ones).
    let showsVerificationFooter = s.hasVerification && s.reaction == nil
    guard let bot = s.bot else {
        return ProfileContent(leadingCards: leadingCards, infoRows: infoRows, actionRows: actionRows, showsVerificationFooter: showsVerificationFooter)
    }

    // A bot's trailing rows: the info rows the cursor moved, the actions, Report, then the verification or Add to Group
    // with its footer; none of the bot's when opened from a reaction (today's `else`), nor its permissions.
    var trailingRows: [ProfileSectionRow] = movesTrailing ? businessRows.map { .info($0) } : []
    trailingRows.append(contentsOf: actionRows.map { .action($0) })
    var trailingFooter: ProfileSectionFooter?
    var permissionsSection: ProfileSection?
    var balancesSection: ProfileSection?
    var inviteSection: ProfileSection?
    if s.reaction == nil {
        // Today's order: the balances' card, the permissions' card, then Bot Settings (an own bot) or Report (another's)
        // into the current card.
        var balanceRows: [ProfileSectionRow] = []
        if bot.revenue.hasTonRevenue {
            balanceRows.append(.balanceTon)
        }
        if bot.revenue.hasStarsRevenue {
            balanceRows.append(.balanceStars)
        }
        if !balanceRows.isEmpty {
            balancesSection = ProfileSection(id: .balances, header: .balance, rows: balanceRows, footer: nil)
        }
        trailingRows.append(bot.isOwn ? .botSettings : .action(.report))
        if bot.isOwn {
            inviteSection = ProfileSection(id: .botInvite, header: nil, rows: [.inviteToBot], footer: nil)
        }
        if showsVerificationFooter {
            trailingFooter = .verification
        } else if bot.worksWithGroups {
            trailingRows.append(.addToGroup)
            trailingFooter = bot.managedByName.flatMap { .managedBy(name: $0) } ?? .addToGroupInfo
        }
        let permissionRows = profileBotPermissionRows(bot.permissions)
        if !permissionRows.isEmpty {
            permissionsSection = ProfileSection(id: .permissions, header: .permissions, rows: permissionRows, footer: nil)
        }
    }
    let trailingSection: ProfileSection? = trailingRows.isEmpty && trailingFooter == nil ? nil : ProfileSection(id: .actions, header: nil, rows: trailingRows, footer: trailingFooter)

    // Today's section order: peerInfo, agentProviders, balances, permissions, peerInfoTrailing, botAffiliateProgram.
    var sections: [ProfileSection] = []
    if !movesTrailing, let trailingSection {
        sections.append(trailingSection)
    }
    if let agentSection {
        sections.append(agentSection)
    }
    if let balancesSection {
        sections.append(balancesSection)
    }
    if let permissionsSection {
        sections.append(permissionsSection)
    }
    if movesTrailing, let trailingSection {
        sections.append(trailingSection)
    }
    if let affiliateSection {
        sections.append(affiliateSection)
    }
    // An own bot's Invite to Bot: a card of its own, the last.
    if let inviteSection {
        sections.append(inviteSection)
    }
    return ProfileContent(leadingCards: leadingCards, infoRows: infoRows, infoFooter: infoFooter, sections: sections)
}

/// Today's bot about block (`PeerInfoProfileItems.swift:282-411`), shown with an about, a note, a web app or the agent's
/// button: the about with Add Key (an agent with no key) or Open App, the note, the footer under them, the agent's
/// providers and the affiliate program. Nested as today's: without any of the four, none of it shows.
private func profileBotAbout(_ s: ProfileSnapshot, bot: ProfileBotSnapshot) -> (rows: [ProfileInfoRow], footer: ProfileSectionFooter?, agentSection: ProfileSection?, affiliateSection: ProfileSection?) {
    let about = s.about ?? ""
    let note = s.note ?? ""
    let hasAgentKeyButton = bot.agent?.keys.isEmpty == true
    guard !about.isEmpty || !note.isEmpty || bot.hasWebApp || hasAgentKeyButton else {
        return ([], nil, nil, nil)
    }
    let button: ProfileAboutButton?
    if hasAgentKeyButton {
        button = .addAgentKey
    } else if bot.hasWebApp {
        button = .openApp
    } else {
        button = nil
    }
    var rows: [ProfileInfoRow] = []
    if !about.isEmpty || button != nil {
        rows.append(.botInfo(about, button: button))
    }
    if !note.isEmpty {
        rows.append(.note(note))
    }
    let footer: ProfileSectionFooter?
    if hasAgentKeyButton {
        footer = .agentAddKeyInfo
    } else if bot.isOwn {
        footer = .appFooterAdmin
    } else if button != nil {
        footer = .appFooter
    } else {
        footer = nil
    }
    let agentSection = bot.agent.flatMap { profileAgentProvidersSection($0) }
    // Not for the account's own bot (today's `:387`).
    let affiliateSection = (bot.isOwn ? nil : bot.affiliatePermille).map { permille in
        ProfileSection(id: .affiliate, header: nil, rows: [.affiliate(permille: permille)], footer: .affiliate(permille: permille))
    }
    return (rows, footer, agentSection, affiliateSection)
}

/// The Balance pill shows a wallet of at least 0.1 TON (today's `balance >= 100_000_000`, in nano-TON).
public func profileShowsWalletBalance(balanceNano: Int64?) -> Bool {
    guard let balanceNano else {
        return false
    }
    return balanceNano >= 100_000_000
}

/// The "when?" pill: a last seen hidden from the account, while Premium is offered (today's header).
public func profileShowsHiddenStatusBadge(isHiddenStatus: Bool, isPremiumDisabled: Bool) -> Bool {
    return isHiddenStatus && !isPremiumDisabled
}

/// The status a hidden community member shows under the prefix (`PeerInfo_HiddenCommunityStatus`): its first
/// ", " component, as today's `peerInfoStatusWithHiddenCommunityPrefix`.
public func profileHiddenCommunityStatusText(_ status: String) -> String {
    return status.components(separatedBy: ", ").first ?? status
}

/// The birthday confetti, as today's: decided once per page, on the first data that has a birthday (`decides`), and
/// played when that birthday is today (`plays`).
public func profileBirthdayConfettiDecision(hasBirthday: Bool, isToday: Bool, alreadyDecided: Bool, isOwnProfile: Bool) -> (decides: Bool, plays: Bool) {
    guard hasBirthday, !alreadyDecided else {
        return (false, false)
    }
    // Never on the account's own profiles (today's `!isMyProfile && !isMediaOnly`, PIS:6475).
    return (true, isToday && !isOwnProfile)
}
