import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import ViewControllerComponent
import PeerInfoData
import PeerInfoPaneNode
import ProfileModel
import SettingsModel
import AccountUtils
import ContextUI
import AccountPeerContextItem
import QrCode
import NavigationExpansionTransition
import UndoUI
import SettingsUI
import MediaEditor
import MediaEditorScreen
import LegacyComponents

/// Settings v2 (docs/superpowers/specs/2026-11-20-settings-v2-design.md): the Settings tab on the page core
/// (`ProfilePageCore`) with profile v2's look and CoreList scrolling, behind Debug Settings ▸ "Settings v2 [Restart App]"
/// and `ios_killswitch_disable_settings_v2` (`SettingsV2Switch`, latched at launch). Built synchronously at launch by
/// `TelegramRootController`; its data (`peerInfoScreenSettingsData`, with the inputs today's Settings gives it) arrives
/// later, and the page shows the header until then.
public final class SettingsScreen: ViewControllerComponentContainer, PeerInfoScreen, KeyShortcutResponder {
    let context: AccountContext
    public let peerId: EnginePeer.Id
    public let chatLocation: ChatLocation
    /// The root controller (today's `parentController`): the accepted photo's toast opens Settings through it.
    public weak var parentController: TelegramRootControllerInterface? {
        didSet {
            // Today's falls back to it while the tab is not shown (`ProfileActionEnvironment.fallbackNavigationController`).
            self.actionEnvironment?.fallbackNavigationController = self.parentController
        }
    }

    /// Today's caches the root controller reads through the Settings tab (`getPrivacySettings`,
    /// `getNotificationExceptions`): filled as today's Settings fills them.
    public let privacySettings = Promise<AccountPrivacySettings?>()
    public let twoStepAuthData: Promise<TwoStepAuthData?>
    public let notificationExceptions = Promise<NotificationExceptionsList?>()
    public var isGiftsBottomPanelVisible: Bool {
        return false
    }

    /// The data's inputs (today's controller's and node's, Q §2).
    let accountsAndPeers = Promise<((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)])>()
    let activeSessionsContextAndCount = Promise<(ActiveSessionsContext, Int, WebSessionsContext)?>()
    let archivedPacks = Promise<[ArchivedStickerPackItem]?>()
    let starsContext: StarsContext?
    let tonContext: StarsContext?

    /// The page core's controller side (`ProfilePageCoreController`).
    var orbitIntro = ProfileOrbitIntro()
    /// The gifts on orbits (`profileOrbitGiftsSignal` over the data's gifts context).
    private(set) var orbitGifts: [ProfileGiftOrbitsView.Gift] = []
    private var orbitGiftsDisposable: Disposable?
    private weak var orbitGiftsContext: ProfileGiftsContext?
    /// The header's level and gifts' taps (profile v2's `ProfileHeaderTapHandler` over this screen's environment).
    private(set) var headerTapHandler: ProfileHeaderTapHandler?
    var isPageLayingOut: () -> Bool = { false }
    private var navigationGlass: PeerInfoNavigationGlass = .plain
    private var appliedNavigationBarData: (glass: PeerInfoNavigationGlass, theme: PresentationTheme, strings: PresentationStrings, data: NavigationBarPresentationData)?
    /// A hand-stepped fade of the bar (`fadeAppearance`): it owns the bar until it ends.
    private var glassFade: ProfileBarGlassFade?
    private var statusBarIsLight = false
    private var statusBarIsOverLightPhoto = false
    /// An upload that started before the page was built (a chat's accepted suggestion before Settings was ever opened):
    /// its ring, applied when the page first lays out (today's loads its node for the ring).
    private var pendingAvatarUpload: (image: UIImage, mode: ProfileAvatarEditMode, progress: ProfileAvatarUploadProgress?)?
    private var isStatusBarApplyPending = false

    private var dataDisposable: Disposable?
    /// The rows' structure last applied (which rows, not their values): a change animates.
    private var appliedRowsKey: [SettingsRowsKey]?
    private weak var appliedBackTitleStrings: PresentationStrings?
    /// Today's `ready`: set on the first data.
    private let readyValue = Promise<Bool>()
    private var didSetReady = false
    override public var ready: Promise<Bool> {
        return self.readyValue
    }
    private var tabBarItemDisposable: Disposable?
    private var accountsAndPeersDisposable: Disposable?
    /// The accounts as last delivered (today's `accountsAndPeersValue`): the tab's switcher and double tap read it.
    private var accountsAndPeersValue: ((AccountContext, EnginePeer)?, [(AccountContext, EnginePeer, Int32)])?
    /// The data last delivered (today's node's `data`): the destinations read its global settings.
    private(set) var currentData: PeerInfoScreenData?
    /// Today's destinations' state (`PeerInfoScreenNode`): the Privacy screen's write-backs, the support chat, the tips
    /// channel, the FAQ's cached page, the wallet's availability refresh.
    let blockedPeers = Promise<BlockedPeersContext?>(nil)
    let hasTwoStepAuth = Promise<Bool?>(nil)
    let supportPeerDisposable = MetaDisposable()
    let tipsPeerDisposable = MetaDisposable()
    let logoutConfirmationDisposable = MetaDisposable()
    let cachedFaq = Promise<ResolvedUrl?>(nil)
    var didSetCachedFaq = false
    var isRefreshingWalletAvailability = false
    /// The bar's keys (QR, Search, Edit; Cancel and Done while editing).
    private(set) var barKeys: SettingsBarKeys?
    /// The search (`SettingsSearch`), hosted by the page.
    private(set) var search: SettingsSearch?
    /// The search's two-step input (today's `twoStepAccessConfiguration`).
    let twoStepAccessConfiguration = Promise<TwoStepVerificationAccessConfiguration?>(nil)
    /// The QR key's expansion (`openQrCode(fromNavigationButton:)`).
    var isPreparingQrCode = false
    /// The account's photo setup: profile v2's (`ProfileAvatarSetup`) over an action environment hosted by this screen.
    private(set) var actionEnvironment: ProfileActionEnvironment?
    private(set) var profileAvatarSetup: ProfileAvatarSetup?
    /// The account's channels that may be its personal one (`refreshPersonalChannelsIfNeeded`).
    var personalChannels: [TelegramAdminedPublicChannel]?
    var personalChannelsDisposable: Disposable?
    /// The status picker (`openEmojiStatusPicker`), at most once a second.
    weak var emojiStatusSelectionController: ViewController?
    var lastEmojiStatusPickerTimestamp: Double?
    weak var expansionQrCodeToPush: ViewController?
    weak var expandedQrCode: ViewController?

    public init(context: AccountContext) {
        self.context = context
        self.peerId = context.account.peerId
        self.chatLocation = .peer(id: context.account.peerId)
        self.twoStepAuthData = context.twoStepAuthData
        if let starsContext = context.starsContext {
            self.starsContext = starsContext
            starsContext.load(force: true)
        } else {
            self.starsContext = nil
        }
        if let tonContext = context.tonContext {
            self.tonContext = tonContext
            tonContext.load(force: true)
        } else {
            self.tonContext = nil
        }
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }

        super.init(
            context: context,
            component: SettingsScreenComponent(context: context, data: nil, presentationData: presentationData),
            navigationBarAppearance: .transparent,
            updatedPresentationData: nil
        )

        // The image stays nil until the tab item's signal sets it (today's): the tab bar waits for it, so the primary
        // account's avatar (several accounts) or the holiday icon shows first, never a gear before it.
        self.tabBarItem.title = presentationData.strings.Settings_Title
        self.tabBarItemContextActionType = .always
        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)

        let barKeys = SettingsBarKeys(controller: self)
        barKeys.perform = { [weak self] key, _ in
            self?.performBarKey(key)
        }
        self.barKeys = barKeys
        barKeys.update(isEditing: false, presentationData: presentationData, buttonColor: nil, animated: false)
        self.search = SettingsSearch(controller: self)
        // Today's re-tap on the selected tab: the page back to its top, animated.
        self.scrollToTop = { [weak self] in
            self?.pageView?.core.scrollPageToTop()
        }

        let actionEnvironment = ProfileActionEnvironment(context: context, chatPeerId: context.account.peerId, entry: .generic, presentationData: presentationData)
        actionEnvironment.hostController = self
        actionEnvironment.fallbackNavigationController = self.parentController
        actionEnvironment.privacySettings = self.privacySettings
        self.actionEnvironment = actionEnvironment
        let avatarSetup = ProfileAvatarSetup(environment: actionEnvironment)
        avatarSetup.onUploadStarted = { [weak self] image, mode in
            guard let self else {
                return
            }
            if let pageView = self.pageView {
                pageView.core.avatarUploadStarted(image: image, mode: mode)
            } else {
                self.pendingAvatarUpload = (image, mode, nil)
            }
        }
        avatarSetup.onUploadProgress = { [weak self] progress in
            guard let self else {
                return
            }
            if let pageView = self.pageView {
                pageView.core.avatarUploadProgressed(progress)
            } else if self.pendingAvatarUpload != nil {
                self.pendingAvatarUpload?.progress = progress
            }
        }
        avatarSetup.onUploadEnded = { [weak self] in
            self?.pendingAvatarUpload = nil
            self?.pageView?.core.avatarUploadEnded()
        }
        avatarSetup.onPhotoRemoved = { [weak self] in
            self?.pageView?.core.removeShownPhoto()
        }
        avatarSetup.currentEmojiMarkup = { [weak self] in
            #if DEBUG
            // `SIMCTL_CHILD_TG_SETTINGS_V2_FAKE_EMOJI_PHOTO=1`: the shown photo as one made from an emoji, on a green-to-blue
            // background (the emoji itself does not resolve): the emoji editor's start, on an account without one.
            if ProcessInfo.processInfo.environment["TG_SETTINGS_V2_FAKE_EMOJI_PHOTO"] == "1" {
                return TelegramMediaImage.EmojiMarkup(content: .emoji(fileId: 1), backgroundColors: [0x34C759, 0x007AFF])
            }
            #endif
            return self?.pageView?.core.currentPhotoEmojiMarkup()
        }
        avatarSetup.onAcceptedInfo = { [weak self] in
            self?.parentController?.openSettings(edit: false)
        }
        self.profileAvatarSetup = avatarSetup
        self.headerTapHandler = ProfileHeaderTapHandler(environment: actionEnvironment)
        self.orbitIntro.land()

        self.startData()

        #if DEBUG
        // `SIMCTL_CHILD_TG_SETTINGS_V2_OFFSCREEN_PHOTO_SETUP=1`: 8 s after launch, while another tab shows, the chat list's
        // photo suggestion's call (`openAvatarSetup`), to see the setup open with this tab off the screen.
        // `SIMCTL_CHILD_TG_SETTINGS_V2_FAKE_PENDING_UPLOAD=1`: 3 s after launch, before the page is opened, an accepted
        // suggestion's upload start at 40 % (nothing is uploaded), ended 30 s later: the ring the page shows once opened.
        // `=early`: at once, before the page exists (the pending path).
        if let fakeUpload = ProcessInfo.processInfo.environment["TG_SETTINGS_V2_FAKE_PENDING_UPLOAD"], fakeUpload == "1" || fakeUpload == "early" {
            let start = { [weak self] in
                guard let self, let setup = self.profileAvatarSetup, let image = generateSingleColorImage(size: CGSize(width: 120.0, height: 120.0), color: .systemTeal) else {
                    return
                }
                NSLog("SETTINGS-V2 fake pending upload: page built \(self.pageView != nil)")
                setup.onUploadStarted?(image, .accept)
                setup.onUploadProgress?(.value(0.4))
                Queue.mainQueue().after(30.0) {
                    setup.onUploadEnded?()
                }
            }
            if fakeUpload == "early" {
                start()
            } else {
                Queue.mainQueue().after(3.0, start)
            }
        }
        if ProcessInfo.processInfo.environment["TG_SETTINGS_V2_OFFSCREEN_PHOTO_SETUP"] == "1" {
            Queue.mainQueue().after(8.0) { [weak self] in
                guard let self else {
                    return
                }
                NSLog("SETTINGS-V2 offscreen photo setup: has navigation \(self.navigationController != nil)")
                self.openAvatarSetup(completedWithUploadingImage: { _, _ in
                    return nil
                })
            }
        }
        #endif

        self.accountsAndPeersDisposable = (self.accountsAndPeers.get()
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            self?.accountsAndPeersValue = value
        })
        self.tabBarItemDisposable = (settingsTabItemSignal(context: context, accountsAndPeers: self.accountsAndPeers.get())
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let self else {
                return
            }
            self.tabBarItem.title = value.title
            self.tabBarItem.image = value.image
            self.tabBarItem.selectedImage = value.selectedImage
            self.tabBarItem.animationName = value.isAvatar || value.reduceMotion ? nil : "TabSettings"
            self.tabBarItem.ringSelection = value.isAvatar
            self.tabBarItem.badgeValue = value.badgeValue
            self.tabBarItem.accessibilityValue = value.badgeAccessibilityValue
        })
    }

    // MARK: - The bar

    /// A bar key's action (today's `performNavigationButtonAction` for Settings).
    func performBarKey(_ key: PeerInfoHeaderNavigationButtonKey) {
        switch key {
        case .qrCode:
            self.openQrCode(fromNavigationButton: true)
        case .search:
            self.activateSearch()
        case .edit:
            self.activateEdit()
        case .cancel:
            self.cancelEditing()
        case .done:
            self.saveEditing()
        default:
            break
        }
    }

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        if let pending = self.pendingAvatarUpload, let pageView = self.pageView {
            self.pendingAvatarUpload = nil
            pageView.core.avatarUploadStarted(image: pending.image, mode: pending.mode)
            if let progress = pending.progress {
                pageView.core.avatarUploadProgressed(progress)
            }
        }
    }

    override public func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        preheatQrCode()
        self.refreshPersonalChannelsIfNeeded()
    }

    /// Today's (PIS:7146-7157): a pending logout confirmation's text fetch cancelled, the pending toasts committed, the
    /// status picker dismissed.
    override public func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        self.logoutConfirmationDisposable.set(nil)
        self.dismissAllTooltips()
        self.emojiStatusSelectionController?.dismiss()
    }

    /// Settings left the tab bar while still on screen: its expanded photo collapses once it is off it (`viewDidDisappear`).
    private var collapsesPhotoOnDisappear = false

    /// Today's (PIS:7111-7121): the tab left (removed from the tab bar), an expanded photo collapses 0.1 s later. A swipe
    /// between tabs takes Settings out of the tab bar when it commits and slides it out for 0.4 s more
    /// (`TabBarControllerImpl.commitTabSwipe`): the photo then collapses once Settings is off the screen, not in view.
    override public func didMove(toParent viewController: UIViewController?) {
        super.didMove(toParent: viewController)
        if viewController == nil {
            Queue.mainQueue().after(0.1) { [weak self] in
                guard let self else {
                    return
                }
                if self.isViewLoaded, self.view.window != nil {
                    self.collapsesPhotoOnDisappear = true
                    return
                }
                self.collapseExpandedPhoto()
            }
        }
    }

    override public func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if self.collapsesPhotoOnDisappear {
            self.collapsesPhotoOnDisappear = false
            if self.parent == nil {
                self.collapseExpandedPhoto()
            }
        }
    }

    private func collapseExpandedPhoto() {
        guard let core = self.pageView?.core, core.isPhotoExpanded else {
            return
        }
        core.collapsePhoto(animated: false)
    }

    /// Today's: the pending toasts commit before anything is presented.
    override public func present(_ controller: ViewController, in context: PresentationContextType, with arguments: Any? = nil, blockInteraction: Bool = false, completion: @escaping () -> Void = {}) {
        self.dismissAllTooltips()
        super.present(controller, in: context, with: arguments, blockInteraction: blockInteraction, completion: completion)
    }

    override public func navigationExpansionSource(above controller: ViewController, operation: NavigationExpansionOperation) -> NavigationExpansionSource? {
        return self.settingsQrExpansionSource(above: controller, operation: operation)
    }

    // MARK: - The tab (today's)

    override public func tabBarItemHasDoubleTapAction() -> Bool {
        return false
    }

    override public func tabBarItemPerformDoubleTapAction() {
        guard let (maybePrimary, other) = self.accountsAndPeersValue, maybePrimary != nil, let account = other.first else {
            return
        }
        self.switchToAccount(id: account.0.account.id)
    }

    /// Today's account switcher: Add Account, this account, then the others (a tap switches).
    override public func tabBarItemContextAction(sourceView: ContextExtractedContentContainingView, gesture: ContextGesture) {
        guard let (maybePrimary, other) = self.accountsAndPeersValue, let primary = maybePrimary else {
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let strings = presentationData.strings

        var items: [ContextMenuItem] = []
        items.append(.action(ContextMenuActionItem(text: strings.Settings_AddAccount, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Add"), color: theme.contextMenu.primaryColor)
        }, action: { [weak self] _, f in
            self?.openSettings(.addAccount)
            f(.dismissWithoutContent)
        })))
        items.append(.custom(AccountPeerContextItem(context: self.context, account: self.context.account, peer: primary.1, action: { _, f in
            f(.default)
        }), true))
        if !other.isEmpty {
            items.append(.separator)
        }
        for account in other {
            let id = account.0.account.id
            items.append(.custom(AccountPeerContextItem(context: self.context, account: account.0.account, peer: account.1, action: { [weak self] _, f in
                self?.switchToAccount(id: id)
                f(.dismissWithoutContent)
            }), true))
        }
        let controller = makeContextController(presentationData: presentationData, source: .reference(SettingsTabContextReferenceContentSource(sourceView: sourceView)), items: .single(ContextController.Items(content: .list(items))), recognizer: nil, gesture: gesture)
        self.context.sharedContext.mainWindow?.presentInGlobalOverlay(controller)
    }

    /// Today's: ⌘0 opens Saved Messages.
    public var keyShortcuts: [KeyShortcut] {
        return [
            KeyShortcut(
                input: "0",
                modifiers: [.command],
                action: { [weak self] in
                    self?.openSettings(.savedMessages)
                }
            )
        ]
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        self.dataDisposable?.dispose()
        self.tabBarItemDisposable?.dispose()
        self.accountsAndPeersDisposable?.dispose()
        self.supportPeerDisposable.dispose()
        self.tipsPeerDisposable.dispose()
        self.logoutConfirmationDisposable.dispose()
        self.personalChannelsDisposable?.dispose()
        self.orbitGiftsDisposable?.dispose()
    }

    /// Today's Settings' data (`PeerInfoScreenImpl(isSettings: true)`: the controller's sessions and accounts, the node's
    /// promises), into the component as it arrives.
    private func startData() {
        let context = self.context
        let activeSessionsContextAndCountSignal = deferred { () -> Signal<(ActiveSessionsContext, Int, WebSessionsContext)?, NoError> in
            let activeSessionsContext = context.engine.privacy.activeSessions()
            let webSessionsContext = context.engine.privacy.webSessions()
            let otherSessionCount = activeSessionsContext.state
            |> map { state -> Int in
                return state.sessions.filter({ !$0.isCurrent }).count
            }
            |> distinctUntilChanged
            return otherSessionCount
            |> map { value in
                return (activeSessionsContext, value, webSessionsContext)
            }
        }
        self.activeSessionsContextAndCount.set(activeSessionsContextAndCountSignal)
        self.accountsAndPeers.set(activeAccountsAndPeers(context: context))
        self.notificationExceptions.set(.single(NotificationExceptionsList(peers: [:], settings: [:]))
        |> then(
            context.engine.peers.notificationExceptionsList()
            |> map(Optional.init)
        ))
        self.privacySettings.set(.single(nil) |> then(context.engine.privacy.requestAccountPrivacySettings() |> map(Optional.init)))
        self.archivedPacks.set(.single(nil) |> then(context.engine.stickers.archivedStickerPacks() |> map(Optional.init)))
        self.twoStepAccessConfiguration.set(.single(nil) |> then(context.engine.auth.twoStepVerificationConfiguration()
        |> map { value -> TwoStepVerificationAccessConfiguration? in
            return TwoStepVerificationAccessConfiguration(configuration: value, password: nil)
        }))
        let hasPassport = self.twoStepAuthData.get()
        |> map { data -> Bool in
            return data?.hasSecretValues ?? false
        }
        let data = peerInfoScreenSettingsData(context: context, peerId: self.peerId, accountsAndPeers: self.accountsAndPeers.get() |> map { $0.1 }, activeSessionsContextAndCount: self.activeSessionsContextAndCount.get(), notificationExceptions: self.notificationExceptions.get(), privacySettings: self.privacySettings.get(), archivedStickerPacks: self.archivedPacks.get(), hasPassport: hasPassport, starsContext: self.starsContext, tonContext: self.tonContext)
        self.dataDisposable = (combineLatest(queue: .mainQueue(), data, context.sharedContext.presentationData)
        |> deliverOnMainQueue).startStrict(next: { [weak self] data, presentationData in
            guard let self else {
                return
            }
            self.currentData = data
            self.subscribeToOrbitGiftsIfNeeded(data: data)
            self.actionEnvironment?.data = data
            self.actionEnvironment?.presentationData = presentationData
            // The theme's status bar style follows a theme change (dark and light).
            self.applyStatusBarStyle()
            // Today's: a change of the rows themselves (a suggestion dismissed, a mini app or an account added or removed)
            // animates; the first data and value-only changes apply at once.
            let rows = settingsSections(settingsFacts(data: data, context: context))
            let rowsKey = rows.map { SettingsRowsKey(section: $0.section, rows: $0.rows.map(SettingsRowsKey.kind)) }
            let transition: ComponentTransition
            if let previous = self.appliedRowsKey, previous != rowsKey {
                transition = .spring(duration: 0.4)
            } else {
                transition = .immediate
            }
            self.appliedRowsKey = rowsKey
            // Today's back title, again on a strings change.
            if self.appliedBackTitleStrings !== presentationData.strings {
                self.appliedBackTitleStrings = presentationData.strings
                self.navigationItem.backBarButtonItem = UIBarButtonItem(title: presentationData.strings.Common_Back, style: .plain, target: nil, action: nil)
            }
            self.updateComponent(component: AnyComponent(SettingsScreenComponent(context: context, data: data, presentationData: presentationData)), transition: transition)
            // Today's `ready`: on the first data, so a tab switch waits for the filled page.
            if !self.didSetReady {
                self.didSetReady = true
                self.readyValue.set(.single(true))
            }
        })
    }

    /// The account's gifts on orbits, from the data's gifts context (as the profile's).
    private func subscribeToOrbitGiftsIfNeeded(data: PeerInfoScreenData) {
        guard let giftsContext = data.profileGiftsContext, giftsContext !== self.orbitGiftsContext else {
            return
        }
        self.orbitGiftsContext = giftsContext
        self.orbitGiftsDisposable?.dispose()
        self.orbitGiftsDisposable = (profileOrbitGiftsSignal(context: self.context, giftsContext: giftsContext, peerId: self.context.account.peerId)
        |> deliverOnMainQueue).startStrict(next: { [weak self] gifts in
            guard let self else {
                return
            }
            if !gifts.isEmpty {
                profileGiftDropWarmUp()
            }
            if gifts != self.orbitGifts {
                self.orbitGifts = gifts
                // The orbits view alone takes them, else (no orbits view or no pass yet) the page lays out.
                if !(self.pageView?.core.updateGiftOrbits() ?? false) {
                    self.pageView?.state?.updated(transition: .immediate)
                }
            }
        })
    }

    /// The page's view (the component's), once loaded.
    var pageView: SettingsScreenComponent.View? {
        guard self.isNodeLoaded else {
            return nil
        }
        return self.node.hostView.componentView as? SettingsScreenComponent.View
    }

    // MARK: - PeerInfoScreen (the outside callers; Task 6 completes them)

    /// The bar's Edit and today's callers (`tg://settings/edit`): edit mode inline.
    public func activateEdit() {
        self.pageView?.beginEditing()
    }

    /// Edit mode's Cancel (the drafts dropped) and Done (today's save).
    func cancelEditing() {
        self.pageView?.endEditing()
    }

    func saveEditing() {
        self.pageView?.saveEditing()
    }

    /// The bar's Search and the tab's (today's `tabBarActivateSearch`).
    func activateSearch() {
        self.search?.activate()
    }

    override public func tabBarActivateSearch() {
        self.activateSearch()
    }

    override public func tabBarDeactivateSearch() {
        self.search?.deactivate()
    }

    /// Over the expanded photo a horizontal swipe pages between the photos (`beginsPhotoPan`): it does not switch tabs.
    override public func tabBarSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        if let core = self.pageView?.core, core.isPhotoExpanded, !core.photoView.isHidden {
            let photoRect = CGRect(origin: CGPoint(), size: CGSize(width: core.photoView.width, height: core.photoView.width))
            if photoRect.contains(self.view.convert(point, to: core.photoView)) {
                return []
            }
        }
        return super.tabBarSwipeAllowedDirections(at: point)
    }

    /// Today's `dismissAllTooltips`: the toasts in the window and on the screen commit and leave.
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

    /// Today's (`invokeDisplayPremiumIntro`): the status picker, anchored at the header's badge (the Settings row's
    /// destination and outside callers).
    public func openEmojiStatusSetup() {
        guard let pageView = self.pageView, let badgeView = pageView.core.headerView.badgeView else {
            return
        }
        self.openEmojiStatusPicker(sourceView: badgeView)
    }

    /// Today's: edit mode with the birthday's picker open.
    public func openBirthdaySetup() {
        self.pageView?.beginEditing(opensBirthday: true)
    }

    public func toggleStorySelection(ids: [Int32], isSelected: Bool) {
    }

    public func togglePaneIsReordering(isReordering: Bool) {
    }

    public func cancelItemSelection() {
    }

    /// Today's (`tg://settings/profile-photo`, the chat list's photo suggestion, through the root controller): the photo
    /// setup once the page exists; `completedWithUploadingImage` runs once the editor finishes (the chat list's upload
    /// toast, the link's return to Settings), and the editor flies into the view it returns.
    public func openAvatarSetup(completedWithUploadingImage: @escaping (UIImage, Signal<PeerInfoAvatarUploadStatus, NoError>) -> UIView?) {
        let proceed = { [weak self] in
            self?.profileAvatarSetup?.openAccountPhotoSetup(completedWithUploadingImage: completedWithUploadingImage)
        }
        if !self.isNodeLoaded {
            self.loadDisplayNode()
            Queue.mainQueue().after(0.1) {
                proceed()
            }
        } else {
            proceed()
        }
    }

    /// Today's: the account's photos in the gallery (the root controller's `openAvatars`).
    public func openAvatars() {
        if !self.isNodeLoaded {
            self.loadDisplayNode()
        }
        self.pageView?.core.openGallery(fromExpandedPhoto: false)
    }

    /// The account's photo setup (profile v2's `ProfileAvatarSetup`); `isFallback`: the public photo the Privacy screen
    /// sets (its `completion` is not called, as today's).
    func openAvatarForEditing(isFallback: Bool = false, completion: @escaping (UIImage?) -> Void = { _ in }) {
        if isFallback {
            self.profileAvatarSetup?.openPublicPhotoSetup()
        } else {
            let _ = self.profileAvatarSetup?.perform(.setPeerPhoto, source: .none)
        }
    }

    /// The public photo removed (the Privacy screen's Remove Public Photo): the alert, then `completion` and the removal.
    func openAvatarRemoval(isFallback: Bool = false, completion: @escaping () -> Void = {}) {
        if isFallback {
            self.profileAvatarSetup?.openPublicPhotoRemoval(completion: completion)
        }
    }

    public func updateProfilePhoto(_ image: UIImage) {
        self.profileAvatarSetup?.uploadAccountPhoto(image)
    }

    public func updateProfileVideo(_ image: UIImage, video: Any?, values: Any?, markup: UploadPeerPhotoMarkup?) {
        self.profileAvatarSetup?.uploadAccountVideo(image, video: video as? MediaEditorScreenImpl.MediaResult.VideoResult, values: values as? MediaEditorValues, markup: markup)
    }

    // MARK: - The bar's look

    /// The bar's glass for the page's look (plain, or tinted over the coloured header and the photo), as the profile's.
    func applyBarGlass(_ glass: PeerInfoNavigationGlass, transition: ContainedViewLayoutTransition) {
        self.navigationGlass = glass
        guard let navigationBar = self.navigationBar else {
            return
        }
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let data = self.navigationBarData(glass: glass, presentationData: presentationData)
        navigationBar.updatePresentationData(data, transition: transition)
        self.barKeys?.updateButtonColor(data.theme.buttonColor, transition: transition)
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

    /// The container's update of the presentation data gives the bar this page's glass at once, as the profile's
    /// (`ProfileScreen.navigationBarPresentationData`): the base glass until the page's next layout made the bar adapt
    /// again to the page, which showed its keys light for a moment on every return to the app.
    override public func navigationBarPresentationData(for presentationData: PresentationData, proposed: NavigationBarPresentationData) -> NavigationBarPresentationData {
        if let fade = self.glassFade {
            return fade.shownPresentationData(presentationData)
        }
        return self.navigationBarData(glass: self.navigationGlass, presentationData: presentationData)
    }
}

/// The chat accepts a suggested photo through the Settings tab (`SettingsTabScreen`).
extension SettingsScreen: SettingsTabScreen {
    public func acceptSuggestedPhoto(_ image: UIImage, uploadStatus: Promise<PeerInfoAvatarUploadStatus>?) {
        self.profileAvatarSetup?.acceptSuggestedPhoto(image, uploadStatus: uploadStatus)
    }

    public func acceptSuggestedVideo(_ image: UIImage, video: Any?, values: Any?, markup: UploadPeerPhotoMarkup?, uploadStatus: Promise<PeerInfoAvatarUploadStatus>?) {
        self.profileAvatarSetup?.acceptSuggestedVideo(image, video: video as? MediaEditorScreenImpl.MediaResult.VideoResult, values: values as? MediaEditorValues, markup: markup, uploadStatus: uploadStatus)
    }

    public func acceptSuggestedLegacyVideo(_ image: UIImage, asset: Any?, adjustments: Any?) {
        self.profileAvatarSetup?.acceptSuggestedLegacyVideo(image, asset: asset, adjustments: adjustments as? TGVideoEditAdjustments)
    }
}

/// The Settings tab serves its page core: no gifts on orbits, no music of its own yet, no avatar menu.
extension SettingsScreen: ProfilePageCoreController {
    var musicHandler: ProfileMusicHandler? {
        return nil
    }

    /// The account's gifts on orbits (today's gifts on the cover, Q §3): My Profile's kind.
    var showsOrbitGifts: Bool {
        return profileShowsGiftOrbits(kind: .myProfile)
    }

    /// A tab never opens with a push: the gifts are live from the start (`orbitIntro` landed in init).
    func startOrbitIntro(open: ProfileGiftIntroTiming.Open) {
    }

    func landOrbitIntro(relayout: Bool) {
        self.orbitIntro.land()
    }

    var avatarSetup: ProfileAvatarSetup? {
        return self.profileAvatarSetup
    }

    var pageMenuPresenter: ProfileMenuPresenter? {
        return nil
    }

    var avatarInitiallyExpanded: Bool {
        return false
    }

    var pageThread: ChatReplyThreadMessage? {
        return nil
    }

    func updateAppearance(glass: PeerInfoNavigationGlass, animated: Bool, duration: Double) {
        if let fade = self.glassFade {
            if fade.target == glass {
                // The fade gets there; the layouts during it ask for the same glass.
                return
            }
            fade.cancel()
            self.glassFade = nil
        }
        self.applyBarGlass(glass, transition: animated ? .animated(duration: duration, curve: .easeInOut) : .immediate)
    }

    /// The bar's glass and keys (QR, Edit, Search) to `glass` by hand, a step every frame, as the profile's
    /// (`ProfileBarGlassFade`): through the bar's animated update the keys took the new colour in one frame.
    func fadeAppearance(to glass: PeerInfoNavigationGlass, duration: Double, readaptsGlass: Bool) {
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
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        self.glassFade = ProfileBarGlassFade(navigationBar: navigationBar, from: self.navigationGlass, shownFrom: shownFrom, to: glass, base: NavigationBarPresentationData(presentationData: presentationData), duration: duration, readaptsGlass: readaptsGlass, buttonColor: { [weak self] color in
            self?.barKeys?.updateButtonColor(color, transition: .immediate)
        }, completion: { [weak self] in
            guard let self else {
                return
            }
            self.glassFade = nil
            // The steps replaced the bar's data: the target's is applied again.
            self.appliedNavigationBarData = nil
            self.applyBarGlass(glass, transition: .immediate)
        })
    }

    func updateStatusBar(isLight: Bool) {
        self.updateStatusBar(isLight: isLight, isOverLightPhoto: false)
    }

    /// Over the open photo's light top, dark whatever the theme (as the profile's).
    func updateStatusBar(isLight: Bool, isOverLightPhoto: Bool) {
        if self.statusBarIsLight != isLight || self.statusBarIsOverLightPhoto != isOverLightPhoto {
            self.statusBarIsLight = isLight
            self.statusBarIsOverLightPhoto = isOverLightPhoto
            self.applyStatusBarStyle()
        }
    }

    /// Light over the coloured look, else the theme's (white over a dark theme), as profile v2's `applyStatusBarStyle`.
    /// Written on the next main-queue turn, once, with the latest value: the page asks during its own layout, and the
    /// style's setters re-lay the navigation out (profile v2's assert inside a modal, 2026-11-13).
    func applyStatusBarStyle() {
        if self.isStatusBarApplyPending {
            return
        }
        self.isStatusBarApplyPending = true
        Queue.mainQueue().justDispatch { [weak self] in
            guard let self else {
                return
            }
            self.isStatusBarApplyPending = false
            let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
            // Display's style (the container has its own type of that name).
            let style: Display.StatusBarStyle = self.statusBarIsOverLightPhoto ? .Black : (self.statusBarIsLight ? .White : presentationData.theme.rootController.statusBarStyle.style)
            // Faded (0.3 s) while the screen shows, as the profile's.
            let animated = self.isViewLoaded && self.view.window != nil
            if self.statusBar.statusBarStyle != style {
                self.statusBar.updateStatusBarStyle(style, animated: animated)
            }
            // A tab's style reaches the screen through its tab bar controller, which copies it only when the tab is
            // selected (`TabBarControllerImpl`); while this tab shows, the change follows.
            if let tabBarController = self.parent as? TabBarController, tabBarController.currentController === self, tabBarController.statusBar.statusBarStyle != style {
                tabBarController.statusBar.updateStatusBarStyle(style, animated: animated)
            }
        }
    }

    /// The core's actions: the editing avatar's photo setup, a gift's or the level's tap (profile v2's handlers).
    func pageCoreRoute(_ action: ProfileAction, source: ProfileActionSource) {
        if self.profileAvatarSetup?.perform(action, source: source) == true {
            return
        }
        let _ = self.headerTapHandler?.perform(action, source: source)
    }

    #if DEBUG
    func debugPageFlightStarted() {
    }
    #endif
}
