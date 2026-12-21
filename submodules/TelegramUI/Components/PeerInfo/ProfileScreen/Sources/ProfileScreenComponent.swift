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
import ChatSecurityAlertOverlay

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
    /// The initial data's mark files (`ProfileScreenInitialData.markFiles`): the header keeps them for its first layout.
    let markFiles: [Int64: TelegramMediaFile]

    init(context: AccountContext, peerId: EnginePeer.Id, isOpenedFromChat: Bool, data: PeerInfoScreenData?, presentationData: PresentationData, isContactForced: Bool, reaction: ProfileReactionState?, callEntries: [ProfileCallEntry], accountIsFromUS: Bool, translationSettings: TranslationSettings, storyListContext: PeerExpiringStoryListContext?, storyState: PeerExpiringStoryListContext.State?, markFiles: [Int64: TelegramMediaFile] = [:]) {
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
        self.markFiles = markFiles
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
        if Set(lhs.markFiles.keys) != Set(rhs.markFiles.keys) {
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
        /// My Profile's phone number while it is guarded: under the dust with an eye (`true`), or shown with a crossed eye
        /// (`false`). Nil: shown as it is.
        var phoneConcealed: Bool?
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
                if textContext.phoneConcealed == true {
                    handleSpoilers = true
                    var attributes = ProfileInfoCardView.valueAttributes(color: colors.value)
                    attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.Spoiler)] = true as NSNumber
                    valueText = NSAttributedString(string: phone, attributes: attributes)
                }
            case let .username(main, additional):
                // Today's username (`PeerInfoProfileItems.swift:199-230`, `textColor: .accent`): in the accent colour, as
                // the links and the "also @…" mentions under it are.
                label = strings.Profile_Username
                value = "@\(main)"
                valueText = NSAttributedString(string: value, attributes: ProfileInfoCardView.valueAttributes(color: colors.accentAction))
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
            if case .phone = row, let concealed = textContext.phoneConcealed {
                icon = concealed ? .reveal : .conceal
                iconAccessibilityLabel = concealed ? strings.Profile_ShowPhoneNumber : strings.Profile_HidePhoneNumber
            } else if interaction.iconAction == .showQrCode {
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
                accessibilityLabel: label.isEmpty || textContext.phoneConcealed == true && rowId == "phone" ? label : "\(label), \(value)",
                accessibilityMoreLabel: strings.Common_More,
                iconAccessibilityLabel: iconAccessibilityLabel
            )
            if case .phone = row, textContext.phoneConcealed == true {
                cardRow.spoilerDust = true
            }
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

    final class View: UIView, LensTransitionMorphLifting, ProfilePageCoreHost {
        /// The page every profile-like screen shares (`ProfilePageCore`): its views and state, the header's pass, the
        /// page's motion. This view hosts it with the profile's own content: buttons, cards, tabs.
        let core: ProfilePageCore
        /// The page's subviews lifted for menus closing into them (`liftForClosingMorph`): each one's count of closes
        /// and its own z-position.
        private var morphLifts: [ObjectIdentifier: (count: Int, zPosition: CGFloat)] = [:]
        private var pageScroller: ProfilePageScroller {
            return self.core.pageScroller
        }
        private var pageContentView: ProfilePageContentView {
            return self.core.pageContentView
        }
        private var photoView: ProfilePhotoView {
            return self.core.photoView
        }
        private var screenCornerRadius: CGFloat {
            get {
                return self.core.screenCornerRadius
            }
            set {
                self.core.screenCornerRadius = newValue
            }
        }
        private var topDimmingView: ProfileTopDimmingView {
            return self.core.topDimmingView
        }
        private(set) var isOverPhoto: Bool {
            get {
                return self.core.isOverPhoto
            }
            set {
                self.core.isOverPhoto = newValue
            }
        }
        private var didDecideInitialExpansion: Bool {
            get {
                return self.core.didDecideInitialExpansion
            }
            set {
                self.core.didDecideInitialExpansion = newValue
            }
        }
        private var photoCanExpand: Bool {
            get {
                return self.core.photoCanExpand
            }
            set {
                self.core.photoCanExpand = newValue
            }
        }

        /// The chat's expansion takes the photo path while the photo shows (Decision 11's open, Review Focus 5).
        var expansionPath: ExpansionPath {
            return self.motion.value(.expand) > 0.5 ? .photo : .origin
        }
        private var ownGlass: PeerInfoNavigationGlass {
            get {
                return self.core.ownGlass
            }
            set {
                self.core.ownGlass = newValue
            }
        }
        private var barGlass: PeerInfoNavigationGlass {
            guard self.isOverPhoto else {
                return self.ownGlass
            }
            // Dark keys on lightened glass over a light photo, white ones over the rest.
            return self.photoView.currentPageTopLightness().underKeys ? .lightTinted(UIColor(white: 1.0, alpha: 0.3)) : .tinted(UIColor(white: 0.0, alpha: 0.1))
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
        private var backdropView: ProfileBackdropView {
            return self.core.backdropView
        }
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
        private var headerView: ProfileHeaderView {
            return self.core.headerView
        }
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
        private var storyListContext: PeerExpiringStoryListContext? {
            get {
                return self.core.storyListContext
            }
            set {
                self.core.storyListContext = newValue
            }
        }
        private var storyListDisposable: Disposable? {
            get {
                return self.core.storyListDisposable
            }
            set {
                self.core.storyListDisposable = newValue
            }
        }
        private(set) var storyListState: PeerExpiringStoryListContext.State? {
            get {
                return self.core.storyListState
            }
            set {
                self.core.storyListState = newValue
            }
        }
        private var storyRing: ProfileStoryRing? {
            get {
                return self.core.storyRing
            }
            set {
                self.core.storyRing = newValue
            }
        }
        private var avatarActions: ProfileAvatarActions? {
            get {
                return self.core.avatarActions
            }
            set {
                self.core.avatarActions = newValue
            }
        }
        private var isLoadingStories: Bool {
            get {
                return self.core.isLoadingStories
            }
            set {
                self.core.isLoadingStories = newValue
            }
        }
        /// Today's fling hand-off: a released glide that ends at the tabs' pin hands its velocity to the open tab
        /// (`pageMotionEnded`); a programmatic scroll does not.
        private var handsOffAtMotionEnd = false
        private var paneParams: PaneParams?
        private var isUpdating: Bool {
            get {
                return self.core.isUpdating
            }
            set {
                self.core.isUpdating = newValue
            }
        }
        private var hasGradient: Bool {
            get {
                return self.core.hasGradient
            }
            set {
                self.core.hasGradient = newValue
            }
        }
        /// The tabs pinned under the bar (the content they cover fades; a standard profile's page turns plain), back once
        /// below half the band (`PeerInfoPaneSetLatch`, the bar keys' points).
        private var pinnedLatch = PeerInfoPaneSetLatch()
        private var areTabsPinned = false
        /// The layout that applies the switch animates the bar's glass.
        private var isSwitchingLook = false
        /// Edit mode's switch (`beginEditing`, `endEditing`): its layout fades the bar's glass to the look, the standard one
        /// in edit mode, over the switch's dissolve.
        private var isSwitchingEditMode = false
        /// The docked title's room beside each of the open tab's two key sets (`ProfileBarKeys.titleRoomInsets`), and the
        /// one its place follows now (`syncTitleDock`).
        private var titleDockInsets: (normal: ProfileTitleRoomInsets, expanded: ProfileTitleRoomInsets)?
        private var appliedTitleDockInsets: ProfileTitleRoomInsets?
        /// The look the last layout out of edit mode applied, and the one the rest page's views keep in edit mode (taken as
        /// it opens, before the photo's collapse): they fade out in what they showed, the standard look over the photo or
        /// a collapsed header, the profile's colours at rest.
        private var appliedRestLook: ProfileLook = .standard
        private var editLeavingLook: ProfileLook?
        /// Set around the pin to an initial pane: a switch it causes applies at once (nothing fades on opening).
        private var switchesLookAtOnce = false
        /// The strip's glass tint stepping to the switch's (`ProfileGlassFade`).
        private var stripTintFade: ProfileGlassFade?
        /// The page's gradient in the look shown now (nil: the standard look), for the strip's tint as it moves.
        private var shownGradient: ProfileGradient?
        /// The header's colours over a standard page (`ProfileColorExtent.header`): the core's views, which its pass moves
        /// and fades with the scroll; this layout places them (`updateHeaderColor`).
        private var headerColorView: ProfileHeaderColorView? {
            get {
                return self.core.headerColorView
            }
            set {
                self.core.headerColorView = newValue
            }
        }
        private var isHeaderColorShown: Bool {
            get {
                return self.core.isHeaderColorShown
            }
            set {
                self.core.isHeaderColorShown = newValue
            }
        }
        private var headerColorGradient: ProfileGradient? {
            get {
                return self.core.headerColorGradient
            }
            set {
                self.core.headerColorGradient = newValue
            }
        }
        private var headerColorFade: ProfileHeaderColorFade? {
            get {
                return self.core.headerColorFade
            }
            set {
                self.core.headerColorFade = newValue
            }
        }
        private var photoOpensIntoStandardPage: Bool {
            get {
                return self.core.photoOpensIntoStandardPage
            }
            set {
                self.core.photoOpensIntoStandardPage = newValue
            }
        }
        /// The middle of the header colours' edge in the page (`ProfileHeaderColorFade.middleY`) while the profile is
        /// coloured in its header only, in either look; nil otherwise.
        private var headerColorEdgeMiddleY: CGFloat?
        /// The header's colours have left the bar as the page scrolled: the header shows the standard look
        /// (`ProfileHeaderColorLatch`).
        private var headerColorLatch = ProfileHeaderColorLatch()
        private var appliedHeaderColorHasLeft = false
        /// What the layout shows: set by the switch, so a layout between the latch and its dispatched switch keeps the look.
        private var shownHeaderColorHasLeft = false

        /// How much of a coloured profile its colours paint: the header alone.
        static var colorExtent: ProfileColorExtent {
            return .header
        }
        private var pocketView: EdgeEffectView {
            return self.core.pocketView
        }
        private var pocketHeight: CGFloat {
            get {
                return self.core.pocketHeight
            }
            set {
                self.core.pocketHeight = newValue
            }
        }
        private var collapsedScroll: CGFloat {
            get {
                return self.core.collapsedScroll
            }
            set {
                self.core.collapsedScroll = newValue
            }
        }
        private var hiddenScroll: CGFloat {
            get {
                return self.core.hiddenScroll
            }
            set {
                self.core.hiddenScroll = newValue
            }
        }
        /// The bar's height in the last layout: the band the collapsed header hides.
        private var navigationHeight: CGFloat = 0.0
        private var cardColorAtScreenY: ((CGFloat) -> UIColor)? {
            get {
                return self.core.cardColorAtScreenY
            }
            set {
                self.core.cardColorAtScreenY = newValue
            }
        }
        private var clubCardNight: ProfileClubNightBox {
            return self.core.clubCardNight
        }
        private var lastCardResampleScroll: CGFloat {
            get {
                return self.core.lastCardResampleScroll
            }
            set {
                self.core.lastCardResampleScroll = newValue
            }
        }
        /// The tabs' islands show the cards' colours through portals of this screen-fixed view (`PeerInfoIslandView`), as
        /// chat bubbles show the wallpaper; `islandSourceLook` is the look its colours were drawn for.
        private var islandSourceView: PortalSourceView?
        private let islandSourceGradient = CAGradientLayer()
        private var islandSourceKey: (look: ProfileLook, height: CGFloat, colors: [UIColor])?
        private var cardResample: ProfileCardResampleCache {
            get {
                return self.core.cardResample
            }
            set {
                self.core.cardResample = newValue
            }
        }

        /// The chat's expansion has the header's views: the page's layout is held until they come back.
        private(set) var isLentToExpansion = false
        /// The loan stopped a release's motion (a settle, a stretch's or an end overscroll's return) where it was.
        private var loanStoppedHeldMotion = false
        /// The page's offset when its header views were lent: the header cannot follow the page while they are away, so
        /// the page waits there until they come back (as today's `contentOffsetWhenLent`).
        private var contentOffsetWhenLent: CGFloat?
        private var ignoreScrolling: Bool {
            get {
                return self.core.ignoreScrolling
            }
            set {
                self.core.ignoreScrolling = newValue
            }
        }
        private var motion: ProfileMotion {
            return self.core.motion
        }
        private var motionDriver: ProfileMotionDriver {
            return self.core.motionDriver
        }
        private var pull: ProfilePull? {
            get {
                return self.core.pull
            }
            set {
                self.core.pull = newValue
            }
        }
        private var lastPullRaw: CGFloat {
            get {
                return self.core.lastPullRaw
            }
            set {
                self.core.lastPullRaw = newValue
            }
        }
        private var didDragSinceTouchDown: Bool {
            get {
                return self.core.didDragSinceTouchDown
            }
            set {
                self.core.didDragSinceTouchDown = newValue
            }
        }
        private var pullHapticPrepared: Bool {
            get {
                return self.core.pullHapticPrepared
            }
            set {
                self.core.pullHapticPrepared = newValue
            }
        }
        private var isPhotoExpanded: Bool {
            get {
                return self.core.isPhotoExpanded
            }
            set {
                self.core.isPhotoExpanded = newValue
            }
        }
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
        private var avatarUpload: (image: UIImage, mode: ProfileAvatarEditMode, progress: ProfileAvatarUploadProgress?)? {
            get {
                return self.core.avatarUpload
            }
            set {
                self.core.avatarUpload = newValue
            }
        }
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
        private var restColors: (name: UIColor, status: UIColor, glassTint: UIColor?)? {
            get {
                return self.core.restColors
            }
            set {
                self.core.restColors = newValue
            }
        }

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
        /// My Profile's phone number shown by its eye; hidden again whenever the guard starts.
        private var phoneRevealed = false
        /// My Profile's phone number is guarded (dust and an eye) while a call is in progress or the screen is recorded or
        /// mirrored, as the Telegram Notifications chat is (`chatSecurityAlertRequired`).
        private var phoneGuardActive = false
        private var phoneGuardDisposable: Disposable?
        private(set) var snapshot: ProfileSnapshot? {
            get {
                return self.core.snapshot
            }
            set {
                self.core.snapshot = newValue
            }
        }

        override init(frame: CGRect) {
            self.core = ProfilePageCore()
            self.buttonsView = ProfileActionButtonsView()
            self.infoCardView = ProfileInfoCardView()

            super.init(frame: frame)

            self.core.host = self

            // The gifts' gesture (slice 8a, F §4.2): after the edge's swipe-back, before the page's scroll (the core's).
            self.core.wireGifts(on: self)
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
            // The page core's views (the backdrop, the page, the photo, the dimming, the content host, the header, the
            // pocket); the search's hosts above the page; the profile's buttons and cards in the content host, under the
            // pocket.
            self.core.install(in: self)
            self.searchContentHost.isUserInteractionEnabled = false
            self.addSubview(self.searchContentHost.view)
            self.addSubview(self.searchBarHost.view)
            self.pageContentView.insertSubview(self.buttonsView, belowSubview: self.pocketView)
            self.pageContentView.insertSubview(self.infoCardView, belowSubview: self.pocketView)
            self.pageContentView.insertSubview(self.sectionStackView, belowSubview: self.pocketView)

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
                guard let self else {
                    return
                }
                if id == "phone", self.phoneConcealment != nil {
                    self.phoneRevealed.toggle()
                    self.state?.updated(transition: .easeInOut(duration: 0.2))
                    return
                }
                guard let action = self.infoInteractions[id]?.iconAction else {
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
            self.phoneGuardDisposable?.dispose()
        }

        func update(component: ProfileScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            return self.layoutGate.layOut {
                return self.layOutPage(component: component, availableSize: availableSize, state: state, environment: environment, transition: transition)
            }
        }

        private func layOutPage(component: ProfileScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.core.headerView.markFiles.merge(component.markFiles, uniquingKeysWith: { _, new in new })
            self.core.context = component.context
            self.core.presentationData = component.presentationData
            self.core.peer = component.data?.peer
            self.core.peerId = component.peerId
            self.state = state
            self.controller = environment[EnvironmentType.self].value.controller() as? ProfileScreen
            self.core.controller = self.controller
            // The status bar's style waits for the page's layout to end (`ProfileScreen.applyStatusBarStyle`).
            self.controller?.isPageLayingOut = { [weak self] in
                return !(self?.layoutGate.shouldRelayOutNow() ?? true)
            }
            self.core.subscribeToStoriesIfNeeded(storyListContext: component.storyListContext, storyState: component.storyState, isSelf: component.peerId == component.context.account.peerId)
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
                self.snapshot = ProfileSnapshot(data: data, context: context, presentationData: component.presentationData, isOpenedFromChat: component.isOpenedFromChat, sharedMediaFromForumTopic: self.controller?.sharedMediaFromForumTopic, videoCallsEnabled: availableSize.width > 320.0, callEntries: component.callEntries, reaction: component.reaction, accountIsFromUS: component.accountIsFromUS, thread: self.controller?.actionEnvironment.thread, channelBoostLevel: self.controller?.actionEnvironment.channelBoostStatus?.level, isMyProfile: data.peer?.id == context.account.peerId && profileEntryIsMyProfile(self.controller?.entry ?? .generic), canTranslateText: { text in
                    return canTranslateText(context: context, text: text, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: false, ignoredLanguages: translationSettings.ignoredLanguages).canTranslate
                })
            } else {
                self.snapshot = nil
            }
            if self.avatarUpload?.mode == .custom {
                self.snapshot?.editPhoto.isUploadingCustom = true
            }
            // The pattern behind the avatar: only on a coloured page (a profile colour or a collectible), as today's cover.
            self.core.updateHeaderPattern(peer: component.data?.peer, isSuspiciousPeer: (component.data?.cachedData as? CachedUserData)?.isSuspiciousPeer ?? false)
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
            // Whether the photo is open, before the look, which turns standard over it: the photo-path open lays out once,
            // already expanded, and is lent to the chat's expansion before any other layout, so a look taken before this
            // kept the buttons, the island and the pills in the profile's colours over the photo for the whole expansion,
            // and they snapped as it landed (the user, 2026-12-04).
            self.settlePhotoExpansion(component: component, availableSize: availableSize, safeInsets: environment.safeInsets)
            var look = profileShownLook(self.snapshot?.look ?? .standard, tabsPinned: self.areTabsPinned, onChatTab: self.shownPaneIsChat)
            // A profile coloured in its header only turns standard once its colours have left the bar as the page
            // scrolled (`updateHeaderColorLook`): the bar, the title, the status bar and what is left of the colours.
            // So does it with the photo open: the photo fades into the standard page, as a standard profile's; the switch
            // runs as the photo starts to open or close (`pageCorePhotoNeedsUpdate`).
            if View.colorExtent == .header && (self.shownHeaderColorHasLeft || self.isPhotoExpanded || profilePhotoIsOver(expand: self.motion.value(.expand))) {
                look = .standard
            }
            if self.isEditing, let editLeavingLook = self.editLeavingLook {
                look = editLeavingLook
            } else if !self.isEditing {
                self.appliedRestLook = look
            }
            // The page under the header (its backdrop, the cards, the tabs): the standard look when only the header is
            // coloured (`ProfileColorExtent.header`), so it also turns plain while pinned, as a standard profile's.
            let pageLook = profilePageLook(look, extent: View.colorExtent)
            let pageIsPlain = profilePageIsPlain(look: pageLook, tabsPinned: self.areTabsPinned)
            // The photo opens into the standard page (a standard profile's, a header-only coloured one's). A page coloured
            // whole keeps today's look over the photo, over its tail into the gradient.
            self.photoOpensIntoStandardPage = pageLook == .standard
            let pageColor = pageIsPlain ? theme.list.plainBackgroundColor : theme.list.blocksBackgroundColor
            // The header's gradient (its texts, buttons, pills, the pocket under the bar), and the page's.
            let gradient: ProfileGradient?
            if case let .colorful(colors) = look {
                gradient = ProfileGradient(colors)
            } else {
                gradient = nil
            }
            let pageGradient: ProfileGradient? = pageLook == look ? gradient : nil
            // Edit mode shows the standard look, a coloured profile's too: its colours are the regular view's (the user,
            // 2026-12-04), as today's profile, whose edit mode has no cover. What edit mode shows of the look takes it: the
            // bar (its glass, keys and the status bar) and the soft edge under it; the header's colours leave below. The
            // rest page's views that leave in edit mode's switch (the titles, the buttons, the island, the pills) keep the
            // look they showed (`editLeavingLook`): the standard one turned them light in the switch's first frame at
            // rest, the colours purple from the open photo.
            let barGradient: ProfileGradient? = self.isEditing ? nil : gradient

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
                // The look over the photo, before the colours and the bar's glass are built: the photo-path open lays out
                // once, already expanded, and is lent before any pass.
                self.isOverPhoto = profilePhotoIsOver(expand: self.motion.value(.expand))
                let content = profileContent(snapshot)
                let cardWidth = max(0.0, bandWidth - ProfileHeaderMetrics.cardHorizontalInset * 2.0)
                let cardColors: ProfileInfoCardView.Colors
                let cardBackground: (CGFloat, CGFloat) -> UIColor
                if let gradient = pageGradient, let style = profileCardStyle(pageLook) {
                    cardColors = ProfileInfoCardView.Colors(label: UIColor(style.label), value: UIColor(style.value), extra: UIColor(style.label), accentAction: UIColor(style.actionColor(isDestructive: false)), destructiveAction: UIColor(style.actionColor(isDestructive: true)), icon: UIColor(style.value), separator: UIColor(white: 1.0, alpha: style.separatorAlpha), highlight: UIColor(white: 1.0, alpha: 0.1), linkHighlight: UIColor(white: 1.0, alpha: 0.2))
                    // The gradient is fixed to the screen: a card's colour is the one under it on screen now; the per-scroll
                    // pass re-samples it as the card moves (`resampleCardBackgrounds`).
                    // In the club the backdrop under the cards is the dimmed one (the user's report of 2026-11-13).
                    let clubNight = self.clubCardNight
                    let colorCache = self.core.cardColorCache
                    let colorAtScreenY: (CGFloat) -> UIColor = { y in
                        return colorCache.color(style.cardColor(over: profileClubDimmed(gradient.color(atY: y), night: clubNight.value)))
                    }
                    // The tabs below the cards: no background of their own (the gradient shows through), the cards' text.
                    self.controller?.setPaneLook(.colored(ProfilePaneColors(value: cardColors.value, label: cardColors.label, accent: cardColors.accentAction, destructive: cardColors.destructiveAction, separator: cardColors.separator, highlight: cardColors.highlight, card: UIColor(style.cardColor(over: gradient.bottom)))))
                    self.cardColorAtScreenY = colorAtScreenY
                    // The tabs' islands: the same colours, sampled down to the gradient's edge stop (flat below it).
                    let steps = 24
                    let locations = (0 ... steps).map { ProfileGradient.edgeY * CGFloat($0) / CGFloat(steps) }
                    self.updateIslandSource(look: pageLook, colors: locations.map(colorAtScreenY), locations: locations, size: availableSize, transition: transition)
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
                        self.updateIslandSource(look: pageLook, colors: locations.map { _ in theme.list.itemBlocksBackgroundColor }, locations: locations, size: availableSize, transition: transition)
                    }
                    self.controller?.setPaneLook(.standard)
                    cardColors = ProfileInfoCardView.Colors(label: theme.list.itemSecondaryTextColor, value: theme.list.itemPrimaryTextColor, extra: theme.list.itemSecondaryTextColor, accentAction: theme.list.itemAccentColor, destructiveAction: theme.list.itemDestructiveColor, icon: theme.list.itemAccentColor, separator: theme.list.itemBlocksSeparatorColor, highlight: theme.list.itemHighlightedBackgroundColor, linkHighlight: theme.list.itemAccentColor.withAlphaComponent(0.2))
                    let cellColor = theme.list.itemBlocksBackgroundColor
                    cardBackground = { _, _ in
                        return cellColor
                    }
                }

                if self.phoneGuardDisposable == nil, snapshot.rowContext.isMyProfile {
                    self.phoneGuardDisposable = (chatSecurityAlertRequired(appCallActive: component.context.sharedContext.hasOngoingCall.get())
                    |> deliverOnMainQueue).startStrict(next: { [weak self] isRequired in
                        guard let self, self.phoneGuardActive != isRequired else {
                            return
                        }
                        self.phoneGuardActive = isRequired
                        // Each new call or recording hides the number again.
                        self.phoneRevealed = false
                        DispatchQueue.main.async { [weak self] in
                            self?.state?.updated(transition: .easeInOut(duration: 0.2))
                        }
                    })
                }

                var ownerIsPremium = false
                if case let .user(user) = component.data?.peer {
                    ownerIsPremium = user.isPremium
                }
                var textContext = RowTextContext(
                    ownerIsPremium: ownerIsPremium,
                    noteEntities: (component.data?.cachedData as? CachedUserData)?.note?.entities ?? [],
                    viewerIsPremium: component.context.isPremium,
                    expandedRowIds: self.expandedRowIds,
                    phoneConcealed: snapshot.rowContext.isMyProfile ? self.phoneConcealment : nil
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
                    let isColored = pageGradient != nil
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
                    color: pageGradient != nil ? cardColors.label : theme.list.itemSecondaryTextColor,
                    dateTimeFormat: component.presentationData.dateTimeFormat
                )
                var botRowsContext = ProfileBotRowsContext(
                    context: component.context,
                    theme: theme,
                    strings: environment.strings,
                    colors: cardColors,
                    fontSize: component.presentationData.listsFontSize.itemListBaseFontSize,
                    commentColor: pageGradient != nil ? cardColors.label : theme.list.freeTextColor,
                    commentFontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize,
                    botName: component.data?.peer?.compactDisplayTitle ?? "",
                    tonBalance: botBalances.ton,
                    starsBalance: botBalances.stars
                )
                if snapshot.group != nil || snapshot.channel != nil, let data = component.data {
                    // A group's or a channel's Balance (both revenues as one label), a group's short list (slice 5a).
                    let tonState = data.revenueStatsState.map { (current: $0.balances.currentBalance.amount.value, overall: $0.balances.overallRevenue.amount.value) }
                    let starsState = data.starsRevenueStatsState.map { (current: $0.balances.currentBalance.amount, overall: $0.balances.overallRevenue.amount) }
                    botRowsContext.peerBalance = ProfileScreenComponent.peerBalanceText(ton: tonState, stars: starsState, fontSize: component.presentationData.listsFontSize.itemListBaseFontSize, color: pageGradient != nil ? cardColors.label : theme.list.itemSecondaryTextColor, dateTimeFormat: component.presentationData.dateTimeFormat)
                    if case let .shortList(_, members) = data.members {
                        botRowsContext.members = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    }
                    botRowsContext.enclosingPeer = data.peer
                    botRowsContext.presentationData = component.presentationData
                    botRowsContext.isColored = pageGradient != nil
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
                            if let item = self.directMessagesCardRow(id: "directMessagesCard", contents: &botRowContents, theme: theme, cardColors: cardColors, isColored: pageGradient != nil) {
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
                        rowTheme = profileCardTheme(base: theme, colors: cardColors, isColored: pageGradient != nil)
                        self.personalChannelRowTheme = (theme, cardColors, rowTheme)
                    }
                    let subscribers = personalChannel.subscriberCount.flatMap { environment.strings.Conversation_StatusSubscribers(Int32($0)) }
                    // Its section title sits over the header's colours while it is the first card (no leading card above
                    // it) under a coloured header over a standard page: white, as the header's ink, until the header's
                    // look turns standard (the latch, the photo), its colour animating with that switch.
                    let titleColor: UIColor? = gradient != nil && pageGradient == nil && leadingCards.isEmpty ? .white : nil
                    leadingCardHeights.append(view.measure(content: ProfilePersonalChannelCardView.Content(context: component.context, data: personalChannel, title: environment.strings.Profile_PersonalChannelSectionTitle, subscribers: subscribers, presentationData: component.presentationData, rowTheme: rowTheme, colors: cardColors, titleColor: titleColor), width: cardWidth, transition: transition))
                } else if let view = self.personalChannelCardView {
                    self.personalChannelCardView = nil
                    view.removeFromSuperview()
                }
                // The collapsed title's room between the bar's keys: the wider of the open tab's two key sets (J
                // `9fb76143c7`), the keys the bar shows (`barKeys.update`'s flags, Post Story too), measured
                // (`ProfileBarKeys.titleRoomInsets`, as Settings v2's); on iPhone Duo the bar's column takes the icons.
                let titleSets = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: self.paneContainer?.currentPaneKey, isSelecting: self.controller?.selection.isSelectingItems ?? false, hasSavedMessageTags: component.data?.hasSavedMessageTags ?? false, canEdit: snapshot.canEdit && !self.isEditing, isEditing: self.isEditing, isReordering: self.controller?.selection.isReordering ?? false, canEditBotPreviews: self.canEditBotPreviews, canPostStories: self.canPostStories, isOwnStories: self.isOwnStories))
                let titleRowButtonCount = peerInfoNavigationTitleRowButtonCount(titleSets, iconsInSideColumn: environment.sideColumnNavigationButtonFrame != nil)
                // The title's size keeps to the narrower room of the two sets (the core's `titleRoomWidth`); its place
                // follows the set the bar shows (`syncTitleDock`), so it moves back to the band's centre once the tabs pin
                // and the page's keys leave (the user, 2026-12-04).
                let normalTitleInsets = ProfileBarKeys.titleRoomInsets(rightKeys: titleSets.normal.right, strings: environment.strings, iconsInSideColumn: environment.sideColumnNavigationButtonFrame != nil, trailingInset: environment.navigationBarTrailingButtonsInset)
                let expandedTitleInsets = ProfileBarKeys.titleRoomInsets(rightKeys: titleSets.expanded.right, strings: environment.strings, iconsInSideColumn: environment.sideColumnNavigationButtonFrame != nil, trailingInset: environment.navigationBarTrailingButtonsInset)
                self.titleDockInsets = (normalTitleInsets, expandedTitleInsets)
                let titleRoomInsets = ProfileTitleRoomInsets(left: max(normalTitleInsets.left, expandedTitleInsets.left), right: max(normalTitleInsets.right, expandedTitleInsets.right))
                // The header (`ProfilePageCore.layOutHeader`): its layout, colours and rest geometry; the cards and the
                // buttons below take its frames.
                guard let header = self.core.layOutHeader(ProfilePageHeaderInput(
                    size: availableSize,
                    rowCenterY: rowCenterY,
                    bandInsets: bandInsets,
                    bandMinX: bandMinX,
                    bandWidth: bandWidth,
                    snapshot: snapshot,
                    cardRowHeights: infoRowHeights,
                    leadingCardHeights: leadingCardHeights,
                    reservesButtonsBand: !snapshot.isMyProfile,
                    look: look,
                    gradient: gradient,
                    theme: theme,
                    strings: environment.strings,
                    hasPhoto: hasPhoto,
                    titleRowButtonCount: titleRowButtonCount,
                    titleRoomInsets: titleRoomInsets,
                    deviceMetrics: environment.deviceMetrics,
                    statusBarHeight: environment.statusBarHeight,
                    reachesScreenTop: !(environment.controller()?._presentedInModal ?? false),
                    headerPeer: component.data?.savedMessagesPeer ?? component.data?.peer
                ), transition: transition) else {
                    return availableSize
                }
                // The docked title's place beside the keys the bar shows (the header laid it out beside the wider set).
                self.syncTitleDock()
                let layout = header.layout
                let ink = header.ink
                let collapsedScroll = header.collapsedScroll
                let hiddenScroll = header.hiddenScroll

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
                // The header's colours over a standard page: down to a blurred edge behind the first card (the leading
                // cards come first, then the info card; without either, where the section stack's first card goes).
                var firstCardMinY = layout.leadingCardFrames.first?.minY ?? layout.cardFrame?.minY ?? layout.buttonFrames.first.map { $0.minY + ProfileHeaderMetrics.cardBelowButtonsTop } ?? layout.contentBottom
                // The personal channel's card, when it comes first, from its card under its section title: the colours
                // reach into the channel's block as they reach into a first info card (the user, 2026-12-01), where from
                // the title's top they were gone behind it.
                if leadingCards.isEmpty, let view = self.personalChannelCardView, let frame = layout.leadingCardFrames.first, layout.leadingCardFrames.count == 1 {
                    firstCardMinY = frame.minY + view.cardMinY
                }
                let headerColorFade = ProfileHeaderColorFade(firstCardMinY: firstCardMinY)
                // None in edit mode, which shows the standard look (`barGradient`): the colours leave with its switch
                // (`animateEditSwitchHeaderColor`), and the look's latch is not read.
                if View.colorExtent == .header, case .colorful = snapshot.look, !snapshot.isMediaOnly, !self.isEditing {
                    self.headerColorEdgeMiddleY = headerColorFade.middleY
                } else {
                    self.headerColorEdgeMiddleY = nil
                }
                // From the profile's own colours, in either look: once the header has turned standard the colours only
                // scroll away under the bar, and come back with the page (no fade of their own; a chat tab's reveal fades
                // them with the backdrop).
                var ownGradient: ProfileGradient?
                if case let .colorful(colors) = snapshot.look, !snapshot.isMediaOnly {
                    ownGradient = ProfileGradient(colors)
                }
                // The pattern's icons keep taking their tint from the colours in edit mode too, as it fades out over them
                // (`applyHeaderPattern`): from white they turned light for its 0.2 s (Settings v2, the user, 2026-12-04).
                self.headerColorGradient = ownGradient
                let laidOutGradient = self.isEditing ? nil : ownGradient
                self.headerColorFade = View.colorExtent == .header && laidOutGradient != nil ? headerColorFade : nil
                self.updateHeaderColor(gradient: View.colorExtent == .header ? laidOutGradient : nil, fade: headerColorFade, width: availableSize.width, transition: self.isSwitchingLook ? transition : .immediate)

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
                    let footerStyle = ProfileSectionStackView.FooterStyle(color: pageGradient != nil ? cardColors.label : theme.list.freeTextColor, fontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize, linkHighlightColor: cardColors.linkHighlight)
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
                        self.syncTitleDock()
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
                        self.syncTitleDock()
                    }
                }

                // Every page can scroll to a release's stop, as the prototype's (`profileContentHeight`).
                contentHeight = profileContentHeight(contentBottom: contentBottom, panesMaxY: panesMaxY, viewportHeight: availableSize.height, collapsedScroll: collapsedScroll, hiddenScroll: hiddenScroll)

                self.headerView.isHidden = false
                self.buttonsView.isHidden = false

                // Edit mode (slice 3a, Decision 2): the avatar at rest, the fields at the name's place, the edit cards
                // after them; the rest of the page hidden under them.
                if self.isEditing, let session = self.editSession {
                    let editBottom = self.layOutEditing(component: component, snapshot: snapshot, session: session, theme: theme, strings: environment.strings, nameTop: self.headerView.nameRestFrame.minY, bandMinX: bandMinX, cardWidth: cardWidth, cardColors: cardColors, cardBackground: cardBackground, isColored: pageGradient != nil, transition: transition)
                    contentHeight = max(availableSize.height, editBottom + ProfileHeaderMetrics.contentBottomSpacing)
                } else {
                    self.removeEditViews()
                }
                self.applyRestVisibility()
                self.applyPinnedContentAlpha(transition: .immediate)
            } else {
                self.headerView.restGeometry = nil
                self.isHeaderColorShown = false
                self.headerColorEdgeMiddleY = nil
                self.headerColorGradient = nil
                self.headerColorFade = nil
                self.core.applyHeaderColorPresence(transition: .immediate)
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
            (self.isSwitchingLook ? transition : .immediate).setBackgroundColor(view: self, color: pageGradient.flatMap { UIColor($0.bottom) } ?? pageColor)
            // The soft edge: F's 172 pt band with its erfc edge at 108 pt (σ 18), rebased on the row centre: opaque to
            // R − 14, half at R + 22, clear by R + 58; the page's top colour at 85 %. Taller by the reach over pinned tabs
            // (`profilePocketPinnedExtension`), which the pass keeps above the screen until they pin.
            self.core.pocketPinnedExtension = profilePocketPinnedExtension(rowCenterY: rowCenterY, navigationHeight: environment.navigationHeight, hasPinnableTabs: self.paneParams != nil && self.appliedNavigationContentNode == nil)
            self.pocketHeight = rowCenterY + ProfileCollapseMetrics.pocketBottomOffset + self.core.pocketPinnedExtension
            self.navigationHeight = environment.navigationHeight
            // Applied with the reveal below (`applyChatWallpaperReveal`), which fades it on a pinned chat tab.
            self.pageLayoutSize = availableSize
            // A header-only coloured profile's pocket is the standard page's, tinted only once its colours have left
            // (`pocketTintPresence`).
            if self.headerColorFade != nil, self.headerColorGradient != nil {
                self.pocketContent = (pageColor, CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: self.pocketHeight)))
            } else {
                self.pocketContent = (barGradient.flatMap { UIColor($0.top) } ?? pageColor, CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: self.pocketHeight)))
            }
            transition.setFrame(view: self.backdropView, frame: CGRect(origin: CGPoint(), size: availableSize))
            self.backdropView.update(size: availableSize, look: pageLook, pageColor: pageColor, transition: self.isSwitchingLook ? transition : .immediate)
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
                    self.core.pocketScreenFixedView = nil
                    self.chatWallpaper = nil
                }
            }
            // The page's backdrop and everything painted in its colour give way to the chat tabs' wallpaper on a pinned
            // chat tab: over the pin's switch (0.3 s), at once while a swipe drives it.
            let reveal = self.currentChatWallpaperReveal()
            let revealFrom = self.chatRevealLatch.applied
            self.applyChatWallpaperReveal(reveal, transition: self.isSwitchingLook ? transition : self.chatRevealTransition(to: reveal))

            self.core.applyLookGlass(gradient: barGradient)
            self.shownGradient = pageGradient
            if let controller = environment.controller() as? ProfileScreen {
                if self.isSwitchingLook && !transition.animation.isImmediate {
                    controller.fadeAppearance(to: self.barGlass, duration: ProfileScreenComponent.lookSwitchDuration, readaptsGlass: profileLookSwitchReadaptsGlass(pageIsPlain: pageIsPlain, revealFrom: revealFrom, revealTo: reveal))
                } else if self.isSwitchingEditMode && controller.didAppear {
                    // A coloured profile's glass turns plain as edit mode opens and back as it closes, over the switch's
                    // dissolve, not in one frame.
                    controller.fadeAppearance(to: self.barGlass, duration: View.editSwitchDuration, readaptsGlass: true)
                } else {
                    controller.updateAppearance(glass: self.barGlass, animated: false)
                }
            }

            let contentSize = CGSize(width: availableSize.width, height: contentHeight)
            self.core.setContentSize(contentSize)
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
                    self.core.setEditOffset(maxOffset, transition: transition)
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
            self.core.pageMotion.apply(afterLayout: true)

            return availableSize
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



        private var musicIslandView: ProfileMusicIslandView? {
            get {
                return self.core.musicIslandView
            }
            set {
                self.core.musicIslandView = newValue
            }
        }
        private var balancePillView: ProfileHeaderPillView? {
            get {
                return self.core.balancePillView
            }
            set {
                self.core.balancePillView = newValue
            }
        }
        private var departingMusicIslandView: ProfileMusicIslandView? {
            get {
                return self.core.departingMusicIslandView
            }
            set {
                self.core.departingMusicIslandView = newValue
            }
        }
        private var musicIslandFadeGeneration: Int {
            get {
                return self.core.musicIslandFadeGeneration
            }
            set {
                self.core.musicIslandFadeGeneration = newValue
            }
        }

        private var contentShiftSnapshot: (views: [(view: UIView, superview: UIView?, minY: CGFloat)], offset: CGFloat)? {
            get {
                return self.core.contentShiftSnapshot
            }
            set {
                self.core.contentShiftSnapshot = newValue
            }
        }




        // The music's dance and the club (slice 8c): one ticker on the page's clock steps the pulse and the club channel
        // and writes the dance's views; it never relayouts the page (8b review I2).
        private var musicPulse: ProfileMusicPulseSource? {
            get {
                return self.core.musicPulse
            }
            set {
                self.core.musicPulse = newValue
            }
        }
        private var musicTicker: ProfileMotionTicker? {
            get {
                return self.core.musicTicker
            }
            set {
                self.core.musicTicker = newValue
            }
        }
        private var club: (value: CGFloat, velocity: CGFloat) {
            get {
                return self.core.club
            }
            set {
                self.core.club = newValue
            }
        }
        private var musicShown: CGFloat {
            get {
                return self.core.musicShown
            }
            set {
                self.core.musicShown = newValue
            }
        }
        private var musicGroove: CGFloat {
            get {
                return self.core.musicGroove
            }
            set {
                self.core.musicGroove = newValue
            }
        }
        private var clubLightView: ProfileClubLightView? {
            get {
                return self.core.clubLightView
            }
            set {
                self.core.clubLightView = newValue
            }
        }
        private var clubAvatarCenter: CGPoint {
            get {
                return self.core.clubAvatarCenter
            }
            set {
                self.core.clubAvatarCenter = newValue
            }
        }
        private var clubAvatarRadius: CGFloat {
            get {
                return self.core.clubAvatarRadius
            }
            set {
                self.core.clubAvatarRadius = newValue
            }
        }










        private var giftOrbits: ProfileGiftOrbitsView? {
            get {
                return self.core.giftOrbits
            }
            set {
                self.core.giftOrbits = newValue
            }
        }

        private var headerPattern: ProfileHeaderPatternView? {
            get {
                return self.core.headerPattern
            }
            set {
                self.core.headerPattern = newValue
            }
        }
        private var headerPatternSpec: ProfileHeaderPatternView.Pattern? {
            get {
                return self.core.headerPatternSpec
            }
            set {
                self.core.headerPatternSpec = newValue
            }
        }

        private var giftOrbitsVisible: Bool {
            get {
                return self.core.giftOrbitsVisible
            }
            set {
                self.core.giftOrbitsVisible = newValue
            }
        }




        /// The header's colours over a standard page (`ProfileHeaderColorView`): laid out for `gradient` (nil: not shown)
        /// and placed at rest with the photo's content shift as it is now; the core's pass moves it with the shift
        /// (`applyHeaderMotion`), the reveal of a chat tab's wallpaper fades it with the backdrop (`applyChatWallpaperReveal`).
        private func updateHeaderColor(gradient: ProfileGradient?, fade: ProfileHeaderColorFade, width: CGFloat, transition: ComponentTransition) {
            guard let gradient else {
                self.isHeaderColorShown = false
                self.core.applyHeaderColorPresence(transition: .immediate)
                return
            }
            let view: ProfileHeaderColorView
            if let current = self.headerColorView {
                view = current
            } else {
                view = ProfileHeaderColorView()
                view.alpha = 0.0
                // At the bottom of the page's content: under the photo, the gifts' containers, the cards and the header.
                self.pageScroller.contentView.insertSubview(view, at: 0)
                self.headerColorView = view
            }
            self.isHeaderColorShown = true
            view.update(gradient: gradient, fade: fade, width: width)
            // Gone with the photo open, in the switch that turns the header to the look over it.
            let fadeAlpha: CGFloat = self.isPhotoExpanded ? 0.0 : 1.0
            if view.fadeView.alpha != fadeAlpha {
                transition.setAlpha(view: view.fadeView, alpha: fadeAlpha)
            }
            view.frame = view.restFrame.offsetBy(dx: 0.0, dy: -self.pageContentView.bounds.minY)
            // A new colour view takes the colours' state; a running switch's fade is left to run.
            self.core.applyHeaderColorPresence(transition: .immediate)
        }

        // MARK: - The page core's host (`ProfilePageCoreHost`)

        var pageCoreIsLent: Bool {
            return self.isLentToExpansion
        }

        var pageCoreIsEditing: Bool {
            return self.isEditing
        }

        var pageCoreIsSearching: Bool {
            return (self.controller?.search.isActive ?? false) || self.isShowingPaneNavigationContent
        }

        var pageCoreIsSelecting: Bool {
            return self.controller?.selection.isSelectingItems ?? false
        }

        func pageCorePinnedFraction(offset: CGFloat) -> CGFloat {
            return self.panePinnedFraction(offset: offset)
        }

        func pageCoreGlassViews() -> [UIView] {
            return self.buttonsView.isHidden ? [] : self.buttonsView.buttonViews
        }

        func pageCoreCards() -> [ProfilePageCard] {
            var cards: [ProfilePageCard] = Array(self.leadingCardViews.values)
            if let view = self.personalChannelCardView {
                cards.append(view)
            }
            cards.append(contentsOf: [self.infoCardView, self.sectionStackView] as [ProfilePageCard])
            if let view = self.editFieldsView {
                cards.append(view)
            }
            if let view = self.editNoteCardView {
                cards.append(view)
            }
            if let view = self.editCommunityCardView {
                cards.append(view)
            }
            cards.append(contentsOf: Array(self.editActionCardViews.values) as [ProfilePageCard])
            return cards
        }

        func pageCoreContentShiftViews() -> [UIView] {
            var views = self.pageContentView.subviews.filter { !$0.isHidden && $0 !== self.pocketView && $0 !== self.paneHostNode.view }
            if let paneContainer = self.paneContainer, !paneContainer.view.isHidden {
                views.append(paneContainer.view)
            }
            return views
        }

        func pageCoreOverPhotoChanged() {
            self.overPhotoChanged()
        }

        func pageCoreFlightFrame() {
            self.updateHeaderColorLook()
        }

        func pageCorePhotoNeedsUpdate(animated: Bool) {
            if animated && self.photoOpensIntoStandardPage {
                // The header's look over the photo with the photo's own start, its colours' fade in the same switch.
                self.runLookSwitch(animated: true, animatesLayout: true, appliesContentAlpha: false)
            } else {
                self.state?.updated(transition: .immediate)
            }
        }

        var pageCoreEditSetsOwnPhoto: Bool {
            return self.editSetsOwnPhoto
        }

        var pageCoreIslandAnchorView: UIView? {
            return self.buttonsView
        }

        func pageCoreUpdateIslandSource(look: ProfileLook, colors: [UIColor], locations: [CGFloat]) {
            if self.islandSourceView != nil {
                self.updateIslandSource(look: look, colors: colors, locations: locations, size: self.bounds.size, transition: .immediate)
            }
        }

        func pageCoreShouldRelayOutNow() -> Bool {
            return self.layoutGate.shouldRelayOutNow()
        }

        func musicStatusChanged() {
            self.core.musicStatusChanged()
        }

        static func musicContent(_ file: TelegramMediaFile, strings: PresentationStrings) -> ProfileMusicIslandView.Content {
            return ProfilePageCore.musicContent(file, strings: strings)
        }

        func setGiftOrbitsVisible(_ visible: Bool) {
            self.core.setGiftOrbitsVisible(visible)
        }

        func currentPhotoEmojiMarkup() -> TelegramMediaImage.EmojiMarkup? {
            return self.core.currentPhotoEmojiMarkup()
        }

        func avatarUploadStarted(image: UIImage, mode: ProfileAvatarEditMode) {
            self.core.avatarUploadStarted(image: image, mode: mode)
        }

        func removeShownPhoto() {
            self.core.removeShownPhoto()
        }

        func avatarUploadProgressed(_ progress: ProfileAvatarUploadProgress) {
            self.core.avatarUploadProgressed(progress)
        }

        func avatarUploadEnded() {
            self.core.avatarUploadEnded()
        }

        func avatarViewForStoryCamera() -> UIView? {
            return self.core.avatarViewForStoryCamera()
        }

        private func avatarTap(scroll: CGFloat) -> ProfileAvatarTap? {
            return self.core.avatarTap(scroll: scroll)
        }

        func pageCoreMotionLanded(arrivalVelocity: CGFloat?) {
            self.pageMotionEnded(arrivalVelocity: arrivalVelocity)
        }

        var pageCoreSearchIsActive: Bool {
            return self.controller?.search.isActive ?? false
        }

        func pageCorePinnedOffset() -> CGFloat? {
            return self.pinnedOffset()
        }

        var pageCoreChainSharesDrag: Bool {
            return self.paneScrollLink?.sharesDrag == true
        }

        func pageCoreWillBeginDragging() {
            self.paneContainer?.currentPane?.node.cancelPreviewGestures()
            self.handsOffAtMotionEnd = false
            self.awaitsLatePostsPin = false
        }

        func pageCoreReleaseDecided(handsOffAtMotionEnd: Bool) {
            self.handsOffAtMotionEnd = handsOffAtMotionEnd
        }

        /// While the expansion has the header's views the page waits where it was; a drag keeps tracking and moves it
        /// from there once they are back.
        func pageCoreHoldsScroll() -> Bool {
            if self.isLentToExpansion, let offset = self.contentOffsetWhenLent, self.pageScroller.offset != offset {
                self.ignoreScrolling = true
                self.pageScroller.setOffset(offset, notifies: false)
                self.ignoreScrolling = false
                return true
            }
            return false
        }

        func pageCoreWillApplyScroll() {
            self.updatePaneContainer(transition: .immediate)
        }

        func pageCoreNeedsUpdate(transition: ComponentTransition) {
            self.state?.updated(transition: transition)
        }

        var pageCoreBoundsSize: CGSize {
            return self.bounds.size
        }

        private var isPullAllowed: Bool {
            return self.core.isPullAllowed
        }

        private func preparedHaptic(expand: Bool) -> UIImpactFeedbackGenerator {
            return self.core.preparedHaptic(expand: expand)
        }

        private var hasPhoto: Bool {
            return self.core.hasPhoto
        }

        private var photoFits: Bool {
            return self.core.photoFits
        }

        /// The photo opens (`ProfilePageCore.expandPhoto`).
        func expandPhoto() {
            self.core.expandPhoto()
        }

        /// The photo closes (`ProfilePageCore.collapsePhoto`).
        func collapsePhoto(animated: Bool = true, relayout: Bool = true, pass: Bool = true) {
            self.core.collapsePhoto(animated: animated, relayout: relayout, pass: pass)
        }

        /// The docked title's place follows the keys the bar shows (`ProfileBarKeys.showsPaneSet`): beside the page's set,
        /// or the open tab's once the tabs pin, where the room is usually wider and a title that fits there goes back to
        /// the band's centre (the user, 2026-12-04). A change while the screen shows slides the title there (0.3 s, as the
        /// keys swap). Returns whether the place changed; the caller runs the header's pass unless a layout does.
        @discardableResult
        private func syncTitleDock() -> Bool {
            guard let insets = self.titleDockInsets, var geometry = self.headerView.restGeometry, let controller = self.controller else {
                return false
            }
            let shown = controller.barKeys.showsPaneSet ? insets.expanded : insets.normal
            let previous = self.appliedTitleDockInsets
            self.appliedTitleDockInsets = shown
            let changed = geometry.titleRoomInsets != shown
            if changed {
                geometry.titleRoomInsets = shown
                self.headerView.restGeometry = geometry
            }
            // From where the last pass put it (a layout lays the header out beside the wider set first).
            if let previous, previous != shown, controller.didAppear, !self.isEditing, !self.isLentToExpansion {
                var pose = geometry
                pose.scroll = self.pageScroller.offset
                let shift = profileCollapse(pose).titleShift
                pose.titleRoomInsets = previous
                let dx = shift - profileCollapse(pose).titleShift
                if abs(dx) > 0.5 {
                    self.headerView.animateTitleShift(by: dx, duration: ProfileScreenComponent.lookSwitchDuration)
                }
            }
            return changed
        }

        /// The photo's expansion as a layout of `availableSize` finds it: opened from a chat's avatar, the page starts on
        /// the expanded photo when there is one and it fits (an open that pins a tab starts at rest); one that no longer
        /// fits (a rotation, a split resize, a photo removed, also mid-collapse) collapses at once, so no half-expanded
        /// state is left (Review Focus 3).
        private func settlePhotoExpansion(component: ProfileScreenComponent, availableSize: CGSize, safeInsets: UIEdgeInsets) {
            guard self.snapshot != nil else {
                return
            }
            let bandInsets = profileContentBandInsets(width: availableSize.width, safeInsetLeft: safeInsets.left, safeInsetRight: safeInsets.right)
            let bandWidth = availableSize.width - bandInsets.left - bandInsets.right
            let hasPhoto = component.data?.peer?.smallProfileImage != nil
            if !self.didDecideInitialExpansion, component.data?.peer != nil, let controller = self.controller {
                self.didDecideInitialExpansion = true
                let fits = profilePhotoExpansionFits(containerSize: availableSize, bandWidth: bandWidth) && !self.pinsToInitialPane && !(self.snapshot?.isMediaOnly ?? false)
                if profileStartsExpanded(avatarInitiallyExpanded: controller.avatarInitiallyExpanded, hasPhoto: hasPhoto, fits: fits) {
                    self.isPhotoExpanded = true
                    self.motion.set(.expand, 1.0)
                }
            }
            if (self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005) && (!hasPhoto || !profilePhotoExpansionFits(containerSize: availableSize, bandWidth: bandWidth)) {
                self.collapsePhoto(animated: false, relayout: false, pass: false)
            }
        }

        /// The places before a data update that brings or takes the music island (P §2.2), and the page's scroll.
        func beginContentShift() {
            self.core.beginContentShift()
        }

        /// After the update laid out at once: what moved slides from its old place (`ProfilePageCore.commitContentShift`).
        func commitContentShift() {
            self.core.commitContentShift()
        }

        /// The gifts or their intro changed: only the orbits view takes them (`ProfilePageCore.updateGiftOrbits`).
        func updateGiftOrbits() -> Bool {
            return self.core.updateGiftOrbits()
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
            // From the photo's collapse on: its layout starts the bar's fade to the colours, which edit mode's then turns
            // to the standard look from what the bar shows (the glass over the photo), with no frame in the colours.
            self.isSwitchingEditMode = true
            self.editLeavingLook = self.appliedRestLook
            if self.isPhotoExpanded || abs(self.motion.value(.expand)) > 0.0005 {
                self.collapsePhoto(animated: false)
            }
            self.pageScroller.haltMotion()
            let previousOffset = self.pageScroller.offset
            let previousPocketAlpha = self.pocketView.alpha
            let previousPocketLift = self.core.shownPocketLift
            let previousHeaderColorPresence = self.core.shownHeaderColorPresence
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
            self.isSwitchingEditMode = false
            self.crossDissolveContent(before: before)
            self.core.animateEditSwitchScroll(from: previousOffset, pocketAlpha: previousPocketAlpha, pocketLift: previousPocketLift)
            self.core.animateEditSwitchHeaderColor(from: previousHeaderColorPresence)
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
            self.editLeavingLook = nil
            self.editSession = nil
            self.removeEditViews()
            self.editFocusKey = nil
            self.editKeyboardInset = 0.0
            self.editNoteHeight = 0.0
            self.pageScroller.haltMotion()
            let previousOffset = self.pageScroller.offset
            let previousPocketAlpha = self.pocketView.alpha
            let previousPocketLift = self.core.shownPocketLift
            let previousHeaderColorPresence = self.core.shownHeaderColorPresence
            self.pageScroller.setOffset(0.0)
            self.isSwitchingEditMode = true
            self.state?.updated(transition: .immediate)
            self.isSwitchingEditMode = false
            self.crossDissolveContent(before: before)
            self.core.animateEditSwitchScroll(from: previousOffset, pocketAlpha: previousPocketAlpha, pocketLift: previousPocketLift)
            self.core.animateEditSwitchHeaderColor(from: previousHeaderColorPresence)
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
                self.core.setEditOffset(target, transition: transition)
            }
        }


        // MARK: - A contact's avatar upload (slice 3b)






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
            guard let component = self.component else {
                return ProfileMyProfileEditFacts()
            }
            return ProfileMyProfileEditPage.facts(data: component.data, context: component.context, session: session, personalChannels: self.controller?.actionEnvironment.personalChannels, strings: component.presentationData.strings)
        }

        /// My Profile's comments' texts (SI:408-478, :542).
        private func myProfileCommentText(_ row: ProfileEditRow, strings: PresentationStrings) -> String? {
            guard let session = self.editSession else {
                return nil
            }
            return ProfileMyProfileEditPage.commentText(row, facts: self.myProfileEditFacts(session: session), strings: strings)
        }

        /// My Profile's rows in edit mode (slice 7b): today's items (SI:438-542), each with its settings icon and label; the
        /// birthday's picker a row of its own.
        private func myProfileEditRow(_ row: ProfileEditRow, rowsContext c: ProfileBotRowsContext) -> ProfileInfoCardView.Row? {
            guard let component = self.component else {
                return nil
            }
            return ProfileMyProfileEditPage.row(row, id: View.editRowId(row), data: component.data, context: component.context, presentationData: component.presentationData, session: self.editSession, rowsContext: c, contents: &self.editRowContents, onBirthday: { [weak self] value in
                guard let self, let form = self.editSession?.myProfile else {
                    return
                }
                form.birthday = .some(value)
                self.state?.updated(transition: .immediate)
            })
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
        /// cross-dissolve draws light, untinted, for the dissolve's whole duration (every circle at once, measured on Simulator B on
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
            // Not the header's colours: they fade by themselves (`animateEditSwitchHeaderColor`).
            for subview in self.pageScroller.contentView.subviews where subview !== self.pageContentView && subview !== self.headerColorView {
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

        static let editSwitchDuration: Double = ProfilePageCore.editSwitchDuration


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



        // MARK: - The pull (slice 2b), on the page's engine (render-server motion, plan 2)












        // MARK: - The expanded photo (slice 2b)

        private var expandHaptic: UIImpactFeedbackGenerator? {
            get {
                return self.core.expandHaptic
            }
            set {
                self.core.expandHaptic = newValue
            }
        }
        private var collapseHaptic: UIImpactFeedbackGenerator? {
            get {
                return self.core.collapseHaptic
            }
            set {
                self.core.collapseHaptic = newValue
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

        /// My Profile's phone row's state (`RowTextContext.phoneConcealed`): nil while unguarded.
        private var phoneConcealment: Bool? {
            guard self.phoneGuardActive, self.snapshot?.rowContext.isMyProfile == true else {
                return nil
            }
            return !self.phoneRevealed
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
            self.core.scrollPageToTop()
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
            if let headerColorView = self.headerColorView {
                transition.setAlpha(view: headerColorView, alpha: self.isHeaderColorShown ? 1.0 - reveal : 0.0)
            }
            self.updatePocketTint(transition: transition)
            if let pocketContent = self.pocketContent {
                if let chatWallpaper = self.chatWallpaper, let edge = self.chatWallpaperEdge {
                    // The pass keeps it at the screen's top inside the lifted pocket (`pocketScreenFixedView`).
                    edge.frame = CGRect(origin: CGPoint(x: 0.0, y: edge.view.frame.minY), size: pocketContent.rect.size)
                    edge.update(rect: pocketContent.rect, edge: WallpaperEdgeEffectEdge(edge: .top, size: 72.0), alpha: chatWallpaper.edgeEffectAlpha, blur: true, containerSize: self.pageLayoutSize ?? self.bounds.size, transition: transition.containedViewLayoutTransition)
                    transition.setAlpha(view: edge.view, alpha: reveal)
                }
            }
            self.paneContainer?.updateIslandMaskColor(self.islandMaskBaseColor.map { $0.withMultipliedAlpha(1.0 - reveal) }, transition: transition.containedViewLayoutTransition)
            self.updateStatusBarStyle()
        }

        /// The pocket's colour: the page's at 85 %, giving way to the chat tabs' wallpaper (the reveal applied) and absent
        /// while a header-only profile keeps its colours (`pocketTintPresence`).
        private func updatePocketTint(transition: ComponentTransition) {
            guard let pocketContent = self.pocketContent else {
                return
            }
            self.pocketView.update(content: pocketContent.color, blur: true, alpha: 0.85 * (1.0 - self.chatRevealLatch.applied) * self.core.pocketTintPresence, rect: pocketContent.rect, edge: .top, edgeSize: 72.0, transition: transition)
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
                self.core.pocketScreenFixedView = edge.view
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
                self.core.pageMotion.inputsChanged()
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
                // colours they had off the screen while pinned (brighter for 0.3 s as a fling carried into the page). A
                // profile coloured in its header only has a standard page, which turns plain as a standard profile's.
                let look = profilePageLook(self.snapshot?.look ?? .standard, extent: View.colorExtent)
                self.runLookSwitch(animated: animated, animatesLayout: profilePinSwitchesLook(look: look, onChatTab: self.shownPaneIsChat), appliesContentAlpha: true)
            }
        }

        /// A profile coloured in its header only: once less than half of its colours is left as the header collapses
        /// (`profileHeaderColorPresence`), the header switches to the standard look, and back as it comes down again
        /// (`ProfileHeaderColorLatch`). The look switch's 0.3 s: the pocket's colour, the title's and the status's, the
        /// bar's glass and keys, the status bar and the colours' remains under the bar all animate as properties. Not in
        /// edit mode (the header rests).
        private func updateHeaderColorLook() {
            let hasLeft: Bool
            if self.headerColorEdgeMiddleY != nil, !self.isEditing, !self.isLentToExpansion {
                var latch = self.headerColorLatch
                // Where the content is on screen: during a flight the model offset holds the flight's start until it ends.
                hasLeft = latch.update(presence: self.core.headerColorPresence(offset: self.pageScroller.presentedOffset))
                self.headerColorLatch = latch
            } else {
                hasLeft = false
                self.headerColorLatch.reset()
            }
            guard hasLeft != self.appliedHeaderColorHasLeft else {
                return
            }
            self.appliedHeaderColorHasLeft = hasLeft
            // Before the screen has appeared, or from the pin to an initial pane, at once: nothing fades on opening.
            let animated = !self.switchesLookAtOnce && (self.controller?.didAppear ?? false)
            // The colours at once, with the switch's fade: only their opacity, which the scroll's pass does not write.
            self.core.headerColorHasLeft = hasLeft
            let colorTransition: ComponentTransition = animated ? ComponentTransition(animation: .curve(duration: ProfileScreenComponent.lookSwitchDuration, curve: .easeInOut)) : .immediate
            self.core.applyHeaderColorPresence(transition: colorTransition)
            self.updatePocketTint(transition: colorTransition)
            // The look on the next main-queue turn: this runs inside the page's scroll and layout.
            Queue.mainQueue().justDispatch { [weak self] in
                guard let self, self.appliedHeaderColorHasLeft == hasLeft else {
                    return
                }
                self.shownHeaderColorHasLeft = hasLeft
                self.runLookSwitch(animated: animated, animatesLayout: true, appliesContentAlpha: false)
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
            self.updateHeaderColorLook()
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
                // The keys swapped as the tabs pinned or unpinned (outside a layout, which runs the pass itself): the
                // header's pass places the title beside them.
                if self.syncTitleDock(), self.layoutGate.shouldRelayOutNow() {
                    self.core.pageMotion.inputsChanged()
                }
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
            var isLight = profileStatusBarIsLight(hasGradient: self.hasGradient, isSearching: controller.search.isActive, panesMinY: panesMinY, statusBlocks: statusBlocks, isOverPhoto: self.isOverPhoto && !self.photoView.currentPageTopLightness().underStatusBar)
            if self.chatRevealLatch.applied >= 0.5, !controller.search.isActive, let contentStats = self.chatWallpaper?.node.contentStats {
                // Over a chat tab's wallpaper, as the chat screen's (`ChatControllerImpl.updateStatusBarPresentation`).
                isLight = contentStats.isDark
            }
            // Over the open photo's light top: dark, whatever the theme.
            let isOverLightPhoto = self.isOverPhoto && !controller.search.isActive && self.photoView.currentPageTopLightness().underStatusBar
            controller.updateStatusBar(isLight: isLight, isOverLightPhoto: isOverLightPhoto)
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
            if self.core.pageMotion.isBaked {
                self.core.pageMotion.endBake()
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
            // the page, under the tail's reach. By the fade's geometry the tail would veil them at about 0.4, but on Simulator B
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
                backgroundViews: [background, self.backdropView] + (self.chatWallpaper.map { [$0.view as UIView] } ?? []) + (self.isHeaderColorShown ? self.headerColorView.map { [$0 as UIView] } ?? [] : []),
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
            // The expansion has landed: the live orbit takes over in the next turn, after this layout (about 100 ms on Simulator B,
            // debug), which the gifts' bake plays through on the render server (`ProfileOrbitIntro.landsOnReturn`).
            DispatchQueue.main.async { [weak self] in
                self?.controller?.landOrbitIntro()
            }
            let stoppedMotion = self.loanStoppedHeldMotion
            self.loanStoppedHeldMotion = false
            self.core.resumeMotionAfterLoan(stoppedMotion: stoppedMotion)
        }

    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
