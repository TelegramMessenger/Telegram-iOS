import Foundation
import UIKit
import Display
import SwiftSignalKit
import ComponentFlow
import ViewControllerComponent
import TelegramCore
import TelegramPresentationData
import AccountContext
import PhoneNumberFormat
import PeerInfoData
import PeerInfoPaneNode
import ProfileModel
import ProfileMotion
import SettingsModel
import PhotoResources
import ItemListPeerItem
import ContextUI
import AsyncDisplayKit
import EdgeEffect

/// The Settings tab's page (Settings v2): the page core's header (My Profile's, with the "+phone • @username" status
/// line) over the Settings cards, on CoreList's engine. Hosts `ProfilePageCore` as the profile's view does, without tabs,
/// buttons or a chat-title expansion.
final class SettingsScreenComponent: Component {
    typealias EnvironmentType = ViewControllerComponentContainer.Environment

    let context: AccountContext
    let data: PeerInfoScreenData?
    let presentationData: PresentationData

    init(context: AccountContext, data: PeerInfoScreenData?, presentationData: PresentationData) {
        self.context = context
        self.data = data
        self.presentationData = presentationData
    }

    static func ==(lhs: SettingsScreenComponent, rhs: SettingsScreenComponent) -> Bool {
        return lhs.context === rhs.context && lhs.data === rhs.data && lhs.presentationData === rhs.presentationData
    }

    final class View: UIView, ProfilePageCoreHost {
        /// The page every profile-like screen shares (`ProfilePageCore`).
        let core = ProfilePageCore()
        private(set) var component: SettingsScreenComponent?
        private(set) weak var state: EmptyComponentState?
        private(set) weak var controller: SettingsScreen?
        /// Edit mode (`SettingsEditPage.swift`): the session's drafts and the edit page's views.
        var isEditing = false
        var editSession: ProfileEditSession?
        var edit = SettingsEditViews()
        var isLayingOutEditing = false
        lazy var hapticFeedback = HapticFeedback()
        /// The bar's height at the last layout (the focused field keeps clear of it).
        var navigationHeight: CGFloat = 0.0
        /// The avatar's gallery and stories (as the profile's).
        private var avatarActions: ProfileAvatarActions?
        /// The account's own expiring stories: the avatar's ring and its tap (today's, Q §3).
        private var storyListContext: PeerExpiringStoryListContext?
        /// Inside `update`: a story state replayed by a subscription made there waits for the next layout.
        private var isInUpdate = false
        /// The Settings cards, under the header (`SettingsRowBuilder`).
        private let sectionStackView = ProfileSectionStackView()
        private var rowContents: [String: ProfileInfoRowCustomContent] = [:]
        private var rowActions: [String: SettingsRowAction] = [:]
        private var accountMenus: [String: AccountRecordId] = [:]
        /// The bot apps' settings icons (today's `iconSignal`), loaded once per bot.
        private var botIcons: [EnginePeer.Id: UIImage] = [:]
        private var botIconDisposables: [EnginePeer.Id: Disposable] = [:]
        /// The search's hosts (as the profile's): the field where the bar's row is, the results over the page.
        private let searchContentHost = ASDisplayNode()
        private let searchBarHost = SparseNode()
        private var searchEdgeEffectView: EdgeEffectView?
        /// Today's bottom edge over the tab bar's band (PIS:5720-5725).
        private let bottomEdgeEffectView = EdgeEffectView()
        /// Only the header is coloured, as the profile's (`ProfileColorExtent.header`, the user's call of 2026-11-26): the
        /// middle of the colours' edge while the account's profile is coloured; the latch that turns the header standard
        /// as the colours leave with the scroll (`ProfileHeaderColorLatch`), what it decided, and what the layout shows
        /// (set by the switch, so a layout between the latch and its dispatched switch keeps the look).
        private var headerColorEdgeMiddleY: CGFloat?
        private var headerColorLatch = ProfileHeaderColorLatch()
        private var appliedHeaderColorHasLeft = false
        private var shownHeaderColorHasLeft = false
        /// The pocket's colour and band from the layout: the colours' switch tints it (`updatePocketTint`).
        private var pocketContent: (color: UIColor, rect: CGRect)?
        /// Inside the look switch's layout (`runLookSwitch`): the bar's glass and the colours fade with it.
        private var isSwitchingLook = false
        /// Inside edit mode's switch's layout (`beginEditing`, `endEditing`): the bar's glass fades to the look, the
        /// standard one in edit mode, over the switch's dissolve.
        var isSwitchingEditMode = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.core.host = self
            self.core.install(in: self)
            // The account's photos as today's Settings lists them ("Public Photo" on the fallback).
            self.core.photoView.isSettings = true
            // The gifts' grab and spin on the page (the core's, as the profile's).
            self.core.wireGifts(on: self)
            self.searchContentHost.isUserInteractionEnabled = false
            self.bottomEdgeEffectView.isUserInteractionEnabled = false
            self.insertSubview(self.bottomEdgeEffectView, aboveSubview: self.core.pageScroller)
            self.addSubview(self.searchContentHost.view)
            self.addSubview(self.searchBarHost.view)
            self.core.pageContentView.insertSubview(self.sectionStackView, belowSubview: self.core.pocketView)
            self.sectionStackView.onTap = { [weak self] id, _ in
                guard let self, let action = self.rowActions[id] else {
                    return
                }
                self.controller?.performRowAction(action)
            }
            // The header's Settings-only taps: the status line's copy menu, the emoji status (or star) opens the picker.
            self.core.headerView.onStatusLongPress = { [weak self] sourceView in
                self?.controller?.openStatusCopyMenu(sourceView: sourceView)
            }
            self.core.headerView.onBadgeTap = { [weak self] badgeView in
                self?.controller?.openEmojiStatusPicker(sourceView: badgeView)
            }
            // The rating's level (today's `starRating` → `ProfileLevelInfoScreen`).
            self.core.headerView.onLevelTap = { [weak self] in
                self?.controller?.pageCoreRoute(.openLevelInfo, source: .none)
            }
            self.sectionStackView.onMenu = { [weak self] id, extracted, gesture in
                guard let self, let accountId = self.accountMenus[id] else {
                    gesture?.cancel()
                    return
                }
                self.controller?.openAccountMenu(id: accountId, sourceView: extracted, gesture: gesture)
            }
        }

        deinit {
            for disposable in self.botIconDisposables.values {
                disposable.dispose()
            }
        }

        /// Today's bot icon (`PeerInfoSettingsItems.swift:202-217`): the app's static settings icon, 30 pt, through
        /// `renderAttachAppIcon`; a bot without one has an empty icon.
        private func loadBotIcons(_ bots: [AttachMenuBot], context: AccountContext) {
            for bot in bots where self.botIconDisposables[bot.peer.id] == nil {
                guard let peer = PeerReference(bot.peer), let icon = bot.icons[.iOSSettingsStatic] else {
                    self.botIconDisposables[bot.peer.id] = EmptyDisposable
                    continue
                }
                let fileReference: FileMediaReference = .attachBot(peer: peer, media: icon)
                let botId = bot.peer.id
                self.botIconDisposables[botId] = (instantPageImageFile(account: context.account, userLocation: .other, fileReference: fileReference, fetched: true)
                |> map { generator -> UIImage? in
                    let size = CGSize(width: 30.0, height: 30.0)
                    let drawingContext = generator(TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: .zero))
                    if let iconImage = drawingContext?.generateImage() {
                        return renderAttachAppIcon(iconImage: iconImage)
                    }
                    return nil
                }
                |> deliverOnMainQueue).startStrict(next: { [weak self] image in
                    guard let self, let image else {
                        return
                    }
                    self.botIcons[botId] = image
                    self.state?.updated(transition: .immediate)
                })
                let _ = freeMediaFileInteractiveFetched(account: context.account, userLocation: .other, fileReference: fileReference).startStandalone()
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        /// The status line under the name: "+phone • @username", as today's Settings (Q §3).
        static func statusText(context: AccountContext, peer: EnginePeer?) -> String {
            guard case let .user(user) = peer else {
                return ""
            }
            var parts: [String] = []
            if let phone = user.phone, !phone.isEmpty {
                parts.append(formatPhoneNumber(context: context, number: phone))
            }
            if let username = user.addressName, !username.isEmpty {
                parts.append("@\(username)")
            }
            return parts.joined(separator: " • ")
        }

        func update(component: SettingsScreenComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            self.isInUpdate = true
            defer {
                self.isInUpdate = false
            }
            self.component = component
            self.state = state
            let environment = environment[EnvironmentType.self].value
            self.controller = environment.controller() as? SettingsScreen
            let core = self.core
            core.controller = self.controller
            core.context = component.context
            core.presentationData = component.presentationData
            core.peer = component.data?.peer
            core.peerId = component.context.account.peerId
            if self.avatarActions == nil {
                self.avatarActions = ProfileAvatarActions(context: component.context)
                core.avatarActions = self.avatarActions
            }
            self.avatarActions?.controller = self.controller
            if self.storyListContext == nil {
                let storyListContext = PeerExpiringStoryListContext(account: component.context.account, peerId: component.context.account.peerId)
                self.storyListContext = storyListContext
                core.subscribeToStoriesIfNeeded(storyListContext: storyListContext, storyState: nil, isSelf: true)
            }

            core.isUpdating = true
            transition.setFrame(view: core.pageScroller, frame: CGRect(origin: CGPoint(), size: availableSize))
            core.isUpdating = false

            let theme = environment.theme
            let rowCenterY = profileRowCenterFallback(navigationHeight: environment.navigationHeight, barHeight: profileBarHeight(presentedInGlassModal: false))
            let bandInsets = profileContentBandInsets(width: availableSize.width, safeInsetLeft: environment.safeInsets.left, safeInsetRight: environment.safeInsets.right)
            let bandMinX = bandInsets.left
            let bandWidth = availableSize.width - bandInsets.left - bandInsets.right

            if let data = component.data, var snapshot = ProfileSnapshot(data: data, context: component.context, presentationData: component.presentationData, isOpenedFromChat: false, videoCallsEnabled: false, isMyProfile: true) {
                snapshot.statusText = View.statusText(context: component.context, peer: data.peer)
                core.snapshot = snapshot
                // The pattern behind the avatar on a coloured page (today's cover).
                core.updateHeaderPattern(peer: data.peer, isSuspiciousPeer: false)
            } else {
                core.snapshot = nil
            }
            // Only the header is coloured, as the profile's: the page under it (the cards, the backdrop) keeps the standard
            // look. The header turns standard once its colours have left as the page scrolled (`updateHeaderColorLook`),
            // and with the photo open, which fades into the standard page (the switch runs as it starts to open or close).
            var look = profileShownLook(core.snapshot?.look ?? .standard, tabsPinned: false, onChatTab: false)
            if self.shownHeaderColorHasLeft || core.isPhotoExpanded || profilePhotoIsOver(expand: core.motion.value(.expand)) {
                look = .standard
            }
            let pageLook = profilePageLook(look, extent: .header)
            core.photoOpensIntoStandardPage = pageLook == .standard
            let pageIsPlain = profilePageIsPlain(look: pageLook, tabsPinned: false)
            let pageColor = pageIsPlain ? theme.list.plainBackgroundColor : theme.list.blocksBackgroundColor
            // The header's gradient (its texts, the bar's glass), and the page's.
            let gradient: ProfileGradient?
            if case let .colorful(colors) = look {
                gradient = ProfileGradient(colors)
            } else {
                gradient = nil
            }
            let pageGradient: ProfileGradient? = pageLook == look ? gradient : nil
            // Edit mode shows the standard look, as the profile's (the user, 2026-12-04): the bar (its glass, keys and the
            // status bar) and the soft edge under it; the header's colours leave below. The header's titles, which leave at
            // once in the switch, keep the page's look (Settings has no buttons, island or pills to fade out).
            let barGradient: ProfileGradient? = self.isEditing ? nil : gradient

            // The cards' colours, as the profile's (`ProfileScreenComponent`): over a coloured look the gradient under
            // each card on screen, re-sampled per scroll by the core (`cardColorAtScreenY`); else the theme's.
            let cardWidth = max(0.0, bandWidth - ProfileHeaderMetrics.cardHorizontalInset * 2.0)
            let cardColors: ProfileInfoCardView.Colors
            let cardBackground: (CGFloat, CGFloat) -> UIColor
            if let gradient = pageGradient, let style = profileCardStyle(pageLook) {
                cardColors = ProfileInfoCardView.Colors(label: UIColor(style.label), value: UIColor(style.value), extra: UIColor(style.label), accentAction: UIColor(style.actionColor(isDestructive: false)), destructiveAction: UIColor(style.actionColor(isDestructive: true)), icon: UIColor(style.value), separator: UIColor(white: 1.0, alpha: style.separatorAlpha), highlight: UIColor(white: 1.0, alpha: 0.1), linkHighlight: UIColor(white: 1.0, alpha: 0.2))
                let colorCache = core.cardColorCache
                let colorAtScreenY: (CGFloat) -> UIColor = { y in
                    return colorCache.color(style.cardColor(over: gradient.color(atY: y)))
                }
                core.cardColorAtScreenY = colorAtScreenY
                let scroll = core.pageScroller.offset
                cardBackground = { cardMinY, y in
                    return colorAtScreenY(cardMinY - scroll + y)
                }
            } else {
                core.cardColorAtScreenY = nil
                cardColors = ProfileInfoCardView.Colors(label: theme.list.itemSecondaryTextColor, value: theme.list.itemPrimaryTextColor, extra: theme.list.itemSecondaryTextColor, accentAction: theme.list.itemAccentColor, destructiveAction: theme.list.itemDestructiveColor, icon: theme.list.itemAccentColor, separator: theme.list.itemBlocksSeparatorColor, highlight: theme.list.itemHighlightedBackgroundColor, linkHighlight: theme.list.itemAccentColor.withAlphaComponent(0.2))
                let cellColor = theme.list.itemBlocksBackgroundColor
                cardBackground = { _, _ in
                    return cellColor
                }
            }

            // The rows (today's order and sections, `settingsSections`), measured before the header: the stack is the
            // header's one leading card, so the page's content bottom and collapse are the header layout's.
            var stackHeight: CGFloat = 0.0
            if let data = component.data {
                var rowsContext = ProfileBotRowsContext(context: component.context, theme: theme, strings: environment.strings, colors: cardColors, fontSize: component.presentationData.listsFontSize.itemListBaseFontSize, commentColor: pageGradient != nil ? cardColors.label : theme.list.freeTextColor, commentFontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize, botName: "")
                // Hosted list items (the notice, other accounts) take the card's colours over a coloured look.
                rowsContext.isColored = pageGradient != nil
                var contents = self.rowContents
                self.loadBotIcons(data.globalSettings?.bots ?? [], context: component.context)
                let logoutTitle = component.presentationData.strings.Settings_Context_Logout
                let rows = SettingsRowBuilder.build(sections: settingsSections(settingsFacts(data: data, context: component.context)), data: data, context: component.context, presentationData: component.presentationData, rowsContext: rowsContext, botIcons: self.botIcons, openFaq: { [weak self] anchor in
                    self?.controller?.openFaq(anchor: anchor)
                }, accountInteraction: { accountId in
                    // Today's account row's swipe: Log Out, which confirms first.
                    return ProfileMemberRowContent.ItemInteraction(revealOptions: [ItemListPeerItemRevealOption(type: .destructive, title: logoutTitle, action: { [weak self] in
                        self?.controller?.logoutAccount(id: accountId)
                    })])
                }, contents: &contents)
                let usedIds = Set(rows.sections.flatMap { $0.rows.map(\.id) })
                self.rowContents = contents.filter { usedIds.contains($0.key) }
                self.rowActions = rows.actions
                self.accountMenus = rows.accountMenus
                let footerStyle = ProfileSectionStackView.FooterStyle(color: pageGradient != nil ? cardColors.label : theme.list.freeTextColor, fontSize: component.presentationData.listsFontSize.itemListBaseHeaderFontSize, linkHighlightColor: cardColors.linkHighlight)
                stackHeight = self.sectionStackView.measure(sections: rows.sections, width: cardWidth, firstCardGap: 0.0, cardSpacing: ProfileHeaderMetrics.cardSpacing, context: component.context, theme: theme, footerStyle: footerStyle, colors: cardColors, transition: transition)
            }

            var contentHeight = availableSize.height
            var hasHeaderColorLayout = false
            if let snapshot = core.snapshot {
                core.isOverPhoto = profilePhotoIsOver(expand: core.motion.value(.expand))
                let hasPhoto = component.data?.peer?.smallProfileImage != nil
                // The bar's keys in the title's row: QR on the left, Search and Edit on the right (Q §3).
                if let header = core.layOutHeader(ProfilePageHeaderInput(
                    size: availableSize,
                    rowCenterY: rowCenterY,
                    bandInsets: bandInsets,
                    bandMinX: bandMinX,
                    bandWidth: bandWidth,
                    snapshot: snapshot,
                    cardRowHeights: [],
                    leadingCardHeights: stackHeight > 0.0 ? [stackHeight] : [],
                    reservesButtonsBand: false,
                    look: look,
                    gradient: gradient,
                    theme: theme,
                    strings: environment.strings,
                    hasPhoto: hasPhoto,
                    titleRowButtonCount: 2,
                    titleRoomInsets: SettingsBarKeys.titleRoomInsets(strings: environment.strings, iconsInSideColumn: environment.sideColumnNavigationButtonFrame != nil, trailingInset: environment.navigationBarTrailingButtonsInset),
                    deviceMetrics: environment.deviceMetrics,
                    statusBarHeight: environment.statusBarHeight,
                    reachesScreenTop: true,
                    headerPeer: component.data?.peer
                ), transition: transition) {
                    core.collapsedScroll = header.collapsedScroll
                    core.hiddenScroll = header.hiddenScroll
                    // The header's colours over the standard page, down to a blurred edge behind the first card; from the
                    // profile's own colours in either look (once the header has turned standard they only scroll away).
                    let firstCardMinY = header.layout.leadingCardFrames.first?.minY ?? header.layout.contentBottom
                    let headerColorFade = ProfileHeaderColorFade(firstCardMinY: firstCardMinY)
                    // None in edit mode (the profile's rule): the colours leave with its switch
                    // (`animateEditSwitchHeaderColor`), and the look's latch is not read.
                    var ownGradient: ProfileGradient?
                    if case let .colorful(colors) = snapshot.look {
                        ownGradient = ProfileGradient(colors)
                    }
                    // The pattern's icons keep taking their tint from the colours in edit mode too, as it fades out over
                    // them: from white they turned light for its 0.2 s (the user, 2026-12-04).
                    core.headerColorGradient = ownGradient
                    let laidOutGradient = self.isEditing ? nil : ownGradient
                    core.headerColorFade = laidOutGradient != nil ? headerColorFade : nil
                    self.headerColorEdgeMiddleY = laidOutGradient != nil ? headerColorFade.middleY : nil
                    self.updateHeaderColor(gradient: laidOutGradient, fade: headerColorFade, width: availableSize.width, transition: self.isSwitchingLook ? transition : .immediate)
                    hasHeaderColorLayout = true
                    if let stackFrame = header.layout.leadingCardFrames.first, !self.isEditing {
                        self.sectionStackView.isHidden = false
                        transition.setFrame(view: self.sectionStackView, frame: stackFrame)
                        self.sectionStackView.update(background: { cardBackground(stackFrame.minY, $0) }, colors: cardColors, transition: transition)
                    } else {
                        self.sectionStackView.isHidden = true
                    }
                    let contentBottom = header.layout.contentBottom + environment.safeInsets.bottom
                    contentHeight = profileContentHeight(contentBottom: contentBottom, panesMaxY: nil, viewportHeight: availableSize.height, collapsedScroll: header.collapsedScroll, hiddenScroll: header.hiddenScroll)
                    // Edit mode: the avatar at rest, the photo button and the fields at the name's place, the edit cards
                    // after them; the rows hidden.
                    if self.isEditing, let session = self.editSession, let data = component.data {
                        self.isLayingOutEditing = true
                        let editBottom = self.layOutEditing(component: component, data: data, session: session, theme: theme, strings: environment.strings, nameTop: core.headerView.nameRestFrame.minY, bandMinX: bandMinX, cardWidth: cardWidth, cardColors: cardColors, cardBackground: cardBackground, isColored: pageGradient != nil, transition: transition)
                        self.isLayingOutEditing = false
                        contentHeight = max(availableSize.height, editBottom + ProfileHeaderMetrics.contentBottomSpacing + environment.safeInsets.bottom)
                    } else {
                        self.removeEditViews()
                    }
                }
            } else {
                core.headerView.restGeometry = nil
            }

            if !hasHeaderColorLayout {
                core.headerColorGradient = nil
                core.headerColorFade = nil
                self.headerColorEdgeMiddleY = nil
                self.updateHeaderColor(gradient: nil, fade: ProfileHeaderColorFade(firstCardMinY: 0.0), width: availableSize.width, transition: .immediate)
            }

            transition.setBackgroundColor(view: self, color: pageGradient.flatMap { UIColor($0.bottom) } ?? pageColor)
            core.pocketHeight = rowCenterY + ProfileCollapseMetrics.pocketBottomOffset
            // The pocket: the page's colour, untinted while the header keeps its colours (`pocketTintPresence`).
            let pocketRect = CGRect(origin: CGPoint(), size: CGSize(width: availableSize.width, height: core.pocketHeight))
            let keepsHeaderColors = core.headerColorFade != nil && core.headerColorGradient != nil
            self.pocketContent = (keepsHeaderColors ? pageColor : (barGradient.flatMap { UIColor($0.top) } ?? pageColor), pocketRect)
            self.updatePocketTint(transition: transition)
            transition.setFrame(view: core.backdropView, frame: CGRect(origin: CGPoint(), size: availableSize))
            core.backdropView.update(size: availableSize, look: pageLook, pageColor: pageColor, transition: self.isSwitchingLook ? transition : .immediate)
            core.applyLookGlass(gradient: barGradient)
            // The bottom edge over the tab bar (today's): the tab bar's band, in the page's bottom colour; none while
            // editing (the tab bar is hidden).
            let bottomEdgeHeight = self.controller?.currentlyAppliedLayout?.intrinsicInsets.bottom ?? 0.0
            let bottomEdgeFrame = CGRect(x: 0.0, y: availableSize.height - bottomEdgeHeight, width: availableSize.width, height: bottomEdgeHeight)
            transition.setFrame(view: self.bottomEdgeEffectView, frame: bottomEdgeFrame)
            self.bottomEdgeEffectView.update(content: pageGradient.flatMap { UIColor($0.bottom) } ?? pageColor, rect: bottomEdgeFrame, edge: .bottom, edgeSize: bottomEdgeFrame.height, transition: transition)
            self.bottomEdgeEffectView.isHidden = self.isEditing || bottomEdgeHeight <= 0.0
            if self.isSwitchingLook && !transition.animation.isImmediate {
                self.controller?.fadeAppearance(to: self.barGlass, duration: SettingsScreenComponent.View.lookSwitchDuration, readaptsGlass: true)
            } else if self.isSwitchingEditMode && self.window != nil {
                self.controller?.fadeAppearance(to: self.barGlass, duration: ProfilePageCore.editSwitchDuration, readaptsGlass: true)
            } else {
                self.controller?.updateAppearance(glass: self.barGlass, animated: false, duration: 0.0)
            }
            self.updateStatusBarStyle()
            core.setContentSize(CGSize(width: availableSize.width, height: contentHeight))
            // Edit mode: the page scrolls clear of the keyboard (its whole height: the page reserves no bottom inset).
            let keyboardInset = self.isEditing ? environment.inputHeight : 0.0
            if self.isEditing {
                let maxOffset = max(0.0, contentHeight + keyboardInset - availableSize.height)
                if core.pageScroller.offset > maxOffset {
                    core.setEditOffset(maxOffset, transition: transition)
                }
            }
            if core.pageScroller.bottomInset != keyboardInset {
                core.isUpdating = true
                core.pageScroller.bottomInset = keyboardInset
                core.isUpdating = false
            }
            core.pageScroller.accessibilityVisibleInsets = UIEdgeInsets(top: environment.navigationHeight, left: 0.0, bottom: max(keyboardInset, environment.safeInsets.bottom), right: 0.0)
            self.navigationHeight = environment.navigationHeight
            if self.isEditing {
                self.keepFocusedEditFieldVisible(force: false, navigationHeight: environment.navigationHeight, transition: transition)
            }
            self.controller?.barKeys?.update(isEditing: self.isEditing, presentationData: component.presentationData, buttonColor: nil, animated: true)
            core.pageMotion.apply(afterLayout: true)
            if let search = self.controller?.search, let layout = self.controller?.currentlyAppliedLayout {
                self.updateSearch(search: search, layout: layout, navigationHeight: environment.navigationHeight, presentationData: component.presentationData, transition: transition)
            }
            return availableSize
        }

        /// The search's hosts and the search's own layout (as the profile's `updateSearch`): the field where the bar's row
        /// is, the results over the whole page with today's edge effect under the field.
        private func updateSearch(search: SettingsSearch, layout: ContainerViewLayout, navigationHeight: CGFloat, presentationData: PresentationData, transition: ComponentTransition) {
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
                self?.state?.updated(transition: ComponentTransition(transition))
            }
            let barHeight = profileBarHeight(presentedInGlassModal: false)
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
            // Search owns the screen while it is open: only its hosts take touches.
            if let search = self.controller?.search, search.isActive {
                if let result = self.searchBarHost.view.hitTest(self.convert(point, to: self.searchBarHost.view), with: event) {
                    return result
                }
                return self.searchContentHost.view.hitTest(self.convert(point, to: self.searchContentHost.view), with: event)
            }
            return super.hitTest(point, with: event)
        }

        /// Light over the coloured look and over the expanded photo, dark otherwise and while searching (profile v2's
        /// `profileStatusBarIsLight`; Settings has no tabs under the bar), where the page spans the status bar. Every
        /// layout pass applies it: the look, the photo's expansion, the search and a fold each lay the page out again.
        private func updateStatusBarStyle() {
            guard let controller = self.controller else {
                return
            }
            let isSearching = controller.search?.isActive ?? false
            // In a regular-width split (iPad, iPhone Duo unfolded in landscape) the page is the master column, under only
            // part of the status bar, and the split decides its style: it stays dark there, as today's.
            let isInSplit = (controller.navigationController as? NavigationController)?.validLayout?.metrics.widthClass == .regular
            // Over the open photo's light top the status bar is dark whatever the theme (as the profile's).
            let isUnderLightPhoto = self.core.isOverPhoto && self.core.photoView.currentPageTopLightness().underStatusBar
            controller.updateStatusBar(isLight: !isInSplit && profileStatusBarIsLight(hasGradient: self.core.hasGradient, isSearching: isSearching, panesMinY: nil, statusBlocks: [], isOverPhoto: self.core.isOverPhoto && !isUnderLightPhoto), isOverLightPhoto: !isInSplit && !isSearching && isUnderLightPhoto)
        }

        /// The bar's glass: over the photo, dark keys on lightened glass where its top is light and white ones otherwise;
        /// else the look's (as the profile's `barGlass`).
        private var barGlass: PeerInfoNavigationGlass {
            guard self.core.isOverPhoto else {
                return self.core.ownGlass
            }
            return self.core.photoView.currentPageTopLightness().underKeys ? .lightTinted(UIColor(white: 1.0, alpha: 0.3)) : .tinted(UIColor(white: 0.0, alpha: 0.1))
        }

        static let lookSwitchDuration: Double = 0.3

        /// The look switch (0.3 s when `animated`): a layout whose colours animate as properties, the bar's glass fading.
        private func runLookSwitch(animated: Bool) {
            self.isSwitchingLook = true
            self.state?.updated(transition: animated ? ComponentTransition(animation: .curve(duration: SettingsScreenComponent.View.lookSwitchDuration, curve: .easeInOut)) : .immediate)
            self.isSwitchingLook = false
        }

        /// The header's colours over the standard page (`ProfileHeaderColorView`, the core's, as the profile's
        /// `updateHeaderColor`): laid out for `gradient` (nil: not shown), placed at rest with the photo's content shift as
        /// it is now; the core's pass moves it with the shift and fades it with the collapse.
        private func updateHeaderColor(gradient: ProfileGradient?, fade: ProfileHeaderColorFade, width: CGFloat, transition: ComponentTransition) {
            let core = self.core
            guard let gradient else {
                core.isHeaderColorShown = false
                core.headerColorView?.alpha = 0.0
                core.applyHeaderColorPresence(transition: .immediate)
                return
            }
            let view: ProfileHeaderColorView
            if let current = core.headerColorView {
                view = current
            } else {
                view = ProfileHeaderColorView()
                // At the bottom of the page's content: under the photo, the gifts' containers, the cards and the header.
                core.pageScroller.contentView.insertSubview(view, at: 0)
                core.headerColorView = view
            }
            core.isHeaderColorShown = true
            view.alpha = 1.0
            view.update(gradient: gradient, fade: fade, width: width)
            // Gone with the photo open, in the switch that turns the header to the look over it.
            let fadeAlpha: CGFloat = core.isPhotoExpanded ? 0.0 : 1.0
            if view.fadeView.alpha != fadeAlpha {
                transition.setAlpha(view: view.fadeView, alpha: fadeAlpha)
            }
            view.frame = view.restFrame.offsetBy(dx: 0.0, dy: -core.pageContentView.bounds.minY)
            // A new colour view takes the colours' state; a running switch's fade is left to run.
            core.applyHeaderColorPresence(transition: .immediate)
        }

        /// The pocket's colour at 85 %, absent while the header keeps its colours (`pocketTintPresence`).
        private func updatePocketTint(transition: ComponentTransition) {
            guard let pocketContent = self.pocketContent else {
                return
            }
            self.core.pocketView.update(content: pocketContent.color, blur: true, alpha: 0.85 * self.core.pocketTintPresence, rect: pocketContent.rect, edge: .top, edgeSize: 72.0, transition: transition)
        }

        /// Once less than half of the header's colours is left as it collapses (`profileHeaderColorPresence`), the header
        /// switches to the standard look, and back as it comes down again (`ProfileHeaderColorLatch`), as the profile's
        /// `updateHeaderColorLook`. Not in edit mode (the header rests).
        private func updateHeaderColorLook() {
            let hasLeft: Bool
            if self.headerColorEdgeMiddleY != nil, !self.isEditing {
                var latch = self.headerColorLatch
                // Where the content is on screen: during a flight the model offset holds the flight's start until it ends.
                hasLeft = latch.update(presence: self.core.headerColorPresence(offset: self.core.pageScroller.presentedOffset))
                self.headerColorLatch = latch
            } else {
                hasLeft = false
                self.headerColorLatch.reset()
            }
            guard hasLeft != self.appliedHeaderColorHasLeft else {
                return
            }
            self.appliedHeaderColorHasLeft = hasLeft
            let animated = self.window != nil
            // The colours at once, with the switch's fade (the profile's `updateHeaderColorLook`).
            self.core.headerColorHasLeft = hasLeft
            let colorTransition: ComponentTransition = animated ? ComponentTransition(animation: .curve(duration: SettingsScreenComponent.View.lookSwitchDuration, curve: .easeInOut)) : .immediate
            self.core.applyHeaderColorPresence(transition: colorTransition)
            self.updatePocketTint(transition: colorTransition)
            // The look on the next main-queue turn: this runs inside the page's scroll.
            Queue.mainQueue().justDispatch { [weak self] in
                guard let self, self.appliedHeaderColorHasLeft == hasLeft else {
                    return
                }
                self.shownHeaderColorHasLeft = hasLeft
                self.runLookSwitch(animated: animated)
            }
        }

        // MARK: - The page core's host (no tabs, no buttons, no chat-title expansion)

        var pageCoreIsLent: Bool {
            return false
        }

        var pageCoreIsEditing: Bool {
            return self.isEditing
        }

        var pageCoreIsSearching: Bool {
            return self.controller?.search?.isActive ?? false
        }

        var pageCoreIsSelecting: Bool {
            return false
        }

        func pageCorePinnedFraction(offset: CGFloat) -> CGFloat {
            return self.core.headerView.panePinnedFraction
        }

        func pageCoreGlassViews() -> [UIView] {
            return []
        }

        func pageCoreCards() -> [ProfilePageCard] {
            return [self.sectionStackView]
        }

        func pageCoreContentShiftViews() -> [UIView] {
            return self.core.pageContentView.subviews.filter { !$0.isHidden && $0 !== self.core.pocketView }
        }

        func pageCoreOverPhotoChanged() {
            self.controller?.updateAppearance(glass: self.barGlass, animated: true, duration: 0.2)
            self.state?.updated(transition: .easeInOut(duration: 0.2))
        }

        func pageCoreFlightFrame() {
            self.updateHeaderColorLook()
        }

        func pageCoreMotionLanded(arrivalVelocity: CGFloat?) {
        }

        var pageCoreSearchIsActive: Bool {
            return self.controller?.search?.isActive ?? false
        }

        func pageCorePinnedOffset() -> CGFloat? {
            return nil
        }

        var pageCoreChainSharesDrag: Bool {
            return false
        }

        func pageCoreWillBeginDragging() {
        }

        func pageCoreReleaseDecided(handsOffAtMotionEnd: Bool) {
        }

        func pageCoreHoldsScroll() -> Bool {
            return false
        }

        func pageCoreWillApplyScroll() {
            self.updateHeaderColorLook()
        }

        /// The photo started to open or close: the header turns to the look over it in one switch with the colours' fade.
        func pageCorePhotoNeedsUpdate(animated: Bool) {
            if animated {
                self.runLookSwitch(animated: true)
            } else {
                self.state?.updated(transition: .immediate)
            }
        }

        func pageCoreNeedsUpdate(transition: ComponentTransition) {
            self.state?.updated(transition: transition)
        }

        var pageCoreBoundsSize: CGSize {
            return self.bounds.size
        }

        var pageCoreEditSetsOwnPhoto: Bool {
            // The account's own photo (today's `canEditPeerInfo` for the account).
            return self.isEditing
        }

        var pageCoreIslandAnchorView: UIView? {
            return nil
        }

        func pageCoreUpdateIslandSource(look: ProfileLook, colors: [UIColor], locations: [CGFloat]) {
        }

        func pageCoreShouldRelayOutNow() -> Bool {
            return !self.isInUpdate
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
