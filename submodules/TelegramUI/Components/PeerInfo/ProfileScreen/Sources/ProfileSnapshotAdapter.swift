import Foundation
import UIKit
import TelegramCore
import TelegramPresentationData
import TelegramStringFormatting
import AccountContext
import PhoneNumberFormat
import PeerInfoData
import TranslateUI
import WalletContext
import ProfileModel
import PeerInfoPaneNode
import SupportUserInfoScreen

extension ProfileRGB {
    /// Reads a `UIColor` through `getRed`, which works for any colour space UIKit can convert to sRGB.
    init(_ color: UIColor) {
        var r: CGFloat = 0.0
        var g: CGFloat = 0.0
        var b: CGFloat = 0.0
        var a: CGFloat = 0.0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(r: r, g: g, b: b)
    }
}

extension ProfileSnapshot {
    /// The user profile's values, resolved from today's screen data. nil when the data's peer is not a user (a secret
    /// chat's data carries its user as `peer` and the secret chat as `chatPeer`).
    /// `accountIsFromUS` hides the anonymous-number tip; `canTranslateText` answers for the bio with the account's
    /// translation settings (both resolved by the screen). `sharedMediaFromForumTopic` is a channel's direct-messages
    /// thread with the user the profile was opened from, whose header has Message (`peerInfoHeaderIsInUserChat`).
    init?(data: PeerInfoScreenData, context: AccountContext, presentationData: PresentationData, isOpenedFromChat: Bool, sharedMediaFromForumTopic: (EnginePeer.Id, Int64)? = nil, videoCallsEnabled: Bool, callEntries: [ProfileCallEntry] = [], reaction: ProfileReactionState? = nil, accountIsFromUS: Bool = false, thread: ChatReplyThreadMessage? = nil, channelBoostLevel: Int? = nil, isMyProfile: Bool = false, canTranslateText: (String) -> Bool = { _ in false }) {
        guard let peer = data.peer, case let .user(user) = peer else {
            // A group's page (slice 5a).
            if let group = ProfileSnapshot(groupData: data, context: context, presentationData: presentationData, isOpenedFromChat: isOpenedFromChat, thread: thread, canTranslateText: canTranslateText) {
                self = group
                return
            }
            // A broadcast channel's page (slice 6a).
            if let channel = ProfileSnapshot(channelData: data, context: context, presentationData: presentationData, isOpenedFromChat: isOpenedFromChat, boostLevel: channelBoostLevel, canTranslateText: canTranslateText) {
                self = channel
                return
            }
            return nil
        }
        // The account: My Profile (slice 7b) is the user layout below; its other opens are Saved Messages or a sub-chat
        // (slice 7a).
        if user.id == context.account.peerId && !isMyProfile {
            self.init(mediaOnlyData: data, context: context, presentationData: presentationData, thread: thread)
            return
        }
        let strings = presentationData.strings
        let cachedUserData = data.cachedData as? CachedUserData

        var isSecretChat = false
        if let chatPeer = data.chatPeer, case .secretChat = chatPeer {
            isSecretChat = true
        }

        let title = peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
        var statusText = data.status?.text ?? ""
        // A member hidden in their community: today computes the prefix and drops it (`PeerInfoData`, the user
        // branch passes `status`), a bug not ported (spec §6.2).
        var hasHiddenCommunityPrefix = false
        if let linkedPeer = data.linkedCommunityData?.cachedData?.linkedPeers.first(where: { $0.peerId == user.id }), linkedPeer.visible == false, !statusText.isEmpty {
            statusText = strings.PeerInfo_HiddenCommunityStatus(profileHiddenCommunityStatusText(statusText)).string
            hasHiddenCommunityPrefix = true
        }

        var level: Int?
        if let starRating = cachedUserData?.starRating {
            level = Int(starRating.level)
        }

        var emojiStatusFileId: Int64?
        var look: ProfileLook = .standard
        // Today strips a suspicious peer's emoji status before the header reads it: no status, no collectible look.
        let isSuspiciousPeer = cachedUserData?.isSuspiciousPeer ?? false
        if let emojiStatus = peer.emojiStatus, !isSuspiciousPeer {
            switch emojiStatus.content {
            case let .emoji(fileId):
                emojiStatusFileId = fileId
            case let .starGift(_, fileId, _, _, _, innerColor, outerColor, _, textColor):
                emojiStatusFileId = fileId
                look = .colorful(ProfileBackdropColors(center: ProfileRGB(rgb24: innerColor), edge: ProfileRGB(rgb24: outerColor), text: ProfileRGB(rgb24: textColor)))
            }
        }
        if case .standard = look, let profileColor = peer.profileColor {
            let colors = context.peerNameColors.getProfile(profileColor, dark: presentationData.theme.overallDarkAppearance)
            look = profileColorLook(main: ProfileRGB(colors.main), secondary: colors.secondary.flatMap { ProfileRGB($0) })
        }

        let badges = profileBadges(
            isVerified: peer.isVerified,
            isFake: peer.isFake,
            isScam: peer.isScam,
            emojiStatusFileId: emojiStatusFileId,
            isPremium: peer.showsPremiumStar,
            isPremiumEnabled: context.premiumBadgesShown,
            // Saved Messages' rule; My Profile shows the account's marks as today's (PeerInfoHeaderNode.swift:713).
            isOwnPeer: peer.id == context.account.peerId && !isMyProfile,
            isSuspiciousPeer: isSuspiciousPeer,
            verificationIconFileId: peer.verificationIconFileId
        )
        let badge = badges.credibility

        let isMuted = peerInfoIsChatMuted(peer: peer, peerNotificationSettings: data.peerNotificationSettings, threadNotificationSettings: data.threadNotificationSettings, globalNotificationSettings: data.globalNotificationSettings)
        let buttonKeys = peerInfoHeaderButtons(peer: peer, cachedData: data.cachedData, isOpenedFromChat: peerInfoHeaderIsInUserChat(isOpenedFromChat: isOpenedFromChat, sharedMediaFromForumTopic: sharedMediaFromForumTopic), isExpanded: true, videoCallsEnabled: videoCallsEnabled, isSecretChat: isSecretChat, isContact: data.isContact, isSupportAccount: context.supportContext != nil, threadInfo: nil)
        var buttons: [ProfileButtonKind] = []
        for key in buttonKeys {
            switch key {
            case .message:
                buttons.append(.message)
            case .call:
                buttons.append(.call)
            case .videoCall:
                buttons.append(.videoCall)
            case .voiceChat:
                buttons.append(.voiceChat)
            case .mute:
                buttons.append(.mute(isMuted: isMuted))
            case .search:
                buttons.append(.search)
            case .more:
                buttons.append(.more)
            case .addContact:
                buttons.append(.addContact)
            case .stop:
                // A bot's, while it is not blocked (today's `peerInfoHeaderButtons`).
                buttons.append(.stop)
            case .discussion, .addMember, .leave:
                // Group and channel keys: a user's header never has them.
                break
            }
        }

        var usernames: ProfileUsernames?
        if let mainUsername = user.addressName {
            let additional = user.usernames.filter { $0.isActive && $0.username != mainUsername }.map { $0.username }
            usernames = ProfileUsernames(main: mainUsername, additional: additional)
        }

        // Today's mute menu reads the thread's settings, else the peer's: a `.none` message sound is sound off.
        var isSoundEnabled = true
        if let settings = data.threadNotificationSettings ?? data.peerNotificationSettings, case .none = settings.messageSound {
            isSoundEnabled = false
        }
        var autoDeleteSeconds: Int32?
        if let cachedUserData, case let .known(value) = cachedUserData.autoremoveTimeout {
            autoDeleteSeconds = value?.peerValue
        }
        var sharingDisabled = false
        if let cachedUserData {
            sharingDisabled = cachedUserData.flags.contains(.myCopyProtectionEnabled) || cachedUserData.flags.contains(.copyProtectionEnabled)
        }

        var birthday: ProfileBirthday?
        if let value = cachedUserData?.birthday {
            birthday = ProfileBirthday(text: stringForCompactBirthday(value, strings: strings, showAge: true), isToday: hasBirthdayToday(birthday: value))
        }

        self.init(
            title: title,
            statusText: statusText,
            level: level,
            badge: badge,
            look: look,
            buttons: buttons,
            isContact: data.isContact,
            isSupport: user.flags.contains(.isSupport),
            isDeleted: user.isDeleted,
            isBot: user.botInfo != nil,
            isFake: user.isFake,
            isScam: user.isScam,
            isBlocked: cachedUserData?.isBlocked ?? false,
            phone: user.phone.flatMap { $0.isEmpty ? nil : formatPhoneNumber(context: context, number: $0) },
            usernames: usernames,
            birthday: birthday,
            about: cachedUserData?.about,
            note: cachedUserData?.note?.text,
            headerHasMore: peerInfoUserHeaderHasMore(user, isSecretChat: isSecretChat, isContact: data.isContact),
            canReport: peerInfoCanReportUser(user, accountPeerId: context.account.peerId),
            hasEncryptionKey: data.encryptionKeyFingerprint != nil,
            isSecretChat: isSecretChat,
            isUnofficialRisk: cachedUserData?.flags.contains(.unofficialSecurityRisk) ?? false,
            callEntries: callEntries,
            reaction: reaction,
            notification: ProfileNotificationState(isMuted: isMuted, isSoundEnabled: isSoundEnabled),
            moreMenu: ProfileMoreMenuInput(
                isSecretChat: isSecretChat,
                isContact: data.isContact,
                isSupport: user.flags.contains(.isSupport),
                isDeleted: user.isDeleted,
                isBlocked: cachedUserData?.isBlocked ?? false,
                hasPhone: user.phone != nil,
                hasEncryptionKey: data.encryptionKeyFingerprint != nil,
                sendsPaidMessages: cachedUserData?.sendPaidMessageStars != nil,
                giftsDisallowed: cachedUserData?.disallowedGifts == TelegramDisallowedGifts.All,
                walletAvailable: WalletConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 }).isAvailable && context.walletContext != nil,
                canTranslateChat: canTranslateChats(context: context) && (cachedUserData?.flags.contains(.translationHidden) ?? false),
                autoDeleteSeconds: autoDeleteSeconds,
                sharingDisabled: sharingDisabled,
                canReport: peerInfoCanReportUser(user, accountPeerId: context.account.peerId)
            ),
            rowContext: ProfileRowContext(
                accountIsFromUS: accountIsFromUS,
                birthdayGiftAllowed: cachedUserData?.disallowedGifts != TelegramDisallowedGifts.All,
                canTranslateBio: cachedUserData?.about.flatMap { $0.isEmpty ? nil : canTranslateText($0) } ?? false
            )
        )
        if context.supportContext != nil {
            self.moreMenu.isSupportAccount = true
            self.rowContext.isSupportAccount = true
            if user.id != context.account.peerId && !isSecretChat {
                self.supportInfo = data.supportUserInfo.map { ProfileSupportInfo.info(label: supportUserInfoLabel($0, strings: strings, dateTimeFormat: presentationData.dateTimeFormat), text: $0.text) } ?? .add
                self.moreMenu.canEditSupportInfo = true
            }
        }
        self.hasCommunity = data.linkedCommunityData != nil
        self.firstName = user.firstName ?? ""
        self.lastName = user.lastName ?? ""
        self.canEdit = profileCanEdit(isDeleted: user.isDeleted, isBot: user.botInfo != nil, isEditableBot: user.botInfo?.flags.contains(.canEdit) ?? false, isContact: data.isContact)
        self.canSuggestBirthday = cachedUserData != nil && cachedUserData?.sendPaidMessageStars == nil && cachedUserData?.birthday == nil
        // Today's photo rows (`PeerInfoProfileItems.swift:1106-1160`).
        var originalIsVideo: Bool?
        if let cachedUserData, case let .known(original) = cachedUserData.photo {
            originalIsVideo = !(original?.videoRepresentations.isEmpty ?? true)
        }
        self.editPhoto = ProfileEditPhotoState(
            canSuggest: cachedUserData != nil && cachedUserData?.sendPaidMessageStars == nil,
            hasPersonalPhoto: user.photo.first?.isPersonal == true,
            isUploadingCustom: false,
            originalIsVideo: originalIsVideo,
            personalIsVideo: user.photo.first?.hasVideo == true
        )
        self.rowContext.canEdit = self.canEdit
        self.hasPersonalChannel = data.personalChannel != nil
        self.hasBusinessHours = cachedUserData?.businessHours != nil
        if let businessLocation = cachedUserData?.businessLocation {
            self.location = ProfileLocationFacts(address: businessLocation.address, hasCoordinates: businessLocation.coordinates != nil)
        }
        self.hasVerification = cachedUserData?.verification != nil
        self.isHiddenStatus = data.status?.isHiddenStatus ?? false
        self.walletBalanceNano = cachedUserData?.walletCard?.balance
        self.isSuspiciousPeer = cachedUserData?.isSuspiciousPeer ?? false
        self.hasHiddenCommunityPrefix = hasHiddenCommunityPrefix
        self.emojiStatusFileId = badges.emojiStatusFileId
        self.verificationIconFileId = badges.verificationIconFileId
        if let botInfo = user.botInfo {
            self.bot = ProfileBotSnapshot(data: data, botInfo: botInfo, cachedUserData: cachedUserData, context: context)
            self.moreMenu.bot = ProfileBotMenuFacts(
                hasUsername: user.addressName != nil,
                hasBotInfo: cachedUserData?.botInfo != nil,
                privacyPolicyUrl: cachedUserData?.botInfo?.privacyPolicyUrl,
                commands: cachedUserData?.botInfo?.commands.map(\.text) ?? []
            )
            if botInfo.flags.contains(.canEdit) {
                self.botEdit = ProfileBotEditFacts(data: data, user: user, cachedUserData: cachedUserData, context: context)
                if let editable = cachedUserData?.editableBotInfo {
                    self.botEditableInfo = ProfileBotEditableInfo(name: editable.name, about: editable.about)
                }
                // Today's fields (`PeerInfoHeaderEditingContentNode.swift:133-158`).
                self.botEditName = cachedUserData?.editableBotInfo?.name ?? (user.firstName ?? "")
                self.botEditAbout = cachedUserData?.editableBotInfo?.about ?? (cachedUserData?.about ?? "")
            }
        }
        if isMyProfile && user.id == context.account.peerId {
            // My Profile (slice 7b, O §2-§4): the constant "online", no buttons, no contact rows, the rows' own menus;
            // nothing to report. Edit mode is Task 3's.
            self.isMyProfile = true
            self.statusText = strings.Presence_online
            self.buttons = []
            self.headerHasMore = false
            self.canReport = false
            self.isContact = false
            self.rowContext.isMyProfile = true
            // Today's Edit (the bar's, and the bio's and birthday's menus): Settings' edit list without its account rows.
            self.canEdit = true
            self.rowContext.canEdit = true
        }
    }
}

extension ProfileBotEditFacts {
    /// Today's inputs to an own bot's edit rows (`PeerInfoProfileItems.swift:1020-1089`).
    init(data: PeerInfoScreenData, user: TelegramUser, cachedUserData: CachedUserData?, context: AccountContext) {
        // The affiliate row: only where the app configuration allows programs; the running one's commission, else Off.
        var affiliate: ProfileBotAffiliateEdit?
        var allowed = false
        if let value = context.currentAppConfiguration.with({ $0 }).data?["starref_program_allowed"] {
            if let value = value as? Double {
                allowed = value != 0.0
            } else if let value = value as? Bool {
                allowed = value
            }
        }
        if allowed {
            if let program = cachedUserData?.starRefProgram, program.endDate == nil {
                affiliate = .running(permille: program.commissionPermille)
            } else {
                affiliate = .off
            }
        }
        var community: ProfileBotCommunityEdit = .none
        if user.linkedCommunityId != nil {
            var isMember = false
            if let linked = data.linkedCommunityData, case .member = linked.peer.participationStatus {
                isMember = true
            }
            community = .linked(isMember: isMember)
        }
        self.init(
            username: user.addressName,
            affiliate: affiliate,
            canVerifyAccounts: cachedUserData?.botInfo?.verifierSettings != nil,
            community: community,
            isContact: data.isContact
        )
    }
}

extension ProfileBotSnapshot {
    /// Today's inputs to a bot's rows (`PeerInfoProfileItems.swift:262-628`).
    init(data: PeerInfoScreenData, botInfo: BotUserInfo, cachedUserData: CachedUserData?, context: AccountContext) {
        // An agent bot asks for a key until one is connected, then lists the connected providers.
        var agent: ProfileAgentSnapshot?
        if data.agentSettingsContext != nil, let settings = data.agentState?.settings {
            let providers = data.agentState?.providers ?? []
            let keys = settings.keys.map { key -> ProfileAgentKey in
                let provider = providers.first(where: { $0.id == key.provider })
                return ProfileAgentKey(providerId: key.provider, title: provider?.title ?? key.provider, vendor: provider?.vendor ?? "", iconFileId: provider?.iconEmojiId)
            }
            let connectedIds = Set(settings.keys.map(\.provider))
            agent = ProfileAgentSnapshot(keys: keys, activeProviderId: settings.activeProvider, canAddProvider: providers.contains(where: { !connectedIds.contains($0.id) }))
        }

        // The affiliate program: running, and the app configuration lets the account join it.
        var affiliatePermille: Int32?
        if let program = cachedUserData?.starRefProgram, program.endDate == nil {
            var canJoin = false
            if let value = context.currentAppConfiguration.with({ $0 }).data?["starref_connect_allowed"] {
                if let value = value as? Double {
                    canJoin = value != 0.0
                } else if let value = value as? Bool {
                    canJoin = value
                }
            }
            if canJoin {
                affiliatePermille = program.commissionPermille
            }
        }

        let permissions = data.webAppPermissions
        self.init(
            hasCachedData: cachedUserData != nil,
            hasWebApp: botInfo.flags.contains(.hasWebApp),
            worksWithGroups: botInfo.flags.contains(.worksWithGroups),
            managedByName: data.managedByBot?.compactDisplayTitle,
            agent: agent,
            affiliatePermille: affiliatePermille,
            permissions: ProfileBotPermissionFacts(
                canManageEmojiStatus: cachedUserData?.flags.contains(.botCanManageEmojiStatus) ?? false,
                emojiStatusRequested: permissions?.emojiStatus?.isRequested == true,
                location: ProfileBotAccess(isRequested: permissions?.location?.isRequested == true, isAllowed: permissions?.location?.isAllowed == true),
                camera: ProfileBotAccess(isRequested: permissions?.camera?.isRequested == true, isAllowed: permissions?.camera?.isAllowed == true),
                microphone: ProfileBotAccess(isRequested: permissions?.microphone?.isRequested == true, isAllowed: permissions?.microphone?.isAllowed == true)
            ),
            isOwn: botInfo.flags.contains(.canEdit),
            revenue: ProfileBotRevenue(
                hasTonRevenue: (data.revenueStatsState?.balances.overallRevenue.amount.value ?? 0) > 0,
                hasStarsRevenue: (data.starsRevenueStatsState?.balances.overallRevenue.amount ?? StarsAmount.zero) > StarsAmount.zero
            )
        )
    }
}
