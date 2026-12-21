import Foundation
import UIKit
import TelegramCore
import TextFormat
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramPresentationData
import TelegramUIPreferences
import CoreList

public final class ChatMessageItemAssociatedData: Equatable {
    public enum ChannelDiscussionGroupStatus: Equatable {
        case unknown
        case known(EnginePeer.Id?)
    }
    
    public struct DisplayTranscribeButton: Equatable {
        public let canBeDisplayed: Bool
        public let displayForNotConsumed: Bool
        public let providedByGroupBoost: Bool
        
        public init(
            canBeDisplayed: Bool,
            displayForNotConsumed: Bool,
            providedByGroupBoost: Bool
        ) {
            self.canBeDisplayed = canBeDisplayed
            self.displayForNotConsumed = displayForNotConsumed
            self.providedByGroupBoost = providedByGroupBoost
        }
    }
    
    public let automaticDownloadPeerType: MediaAutoDownloadPeerType
    public let automaticDownloadPeerId: EnginePeer.Id?
    public let automaticDownloadNetworkType: MediaAutoDownloadNetworkType
    public let preferredStoryHighQuality: Bool
    public let isRecentActions: Bool
    public let subject: ChatControllerSubject?
    public let contactsPeerIds: Set<EnginePeer.Id>
    public let channelDiscussionGroup: ChannelDiscussionGroupStatus
    public let animatedEmojiStickers: [String: [StickerPackItem]]
    public let additionalAnimatedEmojiStickers: [String: [Int: StickerPackItem]]
    public let premiumGiftStickers: [Int32: StickerPackItem]
    public let tonGiftStickers: [Int32: StickerPackItem]
    public let forcedResourceStatus: FileMediaResourceStatus?
    public let currentlyPlayingMessageId: EngineMessage.Index?
    public let isCopyProtectionEnabled: Bool
    public let availableReactions: AvailableReactions?
    public let availableMessageEffects: AvailableMessageEffects?
    public let savedMessageTags: SavedMessageTags?
    public let defaultReaction: MessageReaction.Reaction?
    public let areStarReactionsEnabled: Bool
    public let isPremium: Bool
    public let forceInlineReactions: Bool
    public let alwaysDisplayTranscribeButton: DisplayTranscribeButton
    public let accountPeer: EnginePeer?
    public let topicAuthorId: EnginePeer.Id?
    public let hasBots: Bool
    public let translateToLanguage: String?
    public let maxReadStoryId: Int32?
    public let recommendedChannels: RecommendedChannels?
    public let audioTranscriptionTrial: AudioTranscription.TrialState
    public let chatThemes: [TelegramTheme]
    public let deviceContactsNumbers: Set<String>
    public let isStandalone: Bool
    public let isInline: Bool
    public let showSensitiveContent: Bool
    public let isSuspiciousPeer: Bool
    public let showTextAsPlaceholder: Bool
    public let accountCountry: String?
    /// A feed row draws the bubble's content without its background (the News tab's expanded post).
    public let hidesBubbleBackground: Bool
    /// The host draws the author line itself (the News tab's expanded post): the bubble shows none.
    public let hidesAuthorHeader: Bool
    /// A feed row: no share arrow beside the bubble.
    public let hidesShareButton: Bool
    /// The text's line spacing, a factor of the line's height, where it is not the chat's own (nil: 0.12). The News
    /// tab's expanded post sets its text in 22 pt lines at 17 pt (the design of 2026-11-27).
    public let textLineSpacing: CGFloat?
    /// The host takes the gestures the bubble does not act on (the News tab's post row): its context gesture is off,
    /// the host showing its own menu on a long press, and its tap recogniser fails on plain text instead of
    /// waiting for a double tap, so the host's tap fires.
    public let hostHandlesGestures: Bool
    /// The shimmer over a text whose translation is on its way is grey (`ShimmeringLinkNode.grayscaleColor`), not the
    /// bubble's tint (the News tab's expanded post).
    public let grayscaleTranslatingShimmer: Bool
    public let isParticipant: Bool
    public let invitedOn: Int32?
    
    public init(
        automaticDownloadPeerType: MediaAutoDownloadPeerType,
        automaticDownloadPeerId: EnginePeer.Id?,
        automaticDownloadNetworkType: MediaAutoDownloadNetworkType,
        preferredStoryHighQuality: Bool = false,
        isRecentActions: Bool = false,
        subject: ChatControllerSubject? = nil,
        contactsPeerIds: Set<EnginePeer.Id> = Set(),
        channelDiscussionGroup: ChannelDiscussionGroupStatus = .unknown,
        animatedEmojiStickers: [String: [StickerPackItem]] = [:],
        additionalAnimatedEmojiStickers: [String: [Int: StickerPackItem]] = [:],
        premiumGiftStickers: [Int32: StickerPackItem] = [:],
        tonGiftStickers: [Int32: StickerPackItem] = [:],
        forcedResourceStatus: FileMediaResourceStatus? = nil,
        currentlyPlayingMessageId: EngineMessage.Index? = nil,
        isCopyProtectionEnabled: Bool = false,
        availableReactions: AvailableReactions?,
        availableMessageEffects: AvailableMessageEffects?,
        savedMessageTags: SavedMessageTags?,
        defaultReaction: MessageReaction.Reaction?,
        areStarReactionsEnabled: Bool,
        isPremium: Bool,
        accountPeer: EnginePeer?,
        forceInlineReactions: Bool = false,
        alwaysDisplayTranscribeButton: DisplayTranscribeButton = DisplayTranscribeButton(canBeDisplayed: false, displayForNotConsumed: false, providedByGroupBoost: false),
        topicAuthorId: EnginePeer.Id? = nil,
        hasBots: Bool = false,
        translateToLanguage: String? = nil,
        maxReadStoryId: Int32? = nil,
        recommendedChannels: RecommendedChannels? = nil,
        audioTranscriptionTrial: AudioTranscription.TrialState = .defaultValue,
        chatThemes: [TelegramTheme] = [],
        deviceContactsNumbers: Set<String> = Set(),
        isStandalone: Bool = false,
        isInline: Bool = false,
        showSensitiveContent: Bool = false,
        isSuspiciousPeer: Bool = false,
        showTextAsPlaceholder: Bool = false,
        accountCountry: String? = nil,
        isParticipant: Bool = false,
        invitedOn: Int32? = nil,
        hidesBubbleBackground: Bool = false,
        hidesAuthorHeader: Bool = false,
        hidesShareButton: Bool = false,
        textLineSpacing: CGFloat? = nil,
        hostHandlesGestures: Bool = false,
        grayscaleTranslatingShimmer: Bool = false
    ) {
        self.automaticDownloadPeerType = automaticDownloadPeerType
        self.automaticDownloadPeerId = automaticDownloadPeerId
        self.automaticDownloadNetworkType = automaticDownloadNetworkType
        self.preferredStoryHighQuality = preferredStoryHighQuality
        self.isRecentActions = isRecentActions
        self.subject = subject
        self.contactsPeerIds = contactsPeerIds
        self.channelDiscussionGroup = channelDiscussionGroup
        self.animatedEmojiStickers = animatedEmojiStickers
        self.additionalAnimatedEmojiStickers = additionalAnimatedEmojiStickers
        self.premiumGiftStickers = premiumGiftStickers
        self.tonGiftStickers = tonGiftStickers
        self.forcedResourceStatus = forcedResourceStatus
        self.currentlyPlayingMessageId = currentlyPlayingMessageId
        self.isCopyProtectionEnabled = isCopyProtectionEnabled
        self.availableReactions = availableReactions
        self.availableMessageEffects = availableMessageEffects
        self.savedMessageTags = savedMessageTags
        self.defaultReaction = defaultReaction
        self.areStarReactionsEnabled = areStarReactionsEnabled
        self.isPremium = isPremium
        self.accountPeer = accountPeer
        self.forceInlineReactions = forceInlineReactions
        self.topicAuthorId = topicAuthorId
        self.alwaysDisplayTranscribeButton = alwaysDisplayTranscribeButton
        self.hasBots = hasBots
        self.translateToLanguage = translateToLanguage
        self.maxReadStoryId = maxReadStoryId
        self.recommendedChannels = recommendedChannels
        self.audioTranscriptionTrial = audioTranscriptionTrial
        self.chatThemes = chatThemes
        self.deviceContactsNumbers = deviceContactsNumbers
        self.isStandalone = isStandalone
        self.isInline = isInline
        self.showSensitiveContent = showSensitiveContent
        self.isSuspiciousPeer = isSuspiciousPeer
        self.showTextAsPlaceholder = showTextAsPlaceholder
        self.accountCountry = accountCountry
        self.hidesBubbleBackground = hidesBubbleBackground
        self.hidesAuthorHeader = hidesAuthorHeader
        self.hidesShareButton = hidesShareButton
        self.textLineSpacing = textLineSpacing
        self.hostHandlesGestures = hostHandlesGestures
        self.grayscaleTranslatingShimmer = grayscaleTranslatingShimmer
        self.isParticipant = isParticipant
        self.invitedOn = invitedOn
    }
    
    public static func == (lhs: ChatMessageItemAssociatedData, rhs: ChatMessageItemAssociatedData) -> Bool {
        if lhs.automaticDownloadPeerType != rhs.automaticDownloadPeerType {
            return false
        }
        if lhs.automaticDownloadPeerId != rhs.automaticDownloadPeerId {
            return false
        }
        if lhs.automaticDownloadNetworkType != rhs.automaticDownloadNetworkType {
            return false
        }
        if lhs.preferredStoryHighQuality != rhs.preferredStoryHighQuality {
            return false
        }
        if lhs.isRecentActions != rhs.isRecentActions {
            return false
        }
        if lhs.subject != rhs.subject {
            return false
        }
        if lhs.contactsPeerIds != rhs.contactsPeerIds {
            return false
        }
        if lhs.channelDiscussionGroup != rhs.channelDiscussionGroup {
            return false
        }
        if lhs.animatedEmojiStickers != rhs.animatedEmojiStickers {
            return false
        }
        if lhs.additionalAnimatedEmojiStickers != rhs.additionalAnimatedEmojiStickers {
            return false
        }
        if lhs.premiumGiftStickers != rhs.premiumGiftStickers {
            return false
        }
        if lhs.tonGiftStickers != rhs.tonGiftStickers {
            return false
        }
        if lhs.forcedResourceStatus != rhs.forcedResourceStatus {
            return false
        }
        if lhs.currentlyPlayingMessageId != rhs.currentlyPlayingMessageId {
            return false
        }
        if lhs.isCopyProtectionEnabled != rhs.isCopyProtectionEnabled {
            return false
        }
        if lhs.availableReactions != rhs.availableReactions {
            return false
        }
        if lhs.savedMessageTags != rhs.savedMessageTags {
            return false
        }
        if lhs.isPremium != rhs.isPremium {
            return false
        }
        if lhs.accountPeer != rhs.accountPeer {
            return false
        }
        if lhs.forceInlineReactions != rhs.forceInlineReactions {
            return false
        }
        if lhs.topicAuthorId != rhs.topicAuthorId {
            return false
        }
        if lhs.alwaysDisplayTranscribeButton != rhs.alwaysDisplayTranscribeButton {
            return false
        }
        if lhs.hasBots != rhs.hasBots {
            return false
        }
        if lhs.translateToLanguage != rhs.translateToLanguage {
            return false
        }
        if lhs.maxReadStoryId != rhs.maxReadStoryId {
            return false
        }
        if lhs.recommendedChannels != rhs.recommendedChannels {
            return false
        }
        if lhs.audioTranscriptionTrial != rhs.audioTranscriptionTrial {
            return false
        }
        if lhs.chatThemes != rhs.chatThemes {
            return false
        }
        if lhs.deviceContactsNumbers != rhs.deviceContactsNumbers {
            return false
        }
        if lhs.isStandalone != rhs.isStandalone {
            return false
        }
        if lhs.isInline != rhs.isInline {
            return false
        }
        if lhs.showSensitiveContent != rhs.showSensitiveContent {
            return false
        }
        if lhs.isSuspiciousPeer != rhs.isSuspiciousPeer {
            return false
        }
        if lhs.accountCountry != rhs.accountCountry {
            return false
        }
        if lhs.hidesBubbleBackground != rhs.hidesBubbleBackground {
            return false
        }
        if lhs.hidesAuthorHeader != rhs.hidesAuthorHeader {
            return false
        }
        if lhs.hidesShareButton != rhs.hidesShareButton {
            return false
        }
        if lhs.textLineSpacing != rhs.textLineSpacing {
            return false
        }
        if lhs.hostHandlesGestures != rhs.hostHandlesGestures {
            return false
        }
        if lhs.grayscaleTranslatingShimmer != rhs.grayscaleTranslatingShimmer {
            return false
        }
        if lhs.isParticipant != rhs.isParticipant {
            return false
        }
        if lhs.invitedOn != rhs.invitedOn {
            return false
        }
        return true
    }
}

public extension ChatMessageItemAssociatedData {
    var isInPinnedListMode: Bool {
        if case .pinnedMessages = self.subject {
            return true
        } else {
            return false
        }
    }

    var isForwardOptionsPreview: Bool {
        if case let .messageOptions(_, _, info) = self.subject, case .forward = info {
            return true
        } else {
            return false
        }
    }

    func isPollVotingRestricted(poll: TelegramMediaPoll, accountTestingEnvironment: Bool, currentTimestamp: Int32) -> Bool {
        if !poll.countries.isEmpty, let accountCountry = self.accountCountry, !poll.countries.contains(accountCountry) {
            return true
        }

        if poll.restrictToSubscribers {
            let period: Int32 = accountTestingEnvironment ? 5 * 60 : 24 * 60 * 60
            if !self.isParticipant {
                return true
            } else if let invitedOn = self.invitedOn, invitedOn + period > currentTimestamp {
                return true
            }
        }

        return false
    }
}

public enum ChatControllerInteractionLongTapAction {
    case url(String)
    case phone(String)
    case mention(String)
    case peerMention(EnginePeer.Id, String)
    case command(String)
    case hashtag(String)
    case timecode(Double, String)
    case bankCard(String)
    case tonAddress(String)
    case date(Int32)
}

public enum ChatHistoryMessageSelection: Equatable {
    case none
    case selectable(selected: Bool, num: Int?)
    
    public static func ==(lhs: ChatHistoryMessageSelection, rhs: ChatHistoryMessageSelection) -> Bool {
        switch lhs {
            case .none:
                if case .none = rhs {
                    return true
                } else {
                    return false
                }
            case let .selectable(selected, num):
                if case .selectable(selected, num) = rhs {
                    return true
                } else {
                    return false
                }
        }
    }
}

public enum ChatControllerInitialBotStartBehavior {
    case interactive
    case automatic(returnToPeerId: EnginePeer.Id, returnToThreadId: Int64?, scheduled: Bool)
}

public struct ChatControllerInitialBotStart {
    public let payload: String
    public let behavior: ChatControllerInitialBotStartBehavior
    
    public init(payload: String, behavior: ChatControllerInitialBotStartBehavior) {
        self.payload = payload
        self.behavior = behavior
    }
}

public struct ChatControllerInitialAttachBotStart {
    public let botId: EnginePeer.Id
    public let payload: String?
    public let justInstalled: Bool
    
    public init(botId: EnginePeer.Id, payload: String?, justInstalled: Bool) {
        self.botId = botId
        self.payload = payload
        self.justInstalled = justInstalled
    }
}

public struct ChatControllerInitialBotAppStart {
    public let botApp: BotApp?
    public let payload: String?
    public let justInstalled: Bool
    public let mode: ResolvedStartAppMode
    
    public init(botApp: BotApp?, payload: String?, justInstalled: Bool, mode: ResolvedStartAppMode) {
        self.botApp = botApp
        self.payload = payload
        self.justInstalled = justInstalled
        self.mode = mode
    }
}

public enum ChatControllerInteractionNavigateToPeer {
    public struct InfoParams {
        public let switchToRecommendedChannels: Bool
        public let switchToGroupsInCommon: Bool
        public let ignoreInSavedMessages: Bool
        
        public init(switchToRecommendedChannels: Bool = false, switchToGroupsInCommon: Bool = false, ignoreInSavedMessages: Bool = false) {
            self.switchToRecommendedChannels = switchToRecommendedChannels
            self.switchToGroupsInCommon = switchToGroupsInCommon
            self.ignoreInSavedMessages = ignoreInSavedMessages
        }
    }
    
    case `default`
    case chat(textInputState: ChatTextInputState?, subject: ChatControllerSubject?, peekData: ChatPeekTimeout?)
    case info(InfoParams?)
    case withBotStartPayload(ChatControllerInitialBotStart)
    case withAttachBot(ChatControllerInitialAttachBotStart)
    case withBotApp(ChatControllerInitialBotAppStart)
}

public struct ChatInterfaceForwardOptionsState: Codable, Equatable {
    public var hideNames: Bool
    public var hideCaptions: Bool
    public var unhideNamesOnCaptionChange: Bool
    
    public static func ==(lhs: ChatInterfaceForwardOptionsState, rhs: ChatInterfaceForwardOptionsState) -> Bool {
        return lhs.hideNames == rhs.hideNames && lhs.hideCaptions == rhs.hideCaptions && lhs.unhideNamesOnCaptionChange == rhs.unhideNamesOnCaptionChange
    }
    
    public init(hideNames: Bool, hideCaptions: Bool, unhideNamesOnCaptionChange: Bool) {
        self.hideNames = hideNames
        self.hideCaptions = hideCaptions
        self.unhideNamesOnCaptionChange = unhideNamesOnCaptionChange
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.hideNames = (try? container.decodeIfPresent(Bool.self, forKey: "hn")) ?? false
        self.hideCaptions = (try? container.decodeIfPresent(Bool.self, forKey: "hc")) ?? false
        self.unhideNamesOnCaptionChange = false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.hideNames, forKey: "hn")
        try container.encode(self.hideCaptions, forKey: "hc")
    }
}

public struct ChatTextInputState: Codable, Equatable {
    /// The stored source of truth (Piece 5): the structural value model + a structural (tree-path) selection.
    public var content: ChatInputContent
    public var selection: ChatInputSelection

    /// Derived transitional compat view — the chat `NSAttributedString` currency. Readers keep working
    /// unchanged; the model is the storage. (Removed only once all readers move off it — Option B.)
    ///
    /// **Reading this, mutating the copy, and reconstructing a state from it destroys block structure.**
    /// `chatInputContent(from:)` cannot express a heading, list, quote, table or medium, so the
    /// reconstruction retypes every block as a body paragraph. To change part of the text, use
    /// `replacingFlatRange(_:with:)`.
    public var inputText: NSAttributedString {
        return attributedString(from: self.content)
    }

    /// Derived transitional flat selection (compat), **read-only** — nothing assigns it (selection writes go
    /// through `init(inputText:selectionRange:)`). New/migrated code should prefer the structural `selection`
    /// (and semantic mutation methods) over arithmetic on this flat range.
    public var selectionRange: Range<Int> {
        let r = self.selection.nsRange(in: self.content)
        return r.location ..< (r.location + r.length)
    }

    /// Whether the composer is empty. Cheap structural check on the stored model — prefer this over
    /// `inputText.string.isEmpty` / `inputText.length == 0`, which now allocate via the derived `inputText`.
    public var isEmpty: Bool {
        return self.content.isEmpty
    }

    public static func ==(lhs: ChatTextInputState, rhs: ChatTextInputState) -> Bool {
        // `content` is a value type whose `==` compares custom emoji by `fileId` + `enableAnimation` (the Piece 3
        // semantics, now intrinsic to the stored model), so this is plain value equality — no reference caveat.
        return lhs.content == rhs.content && lhs.selection == rhs.selection
    }

    public init() {
        self.content = ChatInputContent()
        self.selection = ChatInputSelection(nsRange: NSRange(location: 0, length: 0), in: self.content)
    }

    /// Builds a state from an `NSAttributedString`. Correct for text constructed from scratch (a URL, a
    /// command, an empty string); **wrong for text derived from an existing state** — see the note on
    /// `inputText`. Mutating an existing state's text belongs in `replacingFlatRange(_:with:)`.
    public init(inputText: NSAttributedString, selectionRange: Range<Int>) {
        self.content = chatInputContent(from: inputText)
        self.selection = ChatInputSelection(nsRange: NSRange(location: selectionRange.lowerBound, length: selectionRange.upperBound - selectionRange.lowerBound), in: self.content)
    }

    public init(inputText: NSAttributedString) {
        self.content = chatInputContent(from: inputText)
        self.selection = ChatInputSelection(nsRange: NSRange(location: self.content.length, length: 0), in: self.content)
    }

    /// Build directly from a structural `ChatInputContent` (the model storage), applying a flat selection
    /// range against it. Mirrors `init(inputText:selectionRange:)`, but skips the `NSAttributedString`
    /// round-trip — used by the draft-restore `.instantPage` path, where the content comes straight from
    /// `chatInputContent(fromInstantPage:)` and would lose structure if flattened to text first.
    public init(content: ChatInputContent, selectionRange: Range<Int>) {
        self.content = content
        self.selection = ChatInputSelection(nsRange: NSRange(location: selectionRange.lowerBound, length: selectionRange.upperBound - selectionRange.lowerBound), in: self.content)
    }

    /// Replaces the flat (`inputText`) UTF-16 range with `replacement`, preserving every block outside
    /// it, and leaves a collapsed caret just past the inserted text.
    ///
    /// **This is what to use instead of mutating `inputText` and reconstructing the state.** That
    /// round-trip goes through `chatInputContent(from:)`, which has no vocabulary for headings, lists,
    /// quotes, tables or media and so retypes every block as a body paragraph — changing a few
    /// characters would destroy the structure of the whole composer.
    public func replacingFlatRange(_ range: NSRange, with replacement: NSAttributedString) -> ChatTextInputState {
        let (content, caret) = self.content.replacingFlatRange(range, with: chatInputRuns(fromAttributedString: replacement))
        return ChatTextInputState(content: content, selectionRange: caret ..< caret)
    }

    /// Plain-text overload of `replacingFlatRange(_:with:)` — most composer sites replace with plain text.
    public func replacingFlatRange(_ range: NSRange, with replacement: String) -> ChatTextInputState {
        return self.replacingFlatRange(range, with: NSAttributedString(string: replacement))
    }

    public init(from decoder: Decoder) throws {
        // Prefer the structural model persisted under "cm" (the form written since 2026-06-19); fall back to the
        // legacy `ChatTextInputStateText` under "at" so existing drafts (no "cm") still decode unchanged. The flat
        // selection ints (`as0`/`as1`) are persisted by both forms and applied against the resolved `content` here,
        // so the caret is preserved in both branches.
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        if let content = try? container.decode(ChatInputContent.self, forKey: "cm") {
            self.content = content
        } else {
            let attributedText = ((try? container.decode(ChatTextInputStateText.self, forKey: "at")) ?? ChatTextInputStateText()).attributedText()
            self.content = chatInputContent(from: attributedText)
        }
        let rangeFrom = (try? container.decode(Int32.self, forKey: "as0")) ?? 0
        let rangeTo = (try? container.decode(Int32.self, forKey: "as1")) ?? 0
        let flatRange: NSRange
        if rangeFrom <= rangeTo {
            flatRange = NSRange(location: Int(rangeFrom), length: Int(rangeTo - rangeFrom))
        } else {
            flatRange = NSRange(location: self.content.length, length: 0)
        }
        self.selection = ChatInputSelection(nsRange: flatRange, in: self.content)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        // Store the structural model directly under "cm" — this is the preferred persisted form (it keeps the
        // structure the flat `ChatTextInputStateText` round-trip would fragment, e.g. a multi-line quote). The
        // legacy `"at"`/`"as0"`/`"as1"` keys below are kept as a back-compat mirror so any old reader still works.
        try container.encode(self.content, forKey: "cm")

        try container.encode(ChatTextInputStateText(attributedText: self.inputText), forKey: "at")
        try container.encode(Int32(self.selectionRange.lowerBound), forKey: "as0")
        try container.encode(Int32(self.selectionRange.upperBound), forKey: "as1")
    }
}

public enum ChatTextInputStateTextAttributeType: Codable, Equatable {
    case bold
    case italic
    case monospace
    case textMention(EnginePeer.Id)
    case textUrl(String)
    case customEmoji(stickerPack: StickerPackReference?, fileId: Int64, enableAnimation: Bool)
    case strikethrough
    case underline
    case spoiler
    case quote(isCollapsed: Bool)
    case codeBlock(language: String?)
    case collapsedQuote(text: ChatTextInputStateText)

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        switch (try? container.decode(Int32.self, forKey: "t")) ?? 0 {
        case 0:
            self = .bold
        case 1:
            self = .italic
        case 2:
            self = .monospace
        case 3:
            let peerId = (try? container.decode(Int64.self, forKey: "peerId")) ?? 0
            self = .textMention(EnginePeer.Id(peerId))
        case 4:
            let url = (try? container.decode(String.self, forKey: "url")) ?? ""
            self = .textUrl(url)
        case 5:
            let stickerPack = try container.decodeIfPresent(StickerPackReference.self, forKey: "s")
            let fileId = try container.decode(Int64.self, forKey: "f")
            let enableAnimation = try container.decodeIfPresent(Bool.self, forKey: "ea") ?? true
            self = .customEmoji(stickerPack: stickerPack, fileId: fileId, enableAnimation: enableAnimation)
        case 6:
            self = .strikethrough
        case 7:
            self = .underline
        case 8:
            self = .spoiler
        case 9:
            self = .quote(isCollapsed: try container.decodeIfPresent(Bool.self, forKey: "isCollapsed") ?? false)
        case 10:
            self = .codeBlock(language: try container.decodeIfPresent(String.self, forKey: "l"))
        case 11:
            self = .collapsedQuote(text: try container.decode(ChatTextInputStateText.self, forKey: "text"))
        default:
            assertionFailure()
            self = .bold
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        switch self {
        case .bold:
            try container.encode(0 as Int32, forKey: "t")
        case .italic:
            try container.encode(1 as Int32, forKey: "t")
        case .monospace:
            try container.encode(2 as Int32, forKey: "t")
        case let .textMention(id):
            try container.encode(3 as Int32, forKey: "t")
            try container.encode(id.toInt64(), forKey: "peerId")
        case let .textUrl(url):
            try container.encode(4 as Int32, forKey: "t")
            try container.encode(url, forKey: "url")
        case let .customEmoji(stickerPack, fileId, enableAnimation):
            try container.encode(5 as Int32, forKey: "t")
            try container.encodeIfPresent(stickerPack, forKey: "s")
            try container.encode(fileId, forKey: "f")
            try container.encode(enableAnimation, forKey: "ea")
        case .strikethrough:
            try container.encode(6 as Int32, forKey: "t")
        case .underline:
            try container.encode(7 as Int32, forKey: "t")
        case .spoiler:
            try container.encode(8 as Int32, forKey: "t")
        case let .quote(isCollapsed):
            try container.encode(9 as Int32, forKey: "t")
            try container.encode(isCollapsed, forKey: "isCollapsed")
        case let .codeBlock(language):
            try container.encode(10 as Int32, forKey: "t")
            try container.encodeIfPresent(language, forKey: "l")
        case let .collapsedQuote(text):
            try container.encode(11 as Int32, forKey: "t")
            try container.encode(text, forKey: "text")
        }
    }
}

public struct ChatTextInputStateTextAttribute: Codable, Equatable {
    public let type: ChatTextInputStateTextAttributeType
    public let range: Range<Int>
    
    public init(type: ChatTextInputStateTextAttributeType, range: Range<Int>) {
        self.type = type
        self.range = range
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.type = try container.decode(ChatTextInputStateTextAttributeType.self, forKey: "type")
        let rangeFrom = (try? container.decode(Int32.self, forKey: "range0")) ?? 0
        let rangeTo = (try? container.decode(Int32.self, forKey: "range1")) ?? 0

        self.range = Int(rangeFrom) ..< Int(rangeTo)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode(self.type, forKey: "type")

        try container.encode(Int32(self.range.lowerBound), forKey: "range0")
        try container.encode(Int32(self.range.upperBound), forKey: "range1")
    }
    
    public static func ==(lhs: ChatTextInputStateTextAttribute, rhs: ChatTextInputStateTextAttribute) -> Bool {
        return lhs.type == rhs.type && lhs.range == rhs.range
    }
}

public struct ChatTextInputStateText: Codable, Equatable {
    public let text: String
    public let attributes: [ChatTextInputStateTextAttribute]
    
    public init() {
        self.text = ""
        self.attributes = []
    }
    
    public init(text: String, attributes: [ChatTextInputStateTextAttribute]) {
        self.text = text
        self.attributes = attributes
    }
    
    public init(attributedText: NSAttributedString) {
        self.text = attributedText.string
        
        var parsedAttributes: [ChatTextInputStateTextAttribute] = []
        attributedText.enumerateAttributes(in: NSRange(location: 0, length: attributedText.length), options: [], using: { attributes, range, _ in
            for (key, value) in attributes {
                if key == ChatTextInputAttributes.bold {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .bold, range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.italic {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .italic, range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.monospace {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .monospace, range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.textMention, let value = value as? ChatTextInputTextMentionAttribute {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .textMention(value.peerId), range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.textUrl, let value = value as? ChatTextInputTextUrlAttribute {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .textUrl(value.url), range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.customEmoji, let value = value as? ChatTextInputTextCustomEmojiAttribute {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .customEmoji(stickerPack: nil, fileId: value.fileId, enableAnimation: value.enableAnimation), range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.strikethrough {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .strikethrough, range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.underline {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .underline, range: range.location ..< (range.location + range.length)))
                } else if key == ChatTextInputAttributes.spoiler {
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .spoiler, range: range.location ..< (range.location + range.length)))
                }
            }
        })
        attributedText.enumerateAttribute(ChatTextInputAttributes.block, in: NSRange(location: 0, length: attributedText.length), options: [], using: { value, range, _ in
            if let value = value as? ChatTextInputTextQuoteAttribute {
                switch value.kind {
                case .quote:
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .quote(isCollapsed: value.isCollapsed), range: range.location ..< (range.location + range.length)))
                case let .code(language):
                    parsedAttributes.append(ChatTextInputStateTextAttribute(type: .codeBlock(language: language), range: range.location ..< (range.location + range.length)))
                }
            }
        })
        attributedText.enumerateAttribute(ChatTextInputAttributes.collapsedBlock, in: NSRange(location: 0, length: attributedText.length), options: [], using: { value, range, _ in
            if let value = value as? NSAttributedString {
                parsedAttributes.append(ChatTextInputStateTextAttribute(type: .collapsedQuote(text: ChatTextInputStateText(attributedText: value)), range: range.location ..< (range.location + range.length)))
            }
        })
        self.attributes = parsedAttributes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)
        self.text = (try? container.decode(String.self, forKey: "text")) ?? ""
        self.attributes = (try? container.decode([ChatTextInputStateTextAttribute].self, forKey: "attributes")) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)
        try container.encode(self.text, forKey: "text")
        try container.encode(self.attributes, forKey: "attributes")
    }
    
    static public func ==(lhs: ChatTextInputStateText, rhs: ChatTextInputStateText) -> Bool {
        return lhs.text == rhs.text && lhs.attributes == rhs.attributes
    }
    
    public func attributedText(files: [Int64: TelegramMediaFile] = [:]) -> NSAttributedString {
        let result = NSMutableAttributedString(string: self.text)
        for attribute in self.attributes {
            switch attribute.type {
            case .bold:
                result.addAttribute(ChatTextInputAttributes.bold, value: true as NSNumber, range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case .italic:
                result.addAttribute(ChatTextInputAttributes.italic, value: true as NSNumber, range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case .monospace:
                result.addAttribute(ChatTextInputAttributes.monospace, value: true as NSNumber, range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case let .textMention(id):
                result.addAttribute(ChatTextInputAttributes.textMention, value: ChatTextInputTextMentionAttribute(peerId: id), range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case let .textUrl(url):
                result.addAttribute(ChatTextInputAttributes.textUrl, value: ChatTextInputTextUrlAttribute(url: url), range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case let .customEmoji(_, fileId, enableAnimation):
                result.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: fileId, file: files[fileId], enableAnimation: enableAnimation), range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case .strikethrough:
                result.addAttribute(ChatTextInputAttributes.strikethrough, value: true as NSNumber, range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case .underline:
                result.addAttribute(ChatTextInputAttributes.underline, value: true as NSNumber, range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case .spoiler:
                result.addAttribute(ChatTextInputAttributes.spoiler, value: true as NSNumber, range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case let .quote(isCollapsed):
                result.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .quote, isCollapsed: isCollapsed), range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case let .codeBlock(language):
                result.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: .code(language: language), isCollapsed: false), range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            case let .collapsedQuote(text):
                result.addAttribute(ChatTextInputAttributes.collapsedBlock, value: text.attributedText(), range: NSRange(location: attribute.range.lowerBound, length: attribute.range.count))
            }
        }
        return result
    }
}

public enum ChatControllerSubject: Equatable {
    public enum MessageSubject: Equatable {
        case id(EngineMessage.Id)
        case timestamp(Int32)
    }

    public struct ForwardOptions: Equatable {
        public var hideNames: Bool
        public var hideCaptions: Bool
        
        public init(hideNames: Bool, hideCaptions: Bool) {
            self.hideNames = hideNames
            self.hideCaptions = hideCaptions
        }
    }
    
    public struct LinkOptions: Equatable {
        public var messageText: String
        public var messageEntities: [MessageTextEntity]
        public var hasAlternativeLinks: Bool
        public var replyMessageId: EngineMessage.Id?
        public var replyQuote: String?
        public var url: String
        public var webpage: TelegramMediaWebpage
        public var linkBelowText: Bool
        public var largeMedia: Bool
        
        public init(
            messageText: String,
            messageEntities: [MessageTextEntity],
            hasAlternativeLinks: Bool,
            replyMessageId: EngineMessage.Id?,
            replyQuote: String?,
            url: String,
            webpage: TelegramMediaWebpage,
            linkBelowText: Bool,
            largeMedia: Bool
        ) {
            self.messageText = messageText
            self.messageEntities = messageEntities
            self.hasAlternativeLinks = hasAlternativeLinks
            self.replyMessageId = replyMessageId
            self.replyQuote = replyQuote
            self.url = url
            self.webpage = webpage
            self.linkBelowText = linkBelowText
            self.largeMedia = largeMedia
        }
    }
    
    public enum MessageOptionsInfo: Equatable {
        public struct Quote: Equatable {
            public let messageId: EngineMessage.Id
            public let text: String
            public let offset: Int?
            
            public init(messageId: EngineMessage.Id, text: String, offset: Int?) {
                self.messageId = messageId
                self.text = text
                self.offset = offset
            }
        }
        
        public struct SelectionState: Equatable {
            public var canQuote: Bool
            public var quote: Quote?
            
            public init(canQuote: Bool, quote: Quote?) {
                self.canQuote = canQuote
                self.quote = quote
            }
        }
        
        public struct Reply: Equatable {
            public var quote: Quote?
            public var selectionState: Promise<SelectionState>
            
            public init(quote: Quote?, selectionState: Promise<SelectionState>) {
                self.quote = quote
                self.selectionState = selectionState
            }
            
            public static func ==(lhs: Reply, rhs: Reply) -> Bool {
                if lhs.quote != rhs.quote {
                    return false
                }
                if lhs.selectionState !== rhs.selectionState {
                    return false
                }
                return true
            }
        }
        
        public struct Forward: Equatable {
            public var options: Signal<ForwardOptions, NoError>
            
            public init(options: Signal<ForwardOptions, NoError>) {
                self.options = options
            }
            
            public static func ==(lhs: Forward, rhs: Forward) -> Bool {
                return true
            }
        }
        
        public struct Link: Equatable {
            public var options: Signal<LinkOptions, NoError>
            public var isCentered: Bool
            
            public init(options: Signal<LinkOptions, NoError>, isCentered: Bool) {
                self.options = options
                self.isCentered = isCentered
            }
            
            public static func ==(lhs: Link, rhs: Link) -> Bool {
                return true
            }
        }
        
        case reply(Reply)
        case forward(Forward)
        case link(Link)
    }
    
    public struct MessageHighlight: Equatable {
        public struct Quote: Equatable {
            public var string: String
            public var offset: Int?
            
            public init(string: String, offset: Int?) {
                self.string = string
                self.offset = offset
            }
        }
        
        public var quote: Quote?
        public var subject: EngineMessageReplyInnerSubject?
        
        public init(quote: Quote? = nil, subject: EngineMessageReplyInnerSubject? = nil) {
            self.quote = quote
            self.subject = subject
        }
    }
    
    case tag(EngineMessage.Tags)
    /// `setupEdit`: once the chat has scrolled to the message, it starts editing it (the media viewer's Edit), as
    /// `setupReply` starts a reply.
    case message(
        id: MessageSubject, highlight: MessageHighlight?, timecode: Double?, setupReply: Bool,
        cachedAnchor: Bool = false, setupEdit: Bool = false
    )
    case scheduledMessages
    case pinnedMessages(id: EngineMessage.Id?)
    case messageOptions(peerIds: [EnginePeer.Id], ids: [EngineMessage.Id], info: MessageOptionsInfo)
    case customChatContents(contents: ChatCustomContentsProtocol)
    
    public static func ==(lhs: ChatControllerSubject, rhs: ChatControllerSubject) -> Bool {
        switch lhs {
        case let .tag(lhsTag):
            if case let .tag(rhsTag) = rhs, lhsTag == rhsTag {
                return true
            } else {
                return false
            }
        case let .message(lhsId, lhsHighlight, lhsTimecode, lhsSetupReply, lhsCachedAnchor, lhsSetupEdit):
            if case let .message(rhsId, rhsHighlight, rhsTimecode, rhsSetupReply, rhsCachedAnchor, rhsSetupEdit) = rhs, lhsId == rhsId && lhsHighlight == rhsHighlight && lhsTimecode == rhsTimecode && lhsSetupReply == rhsSetupReply && lhsCachedAnchor == rhsCachedAnchor && lhsSetupEdit == rhsSetupEdit {
                return true
            } else {
                return false
            }
        case .scheduledMessages:
            if case .scheduledMessages = rhs {
                return true
            } else {
                return false
            }
        case let .pinnedMessages(id):
            if case .pinnedMessages(id) = rhs {
                return true
            } else {
                return false
            }
        case let .messageOptions(lhsPeerIds, lhsIds, lhsInfo):
            if case let .messageOptions(rhsPeerIds, rhsIds, rhsInfo) = rhs, lhsPeerIds == rhsPeerIds, lhsIds == rhsIds, lhsInfo == rhsInfo {
                return true
            } else {
                return false
            }
        case let .customChatContents(lhsValue):
            if case let .customChatContents(rhsValue) = rhs, lhsValue === rhsValue {
                return true
            } else {
                return false
            }
        }
    }
    
    public var isService: Bool {
        switch self {
        case .message:
            return false
        default:
            return true
        }
    }
}

public enum ChatControllerPresentationMode: Equatable {
    public enum StandardPresentation: Equatable {
        case `default`
        case previewing
        case embedded(invertDirection: Bool)
    }
    
    case standard(StandardPresentation)
    case overlay(NavigationController?)
    case inline(NavigationController?)
}

public enum ChatInputTextCommand: Equatable {
    case command(PeerCommand)
    case shortcut(ShortcutMessageList.Item)
}

public struct ChatInputQueryCommandsResult: Equatable {
    public var commands: [ChatInputTextCommand]
    public var accountPeer: EnginePeer?
    public var hasShortcuts: Bool
    public var query: String
    
    public init(commands: [ChatInputTextCommand], accountPeer: EnginePeer?, hasShortcuts: Bool, query: String) {
        self.commands = commands
        self.accountPeer = accountPeer
        self.hasShortcuts = hasShortcuts
        self.query = query
    }
}

public enum ChatPresentationInputQueryResult: Equatable {
    case stickers([FoundStickerItem])
    case hashtags([String], String)
    case mentions([EnginePeer])
    case commands(ChatInputQueryCommandsResult)
    case emojis([(String, TelegramMediaFile?, String)], NSRange)
    case contextRequestResult(EnginePeer?, ChatContextResultCollection?)
    
    public static func ==(lhs: ChatPresentationInputQueryResult, rhs: ChatPresentationInputQueryResult) -> Bool {
        switch lhs {
        case let .stickers(lhsItems):
            if case let .stickers(rhsItems) = rhs, lhsItems == rhsItems {
                return true
            } else {
                return false
            }
        case let .hashtags(lhsResults, lhsQuery):
            if case let .hashtags(rhsResults, rhsQuery) = rhs {
                return lhsResults == rhsResults && lhsQuery == rhsQuery
            } else {
                return false
            }
        case let .mentions(lhsPeers):
            if case let .mentions(rhsPeers) = rhs {
                if lhsPeers != rhsPeers {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .commands(lhsCommands):
            if case let .commands(rhsCommands) = rhs {
                if lhsCommands != rhsCommands {
                    return false
                }
                return true
            } else {
                return false
            }
        case let .emojis(lhsValue, lhsRange):
            if case let .emojis(rhsValue, rhsRange) = rhs {
                if lhsRange != rhsRange {
                    return false
                }
                if lhsValue.count != rhsValue.count {
                    return false
                }
                for i in 0 ..< lhsValue.count {
                    if lhsValue[i].0 != rhsValue[i].0 {
                        return false
                    }
                    if lhsValue[i].1?.fileId != rhsValue[i].1?.fileId {
                        return false
                    }
                    if lhsValue[i].2 != rhsValue[i].2 {
                        return false
                    }
                }
                return true
            } else {
                return false
            }
        case let .contextRequestResult(lhsPeer, lhsCollection):
            if case let .contextRequestResult(rhsPeer, rhsCollection) = rhs {
                if lhsPeer != rhsPeer {
                    return false
                }
                if lhsCollection != rhsCollection {
                    return false
                }
                return true
            } else {
                return false
            }
        }
    }
}

public let ChatControllerCount = Atomic<Int32>(value: 0)

public final class PeerInfoNavigationSourceTag {
    public let peerId: EnginePeer.Id
    public let threadId: Int64?
    
    public init(peerId: EnginePeer.Id, threadId: Int64?) {
        self.peerId = peerId
        self.threadId = threadId
    }
}

public enum PeerInfoAvatarUploadStatus {
    case progress(Float)
    case done
}

/// The Settings tab, today's (`PeerInfoScreenImpl(isSettings: true)`) or Settings v2's (`SettingsScreen`): the chat
/// accepts a suggested photo through it (`TelegramRootController.accountSettingsController`).
public protocol SettingsTabScreen: AnyObject {
    /// A suggested photo accepted as the account's photo.
    func acceptSuggestedPhoto(_ image: UIImage, uploadStatus: Promise<PeerInfoAvatarUploadStatus>?)
    /// A suggested video (`video`: the media editor's video result, `values`: its values) or emoji avatar (`markup`).
    func acceptSuggestedVideo(_ image: UIImage, video: Any?, values: Any?, markup: UploadPeerPhotoMarkup?, uploadStatus: Promise<PeerInfoAvatarUploadStatus>?)
    /// A suggested video from the legacy editor (`asset`: its asset or URL, `adjustments`: its `TGVideoEditAdjustments`).
    func acceptSuggestedLegacyVideo(_ image: UIImage, asset: Any?, adjustments: Any?)
}

public protocol PeerInfoScreen: ViewController {
    var peerId: EnginePeer.Id { get }
    /// The chat the profile describes: `.peer` for a peer's profile, a thread for a topic's.
    var chatLocation: ChatLocation { get }
    var privacySettings: Promise<AccountPrivacySettings?> { get }
    var twoStepAuthData: Promise<TwoStepAuthData?> { get }
    var notificationExceptions: Promise<NotificationExceptionsList?> { get }
    var isGiftsBottomPanelVisible: Bool { get }
    
    func activateEdit()
    func openEmojiStatusSetup()
    func openBirthdaySetup()
    func toggleStorySelection(ids: [Int32], isSelected: Bool)
    func togglePaneIsReordering(isReordering: Bool)
    func cancelItemSelection()
    func openAvatarSetup(completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?)
    func openAvatars()
    
    func updateProfilePhoto(_ image: UIImage)
    func updateProfileVideo(_ image: UIImage, video: Any?, values: Any?, markup: UploadPeerPhotoMarkup?)
}

public extension EngineRawPeer {
    func canSetupAutoremoveTimeout(accountPeerId: EnginePeer.Id) -> Bool {
        if let _ = self as? TelegramSecretChat {
            return false
        } else if let group = self as? TelegramGroup {
            if case .creator = group.role {
                return true
            } else if case let .admin(rights, _) = group.role {
                if rights.rights.contains(.canDeleteMessages) {
                    return true
                }
            }
        } else if let user = self as? TelegramUser {
            if user.id != accountPeerId && user.botInfo == nil {
                return true
            }
        } else if let channel = self as? TelegramChannel {
            if channel.hasPermission(.deleteAllMessages) {
                return true
            }
        }
        
        return false
    }
}

public struct ChatControllerCustomNavigationPanelNodeLayoutResult {
    public var backgroundHeight: CGFloat
    public var insetHeight: CGFloat
    public var hitTestSlop: CGFloat
    
    public init(backgroundHeight: CGFloat, insetHeight: CGFloat, hitTestSlop: CGFloat) {
        self.backgroundHeight = backgroundHeight
        self.insetHeight = insetHeight
        self.hitTestSlop = hitTestSlop
    }
}

public protocol ChatControllerCustomNavigationPanelNode: ASDisplayNode {
    typealias LayoutResult = ChatControllerCustomNavigationPanelNodeLayoutResult
    
    func updateLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition, chatController: ChatController) -> LayoutResult
}

public enum ChatControllerAnimateInnerChatSwitchDirection {
    case up
    case down
    case left
    case right
}

public protocol ChatController: ViewController {
    var chatLocation: ChatLocation { get }
    var canReadHistory: ValuePromise<Bool> { get }
    var parentController: ViewController? { get set }
    var customNavigationController: NavigationController? { get set }
    
    var dismissPreviewing: ((Bool) -> (() -> Void))? { get set }
    var purposefulAction: (() -> Void)? { get set }
    /// Opened from News' For you (`NavigateToChatControllerParams.opensFromNewsForYou`): a channel's bar offers Add to
    /// News rather than Add to Chats. Set by the navigation, and by News for a chat it previews and opens itself.
    var opensFromNewsForYou: Bool { get set }
    /// Shown translated for this visit, whatever is stored for the chat (`NavigateToChatControllerParams.translationVisit`).
    /// Set by the navigation, and by News for a chat it previews and opens itself.
    var translationVisit: ChatTranslationVisit? { get set }
    
    var stateUpdated: ((ContainedViewLayoutTransition) -> Void)? { get set }
    var customDismissSearch: (() -> Void)? { get set }
    
    var selectedMessageIds: Set<EngineMessage.Id>? { get }
    var presentationInterfaceStateSignal: Signal<Any, NoError> { get }
    
    var customNavigationBarContentNode: NavigationBarContentNode? { get }
    var customNavigationPanelNode: ChatControllerCustomNavigationPanelNode? { get }
    
    var visibleContextController: ViewController? { get }
    
    var contentContainerNode: ASDisplayNode { get }
    
    var searching: ValuePromise<Bool> { get }
    var searchResultsCount: ValuePromise<Int32> { get }
    var externalSearchResultsCount: Int32? { get set }
    
    var alwaysShowSearchResultsAsList: Bool { get set }
    var includeSavedPeersInSearchResults: Bool { get set }
    var showListEmptyResults: Bool { get set }
    func beginMessageSearch(_ query: String)
    
    func updatePresentationMode(_ mode: ChatControllerPresentationMode)
    func displayPromoAnnouncement(text: String)
    
    func updatePushedTransition(_ fraction: CGFloat, transition: ContainedViewLayoutTransition)
    
    func hintPlayNextOutgoingGift()
    
    var isSendButtonVisible: Bool { get }
    
    var isSelectingMessagesUpdated: ((Bool) -> Void)? { get set }
    func cancelSelectingMessages()
    func activateSearch(domain: ChatSearchDomain, query: String)
    func activateInput(type: ChatControllerActivateInput)
    func beginClearHistory(type: InteractiveHistoryClearingType)
    func presentReactionDeletionOptions(author: EnginePeer, messageId: EngineMessage.Id)
    
    func performScrollToTop() -> Bool
    func scrollToEndOfHistory()
    func transferScrollingVelocity(_ velocity: CGFloat)
    func updateIsScrollingLockedAtTop(isScrollingLockedAtTop: Bool)
    /// The history's scroll engine when it scrolls on CoreList's (an embedded chat in a profile tab, which the profile
    /// links under its page); nil otherwise.
    var historyScrollEngine: PhysicsScrollEngine? { get }
    /// An embedded history (a profile tab's chat) is about to jump to a message while its host locks its scrolling (the
    /// page below the pin): the host pins the page first, so the jump lands in a history that can scroll.
    var embeddedHistoryWillJump: (() -> Void)? { get set }
    /// The chat holds its history's scrolling off by itself (a poll's add-option field is focused): a host that links the
    /// history's engine (`historyScrollEngine`) unlinks it meanwhile, so its own page scrolls alone.
    var historyScrollIsHeld: Bool { get }
    var historyScrollIsHeldUpdated: (() -> Void)? { get set }
    
    func playShakeAnimation()
    func playConfettiAnimation()
    
    func removeAd(opaqueId: Data)
    
    func restrictedSendingContentsText() -> String
}

public protocol ChatMessagePreviewItemNode: AnyObject {
    var forwardInfoReferenceNode: ASDisplayNode? { get }
}

public enum FileMediaResourcePlaybackStatus: Equatable {
    case playing
    case paused
}

public struct FileMediaResourceStatus: Equatable {
    public var mediaStatus: FileMediaResourceMediaStatus
    public var fetchStatus: EngineMediaResource.FetchStatus
    
    public init(mediaStatus: FileMediaResourceMediaStatus, fetchStatus: EngineMediaResource.FetchStatus) {
        self.mediaStatus = mediaStatus
        self.fetchStatus = fetchStatus
    }
}

public enum FileMediaResourceMediaStatus: Equatable {
    case fetchStatus(EngineMediaResource.FetchStatus)
    case playbackStatus(FileMediaResourcePlaybackStatus)
}

public protocol ChatMessageItemNodeProtocol: ListViewItemNode {
    func makeProgress() -> Promise<Bool>?
    func targetReactionView(value: MessageReaction.Reaction) -> UIView?
    func targetForStoryTransition(id: EngineStoryId) -> UIView?
    func contentFrame() -> CGRect
    func matchesMessage(id: EngineMessage.Id) -> Bool
    func cancelInsertionAnimations()
    func messages() -> [EngineRawMessage]
    func updateHiddenMedia()
}

public final class ChatControllerNavigationData: CustomViewControllerNavigationData {
    public let peerId: EnginePeer.Id
    public let threadId: Int64?

    public init(peerId: EnginePeer.Id, threadId: Int64?) {
        self.peerId = peerId
        self.threadId = threadId
    }
    
    public func combine(summary: CustomViewControllerNavigationDataSummary?) -> CustomViewControllerNavigationDataSummary? {
        if let summary = summary as? ChatControllerNavigationDataSummary {
            return summary.adding(peerNavigationItem: ChatNavigationStackItem(peerId: self.peerId, threadId: threadId))
        } else {
            return ChatControllerNavigationDataSummary(peerNavigationItems: [ChatNavigationStackItem(peerId: self.peerId, threadId: threadId)])
        }
    }
}

public final class ChatControllerNavigationDataSummary: CustomViewControllerNavigationDataSummary {
    public let peerNavigationItems: [ChatNavigationStackItem]
    
    public init(peerNavigationItems: [ChatNavigationStackItem]) {
        self.peerNavigationItems = peerNavigationItems
    }
    
    public func adding(peerNavigationItem: ChatNavigationStackItem) -> ChatControllerNavigationDataSummary {
        var peerNavigationItems = self.peerNavigationItems
        if let index = peerNavigationItems.firstIndex(of: peerNavigationItem) {
            peerNavigationItems.removeSubrange(0 ... index)
        }
        peerNavigationItems.insert(peerNavigationItem, at: 0)
        return ChatControllerNavigationDataSummary(peerNavigationItems: peerNavigationItems)
    }
}

public enum ChatHistoryListSource {
    public struct Quote {
        public var text: String
        public var offset: Int?
        
        public init(text: String, offset: Int?) {
            self.text = text
            self.offset = offset
        }
    }
    
    case `default`
    /// `richMessageId` marks a queue whose rows are synthesized from ONE rich message's InstantPage
    /// audio tracks; it carries that message's id so a row can be matched against the playing
    /// InstantPageMediaPlaylist. Nil for every other custom source.
    case custom(messages: Signal<([EngineRawMessage], Int32, Bool), NoError>, messageId: EngineMessage.Id?, quote: Quote?, isSavedMusic: Bool, canReorder: Bool, richMessageId: EngineMessage.Id?, loadMore: (() -> Void)?)
    case customView(historyView: Signal<(EngineRawMessageHistoryView, EngineViewUpdateType), NoError>)
}

public enum ChatQuickReplyShortcutType {
    case generic
    case greeting
    case away
}

public enum ChatCustomContentsKind: Equatable {
    case quickReplyMessageInput(shortcut: String, shortcutType: ChatQuickReplyShortcutType)
    case businessLinkSetup(link: TelegramBusinessChatLinks.Link)
    case hashTagSearch(publicPosts: Bool)
    case welcomeMessages
}

public protocol ChatCustomContentsProtocol: AnyObject {
    var kind: ChatCustomContentsKind { get }
    var historyView: Signal<(EngineRawMessageHistoryView, EngineViewUpdateType), NoError> { get }
    var messageLimit: Int? { get }
    
    func enqueueMessages(messages: [EnqueueMessage])
    func deleteMessages(ids: [EngineMessage.Id])
    func editMessage(id: EngineMessage.Id, text: String, media: RequestEditMessageMedia, entities: TextEntitiesMessageAttribute?, webpagePreviewAttribute: WebpagePreviewMessageAttribute?, disableUrlPreview: Bool)
    
    func quickReplyUpdateShortcut(value: String)
    func businessLinkUpdate(message: String, entities: [MessageTextEntity], title: String?)
    
    func loadMore()
    
    func hashtagSearchUpdate(query: String)
    var hashtagSearchResultsUpdate: ((SearchMessagesResult, SearchMessagesState)) -> Void { get set }
}

public enum ChatHistoryListDisplayHeaders {
    case none
    case all
    case allButLast
}

public enum ChatHistoryListMode: Equatable {
    case bubbles
    case list(reversed: Bool, reverseGroups: Bool, displayHeaders: ChatHistoryListDisplayHeaders, hintLinks: Bool, isGlobalSearch: Bool, isMusicPlaylist: Bool)
}

public protocol ChatControllerInteractionProtocol: AnyObject {
}

public enum ChatHistoryNodeHistoryState: Equatable {
    case loading
    case loaded(isEmpty: Bool, hasReachedLimits: Bool)
}

public protocol ChatHistoryListNode: ASDisplayNode {
    var historyState: ValuePromise<ChatHistoryNodeHistoryState> { get }

    func scrollToEndOfHistory()
    func updateLayout(transition: ContainedViewLayoutTransition, updateSizeAndInsets: ListViewUpdateSizeAndInsets)
    func messageInCurrentHistoryView(_ id: EngineMessage.Id) -> EngineMessage?

    var contentPositionChanged: (ListViewVisibleContentOffset) -> Void { get set }

    // Curated ListView surface reached via the ChatHistoryListNode protocol type
    // (PeerInfoListPaneNode + ChatLoadingNode). Everything else moves to concrete-only forwarders.
    var bounces: Bool { get set }
    var scrollEnabled: Bool { get set }
    var preloadPages: Bool { get set }
    var defaultToSynchronousTransactionWhileScrolling: Bool { get set }
    var insets: UIEdgeInsets { get }
    func visibleContentOffset() -> ListViewVisibleContentOffset
    func transferVelocity(_ velocity: CGFloat)
    func forEachItemNode(_ f: (ASDisplayNode) -> Void)
    func forEachVisibleItemNode(_ f: (ASDisplayNode) -> Void)
    func forEachItemHeaderNode(_ f: (ListViewItemHeaderNode) -> Void)

    // A loaded node's frame in the history list's own space, or nil when it is not loaded.
    //
    // Paired with the enumerators above, and not optional extras: under a hosting list backend a node's
    // view is a subview of its host at `(0, 0, w, h)`, so `node.frame` read straight off something
    // `forEachItemNode`/`forEachItemHeaderNode` handed you is host-local and every position derived
    // from it is zero. That reads as "everything is at the top", which is a plausible-looking answer
    // rather than a visible failure.
    func itemNodeFrame(_ node: ListViewItemNode) -> CGRect?
    func itemHeaderNodeFrame(_ node: ListViewItemHeaderNode) -> CGRect?
}

public extension ChatFolderTitle {
    init(attributedString: NSAttributedString, enableAnimations: Bool) {
        let inputStateText = ChatTextInputStateText(attributedText: attributedString)
        self.init(text: inputStateText.text, entities: inputStateText.attributes.compactMap { attribute -> MessageTextEntity? in
            if case let .customEmoji(_, fileId, _) = attribute.type {
                return MessageTextEntity(range: attribute.range, type: .CustomEmoji(stickerPack: nil, fileId: fileId))
            }
            return nil
        }, enableAnimations: enableAnimations)
    }
    
    var rawAttributedString: NSAttributedString {
        let inputStateText = ChatTextInputStateText(text: self.text, attributes: self.entities.compactMap { entity -> ChatTextInputStateTextAttribute? in
            if case let .CustomEmoji(_, fileId) = entity.type {
                return ChatTextInputStateTextAttribute(type: .customEmoji(stickerPack: nil, fileId: fileId, enableAnimation: self.enableAnimations), range: entity.range)
            }
            return nil
        })
        return inputStateText.attributedText()
    }
    
    func attributedString(attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: self.rawAttributedString)
        result.addAttributes(attributes, range: NSRange(location: 0, length: result.length))
        return result
    }
    
    func attributedString(font: UIFont, textColor: UIColor) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: self.rawAttributedString)
        result.addAttributes([
            .font: font,
            .foregroundColor: textColor
        ], range: NSRange(location: 0, length: result.length))
        return result
    }
}
