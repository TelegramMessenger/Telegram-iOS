import Foundation
import UIKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import AppBundle
import TextFormat
import Markdown
import TelegramStringFormatting
import PeerInfoData
import ProfileModel

/// What the page needs to draw a bot's section rows and comments (slice 4a), resolved per layout.
struct ProfileBotRowsContext {
    var context: AccountContext
    var theme: PresentationTheme
    var strings: PresentationStrings
    var colors: ProfileInfoCardView.Colors
    var fontSize: CGFloat
    /// The comments' colour: the theme's free text, or the card's label over a coloured page.
    var commentColor: UIColor
    var commentFontSize: CGFloat
    var botName: String
    /// The balances' values (`botBalanceText`), when the bot has revenue the account sees.
    var tonBalance: NSAttributedString? = nil
    var starsBalance: NSAttributedString? = nil
    /// A group's or channel's Balance value: TON then Stars, as today's one label (`peerBalanceText`, slice 5a).
    var peerBalance: NSAttributedString? = nil
    /// A group's short list (slice 5a): its members by id, the group, and what their rows are drawn with.
    var members: [EnginePeer.Id: PeerInfoMember] = [:]
    var enclosingPeer: EnginePeer? = nil
    var presentationData: PresentationData? = nil
    var isColored: Bool = false
    /// A member's stories from their row's avatar (slice 5b).
    var openMemberStories: ((EnginePeer.Id, UIView) -> Void)? = nil
}

extension ProfileScreenComponent {
    /// A bot's own section row as a card row (today's items, `PeerInfoProfileItems.swift:365-627`), with its tap and menu
    /// (`profileSectionRowInteraction`); nil for the info and action rows, mapped by the page. `contents` keeps each
    /// custom row's content object across layouts (rows compare it by identity); `onToggle` flips a permission.
    static func botSectionRow(_ row: ProfileSectionRow, rowsContext c: ProfileBotRowsContext, contents: inout [String: ProfileInfoRowCustomContent], onToggle: @escaping (ProfileBotPermissionKind, Bool) -> Void) -> (row: ProfileInfoCardView.Row, interaction: ProfileRowInteraction)? {
        guard let interaction = profileSectionRowInteraction(row) else {
            return nil
        }
        let strings = c.strings
        switch row {
        case .info, .action:
            return nil
        case .botSettings:
            let title = strings.Bot_Settings
            return (ProfileScreenComponent.disclosureRow(id: "botSettings", icon: PresentationResourcesSettings.settings, title: title, value: .none, rowsContext: c, contents: &contents), interaction)
        case .balanceTon:
            let title = strings.PeerInfo_BotBalance_Ton
            return (ProfileScreenComponent.disclosureRow(id: "balanceTon", icon: PresentationResourcesSettings.ton, title: title, value: c.tonBalance.flatMap { .attributed($0) } ?? .none, rowsContext: c, contents: &contents), interaction)
        case .balanceStars:
            let title = strings.PeerInfo_BotBalance_Stars
            return (ProfileScreenComponent.disclosureRow(id: "balanceStars", icon: PresentationResourcesSettings.stars, title: title, value: c.starsBalance.flatMap { .attributed($0) } ?? .none, rowsContext: c, contents: &contents), interaction)
        case .addToGroup:
            let title = strings.Bot_AddToChat
            return (ProfileInfoCardView.Row(id: "addToGroup", label: "", value: NSAttributedString(string: title, font: Font.regular(c.fontSize), textColor: ProfileInfoCardView.textSentinels.accentAction), isAction: true, hasTap: true, accessibilityLabel: title), interaction)
        case .inviteToBot:
            let title = strings.PeerInfo_InviteToBot
            let icon = generateTintedImage(image: UIImage(bundleImageName: "Contact List/AddMemberIcon"), color: .white)
            return (ProfileInfoCardView.Row(id: "inviteToBot", label: "", value: NSAttributedString(string: title, font: Font.regular(c.fontSize), textColor: ProfileInfoCardView.textSentinels.accentAction), icon: icon.flatMap { .leadingWide($0) }, iconTint: .accent, isAction: true, hasTap: true, accessibilityLabel: title, separatorInset: ProfileInfoRowView.wideIconTextX), interaction)
        case .agentAddProvider:
            let title = strings.Agent_AddAnotherProvider
            let icon = generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Text/InputAIIcon"), color: .white)
            return (ProfileInfoCardView.Row(id: "agentAddProvider", label: "", value: NSAttributedString(string: title, font: Font.regular(c.fontSize), textColor: ProfileInfoCardView.textSentinels.accentAction), icon: icon.flatMap { .leadingWide($0) }, iconTint: .accent, isAction: true, hasTap: true, accessibilityLabel: title, separatorInset: ProfileInfoRowView.wideIconTextX), interaction)
        case let .agentProvider(provider):
            let id = "agent_\(provider.providerId)"
            let content = (contents[id] as? ProfileAgentProviderRowContent) ?? ProfileAgentProviderRowContent()
            contents[id] = content
            content.context = c.context
            content.theme = c.theme
            content.state = ProfileAgentProviderRowContent.State(
                providerId: provider.providerId,
                title: provider.title,
                vendor: provider.vendor,
                iconFileId: provider.iconFileId,
                isActive: provider.isActive,
                fontSize: c.fontSize,
                titleColor: c.colors.value,
                vendorColor: c.colors.label,
                check: provider.isActive ? PresentationResourcesItemList.checkIconImage(c.theme).flatMap { generateTintedImage(image: $0, color: .white) } : nil,
                checkColor: c.colors.accentAction
            )
            // Today's separators under the providers start at their text.
            return (ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: interaction.tap != .none, hasMenu: !interaction.menu.isEmpty, accessibilityLabel: provider.title, accessibilityMoreLabel: strings.Common_More, custom: content, separatorInset: ProfileInfoRowView.wideIconTextX), interaction)
        case let .permission(kind, isOn):
            let id = "permission_\(kind)"
            let content = (contents[id] as? ProfileSwitchRowContent) ?? ProfileSwitchRowContent()
            contents[id] = content
            let title: String
            let icon: UIImage?
            switch kind {
            case .emojiStatus:
                title = strings.PeerInfo_Permissions_EmojiStatus
                icon = PresentationResourcesSettings.emojiStatus
            case .location:
                title = strings.PeerInfo_Permissions_Geolocation
                icon = PresentationResourcesSettings.location
            case .camera:
                title = strings.PeerInfo_Permissions_Camera
                icon = PresentationResourcesSettings.camera
            case .microphone:
                title = strings.PeerInfo_Permissions_Microphone
                icon = PresentationResourcesSettings.microphone
            }
            content.state = ProfileSwitchRowContent.State(icon: icon, title: title, isOn: isOn, titleColor: c.colors.value, frameColor: c.theme.list.itemSwitchColors.frameColor, contentColor: c.theme.list.itemSwitchColors.contentColor, accessibilityOn: strings.VoiceOver_Common_On, accessibilityOff: strings.VoiceOver_Common_Off, accessibilityHint: strings.VoiceOver_Common_SwitchHint)
            content.onToggle = { value in
                onToggle(kind, value)
            }
            return (ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: false, hasMenu: false, accessibilityLabel: title, custom: content), interaction)
        case let .affiliate(permille):
            let title = strings.PeerInfo_ItemAffiliateProgram_Title
            return (ProfileScreenComponent.disclosureRow(id: "affiliate", icon: PresentationResourcesSettings.affiliateProgram, title: title, value: .badge("\(formatPermille(permille))%"), hasMenu: !interaction.menu.isEmpty, accessibilityMoreLabel: strings.Common_More, rowsContext: c, contents: &contents), interaction)
        case .peerBalance:
            // Today's group or channel Balance (`PeerInfoProfileItems.swift:816-853`).
            let title = strings.PeerInfo_Bot_Balance
            return (ProfileScreenComponent.disclosureRow(id: "peerBalance", icon: PresentationResourcesSettings.balance, title: title, value: c.peerBalance.flatMap { .attributed($0) } ?? .none, rowsContext: c, contents: &contents), interaction)
        case let .channelAdmins(count):
            // A channel's (slice 6a, `PeerInfoProfileItems.swift:783-804`): today's icons and labels.
            return (ProfileScreenComponent.disclosureRow(id: "channelAdmins", icon: PresentationResourcesSettings.admins, title: strings.GroupInfo_Administrators, value: .text(count.map { ProfileScreenComponent.formattedCount($0, rowsContext: c) } ?? ""), rowsContext: c, contents: &contents), interaction)
        case let .channelSubscribers(count):
            return (ProfileScreenComponent.disclosureRow(id: "channelSubscribers", icon: PresentationResourcesSettings.subscribers, title: strings.Channel_Info_Subscribers, value: .text(count.map { ProfileScreenComponent.formattedCount($0, rowsContext: c) } ?? ""), rowsContext: c, contents: &contents), interaction)
        case let .memberRequests(count):
            return (ProfileScreenComponent.disclosureRow(id: "memberRequests", icon: PresentationResourcesSettings.groupRequests, title: strings.GroupInfo_MemberRequests, value: .roundBadge(ProfileScreenComponent.formattedCount(count, rowsContext: c), c.theme.list.itemAccentColor), rowsContext: c, contents: &contents), interaction)
        case .channelSettings:
            return (ProfileScreenComponent.disclosureRow(id: "channelSettings", icon: PresentationResourcesSettings.settings, title: strings.Channel_Info_Settings, value: .none, rowsContext: c, contents: &contents), interaction)
        case .directMessagesCard:
            // The screen draws the direct messages card itself (slice 6d, `directMessagesCardRow`).
            return nil
        case .groupSettings:
            let title = strings.Group_Info_Settings
            return (ProfileScreenComponent.disclosureRow(id: "groupSettings", icon: PresentationResourcesSettings.settings, title: title, value: .none, rowsContext: c, contents: &contents), interaction)
        case .addMembers:
            // Today's accent row with the add-person icon (`PeerInfoProfileItems.swift:931-935`).
            let title = strings.GroupInfo_AddParticipant
            let icon = generateTintedImage(image: UIImage(bundleImageName: "Contact List/AddMemberIcon"), color: .white)
            return (ProfileInfoCardView.Row(id: "addMembers", label: "", value: NSAttributedString(string: title, font: Font.regular(c.fontSize), textColor: ProfileInfoCardView.textSentinels.accentAction), icon: icon.flatMap { .leadingWide($0) }, iconTint: .accent, isAction: true, hasTap: interaction.tap != .none, accessibilityLabel: title, separatorInset: ProfileInfoRowView.wideIconTextX), interaction)
        case let .member(peerId):
            let id = "member_\(peerId)"
            guard let member = c.members[EnginePeer.Id(peerId)], let enclosingPeer = c.enclosingPeer, let presentationData = c.presentationData else {
                return nil
            }
            let content = (contents[id] as? ProfileMemberRowContent) ?? ProfileMemberRowContent()
            contents[id] = content
            let openMemberStories = c.openMemberStories
            content.state = ProfileMemberRowContent.State(context: c.context, presentationData: presentationData, enclosingPeer: enclosingPeer, member: member, colors: c.colors, isColored: c.isColored, openStories: { sourceView in
                openMemberStories?(member.id, sourceView)
            })
            // Its tap and menu read the member (slice 5b).
            let memberInteraction = profileMemberRowInteraction(profileMemberMenuInput(member: member, enclosingPeer: enclosingPeer, accountPeerId: c.context.account.peerId))
            // Today's separators under a member start after the avatar (16 + 49).
            return (ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: memberInteraction.tap != .none, hasMenu: !memberInteraction.menu.isEmpty, accessibilityLabel: content.accessibilityText, accessibilityMoreLabel: strings.Common_More, custom: content, separatorInset: 65.0), memberInteraction)
        }
    }

    /// A count as today's labels format it (`presentationStringsFormattedNumber` with the grouping separator).
    static func formattedCount(_ value: Int, rowsContext c: ProfileBotRowsContext) -> String {
        return presentationStringsFormattedNumber(Int32(clamping: value), c.presentationData?.dateTimeFormat.groupingSeparator ?? " ")
    }

    /// Today's group or channel Balance value (`PeerInfoProfileItems.swift:816-848`): the current TON balance after a TON
    /// mark when there is TON revenue, then the current Stars balance after a Stars mark when there is Stars revenue, as one
    /// label.
    static func peerBalanceText(ton: (current: Int64, overall: Int64)?, stars: (current: StarsAmount, overall: StarsAmount)?, fontSize: CGFloat, color: UIColor, dateTimeFormat: PresentationDateTimeFormat) -> NSAttributedString? {
        let texts = ProfileScreenComponent.botBalanceText(
            ton: ton.flatMap { $0.overall > 0 ? $0.current : nil },
            stars: stars.flatMap { $0.overall > StarsAmount.zero ? $0.current : nil },
            fontSize: fontSize,
            color: color,
            dateTimeFormat: dateTimeFormat
        )
        let result = NSMutableAttributedString()
        if let ton = texts.ton {
            result.append(ton)
        }
        if let stars = texts.stars {
            if result.length > 0 {
                result.append(NSAttributedString(string: " ", font: Font.regular(fontSize), textColor: color))
            }
            result.append(stars)
        }
        return result.length > 0 ? result : nil
    }

    /// A disclosure row (`ProfileDisclosureRowContent`) keyed by `id` in `contents`: tappable, with an optional context menu.
    static func disclosureRow(id: String, icon: UIImage?, title: String, value: ProfileDisclosureRowContent.Value, titleIcon: UIImage? = nil, titleBadge: ProfileDisclosureRowContent.TitleBadge? = nil, valueAccessibilityText: String? = nil, hasArrow: Bool = true, hasMenu: Bool = false, accessibilityMoreLabel: String = "", rowsContext c: ProfileBotRowsContext, contents: inout [String: ProfileInfoRowCustomContent]) -> ProfileInfoCardView.Row {
        let content = (contents[id] as? ProfileDisclosureRowContent) ?? ProfileDisclosureRowContent()
        contents[id] = content
        content.context = c.context
        content.theme = c.theme
        content.state = ProfileDisclosureRowContent.State(
            icon: icon,
            title: title,
            value: value,
            fontSize: c.fontSize,
            titleColor: c.colors.value,
            valueColor: c.colors.label,
            badgeColor: c.theme.list.itemCheckColors.fillColor,
            badgeTextColor: c.theme.list.itemCheckColors.foregroundColor,
            arrow: hasArrow ? PresentationResourcesItemList.disclosureArrowImage(c.theme) : nil,
            titleIcon: titleIcon,
            titleBadge: titleBadge,
            valueAccessibilityText: valueAccessibilityText
        )
        return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: true, hasMenu: hasMenu, accessibilityLabel: title, accessibilityMoreLabel: accessibilityMoreLabel, custom: content)
    }

    /// Today's balance values (`PeerInfoProfileItems.swift:509-535`): the current TON balance after a TON mark, the
    /// current Stars balance (its fraction smaller) after a Stars mark; the marks are custom emoji 1.5 pt up, the text in
    /// the list font and the secondary colour.
    static func botBalanceText(ton nanoTon: Int64?, stars: StarsAmount?, fontSize: CGFloat, color: UIColor, dateTimeFormat: PresentationDateTimeFormat) -> (ton: NSAttributedString?, stars: NSAttributedString?) {
        var tonText: NSAttributedString?
        if let nanoTon {
            let string = "*\(formatTonAmountText(nanoTon, dateTimeFormat: dateTimeFormat))"
            let attributed = NSMutableAttributedString(string: string, font: Font.regular(fontSize), textColor: color)
            if let range = attributed.string.range(of: "*") {
                attributed.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .ton(tinted: false)), range: NSRange(range, in: attributed.string))
                attributed.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributed.string))
            }
            tonText = attributed
        }
        var starsText: NSAttributedString?
        if let stars {
            let formatted = formatStarsAmountText(stars, dateTimeFormat: dateTimeFormat)
            let labelFont = Font.regular(fontSize)
            let smallFont = Font.regular(floor(fontSize / 17.0 * 13.0))
            let attributed = tonAmountAttributedString(formatted, integralFont: labelFont, fractionalFont: smallFont, color: color, decimalSeparator: dateTimeFormat.decimalSeparator).mutableCopy() as! NSMutableAttributedString
            attributed.insert(NSAttributedString(string: "*", font: labelFont, textColor: color), at: 0)
            if let range = attributed.string.range(of: "*") {
                attributed.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: attributed.string))
                attributed.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributed.string))
            }
            starsText = attributed
        }
        return (tonText, starsText)
    }

    /// A section's comment, as today's `PeerInfoScreenCommentItem` draws it: 13 pt, the theme's free text colour, its
    /// markdown links in the accent colour (`TelegramTextAttributes.URL`); the managed bot's icon before it. nil for the
    /// verification, drawn by its own view.
    static func botComment(_ footer: ProfileSectionFooter, rowsContext c: ProfileBotRowsContext) -> ProfileSectionStackView.Footer? {
        let strings = c.strings
        let text: String
        var icon: UIImage?
        switch footer {
        case .verification:
            return nil
        case .appFooter:
            text = strings.PeerInfo_AppFooter
        case .appFooterAdmin:
            text = strings.PeerInfo_AppFooterAdmin
        case .agentAddKeyInfo:
            text = strings.Agent_AddKeyInfo
        case .agentProvidersInfo:
            text = strings.Agent_ProvidersInfo
        case let .affiliate(permille):
            text = strings.PeerInfo_ItemAffiliateProgram_Footer(c.botName, formatPermille(permille)).string
        case .addToGroupInfo:
            text = strings.Bot_AddToChatInfo
        case let .managedBy(name):
            text = strings.PeerInfo_ManagedBotFooter(name).string
            icon = UIImage(bundleImageName: "Peer Info/ManagedBotInlineTextIcon").flatMap { generateTintedImage(image: $0, color: .white) }
        case .privateShareLinkInfo:
            text = strings.PeerInfo_PrivateShareLinkInfo
        }
        return ProfileScreenComponent.botCommentText(text, icon: icon, rowsContext: c)
    }

    /// A comment's text as today's `PeerInfoScreenCommentItem` parses it: markdown, bold in the regular font, links in
    /// the accent colour (`TelegramTextAttributes.URL`).
    static func botCommentText(_ text: String, icon: UIImage? = nil, rowsContext c: ProfileBotRowsContext) -> ProfileSectionStackView.Footer {
        let font = Font.regular(c.commentFontSize)
        let attributed = parseMarkdownIntoAttributedString(text, attributes: MarkdownAttributes(
            body: MarkdownAttributeSet(font: font, textColor: c.commentColor),
            bold: MarkdownAttributeSet(font: font, textColor: c.commentColor),
            link: MarkdownAttributeSet(font: font, textColor: c.colors.accentAction),
            linkAttribute: { contents in
                return (TelegramTextAttributes.URL, contents)
            }
        ))
        return .comment(attributed, icon: icon)
    }

    /// A comment's link: the web app's terms open as today's (`applicationBindings.openUrl`), the managed-by footer's
    /// name the managing bot; the other comments' links do nothing, as today's.
    static func botCommentLinkAction(_ footer: ProfileSectionFooter, url: String) -> ProfileAction? {
        switch footer {
        case .appFooter, .appFooterAdmin:
            return .openAppFooterLink(url)
        case .managedBy:
            return .openManagingBot
        case .verification, .agentAddKeyInfo, .agentProvidersInfo, .affiliate, .addToGroupInfo, .privateShareLinkInfo:
            return nil
        }
    }
}
