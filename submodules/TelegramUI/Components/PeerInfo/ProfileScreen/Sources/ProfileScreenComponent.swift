import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import ViewControllerComponent
import TelegramCore
import TelegramPresentationData
import AccountContext
import TelegramUIPreferences
import TranslateUI
import ContextUI
import TextFormat
import TelegramStringFormatting
import PeerInfoCommon
import EncryptionKeyVisualization
import PeerInfoData
import PeerInfoPaneNode
import PeerInfoPanes
import WallpaperBackgroundNode
import AsyncDisplayKit
import NavigationExpansionTransition
import EdgeEffect
import GlassBackgroundComponent
import ProfileModel
import CoreList
import PeerNameColorItem
import BoostLevelIconComponent
import ProfileMotion
import ProfileMusicAnalysis
import PeerInfoAvatarListNode
import PeerAvatarGalleryUI
import PhoneNumberFormat
import LensTransition

/// The club's night as the page's card colours read it: a box, so the stored colour sampler reads the latest value without
/// a capture list.
final class ProfileClubNightBox {
    var value: CGFloat = 0.0
}

/// The profile page: one scroll view holding the header, the info card and today's tabs (spec §4.1-4.4). Data flows
/// down from `ProfileScreen`; the snapshot is derived on every update.
final class ProfileScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let peerId: EnginePeer.Id
    let isOpenedFromChat: Bool
    let data: PeerInfoScreenData?
    let presentationData: PresentationData
    /// `data.forceIsContact` as a value: the screen sets it on the same data object, which the page compares by identity.
    let isContactForced: Bool
    /// Opened from a reaction: whether the account can remove it (the screen's subscription).
    let reaction: ProfileReactionState?
    /// Opened from Recent Calls: the calls card's entries.
    let callEntries: [ProfileCallEntry]
    /// The rows' menus' other inputs, resolved by the screen.
    let accountIsFromUS: Bool
    let translationSettings: TranslationSettings
    /// The screen's initial data's story list and its first state (the async opening): the page adopts them, so the ring is
    /// on the first frame. nil for a peer without a story list (anything but users and channels).
    let storyListContext: PeerExpiringStoryListContext?
    let storyState: PeerExpiringStoryListContext.State?

    init(context: AccountContext, peerId: EnginePeer.Id, isOpenedFromChat: Bool, data: PeerInfoScreenData?, presentationData: PresentationData, isContactForced: Bool, reaction: ProfileReactionState?, callEntries: [ProfileCallEntry], accountIsFromUS: Bool, translationSettings: TranslationSettings, storyListContext: PeerExpiringStoryListContext?, storyState: PeerExpiringStoryListContext.State?) {
        self.context = context
        self.peerId = peerId
        self.isOpenedFromChat = isOpenedFromChat
        self.data = data
        self.presentationData = presentationData
        self.isContactForced = isContactForced
        self.reaction = reaction
        self.callEntries = callEntries
        self.accountIsFromUS = accountIsFromUS
        self.translationSettings = translationSettings
        self.storyListContext = storyListContext
        self.storyState = storyState
    }

    static func ==(lhs: ProfileScreenComponent, rhs: ProfileScreenComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.peerId != rhs.peerId {
            return false
        }
        if lhs.isOpenedFromChat != rhs.isOpenedFromChat {
            return false
        }
        if lhs.data !== rhs.data {
            return false
        }
        if lhs.presentationData !== rhs.presentationData {
            return false
        }
        if lhs.callEntries != rhs.callEntries {
            return false
        }
        if lhs.reaction != rhs.reaction {
            return false
        }
        if lhs.isContactForced != rhs.isContactForced {
            return false
        }
        if lhs.accountIsFromUS != rhs.accountIsFromUS {
            return false
        }
        if lhs.translationSettings != rhs.translationSettings {
            return false
        }
        if lhs.storyListContext !== rhs.storyListContext {
            return false
        }
        if lhs.storyState !== rhs.storyState {
            return false
        }
        return true
    }

    /// The expansion's card edge below the status's centre (F §3.3).
    static let carriedEdgeBelowStatus: CGFloat = 67.0
    /// Between the info card and the actions card.
    static let cardSpacing: CGFloat = 16.0

    /// The peer's verification, from a user's or a group's or channel's cached data.
    static func peerVerification(_ cachedData: EngineCachedPeerData?) -> PeerVerification? {
        if let cachedData = cachedData as? CachedUserData {
            return cachedData.verification
        }
        if let cachedData = cachedData as? CachedChannelData {
            return cachedData.verification
        }
        return nil
    }
    /// The pin's look switch, and back: the covered content's fade and a standard profile's plain page.
    static let lookSwitchDuration: CFTimeInterval = 0.3

    /// A row's id: its kind, stable across updates (row views, menus and expanded state are keyed by it).
    static func rowId(_ row: ProfileInfoRow) -> String {
        switch row {
        case .phone:
            return "phone"
        case .topicLink:
            return "topicLink"
        case .username:
            return "username"
        case .birthday:
            return "birthday"
        case .fakeWarning, .fakeBotWarning:
            return "fake"
        case .scamWarning, .scamBotWarning:
            return "scam"
        case .bio, .botInfo:
            return "bio"
        case .note:
            return "note"
        case .businessHours:
            return "businessHours"
        case .location:
            return "location"
        case .groupLink:
            return "groupLink"
        case .groupDescription:
            return "description"
        case .fakeGroupWarning, .fakeChannelWarning:
            return "fake"
        case .scamGroupWarning, .scamChannelWarning:
            return "scam"
        case .channelDescription:
            return "description"
        }
    }

    static func sectionId(_ id: ProfileSectionId) -> String {
        switch id {
        case .actions:
            return "actions"
        case .agentProviders:
            return "agentProviders"
        case .balances:
            return "balances"
        case .permissions:
            return "permissions"
        case .affiliate:
            return "affiliate"
        case .botInvite:
            return "botInvite"
        case .peerSettings:
            return "peerSettings"
        case .members:
            return "members"
        case .channelMembers:
            return "channelMembers"
        case .directMessages:
            return "directMessages"
        }
    }

    static func rowId(_ row: ProfileActionRow) -> String {
        switch row {
        case .addToContacts:
            return "action.addToContacts"
        case .unblock:
            return "action.unblock"
        case .restartBot:
            return "action.restartBot"
        case .block:
            return "action.block"
        case .report:
            return "action.report"
        case .encryptionKey:
            return "action.encryptionKey"
        case .deleteReaction:
            return "action.deleteReaction"
        case .banAndReportReaction:
            return "action.banAndReportReaction"
        }
    }

    /// What the value texts need beyond the rows (I §4): the owner's Premium (the bio's link kinds), the note's entities
    /// and the viewer's Premium (the note's generated links), and the rows expanded on this page.
    struct RowTextContext {
        var ownerIsPremium: Bool
        var noteEntities: [MessageTextEntity]
        var viewerIsPremium: Bool
        var expandedRowIds: Set<String>
        /// The rows drawn by views of their own (business hours, location), by row id.
        var customRows: [String: ProfileInfoRowCustomContent] = [:]
    }

    /// A value with its entities, in today's fonts for `fontSize`.
    static func entityText(_ text: String, entities: [MessageTextEntity], color: UIColor, linkColor: UIColor, fontSize: CGFloat, underlineLinks: Bool = true) -> NSAttributedString {
        let font = Font.regular(fontSize)
        return stringWithAppliedEntities(text, entities: entities, baseColor: color, linkColor: linkColor, baseFont: font, linkFont: font, boldFont: Font.medium(fontSize), italicFont: Font.italic(fontSize), boldItalicFont: Font.semiboldItalic(fontSize), fixedFont: Font.monospace(fontSize), blockQuoteFont: font, underlineLinks: underlineLinks, message: nil)
    }

    /// The info card's rows with what each does (`profileRowInteraction`).
    static func infoRows(_ rows: [ProfileInfoRow], rowContext: ProfileRowContext, textContext: RowTextContext, strings: PresentationStrings, colors: ProfileInfoCardView.Colors) -> [(row: ProfileInfoCardView.Row, interaction: ProfileRowInteraction)] {
        return rows.compactMap { row -> (row: ProfileInfoCardView.Row, interaction: ProfileRowInteraction)? in
            let interaction = profileRowInteraction(row, context: rowContext)
            let label: String
            var rightLabel: String?
            let value: String
            var extra: String?
            var handleSpoilers = false
            var valueText: NSAttributedString?
            var extraText: NSAttributedString?
            var collapse: ProfileInfoCardView.Collapse?
            let rowId = ProfileScreenComponent.rowId(row)
            switch row {
            case let .phone(phone, isAnonymous):
                label = isAnonymous ? strings.UserInfo_AnonymousNumberLabel : strings.ContactInfo_PhoneLabelMobile
                value = phone
            case let .username(main, additional):
                label = strings.Profile_Username
                value = "@\(main)"
                extra = additional.isEmpty ? nil : strings.Profile_AdditionalUsernames(additional.map { "@\($0)" }.joined(separator: ", ")).string
                if let extra {
                    extraText = ProfileScreenComponent.entityText(extra, entities: generateTextEntities(extra, enabledTypes: [.mention]), color: colors.value, linkColor: colors.accentAction, fontSize: 15.0, underlineLinks: false)
                }
            case let .birthday(text, isToday):
                label = isToday ? strings.UserInfo_BirthdayToday : strings.UserInfo_Birthday
                value = text
            case .fakeWarning:
                label = ""
                value = strings.UserInfo_FakeUserWarning
            case .scamWarning:
                label = strings.Profile_About
                value = strings.UserInfo_ScamUserWarning
            case .fakeBotWarning:
                label = ""
                value = strings.UserInfo_FakeBotWarning
            case .scamBotWarning:
                label = strings.Profile_BotInfo
                value = strings.UserInfo_ScamBotWarning
            case let .bio(text), let .botInfo(text, _):
                if case .botInfo = row {
                    // A bot's about: no label when it is only its button.
                    label = text.isEmpty ? "" : strings.Profile_BotInfo
                } else {
                    label = strings.Profile_About
                }
                value = text
                // The owner's Premium allows every link; otherwise only Telegram's own (today's bio entity sets).
                let enabled: EnabledEntityTypes = textContext.ownerIsPremium ? [.allUrl, .mention, .hashtag] : [.internalUrl, .mention, .hashtag]
                valueText = ProfileScreenComponent.entityText(text, entities: generateTextEntities(text, enabledTypes: enabled), color: colors.value, linkColor: colors.accentAction, fontSize: 17.0)
                let trimmed = trimToLineCount(text, lineCount: 3)
                collapse = ProfileInfoCardView.Collapse(collapsedValue: ProfileScreenComponent.entityText(trimmed, entities: generateTextEntities(trimmed, enabledTypes: enabled), color: colors.value, linkColor: colors.accentAction, fontSize: 17.0), isExpanded: textContext.expandedRowIds.contains(rowId), moreTitle: strings.PeerInfo_BioExpand)
            case let .note(text):
                label = strings.PeerInfo_Notes
                rightLabel = strings.PeerInfo_NotesInfo
                value = text
                handleSpoilers = true
                // The note's own entities, plus links found in it when the viewer has Premium.
                var entities = textContext.noteEntities
                if textContext.viewerIsPremium {
                    entities = generateTextEntities(text, enabledTypes: [.mention, .hashtag, .allUrl], currentEntities: entities)
                }
                valueText = ProfileScreenComponent.entityText(text, entities: entities, color: colors.value, linkColor: colors.accentAction, fontSize: 17.0)
                collapse = ProfileInfoCardView.Collapse(collapsedValue: ProfileScreenComponent.entityText(trimToLineCount(text, lineCount: 3), entities: entities, color: colors.value, linkColor: colors.accentAction, fontSize: 17.0), isExpanded: textContext.expandedRowIds.contains(rowId), moreTitle: strings.PeerInfo_BioExpand)
            case let .groupLink(main, additional):
                // Today's group link (`PeerInfoProfileItems.swift:687-723`): the URL in the accent colour, "also @…".
                label = strings.Channel_LinkItem
                value = "https://t.me/\(main)"
                valueText = NSAttributedString(string: value, attributes: ProfileInfoCardView.valueAttributes(color: colors.accentAction))
                extra = additional.isEmpty ? nil : strings.Profile_AdditionalUsernames(additional.map { "@\($0)" }.joined(separator: ", ")).string
                if let extra {
                    extraText = ProfileScreenComponent.entityText(extra, entities: generateTextEntities(extra, enabledTypes: [.mention]), color: colors.value, linkColor: colors.accentAction, fontSize: 15.0, underlineLinks: false)
                }
            case let .topicLink(link):
                // Today's topic link (`PeerInfoProfileItems.swift:656-676`): the URL in the accent colour.
                label = strings.Channel_LinkItem
                value = link
                valueText = NSAttributedString(string: value, attributes: ProfileInfoCardView.valueAttributes(color: colors.accentAction))
            case let .groupDescription(text):
                // Today's description (`PeerInfoProfileItems.swift:724-754`): a group's private entity set, collapsed to
                // three lines with More as the bio (`PeerInfoScreenLabeledValueItem`'s `.multiLine` trims too).
                label = strings.Channel_Info_Description
                value = text
                let enabled: EnabledEntityTypes = [.internalUrl, .mention, .hashtag]
                valueText = ProfileScreenComponent.entityText(text, entities: generateTextEntities(text, enabledTypes: enabled), color: colors.value, linkColor: colors.accentAction, fontSize: 17.0)
                let trimmed = trimToLineCount(text, lineCount: 3)
                collapse = ProfileInfoCardView.Collapse(collapsedValue: ProfileScreenComponent.entityText(trimmed, entities: generateTextEntities(trimmed, enabledTypes: enabled), color: colors.value, linkColor: colors.accentAction, fontSize: 17.0), isExpanded: textContext.expandedRowIds.contains(rowId), moreTitle: strings.PeerInfo_BioExpand)
            case .fakeChannelWarning:
                label = strings.Channel_Info_Description
                value = strings.ChannelInfo_FakeChannelWarning
            case .scamChannelWarning:
                label = strings.Channel_Info_Description
                value = strings.ChannelInfo_ScamChannelWarning
            case let .channelDescription(text):
                // Today's channel description (`PeerInfoProfileItems.swift:724-754`): the public entity set (any URL,
                // mention, hashtag), collapsed to three lines with More as the group's.
                label = strings.Channel_Info_Description
                value = text
                let enabled: EnabledEntityTypes = [.allUrl, .mention, .hashtag]
                valueText = ProfileScreenComponent.entityText(text, entities: generateTextEntities(text, enabledTypes: enabled), color: colors.value, linkColor: colors.accentAction, fontSize: 17.0)
                let trimmed = trimToLineCount(text, lineCount: 3)
                collapse = ProfileInfoCardView.Collapse(collapsedValue: ProfileScreenComponent.entityText(trimmed, entities: generateTextEntities(trimmed, enabledTypes: enabled), color: colors.value, linkColor: colors.accentAction, fontSize: 17.0), isExpanded: textContext.expandedRowIds.contains(rowId), moreTitle: strings.PeerInfo_BioExpand)
            case .fakeGroupWarning:
                label = strings.Channel_Info_Description
                value = strings.GroupInfo_FakeGroupWarning
            case .scamGroupWarning:
                label = strings.Channel_Info_Description
                value = strings.GroupInfo_ScamGroupWarning
            case .businessHours, .location:
                // Rows drawn by views of their own; the row keeps its tap, menu and highlight.
                guard let custom = textContext.customRows[rowId] else {
                    return nil
                }
                let customLabel: String
                if case .businessHours = row {
                    customLabel = strings.PeerInfo_BusinessHours_Label
                } else {
                    customLabel = strings.PeerInfo_Location_Label
                }
                return (ProfileInfoCardView.Row(id: rowId, label: "", value: NSAttributedString(), hasTap: interaction.tap != .none, hasMenu: !interaction.menu.isEmpty, accessibilityLabel: customLabel, accessibilityMoreLabel: strings.Common_More, custom: custom), interaction)
            }
            var icon: ProfileInfoCardView.Row.Icon?
            var iconAccessibilityLabel: String?
            if interaction.iconAction == .showQrCode {
                icon = .qrCode
                iconAccessibilityLabel = strings.InviteLink_QRCode_Share
            } else if interaction.iconAction == .sendGift {
                icon = .gift
                iconAccessibilityLabel = strings.Profile_SendGift
            }
            var cardRow = ProfileInfoCardView.Row(
                id: rowId,
                label: label,
                rightLabel: rightLabel,
                value: valueText ?? NSAttributedString(string: value, attributes: ProfileInfoCardView.valueAttributes(color: colors.value)),
                extra: extraText ?? extra.flatMap { NSAttributedString(string: $0, attributes: ProfileInfoCardView.labelAttributes(color: colors.extra)) },
                icon: icon,
                collapse: collapse,
                handleSpoilers: handleSpoilers,
                hasTap: interaction.tap != .none,
                hasMenu: !interaction.menu.isEmpty,
                accessibilityLabel: label.isEmpty ? value : "\(label), \(value)",
                accessibilityMoreLabel: strings.Common_More,
                iconAccessibilityLabel: iconAccessibilityLabel
            )
            if case let .botInfo(_, button?) = row {
                // A bot's Open App or Add Key, under its about (today's `PeerInfoScreenLabeledValueItem.Button`).
                let title: String
                switch button {
                case .openApp:
                    title = strings.PeerInfo_OpenAppButton
                case .addAgentKey:
                    title = strings.Agent_AddKey
                }
                cardRow.button = ProfileInfoCardView.Row.Button(title: title)
                if value.isEmpty {
                    cardRow.accessibilityLabel = title
                }
            }
            return (cardRow, interaction)
        }
    }

    /// Today's `stringForCallType`, from the call's kind (report I §7).
    static func callKindText(_ entry: ProfileCallEntry, strings: PresentationStrings) -> String {
        if entry.isConference {
            switch entry.kind {
            case .cancelled:
                return strings.Chat_CallMessage_DeclinedGroupCall
            case .missed:
                return strings.Chat_CallMessage_MissedGroupCall
            case .incoming:
                return strings.Chat_CallMessage_IncomingGroupCall
            case .outgoing:
                return strings.Chat_CallMessage_OutgoingGroupCall
            }
        }
        switch entry.kind {
        case .cancelled:
            return entry.isVideo ? strings.Notification_VideoCallCanceled : strings.Notification_CallCanceled
        case .missed:
            return entry.isVideo ? strings.Notification_VideoCallMissed : strings.Notification_CallMissed
        case .incoming:
            return entry.isVideo ? strings.Notification_VideoCallIncoming : strings.Notification_CallIncoming
        case .outgoing:
            return entry.isVideo ? strings.Notification_VideoCallOutgoing : strings.Notification_CallOutgoing
        }
    }

    /// The cards before the info card, in order (report I §7): the unofficial warning, then the calls list. The calls'
    /// date is the device's (today's item formats it in GMT, a bug: spec §6.2).
    /// `linkedCommunity`: the community card's peer and chat count (today's `linkedCommunityData`).
    static func leadingCards(_ content: ProfileContent, peerName: String, strings: PresentationStrings, dateTimeFormat: PresentationDateTimeFormat, linkedCommunity: (peer: EnginePeer, chatCount: Int?)?, fontSize: CGFloat) -> [(id: String, content: ProfileLeadingCardView.Content)] {
        var result: [(id: String, content: ProfileLeadingCardView.Content)] = []
        for card in content.leadingCards {
            switch card {
            case .unofficialWarning:
                result.append(("unofficialWarning", .unofficialWarning(text: strings.PeerInfo_UnofficialSecurityRisk(peerName).string)))
            case let .calls(entries):
                if let titleTimestamp = profileCallsTitleTimestamp(entries) {
                    let lines = entries.map { entry in
                        ProfileLeadingCardView.CallLine(time: stringForMessageTimestamp(timestamp: entry.timestamp, dateTimeFormat: dateTimeFormat), kind: ProfileScreenComponent.callKindText(entry, strings: strings))
                    }
                    result.append(("calls", .calls(title: stringForDate(timestamp: titleTimestamp, timeZone: TimeZone.current, strings: strings), lines: lines)))
                }
            case .community:
                if let community = linkedCommunity {
                    let subtitle = community.chatCount.flatMap { strings.PeerInfo_Community(Int32(clamping: $0)) }
                    result.append(("community", .community(title: community.peer.compactDisplayTitle, subtitle: subtitle, peer: community.peer, fontSize: fontSize)))
                }
            case .personalChannel:
                // A card of its own (slice 1e Task 6).
                break
            }
        }
        return result
    }

    /// `fontSize`: the app's list text size (today's action rows follow it, `PeerInfoScreenActionItem`).
    static func actionRows(_ rows: [ProfileActionRow], encryptionKeyImage: UIImage?, strings: PresentationStrings, colors: ProfileInfoCardView.Colors, fontSize: CGFloat) -> [ProfileInfoCardView.Row] {
        return rows.map { row in
            let title: String
            var isDestructive = false
            switch row {
            case .addToContacts:
                title = strings.PeerInfo_AddToContacts
            case .unblock:
                title = strings.Conversation_Unblock
            case .restartBot:
                title = strings.Bot_Unblock
            case .block:
                title = strings.Conversation_BlockUser
                isDestructive = true
            case .report:
                title = strings.ReportPeer_Report
            case .encryptionKey:
                title = strings.Profile_EncryptionKey
            case .deleteReaction:
                title = strings.PeerInfo_DeleteReaction
                isDestructive = true
            case .banAndReportReaction:
                title = strings.ReportPeer_BanAndReport
                isDestructive = true
            }
            return ProfileInfoCardView.Row(
                id: ProfileScreenComponent.rowId(row),
                label: "",
                value: NSAttributedString(string: title, attributes: [.font: Font.regular(fontSize), .foregroundColor: isDestructive ? colors.destructiveAction : colors.accentAction]),
                icon: row == .encryptionKey ? encryptionKeyImage.flatMap { .image($0) } : nil,
                isAction: true,
                hasTap: true,
                accessibilityLabel: title
            )
        }
    }

    final class View: UIView, LensTransitionMorphLifting {
        /// The page's subviews lifted for menus closing into them (`liftForClosingMorph`): each one's count of closes
        /// and its own z-position.
        private var morphLifts: [ObjectIdentifier: (count: Int, zPosition: CGFloat)] = [:]
        /// The page scrolls on CoreList's engine (render-server motion design, plan 2): `ProfilePageScroller`.
        private let pageScroller: ProfilePageScroller
        /// The page's content below the header (slice 2b): the buttons, the cards and the tabs. The expanded photo
        /// moves it down through its bounds origin (`applyContentShift`), so nothing inside is re-laid out per frame.
        private let pageContentView = ProfilePageContentView()
        /// The expanded photo (slice 2b), under the page's content.
        private let photoView = ProfilePhotoView()
        private var screenCornerRadius: CGFloat = 0.0
        /// The top's dimming over the photo (F §2.2): 150 pt, black 30 % → 12 % → clear, at `overPhoto`.
        private let topDimmingView = ProfileTopDimmingView()
        /// The look over the expanded photo is on (`overPhoto` ≥ 0.5): clear glass with white keys, a light status bar,
        /// the white level (F §2.2, Decision 8).
        private(set) var isOverPhoto = false
        /// Whether the open's start on the expanded photo was decided (once, at the first layout with the peer).
        private var didDecideInitialExpansion = false
        /// The peer has a photo and it fits this layout; the avatar takes taps only unscrolled (`profileAvatarTap`).
        private var photoCanExpand = false

        /// The chat's expansion takes the photo path while the photo shows (Decision 11's open, Review Focus 5).
        var expansionPath: ExpansionPath {
            return self.motion.value(.expand) > 0.5 ? .photo : .origin
        }
        /// The bar's glass for the look, and the one over the photo.
        private var ownGlass: PeerInfoNavigationGlass = .plain
        private var barGlass: PeerInfoNavigationGlass {
            return self.isOverPhoto ? .tinted(UIColor(white: 0.0, alpha: 0.1)) : self.ownGlass
        }
        /// Search's hosts above the page (K §4.2): the results over the whole page, the field where the bar row is.
        private let searchContentHost = ASDisplayNode()
        private let searchBarHost = SparseNode()
        private var searchEdgeEffectView: EdgeEffectView?
        /// The open tab's navigation content in the bar host (the Saved tab's search, K §4.3).
        private var appliedNavigationContentNode: PeerInfoPanelNodeNavigationContentNode?

        /// The open tab shows navigation content of its own (the Saved tab's search): it owns the screen as search does.
        var isShowingPaneNavigationContent: Bool {
            return self.appliedNavigationContentNode != nil
        }
        private let backdropView: ProfileBackdropView
        /// The chat tabs' wallpaper (Saved, Polls; `ProfileChatWallpaper`), under the
        /// backdrop while a chat pane exists (`ensureChatWallpaper`).
        private var chatWallpaper: ProfileChatWallpaper?
        /// The edge under the bar on a pinned chat tab, drawn from the chat tabs' wallpaper as the chat screen's is. It
        /// lives inside the pocket, so it moves, fades and animates with it; the pocket's own colour gives way to it as
        /// the wallpaper is revealed.
        private var chatWallpaperEdge: WallpaperEdgeEffectNode?
        /// How far the backdrop has faded to reveal the chat tabs' wallpaper (`profileChatWallpaperReveal`), and the look
        /// switch dispatched for it: until that runs, layouts keep the reveal on screen (`ProfileChatRevealLatch`).
        private var chatRevealLatch = ProfileChatRevealLatch()
        /// Whether the open tab is a chat tab, as the last tab change left it.
        private var appliedPaneIsChat = false
        /// Whether the page shows a chat tab's look and reveal: follows `appliedPaneIsChat` through the look switch, so a
        /// layout between a tab change and its switch (the tabs' own update) does not jump to the new tab's.
        private var shownPaneIsChat = false
        /// The pocket's colour and band from the layout: the reveal re-applies its alpha.
        private var pocketContent: (color: UIColor, rect: CGRect)?
        /// The islands' corner masks' colour from the layout: the reveal fades it.
        private var islandMaskBaseColor: UIColor?
        /// The page's size in its last layout: the view's bounds take a new size only after the update returns (a
        /// rotation, a fold), so the wallpaper and its edge are laid out with this (the final review's I4).
        private var pageLayoutSize: CGSize?
        private let headerView: ProfileHeaderView
        private let buttonsView: ProfileActionButtonsView
        private let infoCardView: ProfileInfoCardView
        /// The cards after the info card (slice 4a): the actions, a bot's sections, the comments under them.
        private let sectionStackView = ProfileSectionStackView()
        /// A bot's custom rows' contents (switches, providers, the affiliate program), kept across layouts by row id.
        private var botRowContents: [String: ProfileInfoRowCustomContent] = [:]
        /// The comments' kinds by section id, for their links.
        private var stackFooters: [String: ProfileSectionFooter] = [:]
        /// The bot's about's button, for its tap.
        private var aboutButton: ProfileAboutButton?
        /// The cards before the info card, by id ("unofficialWarning", "calls").
        private var leadingCardViews: [String: ProfileLeadingCardView] = [:]
        /// The business hours row's content, and whether it shows the device's time zone (the switch's state, kept by
        /// the page so a rebuilt row keeps it; today's row node loses it).
        private var businessHoursContent: ProfileBusinessHoursRowContent?
        private var businessHoursShowsLocalTime = false
        /// The location row's content.
        private var locationContent: ProfileLocationRowContent?
        /// The birthday confetti was decided for this page (once, as today's).
        private var birthdayConfettiDecided = false
        /// The personal channel's card, the last leading card (today's section order).
        private var personalChannelCardView: ProfilePersonalChannelCardView?
        /// The row theme derived for the card's colours, kept while its inputs are the same (the hosted row relayouts
        /// when its theme's identity changes).
        private var personalChannelRowTheme: (base: PresentationTheme, colors: ProfileInfoCardView.Colors, theme: PresentationTheme)?
        /// Today's tabs (C §3): pinned exactly under the bar when the page is scrolled to its end.
        private var paneContainer: PeerInfoPaneContainerNode?
        /// The container's supernode, so the panes find the screen for the fast-scrolling tooltip (K §10.2).
        private let paneHostNode = ProfilePaneHostNode()
        /// The open tab's status (a count: "3 photos"), kept for slice 2's collapsed title: (current, next, transition).
        private(set) var paneStatus: (PeerInfoStatusData?, PeerInfoStatusData?, CGFloat?)?
        private var paneStatusDisposable: Disposable?
        /// The peer's active stories (slice 2c, today's `PeerInfoScreen.swift:2657-2730`): the ring, the avatar's tap and
        /// the expanded photo's story-set indicator read them.
        private var storyListContext: PeerExpiringStoryListContext?
        private var storyListDisposable: Disposable?
        private(set) var storyListState: PeerExpiringStoryListContext.State?
        private var storyRing: ProfileStoryRing?
        /// The stories, and (Task 4) the gallery, the avatar and the expanded photo open (slice 2c).
        private var avatarActions: ProfileAvatarActions?
        /// The story viewer is preloading what it opens from the avatar: the ring spins (today's `pushLoadingStatus`).
        private var isLoadingStories = false
        /// Today's fling hand-off: a released glide that ends at the tabs' pin hands its velocity to the open tab
        /// (`pageMotionEnded`); a programmatic scroll does not.
        private var handsOffAtMotionEnd = false
        private var paneParams: PaneParams?
        private var isUpdating = false
        /// The coloured look's gradient is under the bar (`updateStatusBarStyle`).
        private var hasGradient = false
        /// The tabs pinned under the bar (the content they cover fades; a standard profile's page turns plain), back once
        /// below half the band (`PeerInfoPaneSetLatch`, the bar keys' points).
        private var pinnedLatch = PeerInfoPaneSetLatch()
        private var areTabsPinned = false
        /// The layout that applies the switch animates the bar's glass.
        private var isSwitchingLook = false
        /// Set around the pin to an initial pane: a switch it causes applies at once (nothing fades on opening).
        private var switchesLookAtOnce = false
        /// The strip's glass tint stepping to the switch's (`ProfileGlassFade`).
        private var stripTintFade: ProfileGlassFade?
        /// The page's gradient in the look shown now (nil: the standard look), for the strip's tint as it moves.
        private var shownGradient: ProfileGradient?
        /// The soft edge under the collapsed header (F §3.7's "pocket", iOS's soft scroll edge): what passes under the
        /// title fades into the page's top colour. In the scroll view above the cards and the tabs' content, below the
        /// tab strip and the header; it moves with the scroll so it stays at the screen's top.
        private let pocketView = EdgeEffectView()
        private var pocketHeight: CGFloat = 0.0
        /// The scrolls at which the header is collapsed and at which the buttons are hidden too (`profileCollapse`), for
        /// the release's settle; the pin a release without velocity still owes (UIKit ignores a new target then); and the
        /// settle a release decided, which the pan's end starts.
        private var collapsedScroll: CGFloat = 0.0
        private var hiddenScroll: CGFloat = 0.0
        /// The bar's height in the last layout: the band the collapsed header hides.
        private var navigationHeight: CGFloat = 0.0
        /// The coloured look's card colour at a screen y (nil on the standard look), and where each card was last
        /// re-sampled on screen.
        private var cardColorAtScreenY: ((CGFloat) -> UIColor)?
        /// The club's night as the cards' and the islands' colours took it (`profileClubDimmed`), boxed for the stored
        /// sampler; the scroll their colours were last sampled at.
        private let clubCardNight = ProfileClubNightBox()
        private var lastCardResampleScroll: CGFloat = 0.0
        /// The tabs' islands show the cards' colours through portals of this screen-fixed view (`PeerInfoIslandView`), as
        /// chat bubbles show the wallpaper; `islandSourceLook` is the look its colours were drawn for.
        private var islandSourceView: PortalSourceView?
        private let islandSourceGradient = CAGradientLayer()
        private var islandSourceKey: (look: ProfileLook, height: CGFloat, colors: [UIColor])?
        private var cardResample = ProfileCardResampleCache(edgeY: ProfileGradient.edgeY)

        /// The chat's expansion has the header's views: the page's layout is held until they come back.
        private(set) var isLentToExpansion = false
        /// The loan stopped a release's motion (a settle, a stretch's or an end overscroll's return) where it was.
        private var loanStoppedHeldMotion = false
        /// The page's offset when its header views were lent: the header cannot follow the page while they are away, so
        /// the page waits there until they come back (as today's `contentOffsetWhenLent`).
        private var contentOffsetWhenLent: CGFloat?
        private var ignoreScrolling = false
        /// The profile's motion clock (slice 2b): the photo's expansion, the pull's stretch, its overscroll past the page's
        /// end and a release's settle.
        private let motion: ProfileMotion
        private let motionDriver: ProfileMotionDriver
        /// The drag in progress, when it began where the pull may run (`pageWillBeginDragging`); the engine maps the drag
        /// through it (`pullDragMapping`), and its toggles come from the proposed offset of each drag frame.
        private var pull: ProfilePull?
        /// The proposed offset of the pull's last drag frame (the release's `pull.end` reads it).
        private var lastPullRaw: CGFloat = 0.0
        /// A drag began since the last touch landed (a lift without one re-settles the page: `pageTouchUp`).
        private var didDragSinceTouchDown = false
        private var pullHapticPrepared = false
        /// The one meaning of "expanded" for gestures and triggers: the target of the last `expandPhoto()` or
        /// `collapsePhoto()`. The chat's loan reads the shown value instead (`motion.value(.expand)`).
        private var isPhotoExpanded = false
        /// A contact's edit mode (slice 3a): the bar's X and checkmark, the edit layout, no pull or collapse.
        private(set) var isEditing = false
        /// The open edit session's drafts and its views, made on entering and dropped on leaving (slice 3a).
        private var editSession: ProfileEditSession?
        private var editFieldsView: ProfileEditFieldsView?
        private var editNoteCardView: ProfileEditCardView?
        /// An own bot's edit mode (slice 4b): the photo button, the disclosure rows' contents, the comments with links, the
        /// community's card.
        private var editPhotoButton: ProfileEditPhotoButton?
        private var editRowContents: [String: ProfileInfoRowCustomContent] = [:]
        private var editLinkCommentViews: [String: ProfileCommentFooterView] = [:]
        private var editCommunityCardView: ProfileLeadingCardView?
        /// The community card's row (a bot's or a group's): its tap's id.
        private var editCommunityRowId = ""
        /// The edit rows on the page by row id, for their taps.
        private var editRowsById: [String: ProfileEditRow] = [:]
        /// The action sections' cards, by their rows' ids.
        private var editActionCardViews: [String: ProfileInfoCardView] = [:]
        /// A comment under an action card (the photo rows' `UserInfo_CustomPhotoInfo`), by the card's key.
        private var editCommentViews: [String: UILabel] = [:]
        /// The Reset row's icon, the original photo (slice 3b).
        private let editResetIcon = ProfileEditResetIcon()
        /// A contact's avatar upload (slice 3b, `ProfileAvatarSetup`): it outlives edit mode (Decision 4).
        private var avatarUpload: (image: UIImage, mode: ProfileAvatarEditMode, progress: ProfileAvatarUploadProgress?)?
        private var isLayingOutEditing = false
        private lazy var hapticFeedback = HapticFeedback()
        /// What the focused field was last kept visible for (Task 4): the field, the keyboard's inset, the note's height.
        private var editFocusKey: ObjectIdentifier?
        private var editKeyboardInset: CGFloat = 0.0
        private var editNoteHeight: CGFloat = 0.0
        /// Absorbs layout requests the tabs make from inside the page's own update (re-entry traps in ComponentHostView).
        private let layoutGate = ProfileLayoutGate()
        private var expansionHomes: [(view: UIView, superview: UIView?, index: Int, frame: CGRect)] = []
        private var expansionBackgroundView: UIView?
        /// What the last layout drew, for a loan: the name's and status's colours, the glass's tint.
        private var restColors: (name: UIColor, status: UIColor, glassTint: UIColor?)?

        private struct PaneParams {
            var navigationHeight: CGFloat
            /// The tab's own navigation content's height (the Saved tab's search bar), else `navigationHeight`.
            var paneNavigationHeight: CGFloat
            var areTabsHidden: Bool
            var topInset: CGFloat
            var bottomInset: CGFloat
            var sideInset: CGFloat
            var deviceMetrics: DeviceMetrics
            var presentationData: PresentationData
            var data: PeerInfoScreenData?
        }

        private var component: ProfileScreenComponent?
        private weak var state: EmptyComponentState?
        private weak var controller: ProfileScreen?
        /// What each info row does, and each action row's action, from the last layout.
        private var infoInteractions: [String: ProfileRowInteraction] = [:]
        private var actionRowActions: [String: ProfileAction] = [:]
        /// Rows taken into their menus: the page's layout is held until they are put back (as for the expansion loan).
        private var rowsInMenu = 0
        /// The tabs were created on an initial pane: the page is scrolled to them before it shows (today's
        /// `expandTabs(animated: false)`).
        private var pinsToInitialPane = false
        /// A story album's entry whose first data had no Posts (`profileAwaitsLatePostsPin`): when Posts opens by itself,
        /// the page pins to it as `pinsToInitialPane` does. The user's tab change, swipe or page drag ends the wait.
        private var awaitsLatePostsPin = false
        /// The open tab the late pin saw last (`profileLatePostsPinStep`).
        private var latePostsPinPaneKey: PeerInfoPaneKey?

        /// The page's scroll position, for the expansion's policy.
        var scrollOffset: CGFloat {
            return self.pageScroller.offset
        }
        /// The bio and note rows expanded on this page: one-way, kept across layouts and data updates (Review Focus 5).
        private var expandedRowIds = Set<String>()
        private(set) var snapshot: ProfileSnapshot?

        override init(frame: CGRect) {
            self.pageScroller = ProfilePageScroller(frame: CGRect())

            self.backdropView = ProfileBackdropView()
            self.headerView = ProfileHeaderView()
            self.buttonsView = ProfileActionButtonsView()
            self.infoCardView = ProfileInfoCardView()
            self.motion = ProfileMotion(reduceMotion: {
                return UIAccessibility.isReduceMotionEnabled
            })
            self.motionDriver = ProfileMotionDriver(motion: self.motion)

            super.init(frame: frame)

            self.pageScroller.onDidScroll = { [weak self] in
                self?.pageDidScroll()
            }
            self.pageScroller.onWillBeginDragging = { [weak self] in
                self?.pageWillBeginDragging()
            }
            self.pageScroller.onDidEndDragging = { [weak self] in
                self?.pageDidEndDragging()
            }
            self.pageScroller.onMotionEnded = { [weak self] in
                self?.pageMotionEnded()
            }
            self.pageScroller.releaseDecision = { [weak self] state in
                return self?.pageRelease(state) ?? .automatic
            }
            self.pageScroller.onFlightChanged = { [weak self] flight in
                self?.pageFlightChanged(flight)
            }
            self.pageScroller.onFlightBraked = { [weak self] braked in
                self?.pageFlightBraked(braked)
            }
            // The gifts' gesture (slice 8a, F §4.2): after the edge's swipe-back, before the page's scroll.
            let giftsRecognizer = ProfileGiftOrbitsGestureRecognizer(target: self, action: #selector(self.giftOrbitsGesture(_:)))
            giftsRecognizer.canGrab = { [weak self] point in
                guard let self, let orbits = self.giftOrbits else {
                    return false
                }
                return orbits.canGrab(at: self.convert(point, to: orbits.frontContainer))
            }
            giftsRecognizer.isInSpinArea = { [weak self] point in
                guard let self, let orbits = self.giftOrbits else {
                    return false
                }
                // A horizontal drag on the music island seeks (slice 8b), it does not spin the rings.
                if let island = self.musicIslandView, !island.isHidden, island.bounds.contains(self.convert(point, to: island)) {
                    return false
                }
                return orbits.isInSpinArea(self.convert(point, to: orbits.frontContainer))
            }
            self.addGestureRecognizer(giftsRecognizer)
            // Declared by the page's pan (it waits for the gifts), as CoreList's contract allows.
            self.pageScroller.panGestureRecognizer.require(toFail: giftsRecognizer)
            // A horizontal drag in the gifts' area spins the rings: the navigation's swipe-back keeps only its edge there.
            self.interactiveTransitionGestureRecognizerTest = { [weak self] point in
                guard let self, let orbits = self.giftOrbits else {
                    return false
                }
                let local = self.convert(point, to: orbits.frontContainer)
                return orbits.isInSpinArea(local) || orbits.canGrab(at: local)
            }
            self.motion.onFrame = { [weak self] in
                // Only the photo's expand runs on the motion clock now; the page's offset is the engine's.
                self?.motionFrame()
            }
            self.headerView.onAvatarTap = { [weak self] in
                self?.avatarTapped()
            }
            // The expanded photo's middle opens the gallery (slice 2c, the user's ruling); its story-set indicator, the
            // stories.
            self.photoView.onCenterTap = { [weak self] in
                self?.openGallery(fromExpandedPhoto: true)
            }
            self.photoView.onListChanged = { [weak self] in
                self?.updateAvatarHasMenu()
            }
            self.headerView.onAvatarLongPress = { [weak self] sourceView, gesture in
                guard let self, self.snapshot?.isMediaOnly != true else {
                    gesture?.cancel()
                    return
                }
                self.openAvatarMenu(sourceView: sourceView, gesture: gesture)
            }
            self.photoView.onOpenStories = { [weak self] in
                guard let self, let component = self.component, let list = self.photoView.listContainer else {
                    return
                }
                self.avatarActions?.openStories(peerId: component.peerId, fromIndicatorOf: list)
            }
            self.photoView.onAccessibilityActivate = { [weak self] in
                self?.collapsePhoto()
            }
            // A sideways drag that starts on the expanded photo pages through the photos; the page's pan does not begin.
            self.pageScroller.panShouldBegin = { [weak self] pan in
                guard let self else {
                    return true
                }
                return !self.beginsPhotoPan(pan)
            }
            // A touch on the moving page stops it there (the engine's catch) and never reaches a row or a button sliding
            // under it; on the tabs it lands on their container, whose sideways pan can switch tabs meanwhile. Lifted
            // without a drag, the page settles again from where it stopped (`pageTouchUp`).
            self.pageScroller.movingTouchTarget = { [weak self] point in
                guard let self, let paneContainer = self.paneContainer, paneContainer.isNodeLoaded, !paneContainer.view.isHidden, paneContainer.view.window != nil else {
                    return nil
                }
                // Where the tabs are on screen: a flight parks the content's model at its destination (plan 3).
                let scrollerLayer = self.pageScroller.layer.presentation() ?? self.pageScroller.layer
                let paneLayer = paneContainer.view.layer.presentation() ?? paneContainer.view.layer
                let local = scrollerLayer.convert(point, to: paneLayer)
                return paneContainer.view.bounds.contains(local) ? paneContainer.view : nil
            }
            let touchRecognizer = ProfilePageTouchRecognizer(target: nil, action: nil)
            touchRecognizer.onTouchDown = { [weak self] in
                self?.pageTouchDown()
            }
            touchRecognizer.onTouchUp = { [weak self] in
                self?.pageTouchUp()
            }
            self.pageScroller.addGestureRecognizer(touchRecognizer)
            self.addSubview(self.pageScroller)
            self.searchContentHost.isUserInteractionEnabled = false
            self.addSubview(self.searchContentHost.view)
            self.addSubview(self.searchBarHost.view)
            // Fixed to the screen behind the scrolling page (slice 2a), as the prototype's.
            self.insertSubview(self.backdropView, belowSubview: self.pageScroller)
            self.pageScroller.contentView.addSubview(self.photoView)
            self.topDimmingView.isUserInteractionEnabled = false
            self.topDimmingView.alpha = 0.0
            self.pageScroller.contentView.addSubview(self.topDimmingView)
            self.pageScroller.contentView.addSubview(self.pageContentView)
            self.pageContentView.addSubview(self.buttonsView)
            self.pageContentView.addSubview(self.infoCardView)
            self.pageContentView.addSubview(self.sectionStackView)
            // On top of the page (slice 2a): the scrolled header draws over the cards and the tabs. It passes the touches
            // that are not its controls' through (`ProfileHeaderView.hitTest`).
            self.pageScroller.contentView.addSubview(self.headerView)
            self.pocketView.isUserInteractionEnabled = false
            self.pocketView.alpha = 0.0
            self.pageContentView.addSubview(self.pocketView)

            self.buttonsView.onTap = { [weak self] kind, view in
                self?.buttonPressed(kind, view: view, gesture: nil)
            }
            self.buttonsView.onLongPress = { [weak self] kind, view, gesture in
                self?.buttonPressed(kind, view: view, gesture: gesture)
            }

            self.headerView.onLevelTap = { [weak self] in
                self?.controller?.actionRouter.perform(.openLevelInfo, source: .none)
            }
            self.headerView.onBadgeTap = { [weak self] badgeView in
                self?.badgeTapped(badgeView)
            }
            self.headerView.onStatusTap = { [weak self] in
                // A topic's subtitle pill: the group's chat (slice 5d).
                self?.controller?.actionRouter.perform(.openTopicGroupChat)
            }
            self.headerView.onStatusBadgeTap = { [weak self] in
                self?.controller?.actionRouter.perform(.openHiddenStatusIntro, source: .none)
            }

            self.infoCardView.onTap = { [weak self] id, view in
                self?.infoRowTapped(id, view: view)
            }
            self.infoCardView.onMenu = { [weak self] id, extracted, gesture in
                self?.openRowMenu(id, extracted: extracted, gesture: gesture)
            }
            self.infoCardView.onIcon = { [weak self] id in
                guard let self, let action = self.infoInteractions[id]?.iconAction else {
                    return
                }
                self.controller?.actionRouter.perform(action, source: .none)
            }
            self.infoCardView.onMenuExtraction = { [weak self] _, isExtracted in
                self?.updateRowMenuHold(isExtracted: isExtracted)
            }
            self.infoCardView.onLink = { [weak self] id, action, item, isExtra, sourceView, sourceRect in
                self?.rowLinkActivated(id, action: action, item: item, isExtra: isExtra, sourceView: sourceView, sourceRect: sourceRect)
            }
            self.infoCardView.onExpand = { [weak self] id in
                self?.rowExpanded(id)
            }
            self.sectionStackView.onTap = { [weak self] id, view in
                guard let self else {
                    return
                }
                if let action = self.actionRowActions[id] {
                    self.controller?.actionRouter.perform(action, source: .row(id, view))
                } else {
                    self.infoRowTapped(id, view: view)
                }
            }
            self.sectionStackView.onMenu = { [weak self] id, extracted, gesture in
                self?.openRowMenu(id, extracted: extracted, gesture: gesture)
            }
            self.sectionStackView.onIcon = { [weak self] id in
                guard let self, let action = self.infoInteractions[id]?.iconAction else {
                    return
                }
                self.controller?.actionRouter.perform(action, source: .none)
            }
            self.sectionStackView.onMenuExtraction = { [weak self] _, isExtracted in
                self?.updateRowMenuHold(isExtracted: isExtracted)
            }
            self.sectionStackView.onLink = { [weak self] id, action, item, isExtra, sourceView, sourceRect in
                self?.rowLinkActivated(id, action: action, item: item, isExtra: isExtra, sourceView: sourceView, sourceRect: sourceRect)
            }
            self.sectionStackView.onExpand = { [weak self] id in
                self?.rowExpanded(id)
            }
            self.infoCardView.onButton = { [weak self] _ in
                self?.aboutButtonTapped()
            }
            self.sectionStackView.onButton = { [weak self] _ in
                self?.aboutButtonTapped()
            }
            self.sectionStackView.onFooterLink = { [weak self] sectionId, url in
                guard let self, let footer = self.stackFooters[sectionId], let action = ProfileScreenComponent.botCommentLinkAction(footer, url: url) else {
                    return
                }
                self.controller?.actionRouter.perform(action, source: .none)
            }
            self.sectionStackView.onVerificationLink = { [weak self] url in
                self?.controller?.actionRouter.perform(.openVerificationLink(url), source: .none)
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.paneStatusDisposable?.dispose()
            self.storyListDisposable?.dispose()
        }

        func update(component: ProfileScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            return self.layoutGate.layOut {
                return self.layOutPage(component: component, availableSize: availableSize, state: state, environment: environment, transition: transition)
            }
        }

        private func layOutPage(component: ProfileScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.state = state
            self.controller = environment[EnvironmentType.self].value.controller() as? ProfileScreen
            // The status bar's style waits for the page's layout to end (`ProfileScreen.applyStatusBarStyle`).
            self.controller?.isPageLayingOut = { [weak self] in
                return !(self?.layoutGate.shouldRelayOutNow() ?? true)
            }
            self.subscribeToStoriesIfNeeded(component: component)
            if self.avatarActions == nil {
                self.avatarActions = ProfileAvatarActions(context: component.context)
            }
            self.avatarActions?.controller = self.controller
            if self.isLentToExpansion || self.rowsInMenu > 0 {
                // Re-laid out when the views come back (`returnExpansionDestination`, `updateRowMenuHold`).
                return availableSize
            }
            let environment = environment[EnvironmentType.self].value
            // A size change (a rotation, a fold, a split-view resize) keeps a pinned page pinned (below, after the layout).
            let previousViewportSize = self.pageScroller.bounds.size
            let previousOffset = self.pageScroller.offset
            let previousPinnedOffset = self.pinnedOffset()

            if let data = component.data {
                let context = component.context
                let translationSettings = component.translationSettings
                self.snapshot = ProfileSnapshot(data: data, context: context, presentationData: component.presentationData, isOpenedFromChat: component.isOpenedFromChat, videoCallsEnabled: availableSize.width > 320.0, callEntries: component.callEntries, reaction: component.reaction, accountIsFromUS: component.accountIsFromUS, thread: self.controller?.actionEnvironment.thread, channelBoostLevel: self.controller?.actionEnvironment.channelBoostStatus?.level, isMyProfile: data.peer?.id == context.account.peerId && profileEntryIsMyProfile(self.controller?.entry ?? .generic), canTranslateText: { text in
                    return canTranslateText(context: context, text: text, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: false, ignoredLanguages: translationSettings.ignoredLanguages).canTranslate
                })
            } else {
                self.snapshot = nil
            }
            if self.avatarUpload?.mode == .custom {
                self.snapshot?.editPhoto.isUploadingCustom = true
            }
            // The pattern behind the avatar: only on a coloured page (a profile colour or a collectible), as today's cover.
            if let peer = component.data?.peer, case .colorful = self.snapshot?.look ?? .standard, self.snapshot?.isMediaOnly != true {
                let isSuspiciousPeer = (component.data?.cachedData as? CachedUserData)?.isSuspiciousPeer ?? false
                self.headerPatternSpec = ProfileHeaderPatternView.pattern(peer: peer, hidesEmojiStatus: isSuspiciousPeer)
            } else {
                self.headerPatternSpec = nil
            }
            // A forum root's topic exceptions (the controller subscribes; Mute's menu lists them, slice 5b).
            if let count = self.controller?.actionEnvironment.forumTopicNotificationExceptions.count, count > 0 {
                self.snapshot?.notification.topicExceptionCount = count
            }

            let theme = environment.theme
            // The profile's own look at all times (a coloured profile stays coloured with its tabs pinned: the user,
            // 2026-11-16). The page's colour: the grouped background, or the plain one while a standard profile's tabs are
            // pinned, so the bar over them is white as today's pinned header (2026-11-12).
            // On a pinned chat tab the page shows the standard look over the chat's wallpaper, a coloured profile's too
            // (`profileShownLook`, the user's decision of 2026-11-17); a tab change this layout sees first runs its switch.
            self.syncChatTab()
            let look = profileShownLook(self.snapshot?.look ?? .standard, tabsPinned: self.areTabsPinned, onChatTab: self.shownPaneIsChat)
            let pageIsPlain = profilePageIsPlain(look: look, tabsPinned: self.areTabsPinned)
            let pageColor = pageIsPlain ? theme.list.plainBackgroundColor : theme.list.blocksBackgroundColor
            let gradient: ProfileGradient?
            if case let .colorful(colors) = look {
                gradient = ProfileGradient(colors)
            } else {
                gradient = nil
            }

            // A new size makes UIKit clamp the offset inside `setFrame` (`_adjustContentOffsetIfNecessary`), which reports a
            // scroll: answered here, it would lay the tabs out unpinned with the previous layout, and a list tab then
            // scrolls itself to the top. The offset is settled below, after the layout (`profileContentOffsetAfterRelayout`).
            self.isUpdating = true
            transition.setFrame(view: self.pageScroller, frame: CGRect(origin: CGPoint(), size: availableSize))
            self.isUpdating = false

            // Every y is rebased on the bar's button row (spec §4.4): the back button's centre in the bar's own space (the
            // bar sits at the screen's top), read there because the page itself is transformed while the chat's
            // expansion lands it. Before the bar lays out, or while its button is lent away, where the bar puts the row:
            // its 44 pt row is centred in its 60 pt content, 2 pt under the status bar (`NavigationBarNode`).
            var rowCenterY = profileRowCenterFallback(navigationHeight: environment.navigationHeight, barHeight: profileBarHeight(controller: environment.controller()))
            if let navigationBar = environment.controller()?.navigationBar, let backButtonFrame = navigationBar.backButtonFrame(in: navigationBar.view), backButtonFrame.height > 0.0, backButtonFrame.midY > environment.statusBarHeight, backButtonFrame.midY < environment.navigationHeight {
                rowCenterY = backButtonFrame.midY
            }

            var contentHeight = availableSize.height
            if let snapshot = self.snapshot {
                // The band (spec §4.4): the safe insets on a phone in portrait, today's centred section column on wide
                // layouts. The header centres in it and the cards keep 16 pt inside it; the tabs keep their own insets.
                let bandInsets = profileContentBandInsets(width: availableSize.width, safeInsetLeft: environment.safeInsets.left, safeInsetRight: environment.safeInsets.right)
                let bandMinX = bandInsets.left
                let bandWidth = availableSize.width - bandInsets.left - bandInsets.right
                let hasPhoto = component.data?.peer?.smallProfileImage != nil
                if !self.didDecideInitialExpansion, component.data?.peer != nil, let controller = self.controller {
                    // Opened from a chat's avatar: start on the expanded photo when there is one and it fits; an open
                    // that pins a tab starts at rest.
                    self.didDecideInitialExpansion = true
                    let fits = profilePhotoExpansionFits(containerSize: availableSize, bandWidth: bandWidth) && !self.pinsToInitialPane && !(self.snapshot?.isMediaOnly ?? false)
                    if profileStartsExpanded(avatarInitiallyExpanded: controller.avatarInitiallyExpanded, hasPhoto: hasPhoto, fits: fits) {
                        self.isPhotoExpanded = true
                        self.motion.set(.expand, 1.0)
                    }
                }
                if (self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005) && (!hasPhoto || !profilePhotoExpansionFits(containerSize: availableSize, bandWidth: bandWidth)) {
                    // Rotation, a split resize, a photo removed — also mid-collapse: no half-expanded state is left
                    // (Review Focus 3).
                    self.collapsePhoto(animated: false, relayout: false, pass: false)
                }
                // The look over the photo, before the colours and the bar's glass are built: the photo-path open lays out
                // once, already expanded, and is lent before any pass.
                self.isOverPhoto = profilePhotoIsOver(expand: self.motion.value(.expand))
                let content = profileContent(snapshot)
                let cardWidth = max(0.0, bandWidth - ProfileHeaderMetrics.cardHorizontalInset * 2.0)
                let cardColors: ProfileInfoCardView.Colors
                let cardBackground: (CGFloat, CGFloat) -> UIColor
                if let gradient, let style = profileCardStyle(look) {
                    cardColors = ProfileInfoCardView.Colors(label: UIColor(style.label), value: UIColor(style.value), extra: UIColor(style.label), accentAction: UIColor(style.actionColor(isDestructive: false)), destructiveAction: UIColor(style.actionColor(isDestructive: true)), icon: UIColor(style.value), separator: UIColor(white: 1.0, alpha: style.separatorAlpha), highlight: UIColor(white: 1.0, alpha: 0.1), linkHighlight: UIColor(white: 1.0, alpha: 0.2))
                    // The gradient is fixed to the screen: a card's colour is the one under it on screen now; the per-scroll
                    // pass re-samples it as the card moves (`resampleCardBackgrounds`).
                    // In the club the backdrop under the cards is the dimmed one (the user's report of 2026-11-13).
                    let clubNight = self.clubCardNight
                    let colorAtScreenY: (CGFloat) -> UIColor = { y in
                        return UIColor(style.cardColor(over: profileClubDimmed(gradient.color(atY: y), night: clubNight.value)))
                    }
                    // The tabs below the cards: no background of their own (the gradient shows through), the cards' text.
                    self.controller?.setPaneLook(.colored(ProfilePaneColors(value: cardColors.value, label: cardColors.label, accent: cardColors.accentAction, destructive: cardColors.destructiveAction, separator: cardColors.separator, highlight: cardColors.highlight, card: UIColor(style.cardColor(over: gradient.bottom)))))
                    self.cardColorAtScreenY = colorAtScreenY
                    // The tabs' islands: the same colours, sampled down to the gradient's edge stop (flat below it).
                    let steps = 24
                    let locations = (0 ... steps).map { ProfileGradient.edgeY * CGFloat($0) / CGFloat(steps) }
                    self.updateIslandSource(look: look, colors: locations.map(colorAtScreenY), locations: locations, size: availableSize, transition: transition)
                    let scroll = self.pageScroller.offset
                    cardBackground = { cardMinY, y in
                        return colorAtScreenY(cardMinY - scroll + y)
                    }
                } else {
                    self.cardColorAtScreenY = nil
                    // A coloured profile pinned (the standard look): its islands stay, their source in the theme's island
                    // colour, so the switch animates their colour instead of fading them out.
                    if self.islandSourceView != nil {
                        // The coloured look's stops, so the switch animates each stop's colour.
                        let steps = 24
                        let locations = (0 ... steps).map { ProfileGradient.edgeY * CGFloat($0) / CGFloat(steps) }
                        self.updateIslandSource(look: look, colors: locations.map { _ in theme.list.itemBlocksBackgroundColor }, locations: locations, size: availableSize, transition: transition)
                    }
                    self.controller?.setPaneLook(.standard)
                    cardColors = ProfileInfoCardView.Colors(label: theme.list.itemSecondaryTextColor, value: theme.list.itemPrimaryTextColor, extra: theme.list.itemSecondaryTextColor, accentAction: theme.list.itemAccentColor, destructiveAction: theme.list.itemDestructiveColor, icon: theme.list.itemAccentColor, separator: theme.list.itemBlocksSeparatorColor, highlight: theme.list.itemHighlightedBackgroundColor, linkHighlight: theme.list.itemAccentColor.withAlphaComponent(0.2))
                    let cellColor = theme.list.itemBlocksBackgroundColor
                    cardBackground = { _, _ in
                        return cellColor
                    }
                }

                var ownerIsPremium = false
                if case let .user(user) = component.data?.peer {
                    ownerIsPremium = user.isPremium
                }
                var textContext = RowTextContext(
                    ownerIsPremium: ownerIsPremium,
                    noteEntities: (component.data?.cachedData as? CachedUserData)?.note?.entities ?? [],
                    viewerIsPremium: component.context.isPremium,
                    expandedRowIds: self.expandedRowIds
                )
                if content.infoRows.contains(.businessHours), let businessHours = (component.data?.cachedData as? CachedUserData)?.businessHours {
                    let rowContent = self.businessHoursContent ?? {
                        let rowContent = ProfileBusinessHoursRowContent()
                        rowContent.onToggleTimezone = { [weak self] in
                            guard let self else {
                                return
                            }
                            // Today's: the switch also expands a collapsed row.
                            self.businessHoursShowsLocalTime.toggle()
                            self.controller?.actionEnvironment.businessHoursShowsLocalTime = self.businessHoursShowsLocalTime
                            self.expandedRowIds.insert("businessHours")
                            self.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.35, curve: .slide)))
                        }
                        self.businessHoursContent = rowContent
                        return rowContent
                    }()
                    let isColored = gradient != nil
                    rowContent.state = ProfileBusinessHoursRowContent.State(
                        businessHours: businessHours,
                        presentationData: component.presentationData,
                        label: cardColors.label,
                        value: cardColors.value,
                        openColor: isColored ? cardColors.value : theme.list.freeTextSuccessColor,
                        closedColor: isColored ? cardColors.label : theme.list.itemDestructiveColor,
                        accent: isColored ? cardColors.value : theme.list.itemAccentColor,
                        isExpanded: self.expandedRowIds.contains("businessHours"),
                        displayLocalTimezone: self.businessHoursShowsLocalTime
                    )
                    textContext.customRows["businessHours"] = rowContent
                }
                if let location = snapshot.location {
                    let rowContent = self.locationContent ?? ProfileLocationRowContent()
                    self.locationContent = rowContent
                    let coordinates = (component.data?.cachedData as? CachedUserData)?.businessLocation?.coordinates
                    rowContent.context = component.context
                    rowContent.labelText = environment.strings.PeerInfo_Location_Label
                    rowContent.state = ProfileLocationRowContent.State(address: location.address, latitude: coordinates?.latitude, longitude: coordinates?.longitude, label: cardColors.label, value: cardColors.value)
                    textContext.customRows["location"] = rowContent
                }
                // The rows' text is built in the sentinel colours, the same in both looks; the cards draw it in `cardColors`
                // as layers whose colours animate on the look switch (`ProfileInfoRowView.tinted`).
                let infoRows = ProfileScreenComponent.infoRows(content.infoRows, rowContext: snapshot.rowContext, textContext: textContext, strings: environment.strings, colors: .textSentinels)
                var infoInteractions = Dictionary(infoRows.map { ($0.row.id, $0.interaction) }, uniquingKeysWith: { first, _ in first })
                let infoRowHeights = self.infoCardView.measure(rows: infoRows.map(\.row), width: cardWidth, context: component.context, theme: theme, colors: cardColors, transition: transition)
                let encryptionKeyImage = component.data?.encryptionKeyFingerprint.flatMap { secretChatKeyImage($0, size: CGSize(width: 24.0, height: 24.0)) }
                // The cards after the info card, as the stack draws them; their rows keep the info card's and the actions'
                // interactions.
                var actionRowActions: [String: ProfileAction] = [:]
                var stackSections: [ProfileSectionStackView.Section] = []
                self.aboutButton = content.infoRows.lazy.compactMap { row -> ProfileAboutButton? in
                    if case let .botInfo(_, button) = row {
                        return button
                    }
                    return nil
                }.first
                // The bot's balances as today's rows show them: the current balances of the revenue the account sees.
                let botBalances = ProfileScreenComponent.botBalanceText(
                    ton: component.data?.revenueStatsState?.balances.currentBalance.amount.value,
                    stars: component.data?.starsRevenueStatsState?.balances.currentBalance.amount,
                    fontSize: component.presentationData.listsFontSize.itemListBaseFontSize,
                    color: gradient != nil ? cardColors.label : theme.list.itemSecondaryTextColor,
                    dateTimeFormat: component.presentationData.dateTimeFormat
                )
                var botRowsContext = ProfileBotRowsContext(
                    context: component.context,
                    theme: theme,
                    strings: environment.strings,
                    colors: cardColors,
                    fontSize: component.presentationData.listsFontSize.itemListBaseFontSize,
                    commentColor: gradient != nil ? cardColors.label : theme.list.freeTextColor,
                    commentFontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize,
                    botName: component.data?.peer?.compactDisplayTitle ?? "",
                    tonBalance: botBalances.ton,
                    starsBalance: botBalances.stars
                )
                if snapshot.group != nil || snapshot.channel != nil, let data = component.data {
                    // A group's or a channel's Balance (both revenues as one label), a group's short list (slice 5a).
                    let tonState = data.revenueStatsState.map { (current: $0.balances.currentBalance.amount.value, overall: $0.balances.overallRevenue.amount.value) }
                    let starsState = data.starsRevenueStatsState.map { (current: $0.balances.currentBalance.amount, overall: $0.balances.overallRevenue.amount) }
                    botRowsContext.peerBalance = ProfileScreenComponent.peerBalanceText(ton: tonState, stars: starsState, fontSize: component.presentationData.listsFontSize.itemListBaseFontSize, color: gradient != nil ? cardColors.label : theme.list.itemSecondaryTextColor, dateTimeFormat: component.presentationData.dateTimeFormat)
                    if case let .shortList(_, members) = data.members {
                        botRowsContext.members = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    }
                    botRowsContext.enclosingPeer = data.peer
                    botRowsContext.presentationData = component.presentationData
                    botRowsContext.isColored = gradient != nil
                    botRowsContext.openMemberStories = { [weak controller = self.controller] memberId, sourceView in
                        controller?.memberHandler.openStories(memberId: memberId, sourceView: sourceView)
                    }
                }
                var botRowContents = self.botRowContents
                var stackFooters: [String: ProfileSectionFooter] = [:]
                // A bot's comment under the info card: a section of only that comment, at the info card's bottom. A group's
                // verification goes there too (today's comment item 800 follows the description).
                if case .verification = content.infoFooter, let verification = ProfileScreenComponent.peerVerification(component.data?.cachedData) {
                    stackSections.append(ProfileSectionStackView.Section(id: "infoFooter", header: nil, rows: [], footer: .verification(verification)))
                } else if let infoFooter = content.infoFooter, let footer = ProfileScreenComponent.botComment(infoFooter, rowsContext: botRowsContext) {
                    stackSections.append(ProfileSectionStackView.Section(id: "infoFooter", header: nil, rows: [], footer: footer))
                    stackFooters["infoFooter"] = infoFooter
                }
                for section in content.sections {
                    var rows: [ProfileInfoCardView.Row] = []
                    for row in section.rows {
                        switch row {
                        case let .action(action):
                            rows.append(contentsOf: ProfileScreenComponent.actionRows([action], encryptionKeyImage: encryptionKeyImage, strings: environment.strings, colors: .textSentinels, fontSize: component.presentationData.listsFontSize.itemListBaseFontSize))
                            actionRowActions[ProfileScreenComponent.rowId(action)] = profileActionRowAction(action)
                        case let .info(info):
                            for item in ProfileScreenComponent.infoRows([info], rowContext: snapshot.rowContext, textContext: textContext, strings: environment.strings, colors: .textSentinels) {
                                rows.append(item.row)
                                infoInteractions[item.row.id] = item.interaction
                            }
                        case .directMessagesCard:
                            // A channel's direct messages card (slice 6d): today's personal-channel row, the monoforum's.
                            if let item = self.directMessagesCardRow(id: "directMessagesCard", contents: &botRowContents, theme: theme, cardColors: cardColors, isColored: gradient != nil) {
                                rows.append(item)
                                if let interaction = profileSectionRowInteraction(row) {
                                    infoInteractions[item.id] = interaction
                                }
                            }
                        case .addToGroup, .inviteToBot, .agentProvider, .agentAddProvider, .permission, .affiliate, .botSettings, .balanceTon, .balanceStars, .peerBalance, .groupSettings, .addMembers, .member, .channelAdmins, .channelSubscribers, .memberRequests, .channelSettings:
                            if let item = ProfileScreenComponent.botSectionRow(row, rowsContext: botRowsContext, contents: &botRowContents, onToggle: { [weak self] kind, isOn in
                                self?.controller?.actionRouter.perform(.setBotPermission(kind, isOn: isOn), source: .none)
                            }) {
                                rows.append(item.row)
                                infoInteractions[item.row.id] = item.interaction
                            }
                        }
                    }
                    let sectionId = ProfileScreenComponent.sectionId(section.id)
                    var footer: ProfileSectionStackView.Footer?
                    switch section.footer {
                    case .verification:
                        footer = ProfileScreenComponent.peerVerification(component.data?.cachedData).flatMap { .verification($0) }
                    case let .some(sectionFooter):
                        footer = ProfileScreenComponent.botComment(sectionFooter, rowsContext: botRowsContext)
                        stackFooters[sectionId] = sectionFooter
                    case .none:
                        footer = nil
                    }
                    if rows.isEmpty && footer == nil {
                        continue
                    }
                    var header: String?
                    switch section.header {
                    case .permissions:
                        header = environment.strings.PeerInfo_Permissions_Title
                    case .balance:
                        header = environment.strings.PeerInfo_BotBalance_Title
                    case .none:
                        header = nil
                    }
                    stackSections.append(ProfileSectionStackView.Section(id: sectionId, header: header, rows: rows, footer: footer))
                }
                // Contents of rows that are gone are dropped.
                self.botRowContents = botRowContents.filter { key, _ in stackSections.contains(where: { $0.rows.contains(where: { $0.id == key }) }) }
                self.stackFooters = stackFooters
                self.infoInteractions = infoInteractions
                self.actionRowActions = actionRowActions

                var linkedCommunity: (peer: EnginePeer, chatCount: Int?)?
                if let linkedCommunityData = component.data?.linkedCommunityData {
                    linkedCommunity = (EnginePeer(linkedCommunityData.peer), linkedCommunityData.cachedData?.linkedPeers.count)
                }
                let leadingCards = ProfileScreenComponent.leadingCards(content, peerName: component.data?.peer?.compactDisplayTitle ?? "", strings: environment.strings, dateTimeFormat: component.presentationData.dateTimeFormat, linkedCommunity: linkedCommunity, fontSize: component.presentationData.listsFontSize.itemListBaseFontSize)
                let leadingColors = ProfileLeadingCardView.Colors(text: cardColors.value, destructive: theme.list.itemDestructiveColor, label: cardColors.label, highlight: cardColors.highlight)
                var leadingCardHeights: [CGFloat] = []
                let leadingIds = Set(leadingCards.map(\.id))
                for (id, view) in self.leadingCardViews where !leadingIds.contains(id) {
                    view.removeFromSuperview()
                    self.leadingCardViews[id] = nil
                }
                for card in leadingCards {
                    let view: ProfileLeadingCardView
                    if let current = self.leadingCardViews[card.id] {
                        view = current
                    } else {
                        view = ProfileLeadingCardView()
                        view.onTap = { [weak self] in
                            self?.controller?.actionRouter.perform(.openCommunity, source: .none)
                        }
                        self.pageContentView.insertSubview(view, aboveSubview: self.buttonsView)
                        self.leadingCardViews[card.id] = view
                    }
                    view.context = component.context
                    view.theme = theme
                    leadingCardHeights.append(view.measure(content: card.content, width: cardWidth, colors: leadingColors, transition: transition))
                }
                // The personal channel: a hosted chat-list row, after the other leading cards (today's order).
                if content.leadingCards.contains(.personalChannel), let personalChannel = component.data?.personalChannel {
                    let view = self.personalChannelCardView ?? {
                        let view = ProfilePersonalChannelCardView()
                        view.onTap = { [weak self] in
                            self?.controller?.actionRouter.perform(.openPersonalChannel, source: .none)
                        }
                        view.parentController = { [weak self] in
                            return self?.controller
                        }
                        self.pageContentView.insertSubview(view, aboveSubview: self.buttonsView)
                        self.personalChannelCardView = view
                        return view
                    }()
                    let rowTheme: PresentationTheme
                    if let current = self.personalChannelRowTheme, current.base === theme, current.colors == cardColors {
                        rowTheme = current.theme
                    } else {
                        rowTheme = profileCardTheme(base: theme, colors: cardColors, isColored: gradient != nil)
                        self.personalChannelRowTheme = (theme, cardColors, rowTheme)
                    }
                    let subscribers = personalChannel.subscriberCount.flatMap { environment.strings.Conversation_StatusSubscribers(Int32($0)) }
                    leadingCardHeights.append(view.measure(content: ProfilePersonalChannelCardView.Content(context: component.context, data: personalChannel, title: environment.strings.Profile_PersonalChannelSectionTitle, subscribers: subscribers, presentationData: component.presentationData, rowTheme: rowTheme, colors: cardColors), width: cardWidth, transition: transition))
                } else if let view = self.personalChannelCardView {
                    self.personalChannelCardView = nil
                    view.removeFromSuperview()
                }
                var input = ProfileHeaderLayoutInput(
                    width: availableSize.width,
                    rowCenterY: rowCenterY,
                    sideInsetLeft: bandInsets.left,
                    sideInsetRight: bandInsets.right,
                    nameLineCount: 1,
                    hasLevel: snapshot.level != nil,
                    buttonCount: snapshot.buttons.count,
                    cardRowHeights: infoRowHeights,
                    statusWidth: ProfileHeaderView.statusWidth(snapshot)
                )
                input.leadingCardHeights = leadingCardHeights
                // My Profile has no buttons' band (today's, slice 7b).
                input.reservesButtonsBand = !snapshot.isMyProfile

                // The pills: "when?" (a hidden last seen) and Balance (a wallet of at least 0.1 TON), as today's header.
                // Measured here for the layout (their colour does not change their size), drawn below in the header's.
                let dateTimeFormat = component.presentationData.dateTimeFormat
                var statusBadgeTitle: String?
                if profileShowsHiddenStatusBadge(isHiddenStatus: snapshot.isHiddenStatus, isPremiumDisabled: PremiumConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 }).isPremiumDisabled) {
                    let title = environment.strings.PeerInfo_HiddenStatusBadge
                    statusBadgeTitle = title
                    input.statusBadgeSize = ProfileHeaderPillView.measure(ProfileHeaderView.statusBadgeText(title, color: .white), style: ProfileHeaderPillView.statusBadgeStyle)
                }
                var balanceAmount: String?
                let balanceTitle = environment.strings.Wallet_Send_Balance("").string.trimmingCharacters(in: .whitespacesAndNewlines)
                if profileShowsWalletBalance(balanceNano: snapshot.walletBalanceNano), let balance = snapshot.walletBalanceNano {
                    let amount = formatTonAmountText(balance, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 2)
                    balanceAmount = amount
                    input.balancePillSize = ProfileHeaderPillView.measure(ProfileHeaderView.balanceContent(title: balanceTitle, amount: amount, decimalSeparator: dateTimeFormat.decimalSeparator, color: .white, iconColor: .white), style: ProfileHeaderPillView.balanceStyle)
                }

                // The music island (slice 8b): the profile's track, measured for the header's band. None on a media-only page.
                var musicContent: ProfileMusicIslandView.Content?
                if !snapshot.isMediaOnly, self.controller?.musicHandler?.track != nil, let track = self.controller?.musicHandler?.displayTrack {
                    let content = View.musicContent(track, strings: environment.strings)
                    musicContent = content
                    input.musicIslandWidth = ProfileMusicIslandView.measure(content)
                }

                let nameLines = ProfileHeaderView.nameLines(snapshot: snapshot, maxWidth: profileHeaderLayout(input).nameMaxWidth)
                input.nameLineCount = nameLines.lines.count
                let layout = profileHeaderLayout(input)

                var colors: ProfileHeaderView.Colors
                let ink: UIColor
                if let gradient, case let .colorful(backdrop) = look {
                    let status = profileStatusColor(backdrop)
                    let levelY = layout.levelFrame?.midY ?? layout.statusCenterY
                    colors = ProfileHeaderView.Colors(name: .white, status: UIColor(status.color, alpha: status.alpha), premiumBadge: .white, levelBackground: .white, levelForeground: UIColor(gradient.color(atY: levelY)), pillFill: UIColor(white: 1.0, alpha: 0.2), pillText: .white, pillIcon: UIColor(white: 1.0, alpha: 0.3), pillGlass: .glass(tint: UIColor(gradient.color(atY: layout.statusBadgeFrame?.midY ?? layout.statusCenterY)).withAlphaComponent(0.55), isDark: theme.overallDarkAppearance))
                    ink = .white
                } else {
                    colors = ProfileHeaderView.Colors(name: theme.list.itemPrimaryTextColor, status: theme.list.itemSecondaryTextColor, premiumBadge: theme.list.itemAccentColor, levelBackground: theme.list.itemCheckColors.fillColor, levelForeground: theme.list.itemCheckColors.foregroundColor, pillFill: theme.list.itemBlocksBackgroundColor, pillText: theme.list.itemPrimaryTextColor, pillIcon: theme.list.itemAccentColor, pillGlass: .glass(tint: nil, isDark: theme.overallDarkAppearance))
                    ink = theme.list.itemPrimaryTextColor
                }
                if self.isOverPhoto {
                    // Over the expanded photo the level is white with its number cut out (today's).
                    colors.levelBackground = .white
                    colors.levelForeground = .clear
                }
                var pills = ProfileHeaderView.Pills()
                if let statusBadgeTitle {
                    pills.statusBadge = (ProfileHeaderView.statusBadgeText(statusBadgeTitle, color: colors.pillText), statusBadgeTitle)
                }
                // The balance pill is the page's, in the music island's row (`updateBalancePill`).
                let balance = balanceAmount.map { amount in
                    (content: ProfileHeaderView.balanceContent(title: balanceTitle, amount: amount, decimalSeparator: dateTimeFormat.decimalSeparator, color: colors.pillText, iconColor: colors.pillIcon), accessibilityLabel: environment.strings.Wallet_Send_Balance(amount).string)
                }

                self.restColors = (colors.name, colors.status, gradient.flatMap { UIColor($0.top, alpha: 0.55) })
                // The collapsed title's room between the bar's keys: the wider of the open tab's two key sets (J
                // `9fb76143c7`); on iPhone Duo the bar's column takes the icons.
                let titleSets = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: self.paneContainer?.currentPaneKey, isSelecting: self.controller?.selection.isSelectingItems ?? false, hasSavedMessageTags: component.data?.hasSavedMessageTags ?? false, canEdit: snapshot.canEdit && !self.isEditing, isEditing: self.isEditing, isReordering: self.controller?.selection.isReordering ?? false, canEditBotPreviews: self.canEditBotPreviews, isOwnStories: self.isOwnStories))
                let titleRowButtonCount = peerInfoNavigationTitleRowButtonCount(titleSets, iconsInSideColumn: environment.sideColumnNavigationButtonFrame != nil)
                let titleMaxWidth = profileTitleMaxWidth(bandWidth: bandWidth, rowButtonCount: titleRowButtonCount)
                transition.setFrame(view: self.headerView, frame: CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: layout.contentBottom)))
                // A Saved sub-chat's header shows the saved peer (today's `savedMessagesPeer ?? peer`, slice 7a).
                self.headerView.update(context: component.context, peer: component.data?.savedMessagesPeer ?? component.data?.peer, snapshot: snapshot, nameLines: nameLines, layout: layout, bandMinX: bandMinX, bandWidth: bandWidth, titleMaxWidth: titleMaxWidth, colors: colors, pills: pills, theme: theme, strings: environment.strings, transition: transition)
                self.applyAvatarUpload()
                self.headerView.updateStoryRing(self.isEditing ? nil : self.storyRing, colors: profileStoryRingColors(context: component.context, theme: theme, peer: component.data?.peer), isLoading: self.isLoadingStories, transition: transition)
                // The rest geometry the per-scroll pass reads (`applyHeaderMotion`). The island: the screen's cutout, else a
                // status-bar pill just above the screen's top where the page reaches it (spec §4.4).
                let island = profileIslandRect(cutout: environment.deviceMetrics.cutoutFrame, statusBarHeight: environment.statusBarHeight, reachesScreenTop: !(environment.controller()?._presentedInModal ?? false), bandMinX: bandMinX, bandWidth: bandWidth)
                let restGeometry = ProfileCollapseInput(
                    scroll: 0.0,
                    rowCenterY: rowCenterY,
                    header: layout,
                    bandMinX: bandMinX,
                    bandWidth: bandWidth,
                    nameLineCount: nameLines.lines.count,
                    nameRestCenter: self.headerView.nameRestCenter,
                    island: island,
                    nameWidth: ProfileHeaderView.titleWidth(snapshot, fontSize: ProfileCollapseMetrics.nameFontSize),
                    titleNameWidth: ProfileHeaderView.titleWidth(snapshot, fontSize: ProfileCollapseMetrics.titleNameFontSize),
                    statusWidth: ProfileHeaderView.statusWidth(snapshot),
                    titleStatusWidth: ProfileHeaderView.statusWidth(snapshot, fontSize: ProfileCollapseMetrics.titleStatusFontSize),
                    titleMaxWidth: titleMaxWidth,
                    titleRoomWidth: profileTitleRoomWidth(bandWidth: bandWidth, rowButtonCount: titleRowButtonCount)
                )
                self.headerView.restGeometry = restGeometry
                self.screenCornerRadius = environment.deviceMetrics.screenCornerRadius
                self.photoCanExpand = hasPhoto && profilePhotoExpansionFits(containerSize: availableSize, bandWidth: bandWidth)
                self.photoView.accessibilityLabel = environment.strings.Privacy_ProfilePhoto
                self.photoView.updateStories(self.photoStoryParams(peer: component.data?.peer))
                let reachesScreenTop = !(environment.controller()?._presentedInModal ?? false)
                self.photoView.update(context: component.context, peer: component.data?.peer, width: bandWidth, statusBarHeight: environment.statusBarHeight, cutoutBottom: reachesScreenTop ? environment.deviceMetrics.cutoutFrame?.maxY : nil, isExpanded: self.isPhotoExpanded)
                self.updateAvatarHasMenu()
                self.photoView.listContainer?.view.isUserInteractionEnabled = self.isPhotoExpanded
                let restCollapse = profileCollapse(restGeometry)
                let collapsedScroll = restCollapse.collapsedScroll
                let hiddenScroll = restCollapse.hiddenScroll
                self.collapsedScroll = collapsedScroll
                self.hiddenScroll = hiddenScroll

                // The buttons' band only (the circles and their labels), so the header under it keeps its touches.
                let bandMinY = layout.buttonFrames.map(\.minY).min() ?? layout.contentBottom
                let bandMaxY = max(layout.buttonFrames.map(\.maxY).max() ?? bandMinY, layout.buttonLabelCenterY + ProfileActionButtonsView.labelHeight / 2.0)
                let buttonsBand = CGRect(x: 0.0, y: bandMinY, width: availableSize.width, height: layout.buttonFrames.isEmpty ? 0.0 : bandMaxY - bandMinY)
                transition.setFrame(view: self.buttonsView, frame: buttonsBand)
                self.buttonsView.update(kinds: snapshot.buttons, frames: layout.buttonFrames.map { $0.offsetBy(dx: 0.0, dy: -bandMinY) }, columnWidth: layout.buttonColumnWidth, labelCenterY: layout.buttonLabelCenterY - bandMinY, ink: ink, tint: { frame in
                    guard let gradient else {
                        return nil
                    }
                    return UIColor(gradient.color(atY: bandMinY + frame.midY), alpha: 0.55)
                }, isDark: theme.overallDarkAppearance, strings: environment.strings, size: buttonsBand.size, transition: transition)
                self.updateMusicIsland(frame: layout.musicIslandFrame, content: musicContent, gradient: gradient, ink: ink, theme: theme, strings: environment.strings, transition: transition)
                self.updateBalancePill(frame: layout.balancePillFrame, balance: balance, gradient: gradient, isDark: theme.overallDarkAppearance, transition: transition)

                for (index, card) in leadingCards.enumerated() where index < layout.leadingCardFrames.count {
                    guard let view = self.leadingCardViews[card.id] else {
                        continue
                    }
                    let frame = layout.leadingCardFrames[index]
                    transition.setFrame(view: view, frame: frame)
                    view.update(size: frame.size, background: { cardBackground(frame.minY, $0) }, transition: transition)
                }
                if let view = self.personalChannelCardView, let frame = layout.leadingCardFrames.last, layout.leadingCardFrames.count == leadingCards.count + 1 {
                    transition.setFrame(view: view, frame: frame)
                    view.update(size: frame.size, background: { cardBackground(frame.minY, $0) }, transition: transition)
                }

                var contentBottom = layout.contentBottom
                if let cardFrame = layout.cardFrame {
                    self.infoCardView.isHidden = false
                    transition.setFrame(view: self.infoCardView, frame: cardFrame)
                    self.infoCardView.update(size: cardFrame.size, background: { cardBackground(cardFrame.minY, $0) }, colors: cardColors, transition: transition)
                } else {
                    self.infoCardView.isHidden = true
                }
                // The cards after the info card, from its bottom (or the last card's above, or the buttons'): the first
                // one 16 pt below it (99 pt below the buttons' top when there is no card), a comment at the bottom of
                // the card above it.
                if !stackSections.isEmpty {
                    let anchorY = layout.contentBottom - ProfileHeaderMetrics.contentBottomSpacing
                    let firstCardMinY: CGFloat
                    if let cardFrame = layout.cardFrame {
                        firstCardMinY = cardFrame.maxY + ProfileScreenComponent.cardSpacing
                    } else if let lastLeadingFrame = layout.leadingCardFrames.last {
                        firstCardMinY = lastLeadingFrame.maxY + ProfileScreenComponent.cardSpacing
                    } else {
                        firstCardMinY = (layout.buttonFrames.first?.minY ?? layout.contentBottom) + ProfileHeaderMetrics.cardBelowButtonsTop
                    }
                    let footerStyle = ProfileSectionStackView.FooterStyle(color: gradient != nil ? cardColors.label : theme.list.freeTextColor, fontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize, linkHighlightColor: cardColors.linkHighlight)
                    let stackHeight = self.sectionStackView.measure(sections: stackSections, width: cardWidth, firstCardGap: firstCardMinY - anchorY, cardSpacing: ProfileScreenComponent.cardSpacing, context: component.context, theme: theme, footerStyle: footerStyle, colors: cardColors, transition: transition)
                    let stackFrame = CGRect(x: bandMinX + ProfileHeaderMetrics.cardHorizontalInset, y: anchorY, width: cardWidth, height: stackHeight)
                    self.sectionStackView.isHidden = false
                    transition.setFrame(view: self.sectionStackView, frame: stackFrame)
                    self.sectionStackView.update(background: { cardBackground(stackFrame.minY, $0) }, colors: cardColors, transition: transition)
                    contentBottom = max(contentBottom, stackFrame.maxY + ProfileHeaderMetrics.contentBottomSpacing)
                } else {
                    self.sectionStackView.isHidden = true
                }

                var panesMaxY: CGFloat?

                // Today's birthday confetti: decided once, on the first data with a birthday; played 0.3 s later when it
                // is today, from the birthday row (today's looks up row 400, which never matches the birthday row).
                if let birthday = (component.data?.cachedData as? CachedUserData)?.birthday {
                    let decision = profileBirthdayConfettiDecision(hasBirthday: true, isToday: hasBirthdayToday(birthday: birthday), alreadyDecided: self.birthdayConfettiDecided, isOwnProfile: component.data?.peer?.id == component.context.account.peerId)
                    if decision.decides {
                        self.birthdayConfettiDecided = true
                        if decision.plays {
                            self.playBirthdayConfetti(context: component.context, birthday: birthday, attempt: 0)
                        }
                    }
                }

                if let controller = environment.controller() as? ProfileScreen, let data = component.data, !data.availablePanes.isEmpty, let containerLayout = controller.validLayout {
                    let paneContainer = self.ensurePaneContainer(component: component, controller: controller)
                    // The container made in this layout missed the look's block above (a no-op when it already has it).
                    paneContainer.updateIslandBackgroundSource(self.islandSourceView, transition: .immediate)
                    // The islands' corner masks paint the page's colour: plain while a standard profile's tabs are pinned.
                    // They fade with the backdrop as a chat tab's wallpaper is revealed (`applyChatWallpaperReveal`).
                    self.islandMaskBaseColor = pageIsPlain ? theme.list.plainBackgroundColor : nil
                    paneContainer.updateIslandMaskColor(self.islandMaskBaseColor.map { $0.withMultipliedAlpha(1.0 - self.currentChatWallpaperReveal()) }, transition: self.isSwitchingLook ? transition.containedViewLayoutTransition : .immediate)
                    let paneFrame = CGRect(x: 0.0, y: contentBottom, width: availableSize.width, height: max(0.0, availableSize.height - environment.navigationHeight))
                    // The host sits at the content's origin and spans the container, which keeps its page coordinates.
                    self.paneHostNode.frame = CGRect(x: 0.0, y: 0.0, width: availableSize.width, height: paneFrame.maxY)
                    // Hidden while editing, after their fade out (`fadeGlassHosts`).
                    paneContainer.view.isHidden = self.isEditing && !self.isFadingOut(paneContainer.view)
                    paneContainer.headerContainer.isHidden = self.isEditing && !self.isFadingOut(paneContainer.headerContainer)
                    transition.setFrame(view: paneContainer.view, frame: paneFrame)
                    transition.setFrame(view: paneContainer.headerContainer, frame: paneFrame)
                    let sideInsets = peerInfoSideInsets(layout: containerLayout)
                    paneContainer.stripInsets = (sideInsets.stripLeft, sideInsets.stripRight)
                    self.updateSelectionPanel(paneContainer: paneContainer, selection: controller.selection, containerLayout: containerLayout, paneSize: paneFrame.size, presentationData: component.presentationData, transition: transition.containedViewLayoutTransition)
                    var bottomInset = containerLayout.intrinsicInsets.bottom
                    if let selectionPanelNode = paneContainer.selectionPanelNode {
                        bottomInset = max(bottomInset, selectionPanelNode.bounds.height)
                    }
                    let paneNavigationHeight = self.updatePaneNavigationContent(paneContainer.currentPane?.node.navigationContentNode, controller: controller, layout: containerLayout, sideInsets: sideInsets, defaultHeight: environment.navigationHeight, transition: transition.containedViewLayoutTransition)
                    self.paneParams = PaneParams(navigationHeight: environment.navigationHeight, paneNavigationHeight: paneNavigationHeight, areTabsHidden: self.appliedNavigationContentNode != nil, topInset: environment.navigationHeight, bottomInset: bottomInset, sideInset: sideInsets.paneSideInset, deviceMetrics: environment.deviceMetrics, presentationData: controller.panePresentationData(base: component.presentationData), data: data)
                    // The page ends with the container filling the screen under the bar: the furthest scroll pins it there.
                    panesMaxY = paneFrame.maxY
                    if self.isEditing {
                        // Hidden tabs have no pin, so `updatePaneContainer` leaves the keys: edit mode's are set here.
                        self.headerView.panePinnedFraction = 0.0
                        controller.barKeys.update(paneKey: paneContainer.currentPaneKey, isSelecting: false, isReordering: false, hasSavedMessageTags: data.hasSavedMessageTags, canEdit: false, isEditing: true, canEditBotPreviews: false, canPostStories: false, pinnedFraction: 0.0, buttonColor: controller.navigationButtonColor, animated: controller.didAppear)
                    }
                } else {
                    // No tabs, whether a container was ever made or not (a contact with nothing shared has none): no
                    // tab's keys, and Edit, X and the checkmark from here, as `updatePaneContainer` needs tabs.
                    if let paneContainer = self.paneContainer {
                        paneContainer.view.isHidden = true
                        paneContainer.headerContainer.isHidden = true
                    }
                    self.paneParams = nil
                    self.headerView.panePinnedFraction = 0.0
                    if let controller = self.controller {
                        controller.barKeys.update(paneKey: nil, isSelecting: false, isReordering: false, hasSavedMessageTags: false, canEdit: self.canOfferEdit, isEditing: self.isEditing, canEditBotPreviews: false, canPostStories: self.canPostStories, pinnedFraction: 0.0, buttonColor: controller.navigationButtonColor, animated: controller.didAppear)
                    }
                }

                // Every page can scroll to a release's stop, as the prototype's (`profileContentHeight`).
                contentHeight = profileContentHeight(contentBottom: contentBottom, panesMaxY: panesMaxY, viewportHeight: availableSize.height, collapsedScroll: collapsedScroll, hiddenScroll: hiddenScroll)

                self.headerView.isHidden = false
                self.buttonsView.isHidden = false

                // Edit mode (slice 3a, Decision 2): the avatar at rest, the fields at the name's place, the edit cards
                // after them; the rest of the page hidden under them.
                if self.isEditing, let session = self.editSession {
                    let editBottom = self.layOutEditing(component: component, snapshot: snapshot, session: session, theme: theme, strings: environment.strings, nameTop: self.headerView.nameRestFrame.minY, bandMinX: bandMinX, cardWidth: cardWidth, cardColors: cardColors, cardBackground: cardBackground, isColored: gradient != nil, transition: transition)
                    contentHeight = max(availableSize.height, editBottom + ProfileHeaderMetrics.contentBottomSpacing)
                } else {
                    self.removeEditViews()
                }
                self.applyRestVisibility()
                self.applyPinnedContentAlpha(transition: .immediate)
            } else {
                self.headerView.restGeometry = nil
                self.headerView.isHidden = true
                self.buttonsView.isHidden = true
                self.infoCardView.isHidden = true
                self.sectionStackView.isHidden = true
                for view in self.leadingCardViews.values {
                    view.removeFromSuperview()
                }
                self.leadingCardViews = [:]
                self.personalChannelCardView?.removeFromSuperview()
                self.personalChannelCardView = nil
            }

            // Through the switch's transition too (under the backdrop, it shows where the page overscrolls).
            (self.isSwitchingLook ? transition : .immediate).setBackgroundColor(view: self, color: gradient.flatMap { UIColor($0.bottom) } ?? pageColor)
            // The soft edge: F's 172 pt band with its erfc edge at 108 pt (σ 18), rebased on the row centre: opaque to
            // R − 14, half at R + 22, clear by R + 58; the page's top colour at 85 %.
            self.pocketHeight = rowCenterY + 58.0
            self.navigationHeight = environment.navigationHeight
            // Applied with the reveal below (`applyChatWallpaperReveal`), which fades it on a pinned chat tab.
            self.pageLayoutSize = availableSize
            self.pocketContent = (gradient.flatMap { UIColor($0.top) } ?? pageColor, CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: self.pocketHeight)))
            transition.setFrame(view: self.backdropView, frame: CGRect(origin: CGPoint(), size: availableSize))
            self.backdropView.update(size: availableSize, look: look, pageColor: pageColor, transition: self.isSwitchingLook ? transition : .immediate)
            // The chat tabs' wallpaper covers the screen under the backdrop while a chat pane exists, ready or loading (one
            // animating out is still loaded); with none left it goes, and the next chat pane makes a new one.
            if let chatWallpaper = self.chatWallpaper {
                if let paneContainer = self.paneContainer, paneContainer.loadedPaneKeys.contains(where: { $0.isChat }) {
                    transition.setFrame(view: chatWallpaper.view, frame: CGRect(origin: CGPoint(), size: availableSize))
                    chatWallpaper.update(size: availableSize, transition: transition.containedViewLayoutTransition)
                } else {
                    chatWallpaper.view.removeFromSuperview()
                    self.chatWallpaperEdge?.view.removeFromSuperview()
                    self.chatWallpaperEdge = nil
                    self.chatWallpaper = nil
                }
            }
            // The page's backdrop and everything painted in its colour give way to the chat tabs' wallpaper on a pinned
            // chat tab: over the pin's switch (0.3 s), at once while a swipe drives it.
            let reveal = self.currentChatWallpaperReveal()
            let revealFrom = self.chatRevealLatch.applied
            self.applyChatWallpaperReveal(reveal, transition: self.isSwitchingLook ? transition : self.chatRevealTransition(to: reveal))

            self.hasGradient = gradient != nil
            self.shownGradient = gradient
            if let gradient {
                self.ownGlass = .tinted(UIColor(gradient.top, alpha: 0.55))
            } else {
                self.ownGlass = .plain
            }
            if let controller = environment.controller() as? ProfileScreen {
                if self.isSwitchingLook && !transition.animation.isImmediate {
                    controller.fadeAppearance(to: self.barGlass, duration: ProfileScreenComponent.lookSwitchDuration, readaptsGlass: profileLookSwitchReadaptsGlass(pageIsPlain: pageIsPlain, revealFrom: revealFrom, revealTo: reveal))
                } else {
                    controller.updateAppearance(glass: self.barGlass, animated: false)
                }
            }

            let contentSize = CGSize(width: availableSize.width, height: contentHeight)
            if self.pageScroller.contentHeight != contentSize.height {
                self.isUpdating = true
                self.pageScroller.contentHeight = contentSize.height
                self.isUpdating = false
            }
            self.pageContentView.center = CGPoint(x: contentSize.width / 2.0, y: contentSize.height / 2.0)
            self.pageContentView.bounds = CGRect(origin: CGPoint(x: 0.0, y: self.pageContentView.bounds.minY), size: contentSize)
            // A pinned page stays pinned across any relayout that moves the tabs: a size change (rotation, fold, split
            // view), or a card above that arrives or grows (business hours, a channel loading after the first layout).
            let pinnedOffset = self.pinnedOffset()
            // Edit mode (slice 3a, Task 4): the page scrolls clear of the keyboard. The keyboard covers the bottom safe area
            // too, and the page reserves none of its own, so the inset is the keyboard's whole height.
            let keyboardInset = self.isEditing ? environment.inputHeight : 0.0
            if self.isEditing {
                // Before the inset moves the page's end in: the page rides down with the keyboard (the scroller clamps an
                // idle offset past a new end at once, which would snap it).
                let maxOffset = max(0.0, contentHeight + keyboardInset - availableSize.height)
                if self.pageScroller.offset > maxOffset {
                    self.setEditOffset(maxOffset, transition: transition)
                }
            }
            if self.pageScroller.bottomInset != keyboardInset {
                self.isUpdating = true
                self.pageScroller.bottomInset = keyboardInset
                self.isUpdating = false
            }
            // VoiceOver's focus scrolls a page element out from under the bar, the keyboard or the home indicator.
            self.pageScroller.accessibilityVisibleInsets = UIEdgeInsets(top: environment.navigationHeight, left: 0.0, bottom: max(keyboardInset, environment.safeInsets.bottom), right: 0.0)
            if self.isEditing {
                self.keepFocusedEditFieldVisible(force: false, transition: transition)
            } else if previousViewportSize.width > 0.0, previousViewportSize != availableSize || previousPinnedOffset != pinnedOffset, !self.pinsToInitialPane, !self.isLentToExpansion {
                let offset = profileContentOffsetAfterRelayout(offset: previousOffset, previousPinnedOffset: previousPinnedOffset, pinnedOffset: pinnedOffset, maxOffset: contentHeight - availableSize.height)
                if abs(offset - self.pageScroller.offset) > CGFloat.ulpOfOne {
                    self.pageScroller.haltMotion()
                    self.isUpdating = true
                    self.pageScroller.setOffset(offset, notifies: false)
                    self.isUpdating = false
                }
            }
            self.updatePaneContainer(transition: transition.containedViewLayoutTransition)
            // Again for a page without tabs, which `updatePaneContainer` leaves at once.
            self.updateStatusBarStyle()
            if let controller = self.controller, let containerLayout = controller.validLayout {
                self.updateSearch(search: controller.search, layout: containerLayout, navigationHeight: environment.navigationHeight, presentationData: component.presentationData, transition: transition)
            }
            if self.pinsToInitialPane, let pinnedOffset = self.pinnedOffset() {
                self.pinsToInitialPane = false
                self.pageScroller.haltMotion()
                self.isUpdating = true
                self.pageScroller.setOffset(pinnedOffset, notifies: false)
                self.isUpdating = false
                self.switchesLookAtOnce = true
                self.updatePaneContainer(transition: .immediate)
                self.switchesLookAtOnce = false
            }
            // A media-only page (slice 7a, review I2) holds at its stop: the tabs' pin, or without tabs the collapsed
            // header's (today's header is collapsed whatever the offset, PHN:654-660); it never scrolls.
            if self.snapshot?.isMediaOnly == true, !self.isEditing, !self.isLentToExpansion {
                if self.pageScroller.isScrollEnabled {
                    self.pageScroller.isScrollEnabled = false
                }
                let stop = self.pinnedOffset() ?? self.collapsedScroll
                if abs(self.pageScroller.offset - stop) > CGFloat.ulpOfOne {
                    self.pageScroller.haltMotion()
                    self.isUpdating = true
                    self.pageScroller.setOffset(stop, notifies: false)
                    self.isUpdating = false
                    self.updatePaneContainer(transition: .immediate)
                }
            }
            self.applyHeaderMotion(afterLayout: true)

            return availableSize
        }

        /// The cards' colour over the screen-fixed gradient at the page's current offset. A card re-samples while any of
        /// it lies over the gradient's band, once more as it leaves it, and after every layout (`force`).
        private func resampleCardBackgrounds(scroll: CGFloat, force: Bool, writer: ProfileMotionWriter = ProfileMotionWriter(.apply)) {
            // A tick of a baked motion writes no colours (the bake does).
            guard writer.isApplying || writer.isRecording else {
                return
            }
            if writer.isApplying {
                self.lastCardResampleScroll = scroll
            }
            guard let colorAtScreenY = self.cardColorAtScreenY else {
                return
            }
            var cards: [UIView] = Array(self.leadingCardViews.values)
            if let view = self.personalChannelCardView {
                cards.append(view)
            }
            cards.append(contentsOf: [self.infoCardView, self.sectionStackView])
            if let view = self.editFieldsView {
                cards.append(view)
            }
            if let view = self.editNoteCardView {
                cards.append(view)
            }
            if let view = self.editCommunityCardView {
                cards.append(view)
            }
            cards.append(contentsOf: Array(self.editActionCardViews.values))
            for card in cards where !card.isHidden && card.superview != nil {
                let minY = card.frame.minY - scroll
                let key = ObjectIdentifier(card)
                if writer.isApplying {
                    if !self.cardResample.needsResample(key, minY: minY, force: force) {
                        continue
                    }
                } else {
                    // A bake records every vertex (a key recorded at some only is dropped) and parks the card's colours at
                    // its destination: the next apply samples it again.
                    self.cardResample.forget(key)
                }
                let background: (CGFloat) -> UIColor = { y in
                    return colorAtScreenY(minY + y)
                }
                if let card = card as? ProfileInfoCardView {
                    card.updateBackground(background, writer: writer)
                } else if let card = card as? ProfileSectionStackView {
                    card.updateBackground(background, writer: writer)
                } else if let card = card as? ProfileLeadingCardView {
                    card.updateBackground(background, writer: writer)
                } else if let card = card as? ProfilePersonalChannelCardView {
                    card.updateBackground(background, writer: writer)
                } else if let card = card as? ProfileEditFieldsView {
                    card.updateBackground(background, writer: writer)
                } else if let card = card as? ProfileEditCardView {
                    card.updateBackground(background, writer: writer)
                }
            }
        }

        /// The per-scroll pass (slice 2a): the header from `profileCollapse` at the page's offset, without layout, text
        /// measuring or implicit animations. Held while the expansion has the header's views.
        /// VoiceOver's focus on a tab's element at `rect` (this view's coordinates) off the screen pins the tabs, without
        /// animation (today's `ensurePaneRectVisible`), unless the page holds still or a finger drags it.
        private func pinForPaneFocus(rectInView rect: CGRect) {
            guard self.pageScroller.isScrollEnabled, !self.pageScroller.isDragging, let pinnedOffset = self.pinnedOffset() else {
                return
            }
            if profilePaneRectNeedsPinning(rectInScreen: rect, viewBounds: self.bounds), self.pageScroller.offset < pinnedOffset - CGFloat.ulpOfOne {
                self.pageScroller.haltMotion()
                self.pageScroller.setOffset(pinnedOffset)
            }
        }

        /// The page's motion state now: its offset and the photo's expansion (plan 3).
        private func currentMotionState() -> ProfileMotionState {
            return ProfileMotionState(offset: self.pageScroller.offset, expand: self.motion.value(.expand))
        }

        /// The open tab's pinned fraction at `offset`: 1 at the pin, 0 from 32 pt before it (C §3.3), as
        /// `updatePaneContainer` sets it; the stored value where that sets none (no tabs, edit mode).
        private func panePinnedFraction(offset: CGFloat) -> CGFloat {
            guard !self.isEditing, self.paneContainer != nil, self.paneParams != nil, let pinnedOffset = self.pinnedOffset() else {
                return self.headerView.panePinnedFraction
            }
            let expansionDistance: CGFloat = 32.0
            let delta = max(0.0, min(pinnedOffset - offset, expansionDistance))
            return 1.0 - delta / expansionDistance
        }

        /// An input of the header's pass changed outside a layout (the open tab's status, the story viewer's avatar): a
        /// bake records the running motion again with it, or its events alone would leave the old values playing.
        private func headerInputsChanged() {
            if self.headerBake.isBaked, !self.pageScroller.isDragging, !self.isLentToExpansion {
                self.headerBake.rebake()
            }
            self.applyHeaderMotion()
        }

        private func applyHeaderMotion(afterLayout: Bool = false) {
            let state = self.currentMotionState()
            if self.headerBake.isBaked {
                if self.pageScroller.isDragging {
                    // A finger owns the page: a drag applies per frame.
                    self.endHeaderBake()
                } else if self.pageFlight == nil, let offset = self.bakedOffset, abs(offset - state.offset) > 0.01 {
                    // The page moved at once under a baked photo motion: the offset held at its new value.
                    self.bakeMotion()
                } else if afterLayout {
                    // A layout changed the pass's functions: the running timeline recorded again.
                    self.headerBake.rebake()
                }
            }
            self.applyHeaderMotion(state: state, writer: ProfileMotionWriter(self.headerBake.isBaked ? .events : .apply), afterLayout: afterLayout)
        }

        // MARK: - The header baked on the page's motion (render-server motion, plan 3)

        /// The header's pass recorded on each flight of the page and each run of the photo's spring.
        private lazy var headerBake: ProfileHeaderBake = {
            let bake = ProfileHeaderBake(pass: { [weak self] state, writer in
                self?.applyHeaderMotion(state: state, writer: writer)
            })
            // The gifts' drops, recorded by the same pass, install and end with the header (the gifts' baked motion).
            bake.onInstall = { [weak self] _ in
                self?.giftOrbits?.installMotion()
            }
            bake.onRemove = { [weak self] isLeftToFinish in
                self?.giftOrbits?.endMotion(isLeftToFinish: isLeftToFinish)
            }
            return bake
        }()
        /// The page's running flight (`.keyframe`), and whether a touch braked it.
        private var pageFlight: ScrollFlight?
        private var pageFlightWasBraked = false
        /// The photo's spring as baked, while it runs (kept across the flight's re-bakes so they share its vertices).
        private var bakedExpand: MotionTimeline?
        /// The offset held by a bake of the photo's spring alone.
        private var bakedOffset: CGFloat?

        private func layerNow() -> CFTimeInterval {
            return self.pageScroller.contentView.layer.convertTime(CACurrentMediaTime(), from: nil)
        }

        /// The photo's spring from now, while it runs (its channel's value, velocity, target and spring).
        private func expandTimeline(beginTime: CFTimeInterval) -> MotionTimeline? {
            guard self.motion.isRunning(.expand), let spring = self.motion.spring(.expand) else {
                return nil
            }
            let bounce = self.motion.isReducingMotion ? 0.0 : CGFloat(spring.bounce)
            return MotionTimeline.spring(from: self.motion.value(.expand), velocity: self.motion.velocity(.expand), to: self.motion.target(.expand), spring: ScrollSpring(duration: spring.duration, bounce: bounce), beginTime: beginTime, landing: 0.0005)
        }

        /// Bakes the header on what moves now: the page's flight, the photo's spring, or both as one timeline.
        /// `heldFlight`: the page's last flight (a brake's cut, whose last frames the content still plays) in place of an
        /// offset held where it rests.
        private func bakeMotion(heldFlight: MotionTimeline? = nil) {
            // Lent to the chat's expansion, the header's views are the expansion's (the pass records nothing then).
            guard !self.isLentToExpansion else {
                return
            }
            let now = self.layerNow()
            if self.motion.isRunning(.expand) {
                if self.bakedExpand == nil {
                    self.bakedExpand = self.expandTimeline(beginTime: now)
                }
            } else {
                self.bakedExpand = nil
            }
            let offsetTimeline: MotionTimeline
            if let flight = self.pageFlight {
                offsetTimeline = flight.timeline
                self.bakedOffset = nil
            } else if let heldFlight, let rest = heldFlight.finalState.first {
                offsetTimeline = heldFlight
                self.bakedOffset = rest
            } else {
                offsetTimeline = MotionTimeline.constant(self.pageScroller.offset, beginTime: now)
                self.bakedOffset = self.pageScroller.offset
            }
            let expandTimeline = self.bakedExpand ?? MotionTimeline.constant(self.motion.value(.expand), beginTime: now)
            let timeline = MotionTimeline.combine([offsetTimeline, expandTimeline])
            if timeline.vertices.count < 2 {
                self.endHeaderBake()
            } else {
                #if DEBUG
                let bakeStart = CACurrentMediaTime()
                #endif
                self.headerBake.bake(timeline)
                #if DEBUG
                if Self.debugLogsBakes {
                    NSLog("PROFILE-BAKE vertices=%ld duration=%.3f ms=%.2f drops_ms=%.2f", timeline.vertices.count, timeline.duration, (CACurrentMediaTime() - bakeStart) * 1000.0, self.giftOrbits?.debugTakeMotionMilliseconds() ?? 0.0)
                }
                #endif
            }
        }

        #if DEBUG
        /// The bake's cost (plan 3's review I2): `TG_PROFILE_BAKE_LOG=1` logs each bake's vertices and main-thread time, and
        /// the gifts' drops' share of it (`drops_ms`).
        private static let debugLogsBakes = ProcessInfo.processInfo.environment["TG_PROFILE_BAKE_LOG"] == "1"
        #endif

        private func endHeaderBake() {
            self.bakedExpand = nil
            self.bakedOffset = nil
            self.headerBake.end(at: self.currentMotionState())
        }

        private func pageFlightChanged(_ flight: ScrollFlight?) {
            if let flight {
                if self.pageFlight == nil {
                    self.pageFlightWasBraked = false
                }
                self.pageFlight = flight
                self.bakeMotion()
                return
            }
            let ended = self.pageFlight
            let wasBraked = self.pageFlightWasBraked
            self.pageFlight = nil
            self.pageFlightWasBraked = false
            if self.motion.isRunning(.expand), !self.pageScroller.isDragging {
                // A touch does not stop the photo's spring: it plays on with the page held where it rests, after a
                // brake on the braked flight's last frames.
                self.bakeMotion(heldFlight: wasBraked ? ended?.timeline : nil)
            } else if self.headerBake.isBaked {
                // A brake's cut plays on to the stop with the content (removed, the screen-fixed header would be at the
                // stop a frame early: tens of points off a fast fling); a halt in place removes the bake.
                self.bakedExpand = nil
                self.bakedOffset = nil
                self.headerBake.settle(at: self.currentMotionState())
            }
            // A flight that ran to its end (no catch, no halt) ends the page's motion: the hand-off to a pinned tab.
            if let ended, !wasBraked, let rest = ended.timeline.finalState.first, abs(self.pageScroller.offset - rest) < 0.5 {
                self.pageMotionEnded(arrivalVelocity: ended.stopArrival?.velocity)
            }
        }

        private func pageFlightBraked(_ braked: ScrollFlight) {
            self.pageFlightWasBraked = true
            self.pageFlight = braked
            let expandTimeline = self.bakedExpand ?? MotionTimeline.constant(self.motion.value(.expand), beginTime: braked.timeline.beginTime)
            self.headerBake.brake(to: MotionTimeline.combine([braked.timeline, expandTimeline]))
        }

        /// The photo's spring started, was re-aimed or was set: re-baked on it (under a finger the drag applies per frame).
        private func photoMotionChanged() {
            self.bakedExpand = nil
            guard !self.pageScroller.isDragging else {
                return
            }
            if self.motion.isRunning(.expand) || self.headerBake.isBaked {
                self.bakeMotion()
            }
        }

        /// A step of the motion clock (the photo's spring, stepped on the main thread for reads and the drag).
        private func motionFrame() {
            if self.headerBake.isBaked, self.pageFlight == nil, !self.motion.isRunning(.expand) {
                // The photo's spring landed with nothing else moving: the bake ends at the rest.
                self.endHeaderBake()
                return
            }
            self.applyHeaderMotion()
        }

        /// The per-scroll pass (slice 2a): the header, the photo, the dimming, the pocket, the content shift and the
        /// cards' colours at `state`, through `writer` (plan 3: at once; recorded at a vertex of a bake; or only its
        /// events, flags, latches and the deferred per-tick items, at a tick of a baked motion).
        private func applyHeaderMotion(state: ProfileMotionState, writer: ProfileMotionWriter, afterLayout: Bool = false) {
            guard !self.isLentToExpansion, var input = self.headerView.restGeometry else {
                return
            }
            let pageScroll = state.offset
            // Edit mode does not collapse (slice 3a, Decision 3): the header keeps its rest pose and rides the page.
            input.scroll = self.isEditing ? 0.0 : pageScroll
            let collapse = profileCollapse(input)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let isSearching = (self.controller?.search.isActive ?? false) || self.isShowingPaneNavigationContent
            let expand = state.expand
            let pose = profilePhoto(ProfilePhotoInput(expand: expand, scroll: input.scroll, restAvatarFrame: input.header.avatarFrame, scrolledAvatarFrame: collapse.avatarFrame, bandMinX: input.bandMinX, bandWidth: input.bandWidth, screenCornerRadius: self.screenCornerRadius, restStatusCenterY: input.header.statusCenterY, cornerFraction: self.headerView.avatarCornerFraction))
            // Edit mode shows only the avatar of the header (the fields take the name's place). A mode, not a crossing: set
            // in every mode, so a bake records the header as it is (search opened mid-flight, plan 3's review I4).
            self.headerView.hidesTitleForSearch = isSearching || self.isEditing
            // The photo closing on a page that scrolls on (one pan) becomes the avatar being drawn into the island: the
            // suction fades in as it does. Inputs of the recorded suction, so set at every step, a bake's included.
            self.headerView.suctionVisibility = profileSuctionVisibility(photoGrowth: pose.photoGrowth, isPhotoShown: pose.isShown)
            self.headerView.suctionCircle = pose.isShown && input.scroll > 0.0 ? pose.photoRect : nil
            writer.event {
                self.headerView.hidesAvatarForPhoto = pose.isShown
                self.headerView.avatarTakesTaps = self.avatarTap(scroll: input.scroll) != nil
            }
            // The expanded photo (slice 2b): the titles and everything below them move down with it.
            var titleInput = input
            titleInput.scroll = profileTitleScroll(scroll: input.scroll, photoShift: pose.contentShift)
            let titles = pose.contentShift == 0.0 ? collapse : profileCollapse(titleInput)
            self.headerView.applyCollapse(collapse, titles: titles, scroll: input.scroll, photoShift: pose.contentShift, hidesAvatarForPhoto: pose.isShown, panePinnedFraction: self.panePinnedFraction(offset: pageScroll), writer: writer)
            self.photoView.apply(pose, expand: expand, scroll: input.scroll, writer: writer)
            self.applyHeaderPattern(input: input, collapse: collapse, expand: expand, pageScroll: pageScroll, isSearching: isSearching, writer: writer)
            self.applyGiftOrbits(input: input, collapse: collapse, expand: expand, pageScroll: pageScroll, contentShift: pose.contentShift, isSearching: isSearching, writer: writer)
            self.applyContentShift(pose.contentShift, writer: writer)
            writer.frame(self.topDimmingView, CGRect(x: 0.0, y: input.scroll, width: self.pageScroller.bounds.width, height: ProfileTopDimmingView.height))
            writer.alpha(self.topDimmingView, pose.overPhoto)
            writer.hidden(self.topDimmingView, pose.overPhoto <= 0.0)
            writer.event {
                let isOverPhoto = pose.overPhoto >= 0.5
                if isOverPhoto != self.isOverPhoto {
                    self.isOverPhoto = isOverPhoto
                    // After this pass: it relayouts the header (the level's colours) and may run inside the page's update.
                    DispatchQueue.main.async { [weak self] in
                        self?.overPhotoChanged()
                    }
                }
            }
            // In the content host: a shift down moves its bounds origin up, so the pocket stays at the screen's top.
            writer.frame(self.pocketView, CGRect(x: 0.0, y: pageScroll - pose.contentShift, width: self.pageScroller.bounds.width, height: self.pocketHeight))
            if isSearching {
                writer.alpha(self.pocketView, 0.0)
            } else if self.isEditing {
                writer.alpha(self.pocketView, profileEditPocketAlpha(scroll: pageScroll))
            } else {
                writer.alpha(self.pocketView, collapse.pocketAlpha)
            }
            // The cards sample the backdrop where they are on screen, the shift included.
            self.resampleCardBackgrounds(scroll: pageScroll - pose.contentShift, force: afterLayout, writer: writer)
            CATransaction.commit()
        }

        private var musicIslandView: ProfileMusicIslandView?
        /// The wallet's balance in the music island's row, the page's (`updateBalancePill`).
        private var balancePillView: ProfileHeaderPillView?
        /// The island fading out after its music left (0.2 s), until it is removed or comes back.
        private var departingMusicIslandView: ProfileMusicIslandView?
        private var musicIslandFadeGeneration = 0

        private var contentShiftSnapshot: (views: [(view: UIView, superview: UIView?, minY: CGFloat)], offset: CGFloat)?

        /// The views the music island's 40 pt moves: the page content's (not the pocket, which follows the scroll), the
        /// tabs' list inside its host (the host itself stays at the origin: recorded too, it would count the scroll's
        /// change twice, 8b fix-wave 3 review N1), and the header's pills under the status.
        private var contentShiftViews: [UIView] {
            var views = self.pageContentView.subviews.filter { !$0.isHidden && $0 !== self.pocketView && $0 !== self.paneHostNode.view }
            if let paneContainer = self.paneContainer, !paneContainer.view.isHidden {
                views.append(paneContainer.view)
            }
            views.append(contentsOf: self.headerView.pillViews.filter { !$0.isHidden })
            return views
        }

        /// The places before a data update that brings or takes the music island (P §2.2), and the page's scroll.
        func beginContentShift() {
            self.contentShiftSnapshot = (self.contentShiftViews.map { ($0, $0.superview, $0.frame.minY) }, self.pageScroller.offset)
        }

        /// After the update laid out at once: what was there and moved on screen slides from its old place with today's
        /// 0.3 s spring; what the update made appears in place. A pinned page's scroll moves with the content, so the
        /// scroll's own change is taken out (on screen nothing moved there).
        func commitContentShift() {
            guard let snapshot = self.contentShiftSnapshot else {
                return
            }
            self.contentShiftSnapshot = nil
            let offsetChange = self.pageScroller.offset - snapshot.offset
            let transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .spring)
            for (view, superview, minY) in snapshot.views where view.superview === superview && superview != nil && !view.isHidden {
                let delta = minY - view.frame.minY + offsetChange
                if abs(delta) > 0.5 {
                    transition.animatePositionAdditive(layer: view.layer, offset: CGPoint(x: 0.0, y: delta))
                }
            }
        }

        // The music's dance and the club (slice 8c): one ticker on the page's clock steps the pulse and the club channel
        // and writes the dance's views; it never relayouts the page (8b review I2).
        private var musicPulse: ProfileMusicPulseSource?
        private var musicTicker: ProfileMotionTicker?
        /// The club channel (`Motion.club`): towards 1 while this peer's analysed music plays, a critically damped spring
        /// of 0.9 s in, 0.6 s out (`profileMusicClubDuration`).
        private var club: (value: CGFloat, velocity: CGFloat) = (0.0, 0.0)
        /// The page's say over the dance (edit mode, search, selection fade it over 0.2 s, as the drops).
        private var musicShown: CGFloat = 1.0
        /// The groove this frame: the orbits' pulse is scaled by it (`ProfileMorph.groove`).
        private var musicGroove: CGFloat = 0.0
        /// The club's light over the backdrop, under the gifts and the photo (slice 8c, F §2.7).
        private var clubLightView: ProfileClubLightView?
        /// Where the beat last flashed: a loan takes the avatar, and the flash fades where it was.
        private var clubAvatarCenter = CGPoint()
        private var clubAvatarRadius: CGFloat = 0.0

        /// The pulse source follows this peer's player: on every status and every page pass (the data's re-read
        /// notifies neither callback, 8c's advisor).
        private func updateMusicPulse() {
            guard let component = self.component, let handler = self.controller?.musicHandler else {
                return
            }
            let pulse: ProfileMusicPulseSource
            if let current = self.musicPulse {
                pulse = current
            } else {
                if handler.playingItem == nil {
                    return
                }
                pulse = ProfileMusicPulseSource(context: component.context)
                pulse.onAnalysis = { [weak self] in
                    self?.wakeMusicTicker()
                }
                self.musicPulse = pulse
            }
            pulse.setActive(self.giftOrbitsVisible)
            pulse.update(item: handler.playingItem, isPlaying: handler.session?.isPlaying ?? false, status: handler.status)
            self.wakeMusicTicker()
        }

        private var musicNeedsFrames: Bool {
            guard let pulse = self.musicPulse, self.giftOrbitsVisible else {
                return false
            }
            let target: CGFloat = pulse.isPlayingAnalysed ? 1.0 : 0.0
            return pulse.needsFrames || abs(self.club.value - target) > 0.001 || abs(self.club.velocity) > 0.001
        }

        private func wakeMusicTicker() {
            guard self.musicNeedsFrames else {
                return
            }
            self.giftOrbits?.wakeForMusic()
            if let ticker = self.musicTicker {
                ticker.wake()
            } else {
                self.musicTicker = self.motion.addTicker { [weak self] dt in
                    guard let self else {
                        return false
                    }
                    return self.stepMusic(dt)
                }
            }
        }

        private func stepMusic(_ dt: Double) -> Bool {
            guard let pulse = self.musicPulse else {
                return false
            }
            let _ = pulse.step(dt: dt)
            let isOn = pulse.isPlayingAnalysed
            let target: CGFloat = isOn ? 1.0 : 0.0
            let omega = 2.0 * CGFloat.pi / CGFloat(profileMusicClubDuration(isOn: isOn))
            let step = CGFloat(min(max(dt, 0.0), ProfileMotion.maximumStep))
            self.club.velocity += (omega * omega * (target - self.club.value) - 2.0 * omega * self.club.velocity) * step
            self.club.value += self.club.velocity * step
            if abs(self.club.value - target) < 0.001 && abs(self.club.velocity) < 0.001 {
                self.club = (target, 0.0)
            }
            self.applyMusicDance(dt: dt)
            return self.musicNeedsFrames
        }

        /// The dance this frame (F §2.7, §6.5): the avatar's beat, the drops' neon, the club's light, the dark glass.
        private func applyMusicDance(dt: Double) {
            guard let pulse = self.musicPulse else {
                return
            }
            let isSearching = (self.controller?.search.isActive ?? false) || self.isShowingPaneNavigationContent
            let isHidden = self.isEditing || isSearching || (self.controller?.selection.isSelectingItems ?? false)
            // Edit mode, search, selection and a loan fade the club over 0.2 s (a loan on closing would otherwise cut the
            // dim in one frame, 8c review M6); the avatar, which the loan takes, stops beating at once.
            let target: CGFloat = (isHidden || self.isLentToExpansion) ? 0.0 : 1.0
            let fade = CGFloat(min(max(dt, 0.0), 0.1) / 0.2)
            self.musicShown = self.musicShown < target ? min(target, self.musicShown + fade) : max(target, self.musicShown - fade)
            let expand = self.motion.value(.expand)
            let scroll = self.isEditing ? 0.0 : self.pageScroller.offset
            let groove = profileMusicGroove(club: self.club.value, shown: self.musicShown, expand: expand, scroll: scroll)
            self.musicGroove = groove
            let look = self.snapshot?.look ?? .standard
            let night = profileMusicNight(groove: groove, look: look)
            let reduceMotion = UIAccessibility.isReduceMotionEnabled
            let frame = pulse.current

            self.headerView.setAvatarBeat(self.isLentToExpansion ? 1.0 : profileAvatarPulseScale(ripple: frame.orbit.ripple(delay: 0.0), groove: groove, reduceMotion: reduceMotion))
            self.giftOrbits?.night = night

            if night > 0.001 && self.clubLightView == nil {
                let clubLightView = ProfileClubLightView(frame: self.bounds)
                self.insertSubview(clubLightView, aboveSubview: self.backdropView)
                self.clubLightView = clubLightView
            }
            if let clubLightView = self.clubLightView {
                if clubLightView.frame != self.bounds {
                    clubLightView.frame = self.bounds
                }
                // The drops' lights, from the orbits' screen-fixed containers to this view.
                var drops: [Float] = []
                if let orbits = self.giftOrbits {
                    // The containers are screen-fixed at the page's origin (read without their model, which a baked
                    // motion parks at its destination).
                    let origin = self.pageScroller.convert(CGPoint(), to: clubLightView)
                    drops = orbits.clubLights
                    var index = 0
                    while index + 6 < drops.count {
                        drops[index] += Float(origin.x)
                        drops[index + 1] += Float(origin.y)
                        index += 7
                    }
                }
                if !self.isLentToExpansion, var input = self.headerView.restGeometry {
                    // The avatar on screen at the page's state, from the collapse (a baked motion parks the avatar's
                    // model at its destination): in content coordinates at the header's scroll, less the page's offset.
                    let pageScroll = self.pageScroller.offset
                    input.scroll = self.isEditing ? 0.0 : pageScroll
                    let collapse = profileCollapse(input)
                    self.clubAvatarCenter = self.pageScroller.convert(CGPoint(x: collapse.avatarCenter.x, y: collapse.avatarCenter.y + input.scroll - pageScroll), to: clubLightView)
                    self.clubAvatarRadius = max(0.0, collapse.avatarRadius)
                }
                let center = self.clubAvatarCenter
                // `pulse.on` scales the beat and the bass (`Club.swift:52-53`): the flash eases in with the music.
                let music = profileClubMusic(beat: frame.orbit.on * frame.orbit.beat, bass: frame.orbit.on * frame.orbit.bass, reduceMotion: reduceMotion)
                let parameters = ProfileClubLightView.Parameters(
                    avatarCenter: center,
                    avatarRadius: self.clubAvatarRadius,
                    club: night,
                    beat: CGFloat(music.beat),
                    bass: CGFloat(music.bass),
                    fallback: UIColor(profileClubFlashFallback(look: look)),
                    drops: drops
                )
                clubLightView.update(parameters)
            }

            // The cards and the tabs' islands (their portal's source) take their colour from the backdrop under them: as the
            // club dims it, re-sampled when the night moves (the user's report of 2026-11-13).
            if abs(night - self.clubCardNight.value) >= 0.01 || (night == 0.0 && self.clubCardNight.value != 0.0) {
                self.clubCardNight.value = night
                self.resampleCardBackgrounds(scroll: self.lastCardResampleScroll, force: true)
                if let colorAtScreenY = self.cardColorAtScreenY, self.islandSourceView != nil, case .colorful = look {
                    let steps = 24
                    let locations = (0 ... steps).map { ProfileGradient.edgeY * CGFloat($0) / CGFloat(steps) }
                    self.updateIslandSource(look: look, colors: locations.map(colorAtScreenY), locations: locations, size: self.bounds.size, transition: .immediate)
                }
            }

            // The glass (the buttons, the island, the bar's keys) stays as it is: the club changes the lighting too little
            // for the glass to follow it (the user's decision of 2026-11-13).
        }

        /// This peer's player moved on without the island's look changing (a tick, a seek): the island alone.
        func musicStatusChanged() {
            self.updateMusicPulse()
            guard let island = self.musicIslandView, let handler = self.controller?.musicHandler else {
                return
            }
            island.updateStatus(session: handler.session, status: handler.status)
        }

        /// A track's island text (P §2.1, today's): the title or the file's name or "Unknown Track"; the performer or
        /// "Unknown Artist".
        static func musicContent(_ file: TelegramMediaFile, strings: PresentationStrings) -> ProfileMusicIslandView.Content {
            var title: String?
            var artist = strings.MediaPlayer_UnknownArtist
            for attribute in file.attributes {
                if case let .Audio(_, _, audioTitle, performer, _) = attribute {
                    title = audioTitle
                    if let performer, !performer.isEmpty {
                        artist = performer
                    }
                    break
                }
            }
            if title?.isEmpty ?? true {
                title = file.fileName ?? strings.MediaPlayer_UnknownTrack
            }
            return ProfileMusicIslandView.Content(title: title ?? strings.MediaPlayer_UnknownTrack, artist: artist)
        }

        /// The balance pill (a wallet's): the page's, beside the music island in its row and on its glass, tinted by the header's colour
        /// at its height on a coloured profile. It rides the page as the island does, not the status (the user,
        /// 2026-11-16: they are independent).
        private func updateBalancePill(frame: CGRect?, balance: (content: ProfileHeaderPillView.Content, accessibilityLabel: String)?, gradient: ProfileGradient?, isDark: Bool, transition: ComponentTransition) {
            guard let frame, let balance else {
                if let view = self.balancePillView {
                    self.balancePillView = nil
                    view.removeFromSuperview()
                }
                return
            }
            let view: ProfileHeaderPillView
            var pillTransition = transition
            if let current = self.balancePillView {
                view = current
            } else {
                view = ProfileHeaderPillView(frame: frame)
                view.action = { [weak self, weak view] in
                    guard let self, let view else {
                        return
                    }
                    self.controller?.actionRouter.perform(.openWallet, source: .row("balance", view))
                }
                if let island = self.musicIslandView, island.superview === self.pageContentView {
                    self.pageContentView.insertSubview(view, aboveSubview: island)
                } else {
                    self.pageContentView.insertSubview(view, aboveSubview: self.buttonsView)
                }
                self.balancePillView = view
                pillTransition = .immediate
            }
            let tint = gradient.map { UIColor($0.color(atY: frame.midY)).withAlphaComponent(0.55) }
            view.update(content: balance.content, style: ProfileHeaderPillView.balanceStyle, background: .glass(tint: tint, isDark: isDark), accessibilityLabel: balance.accessibilityLabel, transition: pillTransition)
            pillTransition.setFrame(view: view, frame: frame)
        }

        /// The music island (slice 8b, F §2.7): its glass tinted by the header's colour at its height on a coloured
        /// profile, the buttons' ink, the progress's light (`Music.swift:525-536`).
        private func updateMusicIsland(frame: CGRect?, content: ProfileMusicIslandView.Content?, gradient: ProfileGradient?, ink: UIColor, theme: PresentationTheme, strings: PresentationStrings, transition: ComponentTransition) {
            self.updateMusicPulse()
            guard let frame, let content, let handler = self.controller?.musicHandler else {
                if let island = self.musicIslandView {
                    self.musicIslandView = nil
                    // Today's strip leaves with a 0.2 s fade (P §2.2).
                    island.isUserInteractionEnabled = false
                    self.departingMusicIslandView = island
                    // Each fade has its own generation: an interrupted fade's completion that arrives late cannot end a
                    // later one (the wave's review).
                    self.musicIslandFadeGeneration += 1
                    let generation = self.musicIslandFadeGeneration
                    UIView.animate(withDuration: 0.2, animations: {
                        island.alpha = 0.0
                    }, completion: { [weak self, weak island] _ in
                        // Removed only while still leaving: one that came back meanwhile is the page's island again.
                        guard let self, let island, self.departingMusicIslandView === island, self.musicIslandFadeGeneration == generation else {
                            return
                        }
                        self.departingMusicIslandView = nil
                        island.removeFromSuperview()
                    })
                }
                return
            }
            var islandTransition = transition
            let island: ProfileMusicIslandView
            if let current = self.musicIslandView {
                island = current
            } else if let departing = self.departingMusicIslandView {
                // An island coming back during the previous one's fade-out is that one, fading back in from where its fade
                // stands: two islands showed for that moment (8b review).
                self.departingMusicIslandView = nil
                self.musicIslandFadeGeneration += 1
                island = departing
                self.musicIslandView = island
                island.isUserInteractionEnabled = true
                islandTransition = .immediate
                UIView.animate(withDuration: 0.2, delay: 0.0, options: [.beginFromCurrentState], animations: {
                    island.alpha = 1.0
                })
            } else {
                island = ProfileMusicIslandView(frame: frame)
                island.pagePanGestureRecognizer = self.pageScroller.panGestureRecognizer
                island.onTap = { [weak handler] justScrubbed in
                    handler?.tap(justScrubbed: justScrubbed)
                }
                island.onSeek = { [weak handler] seconds in
                    handler?.seek(to: seconds)
                }
                island.onMenu = { [weak self, weak handler, weak island] view in
                    guard let self, let component = self.component else {
                        return
                    }
                    // The island's glass: the menu morphs out of it.
                    handler?.openMenu(sourceView: island?.menuSourceView ?? view, presentationData: component.presentationData)
                }
                island.onShowPlaylist = { [weak handler] in
                    handler?.openPlaylist()
                }
                // The bars follow the analysed music (slice 8c); 8b's placeholder without an analysis.
                island.pulseProvider = { [weak self] in
                    guard let pulse = self?.musicPulse, pulse.hasAnalysis else {
                        return nil
                    }
                    return pulse.current.music
                }
                self.pageContentView.insertSubview(island, aboveSubview: self.buttonsView)
                self.musicIslandView = island
                islandTransition = .immediate
                // Today's strip arrives with a 0.2 s fade at its place (P §2.2), by a data update too.
                if !transition.animation.isImmediate || self.contentShiftSnapshot != nil {
                    island.alpha = 0.0
                    UIView.animate(withDuration: 0.2, animations: {
                        island.alpha = 1.0
                    })
                }
            }
            island.showPlaylistLabel = strings.Profile_Music_ShowPlaylist
            island.playLabel = strings.VoiceOver_Media_PlaybackPlay
            island.pauseLabel = strings.VoiceOver_Media_PlaybackPause
            let fill: UIColor
            var tint: UIColor?
            if let gradient {
                let color = UIColor(gradient.color(atY: frame.midY))
                tint = color.withAlphaComponent(0.55)
                var hue: CGFloat = 0.0
                var saturation: CGFloat = 0.0
                var brightness: CGFloat = 0.0
                var alpha: CGFloat = 0.0
                color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
                fill = UIColor(hue: hue, saturation: min(saturation * 1.15, 1.0), brightness: 1.0, alpha: 0.4)
            } else {
                fill = theme.list.itemAccentColor.withAlphaComponent(theme.overallDarkAppearance ? 0.4 : 0.22)
            }
            islandTransition.setFrame(view: island, frame: frame)
            island.update(size: frame.size, content: content, style: ProfileMusicIslandView.Style(ink: ink, tint: tint, isDark: theme.overallDarkAppearance, fill: fill), session: handler.session, status: handler.status, transition: islandTransition)
        }

        private var giftOrbits: ProfileGiftOrbitsView?

        /// The pattern behind the avatar (`ProfileHeaderPatternView`) and what it shows; nil on a standard page.
        private var headerPattern: ProfileHeaderPatternView?
        private var headerPatternSpec: ProfileHeaderPatternView.Pattern?

        /// Screen-fixed in the content host as the gifts' containers, below the back one (the drops refract it) and the
        /// page. As theirs, its placement rides the page's motion (one baked key) and its rings move per tick: thirty icon
        /// layers at every vertex would about double a bake's cost (the designer's patch wrote them in the pass directly,
        /// before the header was baked).
        private func applyHeaderPattern(input: ProfileCollapseInput, collapse: ProfileCollapse, expand: CGFloat, pageScroll: CGFloat, isSearching: Bool, writer: ProfileMotionWriter) {
            guard let component = self.component else {
                return
            }
            guard let spec = self.headerPatternSpec else {
                if let view = self.headerPattern, !writer.isRecording {
                    view.setPattern(nil)
                    view.isHidden = true
                }
                return
            }
            if self.headerPattern == nil, writer.isRecording {
                return
            }
            let view: ProfileHeaderPatternView
            if let current = self.headerPattern {
                view = current
            } else {
                view = ProfileHeaderPatternView(context: component.context)
                self.headerPattern = view
                let anchor: UIView = self.giftOrbits?.backContainer ?? self.pageContentView
                self.pageScroller.contentView.insertSubview(view, belowSubview: anchor)
            }
            writer.frame(view, CGRect(x: 0.0, y: pageScroll, width: self.pageScroller.bounds.width, height: self.pageScroller.bounds.height))
            guard !writer.isRecording else {
                return
            }
            view.isHidden = false
            view.setPattern(spec)
            let restAvatar = input.header.avatarFrame
            view.update(inputs: ProfileHeaderPatternView.Inputs(
                restRadius: restAvatar.width * 0.5,
                center: collapse.avatarCenter,
                radius: collapse.avatarRadius,
                suction: collapse.suction,
                stretch: max(0.0, -pageScroll),
                expand: expand,
                isHidden: self.isEditing || isSearching || (self.controller?.selection.isSelectingItems ?? false),
                hasButtons: !input.header.buttonFrames.isEmpty
            ))
        }
        private var giftOrbitsVisible = true

        @objc private func giftOrbitsGesture(_ recognizer: ProfileGiftOrbitsGestureRecognizer) {
            guard let orbits = self.giftOrbits else {
                return
            }
            switch recognizer.state {
            case .began:
                orbits.beginTouch(at: self.convert(recognizer.startPoint, to: orbits.frontContainer))
                orbits.moveTouch(translation: recognizer.translation)
            case .changed:
                orbits.moveTouch(translation: recognizer.translation)
            case .ended:
                orbits.endTouch(translation: recognizer.translation, velocity: recognizer.velocity)
            case .cancelled, .failed:
                orbits.cancelTouch()
            default:
                break
            }
        }

        func setGiftOrbitsVisible(_ visible: Bool) {
            self.giftOrbitsVisible = visible
            self.giftOrbits?.isPageVisible = visible
            // Off screen the player's frames are not asked for.
            self.musicPulse?.setActive(visible)
            if visible {
                self.wakeMusicTicker()
            }
        }

        /// The gifts on orbits (slice 8a, F §2.8): behind the avatar under the page, in front over it; screen-fixed, so the
        /// containers ride the scroll. Fed every header pass.
        private func applyGiftOrbits(input: ProfileCollapseInput, collapse: ProfileCollapse, expand: CGFloat, pageScroll: CGFloat, contentShift: CGFloat, isSearching: Bool, writer: ProfileMotionWriter) {
            guard let component = self.component, let controller = self.controller else {
                return
            }
            if self.giftOrbits == nil, writer.isRecording {
                return
            }
            let gifts = controller.orbitGifts
            let orbits: ProfileGiftOrbitsView
            if let current = self.giftOrbits {
                orbits = current
            } else {
                // A kind that shows orbits gets its (empty) containers now, so a chat-title expansion lends them and
                // gifts that arrive while the page is lent spring in inside them.
                if gifts.isEmpty && !controller.showsOrbitGifts {
                    return
                }
                orbits = ProfileGiftOrbitsView(context: component.context, motion: self.motion)
                orbits.isPageVisible = self.giftOrbitsVisible
                orbits.onTap = { [weak self] slug in
                    self?.controller?.actionRouter.perform(.openUniqueGift(slug: slug))
                }
                // The formation dances to this peer's music, as much as the groove (none under Reduce Motion: spec §7).
                orbits.pulseProvider = { [weak self] in
                    guard let self, let pulse = self.musicPulse, !UIAccessibility.isReduceMotionEnabled else {
                        return .silence
                    }
                    var orbitPulse = pulse.current.orbit
                    orbitPulse.on *= Double(self.musicGroove)
                    return orbitPulse
                }
                self.pageScroller.contentView.insertSubview(orbits.backContainer, belowSubview: self.pageContentView)
                self.pageScroller.contentView.addSubview(orbits.frontContainer)
                self.giftOrbits = orbits
            }
            // Screen-fixed in the content host: their placement rides the page's motion (baked). The drops are baked with
            // it too: recorded at each vertex of the header's bake, ticked from it (the gifts' baked motion, 2026-11-18).
            let containerFrame = CGRect(x: 0.0, y: pageScroll, width: self.pageScroller.bounds.width, height: self.pageScroller.bounds.height)
            writer.frame(orbits.backContainer, containerFrame)
            writer.frame(orbits.frontContainer, containerFrame)
            let restAvatar = input.header.avatarFrame
            let inputs = ProfileGiftOrbitsView.Inputs(
                center: CGPoint(x: restAvatar.midX, y: restAvatar.midY),
                avatarRadius: restAvatar.width * 0.5,
                suckCenter: collapse.avatarCenter,
                bounds: CGRect(x: input.bandMinX, y: 0.0, width: input.bandWidth, height: self.pageScroller.bounds.height),
                stretch: max(0.0, -pageScroll),
                expand: expand,
                isHidden: self.isEditing || isSearching || (controller.selection.isSelectingItems),
                suction: collapse.suction,
                scroll: input.scroll,
                avatarCircle: expand < 0.02 ? CGRect(x: collapse.avatarCenter.x - collapse.avatarRadius, y: collapse.avatarCenter.y - collapse.avatarRadius, width: collapse.avatarRadius * 2.0, height: collapse.avatarRadius * 2.0) : nil,
                // The action buttons' glass (the bar's keys are the navigation bar's: no glints there yet).
                // From the layout at the state, not through the content host's model (parked at a baked motion's
                // destination): the page's content at `(origin.x, origin.y + shift − offset)` on screen, where the
                // containers are.
                glassSpots: self.buttonsView.isHidden ? [] : self.buttonsView.buttonViews.map { view in
                    let inContent = view.convert(view.bounds, to: self.pageContentView)
                    let origin = self.pageContentView.frame.origin
                    let rect = inContent.offsetBy(dx: origin.x, dy: origin.y + contentShift - pageScroll)
                    return ProfileGiftOrbitsView.GlassSpot(rect: rect, corner: min(rect.width, rect.height) * 0.5)
                }
            )
            if case let .record(recording, vertex) = writer.mode {
                orbits.recordMotion(vertex: vertex, of: recording.timeline, inputs: inputs)
                return
            }
            if orbits.frontContainer.superview === self.pageScroller.contentView, self.pageScroller.contentView.subviews.last !== orbits.frontContainer {
                self.pageScroller.contentView.bringSubviewToFront(orbits.frontContainer)
            }
            // The header above the action buttons (the status line's bottom without them).
            let spinBottom = input.header.buttonFrames.first?.minY ?? (input.header.statusCenterY + 24.0)
            orbits.spinArea = CGRect(x: 0.0, y: 0.0, width: self.pageScroller.bounds.width, height: spinBottom)
            orbits.update(gifts: gifts, intro: controller.orbitIntro, inputs: inputs, dateTimeFormat: component.presentationData.dateTimeFormat)
        }

        /// What the round avatar's tap does now (`profileAvatarTap`): stories first, the photo where it fits, the gallery
        /// where it does not.
        private func avatarTap(scroll: CGFloat) -> ProfileAvatarTap? {
            // A media-only page's header is always collapsed: no stories, photo or gallery under it (slice 7a review I2).
            if self.snapshot?.isMediaOnly == true {
                return nil
            }
            // A topic's icon (slice 5d): its own tap, no photo, stories or upload.
            if let topic = self.snapshot?.group?.topic {
                return profileTopicAvatarTap(topic.icon)
            }
            let otherwise: ProfileAvatarTap?
            if self.isEditing {
                // Today's editing avatar opens the gallery (slice 3a, Decision 3): no stories, no expanding photo; an own
                // bot without photos opens its photo setup (slice 4b).
                otherwise = profileEditAvatarTap(hasPhotos: self.hasPhoto, canSetPhoto: self.editSetsOwnPhoto)
            } else {
                otherwise = profileAvatarTap(hasStories: self.storyRing != nil, hasPhoto: self.hasPhoto, fits: self.photoCanExpand, scroll: scroll)
            }
            return profileAvatarTapDuringUpload(isUploadingCustom: self.avatarUpload?.mode.showsUploadOnAvatar == true, otherwise: otherwise)
        }

        private func avatarTapped() {
            guard let component = self.component else {
                return
            }
            switch self.avatarTap(scroll: self.pageScroller.offset) {
            case .openStories:
                self.avatarActions?.openStories(peerId: component.peerId, avatarView: self.headerView.avatarContainer, setAvatarHidden: { [weak self] hidden in
                    guard let self else {
                        return
                    }
                    self.headerView.hidesAvatarForStories = hidden
                    self.headerInputsChanged()
                }, setLoading: { [weak self] isLoading in
                    guard let self, self.isLoadingStories != isLoading else {
                        return
                    }
                    self.isLoadingStories = isLoading
                    self.state?.updated(transition: .immediate)
                })
            case .expandPhoto:
                self.expandPhoto()
            case .openGallery:
                self.openGallery(fromExpandedPhoto: false)
            case .cancelUpload:
                self.controller?.avatarSetup?.cancelUpload()
            case .openPhotoSetup:
                self.controller?.actionRouter.perform(.setPeerPhoto, source: .none)
            case .openTopicIconPack:
                self.controller?.actionRouter.perform(.openTopicIconPack, source: .none)
            case nil:
                break
            }
        }

        /// An own bot's or a group's "Set Photo"/"Change Photo" (today's `requestOpenAvatarForEditing(confirm: true)`): the
        /// photo setup, or, while its photo uploads, a sheet that cancels the upload.
        private func editPhotoTapped() {
            if self.avatarUpload?.mode.showsUploadOnAvatar == true {
                self.controller?.avatarSetup?.confirmCancelUpload()
            } else {
                self.controller?.actionRouter.perform(.setPeerPhoto, source: .none)
            }
        }

        /// Edit mode sets the peer's own photo: an own bot's, or a group's whose info the account may edit (slice 5c).
        private var editSetsOwnPhoto: Bool {
            guard let session = self.editSession else {
                return false
            }
            // My Profile's own photo too (slice 7b, today's `canEditPeerInfo` for the account).
            return session.isBot || session.myProfile != nil || (session.group != nil && self.groupCanEditInfo)
        }

        /// A group's right to edit its info as it stands now (today's `canEditPeerInfo`, re-read at every layout and at
        /// Done; slice 5c review): false once the edit inputs are gone.
        private var groupCanEditInfo: Bool {
            return self.snapshot?.group?.edit?.canEditInfo ?? self.snapshot?.channel?.edit?.canEditInfo ?? false
        }

        /// The emoji markup of the photo the page shows (its photo list's current item, today's
        /// `avatarListNode.listContainerNode.currentItemNode?.item`), nil for a photo that is not an emoji avatar.
        func currentPhotoEmojiMarkup() -> TelegramMediaImage.EmojiMarkup? {
            if let item = self.photoView.listContainer?.currentItemNode?.item, case let .image(_, _, _, _, _, emojiMarkup) = item {
                return emojiMarkup
            }
            return nil
        }

        /// The round avatar's menu (today's `displayAvatarContextMenu`, `PeerInfoScreen.swift:2410-2444`): Report the
        /// profile photo or video, from the list's current item; none for a personal photo.
        private func avatarMenuEntries() -> [ProfileMenuEntry] {
            // A topic's icon has no photo menu (slice 5d review I1).
            if self.snapshot?.group?.topic != nil {
                return []
            }
            var isPersonal = false
            var isVideo = false
            if let item = self.photoView.listContainer?.currentItemNode?.item, case let .image(_, representations, videoRepresentations, _, _, _) = item {
                isPersonal = representations.first?.representation.isPersonal == true
                isVideo = !videoRepresentations.isEmpty
            }
            return profileAvatarMenu(hasPhoto: self.hasPhoto, isPersonal: isPersonal, isVideo: isVideo, isOwnPhoto: self.component.flatMap { $0.data?.peer?.id == $0.context.account.peerId } ?? false)
        }

        private func updateAvatarHasMenu() {
            // A media-only page's avatar offers nothing, VoiceOver's More included (7a fix review minor 1).
            self.headerView.avatarHasMenu = !self.isEditing && self.snapshot?.isMediaOnly != true && !self.avatarMenuEntries().isEmpty
        }

        // MARK: - Edit mode (slice 3a)

        /// The bar offers Edit: a profile that edits, at rest.
        private var canOfferEdit: Bool {
            return (self.snapshot?.canEdit ?? false) && !self.isEditing
        }

        /// The previews tab's More (today's `canEditBotPreviews`, `PeerInfoScreen.swift:6223-6225`): a bot the account
        /// owns, with previews.
        private var canEditBotPreviews: Bool {
            guard let data = self.component?.data, data.hasBotPreviewItems, case let .user(user) = data.peer else {
                return false
            }
            return user.botInfo?.flags.contains(.canEdit) == true
        }

        /// Today's `activateEdit` (`PeerInfoScreen.swift:2801-2829`): the keyboard down, an expanded photo collapsed at
        /// once, the page at its top, the edit layout, then the content's cross-dissolve (not the bar's).
        func beginEditing(focusNote: Bool, opensBirthday: Bool = false) {
            guard !self.isEditing, let snapshot = self.snapshot, snapshot.canEdit, !self.isLentToExpansion else {
                return
            }
            // A topic edits in today's topic editor, never inline (slice 5d).
            if snapshot.group?.topic != nil {
                self.controller?.actionRouter.perform(.editTopic)
                return
            }
            self.controller?.view.endEditing(true)
            (self.controller?.parent as? TabBarController)?.updateIsTabBarHidden(true, transition: .animated(duration: 0.3, curve: .linear))
            if self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005 {
                self.collapsePhoto(animated: false)
            }
            self.pageScroller.haltMotion()
            let previousOffset = self.pageScroller.offset
            let previousPocketAlpha = self.pocketView.alpha
            let before = self.editSwitchState()
            self.pageScroller.setOffset(0.0)
            // The note as its field shows it (today's `chatInputStateStringWithAppliedEntities`, as the note's row).
            let note = (self.component?.data?.cachedData as? CachedUserData)?.note
            if snapshot.isMyProfile {
                // My Profile (slice 7b): the names, the bio and the birthday (the birthday menu's Edit opens its picker).
                let cachedUserData = self.component?.data?.cachedData as? CachedUserData
                self.editSession = ProfileEditSession(myProfileFirstName: snapshot.firstName, lastName: snapshot.lastName, about: cachedUserData?.about, birthday: cachedUserData?.birthday, isEditingBirthday: opensBirthday)
            } else if let groupEdit = snapshot.group?.edit {
                // A group (slice 5c): its title and description.
                self.editSession = ProfileEditSession(groupTitle: groupEdit.title, about: groupEdit.about, isLegacy: snapshot.group?.isLegacy ?? false)
            } else if let channelEdit = snapshot.channel?.edit {
                // A broadcast (slice 6c): the group's session, saved as a supergroup's.
                self.editSession = ProfileEditSession(groupTitle: channelEdit.title, about: channelEdit.about, isLegacy: false, isChannel: true)
            } else if snapshot.botEdit != nil {
                // An own bot (slice 4b): its name and description, today's starting texts.
                self.editSession = ProfileEditSession(botName: snapshot.botEditName, about: snapshot.botEditAbout, editableInfo: snapshot.botEditableInfo)
            } else {
                self.editSession = ProfileEditSession(firstName: snapshot.firstName, lastName: snapshot.lastName, note: chatInputStateStringWithAppliedEntities(note?.text ?? "", entities: note?.entities ?? []))
            }
            self.isEditing = true
            self.state?.updated(transition: .immediate)
            self.crossDissolveContent(before: before)
            self.animateEditSwitchScroll(from: previousOffset, pocketAlpha: previousPocketAlpha)
            if focusNote {
                // The note's menu Edit (Task 5): the page has just laid out, so the note's field is there.
                self.editNoteCardView?.focusNote()
            }
        }

        /// X, or Done once saved (today's `.cancel`, `PeerInfoScreen.swift:2127-2135`): the drafts dropped, the rest
        /// layout at the top, the cross-dissolve back.
        func endEditing() {
            guard self.isEditing else {
                return
            }
            self.controller?.view.endEditing(true)
            let before = self.editSwitchState()
            self.isEditing = false
            self.editSession = nil
            self.removeEditViews()
            self.editFocusKey = nil
            self.editKeyboardInset = 0.0
            self.editNoteHeight = 0.0
            self.pageScroller.haltMotion()
            let previousOffset = self.pageScroller.offset
            let previousPocketAlpha = self.pocketView.alpha
            self.pageScroller.setOffset(0.0)
            self.state?.updated(transition: .immediate)
            self.crossDissolveContent(before: before)
            self.animateEditSwitchScroll(from: previousOffset, pocketAlpha: previousPocketAlpha)
            (self.controller?.parent as? TabBarController)?.updateIsTabBarHidden(false, transition: .animated(duration: 0.3, curve: .linear))
        }

        /// The checkmark: today's contact save (`ProfileEditSession.save`). Both names empty shakes the first name and
        /// stays (today's error haptic); otherwise edit mode closes once the save has ended.
        func saveEditing() {
            guard self.isEditing, let session = self.editSession, let component = self.component, let peerId = component.data?.peer?.id else {
                return
            }
            if session.myProfile != nil {
                // My Profile (slice 7b): today's Done.
                session.saveMyProfile(context: component.context, present: { [weak self] controller in
                    self?.controller?.present(controller, in: .window(.root))
                }, completion: { [weak self, weak session] outcome in
                    guard let self, let session, self.editSession === session else {
                        return
                    }
                    switch outcome {
                    case .leave:
                        self.endEditing()
                    case .invalidBio:
                        self.hapticFeedback.error()
                        self.editNoteCardView?.shakeField()
                    case .invalidName:
                        self.hapticFeedback.error()
                        self.editFieldsView?.shakeFirstName()
                    }
                })
                return
            }
            if session.group != nil {
                // A group (slice 5c): today's Done.
                session.saveGroup(context: component.context, peerId: peerId, canEditInfo: self.groupCanEditInfo, present: { [weak self] controller in
                    self?.controller?.present(controller, in: .window(.root))
                }, completion: { [weak self, weak session] outcome in
                    guard let self, let session, self.editSession === session else {
                        return
                    }
                    switch outcome {
                    case .leave:
                        self.endEditing()
                    case let .invalidTitle(haptic):
                        if haptic {
                            self.hapticFeedback.error()
                        }
                        self.editFieldsView?.shakeFirstName()
                    }
                })
                return
            }
            if session.isBot {
                // An own bot (slice 4b): its own save with its editable info, else a contact's, else leave.
                switch profileBotSaveRoute(hasEditableBotInfo: session.botEditableInfo != nil, isContact: self.snapshot?.isContact ?? false) {
                case .bot:
                    session.saveBot(context: component.context, peerId: peerId, present: { [weak self] controller in
                        self?.controller?.present(controller, in: .window(.root))
                    }, completion: { [weak self, weak session] outcome in
                        guard let self, let session, self.editSession === session else {
                            return
                        }
                        switch outcome {
                        case .leave:
                            self.endEditing()
                        case .invalidName:
                            self.hapticFeedback.error()
                            self.editFieldsView?.shakeFirstName()
                        case .aboutTooLong:
                            self.hapticFeedback.error()
                            self.editNoteCardView?.shakeField()
                        }
                    })
                    return
                case .leave:
                    self.endEditing()
                    return
                case .contact:
                    break
                }
            }
            session.save(context: component.context, peerId: peerId, present: { [weak self] controller in
                self?.controller?.present(controller, in: .window(.root))
            }, completion: { [weak self, weak session] leave in
                guard let self, let session, self.editSession === session else {
                    return
                }
                if leave {
                    self.endEditing()
                } else {
                    self.hapticFeedback.error()
                    self.editFieldsView?.shakeFirstName()
                }
            })
        }

        /// Edit mode's page (slice 3a, Decision 2): the fields' card at the rest name block's top, as wide as the info
        /// card, then a card per section of `profileUserEditSections` at the cards' spacing. Returns the last card's
        /// bottom (its comment included).
        private func layOutEditing(component: ProfileScreenComponent, snapshot: ProfileSnapshot, session: ProfileEditSession, theme: PresentationTheme, strings: PresentationStrings, nameTop: CGFloat, bandMinX: CGFloat, cardWidth: CGFloat, cardColors: ProfileInfoCardView.Colors, cardBackground: @escaping (CGFloat, CGFloat) -> UIColor, isColored: Bool, transition: ComponentTransition) -> CGFloat {
            self.isLayingOutEditing = true
            defer {
                self.isLayingOutEditing = false
            }
            let cardMinX = bandMinX + ProfileHeaderMetrics.cardHorizontalInset
            let placeholderColor = isColored ? cardColors.label : theme.list.itemPlaceholderTextColor
            let fontSize = component.presentationData.listsFontSize.itemListBaseFontSize

            // An own bot's or a group's photo affordance (Decision 2, slice 5c): today's "Set Photo"/"Change Photo" at the
            // name's place, the fields under it.
            var fieldsTop = nameTop
            if self.editSetsOwnPhoto {
                let button = self.editPhotoButton ?? {
                    let button = ProfileEditPhotoButton()
                    button.onTap = { [weak self] in
                        self?.editPhotoTapped()
                    }
                    self.pageContentView.insertSubview(button, belowSubview: self.pocketView)
                    self.editPhotoButton = button
                    return button
                }()
                let hasPhoto = component.data?.peer?.smallProfileImage != nil
                let buttonFrame = CGRect(x: cardMinX, y: nameTop, width: cardWidth, height: ProfileEditPhotoButton.height)
                button.frame = buttonFrame
                button.update(title: hasPhoto ? strings.Settings_ChangePhoto : strings.Settings_SetPhoto, color: cardColors.accentAction, fontSize: 17.0, size: buttonFrame.size)
                fieldsTop = buttonFrame.maxY
            } else if let button = self.editPhotoButton {
                self.editPhotoButton = nil
                button.removeFromSuperview()
            }

            var fieldsTransition = transition
            let fieldsView: ProfileEditFieldsView
            if let current = self.editFieldsView {
                fieldsView = current
            } else {
                fieldsTransition = .immediate
                fieldsView = ProfileEditFieldsView()
                fieldsView.onChange = { [weak self] first, last in
                    self?.editSession?.firstName = first
                    self?.editSession?.lastName = last
                }
                fieldsView.onFocus = { [weak self] _ in
                    self?.keepFocusedEditFieldVisible(force: true, transition: ComponentTransition(animation: .curve(duration: 0.4, curve: .spring)))
                }
                self.pageContentView.insertSubview(fieldsView, belowSubview: self.pocketView)
                self.editFieldsView = fieldsView
            }
            // A group's title is disabled without the right to edit the info (today's `PeerInfoHeaderEditingContentNode`).
            let fieldsHeight = fieldsView.update(firstName: session.firstName, lastName: session.lastName, theme: theme, strings: strings, fontSize: fontSize, colors: cardColors, placeholderColor: placeholderColor, background: { cardBackground(fieldsTop, $0) }, isEnabled: session.group != nil ? self.groupCanEditInfo : true, isBot: session.hasSingleName, singlePlaceholder: session.group != nil ? (session.group?.isChannel == true ? strings.GroupInfo_ChannelListNamePlaceholder : strings.GroupInfo_GroupNamePlaceholder) : nil, width: cardWidth, transition: fieldsTransition)
            fieldsTransition.setFrame(view: fieldsView, frame: CGRect(x: cardMinX, y: fieldsTop, width: cardWidth, height: fieldsHeight))

            var bottom = fieldsTop + fieldsHeight
            var myProfileNameHelpKey: String?
            if session.myProfile != nil {
                // My Profile's (slice 7b, today's `EditProfile_NameAndPhotoOrVideoHelp` under the names).
                let key = "nameHelp"
                myProfileNameHelpKey = key
                let commentView = self.editLinkCommentViews[key] ?? {
                    let view = ProfileCommentFooterView()
                    self.pageContentView.insertSubview(view, belowSubview: self.pocketView)
                    self.editLinkCommentViews[key] = view
                    return view
                }()
                let helpContext = ProfileBotRowsContext(context: component.context, theme: theme, strings: strings, colors: cardColors, fontSize: fontSize, commentColor: isColored ? cardColors.label : theme.list.freeTextColor, commentFontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize, botName: "")
                if case let .comment(attributed, _) = ProfileScreenComponent.botCommentText(strings.EditProfile_NameAndPhotoOrVideoHelp, rowsContext: helpContext) {
                    let commentHeight = commentView.update(text: attributed, icon: nil, width: cardWidth, context: component.context, theme: theme, color: isColored ? cardColors.label : theme.list.freeTextColor, linkColor: cardColors.accentAction, linkHighlightColor: cardColors.linkHighlight, transition: .immediate)
                    fieldsTransition.setFrame(view: commentView, frame: CGRect(x: cardMinX, y: bottom, width: cardWidth, height: commentHeight))
                    bottom += commentHeight
                }
            }
            var usedActionKeys = Set<String>()
            var usedCommentKeys = Set<String>()
            var hasNote = false
            // The data's note now (today's conversion, as the note's row): the field follows it as it changes.
            let cachedUserData = component.data?.cachedData as? CachedUserData
            let currentNote = chatInputStateStringWithAppliedEntities(cachedUserData?.note?.text ?? "", entities: cachedUserData?.note?.entities ?? [])
            // An own bot's (slice 4b): its description in the note card's place (the `.note` row is its field), then
            // today's bot rows.
            let editSections: [[ProfileEditRow]]
            if session.myProfile != nil {
                // My Profile (slice 7b): Settings' edit list without its account rows.
                editSections = profileMyProfileEditSections(self.myProfileEditFacts(session: session))
            } else if session.group?.isChannel == true {
                // A broadcast (slice 6c), from its live edit inputs.
                editSections = profileChannelEditPageSections(snapshot.channel?.edit)
            } else if session.group != nil {
                // A group (slice 5c): from the live edit inputs, never another kind's rows (review I1).
                editSections = profileGroupEditPageSections(snapshot.group?.edit)
            } else if session.isBot, let botEdit = snapshot.botEdit {
                editSections = [[.note]] + profileBotEditSections(botEdit)
            } else {
                editSections = profileUserEditSections(isSupport: snapshot.isSupport, isContact: snapshot.isContact, canSuggestBirthday: snapshot.canSuggestBirthday, hasCachedData: cachedUserData != nil, photo: snapshot.editPhoto)
            }
            let rowsContext = ProfileBotRowsContext(context: component.context, theme: theme, strings: strings, colors: cardColors, fontSize: fontSize, commentColor: isColored ? cardColors.label : theme.list.freeTextColor, commentFontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize, botName: component.data?.peer?.compactDisplayTitle ?? "")
            self.editRowsById = Dictionary(editSections.joined().map { (View.editRowId($0), $0) }, uniquingKeysWith: { first, _ in first })
            var usedLinkCommentKeys = Set<String>()
            if let myProfileNameHelpKey {
                usedLinkCommentKeys.insert(myProfileNameHelpKey)
            }
            var usedEditRowContents = Set<String>()
            var usesCommunityCard = false
            for section in editSections {
                var minY = bottom + ProfileScreenComponent.cardSpacing
                if section.contains(.note) {
                    hasNote = true
                    var cardTransition = transition
                    let cardView: ProfileEditCardView
                    if let current = self.editNoteCardView {
                        cardView = current
                    } else {
                        cardTransition = .immediate
                        cardView = ProfileEditCardView()
                        cardView.onNoteChange = { [weak self] note in
                            guard let session = self?.editSession else {
                                return
                            }
                            if session.isBot || session.group != nil || session.myProfile != nil {
                                session.about = note.string
                            } else {
                                session.note = note
                            }
                        }
                        cardView.onNoteAdopted = { [weak self] note in
                            self?.editSession?.adoptNote(note)
                        }
                        cardView.onLayoutRequest = { [weak self] transition in
                            guard let self, !self.isLayingOutEditing else {
                                return
                            }
                            self.state?.updated(transition: transition)
                        }
                        self.pageContentView.insertSubview(cardView, belowSubview: self.pocketView)
                        self.editNoteCardView = cardView
                    }
                    let size = cardView.update(context: component.context, theme: theme, strings: strings, note: currentNote, field: session.myProfile != nil ? .bio(initial: session.about, limit: Int(component.context.userLimits.maxAboutLength)) : ((session.isBot || session.group != nil) ? .description(initial: session.about) : .note), colors: cardColors, placeholderColor: placeholderColor, comment: section.contains(.noteInfo) ? strings.PeerInfo_AddNotesInfo : "", commentColor: isColored ? cardColors.label : theme.list.freeTextColor, commentFontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize, background: { cardBackground(minY, $0) }, width: cardWidth, transition: cardTransition)
                    cardTransition.setFrame(view: cardView, frame: CGRect(x: cardMinX, y: minY, width: cardWidth, height: size.height))
                    bottom = minY + size.height
                    if section.contains(.myProfileBioPrivacy), let text = self.myProfileCommentText(.myProfileBioPrivacy, strings: strings) {
                        // My Profile's bio (slice 7b): who sees it, its link to the bio's privacy, right under the card as
                        // the other comments (the card's own comment is empty).
                        bottom = minY + cardView.cardHeight
                        let key = "bioPrivacy"
                        usedLinkCommentKeys.insert(key)
                        let commentView = self.editLinkCommentViews[key] ?? {
                            let view = ProfileCommentFooterView()
                            self.pageContentView.insertSubview(view, belowSubview: self.pocketView)
                            self.editLinkCommentViews[key] = view
                            return view
                        }()
                        commentView.onLink = { [weak self] _ in
                            self?.controller?.actionRouter.perform(.openBioPrivacy)
                        }
                        if case let .comment(attributed, _) = ProfileScreenComponent.botCommentText(text, rowsContext: rowsContext) {
                            let commentHeight = commentView.update(text: attributed, icon: nil, width: cardWidth, context: component.context, theme: theme, color: isColored ? cardColors.label : theme.list.freeTextColor, linkColor: cardColors.accentAction, linkHighlightColor: cardColors.linkHighlight, transition: .immediate)
                            let commentFrame = CGRect(x: cardMinX, y: bottom, width: cardWidth, height: commentHeight)
                            cardTransition.setFrame(view: commentView, frame: commentFrame)
                            bottom = commentFrame.maxY
                        }
                    }
                } else {
                    if section.contains(where: { if case .resetPhoto = $0 { return true } else { return false } }), let peer = component.data?.peer {
                        var original: TelegramMediaImage?
                        if let cachedUserData, case let .known(photo) = cachedUserData.photo {
                            original = photo
                        }
                        self.editResetIcon.onLoaded = { [weak self] in
                            guard let self, self.isEditing, !self.isLayingOutEditing else {
                                return
                            }
                            self.state?.updated(transition: .immediate)
                        }
                        self.editResetIcon.update(context: component.context, peer: peer, original: original)
                    }
                    let compactName = component.data?.peer?.compactDisplayTitle ?? ""
                    // A bot's or a group's community (slices 4b, 5c): 1e's community card, the section's rows in a card under it.
                    let communityRow: ProfileEditRow? = section.contains(.botCommunity) ? .botCommunity : (section.contains(.groupCommunity) ? .groupCommunity : nil)
                    if let communityRow, let linked = component.data?.linkedCommunityData {
                        usesCommunityCard = true
                        let communityView = self.editCommunityCardView ?? {
                            let view = ProfileLeadingCardView()
                            view.onTap = { [weak self, weak view] in
                                guard let self, let view else {
                                    return
                                }
                                self.editRowTapped(self.editCommunityRowId, view: view)
                            }
                            self.pageContentView.insertSubview(view, belowSubview: self.pocketView)
                            self.editCommunityCardView = view
                            return view
                        }()
                        self.editCommunityRowId = View.editRowId(communityRow)
                        communityView.context = component.context
                        communityView.theme = theme
                        let peer = EnginePeer(linked.peer)
                        let subtitle = (linked.cachedData?.linkedPeers.count).flatMap { strings.PeerInfo_Community(Int32(clamping: $0)) }
                        let leadingColors = ProfileLeadingCardView.Colors(text: cardColors.value, destructive: theme.list.itemDestructiveColor, label: cardColors.label, highlight: cardColors.highlight)
                        let height = communityView.measure(content: .community(title: peer.compactDisplayTitle, subtitle: subtitle, peer: peer, fontSize: fontSize), width: cardWidth, colors: leadingColors, transition: .immediate)
                        let communityFrame = CGRect(x: cardMinX, y: minY, width: cardWidth, height: height)
                        transition.setFrame(view: communityView, frame: communityFrame)
                        communityView.update(size: communityFrame.size, background: { cardBackground(communityFrame.minY, $0) }, transition: .immediate)
                        bottom = communityFrame.maxY
                        minY = communityFrame.maxY + ProfileScreenComponent.cardSpacing
                    }
                    var rows: [ProfileInfoCardView.Row] = []
                    for row in section {
                        if let actionRow = View.editActionRow(row, strings: strings, colors: cardColors, fontSize: fontSize, compactName: compactName, resetIcon: self.editResetIcon.image) {
                            rows.append(actionRow)
                        } else if let disclosureRow = self.editDisclosureRow(row, rowsContext: rowsContext) {
                            usedEditRowContents.insert(disclosureRow.id)
                            rows.append(disclosureRow)
                        }
                    }
                    if rows.isEmpty {
                        continue
                    }
                    let key = rows.map(\.id).joined(separator: ",")
                    usedActionKeys.insert(key)
                    var cardTransition = transition
                    let cardView: ProfileInfoCardView
                    if let current = self.editActionCardViews[key] {
                        cardView = current
                    } else {
                        cardTransition = .immediate
                        cardView = ProfileInfoCardView()
                        cardView.onTap = { [weak self] id, view in
                            self?.editRowTapped(id, view: view)
                        }
                        self.pageContentView.insertSubview(cardView, belowSubview: self.pocketView)
                        self.editActionCardViews[key] = cardView
                    }
                    let heights = cardView.measure(rows: rows, width: cardWidth, context: component.context, theme: theme, colors: cardColors, transition: cardTransition)
                    let frame = CGRect(x: cardMinX, y: minY, width: cardWidth, height: heights.reduce(0.0, +))
                    cardTransition.setFrame(view: cardView, frame: frame)
                    cardView.update(size: frame.size, background: { cardBackground(frame.minY, $0) }, colors: cardColors, transition: cardTransition)
                    bottom = frame.maxY
                    if let comment = section.first(where: { $0 == .myProfileBirthdayPrivacy || $0 == .myProfileChatAutomationInfo }), let text = self.myProfileCommentText(comment, strings: strings) {
                        // My Profile's comments (slice 7b): the birthday's privacy with its link, Chat Automation's.
                        usedLinkCommentKeys.insert(key)
                        let commentView = self.editLinkCommentViews[key] ?? {
                            let view = ProfileCommentFooterView()
                            self.pageContentView.insertSubview(view, belowSubview: self.pocketView)
                            self.editLinkCommentViews[key] = view
                            return view
                        }()
                        commentView.onLink = { [weak self] _ in
                            if comment == .myProfileBirthdayPrivacy {
                                self?.controller?.actionRouter.perform(.openBirthdayPrivacy)
                            }
                        }
                        if case let .comment(attributed, _) = ProfileScreenComponent.botCommentText(text, rowsContext: rowsContext) {
                            let commentHeight = commentView.update(text: attributed, icon: nil, width: cardWidth, context: component.context, theme: theme, color: isColored ? cardColors.label : theme.list.freeTextColor, linkColor: cardColors.accentAction, linkHighlightColor: cardColors.linkHighlight, transition: .immediate)
                            let commentFrame = CGRect(x: cardMinX, y: frame.maxY, width: cardWidth, height: commentHeight)
                            cardTransition.setFrame(view: commentView, frame: commentFrame)
                            bottom = commentFrame.maxY
                        }
                    } else if let comment = section.first(where: { $0 == .botFatherInfo || $0 == .botCommunityInfo }) {
                        // A bot's comment under its card (today's `PeerInfoScreenCommentItem`), BotFather's with its link.
                        usedLinkCommentKeys.insert(key)
                        let commentView = self.editLinkCommentViews[key] ?? {
                            let view = ProfileCommentFooterView()
                            self.pageContentView.insertSubview(view, belowSubview: self.pocketView)
                            self.editLinkCommentViews[key] = view
                            return view
                        }()
                        commentView.onLink = { [weak self, weak commentView] _ in
                            guard let self, let commentView else {
                                return
                            }
                            self.editRowTapped(View.editRowId(comment), view: commentView)
                        }
                        let text = comment == .botFatherInfo ? strings.PeerInfo_Bot_BotFatherInfo : strings.PeerInfo_Community_BotInfo
                        guard case let .comment(attributed, _) = ProfileScreenComponent.botCommentText(text, rowsContext: rowsContext) else {
                            continue
                        }
                        let commentHeight = commentView.update(text: attributed, icon: nil, width: cardWidth, context: component.context, theme: theme, color: isColored ? cardColors.label : theme.list.freeTextColor, linkColor: cardColors.accentAction, linkHighlightColor: cardColors.linkHighlight, transition: .immediate)
                        let commentFrame = CGRect(x: cardMinX, y: frame.maxY, width: cardWidth, height: commentHeight)
                        cardTransition.setFrame(view: commentView, frame: commentFrame)
                        bottom = commentFrame.maxY
                    } else if let commentText = View.editCommentText(section: section, strings: strings, compactName: compactName) {
                        usedCommentKeys.insert(key)
                        // Today's comment under the photo rows (and a group's Topics and community rows), in the note
                        // comment's style.
                        let label = self.editCommentViews[key] ?? {
                            let label = UILabel()
                            label.numberOfLines = 0
                            self.pageContentView.insertSubview(label, belowSubview: self.pocketView)
                            self.editCommentViews[key] = label
                            return label
                        }()
                        let inset = ProfileInfoCardView.horizontalInset
                        label.attributedText = NSAttributedString(string: commentText, font: Font.regular(component.presentationData.listsFontSize.itemListBaseHeaderFontSize), textColor: isColored ? cardColors.label : theme.list.freeTextColor)
                        let commentSize = label.sizeThatFits(CGSize(width: max(1.0, cardWidth - inset * 2.0), height: .greatestFiniteMagnitude))
                        let commentFrame = CGRect(x: cardMinX + inset, y: frame.maxY + ProfileVerificationFooterView.verticalInset, width: ceil(commentSize.width), height: ceil(commentSize.height))
                        cardTransition.setFrame(view: label, frame: commentFrame)
                        bottom = commentFrame.maxY + ProfileVerificationFooterView.verticalInset
                    }
                }
            }
            for (key, label) in self.editCommentViews where !usedCommentKeys.contains(key) {
                label.removeFromSuperview()
                self.editCommentViews[key] = nil
            }
            for (key, view) in self.editLinkCommentViews where !usedLinkCommentKeys.contains(key) {
                view.removeFromSuperview()
                self.editLinkCommentViews[key] = nil
            }
            self.editRowContents = self.editRowContents.filter { usedEditRowContents.contains($0.key) }
            if !usesCommunityCard, let view = self.editCommunityCardView {
                self.editCommunityCardView = nil
                self.cardResample.forget(ObjectIdentifier(view))
                view.removeFromSuperview()
            }
            if !hasNote, let view = self.editNoteCardView {
                self.editNoteCardView = nil
                view.removeFromSuperview()
            }
            for (key, view) in self.editActionCardViews where !usedActionKeys.contains(key) {
                view.removeFromSuperview()
                self.editActionCardViews[key] = nil
            }
            return bottom
        }

        /// An edit action row (Decision 9): Suggest Date of Birth and the photo rows with today's icons in the accent
        /// colour (Reset's is the original photo, `resetIcon`, once loaded), Delete Contact destructive. The note's rows
        /// are the note card's, the photo comment is drawn under the card.
        static func editActionRow(_ row: ProfileEditRow, strings: PresentationStrings, colors: ProfileInfoCardView.Colors, fontSize: CGFloat, compactName: String, resetIcon: UIImage?) -> ProfileInfoCardView.Row? {
            let title: String
            let color: UIColor
            var icon: ProfileInfoCardView.Row.Icon?
            switch row {
            case .note, .noteInfo, .customPhotoInfo:
                return nil
            case .botUsername, .botAffiliate, .botFatherInfo, .botCommunity, .botCommunityInfo:
                // An own bot's disclosure rows, comments and community card: the page's.
                return nil
            case .groupType, .groupChatHistory, .groupInviteLinks, .groupLinkedChannel, .groupReactions, .groupWelcomeMessages, .groupAppearance, .groupTopics, .groupTopicsInfo, .groupMembers, .groupPermissions, .groupAdmins, .groupMemberRequests, .groupRemovedUsers, .groupRecentActions, .groupCommunity, .groupAddToCommunityInfo:
                // A group's disclosure rows, comments and community card (slice 5c): the page's.
                return nil
            case .myProfileBioPrivacy, .myProfileBirthday, .myProfileBirthdayPicker, .myProfileBirthdayPrivacy, .myProfilePhone, .myProfileUsername, .myProfileColor, .myProfilePersonalChannel, .myProfileChatAutomation, .myProfileChatAutomationInfo:
                // My Profile's rows, picker and comments (slice 7b): the page's.
                return nil
            case .myProfileBirthdayRemove:
                // Today's action item (SI:456-459): the accent, natural alignment.
                title = strings.Settings_Birthday_Remove
                color = colors.accentAction
            case .channelType, .channelDiscussion, .channelReactions, .channelAppearance, .channelAutoTranslate, .channelDirectMessages, .channelSubscribers, .channelStatistics, .channelAffiliatePrograms, .channelAddToCommunityInfo, .channelDirectMessagesCard:
                // A broadcast's disclosure rows, switch and comment (slice 6c): the page's.
                return nil
            case .channelAddToCommunity:
                // Today's accent action with the communities icon (`PeerInfoProfileItems.swift:1451-1456`).
                title = strings.PeerInfo_Community_AddChannel
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Item List/CommunitiesIcon"), color: color).flatMap { .leading($0) }
            case .channelRemoveFromCommunity:
                title = strings.PeerInfo_Community_RemoveChannel
                color = colors.destructiveAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/RemoveIcon"), color: color).flatMap { .leading($0) }
            case .deleteChannel:
                // Today's destructive action without an icon (`:1458-1460`).
                title = strings.ChannelInfo_DeleteChannel
                color = colors.destructiveAction
            case .groupAddToCommunity:
                // Today's accent action with the communities icon (`PeerInfoProfileItems.swift:1702-1707`).
                title = strings.PeerInfo_Community_AddGroup
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Item List/CommunitiesIcon"), color: color).flatMap { .leading($0) }
            case .groupRemoveFromCommunity:
                title = strings.PeerInfo_Community_RemoveGroup
                color = colors.destructiveAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/RemoveIcon"), color: color).flatMap { .leading($0) }
            case .deleteGroup:
                // Today's destructive action without an icon (`:1709-1711`).
                title = strings.Group_DeleteGroup
                color = colors.destructiveAction
            case .botVerifyAccounts:
                title = strings.PeerInfo_VerifyAccounts
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/BotVerify"), color: color).flatMap { .leading($0) }
            case .botEditIntro:
                title = strings.PeerInfo_Bot_EditIntro
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/BotIntro"), color: color).flatMap { .leading($0) }
            case .botEditCommands:
                title = strings.PeerInfo_Bot_EditCommands
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/BotCommands"), color: color).flatMap { .leading($0) }
            case .botChangeSettings:
                title = strings.PeerInfo_Bot_ChangeSettings
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/BotSettings"), color: color).flatMap { .leading($0) }
            case .botAddToCommunity:
                title = strings.PeerInfo_Community_AddBot
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Item List/CommunitiesIcon"), color: color).flatMap { .leading($0) }
            case .botRemoveFromCommunity:
                title = strings.PeerInfo_Community_RemoveBot
                color = colors.destructiveAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/RemoveIcon"), color: color).flatMap { .leading($0) }
            case .suggestPhoto:
                title = strings.UserInfo_SuggestPhoto(compactName).string
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Peer Info/SuggestAvatar"), color: color).flatMap { .leading($0) }
            case let .customPhoto(isChange):
                title = isChange ? strings.UserInfo_ChangeCustomPhoto(compactName).string : strings.UserInfo_SetCustomPhoto(compactName).string
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Settings/SetAvatar"), color: color).flatMap { .leading($0) }
            case let .resetPhoto(resetTitle):
                switch resetTitle {
                case .resetPhoto:
                    title = strings.UserInfo_ResetCustomPhoto
                case .resetVideo:
                    title = strings.UserInfo_ResetCustomVideo
                case .removePhoto:
                    title = strings.UserInfo_RemoveCustomPhoto
                case .removeVideo:
                    title = strings.UserInfo_RemoveCustomVideo
                }
                color = colors.accentAction
                icon = resetIcon.map { .leading($0) }
            case .suggestBirthday:
                title = strings.UserInfo_SuggestBirthdate
                color = colors.accentAction
                icon = generateTintedImage(image: UIImage(bundleImageName: "Contact List/AddBirthdayIcon"), color: color).flatMap { .leading($0) }
            case .deleteContact:
                title = strings.UserInfo_DeleteContact
                color = colors.destructiveAction
            }
            return ProfileInfoCardView.Row(
                id: View.editRowId(row),
                label: "",
                value: NSAttributedString(string: title, attributes: [.font: Font.regular(fontSize), .foregroundColor: color]),
                icon: icon,
                isAction: true,
                hasTap: true,
                accessibilityLabel: title
            )
        }

        /// The plain comment under an edit card: the photo rows' (slice 3b), a group's Topics' and Add Group's (slice 5c,
        /// today's `PeerInfoScreenCommentItem`s).
        static func editCommentText(section: [ProfileEditRow], strings: PresentationStrings, compactName: String) -> String? {
            if section.contains(.customPhotoInfo) {
                return strings.UserInfo_CustomPhotoInfo(compactName).string
            }
            if section.contains(.groupTopicsInfo) {
                return strings.PeerInfo_OptionTopicsText
            }
            if section.contains(.groupAddToCommunityInfo) {
                return strings.PeerInfo_Community_GroupInfo
            }
            if section.contains(.channelAddToCommunityInfo) {
                return strings.PeerInfo_Community_ChannelInfo
            }
            return nil
        }

        static func editRowId(_ row: ProfileEditRow) -> String {
            switch row {
            case .note:
                return "edit_note"
            case .noteInfo:
                return "edit_noteInfo"
            case .suggestBirthday:
                return "edit_suggestBirthday"
            case .deleteContact:
                return "edit_deleteContact"
            case .suggestPhoto:
                return "edit_suggestPhoto"
            case .customPhoto:
                return "edit_customPhoto"
            case .resetPhoto:
                return "edit_resetPhoto"
            case .customPhotoInfo:
                return "edit_customPhotoInfo"
            case .botUsername:
                return "edit_botUsername"
            case .botAffiliate:
                return "edit_botAffiliate"
            case .botVerifyAccounts:
                return "edit_botVerifyAccounts"
            case .botEditIntro:
                return "edit_botEditIntro"
            case .botEditCommands:
                return "edit_botEditCommands"
            case .botChangeSettings:
                return "edit_botChangeSettings"
            case .botFatherInfo:
                return "edit_botFatherInfo"
            case .botCommunity:
                return "edit_botCommunity"
            case .botRemoveFromCommunity:
                return "edit_botRemoveFromCommunity"
            case .botAddToCommunity:
                return "edit_botAddToCommunity"
            case .botCommunityInfo:
                return "edit_botCommunityInfo"
            case .groupType:
                return "edit_groupType"
            case .groupChatHistory:
                return "edit_groupChatHistory"
            case .groupInviteLinks:
                return "edit_groupInviteLinks"
            case .groupLinkedChannel:
                return "edit_groupLinkedChannel"
            case .groupReactions:
                return "edit_groupReactions"
            case .groupWelcomeMessages:
                return "edit_groupWelcomeMessages"
            case .groupAppearance:
                return "edit_groupAppearance"
            case .groupTopics:
                return "edit_groupTopics"
            case .groupTopicsInfo:
                return "edit_groupTopicsInfo"
            case .groupMembers:
                return "edit_groupMembers"
            case .groupPermissions:
                return "edit_groupPermissions"
            case .groupAdmins:
                return "edit_groupAdmins"
            case .groupMemberRequests:
                return "edit_groupMemberRequests"
            case .groupRemovedUsers:
                return "edit_groupRemovedUsers"
            case .groupRecentActions:
                return "edit_groupRecentActions"
            case .groupCommunity:
                return "edit_groupCommunity"
            case .groupRemoveFromCommunity:
                return "edit_groupRemoveFromCommunity"
            case .groupAddToCommunity:
                return "edit_groupAddToCommunity"
            case .groupAddToCommunityInfo:
                return "edit_groupAddToCommunityInfo"
            case .channelType:
                return "edit_channelType"
            case .channelDiscussion:
                return "edit_channelDiscussion"
            case .channelReactions:
                return "edit_channelReactions"
            case .channelAppearance:
                return "edit_channelAppearance"
            case .channelAutoTranslate:
                return "edit_channelAutoTranslate"
            case .channelDirectMessages:
                return "edit_channelDirectMessages"
            case .channelDirectMessagesCard:
                return "edit_channelDirectMessagesCard"
            case .myProfileBioPrivacy:
                return "edit_myProfileBioPrivacy"
            case .myProfileBirthday:
                return "edit_myProfileBirthday"
            case .myProfileBirthdayPicker:
                return "edit_myProfileBirthdayPicker"
            case .myProfileBirthdayRemove:
                return "edit_myProfileBirthdayRemove"
            case .myProfileBirthdayPrivacy:
                return "edit_myProfileBirthdayPrivacy"
            case .myProfilePhone:
                return "edit_myProfilePhone"
            case .myProfileUsername:
                return "edit_myProfileUsername"
            case .myProfileColor:
                return "edit_myProfileColor"
            case .myProfilePersonalChannel:
                return "edit_myProfilePersonalChannel"
            case .myProfileChatAutomation:
                return "edit_myProfileChatAutomation"
            case .myProfileChatAutomationInfo:
                return "edit_myProfileChatAutomationInfo"
            case .channelSubscribers:
                return "edit_channelSubscribers"
            case .channelStatistics:
                return "edit_channelStatistics"
            case .channelAffiliatePrograms:
                return "edit_channelAffiliatePrograms"
            case .channelRemoveFromCommunity:
                return "edit_channelRemoveFromCommunity"
            case .channelAddToCommunity:
                return "edit_channelAddToCommunity"
            case .channelAddToCommunityInfo:
                return "edit_channelAddToCommunityInfo"
            case .deleteChannel:
                return "edit_deleteChannel"
            case .deleteGroup:
                return "edit_deleteGroup"
            }
        }

        private func editRowTapped(_ id: String, view: UIView) {
            guard self.isEditing, let controller = self.controller else {
                return
            }
            // A group's rows (slice 5c).
            if let row = self.editRowsById[id], let action = profileGroupEditRowAction(row) {
                controller.actionRouter.perform(action, source: .row(id, view))
                return
            }
            // My Profile's rows (slice 7b): the birthday's picker and Remove change the session's drafts.
            if let row = self.editRowsById[id], let action = profileMyProfileEditRowAction(row) {
                switch action {
                case .toggleBirthdayEditing:
                    if let form = self.editSession?.myProfile {
                        form.isEditingBirthday.toggle()
                        // Today's opens an empty birthday on 1 January (PIS:745-761).
                        if form.isEditingBirthday && form.currentBirthday == nil {
                            form.birthday = .some(TelegramBirthday(day: 1, month: 1, year: nil))
                        }
                        self.state?.updated(transition: .spring(duration: 0.4))
                    }
                case .removeBirthday:
                    if let form = self.editSession?.myProfile {
                        form.birthday = .some(nil)
                        form.isEditingBirthday = false
                        self.state?.updated(transition: .spring(duration: 0.4))
                    }
                default:
                    controller.actionRouter.perform(action, source: .row(id, view))
                }
                return
            }
            // A broadcast's own rows (slice 6c); Auto-Translate's switch performs its own.
            if let row = self.editRowsById[id], let action = profileChannelEditRowAction(row) {
                if case .channelAutoTranslate = row {
                    return
                }
                controller.actionRouter.perform(action, source: .row(id, view))
                return
            }
            // An own bot's rows (slice 4b).
            if let row = self.editRowsById[id], let action = profileBotEditRowAction(row) {
                controller.actionRouter.perform(action, source: .row(id, view))
                return
            }
            switch id {
            case View.editRowId(.suggestBirthday):
                controller.actionRouter.perform(.suggestBirthday, source: .row(id, view))
            case View.editRowId(.deleteContact):
                controller.actionRouter.perform(.deleteContact, source: .row(id, view))
            case View.editRowId(.suggestPhoto):
                controller.actionRouter.perform(.suggestPhoto, source: .row(id, view))
            case View.editRowId(.customPhoto(isChange: false)):
                controller.actionRouter.perform(.setCustomPhoto, source: .row(id, view))
            case View.editRowId(.resetPhoto(.resetPhoto)):
                controller.actionRouter.perform(.resetCustomPhoto, source: .row(id, view))
            default:
                break
            }
        }

        /// The field holding the focus on the edit page: a name, or the note.
        private var focusedEditField: UIView? {
            return self.editFieldsView?.focusedField ?? self.editNoteCardView?.focusedField
        }

        /// Keeps the focused field and 16 pt around it between the bar and the keyboard (Task 4,
        /// `profileEditFocusOffset`): on a new focus, a keyboard height or a note that grew or shrank (or at once with
        /// `force`), so a page the user scrolled stays where it is otherwise.
        private func keepFocusedEditFieldVisible(force: Bool, transition: ComponentTransition) {
            guard self.isEditing else {
                return
            }
            let field = self.focusedEditField
            let focusKey = field.map(ObjectIdentifier.init)
            let keyboardInset = self.pageScroller.bottomInset
            let noteHeight = self.editNoteCardView?.cardHeight ?? 0.0
            let changed = force || focusKey != self.editFocusKey || keyboardInset != self.editKeyboardInset || noteHeight != self.editNoteHeight
            self.editFocusKey = focusKey
            self.editKeyboardInset = keyboardInset
            self.editNoteHeight = noteHeight
            guard changed, let field else {
                return
            }
            let frame = field.convert(field.bounds, to: self.pageScroller.contentView)
            let viewportHeight = self.pageScroller.bounds.height
            let maxOffset = self.pageScroller.contentHeight + keyboardInset - viewportHeight
            if let target = profileEditFocusOffset(offset: self.pageScroller.offset, fieldMinY: frame.minY, fieldMaxY: frame.maxY, viewportHeight: viewportHeight, topInset: self.navigationHeight, keyboardHeight: keyboardInset, margin: 16.0, maxOffset: maxOffset) {
                self.setEditOffset(target, transition: transition)
            }
        }

        /// Moves the edit page to `offset` with `transition` (the keyboard's, or the field's focus). The soft edge,
        /// fixed to the screen's top, moves with the page's bounds so it stays there.
        private func setEditOffset(_ offset: CGFloat, transition: ComponentTransition) {
            let previousOffset = self.pageScroller.offset
            guard abs(previousOffset - offset) > 0.5 else {
                return
            }
            self.isUpdating = true
            self.pageScroller.setOffset(offset, notifies: false)
            self.isUpdating = false
            self.applyHeaderMotion()
            if !transition.animation.isImmediate {
                // Additive, so it adds to edit mode's switch slide still running (`animateEditSwitchScroll`).
                transition.animateBoundsOrigin(view: self.pageScroller.contentView, from: CGPoint(x: 0.0, y: previousOffset - offset), to: CGPoint(), additive: true)
                transition.animatePosition(view: self.pocketView, from: CGPoint(x: 0.0, y: previousOffset - offset), to: CGPoint(), additive: true)
            }
        }

        // MARK: - A contact's avatar upload (slice 3b)

        /// Today's `setupProfilePhotoUpload`: an expanded photo collapses at once and the page goes to the top; a custom
        /// photo then shows on the avatar (0.2 s ease-in-out), a suggestion does not (`profileAvatarUploadOverlay`).
        func avatarUploadStarted(image: UIImage, mode: ProfileAvatarEditMode) {
            if self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005 {
                self.collapsePhoto(animated: false)
            }
            self.pageScroller.haltMotion()
            self.pageScroller.setOffset(0.0)
            self.avatarUpload = (image, mode, nil)
            self.state?.updated(transition: mode == .custom ? ComponentTransition(animation: .curve(duration: 0.2, curve: .easeInOut)) : .immediate)
        }

        /// The picker's Delete (today's `deleteProfilePhoto(item)`, PIS:4813-4824): the main photo, which the request removes,
        /// leaves the list at once; when that empties the list, the photo closes and the page goes back to the top. (Today's
        /// drops the item shown when the picker opened, always the main one: the picker with Delete opens only collapsed.)
        func removeShownPhoto() {
            guard let list = self.photoView.listContainer, let item = list.galleryEntries.first.flatMap({ PeerInfoAvatarListItem(entry: $0) }) else {
                return
            }
            if list.deleteItem(item) {
                if self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005 {
                    self.collapsePhoto(animated: false)
                }
                self.pageScroller.setOffset(0.0)
                self.state?.updated(transition: .immediate)
            }
        }

        func avatarUploadProgressed(_ progress: ProfileAvatarUploadProgress) {
            guard self.avatarUpload != nil else {
                return
            }
            self.avatarUpload?.progress = progress
            self.applyAvatarUpload()
        }

        func avatarUploadEnded() {
            guard self.avatarUpload != nil else {
                return
            }
            self.avatarUpload = nil
            self.state?.updated(transition: .immediate)
        }

        private func applyAvatarUpload() {
            let upload = self.avatarUpload
            self.headerView.updateAvatarUpload(image: upload?.image, overlay: upload.flatMap { profileAvatarUploadOverlay(mode: $0.mode, progress: $0.progress, isEnded: false) })
        }

        /// The rest page's views under edit mode: hidden while editing, shown again after.
        private func applyRestVisibility() {
            let isEditing = self.isEditing
            if isEditing {
                // After its fade out (`fadeGlassHosts`).
                self.buttonsView.isHidden = !self.isFadingOut(self.buttonsView)
                self.infoCardView.isHidden = true
                self.sectionStackView.isHidden = true
            }
            for view in self.leadingCardViews.values {
                view.isHidden = isEditing
            }
            if isEditing, let island = self.musicIslandView {
                // After its fade out, as the buttons (`fadeGlassHosts`).
                island.isHidden = !self.isFadingOut(island)
            } else {
                self.musicIslandView?.isHidden = false
            }
            if isEditing, let balancePill = self.balancePillView {
                balancePill.isHidden = !self.isFadingOut(balancePill)
            } else {
                self.balancePillView?.isHidden = false
            }
            self.personalChannelCardView?.isHidden = isEditing
        }

        /// The islands' source (`PeerInfoIslandView`): `colors` at `locations` (points from the screen's top), the last one
        /// on to the bottom, in one gradient layer over the whole screen. On the look switch the colours animate (every
        /// island shows them through its portal); otherwise they are set at once, when the look changes.
        private func updateIslandSource(look: ProfileLook, colors: [UIColor], locations: [CGFloat], size: CGSize, transition: ComponentTransition) {
            let islandSourceView: PortalSourceView
            if let current = self.islandSourceView {
                islandSourceView = current
            } else {
                islandSourceView = PortalSourceView()
                islandSourceView.alpha = 0.0
                islandSourceView.isUserInteractionEnabled = false
                islandSourceView.layer.addSublayer(self.islandSourceGradient)
                self.insertSubview(islandSourceView, aboveSubview: self.backdropView)
                self.islandSourceView = islandSourceView
            }
            let height = max(size.height, (locations.last ?? 0.0) + 1.0)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            islandSourceView.frame = CGRect(origin: CGPoint(), size: size)
            self.islandSourceGradient.frame = CGRect(x: 0.0, y: 0.0, width: size.width, height: height)
            if let key = self.islandSourceKey, key.look == look, key.height == height, key.colors == colors {
            } else {
                self.islandSourceKey = (look, height, colors)
                let previousColors = (self.islandSourceGradient.animation(forKey: "lookSwitch") != nil ? self.islandSourceGradient.presentation()?.colors : nil) ?? self.islandSourceGradient.colors
                // The last colour on to the bottom, as one more stop; both looks have the same stops.
                let newColors = (colors + [colors.last ?? .clear]).map { $0.cgColor }
                let newLocations = (locations.map { $0 / height } + [1.0]).map { NSNumber(value: Double($0)) }
                if self.isSwitchingLook, case let .curve(duration, _) = transition.animation, let previousColors, previousColors.count == newColors.count {
                    let factor = UIView.animationDurationFactor()
                    let animation = CABasicAnimation(keyPath: "colors")
                    animation.fromValue = previousColors
                    animation.toValue = newColors
                    animation.duration = duration * (factor > 0.0 ? factor : 1.0)
                    animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    self.islandSourceGradient.add(animation, forKey: "lookSwitch")
                } else {
                    self.islandSourceGradient.removeAnimation(forKey: "lookSwitch")
                }
                self.islandSourceGradient.colors = newColors
                self.islandSourceGradient.locations = newLocations
            }
            CATransaction.commit()
            self.paneContainer?.updateIslandBackgroundSource(islandSourceView, transition: .immediate)
        }

        /// Edit mode's own views (its cards, the fields, the photo button).
        private var editViews: [UIView] {
            var views: [UIView] = Array(self.editActionCardViews.values)
            views.append(contentsOf: Array(self.editCommentViews.values) as [UIView])
            views.append(contentsOf: Array(self.editLinkCommentViews.values) as [UIView])
            if let view = self.editFieldsView {
                views.append(view)
            }
            if let view = self.editPhotoButton {
                views.append(view)
            }
            if let view = self.editCommunityCardView {
                views.append(view)
            }
            if let view = self.editNoteCardView {
                views.append(view)
            }
            return views
        }

        private func removeEditViews() {
            let views = self.editViews
            for view in views {
                self.cardResample.forget(ObjectIdentifier(view))
                view.removeFromSuperview()
            }
            self.editFieldsView = nil
            self.editNoteCardView = nil
            self.editActionCardViews = [:]
            self.editCommentViews = [:]
            self.editLinkCommentViews = [:]
            self.editRowContents = [:]
            self.editPhotoButton = nil
            self.editCommunityCardView = nil
        }

        /// An own bot's disclosure rows in edit mode (slice 4b): Username (`"@name"`, a bare "@" without one) and the
        /// affiliate program (its commission's badge, or Off), as today's disclosure items.
        private func editDisclosureRow(_ row: ProfileEditRow, rowsContext c: ProfileBotRowsContext) -> ProfileInfoCardView.Row? {
            switch row {
            case let .botUsername(name):
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.bot, title: c.strings.PeerInfo_Bot_Username, value: .text("@\(name ?? "")"), rowsContext: c, contents: &self.editRowContents)
            case let .botAffiliate(affiliate):
                let value: ProfileDisclosureRowContent.Value
                switch affiliate {
                case let .running(permille):
                    value = .badge("\(formatPermille(permille))%")
                case .off:
                    value = .text(c.strings.PeerInfo_ItemAffiliateProgram_ValueOff)
                }
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.affiliateProgram, title: c.strings.PeerInfo_ItemAffiliateProgram_Title, value: value, rowsContext: c, contents: &self.editRowContents)
            case .channelType, .channelDiscussion, .channelReactions, .channelAppearance, .channelAutoTranslate, .channelDirectMessages, .channelSubscribers, .channelStatistics, .channelAffiliatePrograms:
                return self.channelEditRow(row, rowsContext: c)
            case .myProfileBirthday, .myProfileBirthdayPicker, .myProfilePhone, .myProfileUsername, .myProfileColor, .myProfilePersonalChannel, .myProfileChatAutomation:
                return self.myProfileEditRow(row, rowsContext: c)
            case .channelDirectMessagesCard:
                return self.directMessagesCardRow(id: View.editRowId(row), contents: &self.editRowContents, theme: c.theme, cardColors: c.colors, isColored: c.isColored)
            default:
                return self.groupEditDisclosureRow(row, rowsContext: c)
            }
        }

        /// A channel's direct messages card as a section row (slice 6d, today's `PeerInfoScreenPersonalChannelItem` with the
        /// data's `personalChannel`, the monoforum's): no title; the row's tap is the caller's, the avatar's its own.
        private func directMessagesCardRow(id: String, contents: inout [String: ProfileInfoRowCustomContent], theme: PresentationTheme, cardColors: ProfileInfoCardView.Colors, isColored: Bool) -> ProfileInfoCardView.Row? {
            guard let component = self.component, let personalChannel = component.data?.personalChannel else {
                return nil
            }
            let content = (contents[id] as? ProfileChatRowContent) ?? ProfileChatRowContent()
            contents[id] = content
            content.cardView.parentController = { [weak self] in
                return self?.controller
            }
            let rowTheme: PresentationTheme
            if let current = self.personalChannelRowTheme, current.base === theme, current.colors == cardColors {
                rowTheme = current.theme
            } else {
                rowTheme = profileCardTheme(base: theme, colors: cardColors, isColored: isColored)
                self.personalChannelRowTheme = (theme, cardColors, rowTheme)
            }
            content.content = ProfilePersonalChannelCardView.Content(context: component.context, data: personalChannel, title: "", subscribers: nil, presentationData: component.presentationData, rowTheme: rowTheme, colors: cardColors)
            return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: true, hasMenu: false, accessibilityLabel: (personalChannel.peer.chatOrMonoforumMainPeer ?? personalChannel.peer.peer)?.compactDisplayTitle ?? "", custom: content)
        }

        /// The account's own stories tab has More (today's `isOwnStories`, PIS:6224).
        private var isOwnStories: Bool {
            guard let component = self.component, let peer = component.data?.peer else {
                return false
            }
            return peer.id == component.context.account.peerId
        }

        /// My Profile's edit facts (slice 7b) from the data, the account's privacy settings and channels, and the session.
        private func myProfileEditFacts(session: ProfileEditSession) -> ProfileMyProfileEditFacts {
            guard let component = self.component, let form = session.myProfile else {
                return ProfileMyProfileEditFacts()
            }
            let data = component.data
            let strings = component.presentationData.strings
            let privacy = data?.globalSettings?.privacySettings
            func audience(_ settings: SelectivePrivacySettings?) -> ProfilePrivacyAudience? {
                switch settings {
                case .enableEveryone:
                    return .everyone
                case .enableContacts:
                    return .contacts
                case .disableEveryone:
                    return .nobody
                case .none:
                    return nil
                }
            }
            var phone = ""
            if case let .user(user) = data?.peer, let number = user.phone {
                phone = formatPhoneNumber(context: component.context, number: number)
            }
            var username = ""
            if let addressName = data?.peer?.addressName, !addressName.isEmpty {
                username = "@\(addressName)"
            }
            var showsPersonalChannel = data?.personalChannel != nil
            if let channels = self.controller?.actionEnvironment.personalChannels, !channels.isEmpty {
                showsPersonalChannel = true
            }
            return ProfileMyProfileEditFacts(
                hasCachedData: data?.cachedData is CachedUserData,
                bioIsEmpty: session.about.isEmpty,
                bioPrivacy: audience(privacy?.bio),
                birthday: form.currentBirthday.flatMap { stringForCompactBirthday($0, strings: strings) },
                isEditingBirthday: form.isEditingBirthday,
                phone: phone,
                username: username,
                birthdayPrivacy: audience(privacy?.birthday),
                showsPersonalChannel: showsPersonalChannel,
                personalChannelTitle: data?.personalChannel?.peer.chatOrMonoforumMainPeer?.compactDisplayTitle,
                automationBotTitle: data?.businessConnectedBot.flatMap { "@\($0.compactDisplayTitle)" }
            )
        }

        /// My Profile's comments' texts (SI:408-478, :542).
        private func myProfileCommentText(_ row: ProfileEditRow, strings: PresentationStrings) -> String? {
            guard let session = self.editSession else {
                return nil
            }
            let facts = self.myProfileEditFacts(session: session)
            switch row {
            case .myProfileBioPrivacy:
                switch profileBioPrivacyComment(bioIsEmpty: facts.bioIsEmpty, privacy: facts.bioPrivacy) {
                case .empty:
                    return strings.Settings_About_PrivacyHelpEmpty
                case .audience(.everyone):
                    return strings.Settings_About_PrivacyHelpEveryone
                case .audience(.contacts):
                    return strings.Settings_About_PrivacyHelpContacts
                case .audience(.nobody):
                    return strings.Settings_About_PrivacyHelpNobody
                }
            case .myProfileBirthdayPrivacy:
                switch facts.birthdayPrivacy {
                case .everyone:
                    return strings.Settings_Birthday_PrivacyHelpEveryone
                case .contacts:
                    return strings.Settings_Birthday_PrivacyHelpContacts
                case .nobody:
                    return strings.Settings_Birthday_PrivacyHelpNobody
                case .none:
                    return nil
                }
            case .myProfileChatAutomationInfo:
                return strings.Settings_ChatAutomationInfo
            default:
                return nil
            }
        }

        /// My Profile's rows in edit mode (slice 7b): today's items (SI:438-542), each with its settings icon and label; the
        /// birthday's picker a row of its own.
        private func myProfileEditRow(_ row: ProfileEditRow, rowsContext c: ProfileBotRowsContext) -> ProfileInfoCardView.Row? {
            guard let component = self.component else {
                return nil
            }
            let strings = c.strings
            let presentationData = component.presentationData
            switch row {
            case let .myProfileBirthday(text, isOpen):
                // Today's: "Add" without a birthday, the accent while the picker is open, no arrow.
                let valueText = text ?? strings.Settings_Birthday_Add
                let value = NSAttributedString(string: valueText, font: Font.regular(c.fontSize), textColor: isOpen ? c.colors.accentAction : c.colors.label)
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.birthday, title: strings.Settings_Birthday, value: .attributed(value), hasArrow: false, rowsContext: c, contents: &self.editRowContents)
            case .myProfileBirthdayPicker:
                guard let form = self.editSession?.myProfile, let birthday = form.currentBirthday else {
                    return nil
                }
                let id = View.editRowId(row)
                let content = (self.editRowContents[id] as? ProfileBirthdayPickerRowContent) ?? ProfileBirthdayPickerRowContent()
                self.editRowContents[id] = content
                content.state = ProfileBirthdayPickerRowContent.State(theme: presentationData.theme, strings: strings, value: birthday)
                content.onValue = { [weak self] value in
                    guard let self, let form = self.editSession?.myProfile else {
                        return
                    }
                    form.birthday = .some(value)
                    self.state?.updated(transition: .immediate)
                }
                return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: false, hasMenu: false, accessibilityLabel: strings.Settings_Birthday, custom: content)
            case let .myProfilePhone(phone):
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.recentCalls, title: strings.Settings_PhoneNumber, value: .text(phone), rowsContext: c, contents: &self.editRowContents)
            case let .myProfileUsername(username):
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.email, title: strings.Settings_Username, value: .text(username), rowsContext: c, contents: &self.editRowContents)
            case .myProfileColor:
                // Today's swatch: the name colour (a collectible's too) and the profile colour (SI:493-512).
                var colors: [PeerNameColors.Colors] = []
                if case let .user(user) = component.data?.peer {
                    let dark = presentationData.theme.overallDarkAppearance
                    if let nameColor = user.nameColor {
                        switch nameColor {
                        case let .preset(nameColor):
                            colors.append(component.context.peerNameColors.get(nameColor, dark: dark))
                        case let .collectible(collectibleColor):
                            colors.append(collectibleColor.peerNameColors(dark: dark))
                        }
                    }
                    if let profileColor = user.effectiveProfileColor.flatMap({ component.context.peerNameColors.getProfile($0, dark: dark, subject: .palette) }) {
                        colors.append(profileColor)
                    }
                }
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.yourColor, title: strings.Settings_YourColor, value: .image(generateSettingsMenuPeerColorsLabelIcon(colors: colors)), rowsContext: c, contents: &self.editRowContents)
            case let .myProfilePersonalChannel(title):
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.channels, title: strings.Settings_PersonalChannelItem, value: .text(title ?? strings.Settings_PersonalChannelEmptyValue), rowsContext: c, contents: &self.editRowContents)
            case let .myProfileChatAutomation(botTitle):
                return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: PresentationResourcesSettings.aiTools, title: strings.Settings_ChatAutomation, value: .text(botTitle ?? strings.Settings_ChatAutomationOff), rowsContext: c, contents: &self.editRowContents)
            default:
                return nil
            }
        }

        /// A broadcast's own rows in edit mode (slice 6c): today's items (`PeerInfoProfileItems.swift:1172-1461`), each with
        /// its settings icon and label; Auto-Translate a switch, locked below its boost level.
        private func channelEditRow(_ row: ProfileEditRow, rowsContext c: ProfileBotRowsContext) -> ProfileInfoCardView.Row? {
            guard let component = self.component else {
                return nil
            }
            let strings = c.strings
            let presentationData = component.presentationData
            func number(_ value: Int) -> String {
                return presentationStringsFormattedNumber(Int32(clamping: value), presentationData.dateTimeFormat.groupingSeparator)
            }
            let icon: UIImage?
            let title: String
            var value: ProfileDisclosureRowContent.Value = .none
            var titleIcon: UIImage?
            switch row {
            case let .channelType(isPublic):
                icon = PresentationResourcesSettings.channelType
                title = strings.Channel_TypeSetup_Title
                value = .text(isPublic ? strings.Channel_Setup_TypePublic : strings.Channel_Setup_TypePrivate)
            case let .channelDiscussion(label):
                icon = PresentationResourcesSettings.chatHistory
                title = strings.Channel_DiscussionGroup
                switch label {
                case .loading:
                    value = .text("...")
                case .add:
                    value = .text(strings.Channel_DiscussionGroupAdd)
                case let .username(username):
                    value = .text("@\(username)")
                case let .title(groupTitle):
                    value = .text(groupTitle)
                }
            case let .channelReactions(label):
                icon = PresentationResourcesSettings.reactions
                title = strings.PeerInfo_Reactions
                switch label {
                case .all:
                    value = .text(strings.PeerInfo_LabelAllReactions)
                case .disabled:
                    value = .text(strings.PeerInfo_ReactionsDisabled)
                case let .limited(count):
                    value = .text("\(count)")
                case .unknown:
                    value = .text("")
                }
            case let .channelAppearance(needsBoost):
                // As a group's: the name and profile colours' swatch, "+1" after the title below boost level 1.
                icon = PresentationResourcesSettings.chatAppearance
                title = strings.Channel_Info_AppearanceItem
                var colors: [PeerNameColors.Colors] = []
                if case let .channel(channel) = component.data?.peer {
                    let dark = presentationData.theme.overallDarkAppearance
                    if let nameColor = channel.nameColor.flatMap({ component.context.peerNameColors.get($0, dark: dark) }) {
                        colors.append(nameColor)
                    }
                    if let profileColor = channel.profileColor.flatMap({ component.context.peerNameColors.getProfile($0, dark: dark, subject: .palette) }) {
                        colors.append(profileColor)
                    }
                }
                value = .image(generateSettingsMenuPeerColorsLabelIcon(colors: colors))
                if needsBoost {
                    titleIcon = generateDisclosureActionBoostLevelBadgeImage(text: strings.Channel_Info_BoostLevelPlusBadge("1").string)
                }
            case let .channelAutoTranslate(isOn, isLocked):
                // Today's switch item: a tap toggles at once, or, locked, explains the boost level (decided by the row).
                let id = View.editRowId(row)
                let content = (self.editRowContents[id] as? ProfileSwitchRowContent) ?? ProfileSwitchRowContent()
                self.editRowContents[id] = content
                // On the switch's (white) thumb: today's secondary text colour, a coloured page's too.
                let lockIcon = isLocked ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Accessory Panels/TextLockIcon"), color: c.theme.list.itemSecondaryTextColor) : nil
                content.state = ProfileSwitchRowContent.State(icon: PresentationResourcesSettings.autoTranslate, title: strings.Channel_Info_AutoTranslate, isOn: isOn, titleColor: c.colors.value, frameColor: c.theme.list.itemSwitchColors.frameColor, contentColor: c.theme.list.itemSwitchColors.contentColor, accessibilityOn: strings.VoiceOver_Common_On, accessibilityOff: strings.VoiceOver_Common_Off, accessibilityHint: strings.VoiceOver_Common_SwitchHint, isLocked: isLocked, lockIcon: lockIcon)
                content.onToggle = { [weak self] value in
                    self?.controller?.actionRouter.perform(.setChannelAutoTranslate(isOn: value), source: .none)
                }
                content.onLockedTap = { [weak self] in
                    self?.controller?.actionRouter.perform(.showChannelAutoTranslateLocked, source: .none)
                }
                return ProfileInfoCardView.Row(id: id, label: "", value: NSAttributedString(), hasTap: false, hasMenu: false, accessibilityLabel: strings.Channel_Info_AutoTranslate, custom: content)
            case let .channelDirectMessages(label):
                icon = PresentationResourcesSettings.channelMessages
                title = strings.PeerInfo_AllowChannelMessages
                switch label {
                case .off:
                    value = .text(strings.PeerInfo_AllowChannelMessages_Off)
                case .free:
                    value = .text(strings.PeerInfo_AllowChannelMessages_Free)
                case .pending:
                    value = .text(" ")
                case let .stars(formatted):
                    // Today's: a Stars mark (custom emoji, 1.5 pt up), the amount with its fraction smaller.
                    let fontSize = presentationData.listsFontSize.itemListBaseFontSize
                    let labelFont = Font.regular(fontSize)
                    let smallFont = Font.regular(floor(fontSize / 17.0 * 13.0))
                    let color = c.colors.label
                    let attributed = tonAmountAttributedString(formatted, integralFont: labelFont, fractionalFont: smallFont, color: color, decimalSeparator: presentationData.dateTimeFormat.decimalSeparator).mutableCopy() as! NSMutableAttributedString
                    attributed.insert(NSAttributedString(string: "*", font: labelFont, textColor: color), at: 0)
                    if let range = attributed.string.range(of: "*") {
                        attributed.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: attributed.string))
                        attributed.addAttribute(.baselineOffset, value: 1.5, range: NSRange(range, in: attributed.string))
                    }
                    value = .attributed(attributed)
                }
            case let .channelSubscribers(count):
                icon = PresentationResourcesSettings.subscribers
                title = strings.Channel_Info_Subscribers
                value = .text(count.map(number) ?? "")
            case .channelStatistics:
                icon = PresentationResourcesSettings.stats
                title = strings.Channel_Info_Stats
            case .channelAffiliatePrograms:
                icon = PresentationResourcesSettings.affiliateProgram
                title = strings.PeerInfo_ItemAffiliatePrograms_Title
                value = .text("")
            default:
                return nil
            }
            return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: icon, title: title, value: value, titleIcon: titleIcon, rowsContext: c, contents: &self.editRowContents)
        }

        /// A group's disclosure rows in edit mode (slice 5c): today's items (`PeerInfoProfileItems.swift:1462-1884`), each
        /// with its settings icon and its label.
        private func groupEditDisclosureRow(_ row: ProfileEditRow, rowsContext c: ProfileBotRowsContext) -> ProfileInfoCardView.Row? {
            guard let component = self.component else {
                return nil
            }
            let strings = c.strings
            let presentationData = component.presentationData
            func number(_ value: Int) -> String {
                return presentationStringsFormattedNumber(Int32(clamping: value), presentationData.dateTimeFormat.groupingSeparator)
            }
            let icon: UIImage?
            let title: String
            var value: ProfileDisclosureRowContent.Value = .none
            var titleIcon: UIImage?
            switch row {
            case let .groupType(isPublic):
                icon = PresentationResourcesSettings.groupType
                title = strings.GroupInfo_GroupType
                value = .text(isPublic ? strings.Group_Setup_TypePublic : strings.Group_Setup_TypePrivate)
            case let .groupChatHistory(isVisible):
                icon = PresentationResourcesSettings.chatHistory
                title = strings.GroupInfo_GroupHistoryShort
                value = .text(isVisible ? strings.GroupInfo_GroupHistoryVisible : strings.GroupInfo_GroupHistoryHidden)
            case let .groupInviteLinks(count):
                // Today's raw count, empty at zero.
                icon = PresentationResourcesSettings.links
                title = strings.GroupInfo_InviteLinks
                value = .text(count > 0 ? "\(count)" : "")
            case let .groupLinkedChannel(linkedTitle):
                icon = PresentationResourcesSettings.channels
                title = strings.Group_LinkedChannel
                value = .text(linkedTitle)
            case let .groupReactions(label):
                icon = PresentationResourcesSettings.reactions
                title = strings.PeerInfo_Reactions
                switch label {
                case .all:
                    value = .text(strings.PeerInfo_LabelAllReactions)
                case .disabled:
                    value = .text(strings.PeerInfo_ReactionsDisabled)
                case let .limited(count):
                    value = .text("\(count)")
                case .unknown:
                    value = .text("")
                }
            case let .groupWelcomeMessages(text):
                icon = PresentationResourcesSettings.welcome
                title = strings.GroupInfo_WelcomeMessages
                value = .text(text ?? strings.WelcomeMessages_Off)
            case let .groupAppearance(needsBoost):
                // Today's: the name and profile colours' swatch, "+1" after the title below boost level 1.
                icon = PresentationResourcesSettings.chatAppearance
                title = strings.Channel_Info_AppearanceItem
                var colors: [PeerNameColors.Colors] = []
                if case let .channel(channel) = component.data?.peer {
                    let dark = presentationData.theme.overallDarkAppearance
                    if let nameColor = channel.nameColor.flatMap({ component.context.peerNameColors.get($0, dark: dark) }) {
                        colors.append(nameColor)
                    }
                    if let profileColor = channel.profileColor.flatMap({ component.context.peerNameColors.getProfile($0, dark: dark, subject: .palette) }) {
                        colors.append(profileColor)
                    }
                }
                value = .image(generateSettingsMenuPeerColorsLabelIcon(colors: colors))
                if needsBoost {
                    titleIcon = generateDisclosureActionBoostLevelBadgeImage(text: strings.Channel_Info_BoostLevelPlusBadge("1").string)
                }
            case let .groupTopics(isEnabled, _):
                icon = PresentationResourcesSettings.topics
                title = strings.PeerInfo_OptionTopics
                value = .text(isEnabled ? strings.PeerInfo_OptionTopics_Enabled : strings.PeerInfo_OptionTopics_Disabled)
            case let .groupMembers(count):
                icon = PresentationResourcesSettings.subscribers
                title = strings.Group_Info_Members
                value = .text(count.map(number) ?? "")
            case let .groupPermissions(active, total):
                icon = PresentationResourcesSettings.permissions
                title = strings.GroupInfo_Permissions
                value = .text(active.map { "\($0)/\(total)" } ?? "")
            case let .groupAdmins(count):
                icon = PresentationResourcesSettings.admins
                title = strings.GroupInfo_Administrators
                value = .text(count.map(number) ?? "")
            case let .groupMemberRequests(count):
                icon = PresentationResourcesSettings.groupRequests
                title = strings.GroupInfo_MemberRequests
                value = .roundBadge(number(count), presentationData.theme.list.itemAccentColor)
            case let .groupRemovedUsers(count):
                icon = PresentationResourcesSettings.block
                title = strings.GroupInfo_Permissions_Removed
                value = .text(count.flatMap { $0 > 0 ? number($0) : "" } ?? "")
            case .groupRecentActions:
                icon = PresentationResourcesSettings.recentActions
                title = strings.Group_Info_AdminLog
            default:
                return nil
            }
            return ProfileScreenComponent.disclosureRow(id: View.editRowId(row), icon: icon, title: title, value: value, titleIcon: titleIcon, rowsContext: c, contents: &self.editRowContents)
        }

        /// Today's `crossDissolveContentExceptNavigationBar`: every view of the page cross-dissolves into the state just
        /// laid out (the bar is not the page's, and animates its own keys).
        /// Edit mode's switch: the page cross-dissolves, all but its glass hosts (the buttons' row, the tabs). Glass inside a
        /// cross-dissolve draws light, untinted, for the dissolve's whole duration (every circle at once, measured on K2 on
        /// 2026-11-13; outside the dissolve the same switch has no flash), so they fade with their opacity
        /// (`fadeGlassHosts`) as the rest dissolves.
        private func crossDissolveContent(before: EditSwitchState) {
            let duration = View.editSwitchDuration
            let glassHosts = self.editGlassHosts
            func dissolve(_ view: UIView) {
                UIView.transition(with: view, duration: duration, options: [.transitionCrossDissolve], animations: {
                }, completion: nil)
            }
            for subview in self.subviews where subview !== self.pageScroller {
                dissolve(subview)
            }
            for subview in self.pageScroller.contentView.subviews where subview !== self.pageContentView {
                dissolve(subview)
            }
            // The page's content one view at a time, as dissolving it whole would take the glass in. A view still shown
            // dissolves; one the switch hid or removed leaves through its snapshot from before (a dissolve of a view
            // already hidden shows nothing; none of these hold glass); one the switch added or showed fades in.
            for subview in self.pageContentView.subviews where !glassHosts.contains(where: { $0 === subview }) && subview !== self.pocketView {
                let isShown = !subview.isHidden && subview.alpha > 0.0
                let wasShown = before.shownPageChildren.contains(where: { $0.view === subview })
                if isShown && wasShown {
                    dissolve(subview)
                } else if isShown {
                    subview.layer.animateAlpha(from: 0.0, to: subview.alpha, duration: duration)
                }
            }
            for (view, snapshot) in before.shownPageChildren {
                let isShown = view.superview === self.pageContentView && !view.isHidden && view.alpha > 0.0
                if isShown {
                    continue
                }
                self.pageContentView.insertSubview(snapshot, belowSubview: self.pocketView)
                snapshot.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false, completion: { [weak snapshot] _ in
                    snapshot?.removeFromSuperview()
                })
            }
            self.fadeGlassHosts(shownBefore: before.shownGlassHosts)
        }

        /// The page before edit mode's switch, for its cross-dissolve.
        private struct EditSwitchState {
            var shownGlassHosts: [UIView]
            /// The content's views shown before (not the glass hosts), each with its snapshot where it is.
            var shownPageChildren: [(view: UIView, snapshot: UIView)]
        }

        /// Taken before the switch's layout.
        private func editSwitchState() -> EditSwitchState {
            let glassHosts = self.editGlassHosts
            var children: [(view: UIView, snapshot: UIView)] = []
            for view in self.pageContentView.subviews where !view.isHidden && view.alpha > 0.0 && !glassHosts.contains(where: { $0 === view }) && view !== self.pocketView {
                if let snapshot = view.snapshotView(afterScreenUpdates: false) {
                    snapshot.frame = view.frame
                    snapshot.isUserInteractionEnabled = false
                    children.append((view, snapshot))
                }
            }
            return EditSwitchState(shownGlassHosts: self.shownGlassHosts(), shownPageChildren: children)
        }

        static let editSwitchDuration: Double = 0.3

        /// The switch puts the page at the top: from a scrolled page the content slides there as it dissolves (each view
        /// dissolves where it is, so a jump of the scroll would move their old images at once).
        private func animateEditSwitchScroll(from previousOffset: CGFloat, pocketAlpha previousPocketAlpha: CGFloat) {
            let duration = View.editSwitchDuration
            let delta = previousOffset - self.pageScroller.offset
            if abs(delta) > 0.5 {
                self.pageScroller.contentView.layer.animate(from: NSValue(cgPoint: CGPoint(x: 0.0, y: delta)), to: NSValue(cgPoint: CGPoint()), keyPath: "bounds.origin", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
                self.pocketView.layer.animate(from: NSValue(cgPoint: CGPoint(x: 0.0, y: delta)), to: NSValue(cgPoint: CGPoint()), keyPath: "position", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
            }
            if abs(previousPocketAlpha - self.pocketView.alpha) > 0.001 {
                self.pocketView.layer.animate(from: NSNumber(value: Float(previousPocketAlpha - self.pocketView.alpha)), to: NSNumber(value: Float(0.0)), keyPath: "opacity", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: duration, additive: true)
            }
        }

        /// The page's views that hold glass and that edit mode hides or shows: the buttons' row and the tabs (the pane
        /// container's view, its strip).
        private var editGlassHosts: [UIView] {
            var views: [UIView] = [self.buttonsView, self.paneHostNode.view]
            if let island = self.musicIslandView {
                views.append(island)
            }
            if let balancePill = self.balancePillView {
                views.append(balancePill)
            }
            if let paneContainer = self.paneContainer {
                views.append(paneContainer.view)
                views.append(paneContainer.headerContainer)
            }
            return views
        }

        /// The glass hosts showing now (not hidden, not transparent), before a switch hides or shows them.
        private func shownGlassHosts() -> [UIView] {
            return self.editGlassHosts.filter { !$0.isHidden && $0.alpha > 0.0 }
        }

        /// Glass hosts fading out of edit mode's switch: the layouts during the fade keep them shown.
        private var fadingOutGlassHosts: [UIView] = []

        private func isFadingOut(_ view: UIView) -> Bool {
            return self.fadingOutGlassHosts.contains(where: { $0 === view })
        }

        /// After the switch's layout: a host the layout hid shows on through a fade out, then hides again; one it showed
        /// fades in. Only opacity animates, so the glass keeps its backdrop.
        private func fadeGlassHosts(shownBefore: [UIView]) {
            let duration = View.editSwitchDuration
            // A switch back while a host still fades out: it comes back from where its fade got to.
            for view in self.fadingOutGlassHosts where !self.isEditing {
                let opacity = view.layer.presentation()?.opacity ?? 1.0
                view.layer.removeAnimation(forKey: "opacity")
                view.isUserInteractionEnabled = true
                view.accessibilityElementsHidden = false
                if !view.isHidden {
                    view.layer.animateAlpha(from: CGFloat(opacity), to: view.alpha, duration: duration)
                }
            }
            if !self.isEditing {
                self.fadingOutGlassHosts.removeAll()
            }
            for view in self.editGlassHosts where view !== self.paneHostNode.view {
                let wasShown = shownBefore.contains(where: { $0 === view })
                let isShown = !view.isHidden && view.alpha > 0.0
                if wasShown && view.isHidden {
                    view.isHidden = false
                    // Leaving: no touches, nothing for VoiceOver (the strip sits above edit mode's cards).
                    view.isUserInteractionEnabled = false
                    view.accessibilityElementsHidden = true
                    self.fadingOutGlassHosts.append(view)
                    let from = CGFloat(view.layer.presentation()?.opacity ?? 1.0)
                    view.layer.animateAlpha(from: from, to: 0.0, duration: duration, removeOnCompletion: false, completion: { [weak self, weak view] _ in
                        guard let self, let view else {
                            return
                        }
                        guard self.fadingOutGlassHosts.contains(where: { $0 === view }) else {
                            // A switch back took it over.
                            return
                        }
                        self.fadingOutGlassHosts.removeAll(where: { $0 === view })
                        view.layer.removeAnimation(forKey: "opacity")
                        view.isUserInteractionEnabled = true
                        view.accessibilityElementsHidden = false
                        // A switch back during the fade showed it again: it stays.
                        if self.isEditing {
                            view.isHidden = true
                        }
                    })
                } else if !wasShown && isShown {
                    view.layer.animateAlpha(from: 0.0, to: view.alpha, duration: duration)
                }
            }
        }

        /// The menu over today's gallery preview (`AvatarGalleryController`, loaded synchronously), from the avatar.
        private func openAvatarMenu(sourceView: UIView, gesture: ContextGesture?) {
            let entries = self.avatarMenuEntries()
            guard let controller = self.controller, let component = self.component, let peer = component.data?.peer, !entries.isEmpty else {
                gesture?.cancel()
                return
            }
            let gallery = AvatarGalleryController(context: component.context, peer: peer, remoteEntries: nil, replaceRootController: { _, _ in
            }, synchronousLoad: true)
            gallery.setHintWillBePresentedInPreviewingContext(true)
            controller.menuPresenter.present(.single(entries), tip: nil, anchor: .preview(controller: gallery, sourceView: sourceView, sourceRect: nil, passthroughTouches: false), gesture: gesture, overlay: .controller, passthroughTouchEvent: nil, dismissed: {
            })
        }

        private func openGallery(fromExpandedPhoto: Bool) {
            guard let peer = self.component?.data?.peer else {
                return
            }
            self.avatarActions?.openGallery(peer: peer, list: self.photoView.listContainer, fromExpandedPhoto: fromExpandedPhoto, isPhotoExpanded: { [weak self] in
                return self?.isPhotoExpanded ?? false
            })
        }

        /// The expanded photo's story-set indicator's input (today's `storyParams`): the first three stories, the count,
        /// whether any is unseen; nil without stories.
        private func photoStoryParams(peer: EnginePeer?) -> (peer: EnginePeer, items: [EngineStoryItem], count: Int, hasUnseen: Bool, hasUnseenPrivate: Bool)? {
            guard let peer, let state = self.storyListState, !state.items.isEmpty else {
                return nil
            }
            let items = state.items.prefix(3).compactMap { item -> EngineStoryItem? in
                switch item {
                case let .item(item):
                    return item
                case .placeholder:
                    return nil
                }
            }
            return (peer, items, state.items.count, state.hasUnseen, state.hasUnseenCloseFriends)
        }

        /// The peer's story list, once per screen, from the screen's initial data (users and channels, the peers today's
        /// subscribes for): its first state sets the ring for the first layout, and each later state sets the ring and
        /// relays out the page.
        private func subscribeToStoriesIfNeeded(component: ProfileScreenComponent) {
            guard self.storyListContext == nil, let storyListContext = component.storyListContext else {
                return
            }
            self.storyListContext = storyListContext
            let isSelf = component.peerId == component.context.account.peerId
            if let storyState = component.storyState {
                self.applyStoryState(storyState, isSelf: isSelf)
            }
            self.storyListDisposable = (storyListContext.state
            |> deliverOnMainQueue).startStrict(next: { [weak self] state in
                guard let self, state !== self.storyListState else {
                    return
                }
                self.applyStoryState(state, isSelf: isSelf)
                // A given list replays its latest state at once, inside this layout, which reads it: a second update from
                // inside the first would trap.
                if self.layoutGate.shouldRelayOutNow() {
                    self.state?.updated(transition: .immediate)
                }
            })
        }

        /// The late Posts pin's step (`profileLatePostsPinStep`) on news of the open tab. A pin is `pinsToInitialPane`, which
        /// the next layout applies (this one, when called from inside it). Returns whether it pinned.
        private func stepLatePostsPin(reportedByTheTabs: Bool) -> Bool {
            guard self.awaitsLatePostsPin, let paneContainer = self.paneContainer else {
                return false
            }
            let currentPaneKey = paneContainer.currentPaneKey
            let step = profileLatePostsPinStep(previousPaneKey: self.latePostsPinPaneKey, currentPaneKey: currentPaneKey, reportedByTheTabs: reportedByTheTabs)
            self.latePostsPinPaneKey = currentPaneKey
            switch step {
            case .keepWaiting:
                return false
            case .stopWaiting:
                self.awaitsLatePostsPin = false
                return false
            case .pin:
                self.awaitsLatePostsPin = false
                self.pinsToInitialPane = true
                return true
            }
        }

        private func applyStoryState(_ state: PeerExpiringStoryListContext.State, isSelf: Bool) {
            self.storyListState = state
            // A topic's icon has no story ring (slice 5d).
            if self.controller?.actionEnvironment.thread != nil {
                self.storyRing = nil
                return
            }
            self.storyRing = profileStoryRing(itemIds: state.items.map(\.id), maxReadId: state.maxReadId, hasUnseenCloseFriends: state.hasUnseenCloseFriends, hasLiveItems: state.hasLiveItems, isSelf: isSelf)
        }

        /// Everything below the name moves by `shift` (the expanded photo's, slice 2b): the content host's bounds origin.
        private func applyContentShift(_ shift: CGFloat, writer: ProfileMotionWriter = ProfileMotionWriter(.apply)) {
            let minY = -shift
            if writer.isApplying {
                if self.pageContentView.bounds.minY != minY {
                    self.pageContentView.bounds.origin.y = minY
                }
            } else {
                writer.boundsOriginY(self.pageContentView, minY)
            }
        }

        // MARK: - The pull (slice 2b), on the page's engine (render-server motion, plan 2)

        /// Where the pull may run, and where a release snaps: not while the expansion has the header, nor in edit mode,
        /// nor while a search or a tab's navigation content owns the screen.
        private var isPullAllowed: Bool {
            return !self.isLentToExpansion && !self.isEditing && self.headerView.restGeometry != nil && !(self.controller?.search.isActive ?? false) && !self.isShowingPaneNavigationContent
        }

        /// The pull as the engine's drag mapping: the live pull's offset for a proposed offset, and its inverse (a drag
        /// that begins on a stretch or an end overscroll starts from it).
        private func pullDragMapping() -> ScrollDragMapping {
            return ScrollDragMapping(map: { [weak self] raw in
                guard let self, let pull = self.pull else {
                    return raw
                }
                return pull.offset(forRaw: raw, isExpanded: self.isPhotoExpanded)
            }, inverse: { [weak self] offset in
                guard let self, let pull = self.pull else {
                    return offset
                }
                return pull.raw(forOffset: offset)
            })
        }

        /// Without the pull the page scrolls as the `UIScrollView` with `bounces = false` did: clamped to its edges.
        private func clampedDragMapping() -> ScrollDragMapping {
            return ScrollDragMapping(map: { [weak self] raw in
                guard let self else {
                    return raw
                }
                return min(max(raw, 0.0), self.pageScroller.maxOffset)
            }, inverse: { offset in
                return offset
            })
        }

        /// A sideways drag that starts on the expanded photo pages through the photos; the page's pan does not begin.
        private func beginsPhotoPan(_ pan: UIPanGestureRecognizer) -> Bool {
            guard self.isPhotoExpanded, !self.photoView.isHidden, self.photoView.width > 0.0 else {
                return false
            }
            let location = pan.location(in: self.photoView)
            guard CGRect(origin: CGPoint(), size: CGSize(width: self.photoView.width, height: self.photoView.width)).contains(location) else {
                return false
            }
            return profilePhotoGesture(velocity: pan.velocity(in: self), isPhotoShown: true) == .pager
        }

        /// Today's: a page drag cancels the long presses under it (the tabs' previews too), and the pull begins.
        private func pageWillBeginDragging() {
            if self.headerBake.isBaked {
                // A finger owns the page from here: the header applies per drag frame.
                self.endHeaderBake()
            }
            func cancelContextGestures(view: UIView) {
                if let gestureRecognizers = view.gestureRecognizers {
                    for gesture in gestureRecognizers {
                        if let gesture = gesture as? ContextGesture {
                            gesture.cancel()
                        }
                    }
                }
                for subview in view.subviews {
                    cancelContextGestures(view: subview)
                }
            }
            cancelContextGestures(view: self.pageScroller)
            self.paneContainer?.currentPane?.node.cancelPreviewGestures()
            self.didDragSinceTouchDown = true
            self.handsOffAtMotionEnd = false
            self.awaitsLatePostsPin = false
            if self.isPullAllowed {
                let offset = self.pageScroller.offset
                // A pull may start on a stretch or an end overscroll still returning: it starts from where the page is. A
                // page with tabs ends at their pin and does not rubber-band there (today's profile turns its bounce off).
                let startOffset = self.isPhotoExpanded ? min(offset, 0.0) : offset
                self.pullHapticPrepared = false
                self.pull = ProfilePull(startOffset: startOffset, maxOffset: self.pageScroller.maxOffset, rubberBandsAtEnd: self.pinnedOffset() == nil)
                self.lastPullRaw = self.pull?.raw(forOffset: startOffset) ?? startOffset
                self.pageScroller.dragMapping = self.pullDragMapping()
            } else {
                self.pull = nil
                self.pageScroller.dragMapping = self.clampedDragMapping()
            }
        }

        /// One drag frame of the pull: its toggles, from the proposed offset the engine mapped.
        private func pullDragged() {
            guard var pull = self.pull, let raw = self.pageScroller.proposedDragOffset else {
                return
            }
            self.lastPullRaw = raw
            let step = pull.move(raw: raw, isExpanded: self.isPhotoExpanded)
            self.pull = pull
            if !self.pullHapticPrepared && step.offset <= 0.5 {
                // The impacts land with the toggle, not a beat after it (F §4.4): prepared once the drag reaches the top,
                // where a toggle can come.
                self.pullHapticPrepared = true
                self.preparedHaptic(expand: !self.isPhotoExpanded).prepare()
            }
            self.applyPhotoToggle(step.toggle)
        }

        private func applyPhotoToggle(_ toggle: ProfilePhotoToggle?) {
            switch toggle {
            case .expand:
                self.expandPhoto()
            case .collapse:
                self.collapsePhoto()
            case .none:
                break
            }
        }

        /// The release (`profilePageRelease`, decided on the photo's state before the pull's last toggle, as today's
        /// `scrollViewWillEndDragging` ran before the pan's end): the pull's fling may toggle the photo, a stretch or
        /// an end overscroll returns from rest on `smooth(0.42)`, a settle springs from the release on `smooth(0.45)`,
        /// a snap above the hidden stop decelerates onto its target keeping the release velocity.
        private func pageRelease(_ state: ScrollReleaseState) -> ScrollRelease {
            let wasPulling = self.pull != nil
            let release = profilePageRelease(offset: state.offset, velocity: state.velocity, projectedRest: state.projectedRest, maxOffset: self.pageScroller.maxOffset, isHeld: wasPulling, isPhotoExpanded: self.isPhotoExpanded, snaps: self.isPullAllowed, collapsedScroll: self.collapsedScroll, hiddenScroll: self.hiddenScroll, pinnedOffset: self.pinnedOffset(), scrollsPastEnd: self.paneScrollLink?.sharesDrag == true)
            if var pull = self.pull {
                let end = pull.end(raw: self.lastPullRaw, dragVelocity: state.dragVelocity, offset: state.offset, isExpanded: self.isPhotoExpanded)
                self.pull = nil
                self.applyPhotoToggle(end.toggle)
            }
            self.pull = nil
            switch release {
            case .free:
                self.handsOffAtMotionEnd = true
                return .automatic
            case .stop:
                return .stop
            case .returnToTop:
                return .motion(.spring(target: 0.0, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
            case let .returnToEnd(maxOffset):
                return .motion(.spring(target: maxOffset, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
            case let .settle(target):
                return .motion(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0.0), velocity: state.velocity))
            case let .decelerate(target):
                self.handsOffAtMotionEnd = true
                return .motion(.decelerationTo(target: target, velocity: state.velocity, fallback: ScrollSpring(duration: 0.45, bounce: 0.0)))
            }
        }

        private func pageDidEndDragging() {
            // A release that launches no flight (a slow lift) while the photo's spring runs: bake it from here.
            if self.pageFlight == nil, self.motion.isRunning(.expand) {
                self.photoMotionChanged()
            }
        }

        private func pageTouchDown() {
            self.didDragSinceTouchDown = false
        }

        /// A touch that stopped the page's motion lifted without a drag: the page settles again from where it stands, so
        /// it never rests half-collapsed (today's `resumeCaughtSettle`).
        private func pageTouchUp() {
            guard !self.didDragSinceTouchDown, self.pull == nil, !self.pageScroller.isDragging, !self.pageScroller.isMoving, self.isPullAllowed, self.snapshot?.isMediaOnly != true else {
                return
            }
            let offset = self.pageScroller.offset
            if case let .settle(target) = profileScrollSnap(offset: offset, velocity: 0.0, proposedTarget: offset, collapsedScroll: self.collapsedScroll, hiddenScroll: self.hiddenScroll, pinnedOffset: self.pinnedOffset(), maxOffset: self.pageScroller.maxOffset), abs(target - offset) > 0.5 {
                self.pageScroller.play(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0.0), velocity: 0.0))
            }
        }

        // MARK: - The expanded photo (slice 2b)

        private var expandHaptic: UIImpactFeedbackGenerator?
        private var collapseHaptic: UIImpactFeedbackGenerator?

        private func preparedHaptic(expand: Bool) -> UIImpactFeedbackGenerator {
            if expand {
                let haptic = self.expandHaptic ?? UIImpactFeedbackGenerator(style: .rigid)
                self.expandHaptic = haptic
                return haptic
            } else {
                let haptic = self.collapseHaptic ?? UIImpactFeedbackGenerator(style: .soft)
                self.collapseHaptic = haptic
                return haptic
            }
        }

        /// The peer has a photo to expand into.
        private var hasPhoto: Bool {
            // A topic shows its icon: no photo to expand (today's `chatLocation.threadId == nil` test, slice 5d).
            return self.component?.data?.peer?.smallProfileImage != nil && self.controller?.actionEnvironment.thread == nil
        }

        /// Whether the expanded photo fits this layout (portrait, room below the buttons' labels).
        private var photoFits: Bool {
            guard let input = self.headerView.restGeometry else {
                return false
            }
            return profilePhotoExpansionFits(containerSize: self.bounds.size, bandWidth: input.bandWidth)
        }

        /// The photo opens (F §3.5): `spring(0.38, 0.3)` from wherever the expansion is, with a rigid tap (F §4.4).
        func expandPhoto() {
            // Never from a scrolled page: the photo would open over a page left scrolled under it (final review I1).
            guard !self.isPhotoExpanded, self.hasPhoto, self.photoFits, self.pageScroller.offset <= 0.5, !self.isLentToExpansion, !(self.controller?.search.isActive ?? false), self.snapshot?.isMediaOnly != true else {
                return
            }
            self.isPhotoExpanded = true
            self.photoView.collapsesFromLaterPage = false
            if self.motion.value(.expand) <= 0.0005 {
                self.photoView.listContainer?.selectFirstItem()
            }
            self.motion.animate(.expand, to: 1.0, .spring(0.38, bounce: 0.3))
            self.photoMotionChanged()
            self.preparedHaptic(expand: true).impactOccurred(intensity: 0.9)
            self.preparedHaptic(expand: false).prepare()
            self.photoView.listContainer?.view.isUserInteractionEnabled = true
            self.state?.updated(transition: .immediate)
        }

        /// The photo closes (F §3.5): `spring(0.42, 0.3)` with a soft tap, or at once where today's closes at once (a tab
        /// change, a pin, a layout it no longer fits, search). `relayout` false from inside the page's own update.
        /// `pass` false from inside the page's layout, which ends with its own pass over the new geometry.
        func collapsePhoto(animated: Bool = true, relayout: Bool = true, pass: Bool = true) {
            // At once also finishes an animated collapse still running (search, rotation, a tab change mid-collapse).
            guard self.isPhotoExpanded || (!animated && abs(self.motion.value(.expand)) > 0.0005) else {
                return
            }
            self.isPhotoExpanded = false
            // The collapsing photo neither pages nor takes taps.
            self.photoView.listContainer?.view.isUserInteractionEnabled = false
            if animated {
                // From a later page the round avatar fades in over it, so the circle lands on the avatar.
                self.photoView.collapsesFromLaterPage = (self.photoView.listContainer?.currentIndex ?? 0) != 0
                self.motion.animate(.expand, to: 0.0, .spring(0.42, bounce: 0.3), completion: { [weak self] in
                    self?.photoCollapsed()
                })
                self.photoMotionChanged()
                self.preparedHaptic(expand: false).impactOccurred(intensity: 0.6)
            } else {
                self.motion.set(.expand, 0.0)
                self.photoMotionChanged()
                self.photoCollapsed()
                if pass {
                    self.applyHeaderMotion()
                }
            }
            if relayout {
                self.state?.updated(transition: .immediate)
            }
        }

        /// The look over the photo switched (Decision 8): the bar's glass in 0.2 s, the status bar, the level.
        private func overPhotoChanged() {
            (self.controller)?.updateAppearance(glass: self.barGlass, animated: true)
            self.updateStatusBarStyle()
            // The level's colours cross-fade with the bar's glass; the header's moved views stay where the pass put them
            // (they animate only at rest, `profileHeaderIsAtRest`).
            self.state?.updated(transition: .easeInOut(duration: 0.2))
        }

        private func photoCollapsed() {
            self.photoView.collapsesFromLaterPage = false
            self.photoView.listContainer?.selectFirstItem()
        }

        // MARK: - The header buttons

        /// A tap performs the button's action or opens its menu; a long press (More, Voice Chat, Mute while unmuted) opens
        /// the menu with its gesture (report I §1, §2; slice 5b).
        private func buttonPressed(_ kind: ProfileButtonKind, view: UIView, gesture: ContextGesture?) {
            guard let controller = self.controller, let snapshot = self.snapshot else {
                gesture?.cancel()
                return
            }
            let source: ProfileActionSource = .button(kind, view, gesture)
            let action: ProfileAction?
            switch kind {
            case .message:
                // A channel's Message opens its direct messages (today's, N §2).
                action = snapshot.channel != nil ? .openDirectMessages : .openChat
            case .call:
                action = .call(isVideo: false)
            case .videoCall:
                action = .call(isVideo: true)
            case .search:
                action = .searchInChat
            case .mute:
                switch profileMuteButton(snapshot.notification) {
                case let .perform(muteAction):
                    action = muteAction
                case let .menu(entries):
                    self.presentButtonMenu(entries, kind: kind, view: view, gesture: gesture, controller: controller)
                    return
                }
            case .more:
                if let channel = snapshot.channel {
                    // A channel's More menu (slice 6b).
                    if let menu = channel.menu {
                        self.presentButtonMenu(profileGroupMoreMenu(menu), kind: kind, view: view, gesture: gesture, controller: controller)
                    } else {
                        gesture?.cancel()
                    }
                    return
                }
                if let group = snapshot.group {
                    // A group's More menu (slice 5b).
                    if let menu = group.menu {
                        self.presentButtonMenu(profileGroupMoreMenu(menu), kind: kind, view: view, gesture: gesture, controller: controller)
                        return
                    }
                    action = nil
                } else {
                    self.presentButtonMenu(profileUserMoreMenu(snapshot.moreMenu), kind: kind, view: view, gesture: gesture, controller: controller)
                    return
                }
            case .stop:
                action = .stopBot
            case .leave:
                action = .leaveGroup
            case .voiceChat, .liveStream:
                // Its menu takes the long press's gesture alive (a slide onto an item works, as today's); the handler
                // cancels it on every path that shows none (slice 5b review). A broadcast's is its Live Stream (6b).
                controller.actionRouter.perform(.groupVoiceChat, source: source)
                return
            case .addContact:
                // A channel's (slice 6): a user's or a group's header has none.
                action = nil
            case .discussion:
                // A channel's linked group (slice 6b).
                action = .openDiscussion
            }
            gesture?.cancel()
            if let action {
                controller.actionRouter.perform(action, source: source)
            }
        }

        /// Post Story in the bar (today's `channelCanPostStories`, slice 5b): the account may post the group's stories, and
        /// Premium is not required or it has it.
        var canPostStories: Bool {
            // My Profile's (slice 7b, today's NB:95-100): the handler checks the availability and shows the limits.
            if self.snapshot?.isMyProfile == true {
                return true
            }
            guard let data = self.component?.data, !data.isPremiumRequiredForStoryPosting || data.accountIsPremium, case let .channel(channel) = data.peer else {
                return false
            }
            return channel.hasPermission(.postStories)
        }

        /// The story camera returns into the avatar unless the photo is expanded (today's `storyCameraTransitionOut`).
        func avatarViewForStoryCamera() -> UIView? {
            return self.isPhotoExpanded ? nil : self.headerView.avatarContainer
        }

        /// A handler's own menu from a header button (the voice chat's): the other buttons dim until it closes.
        func setHeaderButtonHighlighted(_ kind: ProfileButtonKind?) {
            self.buttonsView.setHighlighted(kind)
        }

        /// The other buttons dim while the menu is open, as today's header does.
        private func presentButtonMenu(_ entries: [ProfileMenuEntry], kind: ProfileButtonKind, view: UIView, gesture: ContextGesture?, controller: ProfileScreen) {
            self.buttonsView.setHighlighted(kind)
            controller.menuPresenter.present(entries, anchor: .button(view), gesture: gesture, dismissed: { [weak self] in
                self?.buttonsView.setHighlighted(nil)
            })
        }

        /// A menu closing into a page's view (an action button, the music pill) is drawn in that view's glass, at its
        /// place in the page: the cards and islands after the buttons covered the collapsing menu (the user's report,
        /// 2026-11-19). Its branch of the page is drawn above them until the morph completes; nothing overlaps it
        /// otherwise, and a touch still finds the page's views in their order.
        func liftForClosingMorph(destination: UIView) -> (() -> Void)? {
            var branch = destination
            while let superview = branch.superview, superview !== self.pageContentView {
                branch = superview
            }
            guard branch.superview === self.pageContentView else {
                return nil
            }
            let id = ObjectIdentifier(branch)
            var lift = self.morphLifts[id] ?? (count: 0, zPosition: branch.layer.zPosition)
            if lift.count == 0 {
                branch.layer.zPosition = (self.pageContentView.subviews.map { $0.layer.zPosition }.max() ?? 0.0) + 1.0
            }
            lift.count += 1
            self.morphLifts[id] = lift
            return { [weak self, weak branch] in
                guard let self, var lift = self.morphLifts[id] else {
                    return
                }
                lift.count -= 1
                if lift.count > 0, branch != nil {
                    self.morphLifts[id] = lift
                } else {
                    self.morphLifts[id] = nil
                    branch?.layer.zPosition = lift.zPosition
                }
            }
        }

        // MARK: - The header

        /// A collectible status opens its gift; any other emoji status, or the Premium star, the Premium intro. Decided from
        /// the status the header shows, so a suspicious peer's hidden status is never revealed (`profileBadgeTap`).
        private func badgeTapped(_ badgeView: UIView) {
            guard let controller = self.controller, let component = self.component else {
                return
            }
            var uniqueGiftSlug: String?
            // The status the header shows: a Saved sub-chat's saved peer's (slice 7a).
            if let emojiStatus = (component.data?.savedMessagesPeer ?? component.data?.peer)?.emojiStatus, case let .starGift(_, _, _, slug, _, _, _, _, _) = emojiStatus.content {
                uniqueGiftSlug = slug
            }
            switch profileBadgeTap(shownEmojiStatusFileId: self.snapshot?.emojiStatusFileId, uniqueGiftSlug: uniqueGiftSlug) {
            case let .uniqueGift(slug):
                controller.actionRouter.perform(.openUniqueGift(slug: slug), source: .row("badge", badgeView))
            case let .premiumIntro(emojiStatusFileId):
                controller.actionRouter.perform(.openPremiumIntro(emojiStatusFileId: emojiStatusFileId, overPhoto: self.isOverPhoto), source: .row("badge", badgeView))
            }
        }

        // MARK: - The rows

        /// The bar's height for its controller (`ViewController.navigationLayout`'s condition): the fallback row and the
        /// search field both place themselves by it.
        private func profileBarHeight(controller: ViewController?) -> CGFloat {
            return ProfileModel.profileBarHeight(presentedInGlassModal: controller.map { $0._presentedInModal && $0._hasGlassStyle } ?? false)
        }

        /// After 0.3 s, or once the chat's expansion has given the header back; the overlay leaves after 4 s (today's
        /// stays on the page when the birthday has no year).
        private func playBirthdayConfetti(context: AccountContext, birthday: TelegramBirthday, attempt: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: { [weak self] in
                guard let self, self.window != nil else {
                    return
                }
                if self.isLentToExpansion {
                    if attempt < 10 {
                        self.playBirthdayConfetti(context: context, birthday: birthday, attempt: attempt + 1)
                    }
                    return
                }
                let sourceRect = self.infoCardView.rowView(id: "birthday").map { $0.convert($0.bounds, to: self) }
                let overlay = PeerInfoBirthdayOverlay(context: context)
                overlay.frame = CGRect(origin: CGPoint(), size: self.bounds.size)
                overlay.setup(size: self.bounds.size, birthday: birthday, sourceRect: sourceRect)
                self.addSubview(overlay.view)
                DispatchQueue.main.asyncAfter(deadline: .now() + 4.0, execute: { [weak overlay] in
                    overlay?.view.removeFromSuperview()
                })
            })
        }

        /// A tap performs the row's action, or opens its menu (a regular phone number), as `profileRowInteraction` says.
        /// The bot's about's button: Open App, or the agent's connect screen.
        private func aboutButtonTapped() {
            guard let button = self.aboutButton else {
                return
            }
            self.controller?.actionRouter.perform(profileAboutButtonAction(button), source: .none)
        }

        /// A collapsed row's "more" (the bio, the note): expanded for good.
        private func rowExpanded(_ id: String) {
            guard !self.expandedRowIds.contains(id) else {
                return
            }
            self.expandedRowIds.insert(id)
            // Today's: the page relayouts with the row (`requestUpdateLayout(true)`, 0.35 s slide).
            self.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.35, curve: .slide)))
        }

        private func infoRowTapped(_ id: String, view: UIView) {
            guard let controller = self.controller, let interaction = self.infoInteractions[id] else {
                return
            }
            switch interaction.tap {
            case .none:
                break
            case let .perform(action):
                controller.actionRouter.perform(action, source: .row(id, view))
            case .menu:
                if let extracted = view as? ContextExtractedContentContainingView {
                    self.openRowMenu(id, extracted: extracted, gesture: nil)
                }
            case .expand:
                // Business hours: open and closed both ways, with today's relayout (0.35 s slide).
                if self.expandedRowIds.contains(id) {
                    self.expandedRowIds.remove(id)
                } else {
                    self.expandedRowIds.insert(id)
                }
                self.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.35, curve: .slide)))
            }
        }

        /// A link in a row: an "also" username opens that username's collectible; any other link goes where a link in a
        /// message would (today's `performBioLinkAction`, tap and long tap alike; a long tap's menu grows out of the link,
        /// as today's passes its highlight and first rect).
        private func rowLinkActivated(_ id: String, action: TextLinkItemActionType, item: TextLinkItem, isExtra: Bool, sourceView: UIView?, sourceRect: CGRect?) {
            guard let controller = self.controller, let component = self.component else {
                return
            }
            if isExtra, case let .mention(mention) = item {
                var isLongTap = false
                if case .longTap = action {
                    isLongTap = true
                }
                if let rowAction = profileAdditionalUsernameAction(mention: mention, isLongTap: isLongTap) {
                    controller.actionRouter.perform(rowAction, source: .row(id, self.infoCardView))
                }
                return
            }
            component.context.sharedContext.handleTextLinkAction(context: component.context, peerId: component.data?.peer?.id, navigateDisposable: controller.actionEnvironment.resolveUrlDisposable, controller: controller, action: action, itemLink: item, sourceView: sourceView, sourceRect: sourceRect)
        }

        private func openRowMenu(_ id: String, extracted: ContextExtractedContentContainingView, gesture: ContextGesture?) {
            guard let controller = self.controller, let interaction = self.infoInteractions[id], !interaction.menu.isEmpty else {
                gesture?.cancel()
                return
            }
            controller.menuPresenter.present(interaction.menu, tip: interaction.tip, anchor: .row(extracted), gesture: gesture, dismissed: {})
        }

        /// The page holds its layout while a row is in its menu, and lays out once the last one is put back: a data
        /// update meanwhile (a status change) would move the row's place under the menu.
        private func updateRowMenuHold(isExtracted: Bool) {
            if isExtracted {
                self.rowsInMenu += 1
            } else {
                self.rowsInMenu = max(0, self.rowsInMenu - 1)
                if self.rowsInMenu == 0 {
                    self.state?.updated(transition: .immediate)
                }
            }
        }

        /// The status bar's tap: the open tab's list first, as today (`PeerInfoScreenNode.scrollToTop`), else the page.
        func scrollToTop() {
            if let paneContainer = self.paneContainer, !paneContainer.view.isHidden, paneContainer.scrollToTop() {
                return
            }
            // A media-only page never leaves its stop (slice 7a review I2).
            if self.snapshot?.isMediaOnly == true {
                return
            }
            self.pageScroller.haltMotion()
            self.pageScroller.scroll(to: 0.0)
        }

        /// A tab change or a swipe between tabs. Crossing the chat tabs with the tabs pinned changes the reveal and, on a
        /// coloured profile, the look (`profileTabChangeSwitchesLook`): the pin's switch runs, over 0.3 s. A swipe drives
        /// the reveal at once; one that settles back on its tab eases it back.
        private func chatTabMayHaveChanged() {
            if self.syncChatTab() {
                return
            }
            let reveal = self.currentChatWallpaperReveal()
            if abs(reveal - self.chatRevealLatch.applied) > 0.001 {
                self.applyChatWallpaperReveal(reveal, transition: self.chatRevealTransition(to: reveal))
            }
        }

        /// How the reveal moves to `reveal` outside the look switch (`ProfileChatRevealLatch.motion`): a swipe under way
        /// follows the finger at once; any other change (a swipe let go on its own tab, the wallpaper arriving under a
        /// pinned chat tab) eases over the switch's duration once the screen has appeared.
        private func chatRevealTransition(to reveal: CGFloat) -> ComponentTransition {
            let isSwiping = self.paneContainer?.tabSwipe != nil
            switch self.chatRevealLatch.motion(computed: reveal, isSwiping: isSwiping) {
            case .ease where self.controller?.didAppear ?? false:
                return ComponentTransition(animation: .curve(duration: ProfileScreenComponent.lookSwitchDuration, curve: .easeInOut))
            default:
                return .immediate
            }
        }

        /// Notes a change of the open tab across the chat tabs; returns whether it runs the look switch (dispatched: this
        /// can run inside the page's update). Unpinned, nothing on screen changes, and the shown tab follows at once.
        @discardableResult
        private func syncChatTab() -> Bool {
            let isChat = self.isOnChatTab
            guard isChat != self.appliedPaneIsChat else {
                return false
            }
            let wasChat = self.appliedPaneIsChat
            self.appliedPaneIsChat = isChat
            let look = self.snapshot?.look ?? .standard
            let revealChanges = profileChatWallpaperReveal(tabsPinned: self.areTabsPinned, onChatTab: wasChat, swipeFraction: 0.0, swipeNeighbourIsChat: false) != profileChatWallpaperReveal(tabsPinned: self.areTabsPinned, onChatTab: isChat, swipeFraction: 0.0, swipeNeighbourIsChat: false)
            guard revealChanges || profileTabChangeSwitchesLook(look: look, tabsPinned: self.areTabsPinned, fromChatTab: wasChat, toChatTab: isChat) else {
                self.shownPaneIsChat = isChat
                return false
            }
            let animated = self.controller?.didAppear ?? false
            let generation = self.chatRevealLatch.beginSwitch()
            Queue.mainQueue().justDispatch { [weak self] in
                // A newer change stands this one down (it runs its own switch).
                guard let self, self.chatRevealLatch.endSwitch(generation) else {
                    return
                }
                self.shownPaneIsChat = isChat
                self.runLookSwitch(animated: animated, animatesLayout: true, appliesContentAlpha: false)
            }
            return true
        }

        /// The open tab is a chat tab (Saved, Polls).
        private var isOnChatTab: Bool {
            return self.paneContainer?.currentPaneKey?.isChat == true
        }

        /// How far the backdrop fades to reveal the chat tabs' wallpaper now: the pin, the open tab and a swipe under way.
        private func currentChatWallpaperReveal() -> CGFloat {
            let computed: CGFloat
            if self.chatWallpaper != nil, let paneContainer = self.paneContainer {
                let swipe = paneContainer.tabSwipe
                computed = profileChatWallpaperReveal(tabsPinned: self.areTabsPinned, onChatTab: self.shownPaneIsChat, swipeFraction: swipe?.fraction ?? 0.0, swipeNeighbourIsChat: swipe?.neighbour.isChat ?? false)
            } else {
                computed = 0.0
            }
            // Between a tab change (a swipe let go) or the pin and their dispatched switch, the reveal on screen stays: the
            // swipe's fraction is already gone, and the switch animates on from where it left off.
            return self.chatRevealLatch.reveal(computed: computed)
        }

        /// The reveal applied: the backdrop's alpha, the pocket's colour giving way to the wallpaper's edge, the islands'
        /// masks, the status bar. At 0 the page is as it was before the chat tabs' wallpaper.
        private func applyChatWallpaperReveal(_ reveal: CGFloat, transition: ComponentTransition) {
            self.chatRevealLatch.apply(reveal)
            transition.setAlpha(view: self.backdropView, alpha: 1.0 - reveal)
            if let pocketContent = self.pocketContent {
                self.pocketView.update(content: pocketContent.color, blur: true, alpha: 0.85 * (1.0 - reveal), rect: pocketContent.rect, edge: .top, edgeSize: 72.0, transition: transition)
                if let chatWallpaper = self.chatWallpaper, let edge = self.chatWallpaperEdge {
                    edge.frame = CGRect(origin: CGPoint(), size: pocketContent.rect.size)
                    edge.update(rect: pocketContent.rect, edge: WallpaperEdgeEffectEdge(edge: .top, size: 72.0), alpha: chatWallpaper.edgeEffectAlpha, blur: true, containerSize: self.pageLayoutSize ?? self.bounds.size, transition: transition.containedViewLayoutTransition)
                    transition.setAlpha(view: edge.view, alpha: reveal)
                }
            }
            self.paneContainer?.updateIslandMaskColor(self.islandMaskBaseColor.map { $0.withMultipliedAlpha(1.0 - reveal) }, transition: transition.containedViewLayoutTransition)
            self.updateStatusBarStyle()
        }

        /// The chat tabs' wallpaper, made by the first chat pane and laid out over the screen under the backdrop.
        private func ensureChatWallpaper() -> ProfileChatWallpaper? {
            if let chatWallpaper = self.chatWallpaper {
                return chatWallpaper
            }
            guard let component = self.component else {
                return nil
            }
            let chatWallpaper = ProfileChatWallpaper(context: component.context, peerId: component.peerId)
            self.insertSubview(chatWallpaper.view, belowSubview: self.backdropView)
            if let edge = chatWallpaper.node.makeEdgeEffectNode() {
                edge.isUserInteractionEnabled = false
                edge.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                edge.alpha = 0.0
                self.pocketView.addSubview(edge.view)
                self.chatWallpaperEdge = edge
            }
            // Over a chat tab's wallpaper the status bar follows the wallpaper, as the chat screen's does.
            chatWallpaper.node.contentStatsUpdated = { [weak self] in
                self?.updateStatusBarStyle()
            }
            if let size = self.pageLayoutSize ?? (self.bounds.isEmpty ? nil : self.bounds.size) {
                chatWallpaper.view.frame = CGRect(origin: CGPoint(), size: size)
                chatWallpaper.update(size: size, transition: .immediate)
            }
            self.chatWallpaper = chatWallpaper
            return chatWallpaper
        }

        private func ensurePaneContainer(component: ProfileScreenComponent, controller: ProfileScreen) -> PeerInfoPaneContainerNode {
            if let paneContainer = self.paneContainer {
                return paneContainer
            }
            // The entry's initial pane, only when the data has it (an absent key would never resolve: report I §8).
            let initialPaneKey = profileInitialPaneKey(entry: controller.entry, availablePanes: component.data?.availablePanes ?? [])
            var initialStoryFolderId: Int64?
            var initialGiftCollectionId: Int64?
            var switchToMediaTarget: PeerInfoSwitchToMediaTarget?
            switch controller.entry {
            case let .storyAlbum(id):
                initialStoryFolderId = id
            case let .giftCollection(id):
                initialGiftCollectionId = id
            case let .media(target):
                switchToMediaTarget = target
            default:
                break
            }
            let paneContainer = PeerInfoPaneContainerNode(context: component.context, updatedPresentationData: controller.paneUpdatedPresentationData, peerId: component.peerId, chatLocation: controller.chatLocation, sharedMediaFromForumTopic: controller.sharedMediaFromForumTopic, chatLocationContextHolder: controller.chatLocationContextHolder, isMediaOnly: false, initialPaneKey: initialPaneKey, initialStoryFolderId: initialStoryFolderId, initialGiftCollectionId: initialGiftCollectionId, switchToMediaTarget: switchToMediaTarget)
            // Saved Messages and its sub-chats pin at once, whatever the entry (today's media-only page, slice 7a).
            self.pinsToInitialPane = initialPaneKey != nil || (self.snapshot?.isMediaOnly ?? false)
            self.awaitsLatePostsPin = profileAwaitsLatePostsPin(entry: controller.entry, initialPaneKey: initialPaneKey)
            paneContainer.parentController = controller
            paneContainer.chatControllerInteraction = controller.actionEnvironment.interaction
            controller.actionEnvironment.paneContainer = paneContainer
            // The tabs scroll their own rows into view for VoiceOver and pin the page (`ensurePaneRectVisible`).
            self.pageScroller.accessibilityPaneView = paneContainer.view
            self.pageScroller.onAccessibilityFocusInPanes = { [weak self] rect in
                // `ensurePaneRectVisible`'s rule, for every pane (most have no such hook of their own).
                guard let self else {
                    return
                }
                self.pinForPaneFocus(rectInView: self.pageScroller.convert(rect, to: self))
            }
            // A coloured profile's colour reaches every tab but the chat panes (the user's decision of 2026-11-12): they
            // are created on the colours' signal and laid out in them; the chat panes keep the theme's own.
            paneContainer.drawsBackground = false
            paneContainer.panesFollowLayoutPresentationData = true
            // The tab titles' colour animates on the look switch (no cross-fade).
            paneContainer.tintsTabTitles = true
            paneContainer.storiesAppearing = profileStoriesAppearing(entry: controller.entry)
            paneContainer.updatedPresentationDataForPane = { [weak controller] key in
                guard let controller, profilePaneUsesProfileColor(key) else {
                    return nil
                }
                return controller.coloredPaneUpdatedPresentationData
            }
            // The chat tabs show the profile chat's wallpaper, which the profile owns (`ProfileChatWallpaper`).
            paneContainer.chatExternalWallpaper = { [weak self] in
                return self?.ensureChatWallpaper()?.external
            }
            paneContainer.presentationDataForPane = { [weak self] key, presentationData in
                guard !profilePaneUsesProfileColor(key), let component = self?.component else {
                    return presentationData
                }
                return component.presentationData
            }
            paneContainer.requestUpdate = { [weak self] transition in
                guard let self, self.layoutGate.shouldRelayOutNow() else {
                    return
                }
                self.state?.updated(transition: ComponentTransition(transition))
            }
            paneContainer.currentPaneUpdated = { [weak self] expand in
                guard let self else {
                    return
                }
                // A tab change closes the expanded photo at once (today's).
                self.collapsePhoto(animated: false, relayout: false)
                // A story album's entry whose Posts arrived after the first data: the relayout below pins it.
                let _ = self.stepLatePostsPin(reportedByTheTabs: true)
                // Called from inside the page's update when the open tab disappears: that update lays the page out.
                if self.layoutGate.shouldRelayOutNow() {
                    self.state?.updated(transition: .immediate)
                }
                if expand, let pinnedOffset = self.pinnedOffset() {
                    self.pageScroller.haltMotion()
                    self.pageScroller.scroll(to: pinnedOffset)
                }
                self.chatTabMayHaveChanged()
            }
            paneContainer.requestExpandTabs = { [weak self] in
                guard let self, let pinnedOffset = self.pinnedOffset() else {
                    return false
                }
                self.collapsePhoto(animated: false)
                if self.pageScroller.offset < pinnedOffset - CGFloat.ulpOfOne {
                    self.pageScroller.haltMotion()
                    self.pageScroller.scroll(to: pinnedOffset)
                    return true
                }
                return false
            }
            let router = controller.actionRouter
            paneContainer.openMediaCalendar = { [weak router] in
                router?.perform(.openMediaCalendar)
            }
            paneContainer.openShareLink = { [weak router] url in
                router?.perform(.shareLink(url))
            }
            paneContainer.paneDidScroll = { [weak controller] in
                controller?.paneMenus.dismissBarMenu()
            }
            paneContainer.openPeerContextAction = { [weak controller] recommended, peer, node, gesture in
                controller?.paneMenus.openChatPreview(peer: peer, isRecommended: recommended, node: node, gesture: gesture)
            }
            paneContainer.ensurePaneRectVisible = { [weak self] sourceView, rect in
                // Today's: a tab's rect off the screen (VoiceOver focus) pins the tabs, without animation.
                guard let self else {
                    return
                }
                self.pinForPaneFocus(rectInView: sourceView.convert(rect, to: self))
            }
            self.paneStatusDisposable = (paneContainer.currentPaneStatus
            |> deliverOnMainQueue).startStrict(next: { [weak self] status in
                guard let self else {
                    return
                }
                // The open tab's status follows every change of the open tab, the first one too, which the tabs don't
                // report: Posts opening first, for a story album's entry, pins on this layout or the next.
                if self.stepLatePostsPin(reportedByTheTabs: false), self.layoutGate.shouldRelayOutNow() {
                    self.state?.updated(transition: .immediate)
                }
                let previousKey = self.paneStatus?.0?.key
                self.paneStatus = status
                // The collapsed title shows it once the tabs pin (slice 2a).
                let panes = self.component?.data?.availablePanes ?? []
                self.headerView.updatePaneStatus(status.0, previousIndex: previousKey.flatMap { panes.firstIndex(of: $0) }, currentIndex: status.0?.key.flatMap { panes.firstIndex(of: $0) })
                self.headerInputsChanged()
            })
            self.paneHostNode.displayFastScrollingTooltip = { [weak controller] in
                controller?.paneMenus.displayFastScrollingTooltip()
            }
            // The stories tab's empty state (today's `openAddStory` → `.postStory`): a channel's or a group's posts a story
            // (6a review M4), so does the account's own (7b review I3); an own bot's adds a preview (slice 4b).
            paneContainer.openAddStory = { [weak controller] in
                guard let controller else {
                    return
                }
                let peer = controller.actionEnvironment.data?.peer
                if case .channel = peer {
                    controller.actionRouter.perform(.postStory)
                } else if let peer, peer.id == controller.actionEnvironment.context.account.peerId {
                    controller.actionRouter.perform(.postStory)
                } else {
                    controller.actionRouter.perform(.addBotPreview)
                }
            }
            // The Members tab (slice 5b): its Add Members row and its members' taps, menus and stories.
            paneContainer.openAddMemberAction = { [weak controller] in
                controller?.actionRouter.perform(.addMembers)
            }
            paneContainer.requestPerformPeerMemberAction = { [weak controller] member, action in
                controller?.memberHandler.perform(member: member, action: action)
            }
            self.paneContainer = paneContainer
            self.pageContentView.insertSubview(self.paneHostNode.view, belowSubview: self.pocketView)
            self.paneHostNode.addSubnode(paneContainer)
            self.pageContentView.addSubview(paneContainer.headerContainer)
            return paneContainer
        }

        /// Today's selection panel (K §5.2): it joins the tabs' container on the first selecting layout, at the
        /// container's bottom, sliding up; it slides down and leaves when the selection ends. The tabs' bottom inset takes
        /// its height.
        private func updateSelectionPanel(paneContainer: PeerInfoPaneContainerNode, selection: ProfileSelection, containerLayout: ContainerViewLayout, paneSize: CGSize, presentationData: PresentationData, transition: ContainedViewLayoutTransition) {
            if let selectedIds = selection.selectedIds {
                var wasAdded = false
                let selectionPanelNode: PeerInfoSelectionPanelNode
                if let current = paneContainer.selectionPanelNode {
                    selectionPanelNode = current
                } else {
                    wasAdded = true
                    selectionPanelNode = selection.makePanel()
                    paneContainer.selectionPanelNode = selectionPanelNode
                    paneContainer.addSubnode(selectionPanelNode)
                    if let viewForOverlayContent = selectionPanelNode.viewForOverlayContent {
                        paneContainer.view.addSubview(viewForOverlayContent)
                    }
                }
                selectionPanelNode.selectionPanel.selectedMessages = selectedIds
                let panelHeight = selectionPanelNode.update(layout: containerLayout, presentationData: presentationData, transition: wasAdded ? .immediate : transition)
                let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: paneSize.height - panelHeight), size: CGSize(width: paneSize.width, height: panelHeight))
                if wasAdded {
                    selectionPanelNode.frame = panelFrame
                    transition.animatePositionAdditive(node: selectionPanelNode, offset: CGPoint(x: 0.0, y: panelHeight))
                    if let viewForOverlayContent = selectionPanelNode.viewForOverlayContent {
                        viewForOverlayContent.frame = panelFrame
                        transition.animatePositionAdditive(layer: viewForOverlayContent.layer, offset: CGPoint(x: 0.0, y: panelHeight))
                    }
                } else {
                    transition.updateFrame(node: selectionPanelNode, frame: panelFrame)
                    if let viewForOverlayContent = selectionPanelNode.viewForOverlayContent {
                        transition.updateFrame(view: viewForOverlayContent, frame: panelFrame)
                    }
                }
            } else if let selectionPanelNode = paneContainer.selectionPanelNode {
                paneContainer.selectionPanelNode = nil
                transition.updateFrame(node: selectionPanelNode, frame: CGRect(origin: CGPoint(x: 0.0, y: containerLayout.size.height), size: selectionPanelNode.bounds.size), completion: { [weak selectionPanelNode] _ in
                    selectionPanelNode?.removeFromSupernode()
                    selectionPanelNode?.viewForOverlayContent?.removeFromSuperview()
                })
            }
        }

        /// The open tab's own navigation content (today's `customNavigationContentNode`, K §4.3): the Saved tab's search bar
        /// takes the bar row in the bar host, at its own height, which the tabs then use; the tabs' strip hides, the page
        /// stops scrolling and the bar row hides. Returns the navigation height the tabs get.
        private func updatePaneNavigationContent(_ navigationContentNode: PeerInfoPanelNodeNavigationContentNode?, controller: ProfileScreen, layout: ContainerViewLayout, sideInsets: PeerInfoSideInsets, defaultHeight: CGFloat, transition: ContainedViewLayoutTransition) -> CGFloat {
            var navigationHeight = defaultHeight
            if let navigationContentNode {
                let contentTransition: ContainedViewLayoutTransition = navigationContentNode.supernode == nil ? .immediate : transition
                navigationHeight = navigationContentNode.update(width: profilePaneNavigationContentWidth(width: layout.size.width, safeInsetLeft: layout.safeInsets.left, safeInsetRight: layout.safeInsets.right, trailingButtonsInset: layout.navigationBarTrailingButtonsInset), defaultHeight: defaultHeight, insets: UIEdgeInsets(), transition: contentTransition)
            }
            let contentFrame = CGRect(origin: CGPoint(), size: CGSize(width: layout.size.width - sideInsets.navigationLeft - sideInsets.navigationRight, height: navigationHeight))
            if self.appliedNavigationContentNode !== navigationContentNode {
                let hadContent = self.appliedNavigationContentNode != nil
                if let previous = self.appliedNavigationContentNode {
                    ComponentTransition(transition).setAlpha(view: previous.view, alpha: 0.0, completion: { [weak previous] _ in
                        previous?.removeFromSupernode()
                    })
                }
                self.appliedNavigationContentNode = navigationContentNode
                if let navigationContentNode {
                    self.searchBarHost.addSubnode(navigationContentNode)
                    navigationContentNode.frame = contentFrame
                    navigationContentNode.alpha = 0.0
                    ComponentTransition(transition).setAlpha(view: navigationContentNode.view, alpha: 1.0)
                }
                let hasContent = navigationContentNode != nil
                if hadContent != hasContent {
                    if !controller.search.isActive {
                        controller.navigationBar?.setRowHiddenByScreen(hasContent, transition: .animated(duration: 0.3, curve: .easeInOut))
                    }
                }
            } else if let navigationContentNode {
                transition.updateFrame(node: navigationContentNode, frame: contentFrame)
            }
            // The page holds while the tab has its own navigation content, and (today's, slice 4b) while stories are
            // selected or a tab reorders.
            // A media-only page never scrolls: its tabs stay locked at the top (today's, PIS:1399; slice 7a).
            let isScrollEnabled = self.appliedNavigationContentNode == nil && !controller.selection.holdsTabs && !(self.snapshot?.isMediaOnly ?? false)
            if self.pageScroller.isScrollEnabled != isScrollEnabled {
                self.pageScroller.isScrollEnabled = isScrollEnabled
            }
            return navigationHeight
        }

        /// Search's hosts and the search's own layout, every page layout (K §4.2): the field where the bar row is (today's
        /// frame), the results over the whole page with today's edge effect under the field.
        private func updateSearch(search: ProfileSearch, layout: ContainerViewLayout, navigationHeight: CGFloat, presentationData: PresentationData, transition: ComponentTransition) {
            search.insertSubnode = { [weak self] subnode, isSearchBar in
                guard let self else {
                    return
                }
                if isSearchBar {
                    self.searchBarHost.addSubnode(subnode)
                } else {
                    self.searchContentHost.addSubnode(subnode)
                }
            }
            search.layoutUpdated = { [weak self] transition in
                self?.relayout(transition: transition)
            }

            // iPhone Duo unfolded portrait: the field ends left of the status island. The bar's own height, as the bar
            // lays its row out (a form sheet is a glass modal; so is a phone's modal card, which `presentedInFormSheet`
            // missed).
            let barHeight = profileBarHeight(controller: self.controller)
            let barWidth = layout.size.width - layout.safeInsets.left - layout.safeInsets.right - layout.navigationBarTrailingButtonsInset
            let barY = (layout.navigationBarStatusBarHeight ?? 0.0) + floor((barHeight - 44.0) * 0.5) + 2.0
            transition.setFrame(view: self.searchBarHost.view, frame: CGRect(origin: CGPoint(x: layout.safeInsets.left, y: barY), size: CGSize(width: barWidth, height: barHeight)))
            transition.setFrame(view: self.searchContentHost.view, frame: CGRect(origin: CGPoint(), size: layout.size))
            self.searchContentHost.isUserInteractionEnabled = search.isActive
            search.containerLayoutUpdated(layout: layout, navigationHeight: navigationHeight, transition: transition.containedViewLayoutTransition)

            if search.isActive {
                let edgeHeight = navigationHeight + 10.0
                let edgeFrame = CGRect(origin: CGPoint(), size: CGSize(width: layout.size.width, height: edgeHeight))
                let edgeEffectView: EdgeEffectView
                var edgeTransition = transition
                if let current = self.searchEdgeEffectView {
                    edgeEffectView = current
                } else {
                    edgeTransition = .immediate
                    edgeEffectView = EdgeEffectView()
                    edgeEffectView.isUserInteractionEnabled = false
                    self.searchEdgeEffectView = edgeEffectView
                    self.insertSubview(edgeEffectView, aboveSubview: self.searchContentHost.view)
                    if transition.animation.isImmediate == false {
                        edgeEffectView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
                edgeTransition.setFrame(view: edgeEffectView, frame: edgeFrame)
                edgeEffectView.update(content: presentationData.theme.list.plainBackgroundColor, blur: true, rect: edgeFrame, edge: .top, edgeSize: min(40.0, edgeHeight), transition: edgeTransition)
            } else if let edgeEffectView = self.searchEdgeEffectView {
                self.searchEdgeEffectView = nil
                transition.setAlpha(view: edgeEffectView, alpha: 0.0, completion: { [weak edgeEffectView] _ in
                    edgeEffectView?.removeFromSuperview()
                })
            }
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            // Search owns the screen while it is open: only its hosts take touches (K §4.2).
            if let search = self.controller?.search, search.isActive {
                if let result = self.searchBarHost.view.hitTest(self.convert(point, to: self.searchBarHost.view), with: event) {
                    return result
                }
                return self.searchContentHost.view.hitTest(self.convert(point, to: self.searchContentHost.view), with: event)
            }
            let result = super.hitTest(point, with: event)
            // Under the collapsed header the soft edge hides the page: a touch there (on the title, beside the bar's
            // keys) never reaches a row it cannot see. The header's controls and the tab strip keep theirs, and the scroll
            // view takes the rest, so a pan still scrolls.
            if let result, self.pocketView.alpha >= 0.5, point.y < self.navigationHeight {
                if result.isDescendant(of: self.headerView), !self.isEditing {
                    return result
                }
                if let paneContainer = self.paneContainer, result.isDescendant(of: paneContainer.headerContainer) {
                    return result
                }
                // The page's own host (where its pan sits), so the drag under the collapsed header scrolls the page.
                return self.pageScroller.contentView
            }
            return result
        }

        /// The selection changed: the page lays out again with the given transition.
        func relayout(transition: ContainedViewLayoutTransition) {
            guard self.layoutGate.shouldRelayOutNow() else {
                return
            }
            self.state?.updated(transition: ComponentTransition(transition))
        }

        /// Today's `expandTabs(animated: true)` for a menu's Select: the page scrolls to pin the tabs under the bar.
        func pinTabs() {
            guard let pinnedOffset = self.pinnedOffset() else {
                return
            }
            self.collapsePhoto(animated: false)
            if self.pageScroller.offset < pinnedOffset - CGFloat.ulpOfOne {
                self.pageScroller.haltMotion()
                self.pageScroller.scroll(to: pinnedOffset)
            }
        }

        /// The outer offset at which the container's top sits under the bar (C §3.2).
        private func pinnedOffset() -> CGFloat? {
            guard let paneContainer = self.paneContainer, let paneParams = self.paneParams, !paneContainer.view.isHidden else {
                return nil
            }
            return paneContainer.view.frame.minY - paneParams.navigationHeight
        }

        /// The tabs pinned or unpinned: the content the bar then covers fades, and a standard profile's page turns plain or
        /// back (0.3 s), on the next main-queue turn (this runs inside the layout); a coloured profile keeps its look (the
        /// user, 2026-11-16). Colours animate as properties, never by a cross-fade (the user's rule).
        private func updatePinnedLook(pinnedFraction: CGFloat) {
            let isColorless = self.pinnedLatch.update(fraction: pinnedFraction)
            guard isColorless != self.areTabsPinned else {
                return
            }
            self.areTabsPinned = isColorless
            let atOnce = self.switchesLookAtOnce
            // Before the screen has appeared, or from the pin to an initial pane, the switch applies at once: nothing
            // fades on opening.
            let animated = !atOnce && (self.controller?.didAppear ?? false)
            let generation = self.chatRevealLatch.beginSwitch()
            Queue.mainQueue().justDispatch { [weak self] in
                guard let self else {
                    return
                }
                let _ = self.chatRevealLatch.endSwitch(generation)
                // A standard profile's page turns plain while pinned (`profilePageIsPlain`), as an animated update; on a
                // chat tab any profile's does, revealing the chat's wallpaper (`profileShownLook`). Elsewhere a coloured
                // profile keeps its look: its layout is immediate, as an animated one eased the cards' fills from the
                // colours they had off the screen while pinned (brighter for 0.3 s as a fling carried into the page).
                let look = self.snapshot?.look ?? .standard
                self.runLookSwitch(animated: animated, animatesLayout: profilePinSwitchesLook(look: look, onChatTab: self.shownPaneIsChat), appliesContentAlpha: true)
            }
        }

        /// The look switch (0.3 s when `animated`): an animated theme update in which every colour on the page animates as
        /// a property through the layout's transition (the look switch's plan: the info card, the section stack, the
        /// leading and chat cards, the strip, the panes' rows), and the chat tabs' wallpaper is revealed or covered.
        /// Nothing cross-fades or is snapshotted (the user's rule, 2026-11-14). `appliesContentAlpha` (the pin): the
        /// content the bar now covers fades out, so the bar shows nothing through it (the user's decision of 2026-11-12);
        /// back as the tabs unpin.
        private func runLookSwitch(animated: Bool, animatesLayout: Bool, appliesContentAlpha: Bool) {
            let switchTransition: ComponentTransition = animated ? ComponentTransition(animation: .curve(duration: ProfileScreenComponent.lookSwitchDuration, curve: .easeInOut)) : .immediate
            if appliesContentAlpha {
                self.applyPinnedContentAlpha(transition: switchTransition)
            }
            self.isSwitchingLook = true
            self.state?.updated(transition: animatesLayout ? switchTransition : .immediate)
            self.isSwitchingLook = false
        }

        /// The page's content above the tabs (the buttons' row and the cards): hidden while the tabs are pinned under the
        /// bar, which would show it through its blur. A view whose alpha is already right is left alone, so a layout
        /// during the fade does not cut it.
        private func applyPinnedContentAlpha(transition: ComponentTransition) {
            let alpha: CGFloat = self.areTabsPinned ? 0.0 : 1.0
            var views: [UIView] = [self.buttonsView, self.infoCardView, self.sectionStackView]
            views.append(contentsOf: Array(self.leadingCardViews.values) as [UIView])
            if let personalChannelCardView = self.personalChannelCardView {
                views.append(personalChannelCardView)
            }
            for view in views {
                view.accessibilityElementsHidden = self.areTabsPinned
                if view.alpha != alpha {
                    transition.setAlpha(view: view, alpha: alpha)
                }
            }
        }

        private func updatePaneContainer(transition: ContainedViewLayoutTransition) {
            self.updatePaneScrollLink()
            guard let paneContainer = self.paneContainer, let paneParams = self.paneParams, let pinnedOffset = self.pinnedOffset() else {
                // No tabs to pin (none, or hidden while editing): the page is not pinned.
                self.updatePinnedLook(pinnedFraction: 0.0)
                return
            }
            // Over the last 32 pt before pinned the inner lists unlock (C §3.3).
            let expansionDistance: CGFloat = 32.0
            let delta = max(0.0, min(pinnedOffset - self.pageScroller.offset, expansionDistance))
            let expansionFraction = 1.0 - delta / expansionDistance
            self.headerView.panePinnedFraction = expansionFraction
            self.updatePinnedLook(pinnedFraction: self.isEditing ? 0.0 : expansionFraction)
            // The strip's glass on a coloured profile: the gradient's colour where the strip is now, as the header's buttons.
            let stripTint: GlassBackgroundView.TintColor?
            if let gradient = self.shownGradient {
                let stripMidY = paneContainer.view.frame.minY - self.pageScroller.offset + 24.0
                stripTint = GlassBackgroundView.TintColor(kind: .custom(style: .default, color: UIColor(gradient.color(atY: stripMidY), alpha: 0.55)))
            } else {
                stripTint = nil
            }
            if self.isSwitchingLook && transition.isAnimated && stripTint != paneContainer.tabsBackgroundTint && profileGlassIsNative() {
                // The look switch: the strip's tint steps by hand (`ProfileGlassFade`), never UIKit's jump.
                let from = paneContainer.tabsBackgroundTint
                let isDark = paneParams.presentationData.theme.overallDarkAppearance
                self.stripTintFade?.cancel()
                self.stripTintFade = ProfileGlassFade(duration: ProfileScreenComponent.lookSwitchDuration, step: { [weak paneContainer] fraction in
                    paneContainer?.applyTabsBackgroundTint(profileBlendedGlassTint(from: from, to: stripTint, fraction: fraction, isDark: isDark))
                }, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.stripTintFade = nil
                    // The strip may have moved during the fade: its tint where it is now.
                    self.updatePaneContainer(transition: .immediate)
                })
            } else if self.stripTintFade == nil {
                paneContainer.tabsBackgroundTint = stripTint
            }
            let visibleHeight = self.pageScroller.offset + self.pageScroller.bounds.height - paneContainer.view.frame.minY
            // The tabs' rows draw their avatars, thumbnails and icons in the base theme in both looks (no redraw on the
            // switch).
            paneContainer.paneBaseTheme = self.component?.presentationData.theme
            paneContainer.update(size: paneContainer.view.bounds.size, sideInset: paneParams.sideInset, topInset: paneParams.topInset, bottomInset: paneParams.bottomInset, deviceMetrics: paneParams.deviceMetrics, visibleHeight: visibleHeight, expansionFraction: expansionFraction, presentationData: paneParams.presentationData, data: paneParams.data, areTabsHidden: paneParams.areTabsHidden, disableTabSwitching: self.controller?.selection.holdsTabs ?? false, navigationHeight: paneParams.paneNavigationHeight, transition: transition)
            // The bar's keys only now: the container's update can switch the open tab (`072170f1fc`, Review Focus 1).
            if let controller = self.controller {
                // The keys change with the look's switch (Edit as the tabs unpin); the bar's glass adapts to the page as
                // it changes (`ProfileScreen.fadeAppearance`).
                controller.barKeys.update(paneKey: paneContainer.currentPaneKey, isSelecting: controller.selection.isSelectingItems, isReordering: controller.selection.isReordering, hasSavedMessageTags: paneParams.data?.hasSavedMessageTags ?? false, canEdit: self.canOfferEdit, isEditing: self.isEditing, canEditBotPreviews: self.canEditBotPreviews, canPostStories: self.canPostStories, isOwnStories: self.isOwnStories, pinnedFraction: self.isEditing ? 0.0 : expansionFraction, buttonColor: controller.navigationButtonColor, animated: controller.didAppear)
            }
            self.updateStatusBarStyle()
        }

        /// Light over the coloured look while no status corner block reaches the panes (`profileStatusBarIsLight`): on
        /// iPhone Duo's folded portrait the 84 × 170 block reaches below the bar, over the panes of a pinned page.
        private func updateStatusBarStyle() {
            guard let controller = self.controller else {
                return
            }
            var panesMinY: CGFloat?
            if let paneContainer = self.paneContainer, !paneContainer.view.isHidden {
                panesMinY = paneContainer.view.frame.minY - self.pageContentView.bounds.minY - self.pageScroller.offset
            }
            let statusBlocks = controller.validLayout?.reservedCornerRects ?? []
            var isLight = profileStatusBarIsLight(hasGradient: self.hasGradient, isSearching: controller.search.isActive, panesMinY: panesMinY, statusBlocks: statusBlocks, isOverPhoto: self.isOverPhoto)
            if self.chatRevealLatch.applied >= 0.5, !controller.search.isActive, let contentStats = self.chatWallpaper?.node.contentStats {
                // Over a chat tab's wallpaper, as the chat screen's (`ChatControllerImpl.updateStatusBarPresentation`).
                isLight = contentStats.isDark
            }
            controller.updateStatusBar(isLight: isLight)
        }

        /// Today's: a released glide that ends at the tabs' pin continues in the open tab, with the page's velocity over
        /// its last frames (`ProfileScrollVelocity`, in place of UIKit's private `_verticalVelocity`).
        /// The open tab's scrolling on CoreList's engine, linked to the page's (render-server motion plan 2): with the tabs
        /// pinned, a drag down past the tab's top moves the page (and un-pins it); its release is the page's. Other tabs
        /// keep every drag (the user's ruling, 2026-11-16: the hand-over only where CoreList scrolls).
        private var paneScrollLink: ScrollFlightLink?

        private func updatePaneScrollLink() {
            let paneEngine = self.paneContainer?.currentPane?.node.scrollEngine
            if paneEngine !== self.paneScrollLink?.trailer {
                self.paneScrollLink?.invalidate()
                self.paneScrollLink = paneEngine.map { ScrollFlightLink(leader: self.pageScroller.engine, trailer: $0) }
            }
            self.paneScrollLink?.boundary = self.pinnedOffset()
        }

        /// `arrivalVelocity`: the ended flight's speed at the pin's stopping edge (points per second), the exact one a tab
        /// off the chain takes; without it (`.stepped`) the sampled frames'.
        private func pageMotionEnded(arrivalVelocity: CGFloat? = nil) {
            let handsOff = self.handsOffAtMotionEnd
            self.handsOffAtMotionEnd = false
            guard handsOff, let pinnedOffset = self.pinnedOffset() else {
                return
            }
            if abs(self.pageScroller.offset - pinnedOffset) < 0.5 {
                let pane = self.paneContainer?.currentPane?.node
                if pane?.scrollEngine?.isChainedTrailer == true || pane?.scrollEngine?.isMoving == true {
                    // A tab on the page's scroll chain takes its motion from the chain (`ScrollFlightLink`), never a
                    // velocity of its own.
                    return
                }
                pane?.transferVelocity(profileTabHandOffVelocity(arrival: arrivalVelocity, sampled: self.pageScroller.velocity.previous))
            }
        }

        #if DEBUG
        /// The stall proof (plan 3): `TG_PROFILE_STALL_MS` blocks the main thread that many ms at every 4th tick while
        /// the page moves on its own (no finger), so a recording shows what plays on the render server.
        private static let debugStallMilliseconds: Double? = ProcessInfo.processInfo.environment["TG_PROFILE_STALL_MS"].flatMap(Double.init)
        private var debugStallTick = 0

        private func debugStallIfAsked() {
            guard let milliseconds = Self.debugStallMilliseconds, milliseconds > 0.0, self.pageScroller.isMoving, !self.pageScroller.isDragging else {
                return
            }
            self.debugStallTick += 1
            if self.debugStallTick % 4 == 0 {
                usleep(useconds_t(milliseconds * 1000.0))
            }
        }
        #endif

        private func pageDidScroll() {
            #if DEBUG
            self.debugStallIfAsked()
            #endif
            if self.isUpdating || self.ignoreScrolling {
                return
            }
            if self.pageScroller.isDragging, self.pull != nil {
                self.pullDragged()
            }
            // While the expansion has the header's views the page waits where it was; a drag keeps tracking and moves it
            // from there once they are back.
            if self.isLentToExpansion, let offset = self.contentOffsetWhenLent, self.pageScroller.offset != offset {
                self.ignoreScrolling = true
                self.pageScroller.setOffset(offset, notifies: false)
                self.ignoreScrolling = false
                return
            }
            if self.isPhotoExpanded, self.pull == nil, !self.pageScroller.isDragging, self.pageScroller.offset > 0.5 {
                // The expanded page never scrolls by the pull; any other scroll (VoiceOver's, a pointer's) closes the
                // photo (Review Focus 3).
                self.collapsePhoto()
            }
            self.updatePaneContainer(transition: .immediate)
            self.applyHeaderMotion()
        }

        // MARK: - The chat's expansion

        private func rememberHome(_ view: UIView) {
            let index = view.superview?.subviews.firstIndex(of: view) ?? 0
            self.expansionHomes.append((view, view.superview, index, view.frame))
        }

        /// `accessories` ride inside the label's host, above whatever the renderer draws (the photo on the photo path),
        /// not recoloured; `followers` stay in their own superviews and move with the label.
        private func lendLabel(_ view: UIView, color: UIColor, followers: [UIView], fadingFollowers: [UIView] = [], accessories: [UIView] = [], in screenView: UIView) -> NavigationExpansionLabel {
            let screenRect = view.convert(view.bounds, to: screenView)
            self.rememberHome(view)
            var lentAccessories: [(view: UIView, frame: CGRect)] = []
            for accessory in accessories {
                let frame = accessory.convert(accessory.bounds, to: view)
                self.rememberHome(accessory)
                lentAccessories.append((view: accessory, frame: frame))
            }
            return NavigationExpansionLabel(view: view, textCenter: CGPoint(x: view.bounds.midX, y: view.bounds.midY), textSize: view.bounds.size, screenCenter: CGPoint(x: screenRect.midX, y: screenRect.midY), coloring: .recolor(color), accessories: lentAccessories, followers: followers, fadingFollowers: fadingFollowers)
        }

        /// The page's side of the chat → profile expansion (`PeerInfoExpansionDestination`'s, for this page): the avatar,
        /// the name and the status lent live, the buttons appearing on their own, the cards and the tabs riding the page.
        func lendExpansionDestination(in screenView: UIView, screenCornerRadii: CornerRadii, backButtonFrame: CGRect?) -> NavigationExpansionDestinationLoan? {
            guard !self.isLentToExpansion, self.snapshot != nil, !self.headerView.isHidden, let restColors = self.restColors else {
                return nil
            }
            // The gifts spring in with the expansion, timed on its own open spring (over the push's intro, started in this
            // same turn): from the pattern's fade, the live orbit as it looks open.
            let openSpring = profileExpansionOpenSpring(isPhotoPath: self.expansionPath == .photo)
            self.controller?.startOrbitIntro(open: .expansion(dampingRatio: openSpring.dampingRatio, response: openSpring.response, height: screenView.bounds.height))
            // A release's motion still holding the page stops where it is, so the page does not move under the loan; it goes
            // on if the loan comes back with the page still the profile's (`resumeMotionAfterLoan`).
            self.loanStoppedHeldMotion = self.pull == nil && self.pageScroller.isMoving
            self.pageScroller.haltMotion()
            // A bake (the photo's spring goes on through a halt) parks the header's models at its destination: the loan
            // reads, hides and re-parents those views as they are on screen (plan 3's review I5).
            if self.headerBake.isBaked {
                self.endHeaderBake()
            }
            // A scrolled page is lent as it stands (spec §4.5): the title where it is in the bar, the avatar where the
            // scroll drew it; the suction's overlay and soft copy are the scroll's own and stay out of it. The soft edge
            // fades with the list (below), so the cards under the bar never show at once.
            let isPhotoPath = self.expansionPath == .photo
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.headerView.prepareForExpansionLoan(keepsAvatarHidden: isPhotoPath)
            CATransaction.commit()
            // The containers carry no transform: their bounds are their on-screen sizes, whatever the scroll scaled inside.
            let avatarView = self.headerView.avatarContainer
            let avatarFrame = avatarView.convert(avatarView.bounds, to: screenView)
            let statusLabel = self.headerView.statusContainer
            let statusFrame = statusLabel.convert(statusLabel.bounds, to: screenView)
            let buttons = self.buttonsView.buttonViews
            let buttonLabels = self.buttonsView.labelViews

            self.isLentToExpansion = true
            self.contentOffsetWhenLent = self.pageScroller.offset

            // The page's colour as a view of its own, so it can fade in under the card while the page's own is clear.
            let background = UIView(frame: self.bounds)
            background.backgroundColor = self.backgroundColor
            background.isUserInteractionEnabled = false
            // A look switch's animation still running would show the page colour over the loan's background.
            self.layer.removeAnimation(forKey: "backgroundColor")
            self.backgroundColor = .clear
            self.insertSubview(background, at: 0)
            self.expansionBackgroundView = background

            // The photo path (slice 2b): the photo square (the list over its stand-in) flies as the photo, with its tail
            // (`ProfilePhotoView.lendTail`: the reflection, the band, the fade, the strips and the top's dimming), which
            // reaches 120 pt below the square (`photoTailExtent`); the page's own photo view and dimming fade with the
            // list. The name and the status are lent above it (the labels); the level, the pills and the buttons stay in
            // the page, under the tail's reach. By the fade's geometry the tail would veil them at about 0.4, but on K2
            // none is veiled: the level's white stays 255 through the flight, and none of them changes at the return
            // (dadceed838's review, I1, measured 2026-11-13). The content host holds the tabs' child controllers' views,
            // which may not leave the controller's hierarchy, so none of the page is lifted.
            var lentAvatarView: UIView = avatarView
            var lentAvatarFrame = avatarFrame
            var photoFrame: CGRect?
            var roundAvatarFrame = avatarFrame
            var photoListViews: [UIView] = []
            var photoTail: (tailLayers: [CALayer], shapeLayers: [CALayer], extent: CGFloat)?
            if isPhotoPath, let input = self.headerView.restGeometry {
                // The photo square with its stand-in, so a list still loading flies the stand-in (final review I3).
                let listView = self.photoView.photoContentView
                self.photoView.prepareForExpansionLoan()
                var geometry = input
                geometry.scroll = self.pageScroller.offset
                let rest = profilePhoto(ProfilePhotoInput(expand: 0.0, scroll: geometry.scroll, restAvatarFrame: input.header.avatarFrame, scrolledAvatarFrame: profileCollapse(geometry).avatarFrame, bandMinX: input.bandMinX, bandWidth: input.bandWidth, screenCornerRadius: self.screenCornerRadius, restStatusCenterY: input.header.statusCenterY, cornerFraction: self.headerView.avatarCornerFraction))
                roundAvatarFrame = self.convert(rest.photoRect, to: screenView)
                let frame = listView.convert(listView.bounds, to: screenView)
                photoFrame = frame
                lentAvatarFrame = frame
                lentAvatarView = listView
                photoListViews.append(contentsOf: [self.photoView, self.topDimmingView])
                // The square flies with its tail (the reflection, the fade, the band, the top's dimming, the strips), which
                // used to stay in the page under it until the loan returned.
                photoTail = self.photoView.lendTail()
            }

            self.rememberHome(lentAvatarView)
            let labels = [
                // On the photo path the name stands 11 pt above the photo's bottom edge: its marks (verification, emoji
                // status, badge) ride with it above the flying photo, which would otherwise cover them in the page. On
                // the circle path they ride it from the page; either way they cross-fade with it, as the level with the
                // status: the chat's title shows marks of its own, which they stood over at full opacity until the loan
                // returned (the user, 2026-11-13: "the rating icon, and gifts stick until the end").
                self.lendLabel(self.headerView.nameContainer, color: restColors.name, followers: [], fadingFollowers: isPhotoPath ? [] : self.headerView.nameFollowers, accessories: isPhotoPath ? self.headerView.nameFollowers : [], in: screenView),
                self.lendLabel(statusLabel, color: restColors.status, followers: self.headerView.pillViews, fadingFollowers: self.headerView.levelViews, in: screenView)
            ]

            var pageViews: [UIView] = [self.buttonsView]
            // The music island rides the page as today's strip did (P §3.1), and the balance under it with it.
            if let island = self.musicIslandView, !island.isHidden {
                pageViews.append(island)
            }
            if let balancePill = self.balancePillView, !balancePill.isHidden {
                pageViews.append(balancePill)
            }
            var listViews: [UIView] = []
            var ridingViews: [UIView] = Array(self.leadingCardViews.values)
            if let view = self.personalChannelCardView {
                ridingViews.append(view)
            }
            ridingViews.append(contentsOf: [self.infoCardView, self.sectionStackView])
            for view in ridingViews where !view.isHidden {
                pageViews.append(view)
                listViews.append(view)
            }
            listViews.append(contentsOf: self.headerView.pillViews)
            if self.pocketView.alpha > 0.0 {
                listViews.append(self.pocketView)
            }
            if let paneContainer = self.paneContainer, !paneContainer.view.isHidden {
                pageViews.append(contentsOf: [paneContainer.view, paneContainer.headerContainer])
                listViews.append(contentsOf: [paneContainer.view, paneContainer.headerContainer])
            }

            listViews.append(contentsOf: photoListViews)

            // The drops in front of the avatar stay in front of it: the renderer lifts the avatar above the page, and
            // the front container with it, over the labels too (the user's report, 2026-11-17: they lay under the photo
            // and popped in front at the return).
            if let orbits = self.giftOrbits {
                self.rememberHome(orbits.frontContainer)
            }

            return NavigationExpansionDestinationLoan(
                avatar: roundAvatarFrame,
                photo: photoFrame,
                avatarView: lentAvatarView,
                avatarRestFrame: lentAvatarFrame,
                labels: labels,
                labelColors: [restColors.name, restColors.status],
                // The card's edge carries the status 67 pt above it, as the prototype's titles ride the drop's bottom
                // (F §3.3: "last seen" 67 pt above 318 in the profile).
                carriedEdge: statusFrame.midY + ProfileScreenComponent.carriedEdgeBelowStatus,
                appearingViews: buttons,
                appearingCompanions: buttonLabels.map { [$0] },
                frontViews: self.giftOrbits.map { [$0.frontContainer] } ?? [],
                // The chat tabs' wallpaper too, under the backdrop: inside the card it would show at full strength over
                // the chat (the final review's I2).
                backgroundViews: [background, self.backdropView] + (self.chatWallpaper.map { [$0.view as UIView] } ?? []),
                listViews: listViews,
                pageViews: pageViews,
                // The gifts on orbits (slice 8a, P §3.1): held still while the page comes in and landing with it, fading
                // with the pattern, as today's cover.
                landingViews: (self.headerPattern.map { [$0 as UIView] } ?? []) + (self.giftOrbits.map { [$0.backContainer, $0.frontContainer] } ?? []),
                patternViews: (self.headerPattern.map { [$0 as UIView] } ?? []) + (self.giftOrbits.map { [$0.backContainer, $0.frontContainer] } ?? []),
                glassTint: isPhotoPath ? UIColor(white: 0.0, alpha: 0.1) : restColors.glassTint,
                screenCornerRadii: screenCornerRadii,
                backButtonFrame: backButtonFrame,
                // A forum's avatar flies as its rounded square (today's, `PeerInfoExpansionDestination.swift:151`).
                avatarCornerFraction: self.headerView.avatarCornerFraction,
                photoTailLayers: photoTail?.tailLayers ?? [],
                photoShapeLayers: photoTail?.shapeLayers ?? [],
                photoTailExtent: (photoTail?.extent ?? 0.0) * (photoFrame.map { $0.width / max(self.photoView.width, 1.0) } ?? 1.0)
            )
        }

        /// The gifts or their intro changed (gifts arriving, the open's start, the hand-off): only the orbits view takes
        /// them, on the inputs of the page's last pass. A full layout for it held K2's main thread up to ~100 ms (debug)
        /// at each delivery and at the hand-off; while the page is lent its layout waits for the return anyway. False: no
        /// orbits view or no pass yet, the page must lay out.
        func updateGiftOrbits() -> Bool {
            guard let orbits = self.giftOrbits, let controller = self.controller else {
                return false
            }
            return orbits.update(gifts: controller.orbitGifts, intro: controller.orbitIntro)
        }

        func returnExpansionDestination() {
            guard self.isLentToExpansion else {
                return
            }
            self.photoView.returnTail()
            // All out first, then back at their captured indices in ascending order: the original z-order.
            for home in self.expansionHomes {
                home.view.removeFromSuperview()
            }
            for home in self.expansionHomes.sorted(by: { $0.index < $1.index }) {
                if let superview = home.superview {
                    superview.insertSubview(home.view, at: min(home.index, superview.subviews.count))
                }
                home.view.frame = home.frame
            }
            self.expansionHomes = []
            if let background = self.expansionBackgroundView {
                self.backgroundColor = background.backgroundColor
                background.removeFromSuperview()
                self.expansionBackgroundView = nil
            }
            self.isLentToExpansion = false
            self.contentOffsetWhenLent = nil
            self.state?.updated(transition: .immediate)
            // The expansion has landed: the live orbit takes over in the next turn, after this layout (about 100 ms on K2,
            // debug), which the gifts' bake plays through on the render server (`ProfileOrbitIntro.landsOnReturn`).
            DispatchQueue.main.async { [weak self] in
                self?.controller?.landOrbitIntro()
            }
            self.resumeMotionAfterLoan()
        }

        /// The loan stopped a release's motion where it was (`endHeldMotion`); a swipe back that is cancelled leaves the page
        /// with the profile there, half-settled or stretched (2c's deferred minor). It goes on from where it stands: a
        /// stretch or an end overscroll back to its bound, inside the header's range to its stop.
        private func resumeMotionAfterLoan() {
            // Only a motion the loan stopped; never a media-only page, which keeps its own stop; not under a finger, whose
            // drag or lift decides (the wave's review).
            let stoppedMotion = self.loanStoppedHeldMotion
            self.loanStoppedHeldMotion = false
            guard stoppedMotion, self.snapshot?.isMediaOnly != true, !self.pageScroller.isDragging, self.pull == nil, !self.pageScroller.isMoving, !self.isEditing, self.headerView.restGeometry != nil, !(self.controller?.search.isActive ?? false), !self.isShowingPaneNavigationContent else {
                return
            }
            let offset = self.pageScroller.offset
            let maxOffset = self.pageScroller.maxOffset
            if offset < -0.5 {
                self.pageScroller.play(.spring(target: 0.0, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
            } else if offset > maxOffset + 0.5 {
                self.pageScroller.play(.spring(target: maxOffset, spring: ScrollSpring(duration: 0.42, bounce: 0.0), velocity: 0.0))
            } else if case let .settle(target) = profileScrollSnap(offset: offset, velocity: 0.0, proposedTarget: offset, collapsedScroll: self.collapsedScroll, hiddenScroll: self.hiddenScroll, pinnedOffset: self.pinnedOffset(), maxOffset: maxOffset), abs(target - offset) > 0.5 {
                self.pageScroller.play(.spring(target: target, spring: ScrollSpring(duration: 0.45, bounce: 0.0), velocity: 0.0))
            }
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
