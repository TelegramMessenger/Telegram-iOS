import Foundation
import UIKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PeerInfoData
import PeerInfoUI
import ProfileModel

extension ProfileSnapshot {
    /// A group's values (slice 5a, M §1–§3), resolved from today's group data: a legacy group, or a channel that is a
    /// group (a supergroup, forum, gigagroup or geo group). nil for any other peer.
    init?(groupData data: PeerInfoScreenData, context: AccountContext, presentationData: PresentationData, isOpenedFromChat: Bool, thread: ChatReplyThreadMessage? = nil, canTranslateText: (String) -> Bool) {
        guard let peer = data.peer else {
            return nil
        }
        var isLegacy = false
        var isForum = false
        var link: ProfileUsernames?
        var isAdminOrOwner = false
        var showsBalance = false
        var canAddMembers = false
        var about: String?
        var hasCachedData = false
        var hasVerification = false
        switch peer {
        case let .legacyGroup(group):
            isLegacy = true
            if let cachedData = data.cachedData as? CachedGroupData {
                hasCachedData = true
                about = cachedData.about
            }
            // Today's short list's gate (`PeerInfoProfileItems.swift:908-935`): an admin or the creator, or anyone the
            // defaults let add members.
            switch group.role {
            case .admin, .creator:
                canAddMembers = true
            case .member:
                break
            }
            if !group.hasBannedPermission(.banAddMembers) {
                canAddMembers = true
            }
        case let .channel(channel):
            // A monoforum's own page is a group's (slice 6d, N §7: today's group branch), read as a forum where today's
            // reads `isForumOrMonoForum` (the avatar's shape, Mute's menu).
            // Without the megagroup bit too (6d review M1).
            if case .broadcast = channel.info, !channel.isMonoForum {
                return nil
            }
            isForum = channel.isForumOrMonoForum
            if let mainUsername = channel.addressName {
                let additional = channel.usernames.filter { $0.isActive && $0.username != mainUsername }.map { $0.username }
                link = ProfileUsernames(main: mainUsername, additional: additional)
            }
            isAdminOrOwner = channel.adminRights != nil || channel.flags.contains(.isCreator)
            if let cachedData = data.cachedData as? CachedChannelData {
                hasCachedData = true
                about = cachedData.about
                hasVerification = cachedData.verification != nil
                // Today's Balance: revenue the account may view, above zero overall (`PeerInfoProfileItems.swift:816-824`).
                if cachedData.flags.contains(.canViewRevenue) || cachedData.flags.contains(.canViewStarsRevenue) {
                    let overallRevenue = data.revenueStatsState?.balances.overallRevenue.amount.value ?? 0
                    let overallStars = data.starsRevenueStatsState?.balances.overallRevenue.amount ?? StarsAmount.zero
                    showsBalance = overallRevenue > 0 || overallStars > StarsAmount.zero
                }
            }
            canAddMembers = channel.flags.contains(.isCreator) || channel.hasPermission(.inviteMembers)
        default:
            return nil
        }

        let strings = presentationData.strings
        // Today's title (`PeerInfoHeaderNode.swift:1281-1313`): the filler characters stripped; a blank one falls back to
        // the username, else "_".
        var title = peer.displayTitle(strings: strings, displayOrder: presentationData.nameDisplayOrder)
        title = title.replacingOccurrences(of: "\u{1160}", with: "").replacingOccurrences(of: "\u{3164}", with: "")
        if title.replacingOccurrences(of: "\u{fe0e}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let addressName = peer.addressName, !addressName.isEmpty {
                title = "@\(addressName)"
            } else {
                title = "_"
            }
        }
        // A forum topic (slice 5d, M §7): the topic's title (filler stripped; a blank one falls back to the group's
        // "@username", else "_", as today's), the group's title as the subtitle pill, the topic's icon and link.
        var topic: ProfileTopic?
        var statusText = data.status?.text ?? ""
        if let thread, let threadData = data.threadData, case let .channel(channel) = peer {
            var topicTitle = threadData.info.title.replacingOccurrences(of: "\u{1160}", with: "").replacingOccurrences(of: "\u{3164}", with: "")
            if topicTitle.replacingOccurrences(of: "\u{fe0e}", with: "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                topicTitle = channel.addressName.map { "@\($0)" } ?? "_"
            }
            title = topicTitle
            statusText = peer.debugDisplayTitle
            let icon: ProfileTopicIcon
            if thread.threadId == 1 {
                icon = .general
            } else if let fileId = threadData.info.icon, fileId != 0 {
                icon = .emoji(fileId: fileId)
            } else {
                icon = .letter(String(threadData.info.title.prefix(1)), color: threadData.info.iconColor)
            }
            let threadLocation: ChatLocation = .replyThread(message: thread)
            topic = ProfileTopic(
                threadId: thread.threadId,
                title: topicTitle,
                icon: icon,
                link: profileTopicLink(username: channel.addressName, channelId: channel.id.id._internalGetInt64Value(), threadId: thread.threadId),
                isPublic: channel.addressName != nil,
                canEdit: peerInfoCanEdit(peer: peer, chatLocation: threadLocation, threadData: threadData, cachedData: data.cachedData, isContact: data.isContact)
            )
        }

        // The colour and the collectible look, as a user's (a legacy group has neither).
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
        // Premium is never a group's mark (`PeerInfoHeaderNode.swift:710-733`).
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

        let isMuted = peerInfoIsChatMuted(peer: peer, peerNotificationSettings: data.peerNotificationSettings, threadNotificationSettings: data.threadNotificationSettings, globalNotificationSettings: data.globalNotificationSettings)
        // A topic's: Mute and Search (today's buttons with the thread's info).
        let buttonKeys = peerInfoHeaderButtons(peer: peer, cachedData: data.cachedData, isOpenedFromChat: isOpenedFromChat, isExpanded: true, videoCallsEnabled: true, isSecretChat: false, isContact: false, isSupportAccount: context.supportContext != nil, threadInfo: topic != nil ? data.threadData?.info : nil)
        var buttons: [ProfileButtonKind] = []
        for key in buttonKeys {
            switch key {
            case .voiceChat:
                buttons.append(.voiceChat)
            case .mute:
                buttons.append(.mute(isMuted: isMuted))
            case .search:
                buttons.append(.search)
            case .leave:
                buttons.append(.leave)
            case .more:
                buttons.append(.more)
            case .message, .call, .videoCall, .addContact, .stop, .discussion, .addMember:
                // Never a group's (M §2).
                break
            }
        }

        var isSoundEnabled = true
        if let settings = data.threadNotificationSettings ?? data.peerNotificationSettings, case .none = settings.messageSound {
            isSoundEnabled = false
        }

        var members: ProfileGroupMembers = .unknown
        switch data.members {
        case let .shortList(_, list):
            members = .short(list.map { $0.id.toInt64() })
        case .longList:
            members = .long
        case .none:
            members = .unknown
        }

        // Today's card sits inside the cached data's branch (`PeerInfoProfileItems.swift:734-781`).
        var showsCommunityCard = false
        if hasCachedData, let linked = data.linkedCommunityData, case .member = linked.peer.participationStatus {
            showsCommunityCard = true
        }

        // The More menu's facts (slice 5b): today's conditions (`PeerInfoScreenPerformButtonAction.swift:418-445`,
        // `:922-1280`) and `ClearPeerHistory` (`PeerInfoScreen.swift:7574-7642`).
        var menu: ProfileGroupMenuInput?
        switch peer {
        case let .legacyGroup(group):
            let cachedData = data.cachedData as? CachedGroupData
            var autoDeleteSeconds: Int32?
            if let cachedData, case let .known(value) = cachedData.autoremoveTimeout {
                autoDeleteSeconds = value?.peerValue
            }
            var isOwner = false
            var isAdmin = false
            switch group.role {
            case .creator:
                isOwner = true
            case .admin:
                isAdmin = true
            case .member:
                break
            }
            var isMember = false
            if case .Member = group.membership {
                isMember = true
            }
            menu = ProfileGroupMenuInput(
                isLegacy: true,
                isOwner: isOwner,
                isAdmin: isAdmin,
                isMember: isMember,
                hasCachedData: cachedData != nil,
                canEditStories: false,
                canViewStats: false,
                translationHidden: cachedData?.flags.contains(.translationHidden) ?? false,
                canSetAutoDelete: !group.hasBannedPermission(.banChangeInfo),
                autoDeleteSeconds: autoDeleteSeconds,
                canClearForMe: true,
                canClearForEveryone: isOwner,
                leaveInHeader: buttonKeys.contains(.leave),
                canDeleteHistory: false
            )
        case let .channel(channel):
            let cachedData = data.cachedData as? CachedChannelData
            var autoDeleteSeconds: Int32?
            if let cachedData, case let .known(value) = cachedData.autoremoveTimeout {
                autoDeleteSeconds = value?.peerValue
            }
            var isMember = false
            if case .member = channel.participationStatus {
                isMember = true
            }
            let canDeleteHistory = cachedData?.flags.contains(.canDeleteHistory) ?? false
            menu = ProfileGroupMenuInput(
                isLegacy: false,
                isOwner: channel.flags.contains(.isCreator),
                isAdmin: channel.adminRights != nil,
                isMember: isMember,
                hasCachedData: cachedData != nil,
                canEditStories: channel.hasPermission(.editStories),
                canViewStats: cachedData?.flags.contains(.canViewStats) ?? false,
                translationHidden: cachedData?.flags.contains(.translationHidden) ?? false,
                canSetAutoDelete: channel.hasPermission(.changeInfo),
                autoDeleteSeconds: autoDeleteSeconds,
                // A public group's history cannot be cleared for the viewer alone (`ClearPeerHistory`).
                canClearForMe: channel.addressName == nil,
                canClearForEveryone: canDeleteHistory,
                leaveInHeader: buttonKeys.contains(.leave),
                canDeleteHistory: canDeleteHistory
            )
        default:
            break
        }

        self.init(
            title: title,
            statusText: statusText,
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
            // A forum's root always opens the menu; a topic's is a chat's (today's `threadData == nil` test).
            notification: ProfileNotificationState(isMuted: isMuted, isSoundEnabled: isSoundEnabled, alwaysOpensMenu: isForum && topic == nil),
            rowContext: ProfileRowContext(
                accountIsFromUS: false,
                birthdayGiftAllowed: false,
                canTranslateBio: about.flatMap { $0.isEmpty ? nil : canTranslateText($0) } ?? false
            )
        )
        self.hasCommunity = showsCommunityCard && topic == nil
        self.hasVerification = hasVerification
        // A topic's subtitle is the group's plain title (review M4).
        self.hasHiddenCommunityPrefix = topic == nil && (data.status?.hasHiddenCommunityPrefix ?? false)
        self.emojiStatusFileId = badges.emojiStatusFileId
        self.verificationIconFileId = badges.verificationIconFileId
        self.group = ProfileGroupSnapshot(
            isLegacy: isLegacy,
            isForum: isForum,
            hasCachedData: hasCachedData,
            link: link,
            description: about,
            showsCommunityCard: showsCommunityCard,
            isAdminOrOwner: isAdminOrOwner,
            showsBalance: showsBalance,
            canAddMembers: canAddMembers,
            members: members
        )
        self.group?.menu = menu
        if let topic {
            // A topic edits in today's topic editor, never inline (slice 5d).
            self.group?.topic = topic
            self.canEdit = topic.canEdit
            return
        }
        if thread != nil {
            // A thread whose data has not loaded: today's Edit does nothing then (`PeerInfoScreen.swift:1736-1738`), and
            // the group's inline edit never opens on a thread (review M5).
            self.canEdit = false
            return
        }
        // Edit mode (slice 5c): today's two predicates, called as they are (M §0 "Where they disagree").
        let chatLocation: ChatLocation = .peer(id: peer.id)
        self.canEdit = peerInfoCanEdit(peer: peer, chatLocation: chatLocation, threadData: data.threadData, cachedData: data.cachedData, isContact: data.isContact)
        if self.canEdit {
            var rawTitle = ""
            switch peer {
            case let .legacyGroup(group):
                rawTitle = group.title
            case let .channel(channel):
                rawTitle = channel.title
            default:
                break
            }
            self.group?.edit = ProfileGroupEdit(title: rawTitle, about: about, canEditInfo: canEditPeerInfo(context: context, peer: peer, chatLocation: chatLocation, threadData: data.threadData), facts: profileGroupEditFacts(data: data, peer: peer, presentationData: presentationData))
        }
    }
}

/// The facts of a group's edit rows, each read as today's `editingItems` reads it (`PeerInfoProfileItems.swift:1462-1884`).
private func profileGroupEditFacts(data: PeerInfoScreenData, peer: EnginePeer, presentationData: PresentationData) -> ProfileGroupEditFacts {
    var forumMinParticipants: Int?
    if let appConfiguration = data.appConfiguration {
        forumMinParticipants = 200
        if let configuration = appConfiguration.data, let value = configuration["forum_upgrade_participants_min"] as? Double {
            forumMinParticipants = Int(value)
        }
    }
    func activePermissions(_ defaultBannedRights: TelegramChatBannedRights?) -> Int? {
        guard let defaultBannedRights else {
            return nil
        }
        var count = 0
        for (right, _) in allGroupPermissionList(peer: peer, expandMedia: true) {
            if right == .banSendMedia {
                if banSendMediaSubList().allSatisfy({ !defaultBannedRights.flags.contains($0.0) }) {
                    count += 1
                }
            } else if !defaultBannedRights.flags.contains(right) {
                count += 1
            }
        }
        return count
    }
    func reactionsLabel(_ settings: PeerReactionSettings?) -> ProfileGroupReactionsLabel {
        guard let settings else {
            return .unknown
        }
        switch settings.allowedReactions {
        case .all:
            return .all
        case .empty:
            return .disabled
        case let .limited(reactions):
            return .limited(reactions.count)
        }
    }
    var facts = ProfileGroupEditFacts(isLegacy: false, isCreator: false, isAdmin: false, isForum: false, isGigagroup: false, isPublic: false, hasUsername: false, adminCanInviteUsers: false, adminCanChangeInfo: false, canPinMessages: false, canBanMembers: false, canChangeInfo: false, canManageWelcomeMessages: false, hasCachedData: false, canChangeUsername: false, preHistoryEnabled: false, linkedDiscussion: .unknown, linkedChannelTitle: nil, inviteCount: data.invitations.map { Int($0.count) } ?? 0, requestCount: data.requests.map { Int($0.count) } ?? 0, memberCount: nil, adminCount: nil, kickedCount: nil, activePermissionCount: nil, permissionTotal: allGroupPermissionList(peer: peer, expandMedia: true).count, reactions: .unknown, welcomeText: data.firstWelcomeMessageText, appearanceNeedsBoost: false, forumMinParticipants: forumMinParticipants, community: .none)
    switch peer {
    case let .legacyGroup(group):
        facts.isLegacy = true
        switch group.role {
        case .creator:
            facts.isCreator = true
        case let .admin(rights, _):
            facts.isAdmin = true
            facts.adminCanInviteUsers = rights.rights.contains(.canInviteUsers)
            facts.adminCanChangeInfo = rights.rights.contains(.canChangeInfo)
        case .member:
            break
        }
        facts.hasUsername = !(group.addressName?.isEmpty ?? true)
        facts.canManageWelcomeMessages = group.hasPermission(.manageWelcomeMessages)
        facts.memberCount = Int(group.participantCount)
        facts.activePermissionCount = activePermissions(group.defaultBannedRights)
        if let cachedData = data.cachedData as? CachedGroupData {
            facts.hasCachedData = true
            facts.canChangeUsername = cachedData.flags.contains(.canChangeUsername)
            if case let .known(settings) = cachedData.reactionSettings {
                facts.reactions = reactionsLabel(settings)
            }
        }
    case let .channel(channel):
        facts.isCreator = channel.flags.contains(.isCreator)
        facts.isAdmin = channel.adminRights != nil
        facts.isForum = channel.flags.contains(.isForum)
        facts.isMonoForum = channel.isMonoForum
        facts.isGigagroup = channel.flags.contains(.isGigagroup)
        facts.isPublic = channel.addressName != nil
        facts.hasUsername = !(channel.addressName?.isEmpty ?? true)
        facts.adminCanInviteUsers = channel.adminRights?.rights.contains(.canInviteUsers) == true
        facts.adminCanChangeInfo = channel.adminRights?.rights.contains(.canChangeInfo) == true
        facts.canPinMessages = channel.hasPermission(.pinMessages)
        facts.canBanMembers = channel.hasPermission(.banMembers)
        facts.canChangeInfo = channel.hasPermission(.changeInfo)
        facts.canManageWelcomeMessages = channel.hasPermission(.manageWelcomeMessages)
        facts.activePermissionCount = activePermissions(channel.defaultBannedRights)
        facts.appearanceNeedsBoost = (channel.approximateBoostLevel ?? 1) < 1
        if let linkedDiscussionPeer = data.linkedDiscussionPeer {
            if let addressName = linkedDiscussionPeer.addressName, !addressName.isEmpty {
                facts.linkedChannelTitle = "@\(addressName)"
            } else {
                facts.linkedChannelTitle = linkedDiscussionPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
            }
        }
        if channel.linkedCommunityId != nil {
            facts.community = .linked(isLoaded: data.linkedCommunityData != nil)
        }
        if let cachedData = data.cachedData as? CachedChannelData {
            facts.hasCachedData = true
            facts.canChangeUsername = cachedData.flags.contains(.canChangeUsername)
            facts.preHistoryEnabled = cachedData.flags.contains(.preHistoryEnabled)
            switch cachedData.linkedDiscussionPeerId {
            case let .known(value):
                facts.linkedDiscussion = value == nil ? .none : .linked
            case .unknown:
                facts.linkedDiscussion = .unknown
            }
            facts.memberCount = cachedData.participantsSummary.memberCount.map(Int.init)
            facts.adminCount = cachedData.participantsSummary.adminCount.map(Int.init)
            facts.kickedCount = cachedData.participantsSummary.kickedCount.map(Int.init)
            if case let .known(settings) = cachedData.reactionSettings {
                facts.reactions = reactionsLabel(settings)
            }
        }
    default:
        break
    }
    return facts
}
