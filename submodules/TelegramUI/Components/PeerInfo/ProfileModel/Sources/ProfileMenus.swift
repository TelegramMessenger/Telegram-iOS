/// What a menu item is: the screen maps each kind to today's title and icon (report I §2–§4).
public enum ProfileMenuItemKind: Equatable {
    case back
    case muteFor
    case muteForInterval(Int32)
    case muteForCustom
    case enableSound
    case disableSound
    case customizeNotifications
    case muteForever
    /// `PeerInfo_ButtonUnmute`: a muted forum root's menu (slice 5b).
    case unmute
    /// `PeerInfo_TopicNotificationExceptions(count)`: a forum root's topic exceptions.
    case topicNotificationExceptions(count: Int)
    case changeWallpaper
    /// A bot's: `UserInfo_ShareBot`, `UserInfo_BotPrivacy`, `UserInfo_BotSettings`, `UserInfo_BotHelp`.
    case shareBot
    case botPrivacy
    case botSettings
    case botHelp
    /// An agent provider's menu: `Common_Delete`.
    case deleteAgentProvider
    case startSecretChat
    case shareContact
    case sendGift
    case sendMoney
    case translate
    case autoDelete(current: Int32?)
    case autoDeleteInterval(Int32)
    case autoDeleteOther
    case autoDeleteDisable
    case autoDeleteInfo
    case disableSharing
    case enableSharing
    case report
    /// The round avatar's long press (slice 2c): today's "Report Profile Photo" / "Report Profile Video".
    case reportProfilePhoto
    /// My Profile's rows (slice 7b): `MyProfile_PhoneActionEdit`, `MyProfile_UsernameActionEdit`,
    /// `MyProfile_BirthdayActionEdit`, `MyProfile_BioActionEdit`, `MyProfile_HoursActionEdit` / `ActionRemove` and its
    /// confirmation, `MyProfile_LocationActionEdit` / `ActionRemove` and its confirmation.
    case editPhone
    case editUsername
    case editBirthday
    case editBio
    case editBusinessHours
    case removeBusinessHours
    case removeBusinessHoursTitle
    case confirmRemoveBusinessHours
    case editBusinessLocation
    case removeBusinessLocation
    case removeBusinessLocationTitle
    case confirmRemoveBusinessLocation
    case reportProfileVideo
    /// The note's menu Edit (slice 3a, `PeerInfo_NoteActionEdit`).
    case editNote
    /// A support account's note about the user: the More menu's (`Support_Info_EditTitle`), its row's Edit and Copy.
    case editSupportInfo
    case editSupportInfoRow
    case copySupportInfo
    case clearMessages
    case clearConfirmationTitle
    /// A group's Clear Messages title (`PeerInfo_ClearConfirmationGroup`).
    case clearGroupConfirmationTitle
    // A group's More menu (slice 5b): `PeerInfo_Group_Boost`, `PeerInfo_Channel_ArchivedStories`, `ChannelInfo_Stats`,
    // `Group_LeaveGroup`, `Group_DeleteGroup`.
    case boostGroup
    /// A broadcast's (slice 6b): `PeerInfo_Channel_Boost`, `Channel_LeaveChannel`, `PeerInfo_ViewDiscussion`, the folded
    /// Search (`ChatSearch_SearchPlaceholder`), `PeerInfo_ChannelAutoDeleteInfo`.
    case boostChannel
    case leaveChannel
    case viewDiscussion
    case searchInChat
    case channelAutoDeleteInfo
    case archivedStories
    case statistics
    case leaveGroup
    case deleteGroup
    // A member's menu (slice 5b): `GroupInfo_ActionSend`, `_ActionEditAdminRank`, `_ActionEditRank`, `_ActionAddRank`,
    // `_ActionPromote`, `_ActionEditAdmin`, `_ActionRestrict`, `_ActionRemove`.
    case memberSendMessage
    case memberEditAdminRank
    case memberEditRank
    case memberAddRank
    case memberPromote
    case memberEditAdmin
    case memberRestrict
    case memberRemove
    case deleteForEveryone
    case deleteForMe
    case block
    case telegramCall
    case telegramVideoCall
    case phoneCall
    case copyPhone
    case copyUsername
    case copyBirthday
    case copyBio
    case translateBio
    case copyNote
    /// A group's or channel's link (`Conversation_ContextMenuCopy`), its description (`ChannelProfile_AboutActionCopy`).
    case copyGroupLink
    case copyDescription
    case copyBusinessHours
    case openLocationInMaps
    case copyLocation

    // The tabs' message menus (report K §1.2–§1.4) and the selection panel's delete sheet (K §5.3)
    case viewInChat
    case copyLink
    case forward
    /// Delete, whose options replace the menu.
    case delete
    /// "Delete for <name>": the user the messages are with.
    case deleteMessagesFor(name: String)
    case deleteMessagesForEveryone
    case deleteMessagesForMe
    /// Select; a grid preview's draws its icon in the action sheet's text colour.
    case select(inPreview: Bool)

    // The bar keys' menus (K §3.2–§3.3) and a calendar day's preview (K §2.1)
    case zoomIn
    case zoomOut
    case showCalendar
    case showPhotos
    case showVideos
    case viewDayInChat
    case shareGiftCollection
    /// The gifts' management (slice 6b, N §4f): `PeerInfo_Gifts_AddCollection`, `PeerInfo_Gifts_AddGifts`,
    /// `PeerInfo_Gifts_Reorder`, `PeerInfo_Gifts_DeleteCollection`.
    case addGiftCollection
    case addGiftsToCollection
    case reorderGifts
    case deleteGiftCollection
    case sortGiftsByValue
    case sortGiftsByDate
    case giftFilter(ProfileGiftFilter)
    /// A chat preview's Open (Groups in Common, Similar Channels and Bots).
    case openPreviewedChat
    /// A similar channel's preview: `Chat_SimilarChannels_Join` (slice 6b, N §4e).
    case joinSimilarChannel
    /// An own bot's previews tab's More (slice 4b): `BotPreviews_MenuAddPreview`, `BotPreviews_MenuReorder`,
    /// `Conversation_ContextMenuSelect`, `BotPreviews_MenuDeleteLanguage(<name>)`.
    case addBotPreview
    case reorderItems
    case selectItems
    case deleteBotPreviewLanguage(String)
    /// The account's own stories tab's More (7b review I3, today's PMG:136-210): `PeerInfo_MenuAddStories`,
    /// `Conversation_ContextMenuShare` (an album), `Stories_MenuDeleteAlbum`; Reorder is `reorderItems`.
    case addStories
    case shareStoryAlbum
    case deleteStoryAlbum
    /// The bot's profile page's ⋯ (the bot-profile widget design, §6.2), for what the page hides from the header:
    /// `PeerInfo_ButtonMessage`, `PeerInfo_ButtonMute` (the mute menu as a submenu), `PeerInfo_ButtonStop`,
    /// `Bot_AddToChat`.
    case message
    case mute
    case stopBot
    case addToGroup
}

public struct ProfileMenuItem: Equatable {
    public let kind: ProfileMenuItemKind
    public let isDestructive: Bool
    /// nil: the item opens `submenu`, or is not tappable (Back pops; a title; the auto-delete info, whose `action` is its
    /// link's).
    public let action: ProfileAction?
    public let submenu: [ProfileMenuEntry]?
    /// Today's `Check` icon (a shown filter or content type); unchecked items of such a group draw an empty image.
    public let isChecked: Bool
    /// false: today's disabled item (`textColor .disabled`, no action, its icon at 0.4 alpha), e.g. Zoom In at the limit.
    public let isEnabled: Bool
    /// The action runs and the menu stays open; the menu's entries signal redraws it (Zoom, gift filters).
    public let keepsMenuOpen: Bool
    /// A long press's action (a gift filter's "only this type").
    public let longPressAction: ProfileAction?
    /// The submenu replaces the items (`setItems`, no Back) instead of being pushed (the message menus' Delete).
    public let replacesMenu: Bool

    public init(kind: ProfileMenuItemKind, isDestructive: Bool = false, action: ProfileAction?, submenu: [ProfileMenuEntry]? = nil, isChecked: Bool = false, isEnabled: Bool = true, keepsMenuOpen: Bool = false, longPressAction: ProfileAction? = nil, replacesMenu: Bool = false) {
        self.kind = kind
        self.isDestructive = isDestructive
        self.action = action
        self.submenu = submenu
        self.isChecked = isChecked
        self.isEnabled = isEnabled
        self.keepsMenuOpen = keepsMenuOpen
        self.longPressAction = longPressAction
        self.replacesMenu = replacesMenu
    }
}

public indirect enum ProfileMenuEntry: Equatable {
    case item(ProfileMenuItem)
    case separator
}

public struct ProfileNotificationState: Equatable {
    public var isMuted: Bool
    public var isSoundEnabled: Bool
    /// A forum root (today's `isForumOrMonoForum` without a thread): Mute always opens the menu (slice 5b).
    public var alwaysOpensMenu: Bool
    /// A forum root's topics with notification exceptions (`forumChannelTopicNotificationExceptions`).
    public var topicExceptionCount: Int

    public init(isMuted: Bool, isSoundEnabled: Bool, alwaysOpensMenu: Bool = false, topicExceptionCount: Int = 0) {
        self.isMuted = isMuted
        self.isSoundEnabled = isSoundEnabled
        self.alwaysOpensMenu = alwaysOpensMenu
        self.topicExceptionCount = topicExceptionCount
    }
}

public enum ProfileMuteButtonResult: Equatable {
    case perform(ProfileAction)
    case menu([ProfileMenuEntry])
}

private func entry(_ kind: ProfileMenuItemKind, _ action: ProfileAction?, destructive: Bool = false, submenu: [ProfileMenuEntry]? = nil) -> ProfileMenuEntry {
    return .item(ProfileMenuItem(kind: kind, isDestructive: destructive, action: action, submenu: submenu))
}

/// The mute button (report I §2): a muted chat unmutes at once; an unmuted one opens the menu. A forum root always opens
/// the menu, which then offers Unmute when muted (today's `PeerInfoScreenPerformButtonAction.swift:61-334`).
public func profileMuteButton(_ state: ProfileNotificationState) -> ProfileMuteButtonResult {
    if state.isMuted && !state.alwaysOpensMenu {
        return .perform(.unmute)
    }
    return .menu(profileMuteMenu(state))
}

/// One hour, eight hours, a day, a week.
let profileMuteIntervals: [Int32] = [3600, 28800, 86400, 604800]

func profileMuteMenu(_ state: ProfileNotificationState) -> [ProfileMenuEntry] {
    var muteFor: [ProfileMenuEntry] = [entry(.back, nil), .separator]
    for interval in profileMuteIntervals {
        muteFor.append(entry(.muteForInterval(interval), .muteFor(seconds: interval)))
    }
    muteFor.append(entry(.muteForCustom, .openCustomMute))
    var entries: [ProfileMenuEntry] = [
        entry(.muteFor, nil, submenu: muteFor),
        .separator
    ]
    // Muted, the sound cannot be toggled and Unmute takes Mute Forever's place (a forum root's menu).
    if !state.isMuted {
        entries.append(state.isSoundEnabled ? entry(.disableSound, .setSoundEnabled(false)) : entry(.enableSound, .setSoundEnabled(true)))
    }
    entries.append(entry(.customizeNotifications, .openNotificationCustomization))
    if state.isMuted {
        entries.append(entry(.unmute, .unmute))
    } else {
        entries.append(entry(.muteForever, .muteForever, destructive: true))
    }
    if state.topicExceptionCount > 0 {
        entries.append(.separator)
        entries.append(entry(.topicNotificationExceptions(count: state.topicExceptionCount), .openTopicExceptions))
    }
    return entries
}

/// What the More menu reads (today's conditions in report I §3, resolved by the adapter).
public struct ProfileMoreMenuInput: Equatable {
    public var isSecretChat: Bool
    public var isContact: Bool
    public var isSupport: Bool
    public var isDeleted: Bool
    public var isBlocked: Bool
    public var hasPhone: Bool
    public var hasEncryptionKey: Bool
    /// `CachedUserData.sendPaidMessageStars` is set.
    public var sendsPaidMessages: Bool
    /// `disallowedGifts == .All`.
    public var giftsDisallowed: Bool
    /// The wallet is configured and the account has a wallet context.
    public var walletAvailable: Bool
    /// The chat's translation can be turned on: chats are translatable and the peer's translation is hidden.
    public var canTranslateChat: Bool
    public var autoDeleteSeconds: Int32?
    /// Either side has turned copy protection on.
    public var sharingDisabled: Bool
    /// `peerInfoCanReportUser`.
    public var canReport: Bool
    /// A bot's facts (slice 4a); nil for a user.
    public var bot: ProfileBotMenuFacts?
    /// The viewing account is a support account: no secret chat, gift or money.
    public var isSupportAccount: Bool = false
    /// The support note can be edited (`ProfileSnapshot.supportInfo` is set).
    public var canEditSupportInfo: Bool = false

    public init(isSecretChat: Bool, isContact: Bool, isSupport: Bool, isDeleted: Bool, isBlocked: Bool, hasPhone: Bool, hasEncryptionKey: Bool, sendsPaidMessages: Bool, giftsDisallowed: Bool, walletAvailable: Bool, canTranslateChat: Bool, autoDeleteSeconds: Int32?, sharingDisabled: Bool, canReport: Bool) {
        self.isSecretChat = isSecretChat
        self.isContact = isContact
        self.isSupport = isSupport
        self.isDeleted = isDeleted
        self.isBlocked = isBlocked
        self.hasPhone = hasPhone
        self.hasEncryptionKey = hasEncryptionKey
        self.sendsPaidMessages = sendsPaidMessages
        self.giftsDisallowed = giftsDisallowed
        self.walletAvailable = walletAvailable
        self.canTranslateChat = canTranslateChat
        self.autoDeleteSeconds = autoDeleteSeconds
        self.sharingDisabled = sharingDisabled
        self.canReport = canReport
    }
}

/// What a bot's More menu reads (slice 4a).
public struct ProfileBotMenuFacts: Equatable {
    /// Share Bot needs the bot's username.
    public var hasUsername: Bool
    /// The bot's cached info (`CachedUserData.botInfo`) is loaded: the privacy policy and the commands need it.
    public var hasBotInfo: Bool
    public var privacyPolicyUrl: String?
    /// The bot's commands' texts, in order.
    public var commands: [String]

    public init(hasUsername: Bool, hasBotInfo: Bool, privacyPolicyUrl: String?, commands: [String]) {
        self.hasUsername = hasUsername
        self.hasBotInfo = hasBotInfo
        self.privacyPolicyUrl = privacyPolicyUrl
        self.commands = commands
    }
}

/// A bot's privacy policy: its own URL, or Telegram's default (`WebApp_PrivacyPolicy_URL`).
public enum ProfileBotPrivacyPolicy: Equatable {
    case url(String)
    case defaultUrl
}

/// A command the bot's menu sends (today's `PeerInfoBotCommand`).
public enum ProfileBotCommand: Equatable {
    case settings
    case help
    case privacy
}

/// A bot's items, after Change Wallpaper's place (today's `PeerInfoScreenPerformButtonAction.swift:493-553`): Share Bot
/// with a username; the privacy policy, from the bot's URL, else none when it has a `/privacy` command, else the
/// default; then `/settings`, `/help` and `/privacy` (unless the policy was added) in the commands' order.
private func profileBotMenuEntries(_ bot: ProfileBotMenuFacts) -> [ProfileMenuEntry] {
    var result: [ProfileMenuEntry] = []
    if bot.hasUsername {
        result.append(entry(.shareBot, .shareBot))
    }
    guard bot.hasBotInfo else {
        return result
    }
    var addedPrivacy = false
    if let url = bot.privacyPolicyUrl {
        result.append(entry(.botPrivacy, .openBotPrivacyPolicy(.url(url))))
        addedPrivacy = true
    } else if !bot.commands.contains("privacy") {
        result.append(entry(.botPrivacy, .openBotPrivacyPolicy(.defaultUrl)))
        addedPrivacy = true
    }
    for command in bot.commands {
        if command == "settings" {
            result.append(entry(.botSettings, .botCommand(.settings)))
        } else if command == "help" {
            result.append(entry(.botHelp, .botCommand(.help)))
        } else if command == "privacy" && !addedPrivacy {
            result.append(entry(.botPrivacy, .botCommand(.privacy)))
        }
    }
    return result
}

/// The header's More menu for a user, a secret chat or a bot (report I §3, today's order and conditions). Call and
/// Search are never offered here: a user's header always shows those buttons that exist. A bot gets its own items and
/// none of a user's but Translate, Auto-Delete, Report and Clear Messages.
public func profileUserMoreMenu(_ input: ProfileMoreMenuInput) -> [ProfileMenuEntry] {
    let isBot = input.bot != nil
    var leading: [ProfileMenuEntry] = []
    if input.canEditSupportInfo {
        leading.append(entry(.editSupportInfo, .editSupportInfo))
    }
    if !isBot && !input.hasEncryptionKey && !input.isDeleted {
        leading.append(entry(.changeWallpaper, .changeWallpaper))
    }
    if let bot = input.bot {
        leading.append(contentsOf: profileBotMenuEntries(bot))
    }
    if !isBot && !input.isSecretChat && !input.isSupport && !input.sendsPaidMessages && !input.isSupportAccount {
        leading.append(entry(.startSecretChat, .startSecretChat))
    }
    if !isBot && input.isContact && input.hasPhone {
        leading.append(entry(.shareContact, .shareContact))
    }
    if !isBot && !input.isSecretChat && !input.isDeleted && !input.isSupport && !input.giftsDisallowed && !input.isSupportAccount {
        leading.append(entry(.sendGift, .sendGift))
    }
    if !isBot && input.walletAvailable && !input.isSecretChat && !input.isDeleted && !input.isSupport && !input.isSupportAccount {
        leading.append(entry(.sendMoney, .sendMoney))
    }
    if input.canTranslateChat {
        leading.append(entry(.translate, .translateChat))
    }

    var trailing: [ProfileMenuEntry] = []
    if !input.isSecretChat {
        trailing.append(entry(.autoDelete(current: input.autoDeleteSeconds), nil, submenu: profileAutoDeleteMenu(current: input.autoDeleteSeconds)))
    }
    if !isBot && !input.isSupport && !input.isSecretChat {
        trailing.append(input.sharingDisabled ? entry(.enableSharing, .setSharingDisabled(false)) : entry(.disableSharing, .setSharingDisabled(true)))
    }
    if input.canReport {
        trailing.append(entry(.report, .report))
    }
    trailing.append(entry(.clearMessages, nil, submenu: profileClearHistoryMenu(isSecretChat: input.isSecretChat, isBot: isBot)))
    if !isBot && input.isContact && !input.isBlocked && !input.isSupport {
        // A secret chat's Block is not drawn as destructive, as today.
        trailing.append(entry(.block, .block, destructive: !input.isSecretChat))
    }

    if !leading.isEmpty && !trailing.isEmpty {
        return leading + [.separator] + trailing
    }
    return leading + trailing
}

/// A day, a week, a month.
let profileAutoDeleteIntervals: [Int32] = [86400, 604800, 2678400]

public func profileAutoDeleteMenu(current: Int32?, isChannel: Bool = false) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = [entry(.back, nil), .separator]
    for interval in profileAutoDeleteIntervals {
        entries.append(entry(.autoDeleteInterval(interval), .setAutoDelete(seconds: interval)))
    }
    entries.append(entry(.autoDeleteOther, .openCustomAutoDelete(current: current)))
    if current != nil {
        entries.append(entry(.autoDeleteDisable, .setAutoDelete(seconds: nil), destructive: true))
    }
    entries.append(.separator)
    entries.append(entry(isChannel ? .channelAutoDeleteInfo : .autoDeleteInfo, .openAutoDeleteSettings))
    return entries
}

/// Clear Messages: for a user, for everyone or for me; for a secret chat one choice, which clears it for both sides
/// locally (today's `.forLocalPeer` under the "for everyone" title).
public func profileClearHistoryMenu(isSecretChat: Bool, isBot: Bool = false) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = [entry(.back, nil), .separator, entry(.clearConfirmationTitle, nil)]
    if isSecretChat {
        entries.append(entry(.deleteForEveryone, .clearHistory(forEveryone: false), destructive: true))
    } else if isBot {
        // A bot's history clears for the account only (today's `ClearPeerHistory`: no for-everyone type for a bot).
        entries.append(entry(.deleteForMe, .clearHistory(forEveryone: false), destructive: true))
    } else {
        entries.append(entry(.deleteForEveryone, .clearHistory(forEveryone: true), destructive: true))
        entries.append(entry(.deleteForMe, .clearHistory(forEveryone: false), destructive: true))
    }
    return entries
}

/// A chat preview's menu from a tab's long press (today's `openPeerContextAction`, PIS:1402-1436): Open, and for a
/// recommended channel Join, offered even when already subscribed, as today's (N §4e). A similar bot gets Open only:
/// today's Join there joins a user as a channel, which fails (ruled, slice 6b).
public func profileChatPreviewMenu(peerId: Int64, isRecommended: Bool, isChannel: Bool) -> [ProfileMenuEntry] {
    var entries: [ProfileMenuEntry] = [.item(ProfileMenuItem(kind: .openPreviewedChat, action: .openPreviewedChat(peerId: peerId)))]
    if isRecommended && isChannel {
        entries.append(.item(ProfileMenuItem(kind: .joinSimilarChannel, action: .joinSimilarChannel(peerId: peerId))))
    }
    return entries
}

/// The bot's profile page's ⋯ (the bot-profile widget design, §6.2): the page shows only its widget and its button, so
/// what it hides from the header leads, then the bot's More menu, in its own order. Message, when the button opens the
/// bot's app instead; Mute (the header's mute menu) or Unmute; Stop Bot while the header offers it (a blocked bot's
/// button is Restart); Add to Group when the bot works with groups.
public func profileWidgetPageMenu(buttons: [ProfileButtonKind], notification: ProfileNotificationState, moreMenu: ProfileMoreMenuInput, buttonOpensApp: Bool, canAddToGroup: Bool) -> [ProfileMenuEntry] {
    var hidden: [ProfileMenuEntry] = []
    if buttonOpensApp {
        hidden.append(entry(.message, .openChat))
    }
    for button in buttons {
        if case let .mute(isMuted) = button {
            hidden.append(isMuted ? entry(.unmute, .unmute) : entry(.mute, nil, submenu: profileMuteMenu(notification)))
        }
    }
    if buttons.contains(.stop) {
        hidden.append(entry(.stopBot, .stopBot))
    }
    if canAddToGroup {
        hidden.append(entry(.addToGroup, .addBotToGroup))
    }
    let more = profileUserMoreMenu(moreMenu)
    if hidden.isEmpty || more.isEmpty {
        return hidden + more
    }
    return hidden + [.separator] + more
}

/// The bot's profile page's next poll of the bot's shared state (`bots.getProfileWidgetPublicData`; the bot-profile
/// widget design, §6.4): after the answer's period, held to 5…3600 s; 30 s after a failure (`period` nil).
public func profileWidgetPublicDataPollDelay(period: Int32?) -> Double {
    guard let period else {
        return 30.0
    }
    return min(max(Double(period), 5.0), 3600.0)
}

/// How long after its polling starts again (the page hidden and shown) the page polls: when the poll its last answer
/// scheduled is due (`due`, on the clock of `now`), so a page shown again within an answer's period keeps it; at once
/// with nothing scheduled (its first start, or a poll still unanswered when the page was hidden) or past due.
public func profileWidgetPublicDataPollStartDelay(now: Double, due: Double?) -> Double {
    guard let due else {
        return 0.0
    }
    return max(0.0, due - now)
}

/// What the bot's profile page's bottom button does (the bot-profile widget design, §4 and §6.4).
public enum ProfileWidgetPagePhase: Equatable {
    case start
    case restart
    case openApp
    case message
}

/// The page's button: Restart for a blocked bot (the chat's rule); Start before Start, which needs both the server's
/// word (no `can_query` on the cached widget) and the chat's (empty: a started bot's chat may hold nothing on a new
/// device, and the page must not offer a Start that posts a visible `/start`); then Open App with a main app, else
/// Message.
public func profileWidgetPagePhase(canQuery: Bool, chatIsEmpty: Bool, isBlocked: Bool, hasMainApp: Bool) -> ProfileWidgetPagePhase {
    if isBlocked {
        return .restart
    }
    if !canQuery && chatIsEmpty {
        return .start
    }
    return hasMainApp ? .openApp : .message
}
