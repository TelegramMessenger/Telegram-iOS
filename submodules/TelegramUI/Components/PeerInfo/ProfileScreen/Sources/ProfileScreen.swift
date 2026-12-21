import Foundation
import MessageWidget
import MessageWidgetStorage
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import ViewControllerComponent
import TelegramCore
import TelegramPresentationData
import AccountContext
import TelegramUIPreferences
import PhoneNumberFormat
import PeerInfoData
import PeerInfoPaneNode
import GlassBackgroundComponent
import ProfileModel
import ContextUI
import UndoUI
import UIKitRuntimeUtils
import PeerInfoVisualMediaPaneNode

/// The v2 profile (spec §4): a ComponentFlow screen fed by today's `peerInfoScreenData`. It owns the actions' plumbing
/// (spec §4.2.3): the environment the handlers act through, the router, and the one menu presenter.
/// The tabs call back through one interaction (report K §1), made here with the message handler.
#if DEBUG
/// `TG_PROFILE_GIFTS_DELAY_MS` (DEBUG): holds the orbit gifts' delivery, read once.
private let profileGiftsDebugDelay: Double = {
    guard let value = ProcessInfo.processInfo.environment["TG_PROFILE_GIFTS_DELAY_MS"], let ms = Double(value) else {
        return 0.0
    }
    return ms / 1000.0
}()

/// `TG_PROFILE_GIFTS_CHANGE_ON_FLING=1` (DEBUG), read once: on the first page flight after the gifts' intro landed, with
/// two or more gifts, the orbits lose their last gift 0.1 s in and the page lays out again 0.05 s later, which records the
/// running motion again. It reproduces the gifts' review finding I1 (a gifts change during a page motion lost by a
/// re-record) on a simulator. Once per process.
private let profileGiftsDebugChangeOnFling: Bool = ProcessInfo.processInfo.environment["TG_PROFILE_GIFTS_CHANGE_ON_FLING"] == "1"
private var profileGiftsDebugDidChangeOnFling = false
#endif

public final class ProfileScreen: ViewControllerComponentContainer, PeerInfoScreen {
    private let context: AccountContext
    public let peerId: EnginePeer.Id
    public let chatLocation: ChatLocation
    private let isOpenedFromChat: Bool
    /// How the profile was entered: its data's arguments, its initial pane and its extra rows follow it (report I §8).
    let entry: ProfileEntry
    /// Opened from a chat's avatar: the page starts on the expanded photo when it can (`profileStartsExpanded`).
    let avatarInitiallyExpanded: Bool
    /// A channel's direct-messages thread with this user (`.monoforum`): the tabs show that thread's media.
    let sharedMediaFromForumTopic: (EnginePeer.Id, Int64)?
    /// Opened from Recent Calls (`.calls`): the calls card's entries.
    let callEntries: [ProfileCallEntry]

    /// The data's own promise (today's: one promise for the data and the privacy screens).
    public let privacySettings: Promise<AccountPrivacySettings?>
    public let twoStepAuthData = Promise<TwoStepAuthData?>(nil)
    public let notificationExceptions = Promise<NotificationExceptionsList?>(nil)
    /// Today's: the Gifts tab's bottom panel is up, so `GiftViewScreen` raises its toasts above it.
    public var isGiftsBottomPanelVisible: Bool {
        return (self.actionEnvironment.paneContainer?.currentPane?.node as? PeerInfoGiftsPaneNode)?.isBottomPanelVisible ?? false
    }
    /// The chat's copy protection, which the screen's layer applies against screenshots (today's, on every data update).
    private var disablesScreenshots = false

    /// Shared with the data signal and the tabs' container.
    let chatLocationContextHolder: Atomic<ChatLocationContextHolder?>
    /// The chat the tabs list (`peerInfoSharedMediaChatLocation`: a monoforum thread's, or the peer's), resolved once so
    /// the gallery, the previews, the search and "View in Chat" share one location and context holder (report K §10.6).
    let sharedMediaChatLocation: (chatLocation: ChatLocation, chatLocationContextHolder: Atomic<ChatLocationContextHolder?>)
    private let screenData: Promise<PeerInfoScreenData>
    /// The presentation data the page and the hosted tabs follow (the peer's chat theme applied).
    let paneUpdatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)
    /// The tabs' colours now (the page sets it each layout): a coloured profile's while its tabs are below the bar.
    private let paneLook = ValuePromise<ProfilePaneLook>(.standard, ignoreRepeated: true)
    private var paneLookValue: ProfilePaneLook = .standard
    private var cachedPanePresentationData: (base: PresentationData, look: ProfilePaneLook, result: PresentationData)?
    private var presentationData: PresentationData
    private var currentData: PeerInfoScreenData?
    /// The bot's profile page as its widget (widget-sandbox bot-profile), over the profile's own content while the bot's
    /// cached data carries one; nil otherwise.
    private var widgetPage: ProfileWidgetPage?
    /// The page's stored widget area, once read; the page is made only after it is (nil: not read yet).
    private var widgetPageStorage: [MessageWidgetStorage.Entry]?
    private let widgetPageStorageLoaded = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var widgetPageStorageDisposable: Disposable?
    /// Whether the bot's chat holds no message (`TopMessage`), for the button's phase (design §6.4).
    private var widgetPageChatIsEmpty = true
    private var widgetPageChatDisposable: Disposable?
    /// The debug path's widget (`MessageWidgetProfilePageDebug`, design §6.8): this open shows it in place of the
    /// server's, before Start, its button inert and its storage in memory only.
    private var debugWidgetHTML: String?
    /// Where the page's widget runs (the placement and the engine when it was made): a change of either remakes it there,
    /// as the bubbles' registry boots its widgets again.
    private var widgetPageHost: ProfileWidgetPageHost?
    /// The bot's profile page's touch lock (design §6.6, as in a chat), on the screen's view while a page is shown: while
    /// one of its widget's controls is held, a finger anywhere else on the screen (the header, the button, the page past
    /// the widget) starts nothing, but the page's vertical scroll, which lets go of the control.
    private var widgetPageTouchLock: MessageWidgetChatLockRecognizer?
    /// The widgets' availability notice (the kill switch, the isolation switch): the page is a live state (design §6.1).
    private var widgetAvailabilityObserver: NSObjectProtocol?
    private var lastLayout: ContainerViewLayout?
    /// The initial data's, until the data subscription's first value: the replay of the data init applied.
    private var initialDataReplay: PeerInfoScreenData?
    /// The peer's story list and its first state, from the initial data: the page adopts them (the ring on the first frame).
    private let storyListContext: PeerExpiringStoryListContext?
    private let firstStoryState: PeerExpiringStoryListContext.State?
    private var dataDisposable: Disposable?
    private var settingsDisposable: Disposable?
    /// Opened from a reaction: the reaction's message, for `canDeleteReaction`.
    private var reactionDisposable: Disposable?
    private var reactionMessage: EngineMessage?
    /// What the rows' menus read besides the screen data: the account's number (the anonymous-number tip is not shown
    /// to a US account) and the translation settings (the bio's Translate item).
    private var accountIsFromUS = false
    private var translationSettings: TranslationSettings = .defaultSettings
    /// The data's `forceIsContact`, which is set on the same data object: the page compares it as a value.
    private var isContactForced = false

    let actionEnvironment: ProfileActionEnvironment
    let actionRouter: ProfileActionRouter
    let menuPresenter: ProfileMenuPresenter
    private var editHandler: ProfileEditHandler?
    /// A contact's avatar flows (slice 3b); the page listens to its uploads.
    private(set) var avatarSetup: ProfileAvatarSetup?
    /// The music island's player (slice 8b).
    private(set) var musicHandler: ProfileMusicHandler?
    /// What the tabs open (K §1.1, §1.5–§1.8); the interaction holds it weakly.
    let messageHandler: ProfileMessageHandler
    /// The tabs' message menus and their actions (K §1.2–§1.4, §5.3).
    let messageActions: ProfileMessageActions
    /// The tabs' message selection and its panel (K §5).
    let selection: ProfileSelection
    /// The bar keys' menus and the media calendar (K §2.1, §3.2–§3.3).
    let paneMenus: ProfilePaneMenus
    /// A group's members, the short list's and the Members tab's (slice 5b).
    let memberHandler: ProfileMemberHandler
    /// Search from the bar (K §4.1–§4.2).
    let search: ProfileSearch
    /// Today's `hiddenMediaDisposable`: the gallery's hidden media, for the tabs to hide the tile it opened from.
    private var hiddenMediaDisposable: Disposable?
    /// Today's `refreshMessageTagStatsDisposable`: the tabs' counts, refreshed while the profile is open.
    private var refreshMessageTagStatsDisposable: Disposable?

    /// The bar's keys for the open tab (K §3), updated by the page after the tabs' container lays out (from the page's
    /// layout when there are no tabs).
    private(set) lazy var barKeys = ProfileBarKeys(controller: self, router: self.actionRouter)
    /// Set one main-queue turn after `viewDidAppear`, as today's: the bar's keys animate their changes from then on.
    private(set) var didAppear = false
    /// The bar's glyph colour for the page's glass: the slot key's icon takes it.
    private(set) var navigationButtonColor: UIColor?

    /// The bar's glass and the status bar, as the page's look asks (F §2.2): applied after every container layout,
    /// because the container re-applies its own bar data whenever the presentation data changes.
    private var navigationGlass: PeerInfoNavigationGlass = .plain
    private var statusBarIsLight = false
    /// Over the open photo's light top the status bar is dark whatever the theme (`updateStatusBar(isLight:isOverLightPhoto:)`).
    private var statusBarIsOverLightPhoto = false
    private var appliedNavigationBarData: (glass: PeerInfoNavigationGlass, theme: PresentationTheme, strings: PresentationStrings, data: NavigationBarPresentationData)?

    private let readyValue = Promise<Bool>()
    private var didSetReady = false
    override public var ready: Promise<Bool> {
        return self.readyValue
    }

    /// The async opening (2026-11-12): the profile opens with what the device already has, the first values of its local
    /// sources (`ProfileScreenInitialData.load`): its tabs, story ring and chat theme are on the first frame. Nothing
    /// waits for the network. On the main actor: the screen is built after the wait.
    ///
    /// `isCurrent` is asked once the data is read: false (a newer open superseded this one, the only-the-latest-open
    /// rule) builds no screen. The read itself isn't cancelled; it is local.
    @MainActor
    public convenience init?(context: AccountContext, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?, peerId: EnginePeer.Id, entry: ProfileEntry, avatarInitiallyExpanded: Bool, isOpenedFromChat: Bool, requestsContext: PeerInvitationImportersContext?, isCurrent: () -> Bool) async {
        let initialData = await ProfileScreenInitialData.load(context: context, updatedPresentationData: updatedPresentationData, peerId: peerId, entry: entry, requestsContext: requestsContext)
        guard isCurrent() else {
            return nil
        }
        self.init(context: context, peerId: peerId, entry: entry, avatarInitiallyExpanded: avatarInitiallyExpanded, isOpenedFromChat: isOpenedFromChat, initialData: initialData)
    }

    init(context: AccountContext, peerId: EnginePeer.Id, entry: ProfileEntry, avatarInitiallyExpanded: Bool, isOpenedFromChat: Bool, initialData: ProfileScreenInitialData) {
        let initialPresentationData = initialData.presentationData
        let chatLocation = initialData.chatLocation
        let chatLocationContextHolder = initialData.chatLocationContextHolder
        let sharedMediaFromForumTopic = initialData.entryArguments.sharedMediaFromForumTopic
        let sourceMessageId = initialData.entryArguments.sourceMessageId
        let callEntries = initialData.entryArguments.callEntries
        let screenData = initialData.screenData
        let sharedPresentationData = initialData.sharedPresentationData
        let firstData = initialData.firstData

        self.context = context
        self.peerId = peerId
        self.privacySettings = initialData.privacySettings
        self.chatLocation = chatLocation
        self.isOpenedFromChat = isOpenedFromChat
        self.entry = entry
        self.avatarInitiallyExpanded = avatarInitiallyExpanded
        self.sharedMediaFromForumTopic = sharedMediaFromForumTopic
        self.callEntries = callEntries
        self.chatLocationContextHolder = chatLocationContextHolder
        let sharedMediaChatLocation = peerInfoSharedMediaChatLocation(peerId: peerId, chatLocation: chatLocation, chatLocationContextHolder: chatLocationContextHolder, sharedMediaFromForumTopic: sharedMediaFromForumTopic)
        self.sharedMediaChatLocation = (sharedMediaChatLocation.chatLocation, sharedMediaChatLocation.chatLocationContextHolder)
        self.screenData = screenData
        self.paneUpdatedPresentationData = (initial: initialPresentationData, signal: sharedPresentationData.get())
        self.presentationData = initialPresentationData
        self.storyListContext = initialData.storyListContext
        self.firstStoryState = initialData.firstStoryState
        // The first data, in the first layout (the async opening): the data subscription applies what follows.
        self.currentData = firstData
        self.isContactForced = firstData.forceIsContact
        self.disablesScreenshots = peerInfoIsCopyProtected(data: firstData, sharedMediaFromForumTopic: sharedMediaFromForumTopic)
        self.initialDataReplay = firstData
        // Before the reaction's message arrives (`reactionState`).
        var initialReaction: ProfileReactionState?
        if case .reaction = entry {
            initialReaction = ProfileReactionState(canDeleteReaction: false)
        }

        let actionEnvironment = ProfileActionEnvironment(context: context, chatPeerId: peerId, entry: entry, presentationData: initialPresentationData)
        actionEnvironment.data = firstData
        let actionRouter = ProfileActionRouter(environment: actionEnvironment)
        actionRouter.register(ProfileMessagingHandler(environment: actionEnvironment))
        actionRouter.register(ProfileCallHandler(environment: actionEnvironment))
        actionRouter.register(ProfileNotificationHandler(environment: actionEnvironment))
        let safetyHandler = ProfileSafetyHandler(environment: actionEnvironment)
        actionRouter.register(safetyHandler)
        actionRouter.register(ProfileChatSettingsHandler(environment: actionEnvironment))
        actionRouter.register(ProfileGiftHandler(environment: actionEnvironment))
        actionRouter.register(ProfileSharingHandler(environment: actionEnvironment))
        actionRouter.register(ProfileHeaderTapHandler(environment: actionEnvironment))
        actionRouter.register(ProfileBotHandler(environment: actionEnvironment))
        actionRouter.register(ProfileGroupHandler(environment: actionEnvironment))
        actionRouter.register(ProfileGroupCallHandler(environment: actionEnvironment, peerId: peerId))
        actionRouter.register(ProfileStoryPostHandler(environment: actionEnvironment))
        actionRouter.register(ProfileGroupEditHandler(environment: actionEnvironment, peerId: peerId))
        actionRouter.register(ProfileTopicHandler(environment: actionEnvironment))
        actionRouter.register(ProfileChannelHandler(environment: actionEnvironment))
        actionRouter.register(ProfileMyProfileHandler(environment: actionEnvironment))
        let editHandler = ProfileEditHandler()
        actionRouter.register(editHandler)
        self.editHandler = editHandler
        let contactEditHandler = ProfileContactEditHandler(environment: actionEnvironment)
        actionRouter.register(contactEditHandler)
        let avatarSetup = ProfileAvatarSetup(environment: actionEnvironment)
        actionRouter.register(avatarSetup)
        self.avatarSetup = avatarSetup
        let musicHandler = ProfileMusicHandler(context: context)
        self.musicHandler = musicHandler
        self.actionEnvironment = actionEnvironment
        // Today's: a cloud user's profile asks for the recommended bots, so a bot's Similar Bots tab fills
        // (`PeerInfoScreen.swift:2653-2655`).
        if peerId.namespace == Namespaces.Peer.CloudUser, peerId != context.account.peerId {
            // Not for the account (today's asks on every self open, O §11 #17: not ported).
            let _ = context.engine.peers.requestRecommendedBots(peerId: peerId, forceUpdate: true).startStandalone()
        }
        // And a channel's (group or broadcast) its recommended channels, so the Similar Channels tab fills and stays fresh
        // (`PeerInfoScreen.swift:2633-2639`; 6a review I1).
        if peerId.namespace == Namespaces.Peer.CloudChannel {
            let _ = context.engine.peers.requestRecommendedChannels(peerId: peerId, forceUpdate: true).startStandalone()
        }
        self.actionRouter = actionRouter
        let menuPresenter = ProfileMenuPresenter(environment: actionEnvironment, router: actionRouter)
        self.menuPresenter = menuPresenter
        let memberHandler = ProfileMemberHandler(environment: actionEnvironment, menuPresenter: menuPresenter)
        // The first data's short list too (the replay of it skips the data path's record).
        memberHandler.record(firstData.members)
        self.memberHandler = memberHandler
        actionRouter.register(memberHandler)
        let messageHandler = ProfileMessageHandler(environment: actionEnvironment)
        actionRouter.register(ProfileBotEditHandler(environment: actionEnvironment, openPeerMention: { [weak messageHandler] name, navigation in
            messageHandler?.openPeerMention(name, navigation: navigation)
        }))
        self.messageHandler = messageHandler
        let messageActions = ProfileMessageActions(environment: actionEnvironment, messageHandler: messageHandler, menuPresenter: menuPresenter, router: actionRouter)
        actionRouter.register(messageActions)
        self.messageActions = messageActions
        let selection = ProfileSelection(environment: actionEnvironment, router: actionRouter)
        actionRouter.register(selection)
        self.selection = selection
        let paneMenus = ProfilePaneMenus(environment: actionEnvironment, messageActions: messageActions, messageHandler: messageHandler, menuPresenter: menuPresenter)
        actionRouter.register(paneMenus)
        actionRouter.register(ProfileBotPreviewsHandler(environment: actionEnvironment))
        self.paneMenus = paneMenus
        let search = ProfileSearch(environment: actionEnvironment)
        actionRouter.register(search)
        self.search = search
        actionEnvironment.interaction = makeProfilePaneInteraction(environment: actionEnvironment, router: actionRouter, handler: messageHandler, messageActions: messageActions, selection: selection)

        super.init(
            context: context,
            component: ProfileScreenComponent(context: context, peerId: peerId, isOpenedFromChat: isOpenedFromChat, data: firstData, presentationData: initialPresentationData, isContactForced: firstData.forceIsContact, reaction: initialReaction, callEntries: callEntries, accountIsFromUS: false, translationSettings: .defaultSettings, storyListContext: initialData.storyListContext, storyState: initialData.firstStoryState, markFiles: initialData.markFiles),
            navigationBarAppearance: .transparent,
            updatedPresentationData: (initial: initialPresentationData, signal: sharedPresentationData.get())
        )

        actionEnvironment.controller = self

        selection.updated = { [weak self] transition in
            self?.pageView?.relayout(transition: transition)
        }
        selection.pinTabs = { [weak self] in
            self?.pageView?.pinTabs()
        }
        editHandler.begin = { [weak self] focusNote in
            self?.pageView?.beginEditing(focusNote: focusNote)
        }
        editHandler.beginBirthday = { [weak self] in
            self?.pageView?.beginEditing(focusNote: false, opensBirthday: true)
        }
        // The privacy screens take the data's own promise (slice 7b): what they write back reaches the page.
        actionEnvironment.privacySettings = initialData.privacySettings
        editHandler.cancel = { [weak self] in
            self?.pageView?.endEditing()
        }
        contactEditHandler.endEditing = { [weak self] in
            self?.pageView?.endEditing()
        }
        avatarSetup.onUploadStarted = { [weak self] image, mode in
            self?.pageView?.avatarUploadStarted(image: image, mode: mode)
        }
        avatarSetup.onUploadProgress = { [weak self] progress in
            self?.pageView?.avatarUploadProgressed(progress)
        }
        avatarSetup.onUploadEnded = { [weak self] in
            self?.pageView?.avatarUploadEnded()
        }
        avatarSetup.onPhotoRemoved = { [weak self] in
            self?.pageView?.removeShownPhoto()
        }
        musicHandler.controller = self
        musicHandler.update(data: initialData.firstData)
        musicHandler.onUpdate = { [weak self] in
            self?.pageView?.relayout(transition: .animated(duration: 0.3, curve: .spring))
        }
        musicHandler.onStatus = { [weak self] in
            self?.pageView?.musicStatusChanged()
        }
        avatarSetup.currentEmojiMarkup = { [weak self] in
            return self?.pageView?.currentPhotoEmojiMarkup()
        }
        editHandler.save = { [weak self] in
            self?.pageView?.saveEditing()
        }
        // As today's profile: leaving with messages selected asks first (K §5.4).
        self.attemptNavigation = { [weak self] action in
            guard let self else {
                return true
            }
            return self.selection.attemptNavigation(action)
        }

        // As today's profile: the gallery's hidden media reaches the tabs, so the tile it opened from hides under it.
        self.hiddenMediaDisposable = context.sharedContext.mediaManager.galleryHiddenMediaManager.hiddenIds().startStrict(next: { [weak self] ids in
            guard let self else {
                return
            }
            var hiddenMedia: [EngineMessage.Id: [EngineRawMedia]] = [:]
            for id in ids {
                if case let .chat(accountId, messageId, media) = id, accountId == self.context.account.id {
                    hiddenMedia[messageId] = [media]
                }
            }
            self.actionEnvironment.interaction?.hiddenMedia = hiddenMedia
            self.actionEnvironment.paneContainer?.updateHiddenMedia()
        })
        self.refreshMessageTagStatsDisposable = context.engine.messages.refreshMessageTagStats(peerId: peerId, threadId: chatLocation.threadId, tags: [.video, .photo, .gif, .music, .voiceOrInstantVideo, .webPage, .file, .polls]).startStrict()

        self.scrollToTop = { [weak self] in
            guard let self, self.isNodeLoaded, let pageView = self.node.hostView.componentView as? ProfileScreenComponent.View else {
                return
            }
            pageView.scrollToTop()
        }

        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: initialPresentationData.strings.Common_Back, style: .plain, target: nil, action: nil)

        // A bot's profile page starts from its stored widget area (the bot-profile widget design, §6.3): a local read,
        // which the page waits for, and so does the push of a page whose first data has the widget, so that it opens on
        // the widget.
        var waitsForWidgetStorage = false
        if case let .user(user)? = firstData.peer, user.botInfo != nil {
            self.debugWidgetHTML = MessageWidgetProfilePageDebug.takeNextOpen()
            // A cached widget counts only while TelegramCore talks its API (it may be parked: `botProfileWidgetApiIsAvailable`).
            waitsForWidgetStorage = (botProfileWidgetApiIsAvailable && (firstData.cachedData as? CachedUserData)?.botProfileWidget != nil) || self.debugWidgetHTML != nil
            if waitsForWidgetStorage {
                // Past the 5-minute throttle of ordinary opens, so the page is the current one each time (design §6.1).
                context.account.viewTracker.forceUpdateCachedPeerData(peerId: user.id)
            }
            self.readWidgetPageStorage(botId: user.id)
        }

        // The first data has its peer: the push shows the page at once (the async opening).
        if firstData.peer != nil {
            self.didSetReady = true
            if waitsForWidgetStorage {
                self.readyValue.set(self.widgetPageStorageLoaded.get() |> filter { $0 } |> take(1))
            } else {
                self.readyValue.set(.single(true))
            }
        }

        // The first data's side effects, which the skipped replay below does not run: a forum root's topic exceptions,
        // the members search (5b fix wave 2's review), the orbits' gifts (loaded during the open, springing in with
        // it: `ProfileOrbitIntro`).
        self.subscribeToForumTopicExceptionsIfNeeded(data: firstData)
        self.subscribeToOrbitGiftsIfNeeded(data: firstData)
        if firstData.members != nil, let peerId = firstData.peer?.id {
            self.search.prepareMembersSearch(peerId: peerId)
        }

        self.dataDisposable = (combineLatest(queue: Queue.mainQueue(), self.screenData.get(), sharedPresentationData.get(), safetyHandler.forceIsContact.get())
        |> deliverOnMainQueue).startStrict(next: { [weak self] data, presentationData, forceIsContact in
            guard let self else {
                return
            }
            // The promises replay their latest values at once, here in init. When nothing changed since the initial data was
            // read, that replay is skipped: init applied it already. When a value moved on meanwhile (newer data, or a
            // caller's presentation data replaying another object), this first callback applies it as any later one does,
            // and `updatePageComponent()` then loads the page's view inside init: harmless, and only a little early.
            if let initialDataReplay = self.initialDataReplay {
                self.initialDataReplay = nil
                if data === initialDataReplay && presentationData === self.presentationData && !forceIsContact {
                    return
                }
            }
            // Today's screen: after Add Contact the user counts as a contact until the data says so itself.
            if data.isContact && forceIsContact {
                safetyHandler.forceIsContact.set(false)
            } else {
                data.forceIsContact = forceIsContact
            }
            self.isContactForced = data.forceIsContact
            let stringsUpdated = self.presentationData.strings !== presentationData.strings
            self.currentData = data
            self.presentationData = presentationData
            self.actionEnvironment.data = data
            self.updateWidgetPage()
            self.actionEnvironment.presentationData = presentationData
            self.subscribeToForumTopicExceptionsIfNeeded(data: data)
            self.subscribeToOrbitGiftsIfNeeded(data: data)
            let musicBefore = self.musicHandler?.track.map { _ in self.musicHandler?.displayTrack?.fileId }
            self.musicHandler?.update(data: data)
            let musicAfter = self.musicHandler?.track.map { _ in self.musicHandler?.displayTrack?.fileId }
            let islandChanged = musicBefore != musicAfter
            if data.members != nil, let peerId = data.peer?.id {
                self.search.prepareMembersSearch(peerId: peerId)
            }
            self.memberHandler.record(data.members)
            self.disablesScreenshots = peerInfoIsCopyProtected(data: data, sharedMediaFromForumTopic: self.sharedMediaFromForumTopic)
            if self.isNodeLoaded {
                setLayerDisableScreenshots(self.displayNode.layer, self.disablesScreenshots)
            }
            if stringsUpdated {
                self.navigationItem.backBarButtonItem = UIBarButtonItem(title: presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
            }
            // The island arriving, leaving or taking another track slides the page as today's strip did (P §2.2).
            if islandChanged && self.didAppear {
                self.pageView?.beginContentShift()
                self.updatePageComponent()
                self.pageView?.commitContentShift()
            } else {
                self.updatePageComponent()
            }
            // As today's screen: a push waits for the first data that has its peer, so the page never lands blank.
            if !self.didSetReady, data.peer != nil {
                self.didSetReady = true
                self.readyValue.set(.single(true))
            }
        })

        // A user opened from a message gets their full data fetched with it (today: unless their access hash is personal).
        if let sourceMessageId {
            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> deliverOnMainQueue).startStandalone(next: { peer in
                guard case let .user(user) = peer else {
                    return
                }
                if case .personal = user.accessHash {
                } else {
                    let _ = context.engine.peers.fetchAndUpdateCachedPeerData(peerId: peerId, sourceMessageId: sourceMessageId).startStandalone()
                }
            })
        }

        if case let .reaction(messageId) = entry {
            self.reactionDisposable = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.Message(id: messageId))
            |> deliverOnMainQueue).startStrict(next: { [weak self] message in
                guard let self else {
                    return
                }
                self.reactionMessage = message
                if self.currentData != nil {
                    self.updatePageComponent()
                }
            })
        }

        self.settingsDisposable = (combineLatest(queue: Queue.mainQueue(),
            context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings]),
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] sharedData, accountPeer in
            guard let self else {
                return
            }
            let translationSettings = sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) ?? .defaultSettings
            self.actionEnvironment.translationSettings = translationSettings
            // Today's phone menu (`PeerInfoScreenOpenPhone`): the account's own number decides the tip.
            var accountIsFromUS = false
            if let accountPeer, case let .user(user) = accountPeer, let phone = user.phone, let (country, _) = lookupCountryIdByNumber(phone, configuration: self.context.currentCountriesConfiguration.with { $0 }), country.id == "US" {
                accountIsFromUS = true
            }
            guard translationSettings != self.translationSettings || accountIsFromUS != self.accountIsFromUS else {
                return
            }
            self.translationSettings = translationSettings
            self.accountIsFromUS = accountIsFromUS
            if self.currentData != nil {
                self.updatePageComponent()
            }
        })
    }

    /// Opened from a reaction: the reaction rows replace block, report and the key; Delete Reaction shows when the account
    /// can remove the user's reaction.
    private var reactionState: ProfileReactionState? {
        guard case .reaction = self.entry else {
            return nil
        }
        var canDeleteReaction = false
        if let message = self.reactionMessage, let authorId = self.currentData?.peer?.id {
            canDeleteReaction = profileCanDeleteReaction(message: message, authorId: authorId)
        }
        return ProfileReactionState(canDeleteReaction: canDeleteReaction)
    }

    /// Search opens over a collapsed photo (slice 2b): today's closes the expanded photo at once.
    func collapseExpandedPhoto() {
        self.pageView?.collapsePhoto(animated: false)
    }

    /// The avatar the story camera returns into, unless the photo is expanded.
    func avatarViewForStoryCamera() -> UIView? {
        return self.pageView?.avatarViewForStoryCamera()
    }

    /// A handler's menu from a header button dims the others (the voice chat's options).
    func setHeaderButtonHighlighted(_ kind: ProfileButtonKind?) {
        self.pageView?.setHeaderButtonHighlighted(kind)
    }

    private var pageView: ProfileScreenComponent.View? {
        guard self.isNodeLoaded else {
            return nil
        }
        return self.node.hostView.componentView as? ProfileScreenComponent.View
    }

    /// The tabs' colours, for the tabs created from now on (their signal) and the next layout.
    func setPaneLook(_ look: ProfilePaneLook) {
        if self.paneLookValue != look {
            self.paneLookValue = look
            self.paneLook.set(look)
        }
    }

    /// What a tab that takes the profile's colour is created with: its presentation data in the current colours, and the
    /// colours as they change (a list tab's rows draw from this signal, not from the layouts).
    var coloredPaneUpdatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) {
        let initial = profilePanePresentationData(self.paneUpdatedPresentationData.initial, look: self.paneLookValue)
        let signal = combineLatest(queue: Queue.mainQueue(), self.paneUpdatedPresentationData.signal, self.paneLook.get())
        |> map { presentationData, look -> PresentationData in
            return profilePanePresentationData(presentationData, look: look)
        }
        return (initial, signal)
    }

    /// The tabs' layout presentation data in the current colours, kept while neither changes (the container compares it
    /// by identity).
    func panePresentationData(base: PresentationData) -> PresentationData {
        if let cached = self.cachedPanePresentationData, cached.base === base, cached.look == self.paneLookValue {
            return cached.result
        }
        let result = profilePanePresentationData(base, look: self.paneLookValue)
        self.cachedPanePresentationData = (base, self.paneLookValue, result)
        return result
    }

    private var forumTopicExceptionsDisposable: Disposable?

    /// Today's (`PeerInfoScreen.swift:2886-2896`): a forum root's topics with notification exceptions, for Mute's menu.
    private func subscribeToForumTopicExceptionsIfNeeded(data: PeerInfoScreenData) {
        // The forum root's (today's `chatLocation.threadId == nil`, not the thread's data; review M5).
        guard self.forumTopicExceptionsDisposable == nil, case let .channel(channel) = data.peer, channel.isForumOrMonoForum, self.actionEnvironment.thread == nil else {
            return
        }
        self.forumTopicExceptionsDisposable = (self.context.engine.peers.forumChannelTopicNotificationExceptions(id: channel.id)
        |> deliverOnMainQueue).startStrict(next: { [weak self] list in
            guard let self else {
                return
            }
            self.actionEnvironment.forumTopicNotificationExceptions = list
            self.relayoutPage()
        })
    }

    private var orbitGiftsDisposable: Disposable?
    private weak var orbitGiftsContext: ProfileGiftsContext?
    /// The gifts on orbits around the avatar (slice 8a, P §0, §1.1): pinned collectibles without the worn one.
    private(set) var orbitGifts: [ProfileGiftOrbitsView.Gift] = []
    /// The gifts' intro: held, baked with the open as render-server keyframes, live once the open looks landed
    /// (`ProfileOrbitIntro`; ProfileScreen/CLAUDE.md, "Gifts on open").
    private(set) var orbitIntro = ProfileOrbitIntro()
    /// Between `viewWillDisappear` and the next appearance (a swipe back holding the push, an expansion's close): no intro
    /// starts, and the open's hand-off timer leaves the landing to `viewDidAppear`.
    private var isDisappearing = false

    /// The open looks landed (its hand-off time, `viewDidAppear` at the latest, or the chat-title expansion returning the
    /// page): the live orbit takes over from the baked spring. Once; `relayout` false when the caller lays the page out
    /// itself.
    func landOrbitIntro(relayout: Bool = true) {
        if self.orbitIntro.hasLanded {
            return
        }
        self.orbitIntro.land()
        self.didLandOrbitIntro(relayout: relayout)
    }

    private func didLandOrbitIntro(relayout: Bool) {
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS land gifts=%d t=%.3f", self.orbitGifts.count, CACurrentMediaTime())
        }
        #endif
        if relayout && !self.orbitGifts.isEmpty {
            self.updateGiftOrbits()
        }
    }

    /// Which profiles draw gifts on orbits (P §0): the kind from the data.
    private func orbitGiftsKind(data: PeerInfoScreenData) -> ProfileGiftOrbitsKind {
        guard let peer = data.peer else {
            return .group
        }
        switch peer {
        case let .user(user):
            if user.id == self.context.account.peerId {
                return profileEntryIsMyProfile(self.entry) ? .myProfile : .savedMessages
            }
            if user.botInfo != nil {
                return .bot
            }
            if case .secretChat = data.chatPeer {
                return .secretChat
            }
            return .user
        case let .channel(channel):
            if case .broadcast = channel.info {
                return .channel
            }
            return .group
        default:
            return .group
        }
    }

    private func subscribeToOrbitGiftsIfNeeded(data: PeerInfoScreenData) {
        guard let giftsContext = data.profileGiftsContext, let peer = data.peer, giftsContext !== self.orbitGiftsContext, profileShowsGiftOrbits(kind: self.orbitGiftsKind(data: data)) else {
            return
        }
        self.orbitGiftsContext = giftsContext
        self.orbitGiftsDisposable?.dispose()
        self.orbitGiftsDisposable = (profileOrbitGiftsSignal(context: self.context, giftsContext: giftsContext, peerId: peer.id)
        |> deliverOnMainQueue).startStrict(next: { [weak self] gifts in
            guard let self else {
                return
            }
            if !gifts.isEmpty {
                // Their drops' Metal, built off the main thread while the open runs (once per process).
                profileGiftDropWarmUp()
            }
            if gifts != self.orbitGifts {
                #if DEBUG
                // `TG_PROFILE_GIFTS_DELAY_MS`: the gifts as if from the network (a first visit), for checking the intro.
                if profileGiftsDebugDelay > 0.0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + profileGiftsDebugDelay, execute: { [weak self] in
                        self?.deliverOrbitGifts(gifts)
                    })
                    return
                }
                #endif
                self.deliverOrbitGifts(gifts)
            }
        })
    }

    #if DEBUG
    /// A page flight started (`TG_PROFILE_GIFTS_CHANGE_ON_FLING`).
    func debugPageFlightStarted() {
        guard profileGiftsDebugChangeOnFling, !profileGiftsDebugDidChangeOnFling, self.orbitIntro.hasLanded, self.orbitGifts.count >= 2 else {
            return
        }
        profileGiftsDebugDidChangeOnFling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: { [weak self] in
            guard let self, !self.orbitGifts.isEmpty else {
                return
            }
            self.orbitGifts.removeLast()
            NSLog("PROFILE-GIFTS change-on-fling gifts=%d t=%.3f", self.orbitGifts.count, CACurrentMediaTime())
            self.updateGiftOrbits()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: { [weak self] in
                self?.relayoutPage()
            })
        })
    }
    #endif

    private func deliverOrbitGifts(_ gifts: [ProfileGiftOrbitsView.Gift]) {
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS gifts=%d landed=%d t=%.3f", gifts.count, self.orbitIntro.hasLanded ? 1 : 0, CACurrentMediaTime())
        }
        #endif
        self.orbitGifts = gifts
        self.updateGiftOrbits()
    }

    /// The gifts or their intro changed: the orbits view alone takes them, else (no orbits view or no pass yet) the page
    /// lays out.
    private func updateGiftOrbits() {
        #if DEBUG
        let start = CACurrentMediaTime()
        #endif
        let updated = self.pageView?.updateGiftOrbits() ?? false
        if !updated {
            self.relayoutPage()
        }
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS update orbits=%d ms=%.1f", updated ? 1 : 0, (CACurrentMediaTime() - start) * 1000.0)
        }
        #endif
    }

    /// The page lays out again (a value it reads from the environment changed). While it is lent to the chat-title
    /// expansion its layout waits for the return: only the gifts' intro goes on.
    func relayoutPage() {
        if let pageView = self.pageView, pageView.isLentToExpansion {
            _ = pageView.updateGiftOrbits()
            return
        }
        #if DEBUG
        let start = CACurrentMediaTime()
        #endif
        self.pageView?.relayout(transition: .immediate)
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS relayout ms=%.1f", (CACurrentMediaTime() - start) * 1000.0)
        }
        #endif
    }

    /// Whether this peer's kind shows gifts on orbits (its containers are made before an expansion lends the page).
    var showsOrbitGifts: Bool {
        guard let data = self.currentData else {
            return false
        }
        return profileShowsGiftOrbits(kind: self.orbitGiftsKind(data: data))
    }

    private func updatePageComponent(transition: ComponentTransition = .immediate) {
        self.updateComponent(component: AnyComponent(ProfileScreenComponent(context: self.context, peerId: self.peerId, isOpenedFromChat: self.isOpenedFromChat, data: self.currentData, presentationData: self.presentationData, isContactForced: self.isContactForced, reaction: self.reactionState, callEntries: self.callEntries, accountIsFromUS: self.accountIsFromUS, translationSettings: self.translationSettings, storyListContext: self.storyListContext, storyState: self.firstStoryState)), transition: transition)
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.orbitGiftsDisposable?.dispose()
        self.forumTopicExceptionsDisposable?.dispose()
        self.personalChannelsDisposable?.dispose()
        self.dataDisposable?.dispose()
        self.settingsDisposable?.dispose()
        self.reactionDisposable?.dispose()
        self.hiddenMediaDisposable?.dispose()
        self.refreshMessageTagStatsDisposable?.dispose()
        self.widgetPageStorageDisposable?.dispose()
        self.widgetPageChatDisposable?.dispose()
        if let observer = self.widgetAvailabilityObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// `animated`: the bar's 0.2 s switch over the expanded photo (slice 2b).
    func updateAppearance(glass: PeerInfoNavigationGlass, animated: Bool = false, duration: Double = 0.2) {
        if let fade = self.glassFade {
            if fade.target == glass {
                // The fade gets there; the layouts during it ask for the same glass.
                return
            }
            fade.cancel()
            self.glassFade = nil
        }
        self.navigationGlass = glass
        self.applyAppearance(transition: animated ? .animated(duration: duration, curve: .easeInOut) : .immediate)
    }

    private var glassFade: ProfileBarGlassFade?

    /// The bar's glass to `glass` by hand, its tint and its glyphs a step every frame: UIKit's animated glass change shows
    /// the new tint at its start, so the capsules flashed light on the look switch (measured on Simulator B, 2026-11-13).
    /// `readaptsGlass`: the glass adapts again to the page at every step (`profileLookSwitchReadaptsGlass`), for a switch
    /// back to the colour, where Edit appears as the tabs unpin, and for one that reveals or hides the chat tabs' wallpaper
    /// behind the bar, where Search appears as the tabs pin on a chat tab: the bar's own re-adaptation waits until a
    /// capsule's appearance settles (0.6 s), so Edit showed light over the cover, and Search tinted over the wallpaper, until
    /// then. Not on the way to the plain page otherwise: re-adapting there as Edit leaves flashed the back button light for
    /// two frames (measured on Simulator B).
    func fadeAppearance(to glass: PeerInfoNavigationGlass, duration: Double, readaptsGlass: Bool) {
        // Under the bot's profile page the hidden profile's look switches are recorded, not shown: the bar is the page's.
        if self.widgetPage != nil {
            self.glassFade?.cancel()
            self.glassFade = nil
            self.navigationGlass = glass
            self.applyAppearance()
            return
        }
        var shownFrom: ProfileBarGlassShown?
        if let fade = self.glassFade {
            if fade.target == glass {
                return
            }
            // Retargeted mid-way: the new fade starts from what the bar shows now.
            shownFrom = fade.shown
            fade.cancel()
            self.glassFade = nil
        }
        guard profileGlassIsNative(), let navigationBar = self.navigationBar, shownFrom != nil || glass != self.navigationGlass else {
            self.updateAppearance(glass: glass, animated: true, duration: duration)
            return
        }
        self.glassFade = ProfileBarGlassFade(navigationBar: navigationBar, from: self.navigationGlass, shownFrom: shownFrom, to: glass, base: NavigationBarPresentationData(presentationData: self.presentationData), duration: duration, readaptsGlass: readaptsGlass, buttonColor: { [weak self] buttonColor in
            guard let self else {
                return
            }
            self.navigationButtonColor = buttonColor
            self.barKeys.updateButtonColor(buttonColor, transition: .immediate)
        }, completion: { [weak self] in
            guard let self else {
                return
            }
            self.glassFade = nil
            self.appliedNavigationBarData = nil
            self.navigationGlass = glass
            self.applyAppearance(transition: .immediate)
        })
    }

    /// Per scroll position: the page decides (`profileStatusBarIsLight`).
    func updateStatusBar(isLight: Bool) {
        self.updateStatusBar(isLight: isLight, isOverLightPhoto: false)
    }

    /// Over the open photo's light top, dark whatever the theme.
    func updateStatusBar(isLight: Bool, isOverLightPhoto: Bool) {
        if self.statusBarIsLight != isLight || self.statusBarIsOverLightPhoto != isOverLightPhoto {
            self.statusBarIsLight = isLight
            self.statusBarIsOverLightPhoto = isOverLightPhoto
            self.applyStatusBarStyle()
        }
    }

    /// Whether the page is laying itself out (its `ProfileLayoutGate`), set by the page.
    var isPageLayingOut: () -> Bool = { false }
    private var isStatusBarApplyPending = false

    /// Every write of the status bar's style. Inside a modal (the iPad's sheet) the style's setter lays the navigation's
    /// containers out at once, which lays this screen out inside its own update (ComponentHostView asserts: a coloured
    /// profile's pin flips the style in its layout, measured on the iPad, 2026-11-13); during the page's layout the style
    /// follows on the next main-queue turn instead, once, with the latest value (the light/dark flip and the theme alike).
    private func applyStatusBarStyle() {
        // The bot's profile page: the theme's status bar over the page's colour, not the hidden profile's cover's.
        let style: Display.StatusBarStyle
        if self.widgetPage == nil && self.statusBarIsOverLightPhoto {
            style = .Black
        } else {
            style = self.statusBarIsLight && self.widgetPage == nil ? .White : self.presentationData.theme.rootController.statusBarStyle.style
        }
        if style == self.statusBar.statusBarStyle && !self.isStatusBarApplyPending {
            return
        }
        if self.isPageLayingOut() {
            if !self.isStatusBarApplyPending {
                self.isStatusBarApplyPending = true
                Queue.mainQueue().justDispatch { [weak self] in
                    guard let self else {
                        return
                    }
                    self.isStatusBarApplyPending = false
                    self.applyStatusBarStyle()
                }
            }
            return
        }
        // Faded (0.3 s) once the screen shows, as the look switch's colours: it switched in one frame at the colour change.
        self.statusBar.updateStatusBarStyle(style, animated: self.didAppear)
    }

    /// The bar's glass: the bot's profile page is the page's colour under its bar, plain glass whatever the hidden
    /// profile's cover asks.
    private var barGlass: PeerInfoNavigationGlass {
        return self.widgetPage != nil ? .plain : self.navigationGlass
    }

    /// The bar's presentation data for `glass` over `presentationData`, made once for each glass, theme and strings.
    private func navigationBarData(glass: PeerInfoNavigationGlass, presentationData: PresentationData) -> NavigationBarPresentationData {
        if let applied = self.appliedNavigationBarData, applied.glass == glass, applied.theme === presentationData.theme, applied.strings === presentationData.strings {
            return applied.data
        }
        let base = NavigationBarPresentationData(presentationData: presentationData)
        let data = NavigationBarPresentationData(theme: peerInfoNavigationBarTheme(glass: glass, base: base.theme), strings: base.strings)
        self.appliedNavigationBarData = (glass, presentationData.theme, presentationData.strings, data)
        return data
    }

    /// The container's update of the presentation data (on every return to the app, with the same theme again) gives the
    /// bar this page's glass at once, not the base one until the page's next layout: the two changes of the glass made it
    /// adapt again to the page, which showed the buttons light for a moment on a device.
    override public func navigationBarPresentationData(for presentationData: PresentationData, proposed: NavigationBarPresentationData) -> NavigationBarPresentationData {
        if let fade = self.glassFade, self.widgetPage == nil {
            return fade.shownPresentationData(presentationData)
        }
        return self.navigationBarData(glass: self.barGlass, presentationData: presentationData)
    }

    private func applyAppearance(transition: ContainedViewLayoutTransition = .immediate) {
        // A hand-stepped fade owns the bar's glass until it ends (its last step applies the glass).
        if let navigationBar = self.navigationBar, self.glassFade == nil || self.widgetPage != nil {
            let data = self.navigationBarData(glass: self.barGlass, presentationData: self.presentationData)
            // A no-op unless the container replaced it: the bar compares its theme by identity.
            navigationBar.updatePresentationData(data, transition: transition)
            if self.navigationButtonColor != data.theme.buttonColor {
                self.navigationButtonColor = data.theme.buttonColor
                self.barKeys.updateButtonColor(data.theme.buttonColor, transition: transition)
            }
        }
        self.applyStatusBarStyle()
    }

    /// The chat's expansion lands on this page as on today's profile (`PeerInfoScreenImpl`), when it was opened from the
    /// chat (`profileExpansionAllowed`): a push keeps today's 8 pt limit, so an open that pinned its tabs first is a plain
    /// push; the close goes from any scroll position (spec §2.11; the page is lent where it is, recorded on Simulator B in 1a).
    override public func navigationExpansionDestination(below controller: ViewController, operation: NavigationExpansionOperation) -> NavigationExpansionDestination? {
        // The bot's profile page lands as a fully scrolled profile would; its own scroll never refuses the push.
        if let page = self.widgetPage {
            guard profileExpansionAllowed(isOpenedFromChat: self.isOpenedFromChat, isPush: operation == .push, scrollOffset: 0.0, isSearching: false) else {
                return nil
            }
            return ProfileWidgetPageExpansionDestination(page: page, controller: self)
        }
        guard self.isNodeLoaded, let pageView = self.node.hostView.componentView as? ProfileScreenComponent.View else {
            return nil
        }
        // Edit mode refuses the chat's expansion (today's `PeerInfoScreen.swift:7262`).
        guard !pageView.isEditing, profileExpansionAllowed(isOpenedFromChat: self.isOpenedFromChat, isPush: operation == .push, scrollOffset: pageView.scrollOffset, isSearching: self.search.isActive || pageView.isShowingPaneNavigationContent) else {
            return nil
        }
        return ProfileExpansionDestination(pageView: pageView, controller: self)
    }

    /// Today's `dismissAllTooltips`: the toasts in the window and on the screen commit and leave (not those that outlive
    /// their screen).
    func dismissAllTooltips() {
        self.window?.forEachController({ controller in
            if let controller = controller as? UndoOverlayController, !controller.keepOnParentDismissal {
                controller.dismissWithCommitAction()
            }
        })
        self.forEachController({ controller in
            if let controller = controller as? UndoOverlayController, !controller.keepOnParentDismissal {
                controller.dismissWithCommitAction()
            }
            return true
        })
    }

    override public func displayNodeDidLoad() {
        super.displayNodeDidLoad()
        setLayerDisableScreenshots(self.displayNode.layer, self.disablesScreenshots)
        // Today's (`PeerInfoScreen.swift:2790-2796`): no swipe back while editing, X leaves edit mode. Only the gesture:
        // other navigation (a split view's detail replaced, a notification's chat) still goes through.
        self.view.disablesInteractiveTransitionGestureRecognizerNow = { [weak self] in
            return self?.pageView?.isEditing ?? false
        }
        // The kill switch or the isolation switch changed: the page goes, comes, or is made again where widgets now run,
        // in place (design §6.1), as a bubble lays itself out again.
        self.widgetAvailabilityObserver = NotificationCenter.default.addObserver(forName: MessageWidgetAvailability.didChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateWidgetPage()
        })
        self.updateWidgetPage()
    }

    /// Today's: anything presented over the profile first commits its toasts.
    override public func present(_ controller: ViewController, in context: PresentationContextType, with arguments: Any? = nil, blockInteraction: Bool = false, completion: @escaping () -> Void = {}) {
        self.dismissAllTooltips()
        super.present(controller, in: context, with: arguments, blockInteraction: blockInteraction, completion: completion)
    }

    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.isDisappearing = true
        self.dismissAllTooltips()
    }

    override public func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS willAppear t=%.3f", CACurrentMediaTime())
        }
        #endif
        self.isDisappearing = false
        // The gifts' orbits move while the page is on screen (slice 8a).
        self.pageView?.setGiftOrbitsVisible(true)
        // The gifts spring in with the push (`startOrbitIntro`); a chat-title expansion's loan, in this same turn, starts
        // its own intro over it. Shown without animation, they are live at once; a later appearance finds them live.
        if animated && !self.orbitIntro.hasLanded {
            // The view is not laid out yet at its push's start: the layout's width, else the window's.
            let width = self.currentlyAppliedLayout?.size.width ?? self.view.bounds.width
            self.startOrbitIntro(open: .push(width: width > 1.0 ? width : mainWindowScreenBounds.width))
        } else if !animated {
            self.landOrbitIntro()
        }
    }

    /// Each intro's start, so that the expansion's loan, replacing the push's intro, cancels its hand-off.
    private var orbitIntroOpen = 0

    /// The profile's open started: the gifts spring in with it, baked on the render server, and the live orbit takes over
    /// as it looks landed (ProfileScreen/CLAUDE.md, "Gifts on open"). `viewDidAppear` lands them at
    /// the latest.
    func startOrbitIntro(open: ProfileGiftIntroTiming.Open) {
        let now = CACurrentMediaTime()
        let timing = ProfileGiftIntroTiming(openStart: now, open: open, reduceMotion: UIAccessibility.isReduceMotionEnabled)
        let opening: ProfileOrbitIntro.Opening
        switch open {
        case .push:
            opening = .push
        case .expansion:
            opening = .expansion
        }
        // Only the expansion's loan replaces a running push's intro; nothing restarts one (the final review's M4).
        let started = self.orbitIntro.start(opening, springStart: timing.springStart, handOff: timing.handOff, isDisappearing: self.isDisappearing)
        #if DEBUG
        if profileGiftsLogEnabled {
            NSLog("PROFILE-GIFTS start %@ started=%d springStart=%.3f handOff=%.3f t=%.3f", opening == .push ? "push" : "expansion", started ? 1 : 0, timing.springStart ?? -1.0, timing.handOff, now)
        }
        #endif
        guard started else {
            return
        }
        self.orbitIntroOpen += 1
        let introOpen = self.orbitIntroOpen
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.0, timing.handOff - now), execute: { [weak self] in
            guard let self, self.orbitIntroOpen == introOpen, !self.orbitIntro.hasLanded else {
                return
            }
            // A swipe back holding the push: `viewDidAppear` lands it if the profile stays (the final review's M3).
            if self.orbitIntro.landOnTimer(isDisappearing: self.isDisappearing) {
                self.didLandOrbitIntro(relayout: true)
            }
        })
        // The orbits view hears of it in the next turn, never in this one: the open's.
        if !self.orbitGifts.isEmpty {
            DispatchQueue.main.async { [weak self] in
                self?.updateGiftOrbits()
            }
        }
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        self.pageView?.setGiftOrbitsVisible(false)
    }

    private var personalChannelsDisposable: Disposable?

    /// My Profile's channels that may be the personal one (today's `refreshHasPersonalChannelsIfNeeded`, on every appearance):
    /// the edit page offers Personal Channel when one exists.
    private func refreshPersonalChannelsIfNeeded() {
        guard profileEntryIsMyProfile(self.entry), self.peerId == self.context.account.peerId, self.personalChannelsDisposable == nil else {
            return
        }
        self.personalChannelsDisposable = (self.context.engine.peers.adminedPublicChannels(scope: .forPersonalProfile)
        |> deliverOnMainQueue).startStrict(next: { [weak self] channels in
            guard let self else {
                return
            }
            self.personalChannelsDisposable?.dispose()
            self.personalChannelsDisposable = nil
            if self.actionEnvironment.personalChannels != channels {
                self.actionEnvironment.personalChannels = channels
                self.relayoutPage()
            }
        })
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.refreshPersonalChannelsIfNeeded()
        // The chat-title expansion's intro waits for the page's return (`ProfileOrbitIntro.landsOnReturn`).
        if !(self.orbitIntro.landsOnReturn && self.pageView?.isLentToExpansion == true) {
            self.landOrbitIntro()
        }
        DispatchQueue.main.async { [weak self] in
            self?.didAppear = true
        }
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.applyAppearance()
        self.lastLayout = layout
        self.layoutWidgetPage()
    }

    // MARK: - The bot's profile page

    /// Shows the bot's widget as the page while its cached data carries one (design §6.1): made when it appears, made
    /// again when its payload or flags change, removed when it goes; a state change reaches the running widget.
    private func updateWidgetPage() {
        // The first data is applied in init; the page is made once the screen's view is (`displayNodeDidLoad`), so a
        // push already opens on it.
        guard self.isNodeLoaded else {
            return
        }
        let debugWidget = self.debugWidgetHTML.map { _ in
            return BotProfileWidget(canQuery: false, backgroundQuery: false, payload: Data(), publicData: nil, publicDataHash: nil, chatData: nil)
        }
        guard let data = self.currentData, case let .user(user)? = data.peer, let botInfo = user.botInfo,
              let widget = debugWidget ?? (botProfileWidgetApiIsAvailable ? (data.cachedData as? CachedUserData)?.botProfileWidget : nil),
              MessageWidgetAvailability.renderingEnabled else {
            self.removeWidgetPage()
            return
        }
        let isBlocked = (data.cachedData as? CachedUserData)?.isBlocked ?? false
        // The chat's emptiness, until its first read lands taken as empty (the server's flag decides then).
        self.observeWidgetPageChat(botId: user.id)
        let phase: ProfileWidgetPage.Phase
        if debugWidget != nil {
            // The debug path's page is before Start, whatever the bot's chat holds.
            phase = .start
        } else {
            switch profileWidgetPagePhase(canQuery: widget.canQuery, chatIsEmpty: self.widgetPageChatIsEmpty, isBlocked: isBlocked, hasMainApp: botInfo.flags.contains(.hasWebApp)) {
            case .start:
                phase = .start
            case .restart:
                phase = .restart
            case .openApp:
                phase = .openApp
            case .message:
                phase = .message
            }
        }
        let title = EnginePeer.user(user).compactDisplayTitle
        let status = data.status?.text ?? ""
        let host = ProfileWidgetPageHost.current
        if let page = self.widgetPage, page.widget.payload == widget.payload, page.widget.canQuery == widget.canQuery, page.widget.backgroundQuery == widget.backgroundQuery, self.widgetPageHost == host {
            page.update(presentationData: self.presentationData)
            page.update(title: title, status: status)
            page.update(phase: phase)
            page.update(state: MessageWidgetState(chatData: widget.chatData, publicData: widget.publicData), publicDataHash: widget.publicDataHash)
            return
        }
        self.removeWidgetPage()
        // Never again for a widget that failed, on any screen, until a new payload or new flags (design §6.6). The debug
        // path's cases are told apart by their HTML.
        let failureMemoryAccountId = self.context.account.peerId.id._internalGetInt64Value()
        let failureMemoryBotId = user.id.id._internalGetInt64Value()
        let failureMemoryWidget = ProfileWidgetFailureMemory.Widget(payload: self.debugWidgetHTML.map { Data($0.utf8) } ?? widget.payload, canQuery: widget.canQuery, backgroundQuery: widget.backgroundQuery, host: host)
        guard ProfileWidgetFailureMemory.shared.admits(accountId: failureMemoryAccountId, botId: failureMemoryBotId, widget: failureMemoryWidget) else {
            return
        }
        // Made once its stored area is read: the read calls back here when it lands (inside this call, had it been
        // delivered at once, and that call made the page). A screen whose first data had no peer starts the read now.
        guard let stored = self.widgetPageStorage else {
            self.readWidgetPageStorage(botId: user.id)
            return
        }
        let viewer = MessageWidgetViewer(id: self.context.account.peerId.id._internalGetInt64Value())
        // Storage keyed by (account, bot), apart from the bot's messages', kept across Start, re-creation and payload
        // changes (design §6.3).
        let storageKey: MessageWidgetStorageStore.Key
        let storageWriter: MessageWidgetStorageWriter?
        if self.debugWidgetHTML != nil {
            // The debug path's widget keeps its storage in memory, apart from the bot's own page (a key that persists
            // nothing never answers a persisting one).
            storageKey = MessageWidgetStorageStore.Key(accountPeerId: self.context.account.peerId, message: EngineMessage.Id(peerId: user.id, namespace: Namespaces.Message.Local, id: 0), persists: false)
            storageWriter = nil
        } else {
            storageKey = MessageWidgetStorageStore.Key(accountPeerId: self.context.account.peerId, botProfile: user.id)
            storageWriter = MessageWidgetEngineStorageWriter(engine: self.context.engine)
        }
        let storageSink = MessageWidgetStorageSink(owner: AnyHashable(user.id), key: storageKey, writer: storageWriter)
        let storage = MessageWidgetStorageStore.shared.preload(storageKey, stored: self.debugWidgetHTML == nil ? stored : [])
        guard let page = ProfileWidgetPage(context: self.context, bot: .user(user), botId: user.id, title: title, status: status, widget: widget, viewer: viewer, phase: phase, storage: storage, storageSink: storageSink, debugHTML: self.debugWidgetHTML, presentationData: self.presentationData) else {
            // No decode: as a failed start, remembered.
            ProfileWidgetFailureMemory.shared.recordFailure(accountId: failureMemoryAccountId, botId: failureMemoryBotId, widget: failureMemoryWidget)
            return
        }
        let botId = user.id
        let isDebug = self.debugWidgetHTML != nil
        page.onButton = { [weak self] phase in
            // The debug path's page sends nothing to the bot.
            guard let self, !isDebug else {
                return
            }
            switch phase {
            case .start:
                let _ = self.context.engine.messages.requestStartBot(botPeerId: botId, payload: nil).startStandalone()
            case .restart:
                // The chat's Restart (`unblockPeer`): unblock, then start.
                let engine = self.context.engine
                let _ = (engine.privacy.requestUpdatePeerIsBlocked(peerId: botId, isBlocked: false)
                |> deliverOnMainQueue).startStandalone(completed: {
                    let _ = engine.messages.requestStartBot(botPeerId: botId, payload: nil).startStandalone()
                })
            case .openApp:
                self.actionRouter.perform(.openBotApp)
            case .message:
                self.actionRouter.perform(.openChat)
            }
        }
        page.onFailed = { [weak self] in
            guard let self else {
                return
            }
            ProfileWidgetFailureMemory.shared.recordFailure(accountId: failureMemoryAccountId, botId: failureMemoryBotId, widget: failureMemoryWidget)
            self.removeWidgetPage()
        }
        page.present = { [weak self] controller in
            guard let navigationController = self?.navigationController as? NavigationController else {
                return false
            }
            navigationController.pushViewController(controller)
            return true
        }
        page.pollsPublicData = self.debugWidgetHTML == nil
        page.onCopyText = { [weak self] text in
            self?.copyFromWidgetPage(text)
        }
        page.onOpenUrl = { [weak self] url, concealed in
            self?.messageHandler.openUrl(url: url, concealed: concealed, forceConcealed: concealed, external: false)
        }
        self.widgetPage = page
        self.widgetPageHost = host
        let touchLock = MessageWidgetChatLockRecognizer()
        self.view.addGestureRecognizer(touchLock)
        self.widgetPageTouchLock = touchLock
        if let navigationBar = self.navigationBar, navigationBar.view.superview === self.view {
            self.view.insertSubview(page, belowSubview: navigationBar.view)
        } else {
            self.view.addSubview(page)
        }
        self.node.hostView.isHidden = true
        self.barKeys.onWidgetPageMore = { [weak self] sourceView, gesture in
            self?.presentWidgetPageMenu(sourceView: sourceView, gesture: gesture)
        }
        self.barKeys.setWidgetPage(true)
        self.layoutWidgetPage()
        self.applyAppearance()
    }

    /// Follows whether the bot's chat is empty, once the page is in play; a change lays the button out again.
    private func observeWidgetPageChat(botId: EnginePeer.Id) {
        guard self.widgetPageChatDisposable == nil else {
            return
        }
        // Held before it starts: a value delivered at once calls back into `updateWidgetPage`, which must find it.
        let disposable = MetaDisposable()
        self.widgetPageChatDisposable = disposable
        disposable.set((self.context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.TopMessage(id: botId))
        |> map { message -> Bool in
            return message == nil
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] isEmpty in
            guard let self, self.widgetPageChatIsEmpty != isEmpty else {
                return
            }
            self.widgetPageChatIsEmpty = isEmpty
            self.updateWidgetPage()
        }))
    }

    /// Reads the page's stored widget area once (a local read); the page is made when it lands.
    private func readWidgetPageStorage(botId: EnginePeer.Id) {
        guard self.widgetPageStorageDisposable == nil else {
            return
        }
        let disposable = MetaDisposable()
        self.widgetPageStorageDisposable = disposable
        disposable.set((MessageWidgetEngineStorageWriter.botProfileArea(engine: self.context.engine, botId: botId)
        |> take(1)
        |> deliverOnMainQueue).startStrict(next: { [weak self] entries in
            guard let self else {
                return
            }
            self.widgetPageStorage = entries
            self.updateWidgetPage()
            self.widgetPageStorageLoaded.set(true)
        }))
    }

    private func removeWidgetPage() {
        guard let page = self.widgetPage else {
            return
        }
        self.widgetPage = nil
        page.removeFromSuperview()
        if let touchLock = self.widgetPageTouchLock {
            self.widgetPageTouchLock = nil
            self.view.removeGestureRecognizer(touchLock)
        }
        self.barKeys.setWidgetPage(false)
        if self.isNodeLoaded {
            self.node.hostView.isHidden = false
        }
        // The normal profile's bar keys, glass and status bar again: its page lays out and applies its set.
        self.applyAppearance()
        self.pageView?.relayout(transition: .immediate)
    }

    /// The page's copyText as a bubble's (sdk-v1 §2.15): copied with a toast that says what was copied, so a widget
    /// cannot show one text and copy another unnoticed; where the bot's chat forbids copying, nothing is copied and the
    /// toast says why.
    private func copyFromWidgetPage(_ text: String) {
        let presentationData = self.presentationData
        let copyProtected = self.currentData.map { peerInfoIsCopyProtected(data: $0, sharedMediaFromForumTopic: nil) } ?? false
        let content: UndoOverlayContent
        if copyProtected {
            content = .info(title: nil, text: presentationData.strings.Conversation_CopyProtectionInfoPrivate(self.currentData?.peer?.compactDisplayTitle ?? "").string, timeout: nil, customUndoText: nil)
        } else {
            UIPasteboard.general.string = text
            content = .copy(text: text)
        }
        self.present(UndoOverlayController(presentationData: presentationData, content: content, elevatedLayout: false, animateInAsReplacement: false, action: { _ in return false }), in: .current)
    }

    /// The page's ⋯ (design §6.2): what the page hides from the header, then the bot's More menu, from the facts the
    /// hidden page's snapshot holds.
    private func presentWidgetPageMenu(sourceView: UIView, gesture: ContextGesture?) {
        guard let page = self.widgetPage, let snapshot = self.pageView?.snapshot else {
            gesture?.cancel()
            return
        }
        let entries = profileWidgetPageMenu(buttons: snapshot.buttons, notification: snapshot.notification, moreMenu: snapshot.moreMenu, buttonOpensApp: page.phase == .openApp, canAddToGroup: snapshot.bot?.worksWithGroups ?? false)
        let _ = self.menuPresenter.present(.single(entries), tip: nil, anchor: .barButton(sourceView), gesture: gesture, overlay: .controller, passthroughTouchEvent: nil, dismissed: {})
    }

    /// The page's geometry from the screen's layout: the device's edges (the status bar, the home indicator, the sides)
    /// and the bar's height below the status bar as the header (design §6.2).
    private func layoutWidgetPage() {
        guard let page = self.widgetPage, let layout = self.lastLayout else {
            return
        }
        // What a full-screen Mini App gets (`WebAppController`'s `customInsets`): the status height the bar sits under
        // (compact beside iPhone Duo's status island), the safe sides, the home indicator.
        let device = MessageWidgetSafeArea(top: layout.navigationBarStatusBarHeight ?? 0.0, right: layout.safeInsets.right, bottom: layout.intrinsicInsets.bottom, left: layout.safeInsets.left)
        let buttonSides = layout.bottomEdgeSideInsets()
        page.frame = CGRect(origin: .zero, size: layout.size)
        page.update(geometry: ProfileWidgetPage.Geometry(size: layout.size, deviceSafeArea: device, rowCenterY: self.widgetPageRowCenterY(layout: layout), buttonSideInsets: UIEdgeInsets(top: 0.0, left: buttonSides.left, bottom: 0.0, right: buttonSides.right)))
    }

    /// The bar's button row, as the profile's page finds it: the back button's centre, or where the bar puts its row
    /// before it lays out (`ProfileScreenComponent`'s `rowCenterY`).
    private func widgetPageRowCenterY(layout: ContainerViewLayout) -> CGFloat {
        let navigationHeight = self.navigationLayout(layout: layout).navigationFrame.maxY
        let statusBar = layout.statusBarHeight ?? 0.0
        if let navigationBar = self.navigationBar, let backButtonFrame = navigationBar.backButtonFrame(in: navigationBar.view), backButtonFrame.height > 0.0, backButtonFrame.midY > statusBar, backButtonFrame.midY < navigationHeight {
            return backButtonFrame.midY
        }
        return profileRowCenterFallback(navigationHeight: navigationHeight, barHeight: profileBarHeight(presentedInGlassModal: self._presentedInModal && self._hasGlassStyle))
    }


    // MARK: - PeerInfoScreen

    public func activateEdit() {
        self.pageView?.beginEditing(focusNote: false)
    }

    public func openEmojiStatusSetup() {
        // slice 7: own profile.
    }

    public func openBirthdaySetup() {
        // slice 7: own profile.
    }

    /// A Stories or previews tab's selection (today's; an own bot's previews since slice 4b).
    public func toggleStorySelection(ids: [Int32], isSelected: Bool) {
        self.selection.toggleStories(ids: ids, isSelected: isSelected)
    }

    /// A tab's reordering (today's: it starts whatever the pane asks; Done ends it).
    public func togglePaneIsReordering(isReordering: Bool) {
        self.selection.beginReordering()
    }

    /// A Stories or previews tab ends its selection (today's: the bar's Done).
    public func cancelItemSelection() {
        self.actionRouter.perform(.selectionDone)
    }

    public func openAvatarSetup(completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?) {
        // slice 7: own profile.
    }

    public func openAvatars() {
        // slice 7: own profile.
    }

    public func updateProfilePhoto(_ image: UIImage) {
        // slice 7: own profile.
    }

    public func updateProfileVideo(_ image: UIImage, video: Any?, values: Any?, markup: UploadPeerPhotoMarkup?) {
        // slice 7: own profile.
    }
}

/// What the profile bar's glass shows now during a hand-stepped fade: a retargeted fade starts from it.
final class ProfileBarGlassShown {
    var tintColor: UIColor?
    var buttonColor: UIColor

    init(tintColor: UIColor?, buttonColor: UIColor) {
        self.tintColor = tintColor
        self.buttonColor = buttonColor
    }
}

/// The bar's glass and its keys' colour to `target` by hand, a step every frame (`ProfileGlassFade`): UIKit's animated
/// glass change shows the new tint at its start, and the bar's keys (their icons and titles) take a new colour at once.
/// The profile's bar and Settings v2's (`fadeAppearance`).
final class ProfileBarGlassFade {
    let target: PeerInfoNavigationGlass
    /// What the bar shows now: a fade retargeted mid-way starts from it.
    let shown: ProfileBarGlassShown
    private var fade: ProfileGlassFade?

    /// From `from` (the glass applied), or from `shownFrom` (what a fade cut mid-way shows). `buttonColor` gets the keys'
    /// colour at every step, for the keys the bar does not draw (the icon slot); `readaptsGlass`: the glass adapts again to
    /// the page at every step (`profileLookSwitchReadaptsGlass`). The first step runs before this returns.
    init(navigationBar: NavigationBar, from: PeerInfoNavigationGlass, shownFrom: ProfileBarGlassShown?, to target: PeerInfoNavigationGlass, base: NavigationBarPresentationData, duration: Double, readaptsGlass: Bool, buttonColor: @escaping (UIColor) -> Void, completion: @escaping () -> Void) {
        self.target = target
        let fromTheme = peerInfoNavigationBarTheme(glass: from, base: base.theme)
        let toTheme = peerInfoNavigationBarTheme(glass: target, base: base.theme)
        let isDark = base.theme.overallDarkAppearance
        let fromTintColor = shownFrom.flatMap { $0.tintColor } ?? (shownFrom == nil ? fromTheme.glassTintColor : nil)
        let fromButtonColor = shownFrom?.buttonColor ?? fromTheme.buttonColor
        let fromTint = fromTintColor.map { GlassBackgroundView.TintColor(kind: .custom(style: .default, color: $0)) }
        let toTint = toTheme.glassTintColor.map { GlassBackgroundView.TintColor(kind: .custom(style: .default, color: $0)) }
        let shown = ProfileBarGlassShown(tintColor: fromTintColor, buttonColor: fromButtonColor)
        self.shown = shown
        self.fade = ProfileGlassFade(duration: duration, step: { [weak navigationBar] fraction in
            guard let navigationBar else {
                return
            }
            var tintColor: UIColor?
            if let tint = profileBlendedGlassTint(from: fromTint, to: toTint, fraction: fraction, isDark: isDark), case let .custom(_, color) = tint.kind {
                tintColor = color
            }
            let color = profileBlendedColor(fromButtonColor, toTheme.buttonColor, fraction: fraction)
            shown.tintColor = tintColor
            shown.buttonColor = color
            let data = NavigationBarPresentationData(theme: peerInfoNavigationBarTheme(glassTintColor: tintColor, buttonColor: color, base: base.theme), strings: base.strings)
            navigationBar.updatePresentationData(data, transition: .immediate)
            if readaptsGlass {
                navigationBar.readaptGlassToBackdrop()
            }
            buttonColor(color)
        }, completion: completion)
    }

    func cancel() {
        self.fade?.cancel()
    }

    /// The bar's presentation data for what the fade shows now, in `presentationData`'s theme.
    func shownPresentationData(_ presentationData: PresentationData) -> NavigationBarPresentationData {
        let base = NavigationBarPresentationData(presentationData: presentationData)
        return NavigationBarPresentationData(theme: peerInfoNavigationBarTheme(glassTintColor: self.shown.tintColor, buttonColor: self.shown.buttonColor, base: base.theme), strings: base.strings)
    }
}

/// The profile serves its page core (`ProfilePageCore`): the gifts, the music, the avatar's setup and menus, the bar, and
/// the routing of the core's actions through the profile's router.
extension ProfileScreen: ProfilePageCoreController {
    var pageThread: ChatReplyThreadMessage? {
        return self.actionEnvironment.thread
    }

    var pageMenuPresenter: ProfileMenuPresenter? {
        return self.menuPresenter
    }

    func pageCoreRoute(_ action: ProfileAction, source: ProfileActionSource) {
        self.actionRouter.perform(action, source: source)
    }
}
