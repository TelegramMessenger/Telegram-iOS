/// Whose id an action uses. On a secret chat the profile's peer is the user and the screen's is the secret chat, and
/// today's flows act on one or the other (report I §0).
public enum ProfileActionTarget: Equatable {
    case user
    case chat
}

/// What a button, a menu item, a row or a badge does (spec §4.2.3): a value the screen's router hands to a handler.
public enum ProfileAction: Equatable {
    // Messaging and calls
    case openChat
    case searchInChat
    case call(isVideo: Bool)

    // Notifications
    case unmute
    case muteFor(seconds: Int32)
    case muteForever
    case openCustomMute
    case setSoundEnabled(Bool)
    case openNotificationCustomization

    // The More menu
    case changeWallpaper
    case startSecretChat
    case shareContact
    case sendGift
    case sendMoney
    case translateChat
    case setAutoDelete(seconds: Int32?)
    /// The timer sheet at the current value (any peer's, slice 5b review I1).
    case openCustomAutoDelete(current: Int32?)
    /// The auto-delete info's link: the global auto-delete settings.
    case openAutoDeleteSettings
    /// Disable Sharing is `true`.
    case setSharingDisabled(Bool)
    case report
    /// The round avatar's long press (slice 2c): report the profile photo or video, from the menu.
    case reportProfilePhoto
    /// A contact's edit mode (slice 3a): enter it (the bar's Edit), leave without saving (X), save (the checkmark), the
    /// note's menu Edit (enter, then focus the note), and its rows.
    case editProfile
    case cancelEditing
    case saveEditing
    case editNote
    case suggestBirthday
    case deleteContact
    /// Edit mode's photo rows (slice 3b).
    case suggestPhoto
    case setCustomPhoto
    case resetCustomPhoto
    case clearHistory(forEveryone: Bool)
    case block
    /// A bot's (slice 4a): Share Bot, its privacy policy, its `/settings`, `/help` or `/privacy` command.
    case shareBot
    case openBotPrivacyPolicy(ProfileBotPrivacyPolicy)
    case botCommand(ProfileBotCommand)
    /// The header's Stop (slice 4a): today's toast, then the bot is blocked.
    case stopBot
    /// A bot's rows (slice 4a): the about's Open App and Add Key (Add Another too), a provider made active or
    /// disconnected, the affiliate program, a permission's switch, Add to Group, the footers' links.
    case openBotApp
    case connectAgent
    case setAgentActiveProvider(String)
    case disconnectAgentProvider(String)
    case openAffiliateProgram
    case setBotPermission(ProfileBotPermissionKind, isOn: Bool)
    case addBotToGroup
    case inviteUsersToBot
    case openManagingBot
    case openAppFooterLink(String)
    /// An own bot's balances (slice 4b): today's TON revenue (the channel statistics' monetization) and Stars screens.
    case openBotRevenue
    case openBotStarsRevenue
    /// An own bot's photo (slice 4b): today's picker, editor or emoji editor, with the picker's removal.
    /// The peer's own photo: an own bot's (slice 4b) or a group's (slice 5c).
    case setPeerPhoto
    /// An own bot's edit rows (slice 4b).
    case openBotUsername
    case openBotAffiliateSetup
    case verifyBotAccounts
    case openBotFather(ProfileBotFatherStart)
    case openBotCommunity
    case removeBotFromCommunity
    case addBotToCommunity

    // Action rows
    case unblock
    case addContact
    case encryptionKey
    case deleteReaction
    case reportReaction

    // Rows
    case openPhoneCollectible
    case phoneCall
    case copyPhone
    case shareUsername
    case openAdditionalUsername(String)
    case copyUsername
    case showQrCode
    case copyBirthday
    case copyBio
    case translateBio
    case copyNote
    /// A support account's note about the user.
    case editSupportInfo
    case copySupportInfo
    /// A group's or channel's `https://t.me/<name>` copied ("Link copied", slice 5a).
    case copyGroupLink

    // A group (slice 5b)
    case leaveGroup
    case deleteGroup
    case openBoost
    case openArchivedStories
    case openGroupStats
    case openPeerRevenue
    case groupVoiceChat
    case openTopicExceptions
    case openMember(Int64)
    case memberSendMessage(Int64)
    case memberEditRank(Int64)
    case memberPromote(Int64)
    case memberRestrict(Int64)
    case memberRemove(Int64)
    case addMembers
    case postStory
    /// A forum topic's link: shared on tap, copied from its menu (slice 5d).
    case shareTopicLink
    case copyTopicLink
    /// The bar's Edit on a topic: today's topic editor, modal (`PeerInfoScreen.swift:1735-1756`).
    case editTopic
    /// The topic's subtitle pill: the group's chat (today's `navigateToForum`).
    case openTopicGroupChat
    /// The topic's custom-emoji icon: its pack's toast (today's `displayEmojiPackTooltip`).
    case openTopicIconPack
    /// A channel's Message button: the monoforum's chat (slice 6a, today's `PeerInfoScreenPerformButtonAction.swift:25-41`,
    /// keepStack .default).
    case openDirectMessages
    /// A channel's linked discussion group: its chat (slice 6b, today's `.discussion`, PBA:42-53).
    case openDiscussion
    /// A group's edit rows (slice 5c).
    case openGroupType
    case openGroupChatHistory
    case openGroupInviteLinks
    case openGroupLinkedChannel
    case openGroupReactions
    case openGroupWelcomeMessages
    case openGroupAppearance
    case openForumSettings
    case showTopicsLimited(ProfileTopicsLimit)
    case openGroupMembersList
    case openGroupPermissions
    case openGroupAdmins
    case openGroupMemberRequests
    case openGroupRemovedUsers
    case openGroupRecentActions
    case openGroupCommunity
    case removeGroupFromCommunity
    case addGroupToCommunity
    case deleteGroupFromEdit

    // Header
    case openLevelInfo
    /// With the emoji status the header shows, if any (`profileBadgeTap`); over the expanded photo the intro's burst is
    /// white (today's `animationColor`, L 1.12).
    case openPremiumIntro(emojiStatusFileId: Int64?, overPhoto: Bool)
    case openUniqueGift(slug: String)

    // The tabs' messages (report K §1.2–§1.4, §5.3)
    case viewMessageInChat(ProfileMessageRef)
    case copyLink(String)
    case forwardMessages([ProfileMessageRef])
    case deleteMessages([ProfileMessageRef], forEveryone: Bool)
    case selectMessage(ProfileMessageRef)
    case shareMessages([ProfileMessageRef])
    case reportMessages([ProfileMessageRef])
    /// The selection's Done: messages, stories and reordering cleared.
    case selectionDone

    // The bar's keys for the open tab (K §3)
    case activateSearch
    case openMediaMoreMenu
    case openGiftsSortMenu

    // The bar keys' menus and the media calendar (K §2.1, §3.2–§3.3)
    case zoomMedia(isZoomIn: Bool)
    case openMediaCalendar
    /// An own bot's previews tab's More (slice 4b): today's Add Preview flow, the tab's reordering, selection, and the
    /// open translation's deletion.
    case addBotPreview
    case reorderBotPreviews
    case selectBotPreviews
    case deleteBotPreviewLanguage
    /// The account's own stories tab's More (7b review I3): the open album shared, the tab's reordering, the open album
    /// deleted (its own confirmation).
    case shareStoryAlbum
    case reorderStories
    case deleteStoryAlbum
    case showMediaContent(ProfileMediaContent)
    case sortGifts(byValue: Bool)
    case toggleGiftFilter(ProfileGiftFilter, only: Bool)
    /// A link shared from the profile (today's `openShareLink`): a gift collection's.
    case shareLink(String)
    /// A calendar day's preview: View in Chat, back to an open copy of the chat.
    case viewCalendarDayInChat(ProfileMessageRef)
    /// A Groups in Common row's preview: Open (the peer's raw id).
    case openPreviewedChat(peerId: Int64)
    /// A similar channel's preview: Join (slice 6b, today's `joinChannel`).
    case joinSimilarChannel(peerId: Int64)
    /// The Gifts tab's management (slice 6b, the pane's own flows): a new collection, gifts into one, reordering, deleting.
    case createGiftCollection
    case addGiftsToCollection(id: Int32)
    case reorderGifts
    case deleteGiftCollection(id: Int32)
    /// My Profile's rows (slice 7b): the change-number flow, the username setup, edit mode on the birthday or the bio,
    /// the business hours' and location's setup screens and their removal.
    case editPhoneNumber
    case editUsername
    case editBirthday
    case editBio
    case editBusinessHours
    case removeBusinessHours
    case editBusinessLocation
    case removeBusinessLocation
    /// My Profile's edit page (slice 7b): the birthday's picker opened or closed, the birthday removed (a draft until Done),
    /// Your Colour, Personal Channel's picker, Chat Automation; the privacy comments' links.
    case toggleBirthdayEditing
    case removeBirthday
    case openUserAppearance
    case openPersonalChannelSetup
    case openChatAutomation
    case openBioPrivacy
    case openBirthdayPrivacy
    /// A broadcast's edit rows (slice 6c): `PeerAllowedReactionsScreen`, the Auto-Translate switch, the direct messages'
    /// settings, the affiliate programs.
    case openChannelReactions
    case toggleChannelAutoTranslate
    /// The Auto-Translate switch flipped to a value (today's `editingToggleAutoTranslate(value)`).
    case setChannelAutoTranslate(isOn: Bool)
    /// The locked Auto-Translate switch: the boost levels (today's `displayAutoTranslateLocked`), never a toggle.
    case showChannelAutoTranslateLocked
    case openChannelDirectMessagesSettings
    case openChannelAffiliatePrograms

    // The rows and cards of slice 1e
    /// The community card: the community's sheet.
    case openCommunity
    /// The personal channel card (a user's) or a channel's direct messages card (the monoforum's): its chat, keepStack
    /// .always (today's `openChat(peerId)`).
    case openPersonalChannel
    /// The header's "when?" pill: the last-seen Premium explainer.
    case openHiddenStatusIntro
    /// The header's Balance pill: the user's wallet.
    case openWallet
    /// The location row: the map.
    case openLocation
    case copyBusinessHours
    case copyLocation
    /// A link in the verification footer.
    case openVerificationLink(String)
}
