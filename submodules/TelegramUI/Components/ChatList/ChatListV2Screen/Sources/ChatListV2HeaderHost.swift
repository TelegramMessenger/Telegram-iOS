import Foundation
import UIKit
import Display
import ComponentFlow
import SideColumnLayout
import ChatListUI
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ViewControllerComponent
import ChatListHeaderComponent
import ChatListTitleView
import NavigationBarComponent
import ChatListV2Model
import ChatListV2ListHost
import MotionBake
import HeaderPanelContainerComponent
import HorizontalTabsComponent
import SearchUI

/// The screen's header (design section 9): the reused `ChatListNavigationBar` with the root's content, driven from the
/// list's reference offset (`applyScroll`, as `ChatListControllerNode.updateNavigationScrolling` drives it).
final class ChatListV2HeaderHost {
    let view = ComponentView<Empty>()

    private let context: AccountContext
    private weak var model: ChatListV2HeaderModel?
    private let previousItemPresent: () -> Bool
    private let backPressed: () -> Void
    /// Story subscriptions as the strip shows them; always a value on the root (the strip draws the title).
    var storySubscriptions: EngineStorySubscriptions?
    /// The stories pull: negative offsets open the strip (`chatListV2AllowsAvatarsExpansion`).
    var allowsAvatarsExpansion = false
    /// The inline forum's header (secondary content) and how far it has slid in.
    weak var secondaryModel: ChatListV2HeaderModel?
    var secondaryTransition: CGFloat = 0.0
    /// The inline forum's back button.
    var onSecondaryBack: (() -> Void)?
    /// Stories being uploaded (the strip's rings).
    var uploadProgress: [EnginePeer.Id: Float] = [:]
    /// Search is on: the header shows its search state.
    var activeSearch: ChatListNavigationBar.ActiveSearch?
    /// A support account's narrow list: the header is above the screen until the list is pulled open, and the rows start
    /// under the status bar (CLCN:2135-2152).
    var supportNarrowList: ChatListV2SupportNarrowList?
    /// The title's emoji status was tapped.
    var onOpenStatusSetup: ((UIView) -> Void)?
    /// The search field was tapped.
    var onActivateSearch: ((NavigationBarSearchContentNode) -> Void)?

    private(set) var height: CGFloat = 0.0
    /// The header recorded onto the list's flights; made with the header's view.
    private(set) var bake: MotionBake?

    init(context: AccountContext, model: ChatListV2HeaderModel?, previousItemPresent: @escaping () -> Bool, backPressed: @escaping () -> Void) {
        self.context = context
        self.model = model
        self.previousItemPresent = previousItemPresent
        self.backPressed = backPressed
    }

    var headerView: ChatListNavigationBar.View? {
        return self.view.view as? ChatListNavigationBar.View
    }

    /// The folder tabs (`HorizontalTabsComponent` inside the header's panels).
    var tabsView: HorizontalTabsComponent.View? {
        guard let headerView = self.headerView, let panelsView = headerView.headerPanels as? HeaderPanelContainerComponent.View else {
            return nil
        }
        return panelsView.tabs as? HorizontalTabsComponent.View
    }

    var storiesUnlocked: Bool {
        return self.headerView?.storiesUnlocked ?? false
    }

    /// Lays the header out at the top of `size` and returns its height: the list's resting top inset (the field
    /// unfolded), as `ChatListControllerNode.updateNavigationBar` returns it.
    /// The strip may take the server's order again (`ChatListV2Screen.allowAutomaticOrder`).
    var onAllowAutomaticOrder: (() -> Void)?
    /// iPhone Duo: the strip beside the status island the header's back and icon buttons go into (CLCN:1820-1826).
    var sideColumn: SideColumnRegion?
    var onOpenSideColumnOverflow: ((UIView, [NavigationBarComponent.OverflowItem]) -> Void)?

    private struct HeaderPassInputs: Equatable {
        let component: AnyComponent<Empty>
        let size: CGSize
        let allowsAvatarsExpansion: Bool
    }

    private var passInputs = ChatListV2PassInputs<HeaderPassInputs>()
    /// Whether the last `update` changed what the header's pass draws: a running recording is made again only then
    /// (`ChatListV2PassInputs`).
    private(set) var updateChangedPass = true

    func update(environment: ViewControllerComponentContainer.Environment, size: CGSize, headerPanels: AnyComponent<Empty>?, searchAccessory: AnyComponent<Empty>? = nil, transition: ComponentTransition) -> CGFloat {
        let theme = environment.theme
        let strings = environment.strings

        // As `ChatListControllerImpl.updateHeaderContent`, from the header model (`ChatListV2HeaderModel`).
        let title: String
        if case .chatList(.archive) = self.model?.location {
            title = strings.ChatList_ArchivedChatsTitle
        } else {
            title = strings.DialogList_Title
        }
        let content = ChatListHeaderComponent.Content(
            title: title,
            titleComponent: self.model?.chatTitleComponent.flatMap { AnyComponent<Empty>($0) },
            // A forum titles itself with its title component (the model's `chatListTitle` is nil there).
            chatListTitle: self.model?.chatTitleComponent != nil ? nil : (self.model?.chatListTitle ?? NetworkStatusTitle(text: title, activity: false, hasProxy: false, connectsViaProxy: false, isPasscodeSet: false, isManuallyLocked: false, peerStatus: nil)),
            leftButton: self.model?.leftButton,
            rightButtons: self.model?.rightButtons ?? [],
            backPressed: self.previousItemPresent() ? { [weak self] in
                self?.backPressed()
            } : nil,
            // iPhone Duo: the buttons that do not fit the side column go into its overflow menu (CLC:2774).
            overflowInfo: chatListHeaderOverflowInfo(strings: strings)
        )

        // `ChatListControllerNode.updateNavigationBar`: a forum's and a sub-chat list's header has no stories (they would
        // take its title); the chat lists always pass a value, since the strip draws their title.
        let storySubscriptions: EngineStorySubscriptions?
        switch self.model?.location {
        case .forum, .savedMessagesChats:
            storySubscriptions = nil
        default:
            storySubscriptions = self.storySubscriptions ?? EngineStorySubscriptions(accountItem: nil, items: [], hasMoreToken: nil)
        }
        let headerComponent = AnyComponent(ChatListNavigationBar(
                context: self.context,
                theme: theme,
                strings: strings,
                statusBarHeight: environment.statusBarHeight,
                leftInset: environment.safeInsets.left,
                rightInset: environment.safeInsets.right,
                trailingButtonsInset: environment.navigationBarTrailingButtonsInset,
                search: ChatListNavigationBar.Search(isEnabled: true),
                activeSearch: self.activeSearch,
                primaryContent: content,
                secondaryContent: self.secondaryModel.flatMap { model in
                    return ChatListHeaderComponent.Content(
                        title: title,
                        titleComponent: model.chatTitleComponent.flatMap { AnyComponent<Empty>($0) },
                        chatListTitle: model.chatTitleComponent != nil ? nil : model.chatListTitle,
                        leftButton: model.leftButton,
                        rightButtons: model.rightButtons,
                        backPressed: { [weak self] in
                            self?.onSecondaryBack?()
                        },
                        overflowInfo: chatListHeaderOverflowInfo(strings: strings)
                    )
                },
                secondaryTransition: self.secondaryTransition,
                storySubscriptions: storySubscriptions,
                storiesIncludeHidden: self.model?.location == .chatList(groupId: .archive),
                uploadProgress: self.uploadProgress,
                headerPanels: headerPanels,
                tabsNode: nil,
                tabsNodeIsSearch: false,
                accessoryPanelContainer: nil,
                accessoryPanelContainerHeight: 0.0,
                searchAccessory: searchAccessory,
                searchAccessoryHeight: searchAccessory == nil ? 0.0 : ChatListTopicIconTagsComponent.slotHeight,
                // The chat side list's header fades into the list's own background, whatever row is first (a pinned
                // row's tint would colour the header) (CLCN:1851-1853).
                edgeEffectColor: self.model?.screen?.isSideList == true ? theme.chatList.backgroundColor : nil,
                activateSearch: { [weak self] searchContentNode in
                    self?.onActivateSearch?(searchContentNode)
                },
                openStatusSetup: { [weak self] sourceView in
                    self?.onOpenStatusSetup?(sourceView)
                },
                allowAutomaticOrder: { [weak self] in
                    self?.onAllowAutomaticOrder?()
                },
                sideColumn: self.sideColumn,
                openSideColumnOverflow: { [weak self] sourceView, items in
                    self?.onOpenSideColumnOverflow?(sourceView, items)
                }
            ))
        // What the pass draws: the bar's component (closures aside, its `==` compares everything it lays out), its size
        // and the stories' expansion, which the pass reads beside them.
        self.updateChangedPass = self.passInputs.update(HeaderPassInputs(component: headerComponent, size: size, allowsAvatarsExpansion: self.currentAllowsAvatarsExpansion))
        let headerSize = self.view.update(
            transition: transition,
            component: headerComponent,
            environment: {},
            containerSize: size
        )
        if let headerView = self.view.view as? ChatListNavigationBar.View {
            let headerMinY: CGFloat = self.supportNarrowList?.isRevealed == false ? -headerSize.height : 0.0
            transition.setFrame(view: headerView, frame: CGRect(origin: CGPoint(x: 0.0, y: headerMinY), size: headerSize))
            if self.bake == nil {
                self.bake = MotionBake(
                    roots: { [weak headerView] in headerView.flatMap { [$0.layer] } ?? [] },
                    // The bar's soft bottom edge fades through a mask (`EdgeEffectView`'s content mask) that the pass
                    // resizes as the search field folds. Unrecorded, it stayed laid out for where the flight ends, so a
                    // flight to the top showed the tint at full strength under the folded tabs, ending in a hard line.
                    captures: [.masks],
                    inputKey: { offset in
                        return chatListV2HeaderInput(.known(offset))
                    },
                    kinks: { [weak self] in
                        guard let self else {
                            return []
                        }
                        return ChatListV2HeaderMetrics.kinks(allowsAvatarsExpansion: self.currentAllowsAvatarsExpansion)
                    },
                    excludedSubtrees: { [weak self] in
                        // Without the stories expansion the title row's component is the same at every offset, so
                        // nothing inside it moves: only its own frame is recorded.
                        guard let self, !self.currentAllowsAvatarsExpansion, let headerContentView = self.headerView?.headerContent.view else {
                            return []
                        }
                        return [headerContentView.layer]
                    },
                    pass: { [weak self] offset, mode in
                        return self?.bakePass(offset: offset, mode: mode) ?? false
                    }
                )
            }
        }
        self.height = self.supportNarrowList != nil ? environment.fullStatusBarHeight : headerSize.height
        return self.height
    }

    private var currentAllowsAvatarsExpansion: Bool {
        return chatListV2AllowsAvatarsExpansion(startedAtTop: self.allowsAvatarsExpansion, storiesUnlocked: self.headerView?.storiesUnlocked ?? false)
    }

    /// The header's pass for the bake. Every apply after a recording, and every recorded vertex, forces the pass: the
    /// header's equal-offset early return would otherwise leave layers where a recording parked them.
    private func bakePass(offset: CGFloat, mode: MotionBake.PassMode) -> Bool {
        guard let headerView = self.headerView else {
            return false
        }
        let input = chatListV2HeaderInput(.known(offset))
        let allowsAvatarsExpansion = self.currentAllowsAvatarsExpansion
        switch mode {
        case .record:
            guard headerView.appliesScroll else {
                return false
            }
            headerView.isRecordingScroll = true
            headerView.applyScroll(offset: input, allowAvatarsExpansion: allowsAvatarsExpansion, forceUpdate: true, transition: .immediate)
            headerView.isRecordingScroll = false
        case .apply:
            headerView.applyScroll(offset: input, allowAvatarsExpansion: allowsAvatarsExpansion, forceUpdate: true, transition: .immediate)
        case .events:
            headerView.applyScrollEvents(offset: input, allowAvatarsExpansion: allowsAvatarsExpansion)
        }
        return true
    }

    /// Applies the list's offset (`.none`/`.unknown` read as fully scrolled).
    func apply(offset: ChatListV2ScrollOffset, transition: ComponentTransition, forceUpdate: Bool = false) {
        guard let headerView = self.headerView else {
            return
        }
        let allowsAvatarsExpansion = chatListV2AllowsAvatarsExpansion(startedAtTop: self.allowsAvatarsExpansion, storiesUnlocked: headerView.storiesUnlocked)
        headerView.applyScroll(offset: chatListV2HeaderInput(offset), allowAvatarsExpansion: allowsAvatarsExpansion, forceUpdate: forceUpdate, transition: transition)
    }
}
