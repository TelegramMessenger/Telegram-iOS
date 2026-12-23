import Foundation
import UIKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PeerInfoData
import PremiumUI
import TelegramStringFormatting
import ProfileModel

extension ProfileSnapshot {
    /// A broadcast channel's values (slice 6a, N §1–§3), resolved from today's channel data. nil for any other peer.
    init?(channelData data: PeerInfoScreenData, context: AccountContext, presentationData: PresentationData, isOpenedFromChat: Bool, boostLevel: Int? = nil, canTranslateText: (String) -> Bool) {
        // A monoforum's own page is a group's (slice 6d), even without the megagroup bit (6d review M1).
        guard let peer = data.peer, case let .channel(channel) = peer, case .broadcast = channel.info, !channel.isMonoForum else {
            return nil
        }
        let strings = presentationData.strings
        let cachedData = data.cachedData as? CachedChannelData

        // Today's title (`PeerInfoHeaderNode.swift:1281-1313`), the group's rules.
        var title = peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
        title = title.replacingOccurrences(of: "\u{1160}", with: "").replacingOccurrences(of: "\u{3164}", with: "")
        if title.replacingOccurrences(of: "\u{fe0e}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let addressName = peer.addressName, !addressName.isEmpty {
                title = "@\(addressName)"
            } else {
                title = "_"
            }
        }

        // The colour and the collectible look, as a group's.
        var emojiStatusFileId: Int64?
        var look: ProfileLook = .standard
        if let emojiStatus = peer.emojiStatus {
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
        // Premium is never a channel's mark (`PeerInfoHeaderNode.swift:710-733`).
        let badges = profileBadges(
            isVerified: peer.isVerified,
            isFake: peer.isFake,
            isScam: peer.isScam,
            emojiStatusFileId: emojiStatusFileId,
            isPremium: false,
            isPremiumEnabled: false,
            isOwnPeer: false,
            isSuspiciousPeer: false,
            verificationIconFileId: peer.verificationIconFileId
        )

        // Today's buttons (`peerInfoHeaderButtons`, its folding included); a broadcast's voice chat is its Live Stream.
        let isMuted = peerInfoIsChatMuted(peer: peer, peerNotificationSettings: data.peerNotificationSettings, threadNotificationSettings: data.threadNotificationSettings, globalNotificationSettings: data.globalNotificationSettings)
        let buttonKeys = peerInfoHeaderButtons(peer: peer, cachedData: data.cachedData, isOpenedFromChat: isOpenedFromChat, isExpanded: true, videoCallsEnabled: true, isSecretChat: false, isContact: false, isSupportAccount: context.supportContext != nil, threadInfo: nil)
        var buttons: [ProfileButtonKind] = []
        for key in buttonKeys {
            switch key {
            case .message:
                buttons.append(.message)
            case .discussion:
                buttons.append(.discussion)
            case .voiceChat:
                buttons.append(.liveStream)
            case .mute:
                buttons.append(.mute(isMuted: isMuted))
            case .search:
                buttons.append(.search)
            case .leave:
                buttons.append(.leave)
            case .more:
                buttons.append(.more)
            case .call, .videoCall, .addContact, .stop, .addMember:
                // Never a channel's (N §2).
                break
            }
        }
        var isSoundEnabled = true
        if let settings = data.peerNotificationSettings, case .none = settings.messageSound {
            isSoundEnabled = false
        }

        var link: ProfileUsernames?
        if let mainUsername = channel.addressName {
            let additional = channel.usernames.filter { $0.isActive && $0.username != mainUsername }.map { $0.username }
            link = ProfileUsernames(main: mainUsername, additional: additional)
        }
        let isCreator = channel.flags.contains(.isCreator)
        let isAdmin = channel.adminRights != nil
        var showsCommunityCard = false
        if cachedData != nil, let linked = data.linkedCommunityData, case .member = linked.peer.participationStatus {
            showsCommunityCard = true
        }
        // Today's Balance (PIT:809-855): the owner or any admin, revenue the account may view, above zero overall.
        var showsBalance = false
        if let cachedData, isCreator || isAdmin, cachedData.flags.contains(.canViewRevenue) || cachedData.flags.contains(.canViewStarsRevenue) {
            let overallRevenue = data.revenueStatsState?.balances.overallRevenue.amount.value ?? 0
            let overallStars = data.starsRevenueStatsState?.balances.overallRevenue.amount ?? StarsAmount.zero
            showsBalance = overallRevenue > 0 || overallStars > StarsAmount.zero
        }
        let about = cachedData?.about
        let channelSnapshot = ProfileChannelSnapshot(
            hasCachedData: cachedData != nil,
            link: link,
            description: about,
            showsCommunityCard: showsCommunityCard,
            // Today's Administrators, Subscribers and Requests: the owner or an admin who bans (PIT:783-804).
            canViewMembers: isCreator || channel.adminRights?.rights.contains(.canBanUsers) == true,
            adminCount: cachedData?.participantsSummary.adminCount.map(Int.init),
            memberCount: cachedData?.participantsSummary.memberCount.map(Int.init),
            requestCount: data.requests.map { Int($0.count) } ?? 0,
            showsBalance: showsBalance,
            showsSettings: isCreator || isAdmin,
            // Today's card (PIT:869-882): manageDirect, with the card's data (the monoforum's).
            showsDirectMessagesCard: channel.hasPermission(.manageDirect) && data.personalChannel != nil
        )

        self.init(
            title: title,
            statusText: data.status?.text ?? "",
            level: nil,
            badge: badges.credibility,
            look: look,
            buttons: buttons,
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: peer.isFake,
            isScam: peer.isScam,
            isBlocked: false,
            phone: nil,
            usernames: nil,
            birthday: nil,
            about: about,
            note: nil,
            headerHasMore: true,
            canReport: false,
            hasEncryptionKey: false,
            notification: ProfileNotificationState(isMuted: isMuted, isSoundEnabled: isSoundEnabled),
            rowContext: ProfileRowContext(
                accountIsFromUS: false,
                birthdayGiftAllowed: false,
                canTranslateBio: about.flatMap { $0.isEmpty ? nil : canTranslateText($0) } ?? false
            )
        )
        self.hasCommunity = showsCommunityCard
        self.hasVerification = cachedData?.verification != nil
        // Today's computes the hidden-community prefix and drops it for a channel (PID:2061-2063, :2072).
        self.hasHiddenCommunityPrefix = false
        self.emojiStatusFileId = badges.emojiStatusFileId
        self.verificationIconFileId = badges.verificationIconFileId
        // The More menu's facts (slice 6b, PBA:452-482, :921-1111).
        var autoDeleteSeconds: Int32?
        if let cachedData, case let .known(value) = cachedData.autoremoveTimeout {
            autoDeleteSeconds = value?.peerValue
        }
        var isMember = false
        if case .member = channel.participationStatus {
            isMember = true
        }
        let canDeleteHistory = cachedData?.flags.contains(.canDeleteHistory) ?? false
        var menu = ProfileGroupMenuInput(
            isLegacy: false,
            isOwner: isCreator,
            isAdmin: isAdmin,
            isMember: isMember,
            hasCachedData: cachedData != nil,
            canEditStories: channel.hasPermission(.editStories),
            canViewStats: cachedData?.flags.contains(.canViewStats) ?? false,
            translationHidden: cachedData?.flags.contains(.translationHidden) ?? false,
            canSetAutoDelete: channel.hasPermission(.changeInfo),
            autoDeleteSeconds: autoDeleteSeconds,
            // A broadcast never clears for the viewer alone (`ClearPeerHistory`).
            canClearForMe: false,
            canClearForEveryone: canDeleteHistory,
            leaveInHeader: buttonKeys.contains(.leave),
            canDeleteHistory: canDeleteHistory
        )
        menu.isBroadcast = true
        menu.starGiftsAvailable = context.supportContext == nil && (cachedData?.flags.contains(.starGiftsAvailable) ?? false)
        // Today's More lists the buttons the header folded: the unfolded set's Search, gone from the row.
        let unfoldedKeys = peerInfoHeaderButtons(peer: peer, cachedData: data.cachedData, isOpenedFromChat: isOpenedFromChat, isExpanded: false, videoCallsEnabled: true, isSecretChat: false, isContact: false, isSupportAccount: context.supportContext != nil, threadInfo: nil)
        menu.searchInMore = unfoldedKeys.contains(.search) && !buttonKeys.contains(.search)
        if case let .broadcast(info) = channel.info, info.flags.contains(.hasDiscussionGroup), !buttonKeys.contains(.discussion) {
            menu.showsViewDiscussion = true
        }
        var channelWithMenu = channelSnapshot
        channelWithMenu.menu = menu
        // Edit mode (slice 6c): the owner or any admin (`peerInfoCanEdit`); the fields and save need changeInfo.
        if isCreator || isAdmin {
            channelWithMenu.edit = ProfileChannelEdit(
                title: peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder),
                about: about,
                canEditInfo: channel.hasPermission(.changeInfo),
                facts: profileChannelEditFacts(data: data, channel: channel, context: context, presentationData: presentationData, boostLevel: boostLevel)
            )
        }
        self.channel = channelWithMenu
        self.canEdit = isCreator || isAdmin
    }
}

/// A broadcast's edit rows' facts (slice 6c), read as today's `editingItems` `.broadcast` (PIT:1172-1461).
private func profileChannelEditFacts(data: PeerInfoScreenData, channel: TelegramChannel, context: AccountContext, presentationData: PresentationData, boostLevel: Int?) -> ProfileChannelEditFacts {
    let cachedData = data.cachedData as? CachedChannelData
    let isCreator = channel.flags.contains(.isCreator)
    var facts = ProfileChannelEditFacts(
        isCreator: isCreator,
        isAdmin: channel.adminRights != nil,
        hasUsername: !(channel.addressName?.isEmpty ?? true),
        canChangeInfo: channel.hasPermission(.changeInfo),
        adminCanInviteUsers: channel.adminRights?.rights.contains(.canInviteUsers) == true,
        canBanMembers: channel.hasPermission(.banMembers),
        canManageWelcomeMessages: channel.hasPermission(.manageWelcomeMessages),
        canViewStats: cachedData?.flags.contains(.canViewStats) ?? false,
        inviteCount: data.invitations.map { Int($0.count) } ?? 0,
        welcomeText: data.firstWelcomeMessageText,
        appearanceNeedsBoost: (channel.approximateBoostLevel ?? 1) < 1,
        autoTranslateOn: channel.flags.contains(.autoTranslateEnabled),
        requestCount: data.requests.map { Int($0.count) } ?? 0,
        memberCount: cachedData?.participantsSummary.memberCount.map(Int.init),
        adminCount: cachedData?.participantsSummary.adminCount.map(Int.init),
        kickedCount: cachedData?.participantsSummary.kickedCount.map(Int.init)
    )
    // Today's "..." until the cached data, then the linked group ("@username" or its title) or Add.
    if cachedData != nil {
        if let peer = data.linkedDiscussionPeer {
            if let addressName = peer.addressName, !addressName.isEmpty {
                facts.discussion = .username(addressName)
            } else {
                facts.discussion = .title(peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder))
            }
        } else {
            facts.discussion = .add
        }
    }
    if let cachedData, case let .known(settings) = cachedData.reactionSettings {
        let setting: ProfileReactionsSetting
        switch settings.allowedReactions {
        case .all:
            setting = .all
        case .empty:
            setting = .empty
        case let .limited(reactions):
            setting = .limited(reactions.count)
        }
        facts.reactions = profileChannelReactionsLabel(setting, starsAllowed: settings.starsAllowed ?? false)
    }
    // Locked below Auto-Translate's boost level, and until the boost status is known (today's).
    let premiumConfiguration = PremiumConfiguration.with(appConfiguration: context.currentAppConfiguration.with { $0 })
    if let boostLevel, boostLevel >= Int(BoostSubject.autoTranslate.requiredLevel(group: false, context: context, configuration: premiumConfiguration)) {
        facts.autoTranslateLocked = false
    }
    // The card in edit mode (PIT:1347-1360): changeInfo, with its data.
    facts.hasDirectMessagesCard = channel.hasPermission(.changeInfo) && data.personalChannel != nil
    if channel.linkedMonoforumId != nil {
        if case let .channel(monoforumPeer) = data.linkedMonoforumPeer {
            if let stars = monoforumPeer.sendPaidMessageStars {
                facts.directMessages = .stars(formatStarsAmountText(stars, dateTimeFormat: presentationData.dateTimeFormat))
            } else {
                facts.directMessages = .free
            }
        } else {
            facts.directMessages = .pending
        }
    }
    if let value = context.currentAppConfiguration.with({ $0 }).data?["starref_connect_allowed"] {
        if let value = value as? Double {
            facts.canJoinAffiliate = value != 0.0
        } else if let value = value as? Bool {
            facts.canJoinAffiliate = value
        }
    }
    if channel.linkedCommunityId != nil {
        facts.community = .linked(isLoaded: data.linkedCommunityData != nil)
    }
    return facts
}
