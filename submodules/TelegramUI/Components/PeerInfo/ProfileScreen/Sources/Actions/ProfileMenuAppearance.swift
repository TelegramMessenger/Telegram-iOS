import Foundation
import UIKit
import Display
import TelegramPresentationData
import ContextUI
import AppBundle
import ProfileModel

/// How a menu item looks: today's title, icon and text style for each kind (report I §2–§4).
struct ProfileMenuItemAppearance {
    enum Style {
        case action
        /// A non-tappable title (Clear Messages' confirmation).
        case title
        /// Small multi-line text with a link (the auto-delete info).
        case info
        /// Small multi-line markdown text that acts when tapped (a forum's topic exceptions, slice 5b).
        case smallAction
    }

    var text: String
    var icon: (PresentationTheme) -> UIImage?
    var iconPosition: ContextMenuActionItemIconPosition = .right
    var style: Style = .action
    /// The menu animates back to its source (in-place changes, as today's notification items) or vanishes (an item that
    /// opens something).
    var dismissesWithoutContent: Bool = true
    /// Today's message menus (`c?.dismiss(completion:)`): the menu animates back to its source, and the item acts once it
    /// has closed.
    var actsAfterDismissal: Bool = false
}

private func contextIcon(_ name: String, destructive: Bool = false) -> (PresentationTheme) -> UIImage? {
    return { theme in
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/\(name)"), color: destructive ? theme.contextMenu.destructiveColor : theme.contextMenu.primaryColor)
    }
}

private let noIcon: (PresentationTheme) -> UIImage? = { _ in nil }

/// A check group's item (a shown kind, a gift filter): the check when on, else an empty image, as today.
private func checkIcon(_ isChecked: Bool) -> (PresentationTheme) -> UIImage? {
    return { theme in
        if !isChecked {
            return UIImage()
        }
        return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor)
    }
}

private func bundleIcon(_ name: String) -> (PresentationTheme) -> UIImage? {
    return { theme in
        return generateTintedImage(image: UIImage(bundleImageName: name), color: theme.contextMenu.primaryColor)
    }
}

/// The auto-delete item's icon: the current interval drawn as text, or the timer (today's `performButtonAction`).
private func autoDeleteIcon(current: Int32?, strings: PresentationStrings) -> (PresentationTheme) -> UIImage? {
    return { theme in
        guard let current else {
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Timer"), color: theme.contextMenu.primaryColor)
        }
        let text = NSAttributedString(string: shortTimeIntervalString(strings: strings, value: current), font: Font.regular(14.0), textColor: theme.contextMenu.primaryColor)
        let bounds = text.boundingRect(with: CGSize(width: 100.0, height: 100.0), options: .usesLineFragmentOrigin, context: nil)
        return generateImage(bounds.size.integralFloor, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            UIGraphicsPushContext(context)
            text.draw(in: bounds)
            UIGraphicsPopContext()
        })
    }
}

func profileMenuItemAppearance(_ item: ProfileMenuItem, strings: PresentationStrings, peerName: String) -> ProfileMenuItemAppearance {
    switch item.kind {
    case .back:
        return ProfileMenuItemAppearance(text: strings.Common_Back, icon: contextIcon("Back"), iconPosition: .left)
    case .muteFor:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_MuteFor, icon: contextIcon("Mute2d"))
    case let .muteForInterval(value):
        return ProfileMenuItemAppearance(text: muteForIntervalString(strings: strings, value: value), icon: noIcon, dismissesWithoutContent: false)
    case .muteForCustom:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_MuteForCustom, icon: noIcon, dismissesWithoutContent: false)
    case .enableSound:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_EnableSound, icon: contextIcon("SoundOn"), dismissesWithoutContent: false)
    case .disableSound:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_DisableSound, icon: contextIcon("SoundOff"), dismissesWithoutContent: false)
    case .customizeNotifications:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_NotificationsCustomize, icon: contextIcon("Customize"))
    case .muteForever:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_MuteForever, icon: contextIcon("Muted", destructive: true), dismissesWithoutContent: false)
    case .changeWallpaper:
        return ProfileMenuItemAppearance(text: strings.UserInfo_ChangeWallpaper, icon: contextIcon("ApplyTheme"))
    case .shareBot:
        return ProfileMenuItemAppearance(text: strings.UserInfo_ShareBot, icon: contextIcon("Forward"))
    case .botPrivacy:
        return ProfileMenuItemAppearance(text: strings.UserInfo_BotPrivacy, icon: contextIcon("Info"))
    case .botSettings:
        return ProfileMenuItemAppearance(text: strings.UserInfo_BotSettings, icon: contextIcon("Bots"))
    case .botHelp:
        return ProfileMenuItemAppearance(text: strings.UserInfo_BotHelp, icon: contextIcon("Help"))
    case .deleteAgentProvider:
        return ProfileMenuItemAppearance(text: strings.Common_Delete, icon: contextIcon("Delete", destructive: true))
    case .startSecretChat:
        return ProfileMenuItemAppearance(text: strings.UserInfo_StartSecretChat, icon: contextIcon("Lock"))
    case .shareContact:
        return ProfileMenuItemAppearance(text: strings.Profile_ShareContactButton, icon: contextIcon("Forward"))
    case .sendGift:
        return ProfileMenuItemAppearance(text: strings.Profile_SendGift, icon: contextIcon("Gift"))
    case .sendMoney:
        return ProfileMenuItemAppearance(text: strings.Wallet_SendMoney, icon: contextIcon("Ton"))
    case .translate:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuTranslate, icon: contextIcon("Translate"))
    case .translateBio:
        // The rows' menus close before they act, as today's (`c?.dismiss { … }`, PeerInfoScreenOpenBio and the like).
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuTranslate, icon: contextIcon("Translate"), actsAfterDismissal: true)
    case let .autoDelete(current):
        return ProfileMenuItemAppearance(text: current == nil ? strings.PeerInfo_EnableAutoDelete : strings.PeerInfo_AdjustAutoDelete, icon: autoDeleteIcon(current: current, strings: strings))
    case let .autoDeleteInterval(value):
        return ProfileMenuItemAppearance(text: timeIntervalString(strings: strings, value: value), icon: noIcon, dismissesWithoutContent: false)
    case .autoDeleteOther:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_AutoDeleteSettingOther, icon: noIcon, dismissesWithoutContent: false)
    case .autoDeleteDisable:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_AutoDeleteDisable, icon: noIcon, dismissesWithoutContent: false)
    case .autoDeleteInfo:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_AutoDeleteInfo + "\n\n" + strings.AutoremoveSetup_AdditionalGlobalSettingsInfo, icon: noIcon, style: .info)
    case .disableSharing:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_DisableSharing, icon: contextIcon("ForwardDisable"), dismissesWithoutContent: false)
    case .enableSharing:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_EnableSharing, icon: contextIcon("ForwardEnable"), dismissesWithoutContent: false)
    case .report:
        // Today's Report item dismisses its menu the default way (`c?.dismiss()`).
        return ProfileMenuItemAppearance(text: strings.ReportPeer_Report, icon: contextIcon("Report"), dismissesWithoutContent: false)
    case .reportProfilePhoto:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ReportProfilePhoto, icon: contextIcon("Report"))
    // My Profile's rows (slice 7b): Edit first (today's Edit icon), each acting once the menu is gone.
    case .editPhone:
        return ProfileMenuItemAppearance(text: strings.MyProfile_PhoneActionEdit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .editUsername:
        return ProfileMenuItemAppearance(text: strings.MyProfile_UsernameActionEdit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .editBirthday:
        return ProfileMenuItemAppearance(text: strings.MyProfile_BirthdayActionEdit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .editBio:
        return ProfileMenuItemAppearance(text: strings.MyProfile_BioActionEdit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .editBusinessHours:
        return ProfileMenuItemAppearance(text: strings.MyProfile_HoursActionEdit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .removeBusinessHours:
        return ProfileMenuItemAppearance(text: strings.MyProfile_HoursActionRemove, icon: contextIcon("Delete", destructive: true))
    case .removeBusinessHoursTitle:
        return ProfileMenuItemAppearance(text: strings.MyProfile_HoursRemoveConfirmation_Title, icon: noIcon, style: .info)
    case .confirmRemoveBusinessHours:
        return ProfileMenuItemAppearance(text: strings.MyProfile_HoursRemoveConfirmation_Action, icon: noIcon, actsAfterDismissal: true)
    case .editBusinessLocation:
        return ProfileMenuItemAppearance(text: strings.MyProfile_LocationActionEdit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .removeBusinessLocation:
        return ProfileMenuItemAppearance(text: strings.MyProfile_LocationActionRemove, icon: contextIcon("Delete", destructive: true))
    case .removeBusinessLocationTitle:
        return ProfileMenuItemAppearance(text: strings.MyProfile_LocationRemoveConfirmation_Title, icon: noIcon, style: .info)
    case .confirmRemoveBusinessLocation:
        return ProfileMenuItemAppearance(text: strings.MyProfile_LocationRemoveConfirmation_Action, icon: noIcon, actsAfterDismissal: true)
    case .reportProfileVideo:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ReportProfileVideo, icon: contextIcon("Report"))
    case .clearMessages:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ClearMessages, icon: contextIcon("ClearMessages"))
    case .clearConfirmationTitle:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ClearConfirmationUser(peerName).string, icon: noIcon, style: .title)
    case .unmute:
        // Today's `f(.default)`, as Mute Forever's (review M3).
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ButtonUnmute, icon: contextIcon("Unmute"), dismissesWithoutContent: false)
    case let .topicNotificationExceptions(count):
        return ProfileMenuItemAppearance(text: strings.PeerInfo_TopicNotificationExceptions(Int32(count)), icon: noIcon, style: .smallAction)
    case .clearGroupConfirmationTitle:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ClearConfirmationGroup(peerName).string, icon: noIcon, style: .title)
    // A group's More menu (slice 5b, `PeerInfoScreenPerformButtonAction.swift:934-1135`).
    case .boostGroup:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Group_Boost, icon: contextIcon("Boost"))
    case .boostChannel:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Channel_Boost, icon: contextIcon("Boost"))
    case .leaveChannel:
        // Today's broadcast Leave is destructive (PBA:1099-1111).
        return ProfileMenuItemAppearance(text: strings.Channel_LeaveChannel, icon: contextIcon("Logout", destructive: true))
    case .viewDiscussion:
        // Today's (PBA:464-480): the message bubble icon.
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ViewDiscussion, icon: contextIcon("MessageBubble"))
    case .searchInChat:
        // Today's folded Search (PBA:455-462).
        return ProfileMenuItemAppearance(text: strings.ChatSearch_SearchPlaceholder, icon: contextIcon("Search"))
    case .channelAutoDeleteInfo:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ChannelAutoDeleteInfo + "\n\n" + strings.AutoremoveSetup_AdditionalGlobalSettingsInfo, icon: noIcon, style: .info)
    case .archivedStories:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Channel_ArchivedStories, icon: contextIcon("Archive"))
    case .statistics:
        return ProfileMenuItemAppearance(text: strings.ChannelInfo_Stats, icon: contextIcon("Statistics"))
    case .leaveGroup:
        // A supergroup's is drawn in the primary colour, a legacy group's as destructive (today's).
        return ProfileMenuItemAppearance(text: strings.Group_LeaveGroup, icon: contextIcon("Logout", destructive: item.isDestructive))
    case .deleteGroup:
        return ProfileMenuItemAppearance(text: strings.Group_DeleteGroup, icon: contextIcon("Clear", destructive: true))
    // A member's menu (slice 5b, `PeerInfoScreenOpenMember.swift`): each closes the menu, then acts.
    case .memberSendMessage:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionSend, icon: contextIcon("MessageBubble"), actsAfterDismissal: true)
    case .memberEditAdminRank:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionEditAdminRank, icon: contextIcon("Tag"), actsAfterDismissal: true)
    case .memberEditRank:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionEditRank, icon: contextIcon("Tag"), actsAfterDismissal: true)
    case .memberAddRank:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionAddRank, icon: contextIcon("Tag"), actsAfterDismissal: true)
    case .memberPromote:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionPromote, icon: contextIcon("Promote"), actsAfterDismissal: true)
    case .memberEditAdmin:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionEditAdmin, icon: contextIcon("Promote"), actsAfterDismissal: true)
    case .memberRestrict:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionRestrict, icon: contextIcon("Restrict"), actsAfterDismissal: true)
    case .memberRemove:
        return ProfileMenuItemAppearance(text: strings.GroupInfo_ActionRemove, icon: contextIcon("Delete", destructive: true), actsAfterDismissal: true)
    case .deleteForEveryone:
        return ProfileMenuItemAppearance(text: strings.Conversation_DeleteMessagesFor(peerName).string, icon: noIcon)
    case .deleteForMe:
        return ProfileMenuItemAppearance(text: strings.Conversation_DeleteMessagesForMe, icon: noIcon)
    case .block:
        return ProfileMenuItemAppearance(text: strings.Conversation_BlockUser, icon: contextIcon("Restrict", destructive: item.isDestructive))
    // The rows' menus (phone, username, birthday, bio, note) close before they act, as today's (`c?.dismiss { … }` in
    // PeerInfoScreenOpenPhone, …Username, …Birthday, …Bio and …Note): a copy toasts once the row is back in place.
    case .telegramCall:
        return ProfileMenuItemAppearance(text: strings.UserInfo_TelegramCall, icon: contextIcon("Call"), actsAfterDismissal: true)
    case .telegramVideoCall:
        return ProfileMenuItemAppearance(text: strings.UserInfo_TelegramVideoCall, icon: contextIcon("VideoCall"), actsAfterDismissal: true)
    case .phoneCall:
        return ProfileMenuItemAppearance(text: strings.UserInfo_PhoneCall, icon: contextIcon("PhoneCall"), actsAfterDismissal: true)
    case .copyPhone:
        return ProfileMenuItemAppearance(text: strings.MyProfile_PhoneActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .copyUsername:
        return ProfileMenuItemAppearance(text: strings.MyProfile_UsernameActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .copyBirthday:
        return ProfileMenuItemAppearance(text: strings.MyProfile_BirthdayActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .copyBio:
        return ProfileMenuItemAppearance(text: strings.MyProfile_BioActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .copyDescription:
        // Today's group or channel description (`PeerInfoScreenOpenBio.swift`).
        return ProfileMenuItemAppearance(text: strings.ChannelProfile_AboutActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .copyGroupLink:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .copyNote:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_NoteActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .editNote:
        // Today's Edit enters edit mode after the menu closes (`PeerInfoScreenOpenNote.swift:43-61`).
        return ProfileMenuItemAppearance(text: strings.PeerInfo_NoteActionEdit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .editSupportInfo:
        return ProfileMenuItemAppearance(text: strings.Support_Info_EditTitle, icon: contextIcon("Edit"))
    case .editSupportInfoRow:
        return ProfileMenuItemAppearance(text: strings.Common_Edit, icon: contextIcon("Edit"), actsAfterDismissal: true)
    case .copySupportInfo:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    // Business hours and location (`PeerInfoScreenBusinessActions`): each closes its menu before it acts.
    case .copyBusinessHours:
        return ProfileMenuItemAppearance(text: strings.MyProfile_HoursActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .openLocationInMaps:
        return ProfileMenuItemAppearance(text: strings.MyProfile_LocationActionOpen, icon: bundleIcon("Media Editor/LocationSmall"), actsAfterDismissal: true)
    case .copyLocation:
        return ProfileMenuItemAppearance(text: strings.MyProfile_LocationActionCopy, icon: contextIcon("Copy"), actsAfterDismissal: true)
    case .viewInChat:
        return ProfileMenuItemAppearance(text: strings.SharedMedia_ViewInChat, icon: contextIcon("GoToMessage"), actsAfterDismissal: true)
    case .copyLink:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuCopyLink, icon: contextIcon("Copy"), dismissesWithoutContent: false)
    case .forward:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuForward, icon: contextIcon("Forward"), actsAfterDismissal: true)
    case .delete:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuDelete, icon: contextIcon("Delete", destructive: true))
    case let .deleteMessagesFor(name):
        return ProfileMenuItemAppearance(text: strings.Conversation_DeleteMessagesFor(name).string, icon: noIcon, actsAfterDismissal: true)
    case .deleteMessagesForEveryone:
        return ProfileMenuItemAppearance(text: strings.Conversation_DeleteMessagesForEveryone, icon: noIcon, actsAfterDismissal: true)
    case .deleteMessagesForMe:
        return ProfileMenuItemAppearance(text: strings.Conversation_DeleteMessagesForMe, icon: noIcon, actsAfterDismissal: true)
    case let .select(inPreview):
        if inPreview {
            // Today's grid preview: the icon in the action sheet's text colour; the item acts, then the menu closes.
            return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuSelect, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Select"), color: theme.actionSheet.primaryTextColor)
            }, dismissesWithoutContent: false)
        } else {
            return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuSelect, icon: contextIcon("Select"), actsAfterDismissal: true)
        }
    case .zoomIn:
        return ProfileMenuItemAppearance(text: strings.SharedMedia_ZoomIn, icon: contextIcon("ZoomIn"))
    case .zoomOut:
        return ProfileMenuItemAppearance(text: strings.SharedMedia_ZoomOut, icon: contextIcon("ZoomOut"))
    case .showCalendar:
        return ProfileMenuItemAppearance(text: strings.SharedMedia_ShowCalendar, icon: contextIcon("Calendar"), dismissesWithoutContent: false)
    case .showPhotos:
        return ProfileMenuItemAppearance(text: strings.SharedMedia_ShowPhotos, icon: checkIcon(item.isChecked), dismissesWithoutContent: false)
    case .showVideos:
        return ProfileMenuItemAppearance(text: strings.SharedMedia_ShowVideos, icon: checkIcon(item.isChecked), dismissesWithoutContent: false)
    case .viewDayInChat:
        // A calendar day's preview: the menu vanishes and the chat opens at once, as today.
        return ProfileMenuItemAppearance(text: strings.SharedMedia_ViewInChat, icon: contextIcon("GoToMessage"))
    case .addGiftCollection:
        // Today's (PGM:57-122): each dismisses the default way.
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Gifts_AddCollection, icon: bundleIcon("Peer Info/Gifts/AddCollection"), dismissesWithoutContent: false)
    case .addGiftsToCollection:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Gifts_AddGifts, icon: bundleIcon("Peer Info/Gifts/AddGift"), dismissesWithoutContent: false)
    case .reorderGifts:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Gifts_Reorder, icon: contextIcon("ReorderItems"), dismissesWithoutContent: false)
    case .deleteGiftCollection:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Gifts_DeleteCollection, icon: contextIcon("Delete", destructive: true), dismissesWithoutContent: false)
    case .shareGiftCollection:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Gifts_ShareCollection, icon: contextIcon("Forward"), dismissesWithoutContent: false)
    case .sortGiftsByValue:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Gifts_SortByValue, icon: bundleIcon("Peer Info/SortValue"), dismissesWithoutContent: false)
    case .sortGiftsByDate:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_Gifts_SortByDate, icon: bundleIcon("Peer Info/SortDate"), dismissesWithoutContent: false)
    case let .giftFilter(filter):
        let text: String
        switch filter {
        case .unlimited:
            text = strings.PeerInfo_Gifts_Unlimited
        case .limited:
            text = strings.PeerInfo_Gifts_Limited
        case .upgradable:
            text = strings.PeerInfo_Gifts_Upgradable
        case .unique:
            text = strings.PeerInfo_Gifts_Unique
        case .displayed:
            text = strings.PeerInfo_Gifts_Displayed
        case .hidden:
            text = strings.PeerInfo_Gifts_Hidden
        }
        return ProfileMenuItemAppearance(text: text, icon: checkIcon(item.isChecked))
    case .joinSimilarChannel:
        // Today's (PIS:1414): the Add icon in the action sheet's text colour.
        return ProfileMenuItemAppearance(text: strings.Chat_SimilarChannels_Join, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.actionSheet.primaryTextColor)
        })
    case .openPreviewedChat:
        // Today's Groups in Common preview: the icon in the action sheet's text colour; the menu vanishes.
        return ProfileMenuItemAppearance(text: strings.Conversation_LinkDialogOpen, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ImageEnlarge"), color: theme.actionSheet.primaryTextColor)
        })
    case .addBotPreview:
        return ProfileMenuItemAppearance(text: strings.BotPreviews_MenuAddPreview, icon: contextIcon("Add"), actsAfterDismissal: true)
    case .reorderItems:
        return ProfileMenuItemAppearance(text: strings.BotPreviews_MenuReorder, icon: contextIcon("ReorderItems"), actsAfterDismissal: true)
    case .selectItems:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuSelect, icon: contextIcon("Select"), actsAfterDismissal: true)
    case let .deleteBotPreviewLanguage(name):
        return ProfileMenuItemAppearance(text: strings.BotPreviews_MenuDeleteLanguage(name).string, icon: contextIcon("Delete", destructive: true), actsAfterDismissal: true)
    case .addStories:
        // Today's (PMG:147-149): the story list's Add icon.
        return ProfileMenuItemAppearance(text: strings.PeerInfo_MenuAddStories, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat List/AddStoryIcon"), color: theme.contextMenu.primaryColor)
        }, actsAfterDismissal: true)
    case .shareStoryAlbum:
        return ProfileMenuItemAppearance(text: strings.Conversation_ContextMenuShare, icon: contextIcon("Forward"), actsAfterDismissal: true)
    case .deleteStoryAlbum:
        return ProfileMenuItemAppearance(text: strings.Stories_MenuDeleteAlbum, icon: contextIcon("Delete", destructive: true), actsAfterDismissal: true)
    // The bot's profile page's ⋯: the header's buttons the page hides, under their titles there.
    case .message:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ButtonMessage, icon: contextIcon("MessageBubble"), actsAfterDismissal: true)
    case .mute:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ButtonMute, icon: contextIcon("Muted"))
    case .stopBot:
        return ProfileMenuItemAppearance(text: strings.PeerInfo_ButtonStop, icon: contextIcon("Restrict", destructive: item.isDestructive), actsAfterDismissal: true)
    case .addToGroup:
        return ProfileMenuItemAppearance(text: strings.Bot_AddToChat, icon: contextIcon("AddUser"), actsAfterDismissal: true)
    }
}
