import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import ContextUI
import PhotoResources
import TelegramUIPreferences
import ItemListPeerItem
import ItemListPeerActionItem
import MergeLists
import ItemListUI
import PeerInfoVisualMediaPaneNode
import PeerInfoPaneNode
import ContactsPeerItem
import PeerInfoData
import CoreList
import CoreListComponentHost
import ListViewItemCoreListHost

public enum PeerMembersListAction {
    case open
    case editRank
    case promote
    case restrict
    case remove
    case openStories(sourceView: UIView)
    case openContextMenu(sourceNode: ASDisplayNode, gesture: ContextGesture?)
}

/// What a tap on a member's row does (nil: the row is not selectable): the account's own row edits its rank where it may
/// and does nothing otherwise; any other member's opens.
private func peerMembersRowAction(accountPeerId: EnginePeer.Id, enclosingPeer: EnginePeer, member: PeerInfoMember) -> PeerMembersListAction? {
    if member.peer.id == accountPeerId {
        let actions = availableActionsForMemberOfPeer(accountPeerId: accountPeerId, peer: enclosingPeer, member: member)
        return actions.contains(.editRank) ? .editRank : nil
    }
    return .open
}

private enum PeerMembersListEntryStableId: Hashable {
    case addMember
    case peer(EnginePeer.Id)
}

private enum PeerMembersListEntry: Comparable, Identifiable {
    case addMember(PresentationTheme, String)
    case member(theme: PresentationTheme, index: Int, member: PeerInfoMember)

    var stableId: PeerMembersListEntryStableId {
        switch self {
            case .addMember:
                return .addMember
            case let .member(_, _, member):
                return .peer(member.id)
        }
    }

    static func ==(lhs: PeerMembersListEntry, rhs: PeerMembersListEntry) -> Bool {
        switch lhs {
            case let .addMember(lhsTheme, lhsText):
                if case let .addMember(rhsTheme, rhsText) = rhs, lhsTheme === rhsTheme, lhsText == rhsText {
                    return true
                } else {
                    return false
                }
            case let .member(lhsTheme, lhsIndex, lhsMember):
                if case let .member(rhsTheme, rhsIndex, rhsMember) = rhs, lhsTheme === rhsTheme, lhsIndex == rhsIndex, lhsMember == rhsMember {
                    return true
                } else {
                    return false
                }
        }
    }

    static func <(lhs: PeerMembersListEntry, rhs: PeerMembersListEntry) -> Bool {
        switch lhs {
            case .addMember:
                switch rhs {
                    case .addMember:
                        return false
                    case .member:
                        return true
                }
            case let .member(_, lhsIndex, _):
                switch rhs {
                    case .addMember:
                        return false
                    case let .member(_, rhsIndex, _):
                        return lhsIndex < rhsIndex
                }
        }
    }

    /// `tintsText` (v2): the rows' colours animate as layer properties on a theme change (the look switch); `baseTheme`: the
    /// theme every look derives from, for what they draw once (avatars, the icon).
    func item(context: AccountContext, presentationData: PresentationData, tintsText: Bool, baseTheme: PresentationTheme?, enclosingPeer: EnginePeer, addMemberAction: @escaping () -> Void, action: @escaping (PeerInfoMember, PeerMembersListAction) -> Void, contextAction: ((PeerInfoMember, ASDisplayNode, ContextGesture?) -> Void)?) -> ListViewItem {
        switch self {
            case let .addMember(_, text):
                let item = ItemListPeerActionItem(presentationData: ItemListPresentationData(presentationData), icon: PresentationResourcesItemList.addPersonIcon(tintsText ? (baseTheme ?? presentationData.theme) : presentationData.theme), title: text, alwaysPlain: true, sectionId: 0, height: .compactPeerList, color: .accent, editing: false, action: {
                    addMemberAction()
                })
                item.tintsText = tintsText
                return item
            case let .member(_, _, member):
                var labelColor = presentationData.theme.list.itemSecondaryTextColor
                var labelBackground = false
                let label: String?
                if let rank = member.rank {
                    label = rank
                } else {
                    switch member.role {
                    case .creator:
                        label = presentationData.strings.GroupInfo_LabelOwner
                    case .admin:
                        label = presentationData.strings.GroupInfo_LabelAdmin
                    case .member:
                        var canEditRank = false
                        if member.id == context.account.peerId {
                            if case let .channel(channel) = enclosingPeer, channel.hasPermission(.editRank) {
                                canEditRank = true
                            } else if case let .legacyGroup(group) = enclosingPeer, !group.hasBannedPermission(.banEditRank) {
                                canEditRank = true
                            }
                        }
                        if canEditRank {
                            label = presentationData.strings.GroupInfo_AddRank
                            labelColor = presentationData.theme.list.itemAccentColor
                        } else {
                            label = nil
                        }
                    }
                }

                switch member.role {
                case .creator:
                    labelBackground = true
                    labelColor = UIColor(rgb: 0x956ac8)
                case .admin:
                    labelBackground = true
                    labelColor = UIColor(rgb: 0x49a355)
                default:
                    break
                }

                let actions = availableActionsForMemberOfPeer(accountPeerId: context.account.peerId, peer: enclosingPeer, member: member)

                var options: [ItemListPeerItemRevealOption] = []
                if actions.contains(.promote), case .channel = enclosingPeer {
                    options.append(ItemListPeerItemRevealOption(type: .neutral, title: presentationData.strings.GroupInfo_ActionPromote, action: {
                        action(member, .promote)
                    }))
                }
                if actions.contains(.restrict) {
                    if case .channel = enclosingPeer {
                        options.append(ItemListPeerItemRevealOption(type: .warning, title: presentationData.strings.GroupInfo_ActionRestrict, action: {
                            action(member, .restrict)
                        }))
                    }
                    options.append(ItemListPeerItemRevealOption(type: .destructive, title: presentationData.strings.Common_Delete, action: {
                        action(member, .remove)
                    }))
                }

                var presence: EnginePeer.Presence
                if member.peer.id == context.account.peerId {
                    presence = EnginePeer.Presence(status: .present(until: Int32.max), lastActivity: 0)
                } else if let value = member.presence {
                    presence = EnginePeer.Presence(value)
                } else {
                    presence = EnginePeer.Presence(status: .longTimeAgo, lastActivity: 0)
                }

                var status: ContactsPeerItemStatus = .presence(presence, presentationData.dateTimeFormat)
                if case let .user(user) = member.peer, let botInfo = user.botInfo {
                    let botStatus: String
                    if botInfo.flags.contains(.hasAccessToChatHistory) {
                        botStatus = presentationData.strings.Bot_GroupStatusReadsHistory
                    } else {
                        botStatus = presentationData.strings.Bot_GroupStatusDoesNotReadHistory
                    }
                    status = .custom(string: NSAttributedString(string: botStatus, font: Font.regular(floor(presentationData.listsFontSize.itemListBaseFontSize * 14.0 / 17.0)), textColor: presentationData.theme.list.itemSecondaryTextColor), multiline: false, isActive: false, icon: nil)
                }

                // The pane runs it from the list's selection (`PeerInfoMembersPaneNode.rowSelected`); here it makes the row
                // selectable or not (`ContactsPeerItem.selectable`).
                let rowAction = peerMembersRowAction(accountPeerId: context.account.peerId, enclosingPeer: enclosingPeer, member: member)
                let item = ContactsPeerItem(
                    presentationData: ItemListPresentationData(presentationData),
                    style: .plain,
                    systemStyle: .glass,
                    sectionId: 0,
                    sortOrder: presentationData.nameSortOrder,
                    displayOrder: presentationData.nameDisplayOrder,
                    context: context,
                    peerMode: .memberList,
                    peer: .peer(peer: member.peer, chatPeer: member.peer),
                    status: status,
                    rightLabelText: label.flatMap { .init(text: $0, color: labelColor, hasBackground: labelBackground) },
                    enabled: true,
                    selection: .none,
                    editing: ContactsPeerItemEditing(editable: false, editing: false, revealed: false),
                    options: options,
                    additionalActions: [],
                    actionIcon: .none,
                    index: nil,
                    header: nil,
                    hideBackground: true,
                    action: rowAction.map { rowAction in
                        return { _ in
                            action(member, rowAction)
                        }
                    },
                    disabledAction: nil,
                    setPeerIdWithRevealedOptions: { _, _ in
                    },
                    deletePeer: nil,
                    itemHighlighting: nil,
                    contextAction: contextAction == nil ? nil : { node, gesture, _ in
                        contextAction?(member, node, gesture)
                    },
                    animationCache: context.animationCache,
                    animationRenderer: context.animationRenderer,
                    storyStats: member.storyStats.flatMap { storyStats in
                        return (
                            total: storyStats.totalCount,
                            unseen: storyStats.unseenCount,
                            hasUnseenCloseFriends: storyStats.hasUnseenCloseFriends,
                            hasLiveItems: storyStats.hasLiveItems
                        )
                    },
                    openStories: { _, sourceNode in
                        action(member, .openStories(sourceView: sourceNode.view))
                    }
                )
                item.tintsText = tintsText
                item.baseTheme = baseTheme
                return item
        }
    }
}

/// What a row's item reads besides its entry: a change of any of it builds every row again.
private struct PeerMembersRowItemsKey: Equatable {
    let theme: PresentationTheme
    let strings: PresentationStrings
    let dateTimeFormat: PresentationDateTimeFormat
    let nameDisplayOrder: PresentationPersonNameOrder
    let nameSortOrder: PresentationPersonNameOrder
    let listsFontSize: PresentationFontSize
    let tintsText: Bool
    let baseTheme: PresentationTheme?
    let enclosingPeer: EnginePeer

    static func ==(lhs: PeerMembersRowItemsKey, rhs: PeerMembersRowItemsKey) -> Bool {
        return lhs.theme === rhs.theme && lhs.strings === rhs.strings && lhs.dateTimeFormat == rhs.dateTimeFormat && lhs.nameDisplayOrder == rhs.nameDisplayOrder && lhs.nameSortOrder == rhs.nameSortOrder && lhs.listsFontSize == rhs.listsFontSize && lhs.tintsText == rhs.tintsText && lhs.baseTheme === rhs.baseTheme && lhs.enclosingPeer == rhs.enclosingPeer
    }
}

/// A row's content for the list (`ListViewItemCoreListItem.content`): its entry, and the generation of the item cache,
/// so a row whose item was built again for an unchanged entry is laid out again.
private struct PeerMembersRowContent: Equatable {
    let entry: PeerMembersListEntry
    let generation: Int
}

/// Members, on CoreList's own list (`CoreVirtualListView`, `.keyframe`: its flights play on the render server) with
/// today's rows as they are (`ListViewItemCoreListItem`), as Groups in common: the profile links the list's engine under
/// its page's (`scrollEngine`), so one drag collapses the page and goes on into the members, and back (the user,
/// 2026-12-09: the Members tab did not scroll through like the other tabs). A selection reports the row's identity
/// (`ListViewItemCoreListSelectionRecognizer.onSelected`) and the row's action runs from here (`rowSelected`):
/// `ListViewItem.selected(listView:)` is not called without a `ListView`. The rows' own gestures are theirs: the swipe
/// options (Promote, Restrict, Delete), the long press's menu and the avatar's stories.
public final class PeerInfoMembersPaneNode: ASDisplayNode, PeerInfoPaneNode, PeerInfoIslandPane, ListViewItemNodeAccessibilityFocusHost {
    private let context: AccountContext
    private let membersContext: PeerInfoMembersContext
    private let addMemberAction: () -> Void
    private let action: (PeerInfoMember, PeerMembersListAction) -> Void

    public weak var parentController: ViewController?

    private let listBackgroundView: UIImageView
    /// v2's coloured profile: the island showing the profile's card colours (a portal), over `listBackgroundView`.
    private let islandView = PeerInfoIslandView(cornerRadius: 26.0)
    /// v2: the page's colour around the island (`PeerInfoIslandPane.updateIslandMaskColor`).
    private var islandMaskColor: UIColor?
    /// v2: the island's colour takes the layout's transition (an animated theme update).
    public var animatesThemeChanges = false
    /// v2: the theme every look derives from (`PeerInfoPaneContainerNode.paneBaseTheme`), for the rows' avatars and icon.
    public var baseTheme: (() -> PresentationTheme?)?
    private let listMaskView: UIImageView
    /// The list background with its island (under the rows) and the corner masks (over them) follow the content: each
    /// rides it in a content motion mirror, at the rows' content rect (`updateListBackground`).
    private let listBackgroundMirror = UIView()
    private let listMaskMirror = UIView()
    private let listView: CoreVirtualListView
    private let selectionRecognizer: ListViewItemCoreListSelectionRecognizer
    private var currentEntries: [PeerMembersListEntry] = []
    private var enclosingPeer: EnginePeer?
    private var currentState: PeerInfoMembersState?
    /// The rows' items by entry, kept while their entry and what else they read (`PeerMembersRowItemsKey`) are unchanged:
    /// the members update with every presence, and a long list would otherwise build every row again each time.
    private var cachedItems: [PeerMembersListEntryStableId: (entry: PeerMembersListEntry, item: ListViewItem)] = [:]
    private var cachedItemsKey: PeerMembersRowItemsKey?
    /// Advances whenever the cache is dropped (`PeerMembersRowContent`).
    private var cachedItemsGeneration = 0

    private var currentParams: (size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, isScrollingLockedAtTop: Bool, presentationData: PresentationData)?
    /// VoiceOver's direction (`accessibilityItemNodeDidBecomeFocused`).
    private var lastAccessibilityFocusedIndex: Int?
    /// The lock as last applied: a lock that begins is one that was not applied before (`applyScrollLock`).
    private var appliedLock = false

    /// The list's engine: the profile links it under the page's (`ScrollFlightLink`), a drag down past the list's top
    /// moving the page.
    public var scrollEngine: PhysicsScrollEngine? {
        return self.listView.physicsScrollEngine
    }

    private let ready = Promise<Bool>()
    private var didSetReady: Bool = false
    public var isReady: Signal<Bool, NoError> {
        return self.ready.get()
    }

    public var status: Signal<PeerInfoStatusData?, NoError> {
        return .single(nil)
    }

    public var tabBarOffsetUpdated: ((ContainedViewLayoutTransition) -> Void)?
    public var tabBarOffset: CGFloat {
        return 0.0
    }

    private var disposable: Disposable?

    public init(context: AccountContext, peerId: EnginePeer.Id, membersContext: PeerInfoMembersContext, addMemberAction: @escaping () -> Void, action: @escaping (PeerInfoMember, PeerMembersListAction) -> Void) {
        self.context = context
        self.membersContext = membersContext
        self.addMemberAction = addMemberAction
        self.action = action

        self.listView = CoreVirtualListView(forEmbedding: CGRect(), deceleration: .keyframe)
        self.selectionRecognizer = ListViewItemCoreListSelectionRecognizer(list: self.listView)

        self.listBackgroundView = UIImageView()
        self.listBackgroundView.image = generateStretchableFilledCircleImage(diameter: 26.0 * 2.0, color: .white)?.withRenderingMode(.alwaysTemplate)
        self.listMaskView = UIImageView()
        // The rounded list background and its mask are decoration.
        self.listBackgroundView.accessibilityElementsHidden = true
        self.listMaskView.accessibilityElementsHidden = true
        // As Groups in common's: 2 pt of the page's colour past the island's ends.
        self.listMaskView.image = generateImage(CGSize(width: 16.0 + 26.0 * 2.0 + 16.0, height: 2.0 * 2.0 + 26.0 * 2.0), rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: CGPoint(), size: size))
            context.setFillColor(UIColor.clear.cgColor)
            context.setBlendMode(.copy)
            context.fillEllipse(in: CGRect(origin: CGPoint(x: 16.0, y: 2.0), size: CGSize(width: 26.0 * 2.0, height: 26.0 * 2.0)))
        })?.stretchableImage(withLeftCapWidth: 16 + 26, topCapHeight: 2 + 26).withRenderingMode(.alwaysTemplate)

        super.init()

        self.listBackgroundMirror.isUserInteractionEnabled = false
        self.listMaskMirror.isUserInteractionEnabled = false
        self.listBackgroundMirror.addSubview(self.listBackgroundView)
        self.listBackgroundMirror.addSubview(self.islandView)
        self.listMaskMirror.addSubview(self.listMaskView)
        self.view.addSubview(self.listBackgroundMirror)
        self.view.addSubview(self.listView)
        self.view.addSubview(self.listMaskMirror)
        self.listView.addContentMotionMirror(self.listBackgroundMirror)
        self.listView.addContentMotionMirror(self.listMaskMirror)
        self.listView.scrollGestureHostView.addGestureRecognizer(self.selectionRecognizer)
        // The rows' swipe options make a scroll view's pan wait for them, as ListView's did; this names CoreList's pan as
        // one (chat list v2's rows do the same).
        self.listView.physicsScrollEngine?.panGestureRecognizer.name = itemListRevealListScrollPanName
        self.listView.willBeginDragging = { [weak self] in
            self?.selectionRecognizer.cancel()
        }
        self.selectionRecognizer.onSelected = { [weak self] identity in
            self?.rowSelected(identity)
        }
        self.listView.onLoadedEdgeReached = { [weak self] edge in
            guard edge == .bottom else {
                return
            }
            // Reported at the end of a pass: load on the next turn.
            DispatchQueue.main.async {
                self?.loadMoreIfPossible()
            }
        }
        // Joining or leaving the page's chain re-applies the lock: set before the page linked the list, it blocks the
        // list's scrolling only unchained.
        self.listView.physicsScrollEngine?.onChainMembershipChanged = { [weak self] in
            guard let self, let params = self.currentParams else {
                return
            }
            self.applyScrollLock(isLocked: params.isScrollingLockedAtTop)
        }
        // Rows load and leave as the content moves; the background's own motion is the mirrors'.
        self.listView.onVisibleWindowChanged = { [weak self] in
            self?.updateListBackground(transition: .immediate)
        }

        self.disposable = (combineLatest(queue: .mainQueue(),
            membersContext.state,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] state, enclosingPeer in
            guard let self, let enclosingPeer else {
                return
            }
            self.enclosingPeer = enclosingPeer
            self.currentState = state
            if let params = self.currentParams {
                self.updateState(enclosingPeer: enclosingPeer, state: state, presentationData: params.presentationData)
            }
            self.loadMoreIfPossible()
        })
    }

    deinit {
        self.disposable?.dispose()
    }

    public func ensureMessageIsVisible(id: EngineMessage.Id) {
    }

    private func loadMoreIfPossible() {
        guard let state = self.currentState, case .ready(true) = state.dataState, self.listView.reachedLoadedEdges.contains(.bottom) else {
            return
        }
        self.membersContext.loadMore()
    }

    private func rowSelected(_ identity: AnyHashable) {
        self.selectionRecognizer.clearHighlight(animated: true)
        guard let stableId = identity.base as? PeerMembersListEntryStableId else {
            return
        }
        switch stableId {
        case .addMember:
            self.addMemberAction()
        case let .peer(peerId):
            guard let enclosingPeer = self.enclosingPeer else {
                return
            }
            for entry in self.currentEntries {
                if case let .member(_, _, member) = entry, member.id == peerId {
                    if let rowAction = peerMembersRowAction(accountPeerId: self.context.account.peerId, enclosingPeer: enclosingPeer, member: member) {
                        self.action(member, rowAction)
                    }
                    return
                }
            }
        }
    }

    /// The first row rests at the top inset (the list is at its top).
    private var isAtTop: Bool {
        guard let params = self.currentParams else {
            return true
        }
        guard let first = self.listView.loadedItemView(at: 0) else {
            return self.currentEntries.isEmpty
        }
        return self.listView.settledFrame(of: first).minY >= params.topInset - 0.5
    }

    public func scrollToTop() -> Bool {
        if self.isAtTop {
            return false
        }
        self.listView.applyChanges(scrollTo: CoreListScrollTarget(index: 0, pointOffset: 0.0), transition: .easeInOut(duration: 0.3))
        return true
    }

    public func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        let previousParams = self.currentParams
        let isFirstLayout = previousParams == nil
        let themeUpdated = previousParams.flatMap { $0.presentationData.theme !== presentationData.theme } ?? false
        let sideInsetUpdated = previousParams.flatMap { $0.sideInset != sideInset } ?? false
        self.currentParams = (size, topInset, sideInset, bottomInset, isScrollingLockedAtTop, presentationData)

        transition.updateFrame(view: self.listView, frame: CGRect(origin: CGPoint(), size: size))
        // The mirrors take the list's frame (`frame` keeps the origin of their bounds, which is the content's offset).
        self.listBackgroundMirror.frame = CGRect(origin: CGPoint(), size: size)
        self.listMaskMirror.frame = CGRect(origin: CGPoint(), size: size)
        self.listView.applyChanges(newSize: size, newInsets: UIEdgeInsets(top: topInset, left: 0.0, bottom: bottomInset, right: 0.0), transition: CoreListTransition(transition))
        // Today's rule: load more once less than 100 pt is left to scroll (`ListView.visibleBottomContentOffset`). The
        // list counts its bottom reached when the content's end is `loadedEdgeMargin` above the viewport's bottom
        // (positive loads later): 100 pt below the inset's edge is `bottomInset - 100`. A positive 100 was never reached
        // over the home indicator's inset, and no page after the first loaded.
        self.listView.loadedEdgeMargin = bottomInset - 100.0
        self.applyScrollLock(isLocked: isScrollingLockedAtTop)

        if self.animatesThemeChanges {
            transition.updateTintColor(view: self.listBackgroundView, color: presentationData.theme.list.itemBlocksBackgroundColor)
        } else {
            self.listBackgroundView.tintColor = presentationData.theme.list.itemBlocksBackgroundColor
        }
        // The corner masks follow a theme change as the list background does: a template image whose tint animates (v2's
        // coloured profile switching to the plain page as its tabs pin); today's sets it.
        let maskColor = self.islandMaskColor ?? presentationData.theme.list.blocksBackgroundColor
        if self.animatesThemeChanges {
            peerInfoApplyPageTint(view: self.listMaskView, color: maskColor, transition: transition)
        } else {
            self.listMaskView.tintColor = maskColor
        }

        if let enclosingPeer = self.enclosingPeer, let state = self.currentState {
            if isFirstLayout || sideInsetUpdated || self.rowItemsKey(presentationData: presentationData, enclosingPeer: enclosingPeer) != self.cachedItemsKey {
                if themeUpdated, self.animatesThemeChanges, transition.isAnimated {
                    // The rows' colours animate as layer properties (their tint mode), with no cross-fade: the transition
                    // reaches them through their nodes, as the list's update itself is immediate.
                    let tintTransition = ComponentTransition(transition)
                    for view in self.listView.loadedItemViews {
                        let itemNode = (view as? ListViewItemCoreListView)?.itemNode
                        (itemNode as? ContactsPeerItemNode)?.pendingTintTransition = tintTransition
                        (itemNode as? ItemListPeerActionItemNode)?.pendingTintTransition = tintTransition
                    }
                }
                self.updateState(enclosingPeer: enclosingPeer, state: state, presentationData: presentationData)
            }
        }
        self.updateListBackground(transition: transition)
    }

    /// The pane container's lock (the page below the pin), by the chain's rule (`scrollChainLockDecision`, MediaGrid's):
    /// unchained, the list back at its top with its scrolling off; chained, the chain keeps it at its top below the pin,
    /// and the lock only returns a list left scrolled at rest as the lock begins (its motion may still read the frame
    /// before, and a halt would stop the page with it). The wish is written on a change only: every write of `false`
    /// halts the engine.
    private func applyScrollLock(isLocked: Bool) {
        guard let engine = self.listView.physicsScrollEngine else {
            return
        }
        let lockBegan = isLocked && !self.appliedLock
        self.appliedLock = isLocked
        let decision = scrollChainLockDecision(isLocked: isLocked, lockBegan: lockBegan, isChained: engine.isChainedTrailer, isMoving: engine.isMoving, isAtTop: self.isAtTop)
        if decision.returnsToTop {
            if engine.isChainedTrailer {
                // On the chain, as the grids' lock does: at once, at rest. Animated, it ran under a finger already on the
                // page and read as damping.
                self.listView.applyChanges(scrollTo: CoreListScrollTarget(index: 0, pointOffset: 0.0), transition: .immediate)
            } else {
                let _ = self.scrollToTop()
            }
        }
        let isEnabled = !decision.blocksScroll
        if engine.isScrollEnabled != isEnabled {
            engine.isScrollEnabled = isEnabled
        }
    }

    private func rowItemsKey(presentationData: PresentationData, enclosingPeer: EnginePeer) -> PeerMembersRowItemsKey {
        return PeerMembersRowItemsKey(theme: presentationData.theme, strings: presentationData.strings, dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, nameSortOrder: presentationData.nameSortOrder, listsFontSize: presentationData.listsFontSize, tintsText: self.animatesThemeChanges, baseTheme: self.animatesThemeChanges ? self.baseTheme?() : nil, enclosingPeer: enclosingPeer)
    }

    private func updateState(enclosingPeer: EnginePeer, state: PeerInfoMembersState, presentationData: PresentationData) {
        guard let params = self.currentParams else {
            return
        }
        var entries: [PeerMembersListEntry] = []
        if state.canAddMembers {
            entries.append(.addMember(presentationData.theme, presentationData.strings.GroupInfo_AddParticipant))
        }
        // CoreList stops the app on an identity listed twice (ListView took it): a member the merged lists (recent, admins,
        // contacts, bots, the head's refresh) name again is shown once.
        var memberIds = Set<EnginePeer.Id>()
        for member in state.members {
            if !memberIds.insert(member.id).inserted {
                continue
            }
            entries.append(.member(theme: presentationData.theme, index: entries.count, member: member))
        }

        let key = self.rowItemsKey(presentationData: presentationData, enclosingPeer: enclosingPeer)
        if key != self.cachedItemsKey {
            self.cachedItems.removeAll()
            self.cachedItemsKey = key
            self.cachedItemsGeneration += 1
        }
        var cachedItems: [PeerMembersListEntryStableId: (entry: PeerMembersListEntry, item: ListViewItem)] = [:]
        var listItems: [ListViewItem] = []
        for entry in entries {
            let item: ListViewItem
            if let cached = self.cachedItems[entry.stableId], cached.entry == entry {
                item = cached.item
            } else {
                item = entry.item(context: self.context, presentationData: presentationData, tintsText: key.tintsText, baseTheme: key.baseTheme, enclosingPeer: enclosingPeer, addMemberAction: { [weak self] in
                    self?.addMemberAction()
                }, action: { [weak self] member, action in
                    self?.action(member, action)
                }, contextAction: { [weak self] member, sourceNode, gesture in
                    guard let self else {
                        return
                    }
                    var node: ContextExtractedContentContainingNode?
                    if let sourceNode = sourceNode as? ContextExtractedContentContainingNode {
                        node = sourceNode
                    } else {
                        for subnode in sourceNode.subnodes ?? [] {
                            if let subnode = subnode as? ContextExtractedContentContainingNode {
                                node = subnode
                                break
                            }
                        }
                    }
                    guard let node else {
                        gesture?.cancel()
                        return
                    }

                    self.action(member, .openContextMenu(sourceNode: node, gesture: gesture))
                })
            }
            cachedItems[entry.stableId] = (entry, item)
            listItems.append(item)
        }
        self.cachedItems = cachedItems

        let sideInset = params.sideInset + 16.0
        var items: [CoreListItem] = []
        for (index, entry) in entries.enumerated() {
            let neighbors = ListViewItemNeighbors(previous: index > 0 ? listItems[index - 1].neighborDescriptor : nil, next: index + 1 < listItems.count ? listItems[index + 1].neighborDescriptor : nil)
            items.append(ListViewItemCoreListItem(identity: AnyHashable(entry.stableId), content: AnyEquatable(PeerMembersRowContent(entry: entry, generation: self.cachedItemsGeneration)), listItem: listItems[index], neighbors: neighbors, leftInset: sideInset, rightInset: sideInset))
        }
        // A member leaving slides the rows below into its place, as ListView's animated deletion did; the island ends with
        // them.
        let transition: ContainedViewLayoutTransition = entries.count < self.currentEntries.count ? .animated(duration: 0.3, curve: .spring) : .immediate
        self.currentEntries = entries
        self.listView.applyChanges(items: items, transition: CoreListTransition(transition))
        self.updateListBackground(transition: transition)
        if !self.didSetReady {
            self.didSetReady = true
            self.ready.set(.single(true))
        }
    }

    public func updateIslandBackgroundSource(_ source: PortalSourceView?, transition: ContainedViewLayoutTransition) {
        self.islandView.update(source: source, transition: transition)
    }

    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {
        self.islandMaskColor = color
        // v2 (its theme follows the page): only stored; the layout that follows in the same pass applies it with its
        // transition and the new theme. Applied here, nil resolved against the previous theme: unpinning a coloured
        // profile faded the masks to the pinned theme's grouped grey before they cleared (review of 3035f543cb, I1).
        if self.animatesThemeChanges {
            return
        }
        if let presentationData = self.currentParams?.presentationData {
            transition.updateTintColor(view: self.listMaskView, color: color ?? presentationData.theme.list.blocksBackgroundColor)
        }
    }

    /// The list background, island and masks at the rows' content rect (the mirrors' coordinates): the top from the
    /// first row and the bottom from the last when they are loaded; an edge whose row is not loaded a screen past the
    /// loaded window, where no motion between two window changes brings it into view.
    private func updateListBackground(transition: ContainedViewLayoutTransition) {
        guard let params = self.currentParams, params.size.width != 0.0 else {
            return
        }
        var minY: CGFloat?
        var maxY: CGFloat?
        var loadedMinY: CGFloat?
        var loadedMaxY: CGFloat?
        let count = self.currentEntries.count
        for (index, view) in self.listView.loadedItemEntries {
            let frame = self.listView.contentFrame(of: view)
            loadedMinY = min(loadedMinY ?? frame.minY, frame.minY)
            loadedMaxY = max(loadedMaxY ?? frame.maxY, frame.maxY)
            if index == 0 {
                minY = frame.minY
            }
            if index == count - 1 {
                maxY = frame.maxY
            }
        }
        guard let windowMinY = loadedMinY, let windowMaxY = loadedMaxY else {
            return
        }
        let top = minY ?? (windowMinY - params.size.height)
        let bottom = maxY ?? (windowMaxY + params.size.height)
        let listBackgroundFrame = CGRect(origin: CGPoint(x: 16.0, y: top), size: CGSize(width: max(1.0, params.size.width - 16.0 * 2.0), height: max(1.0, bottom - top)))
        let listMaskFrame = CGRect(origin: CGPoint(x: 0.0, y: listBackgroundFrame.minY - 2.0), size: CGSize(width: listBackgroundFrame.width + 16.0 * 2.0, height: listBackgroundFrame.height + 2.0 * 2.0))
        transition.updateFrame(view: self.listBackgroundView, frame: listBackgroundFrame)
        transition.updateFrame(view: self.listMaskView, frame: listMaskFrame)
        transition.updateFrame(view: self.islandView, frame: listBackgroundFrame)
    }

    // MARK: - VoiceOver

    /// The part of the list VoiceOver reads, in this node's coordinates: inside the insets the host covers, on screen.
    private func accessibilityBand() -> CGRect? {
        guard let params = self.currentParams, let window = self.view.window else {
            return nil
        }
        let uncovered = CGRect(x: 0.0, y: params.topInset, width: params.size.width, height: params.size.height - params.topInset - params.bottomInset)
        let band = uncovered.intersection(self.view.convert(window.bounds, from: window))
        return band.isNull || band.isEmpty ? nil : band
    }

    /// VoiceOver focused a row (it walks up to this host, `ListViewItemNode.accessibilityElementDidBecomeFocused`): the
    /// row comes into the band with part of the next one showing in VoiceOver's direction (MediaGrid's rule).
    public func accessibilityItemNodeDidBecomeFocused(_ itemNode: ListViewItemNode, focusedFrame: CGRect?) {
        guard let band = self.accessibilityBand() else {
            return
        }
        for (index, view) in self.listView.loadedItemEntries {
            guard (view as? ListViewItemCoreListView)?.itemNode === itemNode else {
                continue
            }
            let forward = self.lastAccessibilityFocusedIndex.map { index >= $0 } ?? true
            self.lastAccessibilityFocusedIndex = index
            let frame = self.listView.convert(self.listView.presentedFrame(of: view), to: self.view)
            if let delta = coreListAccessibilityReveal(rowMinY: frame.minY, rowMaxY: frame.maxY, bandMinY: band.minY, bandMaxY: band.maxY, forward: forward) {
                self.scrollList(by: delta)
            }
            return
        }
    }

    /// A scroll by `distance`, in steps the list takes (`CoreVirtualListView.scroll(by:)` moves at most its preload margin).
    private func scrollList(by distance: CGFloat) {
        var remaining = distance
        while abs(remaining) > 0.5 {
            let step = max(-150.0, min(150.0, remaining))
            if !self.listView.scroll(by: step) {
                break
            }
            remaining -= step
        }
    }

    /// VoiceOver's three-finger swipe (ASDK forwards the view's `accessibilityScroll:`): a page of the band, with the
    /// list's "row of count" status.
    override public func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
        guard let band = self.accessibilityBand(), let presentationData = self.currentParams?.presentationData, let engine = self.listView.physicsScrollEngine, engine.isScrollEnabled else {
            return false
        }
        let distance: CGFloat
        switch direction {
        case .down:
            distance = band.height
        case .up:
            distance = -band.height
        default:
            return false
        }
        let before = engine.offset
        self.scrollList(by: distance)
        if abs(engine.offset - before) < 1.0 {
            return false
        }
        var firstIndex: Int?
        for (index, view) in self.listView.loadedItemEntries {
            let frame = self.listView.convert(self.listView.presentedFrame(of: view), to: self.view)
            if frame.maxY > band.minY + 1.0 {
                firstIndex = index
                break
            }
        }
        if let firstIndex {
            let status = presentationData.strings.VoiceOver_ScrollStatus("\(firstIndex + 1)", "\(self.currentEntries.count)").string
            UIAccessibility.post(notification: .pageScrolled, argument: status)
        }
        return true
    }

    public func findLoadedMessage(id: EngineMessage.Id) -> EngineMessage? {
        return nil
    }

    public func updateHiddenMedia() {
    }

    /// Today's profile screen hands the speed of a fling that stopped the page at the pin on to the tab, in UIKit's points
    /// per millisecond as `ListView.transferVelocity` took it: the list decelerates from it on its engine, on UIKit's
    /// curve as ListView's did. v2 links the list to its page instead and hands it nothing (`pageMotionEnded`).
    public func transferVelocity(_ velocity: CGFloat) {
        guard velocity > 0.0, let engine = self.listView.physicsScrollEngine, !engine.isChainedTrailer, engine.isScrollEnabled else {
            return
        }
        engine.play(.deceleration(velocity: velocity * 1000.0))
    }

    public func cancelPreviewGestures() {
    }

    public func transitionNodeForGallery(messageId: EngineMessage.Id, media: EngineMedia) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        return nil
    }

    public func addToTransitionSurface(view: UIView) {
    }

    public func updateSelectedMessages(animated: Bool) {
    }
}

public final class PeerInfoMemberExtractedContentSource: ContextExtractedContentSource {
    public var keepInPlace: Bool
    public let ignoreContentTouches: Bool = false
    public let blurBackground: Bool

    private let sourceNode: ContextExtractedContentContainingNode
    
    public var centerVertically: Bool
    public var shouldBeDismissed: Signal<Bool, NoError>
    
    public init(sourceNode: ContextExtractedContentContainingNode, keepInPlace: Bool, blurBackground: Bool, centerVertically: Bool, shouldBeDismissed: Signal<Bool, NoError>) {
        self.sourceNode = sourceNode
        self.keepInPlace = keepInPlace
        self.blurBackground = blurBackground
        self.centerVertically = centerVertically
        self.shouldBeDismissed = shouldBeDismissed
    }
    
    public func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
    }
    
    public func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
