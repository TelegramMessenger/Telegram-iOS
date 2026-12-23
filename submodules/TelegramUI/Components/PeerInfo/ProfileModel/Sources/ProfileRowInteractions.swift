/// Opened from a reaction (`.reaction` entry).
public struct ProfileReactionState: Equatable {
    /// The account can remove the user's reaction: the message's channel lets it delete all messages and the user is
    /// among the reaction's recent or top peers.
    public var canDeleteReaction: Bool

    public init(canDeleteReaction: Bool) {
        self.canDeleteReaction = canDeleteReaction
    }
}

public enum ProfileCallKind: Equatable {
    case incoming
    case outgoing
    case missed
    case cancelled
}

/// One call in the calls card (opened from Recent Calls).
public struct ProfileCallEntry: Equatable {
    public var timestamp: Int32
    public var kind: ProfileCallKind
    public var isVideo: Bool
    public var isConference: Bool

    public init(timestamp: Int32, kind: ProfileCallKind, isVideo: Bool, isConference: Bool) {
        self.timestamp = timestamp
        self.kind = kind
        self.isVideo = isVideo
        self.isConference = isConference
    }
}

/// A tip shown above a row's menu.
public enum ProfileMenuTip: Equatable {
    /// The anonymous (+888) number explainer, which opens the number's collectible screen.
    case anonymousNumber
}

public enum ProfileRowTap: Equatable {
    case none
    case perform(ProfileAction)
    /// The tap opens the row's menu (a regular phone number).
    case menu
    /// The tap expands or collapses the row (business hours), kept by the page.
    case expand
}

/// What a row does: on tap, its long-press menu (with a tip), and its trailing icon.
public struct ProfileRowInteraction: Equatable {
    public let tap: ProfileRowTap
    public let menu: [ProfileMenuEntry]
    public let tip: ProfileMenuTip?
    public let iconAction: ProfileAction?

    public init(tap: ProfileRowTap, menu: [ProfileMenuEntry], tip: ProfileMenuTip? = nil, iconAction: ProfileAction? = nil) {
        self.tap = tap
        self.menu = menu
        self.tip = tip
        self.iconAction = iconAction
    }
}

/// What the rows' interactions read beyond the row itself (resolved by the adapter).
public struct ProfileRowContext: Equatable {
    /// The account's own number is from the US: the anonymous-number tip is not shown.
    public var accountIsFromUS: Bool
    /// The user accepts gifts (`disallowedGifts != .All`): a birthday today is a gift prompt.
    public var birthdayGiftAllowed: Bool
    /// `canTranslateText` for the bio with the account's translation settings.
    public var canTranslateBio: Bool
    /// The profile edits (`profileCanEdit`): the note's menu offers Edit (slice 3a).
    public var canEdit: Bool
    /// My Profile (slice 7b): the rows' Edit and Remove, no calls; the birthday's and bio's tap is the menu.
    public var isMyProfile: Bool
    /// The viewing account is a support account: no Telegram calls and no birthday gift.
    public var isSupportAccount: Bool = false

    public init(accountIsFromUS: Bool, birthdayGiftAllowed: Bool, canTranslateBio: Bool, canEdit: Bool = false, isMyProfile: Bool = false) {
        self.accountIsFromUS = accountIsFromUS
        self.birthdayGiftAllowed = birthdayGiftAllowed
        self.canTranslateBio = canTranslateBio
        self.canEdit = canEdit
        self.isMyProfile = isMyProfile
    }
}

private func menuItem(_ kind: ProfileMenuItemKind, _ action: ProfileAction) -> ProfileMenuEntry {
    return .item(ProfileMenuItem(kind: kind, action: action))
}

/// A row's interactions as today's (report I §4). The note's Edit only where the profile edits: today's offers it to
/// a non-contact too, entering an edit mode whose fields are disabled (slice 3a, Decision 8).
public func profileRowInteraction(_ row: ProfileInfoRow, context: ProfileRowContext) -> ProfileRowInteraction {
    switch row {
    case let .phone(_, isAnonymous) where context.isMyProfile:
        // My Profile (OPH:87-145): Edit (the change-number flow) and Copy, no calls.
        return ProfileRowInteraction(
            tap: isAnonymous ? .perform(.openPhoneCollectible) : .menu,
            menu: [menuItem(.editPhone, .editPhoneNumber), menuItem(.copyPhone, .copyPhone)],
            tip: isAnonymous && !context.accountIsFromUS ? .anonymousNumber : nil
        )
    case let .phone(_, isAnonymous):
        var menu: [ProfileMenuEntry] = context.isSupportAccount ? [] : [
            menuItem(.telegramCall, .call(isVideo: false)),
            menuItem(.telegramVideoCall, .call(isVideo: true))
        ]
        if !isAnonymous {
            menu.append(menuItem(.phoneCall, .phoneCall))
        }
        menu.append(menuItem(.copyPhone, .copyPhone))
        return ProfileRowInteraction(
            tap: isAnonymous ? .perform(.openPhoneCollectible) : .menu,
            menu: menu,
            tip: isAnonymous && !context.accountIsFromUS ? .anonymousNumber : nil
        )
    case .username:
        // My Profile's Edit first (OUN:34-45).
        let menu: [ProfileMenuEntry] = context.isMyProfile ? [menuItem(.editUsername, .editUsername), menuItem(.copyUsername, .copyUsername)] : [menuItem(.copyUsername, .copyUsername)]
        return ProfileRowInteraction(tap: .perform(.shareUsername), menu: menu, iconAction: .showQrCode)
    case .topicLink:
        // Today's (`PeerInfoProfileItems.swift:656-676`): the tap shares the link, a long press copies it, the icon shows
        // the topic's QR.
        return ProfileRowInteraction(tap: .perform(.shareTopicLink), menu: [menuItem(.copyGroupLink, .copyTopicLink)], iconAction: .showQrCode)
    case .groupLink:
        // Today's: a long press copies the link itself (`openPeerInfoContextMenu(.link(customLink: nil))`).
        return ProfileRowInteraction(tap: .perform(.shareUsername), menu: [menuItem(.copyGroupLink, .copyGroupLink)], iconAction: .showQrCode)
    case let .birthday(_, isToday) where context.isMyProfile:
        // My Profile (OBD:13-67): the tap is the menu, Edit first; the gift icon gifts yourself, as today's.
        return ProfileRowInteraction(tap: .menu, menu: [menuItem(.editBirthday, .editBirthday), menuItem(.copyBirthday, .copyBirthday)], iconAction: isToday && !context.isSupportAccount ? .sendGift : nil)
    case let .birthday(_, isToday):
        return ProfileRowInteraction(
            tap: isToday && context.birthdayGiftAllowed && !context.isSupportAccount ? .perform(.sendGift) : .none,
            menu: [menuItem(.copyBirthday, .copyBirthday)],
            iconAction: isToday && !context.isSupportAccount ? .sendGift : nil
        )
    case let .supportInfo(info):
        return profileSupportInfoInteraction(info)
    case .fakeChannelWarning(canCopy: false), .scamChannelWarning(canCopy: false), .fakeGroupWarning(canCopy: false), .scamGroupWarning(canCopy: false):
        // Nothing to copy: no menu, as today's (6a review M3).
        return ProfileRowInteraction(tap: .none, menu: [])
    case .bio, .botInfo, .groupDescription, .channelDescription, .fakeChannelWarning, .scamChannelWarning, .fakeGroupWarning, .scamGroupWarning:
        // A group's or channel's description copies with its own title (today's `openBioContextMenu`); a channel's
        // warnings too, copying the description, not the warning (N §4c).
        var isDescription = false
        switch row {
        case .groupDescription, .channelDescription, .fakeChannelWarning, .scamChannelWarning, .fakeGroupWarning, .scamGroupWarning:
            isDescription = true
        default:
            break
        }
        var menu: [ProfileMenuEntry] = [menuItem(isDescription ? .copyDescription : .copyBio, .copyBio)]
        if context.canTranslateBio {
            menu.append(menuItem(.translateBio, .translateBio))
        }
        if context.isMyProfile, case .bio = row {
            // My Profile's bio (OBI:70-89): the tap is the menu, Edit first.
            return ProfileRowInteraction(tap: .menu, menu: [menuItem(.editBio, .editBio)] + menu)
        }
        return ProfileRowInteraction(tap: .none, menu: menu)
    case .note:
        var menu: [ProfileMenuEntry] = [menuItem(.copyNote, .copyNote)]
        if context.canEdit {
            menu.append(menuItem(.editNote, .editNote))
        }
        return ProfileRowInteraction(tap: .none, menu: menu)
    case .fakeWarning, .scamWarning, .fakeBotWarning, .scamBotWarning:
        return ProfileRowInteraction(tap: .none, menu: [])
    case .businessHours:
        // My Profile's Edit and Remove (BIZ:40-83): Remove's submenu confirms.
        if context.isMyProfile {
            return ProfileRowInteraction(tap: .expand, menu: [
                menuItem(.editBusinessHours, .editBusinessHours),
                menuItem(.copyBusinessHours, .copyBusinessHours),
                .item(ProfileMenuItem(kind: .removeBusinessHours, isDestructive: true, action: nil, submenu: [
                    .item(ProfileMenuItem(kind: .removeBusinessHoursTitle, action: nil)),
                    .item(ProfileMenuItem(kind: .confirmRemoveBusinessHours, isDestructive: true, action: .removeBusinessHours))
                ]))
            ])
        }
        return ProfileRowInteraction(tap: .expand, menu: [menuItem(.copyBusinessHours, .copyBusinessHours)])
    case let .location(address, hasMap):
        var menu: [ProfileMenuEntry] = []
        if hasMap {
            menu.append(menuItem(.openLocationInMaps, .openLocation))
        }
        if !address.isEmpty {
            menu.append(menuItem(.copyLocation, .copyLocation))
        }
        if context.isMyProfile {
            // My Profile's Edit and Remove (BIZ:139-173).
            menu.append(menuItem(.editBusinessLocation, .editBusinessLocation))
            menu.append(.item(ProfileMenuItem(kind: .removeBusinessLocation, isDestructive: true, action: nil, submenu: [
                .item(ProfileMenuItem(kind: .removeBusinessLocationTitle, action: nil)),
                .item(ProfileMenuItem(kind: .confirmRemoveBusinessLocation, isDestructive: true, action: .removeBusinessLocation))
            ])))
        }
        return ProfileRowInteraction(tap: hasMap ? .perform(.openLocation) : .none, menu: menu)
    }
}

public func profileActionRowAction(_ row: ProfileActionRow) -> ProfileAction {
    switch row {
    case .addToContacts:
        return .addContact
    case .unblock, .restartBot:
        return .unblock
    case .block:
        return .block
    case .report:
        return .report
    case .encryptionKey:
        return .encryptionKey
    case .deleteReaction:
        return .deleteReaction
    case .banAndReportReaction:
        return .reportReaction
    }
}

/// An "also @name" mention in the username row: a tap opens that username (its collectible), a long tap does nothing,
/// as today's (`if case .tap = type`, `PeerInfoProfileItems`). The mention may carry its "@".
public func profileAdditionalUsernameAction(mention: String, isLongTap: Bool) -> ProfileAction? {
    if isLongTap {
        return nil
    }
    return .openAdditionalUsername(mention.hasPrefix("@") ? String(mention.dropFirst()) : mention)
}
