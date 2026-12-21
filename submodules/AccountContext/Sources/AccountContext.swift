import Foundation
import UIKit
import AsyncDisplayKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import SwiftSignalKit
import AsyncDisplayKit
import Display
import DeviceLocationManager
import TemporaryCachedPeerDataManager
import InAppPurchaseManager
import AnimationCache
import MultiAnimationRenderer
import Photos
import TextFormat
import WalletContext

public final class TelegramApplicationOpenUrlCompletion {
    public let completion: (Bool) -> Void
    
    public init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }
}

public enum AccessType {
    case notDetermined
    case allowed
    case denied
    case restricted
    case unreachable
    case limited
}

public enum TelegramAppBuildType {
    case `internal`
    case `public`
}

public final class TelegramApplicationBindings {
    public let isMainApp: Bool
    public let appBundleId: String
    public let appBuildType: TelegramAppBuildType
    public let containerPath: String
    public let appSpecificScheme: String
    public let openUrl: (String) -> Void
    public let openUniversalUrl: (String, TelegramApplicationOpenUrlCompletion) -> Void
    public let canOpenUrl: (String) -> Bool
    public let getTopWindow: () -> UIWindow?
    public let displayNotification: (String) -> Void
    public let applicationInForeground: Signal<Bool, NoError>
    public let applicationIsActive: Signal<Bool, NoError>
    /// True while the app comes to the foreground or opens a tapped notification: a chat on screen must not read its
    /// history meanwhile, since the notification may be for another chat.
    public let chatReadsHeld: Signal<Bool, NoError>
    public let clearMessageNotifications: ([EngineMessage.Id]) -> Void
    public let pushIdleTimerExtension: () -> Disposable
    public let openSettings: () -> Void
    public let openAppStorePage: () -> Void
    public let openSubscriptions: () -> Void
    public let registerForNotifications: (@escaping (Bool) -> Void) -> Void
    public let requestSiriAuthorization: (@escaping (Bool) -> Void) -> Void
    public let siriAuthorization: () -> AccessType
    public let getWindowHost: () -> WindowHost?
    public let presentNativeController: (UIViewController) -> Void
    public let dismissNativeController: () -> Void
    public let getAvailableAlternateIcons: () -> [PresentationAppIcon]
    public let getAlternateIconName: () -> String?
    public let requestSetAlternateIconName: (String?, @escaping (Bool) -> Void) -> Void
    public let forceOrientation: (UIInterfaceOrientation) -> Void
    
    public init(isMainApp: Bool, appBundleId: String, appBuildType: TelegramAppBuildType, containerPath: String, appSpecificScheme: String, openUrl: @escaping (String) -> Void, openUniversalUrl: @escaping (String, TelegramApplicationOpenUrlCompletion) -> Void, canOpenUrl: @escaping (String) -> Bool, getTopWindow: @escaping () -> UIWindow?, displayNotification: @escaping (String) -> Void, applicationInForeground: Signal<Bool, NoError>, applicationIsActive: Signal<Bool, NoError>, clearMessageNotifications: @escaping ([EngineMessage.Id]) -> Void, pushIdleTimerExtension: @escaping () -> Disposable, openSettings: @escaping () -> Void, openAppStorePage: @escaping () -> Void, openSubscriptions: @escaping () -> Void, registerForNotifications: @escaping (@escaping (Bool) -> Void) -> Void, requestSiriAuthorization: @escaping (@escaping (Bool) -> Void) -> Void, siriAuthorization: @escaping () -> AccessType, getWindowHost: @escaping () -> WindowHost?, presentNativeController: @escaping (UIViewController) -> Void, dismissNativeController: @escaping () -> Void, getAvailableAlternateIcons: @escaping () -> [PresentationAppIcon], getAlternateIconName: @escaping () -> String?, requestSetAlternateIconName: @escaping (String?, @escaping (Bool) -> Void) -> Void, forceOrientation: @escaping (UIInterfaceOrientation) -> Void, chatReadsHeld: Signal<Bool, NoError> = .single(false)) {
        self.isMainApp = isMainApp
        self.appBundleId = appBundleId
        self.appBuildType = appBuildType
        self.containerPath = containerPath
        self.appSpecificScheme = appSpecificScheme
        self.openUrl = openUrl
        self.openUniversalUrl = openUniversalUrl
        self.canOpenUrl = canOpenUrl
        self.getTopWindow = getTopWindow
        self.displayNotification = displayNotification
        self.applicationInForeground = applicationInForeground
        self.applicationIsActive = applicationIsActive
        self.chatReadsHeld = chatReadsHeld
        self.clearMessageNotifications = clearMessageNotifications
        self.pushIdleTimerExtension = pushIdleTimerExtension
        self.openSettings = openSettings
        self.openAppStorePage = openAppStorePage
        self.openSubscriptions = openSubscriptions
        self.registerForNotifications = registerForNotifications
        self.requestSiriAuthorization = requestSiriAuthorization
        self.siriAuthorization = siriAuthorization
        self.presentNativeController = presentNativeController
        self.dismissNativeController = dismissNativeController
        self.getWindowHost = getWindowHost
        self.getAvailableAlternateIcons = getAvailableAlternateIcons
        self.getAlternateIconName = getAlternateIconName
        self.requestSetAlternateIconName = requestSetAlternateIconName
        self.forceOrientation = forceOrientation
    }
}

public enum TextLinkItemActionType {
    case tap
    case longTap
}

public enum TextLinkItem: Equatable {
    case url(url: String, concealed: Bool)
    case mention(String)
    case hashtag(String?, String)
}

public final class AccountWithInfo: Equatable {
    public let account: Account
    public let peer: EnginePeer

    public init(account: Account, peer: EnginePeer) {
        self.account = account
        self.peer = peer
    }

    public static func ==(lhs: AccountWithInfo, rhs: AccountWithInfo) -> Bool {
        if lhs.account !== rhs.account {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        return true
    }
}

public enum OpenURLContext {
    case generic
    case chat(peerId: EnginePeer.Id, message: EngineRawMessage?, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?)
    case external
}

public struct ChatAvailableMessageActionOptions: OptionSet {
    public var rawValue: Int32
    
    public init(rawValue: Int32) {
        self.rawValue = rawValue
    }
    
    public init() {
        self.rawValue = 0
    }
    
    public static let deleteLocally = ChatAvailableMessageActionOptions(rawValue: 1 << 0)
    public static let deleteGlobally = ChatAvailableMessageActionOptions(rawValue: 1 << 1)
    public static let forward = ChatAvailableMessageActionOptions(rawValue: 1 << 2)
    public static let report = ChatAvailableMessageActionOptions(rawValue: 1 << 3)
    public static let viewStickerPack = ChatAvailableMessageActionOptions(rawValue: 1 << 4)
    public static let rateCall = ChatAvailableMessageActionOptions(rawValue: 1 << 5)
    public static let cancelSending = ChatAvailableMessageActionOptions(rawValue: 1 << 6)
    public static let unsendPersonal = ChatAvailableMessageActionOptions(rawValue: 1 << 7)
    public static let sendScheduledNow = ChatAvailableMessageActionOptions(rawValue: 1 << 8)
    public static let editScheduledTime = ChatAvailableMessageActionOptions(rawValue: 1 << 9)
    public static let externalShare = ChatAvailableMessageActionOptions(rawValue: 1 << 10)
    public static let sendGift = ChatAvailableMessageActionOptions(rawValue: 1 << 11)
}

public struct ChatAvailableMessageActions {
    public var options: ChatAvailableMessageActionOptions
    public var banAuthor: EnginePeer?
    public var banAuthors: [EnginePeer]
    public var disableDelete: Bool
    public var isCopyProtected: Bool
    public var setTag: Bool
    public var editTags: Set<MessageReaction.Reaction>

    public init(options: ChatAvailableMessageActionOptions, banAuthor: EnginePeer?, banAuthors: [EnginePeer], disableDelete: Bool, isCopyProtected: Bool, setTag: Bool, editTags: Set<MessageReaction.Reaction>) {
        self.options = options
        self.banAuthor = banAuthor
        self.banAuthors = banAuthors
        self.disableDelete = disableDelete
        self.isCopyProtected = isCopyProtected
        self.setTag = setTag
        self.editTags = editTags
    }
}

public enum CommunityViewScreenMode: Equatable {
    case sheet
    case fullscreen
    case preview
}

public enum CommunityEditScreenMode: Equatable {
    case edit(communityId: EnginePeer.Id)
    case create(peerId: EnginePeer.Id)
}

public enum WallpaperUrlParameter {
    case slug(String, WallpaperPresentationOptions, [UInt32], Int32?, Int32?)
    case color(UIColor)
    case gradient([UInt32], Int32?)
}

public enum PeerType: Equatable {
    case user(isBot: Bool)
    case group
    case channel
    case community
    
    public static func getType(for peer: EnginePeer) -> PeerType {
        if case .community = peer {
            return .community
        } else if case let .user(user) = peer {
            return .user(isBot: user.botInfo != nil)
        } else if case let .channel(channel) = peer, case .broadcast = channel.info {
            return .channel
        } else {
            return .group
        }
    }
}

public struct ResolvedBotChoosePeerTypes: OptionSet {
    public var rawValue: UInt32
    
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    public init() {
        self.rawValue = 0
    }
    
    public static let users = ResolvedBotChoosePeerTypes(rawValue: 1)
    public static let bots = ResolvedBotChoosePeerTypes(rawValue: 2)
    public static let groups = ResolvedBotChoosePeerTypes(rawValue: 4)
    public static let channels = ResolvedBotChoosePeerTypes(rawValue: 16)
}

public struct ResolvedBotAdminRights: OptionSet {
    public var rawValue: UInt32
    
    public init(rawValue: UInt32) {
        self.rawValue = rawValue
    }
    
    public init() {
        self.rawValue = 0
    }
    
    public static let changeInfo = ResolvedBotAdminRights(rawValue: 1)
    public static let postMessages = ResolvedBotAdminRights(rawValue: 2)
    public static let editMessages = ResolvedBotAdminRights(rawValue: 4)
    public static let deleteMessages = ResolvedBotAdminRights(rawValue: 16)
    public static let restrictMembers = ResolvedBotAdminRights(rawValue: 32)
    public static let inviteUsers = ResolvedBotAdminRights(rawValue: 64)
    public static let pinMessages = ResolvedBotAdminRights(rawValue: 128)
    public static let promoteMembers = ResolvedBotAdminRights(rawValue: 256)
    public static let manageVideoChats = ResolvedBotAdminRights(rawValue: 512)
    public static let canBeAnonymous = ResolvedBotAdminRights(rawValue: 1024)
    public static let manageChat = ResolvedBotAdminRights(rawValue: 2048)
    public static let manageTopics = ResolvedBotAdminRights(rawValue: 4096)
    
    public var chatAdminRights: TelegramChatAdminRightsFlags? {
        var flags = TelegramChatAdminRightsFlags()
        
        if self.contains(ResolvedBotAdminRights.changeInfo) {
            flags.insert(.canChangeInfo)
        }
        if self.contains(ResolvedBotAdminRights.postMessages) {
            flags.insert(.canPostMessages)
        }
        if self.contains(ResolvedBotAdminRights.editMessages) {
            flags.insert(.canEditMessages)
        }
        if self.contains(ResolvedBotAdminRights.deleteMessages) {
            flags.insert(.canDeleteMessages)
        }
        if self.contains(ResolvedBotAdminRights.restrictMembers) {
            flags.insert(.canBanUsers)
        }
        if self.contains(ResolvedBotAdminRights.inviteUsers) {
            flags.insert(.canInviteUsers)
        }
        if self.contains(ResolvedBotAdminRights.pinMessages) {
            flags.insert(.canPinMessages)
        }
        if self.contains(ResolvedBotAdminRights.promoteMembers) {
            flags.insert(.canAddAdmins)
        }
        if self.contains(ResolvedBotAdminRights.manageVideoChats) {
            flags.insert(.canManageCalls)
        }
        if self.contains(ResolvedBotAdminRights.canBeAnonymous) {
            flags.insert(.canBeAnonymous)
        }
        if self.contains(ResolvedBotAdminRights.manageTopics) {
            flags.insert(.canManageTopics)
        }
        
        if flags.isEmpty && !self.contains(ResolvedBotAdminRights.manageChat) {
            return nil
        }
        
        return flags
    }
}

public enum StickerPackUrlType {
    case stickers
    case emoji
}

public enum ResolvedStartAppMode {
    case generic
    case compact
    case fullscreen
}

public enum ResolvedBotStartPeerType {
    case group
    case channel
}

public struct WalletSendRequest {
    public enum Recipient {
        case peer(EnginePeer, resolvedAddress: WalletUserAddress? = nil)
        case address(String)
    }

    public let recipient: Recipient
    public let amountNanograms: Int64?

    public init(recipient: Recipient, amountNanograms: Int64?) {
        self.recipient = recipient
        self.amountNanograms = amountNanograms
    }
}

public enum ResolvedUrl {
    case externalUrl(String)
    case urlAuth(String)
    case peer(EngineRawPeer?, ChatControllerInteractionNavigateToPeer)
    case inaccessiblePeer
    case botStart(peer: EngineRawPeer, payload: String)
    case noPaidMessagesToken(peer: EngineRawPeer, token: String)
    case groupBotStart(peerId: EnginePeer.Id, payload: String, adminRights: ResolvedBotAdminRights?, peerType: ResolvedBotStartPeerType?)
    case gameStart(peerId: EnginePeer.Id, game: String)
    case channelMessage(peer: EngineRawPeer, messageId: EngineMessage.Id, timecode: Double?)
    case replyThreadMessage(replyThreadMessage: ChatReplyThreadMessage, messageId: EngineMessage.Id)
    case replyThread(messageId: EngineMessage.Id)
    case stickerPack(name: String, type: StickerPackUrlType)
    case instantView(TelegramMediaWebpage, String?)
    case proxy(host: String, port: Int32, username: String?, password: String?, secret: Data?)
    case webProxy(host: String, path: String, secret: Data)
    case join(String)
    case joinCall(String)
    case localization(String)
    case confirmationCode(Int)
    case cancelAccountReset(phone: String, hash: String)
    case share(url: String?, text: String?, to: String?)
    case wallpaper(WallpaperUrlParameter)
    case theme(String)
    case joinVoiceChat(EnginePeer.Id, String?)
    case importStickers
    case startAttach(peerId: EnginePeer.Id, payload: String?, choose: ResolvedBotChoosePeerTypes?)
    case invoice(slug: String, invoice: TelegramMediaInvoice?)
    case premiumOffer(reference: String?)
    case starsTopup(amount: Int64?, purpose: String?)
    case chatFolder(slug: String)
    case story(peerId: EnginePeer.Id, id: Int32)
    case boost(peerId: EnginePeer.Id?, status: ChannelBoostStatus?, myBoostStatus: MyBoostStatus?)
    case premiumGiftCode(slug: String)
    case premiumMultiGift(reference: String?)
    case auction(auction: GiftAuctionContext?)
    case messageLink(link: TelegramResolvedMessageLink?)
    case stars
    case ton
    case shareStory(Int64)
    case storyFolder(peerId: EnginePeer.Id, id: Int64)
    case giftCollection(peerId: EnginePeer.Id, id: Int64)
    /// `collectibles`: only the collectibles on resale, without Premium and the gift tabs.
    case sendGift(peerId: EnginePeer.Id?, collectibles: Bool = false)
    /// `tg://gifts`: the Gift Market, preselected by the link's query (`GiftMarketLink` reads it).
    case giftMarket(parameters: [String: String])
    case sendGrams(transfer: WalletSendRequest?, tonConnectUrl: String? = nil)
    /// The wallet, opened on its staking sheet.
    case walletStaking
    case unknownDeepLink(path: String)
    case oauth(url: String)
    case createBot(parentBot: EnginePeer.Id, username: String?, title: String?)
    /// `t.me/botinvite/<username>`: the bot's owner picks users to invite; anyone else gets the bot's chat.
    case botInvite(peerId: EnginePeer.Id)
    case textStyle(style: TelegramComposeAIMessageMode.CloudStyle.Custom, initialPreview: AIMessageStylePreview?)
    
    public enum ResolvedCollectible {
        case gift(StarGift.UniqueGift)
        case invalidSlug
        case alreadyBurned
    }
    case collectible(ResolvedCollectible)
    
    public enum ChatsSection {
        case search
        case edit
        case emojiStatus
    }
    case chats(ChatsSection?)
    
    public enum ComposeSection {
        case group
        case channel
        case contact
    }
    case compose(ComposeSection?)
    
    public enum PostStorySection {
        case photo
        case video
        case live
    }
    case postStory(PostStorySection?)
    
    public enum ContactsSection {
        case search
        case sort
        case new
        case invite
        case manage
    }
    case contacts(ContactsSection?)
    
    public enum SettingsSection {
        public enum Legacy {
            case theme
            case devices
            case autoremoveMessages
            case enableLog
            case phonePrivacy
            case loginEmail
        }
        
        case legacy(Legacy)
        case path(String)
    }
    case settings(SettingsSection)
}

public enum ResolveUrlResult {
    case progress
    case result(ResolvedUrl)
}

public struct OpenUserGeneratedUrlConcealedAlertOption {
    public let title: String
    public let action: () -> Void

    public init(title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }
}

public enum NavigateToChatKeepStack {
    case `default`
    case always
    case never
}

public final class ChatPeekTimeout {
    public let deadline: Int32
    public let linkData: String
    
    public init(deadline: Int32, linkData: String) {
        self.deadline = deadline
        self.linkData = linkData
    }
}

public final class ChatGreetingData: Equatable {
    public static func == (lhs: ChatGreetingData, rhs: ChatGreetingData) -> Bool {
        return lhs.uuid == rhs.uuid
    }
    
    public let uuid: UUID
    public let sticker: Signal<TelegramMediaFile?, NoError>
    
    public init(uuid: UUID, sticker: Signal<TelegramMediaFile?, NoError>) {
        self.uuid = uuid
        self.sticker = sticker
    }
}

public enum ChatSearchDomain: Equatable {
    case everything
    case members
    case member(EngineRawPeer)
    case tag(MessageReaction.Reaction)
    
    public static func ==(lhs: ChatSearchDomain, rhs: ChatSearchDomain) -> Bool {
        switch lhs {
        case .everything:
            if case .everything = rhs {
                return true
            } else {
                return false
            }
        case .members:
            if case .members = rhs {
                return true
            } else {
                return false
            }
        case let .member(lhsPeer):
            if case let .member(rhsPeer) = rhs, lhsPeer.isEqual(rhsPeer) {
                return true
            } else {
                return false
            }
        case let .tag(reaction):
            if case .tag(reaction) = rhs {
                return true
            } else {
                return false
            }
        }
    }
}

public enum ChatLocation: Equatable {
    case peer(id: EnginePeer.Id)
    case replyThread(message: ChatReplyThreadMessage)
    case customChatContents
}

public extension ChatLocation {
    var normalized: ChatLocation {
        switch self {
        case .peer, .customChatContents:
            return self
        case let .replyThread(message):
            return .replyThread(message: message.normalized)
        }
    }
    
    var peerId: EnginePeer.Id? {
        switch self {
        case let .peer(peerId):
            return peerId
        case let .replyThread(replyThreadMessage):
            return replyThreadMessage.peerId
        case .customChatContents:
            return nil
        }
    }
    
    var threadId: Int64? {
        switch self {
        case .peer:
            return nil
        case let .replyThread(replyThreadMessage):
            return replyThreadMessage.threadId
        case .customChatContents:
            return nil
        }
    }
}

public enum ChatControllerActivateInput {
    case text
    case entityInput
}

public struct ChatNavigationStackItem: Hashable {
    public var peerId: EnginePeer.Id
    public var threadId: Int64?
    
    public init(peerId: EnginePeer.Id, threadId: Int64?) {
        self.peerId = peerId
        self.threadId = threadId
    }
}

public final class NavigateToChatControllerParams {
    public enum Location {
        case peer(EnginePeer)
        case replyThread(ChatReplyThreadMessage)
        
        public var peerId: EnginePeer.Id {
            switch self {
            case let .peer(peer):
                return peer.id
            case let .replyThread(message):
                return message.peerId
            }
        }
        
        public var threadId: Int64? {
            switch self {
            case .peer:
                return nil
            case let .replyThread(message):
                return message.threadId
            }
        }
        
        public var asChatLocation: ChatLocation {
            switch self {
            case let .peer(peer):
                return .peer(id: peer.id)
            case let .replyThread(message):
                return .replyThread(message: message)
            }
        }
    }
    
    public struct ReportReason {
        public let title: String
        public let option: Data
        public let message: String?
        
        public init(title: String, option: Data, message: String?) {
            self.title = title
            self.option = option
            self.message = message
        }
    }
    
    public let navigationController: NavigationController
    public let chatController: ChatController?
    public let context: AccountContext
    public let chatLocation: Location
    public let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>
    public let subject: ChatControllerSubject?
    public let botStart: ChatControllerInitialBotStart?
    public let attachBotStart: ChatControllerInitialAttachBotStart?
    public let botAppStart: ChatControllerInitialBotAppStart?
    public let updateTextInputState: ChatTextInputState?
    public let activateInput: ChatControllerActivateInput?
    public let keepStack: NavigateToChatKeepStack
    public let useExisting: Bool
    public let useBackAnimation: Bool
    public let purposefulAction: (() -> Void)?
    public let scrollToEndIfExists: Bool
    public let activateMessageSearch: (ChatSearchDomain, String)?
    public let peekData: ChatPeekTimeout?
    public let reportReason: NavigateToChatControllerParams.ReportReason?
    public let animated: Bool
    public let forceAnimatedScroll: Bool
    public let options: NavigationAnimationOptions
    public let parentGroupId: EnginePeerGroupId?
    public let chatListFilter: Int32?
    public let chatNavigationStack: [ChatNavigationStackItem]
    public let changeColors: Bool
    public let setupController: (ChatController) -> Void
    public let completion: (ChatController) -> Void
    public let chatListCompletion: ((ChatListController) -> Void)
    public let pushController: ((ChatController, Bool, @escaping () -> Void) -> Void)?
    public let forceOpenChat: Bool
    public let customChatNavigationStack: [EnginePeer.Id]?
    public let skipAgeVerification: Bool
    /// Whether the chat's back button shows the unread chats Back returns to. Off for a chat opened from
    /// News, whose Back returns to the feed.
    public let showsUnreadChatsBackBadge: Bool
    /// A channel opened from a recommended post: its reads carry the recommendation. Any other way into the chat
    /// (nil) ends a visit it had.
    public let feedRecommendationVisit: EngineFeedRecommendationVisit?
    /// A chat opened from News' For you: a channel neither joined nor in News offers Add to News in its bar, rather
    /// than Add to Chats. Any other way into the chat (false) ends it.
    public let opensFromNewsForYou: Bool
    /// A post For you shows translated, opened in its channel: the chat shows translated in the feed's language for this
    /// visit, whatever is stored for it (`ChatTranslationVisit`). Any other way into the chat (nil) ends it.
    public let translationVisit: ChatTranslationVisit?

    public init(
        navigationController: NavigationController,
        chatController: ChatController? = nil,
        context: AccountContext,
        chatLocation: Location,
        chatLocationContextHolder: Atomic<ChatLocationContextHolder?> = Atomic<ChatLocationContextHolder?>(value: nil),
        subject: ChatControllerSubject? = nil,
        botStart: ChatControllerInitialBotStart? = nil,
        attachBotStart: ChatControllerInitialAttachBotStart? = nil,
        botAppStart: ChatControllerInitialBotAppStart? = nil,
        updateTextInputState: ChatTextInputState? = nil,
        activateInput: ChatControllerActivateInput? = nil,
        keepStack: NavigateToChatKeepStack = .default,
        useExisting: Bool = true,
        useBackAnimation: Bool = false,
        purposefulAction: (() -> Void)? = nil,
        scrollToEndIfExists: Bool = false,
        activateMessageSearch: (ChatSearchDomain, String)? = nil,
        peekData: ChatPeekTimeout? = nil,
        reportReason: NavigateToChatControllerParams.ReportReason? = nil,
        animated: Bool = true,
        forceAnimatedScroll: Bool = false,
        options: NavigationAnimationOptions = [],
        parentGroupId: EnginePeerGroupId? = nil,
        chatListFilter: Int32? = nil,
        chatNavigationStack: [ChatNavigationStackItem] = [],
        changeColors: Bool = false,
        setupController: @escaping (ChatController) -> Void = { _ in },
        pushController: ((ChatController, Bool, @escaping () -> Void) -> Void)? = nil,
        completion: @escaping (ChatController) -> Void = { _ in },
        chatListCompletion: @escaping (ChatListController) -> Void = { _ in },
        forceOpenChat: Bool = false,
        customChatNavigationStack: [EnginePeer.Id]? = nil,
        skipAgeVerification: Bool = false,
        showsUnreadChatsBackBadge: Bool = true,
        feedRecommendationVisit: EngineFeedRecommendationVisit? = nil,
        opensFromNewsForYou: Bool = false,
        translationVisit: ChatTranslationVisit? = nil
    ) {
        self.navigationController = navigationController
        self.chatController = chatController
        self.chatLocationContextHolder = chatLocationContextHolder
        self.context = context
        self.chatLocation = chatLocation
        self.subject = subject
        self.botStart = botStart
        self.attachBotStart = attachBotStart
        self.botAppStart = botAppStart
        self.updateTextInputState = updateTextInputState
        self.activateInput = activateInput
        self.keepStack = keepStack
        self.useExisting = useExisting
        self.useBackAnimation = useBackAnimation
        self.purposefulAction = purposefulAction
        self.scrollToEndIfExists = scrollToEndIfExists
        self.activateMessageSearch = activateMessageSearch
        self.peekData = peekData
        self.reportReason = reportReason
        self.animated = animated
        self.forceAnimatedScroll = forceAnimatedScroll
        self.options = options
        self.parentGroupId = parentGroupId
        self.chatListFilter = chatListFilter
        self.chatNavigationStack = chatNavigationStack
        self.changeColors = changeColors
        self.setupController = setupController
        self.pushController = pushController
        self.completion = completion
        self.chatListCompletion = chatListCompletion
        self.forceOpenChat = forceOpenChat
        self.customChatNavigationStack = customChatNavigationStack
        self.skipAgeVerification = skipAgeVerification
        self.showsUnreadChatsBackBadge = showsUnreadChatsBackBadge
        self.feedRecommendationVisit = feedRecommendationVisit
        self.opensFromNewsForYou = opensFromNewsForYou
        self.translationVisit = translationVisit
    }
    
    public func withSkipAgeVerification(_ skipAgeVerification: Bool) -> NavigateToChatControllerParams {
        return NavigateToChatControllerParams(
            navigationController: self.navigationController,
            chatController: self.chatController,
            context: self.context,
            chatLocation: self.chatLocation,
            chatLocationContextHolder: self.chatLocationContextHolder,
            subject: self.subject,
            botStart: self.botStart,
            attachBotStart: self.attachBotStart,
            botAppStart: self.botAppStart,
            updateTextInputState: self.updateTextInputState,
            activateInput: self.activateInput,
            keepStack: self.keepStack,
            useExisting: self.useExisting,
            useBackAnimation: self.useBackAnimation,
            purposefulAction: self.purposefulAction,
            scrollToEndIfExists: self.scrollToEndIfExists,
            activateMessageSearch: self.activateMessageSearch,
            peekData: self.peekData,
            reportReason: self.reportReason,
            animated: self.animated,
            forceAnimatedScroll: self.forceAnimatedScroll,
            options: self.options,
            parentGroupId: self.parentGroupId,
            chatListFilter: self.chatListFilter,
            chatNavigationStack: self.chatNavigationStack,
            changeColors: self.changeColors,
            setupController: self.setupController,
            pushController: self.pushController,
            completion: self.completion,
            chatListCompletion: self.chatListCompletion,
            forceOpenChat: self.forceOpenChat,
            customChatNavigationStack: self.customChatNavigationStack,
            skipAgeVerification: skipAgeVerification,
            showsUnreadChatsBackBadge: self.showsUnreadChatsBackBadge,
            feedRecommendationVisit: self.feedRecommendationVisit,
            opensFromNewsForYou: self.opensFromNewsForYou,
            translationVisit: self.translationVisit
        )
    }
}

/// A chat shown translated for one visit, whatever is stored for it: News' For you opens a post it shows translated in
/// its channel, in the feed's language. Nothing of it is stored; the chat's translation bar acts on it as on a stored
/// choice, and stores that choice as it always does.
public struct ChatTranslationVisit: Equatable {
    /// The chat it is for: its own history only, not a thread or another chat the controller switches to in place.
    public var peerId: EnginePeer.Id
    /// The language the post is in, as detection names it.
    public var fromLang: String
    /// The language to show, as the post's stored translation names it (`TranslationMessageAttribute.toLang`).
    public var toLang: String
    /// False once the bar's Show Original turned it off: the chat shows its messages as written for the rest of the
    /// visit, and the bar offers the visit's language again.
    public var isEnabled: Bool

    public init(peerId: EnginePeer.Id, fromLang: String, toLang: String, isEnabled: Bool = true) {
        self.peerId = peerId
        self.fromLang = fromLang
        self.toLang = toLang
        self.isEnabled = isEnabled
    }
}

public enum DeviceContactInfoSubject {
    case vcard(EnginePeer?, DeviceContactStableId?, DeviceContactExtendedData)
    case filter(peer: EnginePeer?, contactId: DeviceContactStableId?, contactData: DeviceContactExtendedData, completion: (EnginePeer?, DeviceContactExtendedData) -> Void)
    case create(peer: EnginePeer?, contactData: DeviceContactExtendedData, isSharing: Bool, shareViaException: Bool, completion: (EnginePeer?, DeviceContactStableId, DeviceContactExtendedData) -> Void)

    public var peer: EnginePeer? {
        switch self {
        case let .vcard(peer, _, _):
            return peer
        case let .filter(peer, _, _, _):
            return peer
        case .create:
            return nil
        }
    }
    
    public var contactData: DeviceContactExtendedData {
        switch self {
        case let .vcard(_, _, data):
            return data
        case let .filter(_, _, data, _):
            return data
        case let .create(_, data, _, _, _):
            return data
        }
    }
}

public enum PeerInfoControllerMode {
    public enum PeerInfoMediaKind {
        case photoVideo
        case file
    }
    
    case generic
    case calls(messages: [EngineMessage])
    case group(sourceMessageId: EngineMessage.Id)
    case reaction(EngineMessage.Id)
    case forumTopic(thread: ChatReplyThreadMessage)
    case recommendedChannels
    case myProfile
    case gifts
    case upgradableGifts
    case myProfileGifts
    case groupsInCommon
    case monoforum(EnginePeer.Id)
    case storyAlbum(id: Int64)
    case giftCollection(id: Int64)
    case media(kind: PeerInfoMediaKind, messageIndex: EngineMessage.Index)
    /// Saved Messages' profile where the chat side list shows its chats (the list's header, the chat's header): no Chats tab.
    case chatSideList
}

public enum ContactListActionItemInlineIconPosition {
    case left
    case right
}

public enum ContactListActionItemIcon : Equatable {
    case none
    case generic(UIImage)
    case inline(UIImage, ContactListActionItemInlineIconPosition)
    
    public var image: UIImage? {
        switch self {
        case .none:
            return nil
        case let .generic(image):
            return image
        case let .inline(image, _):
            return image
        }
    }
    
    public static func ==(lhs: ContactListActionItemIcon, rhs: ContactListActionItemIcon) -> Bool {
        switch lhs {
        case .none:
            if case .none = rhs {
                return true
            } else {
                return false
            }
        case let .generic(image):
            if case .generic(image) = rhs {
                return true
            } else {
                return false
            }
        case let .inline(image, position):
            if case .inline(image, position) = rhs {
                return true
            } else {
                return false
            }
        }
    }
}

public enum ChatListSearchFilter: Equatable {
    case chats
    case topics
    case channels
    case apps
    case globalPosts
    case media
    case downloads
    case links
    case files
    case music
    case voice
    case instantVideo
    case peer(EnginePeer.Id, Bool, String, String)
    case date(Int32?, Int32, String)
    case publicPosts
    
    public var id: Int64 {
        switch self {
        case .chats:
            return 0
        case .topics:
            return 1
        case .channels:
            return 2
        case .apps:
            return 3
        case .globalPosts:
            return 4
        case .media:
            return 5
        case .downloads:
            return 6
        case .links:
            return 7
        case .files:
            return 8
        case .music:
            return 9
        case .voice:
            return 10
        case .instantVideo:
            return 11
        case .publicPosts:
            return 12
        case let .peer(peerId, _, _, _):
            return peerId.id._internalGetInt64Value()
        case let .date(_, date, _):
            return Int64(date)
        }
    }
}

public enum InstalledStickerPacksControllerMode {
    case general
    case modal
    case masks
    case emoji
}

public let defaultContactLabel: String = "_$!<Mobile>!$_"

public enum CreateGroupMode {
    case generic
    case supergroup
    case requestPeer(ReplyMarkupButtonRequestPeerType.Group)
}

public protocol AppLockContext: AnyObject {
    var isPasscodeLocked: Signal<Bool, NoError> { get }
    var invalidAttempts: Signal<AccessChallengeAttempts?, NoError> { get }
    var autolockDeadline: Signal<Int32?, NoError> { get }
    
    func lock()
    func unlock()
    
    func beginBiometricAuthentication() -> Disposable
    func failedUnlockAttempt()
    func _internalCrashForPasscodeMigrationTest(isLocked: Bool) throws -> Never
}

public protocol RecentSessionsController: AnyObject {
}

public protocol AttachmentFileController: AnyObject {
}

public struct StoryCameraTransitionIn {
    public weak var sourceView: UIView?
    public let sourceRect: CGRect
    public let sourceCornerRadius: CGFloat
    public let useFillAnimation: Bool
    
    public init(
        sourceView: UIView,
        sourceRect: CGRect,
        sourceCornerRadius: CGFloat,
        useFillAnimation: Bool
    ) {
        self.sourceView = sourceView
        self.sourceRect = sourceRect
        self.sourceCornerRadius = sourceCornerRadius
        self.useFillAnimation = useFillAnimation
    }
}

public struct StoryCameraTransitionOut {
    public weak var destinationView: UIView?
    public let destinationRect: CGRect
    public let destinationCornerRadius: CGFloat
    public let completion: (() -> Void)?
    
    public init(
        destinationView: UIView,
        destinationRect: CGRect,
        destinationCornerRadius: CGFloat,
        completion: (() -> Void)? = nil
    ) {
        self.destinationView = destinationView
        self.destinationRect = destinationRect
        self.destinationCornerRadius = destinationCornerRadius
        self.completion = completion
    }
}

public struct StoryCameraTransitionInCoordinator {
    public let animateIn: () -> Void
    public let updateTransitionProgress: (CGFloat) -> Void
    public let completeWithTransitionProgressAndVelocity: (CGFloat, CGFloat) -> Void
    
    public init(
        animateIn: @escaping () -> Void,
        updateTransitionProgress: @escaping (CGFloat) -> Void,
        completeWithTransitionProgressAndVelocity: @escaping (CGFloat, CGFloat) -> Void
    ) {
        self.animateIn = animateIn
        self.updateTransitionProgress = updateTransitionProgress
        self.completeWithTransitionProgressAndVelocity = completeWithTransitionProgressAndVelocity
    }
}

public class MediaEditorTransitionOutExternalState {
    public var storyTarget: Stories.PendingTarget?
    public var isForcedTarget: Bool
    public var isPeerArchived: Bool
    public var transitionOut: ((Stories.PendingTarget?, Bool) -> StoryCameraTransitionOut?)?
    
    public init(storyTarget: Stories.PendingTarget?, isForcedTarget: Bool,  isPeerArchived: Bool, transitionOut: ((Stories.PendingTarget?, Bool) -> StoryCameraTransitionOut?)?) {
        self.storyTarget = storyTarget
        self.isForcedTarget = isForcedTarget
        self.isPeerArchived = isPeerArchived
        self.transitionOut = transitionOut
    }
}

public struct ChatCameraParams {
    public let allowPhoto: Bool
    public let allowVideo: Bool
    public let isSingleShot: Bool
    public let maxCount: Int
    public let hasAudio: Bool
    public let saveCapturedMedia: Bool
    public let recognizedQRCode: (String) -> Bool
    public let prefersFrontCamera: Bool
    public let mirrorsFrontResult: Bool
    public let documentFrame: ChatCameraDocumentFrame?
    public let locksPortrait: Bool
    public let fixesCameraPosition: Bool

    public init(
        allowPhoto: Bool,
        allowVideo: Bool,
        isSingleShot: Bool,
        maxCount: Int = 100,
        hasAudio: Bool,
        saveCapturedMedia: Bool,
        recognizedQRCode: @escaping (String) -> Bool,
        prefersFrontCamera: Bool = false,
        mirrorsFrontResult: Bool = true,
        documentFrame: ChatCameraDocumentFrame? = nil,
        locksPortrait: Bool = false,
        fixesCameraPosition: Bool = false
    ) {
        self.allowPhoto = allowPhoto
        self.allowVideo = allowVideo
        self.isSingleShot = isSingleShot
        self.maxCount = maxCount
        self.hasAudio = hasAudio
        self.saveCapturedMedia = saveCapturedMedia
        self.recognizedQRCode = recognizedQRCode
        self.prefersFrontCamera = prefersFrontCamera
        self.mirrorsFrontResult = mirrorsFrontResult
        self.documentFrame = documentFrame
        self.locksPortrait = locksPortrait
        self.fixesCameraPosition = fixesCameraPosition
    }
}

public enum CameraScreenMode {
    case story
    case sticker
    case avatar
}

public final class CameraScreenTransitionIn {
    public weak var sourceView: UIView?
    public let sourceRect: CGRect
    public let sourceCornerRadius: CGFloat
    public let useFillAnimation: Bool
    
    public init(
        sourceView: UIView,
        sourceRect: CGRect,
        sourceCornerRadius: CGFloat,
        useFillAnimation: Bool
    ) {
        self.sourceView = sourceView
        self.sourceRect = sourceRect
        self.sourceCornerRadius = sourceCornerRadius
        self.useFillAnimation = useFillAnimation
    }
}

public final class CameraScreenTransitionOut {
    public weak var destinationView: UIView?
    public let destinationRect: CGRect
    public let destinationCornerRadius: CGFloat
    public let completion: (() -> Void)?
    
    public init(
        destinationView: UIView,
        destinationRect: CGRect,
        destinationCornerRadius: CGFloat,
        completion: (() -> Void)? = nil
    ) {
        self.destinationView = destinationView
        self.destinationRect = destinationRect
        self.destinationCornerRadius = destinationCornerRadius
        self.completion = completion
    }
}

public protocol CameraScreen: ViewController {
    func returnFromEditor()
}

public protocol MediaEditorScreen: ViewController {
    var customNavigationController: UINavigationController? { get set }
}

public protocol MediaPickerScreen: ViewController {
    func dismissAnimated()
}

public protocol ChatQrCodeScreen: ViewController {
    func prepareForNavigationExpansion(layout: ContainerViewLayout?, ready: @escaping () -> Void)
}

public extension ChatQrCodeScreen {
    func prepareForNavigationExpansion(layout: ContainerViewLayout?, ready: @escaping () -> Void) {
        ready()
    }
}

public protocol MediaEditorScreenResult {
    var target: Stories.PendingTarget { get }
}

public enum StoryCameraMode {
    case photo
    case video
    case live
}

public enum StickerEditorMode {
    case generic(canSend: Bool)
    case editing
    case addingToPack
    case businessIntro
}

public protocol TelegramRootControllerInterface: NavigationController {
    @discardableResult
    func openStoryCamera(mode: StoryCameraMode, customTarget: Stories.PendingTarget?, resumeLiveStream: Bool, transitionIn: StoryCameraTransitionIn?, transitionedIn: @escaping () -> Void, transitionOut: @escaping (Stories.PendingTarget?, Bool) -> StoryCameraTransitionOut?) -> StoryCameraTransitionInCoordinator?
    func proceedWithStoryUpload(target: Stories.PendingTarget, results: [MediaEditorScreenResult], existingMedia: EngineMedia?, forwardInfo: Stories.PendingForwardInfo?, externalState: MediaEditorTransitionOutExternalState, commit: @escaping (@escaping () -> Void) -> Void)
    
    func getContactsController() -> ViewController?
    func getChatsController() -> ViewController?
    func getSettingsController() -> ViewController?
    
    func getPrivacySettings() -> Promise<AccountPrivacySettings?>?
    func getNotificationExceptions() -> Promise<NotificationExceptionsList?>?
        
    func openContacts()
    func openSettings(edit: Bool)
    func openBirthdaySetup()
    func openPhotoSetup(completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?)
    func openAvatars()
    func startNewCall()
}

public protocol QuickReplySetupScreenInitialData: AnyObject {
}

public protocol AutomaticBusinessMessageSetupScreenInitialData: AnyObject {
}

public protocol ChatbotSetupScreenInitialData: AnyObject {
}

public protocol BusinessIntroSetupScreenInitialData: AnyObject {
}

public protocol CollectibleItemInfoScreenInitialData: AnyObject {
    var collectibleItemInfo: TelegramCollectibleItemInfo { get }
}

public protocol BusinessLinksSetupScreenInitialData: AnyObject {
}

public enum AffiliateProgramSetupScreenMode {
    case editProgram
    case connectedPrograms
}

public protocol AffiliateProgramSetupScreenInitialData: AnyObject {
}

public enum CollectibleItemInfoScreenSubject {
    case phoneNumber(String)
    case username(String)
}


public enum StorySearchControllerScope {
    case query(EnginePeer?, String)
    case location(coordinates: MediaArea.Coordinates, venue: MediaArea.Venue)
}

/// A wallpaper a chat shows without drawing it (Profile v2's chat tabs, Saved and Polls):
/// its host owns, lays out and updates it; the chat takes its look from `look` and makes its bubble and service
/// backgrounds from `backgroundNode`, and never inserts, lays out, retints or animates it.
public final class ChatExternalWallpaper {
    /// A `WallpaperBackgroundNode` (which depends on this module, so it cannot be named here).
    public let backgroundNode: ASDisplayNode
    /// The look the chat shows (its theme, the wallpaper's, its bubbles' corners); the chat waits for the first one.
    public let look: Signal<ChatLook, NoError>
    /// A portal of the whole wallpaper, drawn at the wallpaper's own position on the screen (a profile's chat tab shows the
    /// part of the profile's wallpaper under its area below the tab strip).
    public let makeContentPortal: () -> PortalView?

    public init(backgroundNode: ASDisplayNode, look: Signal<ChatLook, NoError>, makeContentPortal: @escaping () -> PortalView?) {
        self.backgroundNode = backgroundNode
        self.look = look
        self.makeContentPortal = makeContentPortal
    }
}

public struct ChatControllerParams {
    public let forcedTheme: PresentationTheme?
    public let forcedNavigationBarTheme: PresentationTheme?
    public let forcedWallpaper: TelegramWallpaper?
    public let hideTopPanels: Bool
    /// An embedded chat's wallpaper, owned by its host (`ChatExternalWallpaper`).
    public let externalWallpaper: ChatExternalWallpaper?

    public init(
        forcedTheme: PresentationTheme? = nil,
        forcedNavigationBarTheme: PresentationTheme? = nil,
        forcedWallpaper: TelegramWallpaper? = nil,
        hideTopPanels: Bool = false,
        externalWallpaper: ChatExternalWallpaper? = nil
    ) {
        self.forcedTheme = forcedTheme
        self.forcedNavigationBarTheme = forcedNavigationBarTheme
        self.forcedWallpaper = forcedWallpaper
        self.hideTopPanels = hideTopPanels
        self.externalWallpaper = externalWallpaper
    }
}

public enum ChatOpenWebViewSource: Equatable {
    case generic
    case menu
    case inline(bot: EnginePeer)
}

public final class BotPreviewEditorTransitionOut {
    public weak var destinationView: UIView?
    public let destinationRect: CGRect
    public let destinationCornerRadius: CGFloat
    public let completion: (() -> Void)?
    
    public init(destinationView: UIView?, destinationRect: CGRect, destinationCornerRadius: CGFloat, completion: (() -> Void)?) {
        self.destinationView = destinationView
        self.destinationRect = destinationRect
        self.destinationCornerRadius = destinationCornerRadius
        self.completion = completion
    }
}

public protocol MiniAppListScreenInitialData: AnyObject {
}

public enum JoinAffiliateProgramScreenMode {
    public final class Join {
        public let initialTargetPeer: EnginePeer
        public let canSelectTargetPeer: Bool
        public let completion: (EnginePeer) -> Void
        
        public init(initialTargetPeer: EnginePeer, canSelectTargetPeer: Bool, completion: @escaping (EnginePeer) -> Void) {
            self.initialTargetPeer = initialTargetPeer
            self.canSelectTargetPeer = canSelectTargetPeer
            self.completion = completion
        }
    }

    public final class Active {
        public let targetPeer: EnginePeer
        public let bot: EngineConnectedStarRefBotsContext.Item
        public let copyLink: (EngineConnectedStarRefBotsContext.Item) -> Void
        
        public init(targetPeer: EnginePeer, bot: EngineConnectedStarRefBotsContext.Item, copyLink: @escaping (EngineConnectedStarRefBotsContext.Item) -> Void) {
            self.targetPeer = targetPeer
            self.bot = bot
            self.copyLink = copyLink
        }
    }

    case join(Join)
    case active(Active)
}

public enum JoinSubjectScreenMode {
    public final class Group {
        public enum VerificationStatus {
            case fake
            case scam
            case verified
        }

        public let link: String
        public let isGroup: Bool
        public let isPublic: Bool
        public let isRequest: Bool
        public let verificationStatus: VerificationStatus?
        public let nameColor: PeerNameColor?
        public let image: TelegramMediaImageRepresentation?
        public let title: String
        public let about: String?
        public let memberCount: Int32
        public let members: [EnginePeer]
        
        public init(link: String, isGroup: Bool, isPublic: Bool, isRequest: Bool, verificationStatus: VerificationStatus?, nameColor: PeerNameColor?, image: TelegramMediaImageRepresentation?, title: String, about: String?, memberCount: Int32, members: [EnginePeer]) {
            self.link = link
            self.isGroup = isGroup
            self.isPublic = isPublic
            self.isRequest = isRequest
            self.verificationStatus = verificationStatus
            self.nameColor = nameColor
            self.image = image
            self.title = title
            self.about = about
            self.memberCount = memberCount
            self.members = members
        }
    }
    
    public final class GroupCall {
        public let id: Int64
        public let accessHash: Int64
        public let slug: String
        public let inviter: EnginePeer?
        public let members: [EnginePeer]
        public let totalMemberCount: Int
        public let info: JoinCallLinkInformation
        public let enableMicrophoneByDefault: Bool
        
        public init(id: Int64, accessHash: Int64, slug: String, inviter: EnginePeer?, members: [EnginePeer], totalMemberCount: Int, info: JoinCallLinkInformation, enableMicrophoneByDefault: Bool) {
            self.id = id
            self.accessHash = accessHash
            self.slug = slug
            self.inviter = inviter
            self.members = members
            self.totalMemberCount = totalMemberCount
            self.info = info
            self.enableMicrophoneByDefault = enableMicrophoneByDefault
        }
    }
    
    case group(Group)
    case groupCall(GroupCall)
}

public enum OldChannelsControllerIntent {
    case join
    case create
    case upgrade
}

public enum ChatRankInfoScreenRole {
    case creator
    case admin
    case member
}

public enum SendInviteLinkScreenSubject {
    public enum GroupCall {
        case existing(link: String)
        case create
    }
    
    case chat(peer: EnginePeer, link: String?)
    case groupCall(GroupCall)
}

public enum StarsWithdrawalScreenSubject {
    public enum PaidMessageKind {
        case privacy
        case postSuggestion
    }
    
    case withdraw(completion: (Int64) -> Void)
    case enterAmount(current: StarsAmount, minValue: StarsAmount, fractionAfterCommission: Int, kind: PaidMessageKind, completion: (Int64) -> Void)
    case postSuggestion(channel: EnginePeer, isFromAdmin: Bool, current: CurrencyAmount, timestamp: Int32?, completion: (CurrencyAmount, Int32?) -> Void)
    case postSuggestionModification(current: CurrencyAmount, timestamp: Int32?, completion: (CurrencyAmount, Int32?) -> Void)
    case starGiftOffer(peer: EnginePeer, gift: StarGift.UniqueGift, completion: (CurrencyAmount, Int32) -> Void)
    /// `completion` gets the amount, the duration and `done`, which the caller calls once the next step is ready
    /// (`true`: the screen closes) or has failed (`false`: it stays, for another attempt); the button shows progress until then.
    case starGiftOnchainOffer(gift: StarGift.UniqueGift, completion: (Int64, Int32, @escaping (Bool) -> Void) -> Void)
}

public enum ChannelMembersSearchControllerMode {
    case promote
    case ban
    case inviteToCall
    case ownershipTransfer
}

public enum ChannelMembersSearchFilter {
    case exclude([EnginePeer.Id])
    case disable([EnginePeer.Id])
    case excludeNonMembers
    case excludeBots
}

public final class ChannelMembersSearchControllerParams {
    public let context: AccountContext
    public let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    public let peerId: EnginePeer.Id
    public let forceTheme: PresentationTheme?
    public let mode: ChannelMembersSearchControllerMode
    public let filters: [ChannelMembersSearchFilter]
    public let openPeer: (EnginePeer, RenderedChannelParticipant?) -> Void
    
    public init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
        peerId: EnginePeer.Id,
        forceTheme: PresentationTheme? = nil,
        mode: ChannelMembersSearchControllerMode,
        filters: [ChannelMembersSearchFilter] = [],
        openPeer: @escaping (EnginePeer, RenderedChannelParticipant?) -> Void
    ) {
        self.context = context
        self.updatedPresentationData = updatedPresentationData
        self.peerId = peerId
        self.forceTheme = forceTheme
        self.mode = mode
        self.filters = filters
        self.openPeer = openPeer
    }
}

public protocol ChannelMembersSearchController: ViewController {
    var copyInviteLink: (() -> Void)? { get set }
}

public final class TextProcessingScreenSendContextActions {
    public let peerId: EnginePeer.Id
    public let send: (ComposedRichMessage, ChatSendMessageActionSheetController.SendMode, ChatSendMessageActionSheetController.SendParameters?) -> Void
    public let schedule: (ComposedRichMessage, ChatSendMessageActionSheetController.SendParameters?) -> Void
    
    public init(peerId: EnginePeer.Id, send: @escaping (ComposedRichMessage, ChatSendMessageActionSheetController.SendMode, ChatSendMessageActionSheetController.SendParameters?) -> Void, schedule: @escaping (ComposedRichMessage, ChatSendMessageActionSheetController.SendParameters?) -> Void) {
        self.peerId = peerId
        self.send = send
        self.schedule = schedule
    }
}

public enum TextProcessingScreenMode {
    case edit(saveRestoreStateId: EnginePeer.Id?, completion: (ComposedRichMessage) -> Void, send: ((ComposedRichMessage) -> Void)?, sendContextActions: TextProcessingScreenSendContextActions?)
    case translate(fromLanguage: String?, applyResult: ((ComposedRichMessage) -> Void)?)
    case preview(style: TelegramComposeAIMessageMode.CloudStyle.Custom, authorPeer: EnginePeer?, initialPreview: AIMessageStylePreview?, isAlreadyAdded: Bool, added: () -> Void)
    case generate(completion: (ComposedRichMessage) -> Void)
}

public enum EmojiStatusSelectionControllerMode {
    case statusSelection
    case backgroundSelection(completion: (TelegramMediaFile?) -> Void)
    case customStatusSelection(completion: (TelegramMediaFile?, Int32?) -> Void)
    case quickReactionSelection(completion: () -> Void)
}

public enum WalletInfoScreenMode: Equatable, CaseIterable {
    case wallet
    case gram
    case firstGrams
    case recovery
}

public enum WalletImportScreenMode: Equatable {
    case importWallet
    case enterRecoveryPhrase
    case enableBackup(expectedAddress: String)
    case verify(words: [String], keyRotation: Bool = false, allowsRepeatedCompletion: Bool = false)
}

public enum WalletWordsScreenMode: Equatable {
    case view
    case verify
    case replacement
    case backupDisable(updateSecretPhrase: Bool)
}

/// What a feed bubble's text selection asks its host to do (the selection's menu: Copy, Share, Look Up, Speak,
/// Translate; a feed bubble offers no Quote).
public enum ChatMessageFeedTextSelectionAction {
    case copy(NSAttributedString)
    case share(String)
    case lookUp(String)
    case speak(String)
    case translate(String, [MessageTextEntity], canCopy: Bool)
}

/// A feed bubble whose text can be selected (a post on its long press's card): where the selection's menu goes and
/// who performs its actions.
public final class ChatMessageFeedTextSelection {
    /// The node the selection's menu converts its rects into.
    public let rootNode: () -> ASDisplayNode?
    /// Presents the selection's menu above the context menu the bubble is in.
    public let presentInGlobalOverlay: (ViewController, Any?) -> Void
    public let perform: (ChatMessageFeedTextSelectionAction) -> Void

    public init(rootNode: @escaping () -> ASDisplayNode?, presentInGlobalOverlay: @escaping (ViewController, Any?) -> Void, perform: @escaping (ChatMessageFeedTextSelectionAction) -> Void) {
        self.rootNode = rootNode
        self.presentInGlobalOverlay = presentInGlobalOverlay
        self.perform = perform
    }
}

/// The screen a feed row's bubble shows the chat's long-press menus over: a link's (Open, the other way of opening it,
/// Copy Link, Add to Reading List), a mention's, a hashtag's and a phone number's (`openChatMessageFeedLongTap`): the
/// menu, its toasts and alerts, and what it opens and pushes.
public final class ChatMessageFeedLinkMenu {
    /// The screen the menu is presented over and what it opens is pushed from.
    public let controller: () -> ViewController?
    /// The window area the rows show in: the lifted link and the menu keep inside it.
    public let contentAreaInScreenSpace: () -> CGRect?
    /// Presents the reverse open's confirmation (`.window(.root)`) or a Copy toast (`.current`).
    public let present: (ViewController, PresentationContextType) -> Void
    /// Open in Browser / Open in App was confirmed and the link resolved: it opens now.
    public let willOpenResolved: (ResolvedUrl) -> Void
    /// What Open in Browser / Open in App opens when the link is no web page.
    public let openResolved: (_ result: ResolvedUrl, _ forceExternal: Bool) -> Void
    /// The menu was presented (true) or dismissed: the screen's reads stop while it is open, as a chat's do.
    public let isOpenUpdated: (Bool) -> Void
    /// Holds Open in Browser / Open in App in progress (its confirmation, the link's resolution): the screen's, so a
    /// row laid out again meanwhile does not cancel it.
    public let navigationActionDisposable: MetaDisposable

    public init(controller: @escaping () -> ViewController?, contentAreaInScreenSpace: @escaping () -> CGRect?, present: @escaping (ViewController, PresentationContextType) -> Void, willOpenResolved: @escaping (ResolvedUrl) -> Void, openResolved: @escaping (_ result: ResolvedUrl, _ forceExternal: Bool) -> Void, isOpenUpdated: @escaping (Bool) -> Void, navigationActionDisposable: MetaDisposable) {
        self.controller = controller
        self.contentAreaInScreenSpace = contentAreaInScreenSpace
        self.present = present
        self.willOpenResolved = willOpenResolved
        self.openResolved = openResolved
        self.isOpenUpdated = isOpenUpdated
        self.navigationActionDisposable = navigationActionDisposable
    }
}

/// What a feed row's message bubble does on a tap in its content.
public final class ChatMessageFeedItemActions {
    public let openUrl: (String) -> Void
    /// A tap on media the bubble shows (a link preview's photo, a file): true when handled.
    public let openMessage: (EngineMessage) -> Bool
    public let openPeer: (EnginePeer) -> Void
    public let openInstantPage: (EngineMessage) -> Void
    /// A tap on a reply header: the message it replies to.
    public let navigateToMessage: (EngineMessage.Id) -> Void
    /// The bubble asks to be laid out again (`ChatControllerInteraction.requestMessageUpdate`: a spoiler revealed, a
    /// quote toggled, a widget resized). The host decides what it applies.
    public let requestUpdate: () -> Void
    /// Set for a bubble whose text can be selected (`ChatMessageItemView.setTextSelectionAvailable`); nil, the
    /// feed's rows, keeps the selection's hooks inert.
    public let textSelection: ChatMessageFeedTextSelection?
    /// A search's query, highlighted in the bubble's text as a chat's in-message search highlights it.
    public let searchTextHighlight: String?
    /// The language the post's translation is on its way into (`ChatMessageItemAssociatedData.translateToLanguage`): a
    /// text with no translation stored into it shimmers, and a stored one shows, as in a translated chat.
    public let translateToLanguage: String?
    /// Set where a long press on a link, a mention, a hashtag or a phone number opens the chat's menu for it; nil, the
    /// post's card, opens none.
    public let linkMenu: ChatMessageFeedLinkMenu?

    public init(openUrl: @escaping (String) -> Void, openMessage: @escaping (EngineMessage) -> Bool, openPeer: @escaping (EnginePeer) -> Void, openInstantPage: @escaping (EngineMessage) -> Void, navigateToMessage: @escaping (EngineMessage.Id) -> Void, requestUpdate: @escaping () -> Void = {}, textSelection: ChatMessageFeedTextSelection? = nil, searchTextHighlight: String? = nil, translateToLanguage: String? = nil, linkMenu: ChatMessageFeedLinkMenu? = nil) {
        self.openUrl = openUrl
        self.openMessage = openMessage
        self.openPeer = openPeer
        self.openInstantPage = openInstantPage
        self.navigateToMessage = navigateToMessage
        self.requestUpdate = requestUpdate
        self.textSelection = textSelection
        self.searchTextHighlight = searchTextHighlight
        self.translateToLanguage = translateToLanguage
        self.linkMenu = linkMenu
    }
}

public protocol SharedAccountContext: AnyObject {
    var sharedContainerPath: String { get }
    var basePath: String { get }
    var networkArguments: NetworkInitializationArguments { get }
    var mainWindow: Window1? { get }
    var accountManager: AccountManager<TelegramAccountManagerTypes> { get }
    var appLockContext: AppLockContext { get }
    
    var currentPresentationData: Atomic<PresentationData> { get }
    var presentationData: Signal<PresentationData, NoError> { get }
    
    var currentAutomaticMediaDownloadSettings: MediaAutoDownloadSettings { get }
    var automaticMediaDownloadSettings: Signal<MediaAutoDownloadSettings, NoError> { get }
    var currentAutodownloadSettings: Atomic<AutodownloadSettings> { get }
    var immediateExperimentalUISettings: ExperimentalUISettings { get }
    var currentInAppNotificationSettings: Atomic<InAppNotificationSettings> { get }
    var currentMediaInputSettings: Atomic<MediaInputSettings> { get }
    var currentStickerSettings: Atomic<StickerSettings> { get }
    var currentMediaDisplaySettings: Atomic<MediaDisplaySettings> { get }
    var currentChatSettings: Atomic<ChatSettings> { get }
    
    var energyUsageSettings: EnergyUsageSettings { get }
    
    var applicationBindings: TelegramApplicationBindings { get }
    
    var authorizationPushConfiguration: Signal<AuthorizationCodePushNotificationConfiguration?, NoError> { get }
    var firebaseSecretStream: Signal<[String: String], NoError> { get }
    
    var mediaManager: MediaManager { get }
    var locationManager: DeviceLocationManager? { get }
    var callManager: PresentationCallManager? { get }
    var contactDataManager: DeviceContactDataManager? { get }
    
    var activeAccountContexts: Signal<(primary: AccountContext?, accounts: [(AccountRecordId, AccountContext, Int32)], currentAuth: UnauthorizedAccount?), NoError> { get }
    /// On a cold start with several accounts, the primary account's context as soon as it is ready, before
    /// `activeAccountContexts` publishes it together with the others; it emits nothing in any other case, nor once
    /// `activeAccountContexts` has been published. Use it only for what may appear before the other accounts open.
    var launchPrimaryAccountContext: Signal<AccountContext?, NoError> { get }
    var activeAccountsWithInfo: Signal<(primary: AccountRecordId?, accounts: [AccountWithInfo]), NoError> { get }
        
    var presentGlobalController: (ViewController, Any?) -> Void { get }
    var presentCrossfadeController: () -> Void { get }
    
    func makeTempAccountContext(account: Account) -> AccountContext
    
    func updateNotificationTokensRegistration()
    func setAccountUserInterfaceInUse(_ id: AccountRecordId) -> Disposable
    func handleTextLinkAction(context: AccountContext, peerId: EnginePeer.Id?, navigateDisposable: MetaDisposable, controller: ViewController, action: TextLinkItemActionType, itemLink: TextLinkItem, sourceView: UIView?, sourceRect: CGRect?)
    func openSearch(filter: ChatListSearchFilter, query: String?)
    func navigateToChat(accountId: AccountRecordId, peerId: EnginePeer.Id, messageId: EngineMessage.Id?)
    func openChatMessage(_ params: OpenChatMessageParams) -> Bool
    func messageFromPreloadedChatHistoryViewForLocation(id: EngineMessage.Id, location: ChatHistoryLocationInput, context: AccountContext, chatLocation: ChatLocation, subject: ChatControllerSubject?, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>, tag: EngineHistoryViewInputTag?) -> Signal<(EngineMessage.Index?, Bool), NoError>
    
    func makeOverlayAudioPlayerController(context: AccountContext, chatLocation: ChatLocation, type: MediaManagerPlayerType, initialMessageId: EngineMessage.Id, initialOrder: MusicPlaybackSettingsOrder, playlistLocation: SharedMediaPlaylistLocation?, parentNavigationController: NavigationController?) -> ViewController & OverlayAudioPlayerController
    /// A peer's profile, built from what the device already has (the async opening, 2026-11-12): v2's profile awaits its
    /// local data only, so its tabs, story ring and chat theme are on the first frame; today's screen returns at once.
    /// Most opens go through `pushPeerInfoController`, which keeps only the latest one.
    @MainActor
    func makePeerInfoController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool, fromChat: Bool, requestsContext: PeerInvitationImportersContext?) async -> ViewController?
    /// Whether `peer` has a profile screen: a community has none (its chat opens instead).
    func peerHasInfoController(_ peer: EnginePeer) -> Bool
    /// Opens `peer`'s profile through `push` once its local data is read (`makePeerInfoController`). Only the latest
    /// open pushes: a newer open supersedes this one, and so does `source`, when given, leaving its window.
    @MainActor
    func pushPeerInfoController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peer: EnginePeer, mode: PeerInfoControllerMode, avatarInitiallyExpanded: Bool, fromChat: Bool, requestsContext: PeerInvitationImportersContext?, source: ViewController?, push: @escaping (ViewController) -> Void)
    func makeChannelAdminController(context: AccountContext, peerId: EnginePeer.Id, adminId: EnginePeer.Id, initialParticipant: ChannelParticipant) -> ViewController?
    func makeDeviceContactInfoController(context: ShareControllerAccountContext, environment: ShareControllerEnvironment, subject: DeviceContactInfoSubject, completed: (() -> Void)?, cancelled: (() -> Void)?) -> ViewController
    func makeComposeController(context: AccountContext) -> ViewController
    func makeChatListController(context: AccountContext, location: ChatListControllerLocation, controlsHistoryPreload: Bool, hideNetworkActivityStatus: Bool, previewing: Bool, enableDebugActions: Bool, isSideList: Bool) -> ChatListController
    func makeChatController(context: AccountContext, chatLocation: ChatLocation, subject: ChatControllerSubject?, botStart: ChatControllerInitialBotStart?, mode: ChatControllerPresentationMode, params: ChatControllerParams?) -> ChatController
    func makeChatHistoryListNode(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>),
        chatLocation: ChatLocation,
        chatLocationContextHolder: Atomic<ChatLocationContextHolder?>,
        tag: EngineHistoryViewInputTag?,
        source: ChatHistoryListSource,
        subject: ChatControllerSubject?,
        controllerInteraction: ChatControllerInteractionProtocol,
        selectedMessages: Signal<Set<EngineMessage.Id>?, NoError>,
        mode: ChatHistoryListMode
    ) -> ChatHistoryListNode
    func subscribeChatListData(context: AccountContext, location: ChatListControllerLocation) -> Signal<EngineChatList, NoError>
    func makeChatMessagePreviewItem(context: AccountContext, messages: [EngineMessage], theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder, forcedResourceStatus: FileMediaResourceStatus?, tapMessage: ((EngineMessage) -> Void)?, clickThroughMessage: ((UIView?, CGPoint?) -> Void)?, backgroundNode: ASDisplayNode?, availableReactions: AvailableReactions?, accountPeer: EnginePeer?, isCentered: Bool, isPreview: Bool, isStandalone: Bool, rank: String?, rankRole: ChatRankInfoScreenRole?, isGiftMessageComposerPreview: Bool, activateGiftMessageInput: (() -> Void)?, requestUpdate: (() -> Void)?) -> ListViewItem
    /// A message bubble's content for a feed row (the News tab's expanded post): the bubble's text, link preview and
    /// other content, drawn without the bubble's background and author line. The host draws the channel line and the
    /// photos and videos (the item never shows them).
    func makeChatMessageFeedItem(context: AccountContext, messages: [EngineMessage], presentationData: PresentationData, accountPeer: EnginePeer?, actions: ChatMessageFeedItemActions) -> ListViewItem
    func makeChatMessageDateHeaderItem(context: AccountContext, timestamp: Int32, theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder) -> ListViewItemHeader
    func makeChatMessageAvatarHeaderItem(context: AccountContext, timestamp: Int32, peer: EnginePeer, message: EngineMessage, theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder) -> ListViewItemHeader
    func makePeerSharedMediaController(context: AccountContext, peerId: EnginePeer.Id) -> ViewController?
    func makeContactSelectionController(_ params: ContactSelectionControllerParams) -> ContactSelectionController
    func makeContactMultiselectionController(_ params: ContactMultiselectionControllerParams) -> ContactMultiselectionController
    func makePeerSelectionController(_ params: PeerSelectionControllerParams) -> PeerSelectionController
    func makeProxySettingsController(context: AccountContext) -> ViewController
    func makeLocalizationListController(context: AccountContext) -> ViewController
    func makeCreateGroupController(context: AccountContext, peerIds: [EnginePeer.Id], initialTitle: String?, mode: CreateGroupMode, completion: ((EnginePeer.Id, @escaping () -> Void) -> Void)?) -> ViewController
    func makeCreateChannelController(context: AccountContext, completion: @escaping (EnginePeer.Id, @escaping () -> Void) -> Void) -> ViewController
    func openRequestedPeerSelection(context: AccountContext, botId: EnginePeer.Id?, botName: String, peerType: ReplyMarkupButtonRequestPeerType, maxQuantity: Int32, push: @escaping (ViewController) -> Void, present: @escaping (ViewController) -> Void, completion: @escaping ([EnginePeer.Id]) -> Void)
    func makeChatRecentActionsController(context: AccountContext, peer: EnginePeer, adminPeerId: EnginePeer.Id?, starsState: StarsRevenueStats?) -> ViewController
    func makePrivacyAndSecurityController(context: AccountContext) -> ViewController
    func makeBioPrivacyController(context: AccountContext, settings: Promise<AccountPrivacySettings?>, present: @escaping (ViewController) -> Void)
    func makeBirthdayPrivacyController(context: AccountContext, settings: Promise<AccountPrivacySettings?>, openedFromBirthdayScreen: Bool, present: @escaping (ViewController) -> Void)
    func makeSetupTwoFactorAuthController(context: AccountContext) -> ViewController
    func makeStorageManagementController(context: AccountContext) -> ViewController
    func makeAttachmentFileController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, audio: Bool, bannedSendMedia: (Int32, Bool)?, presentGallery: @escaping () -> Void, presentFiles: @escaping () -> Void, presentDocumentScanner: (() -> Void)?, send: @escaping ([AnyMediaReference], Bool, Int32?, NSAttributedString?) -> Void) -> AttachmentFileController
    func makeGalleryCaptionPanelView(context: AccountContext, chatLocation: ChatLocation, isScheduledMessages: Bool, isFile: Bool, hasTimer: Bool, customEmojiAvailable: Bool, present: @escaping (ViewController) -> Void, presentInGlobalOverlay: @escaping (ViewController) -> Void, getNavigationController: @escaping () -> NavigationController?) -> NSObject?
    func makeHashtagSearchController(context: AccountContext, peer: EnginePeer?, query: String, stories: Bool, forceDark: Bool) -> ViewController
    func makeStorySearchController(context: AccountContext, scope: StorySearchControllerScope, listContext: SearchStoryListContext?) -> ViewController
    func makeMyStoriesController(context: AccountContext, isArchive: Bool) -> ViewController
    func makeStorySelectionController(context: AccountContext, peerId: EnginePeer.Id, excludeIds: [Int32], completion: @escaping ([EngineStoryItem]) -> Void) -> ViewController
    func makeArchiveSettingsController(context: AccountContext) -> ViewController
    func makeFilterSettingsController(context: AccountContext, modal: Bool, scrollToTags: Bool, dismissed: (() -> Void)?) -> ViewController
    func makeBusinessSetupScreen(context: AccountContext) -> ViewController
    func makeChatbotSetupScreen(context: AccountContext, initialData: ChatbotSetupScreenInitialData) -> ViewController
    func makeChatbotSetupScreenInitialData(context: AccountContext) -> Signal<ChatbotSetupScreenInitialData, NoError>
    func makeBusinessLocationSetupScreen(context: AccountContext, initialValue: TelegramBusinessLocation?, completion: @escaping (TelegramBusinessLocation?) -> Void) -> ViewController
    func makeBusinessHoursSetupScreen(context: AccountContext, initialValue: TelegramBusinessHours?, completion: @escaping (TelegramBusinessHours?) -> Void) -> ViewController
    func makeAutomaticBusinessMessageSetupScreen(context: AccountContext, initialData: AutomaticBusinessMessageSetupScreenInitialData, isAwayMode: Bool) -> ViewController
    func makeAutomaticBusinessMessageSetupScreenInitialData(context: AccountContext) -> Signal<AutomaticBusinessMessageSetupScreenInitialData, NoError>
    func makeQuickReplySetupScreen(context: AccountContext, initialData: QuickReplySetupScreenInitialData) -> ViewController
    func makeQuickReplySetupScreenInitialData(context: AccountContext) -> Signal<QuickReplySetupScreenInitialData, NoError>
    func makeBusinessIntroSetupScreen(context: AccountContext, initialData: BusinessIntroSetupScreenInitialData) -> ViewController
    func makeBusinessIntroSetupScreenInitialData(context: AccountContext) -> Signal<BusinessIntroSetupScreenInitialData, NoError>
    func makeBusinessLinksSetupScreen(context: AccountContext, initialData: BusinessLinksSetupScreenInitialData) -> ViewController
    func makeBusinessLinksSetupScreenInitialData(context: AccountContext) -> Signal<BusinessLinksSetupScreenInitialData, NoError>
    func makeCollectibleItemInfoScreen(context: AccountContext, initialData: CollectibleItemInfoScreenInitialData) -> ViewController
    func makeCollectibleItemInfoScreenInitialData(context: AccountContext, peerId: EnginePeer.Id, subject: CollectibleItemInfoScreenSubject) -> Signal<CollectibleItemInfoScreenInitialData?, NoError>
    func makeBotSettingsScreen(context: AccountContext, peerId: EnginePeer.Id?) -> ViewController
    func makeEditForumTopicScreen(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64, threadInfo: EngineMessageHistoryThread.Info, isHidden: Bool) -> ViewController
    
    func navigateToChatController(_ params: NavigateToChatControllerParams)
    func navigateToForumChannel(context: AccountContext, peerId: EnginePeer.Id, navigationController: NavigationController)
    func navigateToForumThread(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64, messageId: EngineMessage.Id?,  navigationController: NavigationController, activateInput: ChatControllerActivateInput?, scrollToEndIfExists: Bool, keepStack: NavigateToChatKeepStack, animated: Bool) -> Signal<Never, NoError>
    func chatControllerForForumThread(context: AccountContext, peerId: EnginePeer.Id, threadId: Int64) -> Signal<ChatController, NoError>
    func openStorageUsage(context: AccountContext)
    func openLocationScreen(context: AccountContext, messageId: EngineMessage.Id, navigationController: NavigationController)
    func openExternalUrl(context: AccountContext, urlContext: OpenURLContext, url: String, forceExternal: Bool, presentationData: PresentationData, navigationController: NavigationController?, dismissInput: @escaping () -> Void)
    func chatAvailableMessageActions(engine: TelegramEngine, accountPeerId: EnginePeer.Id, messageIds: Set<EngineMessage.Id>, keepUpdated: Bool) -> Signal<ChatAvailableMessageActions, NoError>
    func chatAvailableMessageActions(engine: TelegramEngine, accountPeerId: EnginePeer.Id, messageIds: Set<EngineMessage.Id>, messages: [EngineMessage.Id: EngineMessage], peers: [EnginePeer.Id: EnginePeer]) -> Signal<ChatAvailableMessageActions, NoError>
    func resolveUrl(context: AccountContext, peerId: EnginePeer.Id?, url: String, skipUrlAuth: Bool) -> Signal<ResolvedUrl, NoError>
    func resolveUrlWithProgress(context: AccountContext, peerId: EnginePeer.Id?, url: String, skipUrlAuth: Bool) -> Signal<ResolveUrlResult, NoError>
    func openResolvedUrl(_ resolvedUrl: ResolvedUrl, context: AccountContext, urlContext: OpenURLContext, navigationController: NavigationController?, forceExternal: Bool, forceUpdate: Bool, openPeer: @escaping (EnginePeer, ChatControllerInteractionNavigateToPeer) -> Void, sendFile: ((FileMediaReference) -> Void)?, sendSticker: ((FileMediaReference, UIView?, CGRect?) -> Bool)?, sendEmoji: ((String, ChatTextInputTextCustomEmojiAttribute) -> Void)?, requestMessageActionUrlAuth: ((MessageActionUrlSubject) -> Void)?, joinVoiceChat: ((EnginePeer.Id, String?, CachedChannelData.ActiveCall) -> Void)?, present: @escaping (ViewController, Any?) -> Void, dismissInput: @escaping () -> Void, contentContext: Any?, progress: Promise<Bool>?, completion: (() -> Void)?)
    func openUserGeneratedUrl(context: AccountContext, peerId: EnginePeer.Id?, url: String, webpage: TelegramMediaWebpage?, concealed: Bool, forceConcealed: Bool, skipUrlAuth: Bool, skipConcealedAlert: Bool, forceDark: Bool, present: @escaping (ViewController) -> Void, openResolved: @escaping (ResolvedUrl) -> Void, progress: Promise<Bool>?, alertDisplayUpdated: ((ViewController?) -> Void)?, concealedAlertOption: OpenUserGeneratedUrlConcealedAlertOption?) -> Disposable
    func openAddContact(context: AccountContext, peer: EnginePeer?, firstName: String, lastName: String, phoneNumber: String, label: String, present: @escaping (ViewController, Any?) -> Void, pushController: @escaping (ViewController) -> Void, completed: @escaping () -> Void)
    func openAddPersonContact(context: AccountContext, peerId: EnginePeer.Id, pushController: @escaping (ViewController) -> Void, present: @escaping (ViewController, Any?) -> Void)
    func presentContactsWarningSuppression(context: AccountContext, present: (ViewController, Any?) -> Void)
    func displaySetPhoto(
        parentController: ViewController,
        context: AccountContext,
        peer: EnginePeer,
        completion: @escaping (UIImage?) -> Void,
        completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?
    )
    func displaySetPhoto(
        parentController: ViewController,
        context: AccountContext,
        peer: EnginePeer,
        canDelete: Bool,
        performDelete: @escaping () -> Void,
        completion: @escaping (UIImage?) -> Void,
        completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?
    )
    func displaySetPhoto(
        parentController: ViewController,
        context: AccountContext,
        peer: EnginePeer,
        canDelete: Bool,
        performDelete: @escaping () -> Void,
        options: SetPhotoOptions,
        completion: @escaping (UIImage?) -> Void,
        completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?
    )
    func makeSuggestedAvatarEditor(context: AccountContext, message: EngineMessage, image: TelegramMediaImage, senderName: String, sourceView: UIView?, completion: @escaping (Any, @escaping () -> Void) -> Void) -> ViewController?
    func openAddPeerMembers(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, parentController: ViewController, groupPeer: EnginePeer, selectAddMemberDisposable: MetaDisposable, addMemberDisposable: MetaDisposable)
    func makeInstantPageController(context: AccountContext, message: EngineMessage, sourcePeerType: MediaAutoDownloadPeerType?) -> ViewController?
    func makeInstantPageController(context: AccountContext, webPage: TelegramMediaWebpage, anchor: String?, sourceLocation: InstantPageSourceLocation) -> ViewController
    func openChatWallpaper(context: AccountContext, message: EngineMessage, present: @escaping (ViewController, Any?) -> Void)
    func makeRecentSessionsController(context: AccountContext, activeSessionsContext: ActiveSessionsContext) -> ViewController & RecentSessionsController
    /// SIM binding's SIM Verification screen (India); `startsMainAction` starts its main action on first appearance.
    func makeSimVerificationScreen(context: AccountContext, startsMainAction: Bool) -> ViewController
    func makeChatQrCodeScreen(context: AccountContext, peer: EnginePeer, threadId: Int64?, temporary: Bool) -> ViewController
    func makePremiumIntroController(context: AccountContext, source: PremiumIntroSource, forceDark: Bool, dismissed: (() -> Void)?) -> ViewController
    func makePremiumIntroController(sharedContext: SharedAccountContext, engine: TelegramEngineUnauthorized, inAppPurchaseManager: InAppPurchaseManager, source: PremiumIntroSource, proceed: (() -> Void)?) -> ViewController
    func makePremiumDemoController(context: AccountContext, subject: PremiumDemoSubject, forceDark: Bool, action: @escaping () -> Void, dismissed: (() -> Void)?) -> ViewController
    func makePremiumLimitController(context: AccountContext, subject: PremiumLimitSubject, count: Int32, forceDark: Bool, cancel: @escaping () -> Void, action: @escaping () -> Bool) -> ViewController
    func makeStarsGiftController(context: AccountContext, birthdays: [EnginePeer.Id: TelegramBirthday]?, completion: @escaping (([EnginePeer.Id]) -> Void)) -> ViewController
    func makePremiumGiftController(context: AccountContext, source: PremiumGiftSource, completion: (([EnginePeer.Id]) -> Signal<Never, TransferStarGiftError>)?, withdraw: ((StarGiftReference, Bool, String?) -> Signal<Never, WithdrawStarGiftError>)?) -> ViewController
    func makeGiftOptionsController(context: AccountContext, peerId: EnginePeer.Id, premiumOptions: [CachedPremiumGiftOption], hasBirthday: Bool, completion: (() -> Void)?) -> ViewController
    /// `collectiblesOnly`: the collectibles alone, without Premium's header and the gift tabs.
    func makeGiftCollectiblesController(context: AccountContext, peerId: EnginePeer.Id, collectiblesOnly: Bool) -> ViewController
    func makeGiftStoreController(context: AccountContext, peerId: EnginePeer.Id, gift: StarGift.Gift) -> ViewController
    func makeGiftMarketController(context: AccountContext, linkParameters: [String: String]?) -> ViewController
    func makePremiumPrivacyControllerController(context: AccountContext, subject: PremiumPrivacySubject, peerId: EnginePeer.Id) -> ViewController
    func makePremiumBoostLevelsController(context: AccountContext, peerId: EnginePeer.Id, subject: BoostSubject, boostStatus: ChannelBoostStatus, myBoostStatus: MyBoostStatus, forceDark: Bool, openStats: (() -> Void)?) -> ViewController
    func makeStickerPackScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, mainStickerPack: StickerPackReference, stickerPacks: [StickerPackReference], loadedStickerPacks: [LoadedStickerPack], actionTitle: String?, isEditing: Bool, expandIfNeeded: Bool, parentNavigationController: NavigationController?, sendSticker: ((FileMediaReference, UIView?, CGRect?) -> Bool)?, actionPerformed: (([StickerPackScreenActionResult]) -> Void)?) -> ViewController
    func makeCameraScreen(context: AccountContext, mode: CameraScreenMode, cameraHolder: Any?, transitionIn: CameraScreenTransitionIn?, transitionOut: @escaping (Bool) -> CameraScreenTransitionOut?, completion: @escaping (Any, @escaping () -> Void) -> Void, transitionedOut: (() -> Void)?) -> ViewController
    func makeChatCameraScreen(context: AccountContext, parameters: ChatCameraScreenParameters, cameraHolder: Any?, transitionIn: CameraScreenTransitionIn?, transitionOut: @escaping (Bool) -> CameraScreenTransitionOut?, transitionedOut: (() -> Void)?) -> ViewController
    func makeMediaPickerScreen(context: AccountContext, hasSearch: Bool, completion: @escaping (Any) -> Void) -> ViewController
    func makeQrCodePhotoPickerScreen(context: AccountContext, completion: @escaping (PHAsset) -> Void) -> ViewController
    func makePassportAttachmentFlow(context: AccountContext, intent: PassportCaptureIntent, present: @escaping (ViewController) -> Void, completion: @escaping ([TelegramMediaResource]) -> Void) -> Void
    func makeChatMediaGalleryController(context: AccountContext, parameters: ChatMediaGalleryParameters) -> ViewController?
    func makeWallpaperMediaEditor(context: AccountContext, asset: PHAsset, screenImage: UIImage, cropRect: CGRect, previousState: Any?, referenceView: UIView, apply: @escaping (UIImage?, Any?) -> Void, fullSizeApply: @escaping (UIImage?) -> Void, beginTransitionOut: @escaping (Bool) -> Void, finishTransitionOut: @escaping () -> Void) -> ViewController
    func makeStoryMediaEditorScreen(context: AccountContext, source: Any?, text: String?, link: (url: String, name: String?)?, remainingCount: Int32, completion: @escaping ([MediaEditorScreenResult], MediaEditorTransitionOutExternalState, @escaping (@escaping () -> Void) -> Void) -> Void) -> ViewController
    func makeBotPreviewEditorScreen(context: AccountContext, source: Any?, target: Stories.PendingTarget, transitionArguments: (UIView, CGRect, UIImage?)?, transitionOut: @escaping () -> BotPreviewEditorTransitionOut?, externalState: MediaEditorTransitionOutExternalState, completion: @escaping (MediaEditorScreenResult, @escaping (@escaping () -> Void) -> Void) -> Void, cancelled: @escaping () -> Void) -> ViewController
    func makeStickerEditorScreen(context: AccountContext, source: Any?, mode: StickerEditorMode, transitionArguments: (UIView, CGRect, UIImage?)?, completion: @escaping (TelegramMediaFile, [String], @escaping () -> Void) -> Void, cancelled: @escaping () -> Void) -> ViewController
    func makeStickerMediaPickerScreen(context: AccountContext, getSourceRect: @escaping () -> CGRect?, completion: @escaping (Any?, UIView?, CGRect, UIImage?, Bool, @escaping (Bool?) -> (UIView, CGRect)?, @escaping () -> Void) -> Void, dismissed: @escaping () -> Void) -> ViewController
    func makeEmojiClearGroupContextController(presentationData: PresentationData, title: String, sourceView: UIView, sourceRect: CGRect, action: @escaping () -> Void) -> ViewController
    func makeAvatarMediaPickerScreen(context: AccountContext, peerType: PeerType, getSourceRect: @escaping () -> CGRect?, canDelete: Bool, performDelete: @escaping () -> Void, completion: @escaping (Any?, UIView?, CGRect, UIImage?, Bool, @escaping (Bool?) -> (UIView, CGRect)?, @escaping () -> Void) -> Void, dismissed: @escaping () -> Void) -> (ViewController?, Any?)
    func makeStoryMediaPickerScreen(context: AccountContext, isDark: Bool, forCollage: Bool, selectionLimit: Int?, getSourceRect: @escaping () -> CGRect, completion: @escaping (Any, UIView, CGRect, UIImage?, @escaping (Bool?) -> (UIView, CGRect)?, @escaping () -> Void) -> Void, multipleCompletion: @escaping ([Any], Bool) -> Void, dismissed: @escaping () -> Void, groupsPresented: @escaping () -> Void) -> ViewController
    func makeStickerPickerScreen(context: AccountContext, inputData: Promise<StickerPickerInput>, completion: @escaping (FileMediaReference) -> Void) -> ViewController
    func makeProxySettingsController(sharedContext: SharedAccountContext, account: UnauthorizedAccount) -> ViewController
    func makeDataAndStorageController(context: AccountContext, sensitiveContent: Bool) -> ViewController
    func makeInstalledStickerPacksController(context: AccountContext, mode: InstalledStickerPacksControllerMode, forceTheme: PresentationTheme?) -> ViewController
    func makeChannelStatsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peerId: EnginePeer.Id, boosts: Bool, boostStatus: ChannelBoostStatus?) -> ViewController
    func makeMessagesStatsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, messageId: EngineMessage.Id) -> ViewController
    func makePollStatsScreen(context: AccountContext, messageId: EngineMessage.Id) -> ViewController
    func makeStoryStatsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peerId: EnginePeer.Id, storyId: Int32, storyItem: EngineStoryItem, fromStory: Bool) -> ViewController
    func makeStarsTransactionsScreen(context: AccountContext, starsContext: StarsContext) -> ViewController
    func makeStarsPurchaseScreen(context: AccountContext, starsContext: StarsContext, options: [Any], purpose: StarsPurchasePurpose, targetPeerId: EnginePeer.Id?, customTheme: PresentationTheme?, completion: @escaping (Int64) -> Void) -> ViewController
    func makeStarsTransferScreen(context: AccountContext, starsContext: StarsContext, invoice: TelegramMediaInvoice, source: BotPaymentInvoiceSource, extendedMedia: [TelegramExtendedMedia], inputData: Signal<(StarsContext.State, BotPaymentForm, EnginePeer?, EnginePeer?)?, NoError>, completion: @escaping (Bool) -> Void) -> ViewController
    func makeStarsSubscriptionTransferScreen(context: AccountContext, starsContext: StarsContext, invoice: TelegramMediaInvoice, link: String, inputData: Signal<(StarsContext.State, BotPaymentForm, EnginePeer?, EnginePeer?)?, NoError>, navigateToPeer: @escaping (EnginePeer) -> Void) -> ViewController
    func makeStarsTransactionScreen(context: AccountContext, transaction: StarsContext.State.Transaction, peer: EnginePeer) -> ViewController
    func makeStarsReceiptScreen(context: AccountContext, receipt: BotPaymentReceipt) -> ViewController
    func makeStarsSubscriptionScreen(context: AccountContext, subscription: StarsContext.State.Subscription, update: @escaping (Bool) -> Void) -> ViewController
    func makeStarsSubscriptionScreen(context: AccountContext, peer: EnginePeer, pricing: StarsSubscriptionPricing, importer: PeerInvitationImportersState.Importer, usdRate: Double) -> ViewController
    func makeStarsStatisticsScreen(context: AccountContext, peerId: EnginePeer.Id, revenueContext: StarsRevenueStatsContext) -> ViewController
    func makeStarsAmountScreen(context: AccountContext, initialValue: Int64?, completion: @escaping (Int64) -> Void) -> ViewController
    func makeStarsWithdrawalScreen(context: AccountContext, stats: StarsRevenueStats, completion: @escaping (Int64) -> Void) -> ViewController
    func makeStarsWithdrawalScreen(context: AccountContext, subject: StarsWithdrawalScreenSubject) -> ViewController
    func makeStarGiftResellScreen(context: AccountContext, gift: StarGift.UniqueGift, update: Bool, completion: @escaping (CurrencyAmount) -> Void) -> ViewController
    func makeStarsGiftScreen(context: AccountContext, message: EngineMessage) -> ViewController
    func makeStarsGiveawayBoostScreen(context: AccountContext, peerId: EnginePeer.Id, boost: ChannelBoostersContext.State.Boost) -> ViewController
    func makeStarsIntroScreen(context: AccountContext) -> ViewController
    func makeWalletScreen(context: AccountContext, subject: WalletScreenSubject) -> ViewController
    func makeWalletReceiveScreen(context: AccountContext, address: String) -> ViewController
    func makeWalletReceiveScreen(context: AccountContext, address: String, isOwnWallet: Bool) -> ViewController
    func makeWalletReceiveScreen(context: AccountContext, address: String, appeared: @escaping () -> Void) -> ViewController
    func makeWalletImportScreen(context: AccountContext, mode: WalletImportScreenMode, completion: (() -> Void)?) -> ViewController
    func makeWalletSettingsScreen(context: AccountContext) -> ViewController
    func makeWalletAppsScreen(context: AccountContext) -> ViewController
    func makeWalletWordsScreen(context: AccountContext, words: [String], verify: Bool, dismissOnBackgroundOrLock: Bool, completion: (() -> Void)?) -> ViewController
    func makeWalletWordsScreen(context: AccountContext, words: [String], mode: WalletWordsScreenMode, completion: (() -> Void)?) -> ViewController
    func makeWalletInfoScreen(context: AccountContext, mode: WalletInfoScreenMode, completion: (() -> Void)?) -> ViewController
    func makeWalletInfoScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>), mode: WalletInfoScreenMode, completion: (() -> Void)?) -> ViewController
    func makeWalletConnectScreen(context: AccountContext, walletContext: WalletContext, request: WalletContext.TonConnectRequest, cancelled: @escaping () -> Void, connect: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void) -> ViewController
    /// The TON Connect window. `requester`: a Telegram peer that asks instead of a dApp (a message widget's bot), its
    /// avatar in the header; `ignoresTouchesFor`: seconds after it loads that it takes no touch (0 for a dApp).
    func makeWalletTransferScreen(context: AccountContext, walletContext: WalletContext, request: WalletContext.TonConnectOperationRequest, requester: EnginePeer?, ignoresTouchesFor: Double, cancelled: @escaping () -> Void, confirm: @escaping (@escaping (Result<Void, WalletContext.WalletError>) -> Void) -> Void) -> ViewController
    func makeWalletTransactionScreen(context: AccountContext, transaction: WalletContext.Transaction, fromChat: Bool, decryptCommentOnOpen: Bool) -> ViewController
    func makeWalletTransactionScreen(context: AccountContext, walletContext: WalletContext, transaction: WalletContext.Transaction, fromChat: Bool, decryptCommentOnOpen: Bool) -> ViewController
    func makeWalletTransactionScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>), walletContext: WalletContext, transaction: WalletContext.Transaction, fromChat: Bool, decryptCommentOnOpen: Bool) -> ViewController
    func makeWalletTransactionPreviewScreen(context: AccountContext, walletContext: WalletContext, preparedTransfer: WalletContext.PreparedTransfer, dismissSendScreen: @escaping () -> Void) -> ViewController
    func makeWalletTransactionPreviewScreen(context: AccountContext, walletContext: WalletContext, address: String, amount: Int64, sendAll: Bool, comment: String?, initialFee: Int64?, dismissSendScreen: @escaping () -> Void) -> ViewController
    func makeWalletTransactionPreviewScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>), walletContext: WalletContext, address: String, amount: Int64, sendAll: Bool, comment: String?, initialFee: Int64?, dismissSendScreen: @escaping () -> Void) -> ViewController
    func makeWalletTransactionPreviewScreen(context: AccountContext, walletContext: WalletContext, address: String, recipientPeer: EnginePeer?, collectible: WalletContext.Collectible, comment: String?, dismissSendScreen: @escaping () -> Void) -> ViewController
    func makeWalletCollectibleScreen(context: AccountContext, walletContext: WalletContext, collectible: WalletContext.Collectible, stickerHost: WalletCollectibleStickerHost?, collectibleSent: @escaping (String) -> Void, giftUpdated: @escaping (StarGift.UniqueGift) -> Void, openTransfer: Bool) -> ViewController
    func authorizeWalletAccess(context: AccountContext, completion: @escaping (Bool) -> Void)
    func makeGiftViewScreen(context: AccountContext, message: EngineMessage, shareStory: ((StarGift.UniqueGift) -> Void)?) -> ViewController
    func makeGiftViewScreen(context: AccountContext, gift: StarGift.UniqueGift, shareStory: ((StarGift.UniqueGift) -> Void)?, openChatTheme: (() -> Void)?, dismissed: (() -> Void)?) -> ViewController
    func makeGiftViewScreen(context: AccountContext, profileGift: ProfileGiftsContext.State.StarGift, profileGiftsContext: ProfileGiftsContext?, dismissed: (() -> Void)?) -> ViewController
    func makeGiftWearPreviewScreen(context: AccountContext, gift: StarGift, attributes: [StarGift.UniqueGift.Attribute]?) -> ViewController
    func makeGiftUpgradePreviewScreen(context: AccountContext, gift: StarGift.Gift, attributes: [StarGift.UniqueGift.Attribute], peerName: String) -> ViewController
    func makeGiftAuctionInfoScreen(context: AccountContext, auctionContext: GiftAuctionContext, completion: (() -> Void)?) -> ViewController
    func makeGiftAuctionBidScreen(context: AccountContext, toPeerId: EnginePeer.Id, text: String?, entities: [MessageTextEntity]?, hideName: Bool, auctionContext: GiftAuctionContext, acquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>?) -> ViewController
    func makeGiftAuctionViewScreen(context: AccountContext, auctionContext: GiftAuctionContext, peerId: EnginePeer.Id?, completion: @escaping (Signal<[GiftAuctionAcquiredGift], NoError>, [StarGift.UniqueGift.Attribute]?) -> Void) -> ViewController
    func makeGiftAuctionActiveBidsScreen(context: AccountContext) -> ViewController
    func makeGiftOfferScreen(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, gift: StarGift.UniqueGift, peer: EnginePeer, amount: CurrencyAmount, commit: @escaping () -> Void) -> ViewController
    func makeGiftUpgradeVariantsScreen(context: AccountContext, gift: StarGift, crafted: Bool, attributes: [StarGift.UniqueGift.Attribute], selectedAttributes: [StarGift.UniqueGift.Attribute]?, focusedAttribute: StarGift.UniqueGift.Attribute?) -> ViewController
    func makeGiftAuctionWearPreviewScreen(context: AccountContext, auctionContext: GiftAuctionContext, acquiredGifts: Signal<[GiftAuctionAcquiredGift], NoError>?, attributes: [StarGift.UniqueGift.Attribute], completion: @escaping () -> Void) -> ViewController
    func makeGiftCraftScreen(context: AccountContext, gift: StarGift.UniqueGift, profileGiftsContext: ProfileGiftsContext?) -> ViewController
    func makeGiftDemoScreen(context: AccountContext) -> ViewController
    func makeStorySharingScreen(context: AccountContext, subject: StorySharingSubject, parentController: ViewController) -> ViewController
    func makeContentReportScreen(context: AccountContext, subject: ReportContentSubject, forceDark: Bool, present: @escaping (ViewController) -> Void, completion: @escaping () -> Void, requestSelectMessages: ((String, Data, String?) -> Void)?)
    func presentExternalShare(context: AccountContext, subject: ShareControllerSubject, shareAsLink: Bool)
    func makeShareScreen(context: AccountContext, params: ShareControllerParams) -> ViewController
    func makeMiniAppListScreenInitialData(context: AccountContext) -> Signal<MiniAppListScreenInitialData, NoError>
    func makeMiniAppListScreen(context: AccountContext, initialData: MiniAppListScreenInitialData) -> ViewController
    func makeIncomingMessagePrivacyScreen(context: AccountContext, value: GlobalPrivacySettings.NonContactChatsPrivacy, exceptions: SelectivePrivacySettings, update: @escaping (GlobalPrivacySettings.NonContactChatsPrivacy) -> Void) -> ViewController
    func openBotApp(context: AccountContext, parentController: ViewController, botApp: BotApp?, botPeer: EnginePeer, payload: String?, mode: ResolvedStartAppMode, isOnramp: Bool, willOpen: @escaping () -> Void, completion: @escaping () -> Void)
    func openWebApp(context: AccountContext, parentController: ViewController, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, botPeer: EnginePeer, chatPeer: EnginePeer?, threadId: Int64?, buttonText: String, url: String, simple: Bool, source: ChatOpenWebViewSource, skipTermsOfService: Bool, payload: String?, verifyAgeCompletion: ((Int) -> Void)?)
    func openJoinChatWebView(context: AccountContext, parentController: ViewController, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, webView: JoinChatWebView, chatTitle: String)
    func makeAffiliateProgramSetupScreenInitialData(context: AccountContext, peerId: EnginePeer.Id, mode: AffiliateProgramSetupScreenMode) -> Signal<AffiliateProgramSetupScreenInitialData, NoError>
    func makeAffiliateProgramSetupScreen(context: AccountContext, initialData: AffiliateProgramSetupScreenInitialData) -> ViewController
    func makeAffiliateProgramJoinScreen(context: AccountContext, sourcePeer: EnginePeer, commissionPermille: Int32, programDuration: Int32?, revenuePerUser: Double, mode: JoinAffiliateProgramScreenMode) -> ViewController
    func makeJoinSubjectScreen(context: AccountContext, mode: JoinSubjectScreenMode) -> ViewController
    func makeOldChannelsController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, intent: OldChannelsControllerIntent, completed: @escaping (Bool) -> Void) -> ViewController
    func makeGalleryController(context: AccountContext, source: GalleryControllerItemSource, streamSingleVideo: Bool, isPreview: Bool) -> ViewController
    func makeAccountFreezeInfoScreen(context: AccountContext) -> ViewController
    func makeSendInviteLinkScreen(context: AccountContext, subject: SendInviteLinkScreenSubject, peers: [TelegramForbiddenInvitePeer], theme: PresentationTheme?) -> ViewController
    func makeCommunitiesScreen(context: AccountContext, peerId: EnginePeer.Id?) -> ViewController
    func makeCommunityAddScreen(context: AccountContext, communityId: EnginePeer.Id, peerId: EnginePeer.Id, completed: @escaping (Bool) -> Void) -> ViewController
    func makeCommunityAddScreen(context: AccountContext, communityId: EnginePeer.Id, peerId: EnginePeer.Id, requiresConfirmation: Bool, completed: @escaping (Bool) -> Void) -> ViewController
    func makeCommunityAddScreen(context: AccountContext, peerId: EnginePeer.Id, initialVisibility: Bool, completed: @escaping (Bool) -> Void) -> ViewController
    func makeCommunityEditScreen(context: AccountContext, communityId: EnginePeer.Id) -> ViewController
    func makeCommunityEditScreen(context: AccountContext, mode: CommunityEditScreenMode, completed: @escaping () -> Void) -> ViewController
    func makeCommunityRequestsScreen(context: AccountContext, communityId: EnginePeer.Id, existingContext: CommunityPeerLinkRequestsContext?) -> ViewController
    func makeCommunityViewScreen(context: AccountContext, communityId: EnginePeer.Id, mode: CommunityViewScreenMode) -> ViewController
    func makeCommunityPeerSelectionScreen(context: AccountContext, communityId: EnginePeer.Id, selectionOptions: CommunityPeerSelectionOptions) -> ViewController
    func makeCocoonInfoScreen(context: AccountContext) -> ViewController
    func makeLinkEditController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, text: String, link: String?, apply: @escaping (String?, TelegramMediaWebpage?) -> Void) -> ViewController

    @available(iOS 13.0, *)
    func makePostSuggestionsSettingsScreen(context: AccountContext, peerId: EnginePeer.Id) async -> ViewController
    
    func makeForumSettingsScreen(context: AccountContext, peerId: EnginePeer.Id) -> ViewController
        
    func makeBirthdayPickerScreen(context: AccountContext, settings: Promise<AccountPrivacySettings?>, openSettings: @escaping () -> Void, completion: @escaping (TelegramBirthday) -> Void) -> ViewController
    func makeBirthdaySuggestionScreen(context: AccountContext, peerId: EnginePeer.Id, completion: @escaping (TelegramBirthday) -> Void) -> ViewController
    func makeBirthdayAcceptSuggestionScreen(context: AccountContext, birthday: TelegramBirthday, settings: Promise<AccountPrivacySettings?>, openSettings: @escaping () -> Void, completion: @escaping (TelegramBirthday) -> Void) -> ViewController
    
    func makeChannelMembersSearchController(params: ChannelMembersSearchControllerParams) -> ChannelMembersSearchController
    
    func makeDebugSettingsController(context: AccountContext?) -> ViewController?
    
    func openCreateGroupCallUI(context: AccountContext, peerIds: [EnginePeer.Id], parentController: ViewController)
    
    func makeNewContactScreen(context: AccountContext, peer: EnginePeer?, firstName: String?, lastName: String?, phoneNumber: String?, shareViaException: Bool, contactData: DeviceContactExtendedData?, completion: @escaping (EnginePeer?, DeviceContactStableId?, DeviceContactExtendedData?) -> Void) -> ViewController
    
    func makeLoginEmailSetupController(context: AccountContext, blocking: Bool, emailPattern: String?, canAutoDismissIfNeeded: Bool, navigationController: NavigationController?, completion: @escaping () -> Void, dismiss: @escaping () -> Void) -> ViewController
    func makePasskeySetupController(context: AccountContext, displaySkip: Bool, navigationController: NavigationController?, completion: @escaping () -> Void, dismiss: @escaping () -> Void) -> ViewController
    func makeChatCustomRankSetupScreen(context: AccountContext, peerId: EnginePeer.Id, participantId: EnginePeer.Id, rank: String?, role: ChatRankInfoScreenRole) -> ViewController
    func makePeerCopyProtectionInfoScreen(context: AccountContext, completion: @escaping () -> Void) -> ViewController
    func makeChatRankInfoScreen(context: AccountContext, chatPeer: EnginePeer, userPeer: EnginePeer, role: ChatRankInfoScreenRole, rank: String, canChange: Bool, completion: @escaping () -> Void) -> ViewController
    func makeChatRankPreviewItem(context: AccountContext, peer: EnginePeer, rank: String, rankRole: ChatRankInfoScreenRole, theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder, sectionId: Int32) -> ListViewItem
    func makeTextProcessingScreen(
        context: AccountContext,
        theme: PresentationTheme?,
        mode: TextProcessingScreenMode,
        inputText: ComposedRichMessage,
        copyResult: ((ComposedRichMessage) -> Void)?,
        translateChat: ((String) -> Void)?
    ) async -> ViewController
    func makeCreateBotScreen(
        context: AccountContext,
        parentBot: EnginePeer.Id,
        initialUsername: String?,
        initialTitle: String?,
        openAutomatically: Bool,
        viaDeeplink: Bool,
        completion: @escaping (EnginePeer.Id?) -> Void
    ) async -> ViewController?
    func makeEmojiStatusSelectionController(context: AccountContext, mode: EmojiStatusSelectionControllerMode, sourceView: UIView, emojiContent: Signal<AnyObject, NoError>, currentSelection: Int64?, color: UIColor?, destinationItemView: @escaping () -> UIView?) -> ViewController
    
    func navigateToCurrentCall()
    var hasOngoingCall: ValuePromise<Bool> { get }
    var immediateHasOngoingCall: Bool { get }
    
    var enablePreloads: Promise<Bool> { get }
    var hasPreloadBlockingContent: Promise<Bool> { get }
    
    var deviceContactPhoneNumbers: Promise<Set<String>> { get }
    
    var hasGroupCallOnScreen: Signal<Bool, NoError> { get }
    var currentGroupCallController: ViewController? { get }
        
    func switchToAccount(id: AccountRecordId, fromSettingsController settingsController: ViewController?, withChatListController chatListController: ViewController?)
    func beginNewAuth(testingEnvironment: Bool)
}

public protocol ComposeController: ViewController {
}

public protocol ChatLocationContextHolder: AnyObject {
}

public protocol AccountGroupCallContext: AnyObject {
}

public protocol AccountGroupCallContextCache: AnyObject {
}

public struct ChatSendMessageActionSheetControllerSendParameters {
    public struct Effect {
        public let id: Int64
        
        public init(id: Int64) {
            self.id = id
        }
    }
    
    public var effect: Effect?
    public var textIsAboveMedia: Bool
    
    public init(
        effect: Effect?,
        textIsAboveMedia: Bool
    ) {
        self.effect = effect
        self.textIsAboveMedia = textIsAboveMedia
    }
}

public enum ChatSendMessageActionSheetControllerSendMode {
    case generic
    case silently
    case whenOnline
}

public protocol ChatSendMessageActionSheetControllerSourceSendButtonNode: ASDisplayNode {
    func makeCustomContents() -> UIView?
    /// The tint of a send button drawn as glass (bubble mode off), so the send menu's copy of it is the same glass; nil
    /// for a flat one.
    var sendButtonGlassTintColor: UIColor? { get }
    /// Where that glass is, in the node's own coordinates, so the copy keeps its size and place.
    var sendButtonGlassFrame: CGRect? { get }
    /// The scale the button is drawn at now (a long press presses it in), so the copy starts from the size it has; nil
    /// for a source that does not report it, whose copy starts pressed in.
    var sendButtonDisplayScale: CGFloat? { get }
}

public extension ChatSendMessageActionSheetControllerSourceSendButtonNode {
    var sendButtonGlassTintColor: UIColor? {
        return nil
    }
    
    var sendButtonGlassFrame: CGRect? {
        return nil
    }
    
    var sendButtonDisplayScale: CGFloat? {
        return nil
    }
}

public protocol ChatSendMessageActionSheetController: ViewController {
    typealias SendMode = ChatSendMessageActionSheetControllerSendMode
    typealias SendParameters = ChatSendMessageActionSheetControllerSendParameters
}

public enum StickerPackScreenActionKind {
    case add
    case remove(positionInList: Int)
}

public struct StickerPackScreenActionResult {
    public let info: StickerPackCollectionInfo
    public let items: [StickerPackItem]
    public let action: StickerPackScreenActionKind

    public init(info: StickerPackCollectionInfo, items: [StickerPackItem], action: StickerPackScreenActionKind) {
        self.info = info
        self.items = items
        self.action = action
    }
}

public protocol AccountContext: AnyObject {
    var sharedContext: SharedAccountContext { get }
    var account: Account { get }
    var engine: TelegramEngine { get }
    var twoStepAuthData: Promise<TwoStepAuthData?> { get }
    
    var liveLocationManager: LiveLocationManager? { get }
    var fetchManager: FetchManager { get }
    var prefetchManager: PrefetchManager? { get }
    var downloadedMediaStoreManager: DownloadedMediaStoreManager { get }
    var peerChannelMemberCategoriesContextsManager: PeerChannelMemberCategoriesContextsManager { get }
    var wallpaperUploadManager: WallpaperUploadManager? { get }
    var inAppPurchaseManager: InAppPurchaseManager? { get }
    var starsContext: StarsContext? { get }
    var tonContext: StarsContext? { get }
    var walletContext: WalletContext? { get }
    var giftAuctionsManager: GiftAuctionsManager? { get }
    
    var currentLimitsConfiguration: Atomic<LimitsConfiguration> { get }
    var currentContentSettings: Atomic<ContentSettings> { get }
    var currentAppConfiguration: Atomic<AppConfiguration> { get }
    var currentCountriesConfiguration: Atomic<CountriesConfiguration> { get }
    
    var cachedGroupCallContexts: AccountGroupCallContextCache { get }
    
    var animationCache: AnimationCache { get }
    var animationRenderer: MultiAnimationRenderer { get }
    
    var animatedEmojiStickers: Signal<[String: [StickerPackItem]], NoError> { get }
    var animatedEmojiStickersValue: [String: [StickerPackItem]] { get }
    var additionalAnimatedEmojiStickers: Signal<[String: [Int: StickerPackItem]], NoError> { get }
    var premiumGiftStickers: Signal<[Int32: StickerPackItem], NoError> { get }
    var premiumGiftStickersValue: [Int32: StickerPackItem] { get }
    var tonGiftStickers: Signal<[Int32: StickerPackItem], NoError> { get }
    var tonGiftStickersValue: [Int32: StickerPackItem] { get }
    var availableReactions: Signal<AvailableReactions?, NoError> { get }
    var availableMessageEffects: Signal<AvailableMessageEffects?, NoError> { get }
    
    var isPremium: Bool { get }
    var isFrozen: Bool { get }
    var userLimits: EngineConfiguration.UserLimits { get }
    var peerNameColors: PeerNameColors { get }
    
    var imageCache: AnyObject? { get }
    
    func storeSecureIdPassword(password: String)
    func getStoredSecureIdPassword() -> String?
    
    func chatLocationInput(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> EngineChatLocationInput
    func chatLocationOutgoingReadState(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<EngineMessage.Id?, NoError>
    func chatLocationUnreadCount(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>) -> Signal<Int, NoError>
    func applyMaxReadIndex(for location: ChatLocation, contextHolder: Atomic<ChatLocationContextHolder?>, messageIndex: EngineMessage.Index)

    func scheduleGroupCall(peerId: EnginePeer.Id, parentController: ViewController)
    func joinGroupCall(peerId: EnginePeer.Id, invite: String?, requestJoinAsPeerId: ((@escaping (EnginePeer.Id?) -> Void) -> Void)?, activeCall: EngineGroupCallDescription)
    func joinConferenceCall(call: JoinCallLinkInformation, isVideo: Bool, unmuteByDefault: Bool)
    func requestCall(peerId: EnginePeer.Id, isVideo: Bool, completion: @escaping () -> Void)
    
    func getAppConfigValue(_ key: String) -> Any?
}

public struct AntiSpamBotConfiguration {
    public static var defaultValue: AntiSpamBotConfiguration {
        return AntiSpamBotConfiguration(antiSpamBotId: nil, minimumGroupParticipants: 100)
    }
    
    public let antiSpamBotId: EnginePeer.Id?
    public let minimumGroupParticipants: Int32
    
    fileprivate init(antiSpamBotId: EnginePeer.Id?, minimumGroupParticipants: Int32) {
        self.antiSpamBotId = antiSpamBotId
        self.minimumGroupParticipants = minimumGroupParticipants
    }
    
    public static func with(appConfiguration: AppConfiguration) -> AntiSpamBotConfiguration {
        if let data = appConfiguration.data, let botIdString = data["telegram_antispam_user_id"] as? String, let botIdValue = Int64(botIdString), let groupSize = data["telegram_antispam_group_size_min"] as? Double {
            return AntiSpamBotConfiguration(antiSpamBotId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(botIdValue)), minimumGroupParticipants: Int32(groupSize))
        } else {
            return .defaultValue
        }
    }
}

public struct StoriesConfiguration {
    public enum PostingAvailability {
        case enabled
        case premium
        case disabled
    }
    
    public enum CaptionEntitiesAvailability {
        case enabled
        case premium
    }
    
    static var defaultValue: StoriesConfiguration {
        return StoriesConfiguration(posting: .disabled, captionEntities: .premium, venueSearchBot: "foursquare")
    }
    
    public let posting: PostingAvailability
    public let captionEntities: CaptionEntitiesAvailability
    public let venueSearchBot: String
    
    fileprivate init(posting: PostingAvailability, captionEntities: CaptionEntitiesAvailability, venueSearchBot: String) {
        self.posting = posting
        self.captionEntities = captionEntities
        self.venueSearchBot = venueSearchBot
    }
    
    public static func with(appConfiguration: AppConfiguration) -> StoriesConfiguration {
        if let data = appConfiguration.data {
            let posting: PostingAvailability
            let captionEntities: CaptionEntitiesAvailability
            let venueSearchBot: String
            if let postingString = data["stories_posting"] as? String {
                switch postingString {
                case "enabled":
                    posting = .enabled
                case "premium":
                    posting = .premium
                default:
                    posting = .disabled
                }
            } else {
                posting = .disabled
            }
            if let entitiesString = data["stories_entities"] as? String {
                switch entitiesString {
                case "enabled":
                    captionEntities = .enabled
                default:
                    captionEntities = .premium
                }
            } else {
                captionEntities = .premium
            }
            if let venueSearchBotString = data["stories_venue_search_username"] as? String {
                venueSearchBot = venueSearchBotString
            } else {
                venueSearchBot = "foursquare"
            }
            return StoriesConfiguration(posting: posting, captionEntities: captionEntities, venueSearchBot: venueSearchBot)
        } else {
            return .defaultValue
        }
    }
}

public struct StickersSearchConfiguration {
    static var defaultValue: StickersSearchConfiguration {
        return StickersSearchConfiguration(disableLocalSuggestions: false)
    }
    
    public let disableLocalSuggestions: Bool
    
    fileprivate init(disableLocalSuggestions: Bool) {
        self.disableLocalSuggestions = disableLocalSuggestions
    }
    
    public static func with(appConfiguration: AppConfiguration) -> StickersSearchConfiguration {
        if let data = appConfiguration.data, let suggestOnlyApi = data["stickers_emoji_suggest_only_api"] as? Bool {
            return StickersSearchConfiguration(disableLocalSuggestions: suggestOnlyApi)
        } else {
            return .defaultValue
        }
    }
}

public struct CommunitiesConfiguration {
    static var defaultValue: CommunitiesConfiguration {
        return CommunitiesConfiguration(peersLimit: 100)
    }
    
    public let peersLimit: Int32
    
    fileprivate init(peersLimit: Int32) {
        self.peersLimit = peersLimit
    }
    
    public static func with(appConfiguration: AppConfiguration) -> CommunitiesConfiguration {
        if let data = appConfiguration.data, let peersLimit = data["community_peers_limit"] as? Double {
            return CommunitiesConfiguration(peersLimit: Int32(peersLimit))
        } else {
            return .defaultValue
        }
    }
}

/// How the resale catalog offers one listing category in its filter menu.
public enum StarGiftResaleFilterMode: Equatable {
    /// Shown and selected when the catalog opens.
    case `default`
    /// Shown, not selected when the catalog opens.
    case visible
    /// Not offered.
    case hidden

    /// A missing or unknown value is `default`.
    init(configValue: Any?) {
        switch configValue as? String {
        case "visible":
            self = .visible
        case "hidden":
            self = .hidden
        default:
            self = .default
        }
    }
}

public struct StarsSubscriptionConfiguration {
    static var defaultValue: StarsSubscriptionConfiguration {
        return StarsSubscriptionConfiguration(
            maxFee: 2500,
            usdWithdrawRate: 1200,
            tonUsdRate: 1.0,
            paidMessageMaxAmount: 10000,
            paidMessageCommissionPermille: 850,
            paidMessagesAvailable: false,
            starGiftResaleMinStarsAmount: 125,
            starGiftResaleMaxStarsAmount: 100000,
            starGiftCommissionStarsPermille: 800,
            starGiftResaleMinTonAmount: 10000000,
            starGiftResaleMaxTonAmount: 1000000000000000,
            starGiftCommissionTonPermille: 800,
            starGiftFragmentResaleEnabled: false,
            starGiftStarsResaleFilter: .default,
            starGiftTonResaleFilter: .default,
            channelMessageSuggestionStarsCommissionPermille: 850,
            channelMessageSuggestionTonCommissionPermille: 850,
            channelMessageSuggestionMaxStarsAmount: 10000,
            channelMessageSuggestionMaxTonAmount: 10000000000000,
            channelMessageSuggestionMinStarsAmount: 5
        )
    }
        
    public let maxFee: Int64
    public let usdWithdrawRate: Int64
    public let tonUsdRate: Double
    public let paidMessageMaxAmount: Int64
    public let paidMessageCommissionPermille: Int32
    public let paidMessagesAvailable: Bool
    public let starGiftResaleMinStarsAmount: Int64
    public let starGiftResaleMaxStarsAmount: Int64
    public let starGiftCommissionStarsPermille: Int32
    public let starGiftResaleMinTonAmount: Int64
    public let starGiftResaleMaxTonAmount: Int64
    public let starGiftCommissionTonPermille: Int32
    /// `stargifts_fragment_resale_enabled`: the resale catalog may offer the "From Fragment" filter.
    public let starGiftFragmentResaleEnabled: Bool
    /// `stargifts_stars_resale`: the resale catalog's "for Stars" filter item.
    public let starGiftStarsResaleFilter: StarGiftResaleFilterMode
    /// `stargifts_ton_resale`: the resale catalog's "for Grams" filter item.
    public let starGiftTonResaleFilter: StarGiftResaleFilterMode
    public let channelMessageSuggestionStarsCommissionPermille: Int32
    public let channelMessageSuggestionTonCommissionPermille: Int32
    public let channelMessageSuggestionMaxStarsAmount: Int64
    public let channelMessageSuggestionMaxTonAmount: Int64
    public let channelMessageSuggestionMinStarsAmount: Int64
    
    fileprivate init(
        maxFee: Int64,
        usdWithdrawRate: Int64,
        tonUsdRate: Double,
        paidMessageMaxAmount: Int64,
        paidMessageCommissionPermille: Int32,
        paidMessagesAvailable: Bool,
        starGiftResaleMinStarsAmount: Int64,
        starGiftResaleMaxStarsAmount: Int64,
        starGiftCommissionStarsPermille: Int32,
        starGiftResaleMinTonAmount: Int64,
        starGiftResaleMaxTonAmount: Int64,
        starGiftCommissionTonPermille: Int32,
        starGiftFragmentResaleEnabled: Bool,
        starGiftStarsResaleFilter: StarGiftResaleFilterMode,
        starGiftTonResaleFilter: StarGiftResaleFilterMode,
        channelMessageSuggestionStarsCommissionPermille: Int32,
        channelMessageSuggestionTonCommissionPermille: Int32,
        channelMessageSuggestionMaxStarsAmount: Int64,
        channelMessageSuggestionMaxTonAmount: Int64,
        channelMessageSuggestionMinStarsAmount: Int64
    ) {
        self.maxFee = maxFee
        self.usdWithdrawRate = usdWithdrawRate
        self.tonUsdRate = tonUsdRate
        self.paidMessageMaxAmount = paidMessageMaxAmount
        self.paidMessageCommissionPermille = paidMessageCommissionPermille
        self.paidMessagesAvailable = paidMessagesAvailable
        self.starGiftResaleMinStarsAmount = starGiftResaleMinStarsAmount
        self.starGiftResaleMaxStarsAmount = starGiftResaleMaxStarsAmount
        self.starGiftCommissionStarsPermille = starGiftCommissionStarsPermille
        self.starGiftResaleMinTonAmount = starGiftResaleMinTonAmount
        self.starGiftResaleMaxTonAmount = starGiftResaleMaxTonAmount
        self.starGiftCommissionTonPermille = starGiftCommissionTonPermille
        self.starGiftFragmentResaleEnabled = starGiftFragmentResaleEnabled
        self.starGiftStarsResaleFilter = starGiftStarsResaleFilter
        self.starGiftTonResaleFilter = starGiftTonResaleFilter
        self.channelMessageSuggestionStarsCommissionPermille = channelMessageSuggestionStarsCommissionPermille
        self.channelMessageSuggestionTonCommissionPermille = channelMessageSuggestionTonCommissionPermille
        self.channelMessageSuggestionMaxStarsAmount = channelMessageSuggestionMaxStarsAmount
        self.channelMessageSuggestionMaxTonAmount = channelMessageSuggestionMaxTonAmount
        self.channelMessageSuggestionMinStarsAmount = channelMessageSuggestionMinStarsAmount
    }
    
    public static func with(appConfiguration: AppConfiguration) -> StarsSubscriptionConfiguration {
        if let data = appConfiguration.data {
            let maxFee = (data["stars_subscription_amount_max"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.maxFee
            let usdWithdrawRate = (data["stars_usd_withdraw_rate_x1000"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.usdWithdrawRate
            let tonUsdRate = (data["ton_usd_rate"] as? Double) ?? StarsSubscriptionConfiguration.defaultValue.tonUsdRate
            let paidMessageMaxAmount = (data["stars_paid_message_amount_max"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.paidMessageMaxAmount
            let paidMessageCommissionPermille = (data["stars_paid_message_commission_permille"] as? Double).flatMap(Int32.init) ?? StarsSubscriptionConfiguration.defaultValue.paidMessageCommissionPermille
            let paidMessagesAvailable = (data["stars_paid_messages_available"] as? Bool) ?? StarsSubscriptionConfiguration.defaultValue.paidMessagesAvailable
            
            let starGiftResaleMinStarsAmount = (data["stars_stargift_resale_amount_min"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.starGiftResaleMinStarsAmount
            let starGiftResaleMaxStarsAmount = (data["stars_stargift_resale_amount_max"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.starGiftResaleMaxStarsAmount
            let starGiftCommissionStarsPermille = (data["stars_stargift_resale_commission_permille"] as? Double).flatMap(Int32.init) ?? StarsSubscriptionConfiguration.defaultValue.starGiftCommissionStarsPermille
            
            let starGiftResaleMinTonAmount = (data["ton_stargift_resale_amount_min"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.starGiftResaleMinTonAmount
            let starGiftResaleMaxTonAmount = (data["ton_stargift_resale_amount_max"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.starGiftResaleMaxTonAmount
            let starGiftCommissionTonPermille = (data["ton_stargift_resale_commission_permille"] as? Double).flatMap(Int32.init) ?? StarsSubscriptionConfiguration.defaultValue.starGiftCommissionTonPermille
            let starGiftFragmentResaleEnabled = (data["stargifts_fragment_resale_enabled"] as? Bool) ?? StarsSubscriptionConfiguration.defaultValue.starGiftFragmentResaleEnabled
            let starGiftStarsResaleFilter = StarGiftResaleFilterMode(configValue: data["stargifts_stars_resale"])
            let starGiftTonResaleFilter = StarGiftResaleFilterMode(configValue: data["stargifts_ton_resale"])
            
            let channelMessageSuggestionStarsCommissionPermille = (data["stars_suggested_post_commission_permille"] as? Double).flatMap(Int32.init) ?? StarsSubscriptionConfiguration.defaultValue.channelMessageSuggestionStarsCommissionPermille
            let channelMessageSuggestionTonCommissionPermille = (data["ton_suggested_post_commission_permille"] as? Double).flatMap(Int32.init) ?? StarsSubscriptionConfiguration.defaultValue.channelMessageSuggestionTonCommissionPermille
            let channelMessageSuggestionMaxStarsAmount = (data["stars_suggested_post_amount_max"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.channelMessageSuggestionMaxStarsAmount
            let channelMessageSuggestionMaxTonAmount = (data["ton_suggested_post_amount_max"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.channelMessageSuggestionMaxTonAmount
            
            let channelMessageSuggestionMinStarsAmount = (data["stars_suggested_post_amount_min"] as? Double).flatMap(Int64.init) ?? StarsSubscriptionConfiguration.defaultValue.channelMessageSuggestionMinStarsAmount
            
            return StarsSubscriptionConfiguration(
                maxFee: maxFee,
                usdWithdrawRate: usdWithdrawRate,
                tonUsdRate: tonUsdRate,
                paidMessageMaxAmount: paidMessageMaxAmount,
                paidMessageCommissionPermille: paidMessageCommissionPermille,
                paidMessagesAvailable: paidMessagesAvailable,
                starGiftResaleMinStarsAmount: starGiftResaleMinStarsAmount,
                starGiftResaleMaxStarsAmount: starGiftResaleMaxStarsAmount,
                starGiftCommissionStarsPermille: starGiftCommissionStarsPermille,
                starGiftResaleMinTonAmount: starGiftResaleMinTonAmount,
                starGiftResaleMaxTonAmount: starGiftResaleMaxTonAmount,
                starGiftCommissionTonPermille: starGiftCommissionTonPermille,
                starGiftFragmentResaleEnabled: starGiftFragmentResaleEnabled,
                starGiftStarsResaleFilter: starGiftStarsResaleFilter,
                starGiftTonResaleFilter: starGiftTonResaleFilter,
                channelMessageSuggestionStarsCommissionPermille: channelMessageSuggestionStarsCommissionPermille,
                channelMessageSuggestionTonCommissionPermille: channelMessageSuggestionTonCommissionPermille,
                channelMessageSuggestionMaxStarsAmount: channelMessageSuggestionMaxStarsAmount,
                channelMessageSuggestionMaxTonAmount: channelMessageSuggestionMaxTonAmount,
                channelMessageSuggestionMinStarsAmount: channelMessageSuggestionMinStarsAmount
            )
        } else {
            return .defaultValue
        }
    }
}

/// The Gift Market's app config.
public struct GiftMarketConfiguration: Equatable {
    /// `stargifts_merged_resale_collections_limit`: how many collections `getResaleStarGiftsMerged` takes at once.
    public let collectionsLimit: Int

    public static let defaultValue = GiftMarketConfiguration(collectionsLimit: 5)

    public init(collectionsLimit: Int) {
        self.collectionsLimit = collectionsLimit
    }

    public static func with(appConfiguration: AppConfiguration) -> GiftMarketConfiguration {
        if let data = appConfiguration.data, let value = data["stargifts_merged_resale_collections_limit"] as? Double, value >= 1.0 {
            return GiftMarketConfiguration(collectionsLimit: Int(value))
        }
        return .defaultValue
    }
}

public struct TranslationConfiguration {
    static var defaultValue: TranslationConfiguration {
        return TranslationConfiguration(manual: .disabled, auto: .disabled)
    }
    
    public enum TranslationAvailability {
        case enabled
        case system
        case alternative
        case disabled
        
        init(string: String) {
            switch string {
            case "enabled":
                self = .enabled
            case "system":
                self = .system
            case "alternative":
                self = .alternative
            default:
                self = .disabled
            }
        }
    }
    
    public let manual: TranslationAvailability
    public let auto: TranslationAvailability
    
    fileprivate init(manual: TranslationAvailability, auto: TranslationAvailability) {
        self.manual = manual
        self.auto = auto
    }
    
    public static func with(appConfiguration: AppConfiguration) -> TranslationConfiguration {
        if let data = appConfiguration.data {
            let manualValue = data["translations_manual_enabled"] as? String ?? "disabled"
            var autoValue = data["translations_auto_enabled"] as? String ?? "disabled"
            if autoValue == "alternative" {
                autoValue = "disabled"
            }
            return TranslationConfiguration(manual: TranslationAvailability(string: manualValue), auto: TranslationAvailability(string: autoValue))
        } else {
            return .defaultValue
        }
    }
}

public struct GiftConfiguration {
    static var defaultValue: GiftConfiguration {
        return GiftConfiguration(maxCaptionLength: 255, convertToStarsPeriod: 90 * 86400)
    }
    
    public let maxCaptionLength: Int32
    public let convertToStarsPeriod: Int32
    
    fileprivate init(maxCaptionLength: Int32, convertToStarsPeriod: Int32) {
        self.maxCaptionLength = maxCaptionLength
        self.convertToStarsPeriod = convertToStarsPeriod
    }
    
    public static func with(appConfiguration: AppConfiguration) -> GiftConfiguration {
        if let data = appConfiguration.data {
            var maxCaptionLength: Int32?
            if let value = data["stargifts_message_length_max"] as? Double {
                maxCaptionLength = Int32(value)
            }
            var convertToStarsPeriod: Int32?
            if let value = data["stargifts_convert_period_max"] as? Double {
                convertToStarsPeriod = Int32(value)
            }
            return GiftConfiguration(maxCaptionLength: maxCaptionLength ?? GiftConfiguration.defaultValue.maxCaptionLength, convertToStarsPeriod: convertToStarsPeriod ?? GiftConfiguration.defaultValue.convertToStarsPeriod)
        } else {
            return .defaultValue
        }
    }
}

public struct WalletCollectibleStickerMenuState {
    public let isOnCard: Bool
    public let isStyled: Bool
    public let canStyle: Bool
    public let isStyleRestricted: Bool

    public init(isOnCard: Bool, isStyled: Bool, canStyle: Bool, isStyleRestricted: Bool) {
        self.isOnCard = isOnCard
        self.isStyled = isStyled
        self.canStyle = canStyle
        self.isStyleRestricted = isStyleRestricted
    }
}

public protocol WalletCollectibleStickerHost: AnyObject {
    func stickerMenuState(collectible: WalletContext.Collectible) -> WalletCollectibleStickerMenuState?
    func performStickerAction(collectible: WalletContext.Collectible, color: Bool)
    func placeSticker(collectible: WalletContext.Collectible, color: Bool, sourceView: UIView) -> Bool
    func stickerSilhouette(collectible: WalletContext.Collectible, side: CGFloat) -> (image: UIImage, frame: CGRect)?
    func beginStickerTearOff(collectible: WalletContext.Collectible, sourceView: UIView, location: CGPoint) -> Bool
    func updateStickerTearOff(location: CGPoint)
    func endStickerTearOff()
}

public extension SharedAccountContext {
    /// A message preview whose content never asks to be laid out again.
    func makeChatMessagePreviewItem(context: AccountContext, messages: [EngineMessage], theme: PresentationTheme, strings: PresentationStrings, wallpaper: TelegramWallpaper, fontSize: PresentationFontSize, chatBubbleCorners: PresentationChatBubbleCorners, dateTimeFormat: PresentationDateTimeFormat, nameOrder: PresentationPersonNameOrder, forcedResourceStatus: FileMediaResourceStatus?, tapMessage: ((EngineMessage) -> Void)?, clickThroughMessage: ((UIView?, CGPoint?) -> Void)?, backgroundNode: ASDisplayNode?, availableReactions: AvailableReactions?, accountPeer: EnginePeer?, isCentered: Bool, isPreview: Bool, isStandalone: Bool, rank: String?, rankRole: ChatRankInfoScreenRole?, isGiftMessageComposerPreview: Bool, activateGiftMessageInput: (() -> Void)?) -> ListViewItem {
        return self.makeChatMessagePreviewItem(context: context, messages: messages, theme: theme, strings: strings, wallpaper: wallpaper, fontSize: fontSize, chatBubbleCorners: chatBubbleCorners, dateTimeFormat: dateTimeFormat, nameOrder: nameOrder, forcedResourceStatus: forcedResourceStatus, tapMessage: tapMessage, clickThroughMessage: clickThroughMessage, backgroundNode: backgroundNode, availableReactions: availableReactions, accountPeer: accountPeer, isCentered: isCentered, isPreview: isPreview, isStandalone: isStandalone, rank: rank, rankRole: rankRole, isGiftMessageComposerPreview: isGiftMessageComposerPreview, activateGiftMessageInput: activateGiftMessageInput, requestUpdate: nil)
    }
}

public extension SharedAccountContext {
    func makeNewContactScreen(context: AccountContext, peer: EnginePeer?, firstName: String?, lastName: String?, phoneNumber: String?, shareViaException: Bool, completion: @escaping (EnginePeer?, DeviceContactStableId?, DeviceContactExtendedData?) -> Void) -> ViewController {
        return self.makeNewContactScreen(context: context, peer: peer, firstName: firstName, lastName: lastName, phoneNumber: phoneNumber, shareViaException: shareViaException, contactData: nil, completion: completion)
    }
}

public extension SharedAccountContext {
    func makePremiumGiftController(context: AccountContext, source: PremiumGiftSource, completion: (([EnginePeer.Id]) -> Signal<Never, TransferStarGiftError>)?) -> ViewController {
        return self.makePremiumGiftController(context: context, source: source, completion: completion, withdraw: nil)
    }
}

public extension SharedAccountContext {
    /// `pushPeerInfoController` with its defaults: the generic mode, the app's presentation data, not from a chat, no
    /// requests context and no source. A call that passes a requests context gives every argument.
    @MainActor
    func pushPeerInfoController(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil, peer: EnginePeer, mode: PeerInfoControllerMode = .generic, avatarInitiallyExpanded: Bool = false, fromChat: Bool = false, source: ViewController? = nil, push: @escaping (ViewController) -> Void) {
        self.pushPeerInfoController(context: context, updatedPresentationData: updatedPresentationData, peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded, fromChat: fromChat, requestsContext: nil, source: source, push: push)
    }
}

/// What the wallet screen shows once it opens.
public enum WalletScreenSubject: Equatable {
    case main
    /// The Collectibles tab, once the wallet has any.
    case collectibles
    /// The staking sheet, once the wallet's staking position is known.
    case staking
}

public extension SharedAccountContext {
    func makeWalletScreen(context: AccountContext) -> ViewController {
        return self.makeWalletScreen(context: context, subject: .main)
    }
}
