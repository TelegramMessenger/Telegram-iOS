import Foundation
import UIKit
import Display
import TelegramPresentationData
import ContextUI
import PeerInfoPaneNode
import ProfileModel

/// The bar's keys for the open tab (report K §3): today's sets (`peerInfoNavigationButtonSets`) from the v2 flags, shown
/// once the tabs pin under the bar (`PeerInfoPaneSetLatch`), as today's `PeerInfoNavigationItems` with a copy of the
/// slot button. With tabs, run only after the tabs' container has laid out, so the keys are the current tab's
/// (`072170f1fc`); without tabs, from the page's layout.
final class ProfileBarKeys {
    private weak var controller: ProfileScreen?
    private weak var router: ProfileActionRouter?
    private let iconButton = ProfileNavigationIconButton()
    private lazy var items = PeerInfoNavigationItems(slotNode: self.iconButton)

    /// The slot is the row's rightmost key: a search's glass close comes in at its place (master's `9cc0ae3df1`).
    var slotIsRightmost: Bool {
        return self.items.appliedSlotIsRightmost
    }

    /// The slot's icon gives way to the search's close and comes back after it (`setIconHiddenBySearch`).
    func setSlotIconHiddenBySearch(_ hidden: Bool) {
        self.iconButton.setIconHiddenBySearch(hidden, animated: true)
    }
    /// The collapsed title's room beside one set of the bar's keys, measured as Settings measures its own
    /// (`SettingsBarKeys.titleRoomInsets`): the back key on the left, the set's right keys each at its width, the text
    /// Edit key's from its title (wider than an icon key). Counted as icon keys, the title ran under a channel's Post
    /// Story beside Edit (the user, 2026-12-04). On iPhone Duo the bar's column takes the icon keys (the checkmarks and
    /// Edit stay in the row, `peerInfoNavigationButtonIsIcon`); `trailingInset` keeps the right keys clear of a status
    /// island beside the bar.
    static func titleRoomInsets(rightKeys: [PeerInfoHeaderNavigationButtonKey], strings: PresentationStrings, iconsInSideColumn: Bool, trailingInset: CGFloat) -> ProfileTitleRoomInsets {
        let editText = NSAttributedString(string: strings.Common_Edit, font: Font.medium(17.0), textColor: .black)
        let editTextWidth = ceil(editText.boundingRect(with: CGSize(width: 1000.0, height: 100.0), options: .usesLineFragmentOrigin, context: nil).width)
        let barKeys = rightKeys.map { key -> ProfileBarKey in
            if peerInfoNavigationButtonIsIcon(key) {
                return .icon
            }
            // The checkmarks are glyph keys of an icon key's width that stay in the row.
            return .text(textWidth: key == .edit ? editTextWidth : 0.0)
        }
        let left = profileBarKeysExtent(widths: profileBarRowKeyWidths([.icon], iconsInSideColumn: iconsInSideColumn))
        let right = profileBarKeysExtent(widths: profileBarRowKeyWidths(barKeys, iconsInSideColumn: iconsInSideColumn), trailingInset: trailingInset)
        return profileTitleRoomInsets(leftKeysExtent: left, rightKeysExtent: right)
    }

    /// The bar shows the open tab's set, the tabs pinned under it (`PeerInfoPaneSetLatch`); else the page's.
    var showsPaneSet: Bool {
        return self.latch.isExpanded
    }

    private var latch = PeerInfoPaneSetLatch()
    /// The bot's profile page (the bot-profile widget design, §6.2): the bar shows only ⋯, whatever the hidden page's
    /// tabs would show, and ⋯ opens the page's menu (`onWidgetPageMore`).
    private(set) var isWidgetPage = false
    var onWidgetPageMore: ((UIView, ContextGesture?) -> Void)?

    func setWidgetPage(_ isWidgetPage: Bool) {
        guard self.isWidgetPage != isWidgetPage, let controller = self.controller else {
            return
        }
        self.isWidgetPage = isWidgetPage
        if isWidgetPage {
            self.applyWidgetPageSet(controller: controller)
        } else {
            // The page's own layout applies its set again on its next pass.
            self.latch = PeerInfoPaneSetLatch()
            self.items.apply(PeerInfoNavigationButtonSet(left: [], right: []), resources: self.resources(presentationData: controller.actionEnvironment.presentationData), to: controller.navigationItem, animated: false)
        }
    }

    private func applyWidgetPageSet(controller: ProfileScreen) {
        let presentationData = controller.actionEnvironment.presentationData
        let set = PeerInfoNavigationButtonSet(left: [], right: [.more])
        // As `update`: the slot takes its key and colour before the set shows it.
        if let slotKey = set.slotKey {
            self.iconButton.update(key: slotKey, strings: presentationData.strings)
            self.updateIconColor(controller.navigationButtonColor ?? presentationData.theme.rootController.navigationBar.buttonColor)
        }
        self.items.apply(set, resources: self.resources(presentationData: presentationData), to: controller.navigationItem, animated: false)
        self.didApply = true
    }
    private var didApply = false
    private var iconColor: UIColor?
    private var cachedResources: (theme: PresentationTheme, strings: PresentationStrings, resources: PeerInfoNavigationItemResources)?

    init(controller: ProfileScreen, router: ProfileActionRouter) {
        self.controller = controller
        self.router = router

        self.items.performAction = { [weak self] key in
            self?.perform(key, sourceView: nil, gesture: nil)
        }
        self.iconButton.action = { [weak self] source, gesture in
            guard let self, let key = self.items.appliedSlotKey else {
                return
            }
            self.perform(key, sourceView: source.view, gesture: gesture)
        }
    }

    /// Applies the set for the open tab. `pinnedFraction` runs 0 → 1 over the 32 pt band before the tabs pin; `animated`
    /// is false until the screen has appeared, so the first sets apply as they are. `canEdit`: Edit at rest; `isEditing`:
    /// X and the checkmark (slice 3a). `isReordering`: Done; `canEditBotPreviews`: the previews tab's More (slice 4b);
    /// `canPostStories`: Post Story (slice 5b); `isOwnStories`: the account's own stories tab's More (7b review).
    func update(paneKey: PeerInfoPaneKey?, isSelecting: Bool, isReordering: Bool, hasSavedMessageTags: Bool, canEdit: Bool, isEditing: Bool, canEditBotPreviews: Bool, canPostStories: Bool, isOwnStories: Bool = false, pinnedFraction: CGFloat, buttonColor: UIColor?, animated: Bool) {
        guard let controller = self.controller, !self.isWidgetPage else {
            return
        }
        let showsPaneSet = self.latch.update(fraction: pinnedFraction)
        let sets = peerInfoNavigationButtonSets(profileNavigationFlags(paneKey: paneKey, isSelecting: isSelecting, hasSavedMessageTags: hasSavedMessageTags, canEdit: canEdit, isEditing: isEditing, isReordering: isReordering, canEditBotPreviews: canEditBotPreviews, canPostStories: canPostStories, isOwnStories: isOwnStories))
        let presentationData = controller.actionEnvironment.presentationData
        let set = showsPaneSet ? sets.expanded : sets.normal
        // The slot takes its key and the bar's colour before the set is shown: one coming back (a posts tab, which has
        // none, to a chat tab's Search) kept the colour it left with (`updateButtonColor` leaves a hidden slot alone), and
        // showed it for its first frames before this pass's colour (the user, 2026-11-17).
        if let slotKey = set.slotKey {
            self.iconButton.update(key: slotKey, strings: presentationData.strings)
            if let buttonColor {
                self.updateIconColor(buttonColor)
            }
        }
        self.items.apply(set, resources: self.resources(presentationData: presentationData), to: controller.navigationItem, animated: self.didApply && animated)
        self.didApply = true
    }

    /// The bar's glyph colour changed (the page's glass): the slot follows while it is shown. A slot leaving with the
    /// glass's change keeps its colour, as the bar's own leaving items do.
    func updateButtonColor(_ color: UIColor, transition: ContainedViewLayoutTransition = .immediate) {
        if self.items.appliedSlotKey != nil {
            self.updateIconColor(color, transition: transition)
        }
    }

    private func updateIconColor(_ color: UIColor, transition: ContainedViewLayoutTransition = .immediate) {
        if self.iconColor != color {
            self.iconColor = color
            self.iconButton.updateContentsColor(color, transition: transition)
        }
    }

    /// A key's view, for a tooltip or a menu's source.
    func view(for key: PeerInfoHeaderNavigationButtonKey) -> UIView? {
        if peerInfoNavigationKeyUsesSlot(key) {
            return self.items.appliedSlotKey == key ? self.iconButton.view : nil
        }
        guard let item = self.items.existingItem(for: key) else {
            return nil
        }
        return self.controller?.navigationBar?.rightButtonView(for: item)
    }

    private func perform(_ key: PeerInfoHeaderNavigationButtonKey, sourceView: UIView?, gesture: ContextGesture?) {
        guard let router = self.router else {
            return
        }
        let source: ProfileActionSource = sourceView.flatMap { .barKey($0, gesture) } ?? .none
        switch key {
        case .selectionDone:
            router.perform(.selectionDone)
        case .edit:
            router.perform(.editProfile)
        case .cancel:
            router.perform(.cancelEditing)
        case .done:
            router.perform(.saveEditing)
        case .search, .searchWithTags, .standaloneSearch:
            // `.standaloneSearch`: Saved Messages' Chats tab without tags (slice 7a).
            router.perform(.activateSearch, source: source)
        case .more:
            // Today's `guard let source`: the menu needs the slot to grow out of.
            if let sourceView, self.isWidgetPage {
                self.onWidgetPageMore?(sourceView, gesture)
            } else if sourceView != nil {
                router.perform(.openMediaMoreMenu, source: source)
            }
        case .sort:
            if sourceView != nil {
                router.perform(.openGiftsSortMenu, source: source)
            }
        case .postStory:
            router.perform(.postStory, source: source)
        default:
            break
        }
    }

    /// Today's `navigationItemResources`, for the keys a user's profile shows.
    private func resources(presentationData: PresentationData) -> PeerInfoNavigationItemResources {
        let theme = presentationData.theme
        let strings = presentationData.strings
        if let cached = self.cachedResources, cached.theme === theme, cached.strings === strings {
            return cached.resources
        }
        let resources = PeerInfoNavigationItemResources(
            edit: strings.Common_Edit,
            cancel: strings.Common_Cancel,
            done: strings.Common_Done,
            qrCodeImage: PresentationResourcesRootController.navigationQrCodeIcon(theme),
            qrCodeLabel: strings.PeerInfo_QRCode_Title,
            postStoryImage: PresentationResourcesRootController.navigationPostStoryIcon(theme),
            postStoryLabel: strings.Story_Privacy_PostStory,
            standaloneSearchImage: PresentationResourcesRootController.navigationCompactSearchWhiteIcon(theme),
            searchWithTagsImage: PresentationResourcesRootController.navigationCompactTagsSearchWhiteIcon(theme),
            searchLabel: strings.Common_Search,
            moreLabel: strings.Common_More
        )
        self.cachedResources = (theme, strings, resources)
        return resources
    }
}
