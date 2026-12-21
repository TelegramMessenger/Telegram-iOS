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
import ChatControllerInteraction
import PeerInfoVisualMediaPaneNode
import PeerInfoPaneNode
import CoreList
import CoreListComponentHost
import ListViewItemCoreListHost

private enum GroupsInCommonListEntryStableId: Hashable {
    case createGroup
    case peer(EnginePeer.Id)
}

private enum GroupsInCommonListEntry: Comparable, Identifiable {
    case createGroup(theme: PresentationTheme, title: String)
    /// `isLast`: the island's last row, whose closing stripe the island's edge stands for (on a coloured profile nothing
    /// covers it).
    case peer(theme: PresentationTheme, index: Int, peer: EnginePeer, isLast: Bool)

    var stableId: GroupsInCommonListEntryStableId {
        switch self {
        case .createGroup:
            return .createGroup
        case let .peer(_, _, peer, _):
            return .peer(peer.id)
        }
    }

    static func ==(lhs: GroupsInCommonListEntry, rhs: GroupsInCommonListEntry) -> Bool {
        switch lhs {
        case let .createGroup(lhsTheme, lhsTitle):
            if case let .createGroup(rhsTheme, rhsTitle) = rhs, lhsTheme === rhsTheme, lhsTitle == rhsTitle {
                return true
            } else {
                return false
            }
        case let .peer(lhsTheme, _, lhsPeer, lhsIsLast):
            if case let .peer(rhsTheme, _, rhsPeer, rhsIsLast) = rhs, lhsTheme === rhsTheme, lhsPeer == rhsPeer, lhsIsLast == rhsIsLast {
                return true
            } else {
                return false
            }
        }
    }
    
    static func <(lhs: GroupsInCommonListEntry, rhs: GroupsInCommonListEntry) -> Bool {
        switch lhs {
        case .createGroup:
            if case .createGroup = rhs {
                return false
            } else {
                return true
            }
        case let .peer(_, lhsIndex, _, _):
            switch rhs {
            case .createGroup:
                return false
            case let .peer(_, rhsIndex, _, _):
                return lhsIndex < rhsIndex
            }
        }
    }
    
    /// `tintsText` (v2): the rows' colours animate as layer properties on a theme change (the look switch);
    /// `avatarTheme`: the theme their avatars draw with, one across the looks (`ItemListPeerItem.avatarTheme`).
    func item(context: AccountContext, presentationData: PresentationData, tintsText: Bool, avatarTheme: PresentationTheme?, createGroup: @escaping () -> Void, openPeer: @escaping (EnginePeer) -> Void, openPeerContextAction: @escaping (EnginePeer, ASDisplayNode, ContextGesture?) -> Void) -> ListViewItem {
        switch self {
        case let .createGroup(_, title):
            // `tintsText` whitens the icon: drawn from the theme of every look (`avatarTheme`), it is the same image in each,
            // so it is not whitened again on every switch.
            let item = ItemListPeerActionItem(presentationData: ItemListPresentationData(presentationData), icon: PresentationResourcesItemList.createGroupIcon(tintsText ? (avatarTheme ?? presentationData.theme) : presentationData.theme), title: title, alwaysPlain: true, sectionId: 0, height: .peerList, color: .accent, editing: false, action: {
                createGroup()
            })
            item.tintsText = tintsText
            return item
        case let .peer(_, _, peer, isLast):
            // The rows sit on the pane's rounded listBackgroundView (itemBlocksBackgroundColor). A plain row would paint
            // plainBackgroundColor over it, which in dark themes is the profile's own background, hiding the panel.
            let item = ItemListPeerItem(presentationData: ItemListPresentationData(presentationData), dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, context: context, peer: peer, presence: nil, text: .none, label: .none, editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false), switchValue: nil, enabled: true, selectable: true, sectionId: 0, action: {
                openPeer(peer)
            }, setPeerIdWithRevealedOptions: { _, _ in
            }, removePeer: { _ in
            }, contextAction: { node, gesture in
                openPeerContextAction(peer, node, gesture)
            }, hasTopStripe: false, hasBottomStripe: !isLast, noInsets: true, noCorners: true, style: .plain, displayBackground: false)
            item.tintsText = tintsText
            item.avatarTheme = avatarTheme
            return item
        }
    }
}

/// Groups in common, on CoreList's own list (`CoreVirtualListView`, `.keyframe`: its flights play on the render server)
/// with today's rows as they are (`ListViewItemCoreListItem`, as the chat's inline bot results). A selection reports the
/// row's identity (`ListViewItemCoreListSelectionRecognizer.onSelected`): the rows' actions run from here, since
/// `ListViewItem.selected(listView:)` is not called without a `ListView`.
public final class PeerInfoGroupsInCommonPaneNode: ASDisplayNode, PeerInfoPaneNode, PeerInfoIslandPane, ListViewItemNodeAccessibilityFocusHost {
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let chatControllerInteraction: ChatControllerInteraction
    private let openPeerContextAction: (Bool, EnginePeer, ASDisplayNode, ContextGesture?) -> Void
    private let groupsInCommonContext: GroupsInCommonContext
    
    public weak var parentController: ViewController?

    private let listBackgroundView: UIImageView
    /// v2's coloured profile: the island showing the profile's card colours (a portal), over `listBackgroundView`.
    private let islandView = PeerInfoIslandView(cornerRadius: 26.0)
    /// v2: the page's colour around the island (`PeerInfoIslandPane.updateIslandMaskColor`).
    private var islandMaskColor: UIColor?
    /// v2: the island's colour takes the layout's transition (an animated theme update).
    public var animatesThemeChanges = false
    /// v2: the theme every look derives from (`PeerInfoPaneContainerNode.paneBaseTheme`): the rows' avatars and icon draw
    /// with it, so a look switch does not redraw them. Nil: the rows' own.
    public var baseTheme: (() -> PresentationTheme?)?
    private let listMaskView: UIImageView
    /// The list background with its island (under the rows) and the corner masks (over them) follow the content: each
    /// rides it in a content motion mirror, at the rows' content rect (`updateListBackground`).
    private let listBackgroundMirror = UIView()
    private let listMaskMirror = UIView()
    private let listView: CoreVirtualListView
    private let selectionRecognizer: ListViewItemCoreListSelectionRecognizer
    private var state: GroupsInCommonState?
    private var peer: EnginePeer?
    private var currentEntries: [GroupsInCommonListEntry] = []
    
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
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        return self.groupsInCommonContext.state
        |> map { state in
            if let count = state.count {
                return PeerInfoStatusData(text: presentationData.strings.SharedMedia_CommonGroupCount(Int32(count)), isActivity: false, key: .groupsInCommon)
            } else {
                return nil
            }
        }
    }

    public var tabBarOffsetUpdated: ((ContainedViewLayoutTransition) -> Void)?
    public var tabBarOffset: CGFloat {
        return 0.0
    }
        
    private var disposable: Disposable?
    
    public init(context: AccountContext, peerId: EnginePeer.Id, chatControllerInteraction: ChatControllerInteraction, openPeerContextAction: @escaping (Bool, EnginePeer, ASDisplayNode, ContextGesture?) -> Void, groupsInCommonContext: GroupsInCommonContext) {
        self.context = context
        self.peerId = peerId
        self.chatControllerInteraction = chatControllerInteraction
        self.openPeerContextAction = openPeerContextAction
        self.groupsInCommonContext = groupsInCommonContext
        
        self.listView = CoreVirtualListView(forEmbedding: CGRect(), deceleration: .keyframe)
        self.selectionRecognizer = ListViewItemCoreListSelectionRecognizer(list: self.listView)

        self.listBackgroundView = UIImageView()
        self.listBackgroundView.image = generateStretchableFilledCircleImage(diameter: 26.0 * 2.0, color: .white)?.withRenderingMode(.alwaysTemplate)
        self.listMaskView = UIImageView()
        // The rounded list background and its mask are decoration.
        self.listBackgroundView.accessibilityElementsHidden = true
        self.listMaskView.accessibilityElementsHidden = true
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
        
        self.disposable = (combineLatest(
            groupsInCommonContext.state,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] state, peer in
            guard let strongSelf = self else {
                return
            }
            strongSelf.state = state
            strongSelf.peer = peer
            if let params = strongSelf.currentParams {
                strongSelf.updatePeers(state: state, presentationData: params.presentationData)
            }
            strongSelf.loadMoreIfPossible()
        })
    }
    
    deinit {
        self.disposable?.dispose()
    }
    
    public func ensureMessageIsVisible(id: EngineMessage.Id) {    
    }

    private func loadMoreIfPossible() {
        guard let state = self.state, case .ready(true) = state.dataState, self.listView.reachedLoadedEdges.contains(.bottom) else {
            return
        }
        self.groupsInCommonContext.loadMore()
    }

    private func rowSelected(_ identity: AnyHashable) {
        self.selectionRecognizer.clearHighlight(animated: true)
        guard let stableId = identity.base as? GroupsInCommonListEntryStableId else {
            return
        }
        switch stableId {
        case .createGroup:
            self.openCreateGroup()
        case let .peer(peerId):
            for entry in self.currentEntries {
                if case let .peer(_, _, peer, _) = entry, peer.id == peerId {
                    self.chatControllerInteraction.openPeer(peer, .default, nil, .default)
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

        if isFirstLayout || themeUpdated || sideInsetUpdated, let state = self.state {
            if themeUpdated, self.animatesThemeChanges, transition.isAnimated {
                // The rows' colours animate as layer properties (their tint mode), with no cross-fade: the transition
                // reaches them through their nodes, as the list's update itself is immediate.
                let tintTransition = ComponentTransition(transition)
                for view in self.listView.loadedItemViews {
                    let itemNode = (view as? ListViewItemCoreListView)?.itemNode
                    (itemNode as? ItemListPeerItemNode)?.pendingTintTransition = tintTransition
                    (itemNode as? ItemListPeerActionItemNode)?.pendingTintTransition = tintTransition
                }
            }
            self.updatePeers(state: state, presentationData: presentationData)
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
    
    private func updatePeers(state: GroupsInCommonState, presentationData: PresentationData) {
        guard let params = self.currentParams else {
            return
        }
        var entries: [GroupsInCommonListEntry] = []
        if let peer = self.peer, case let .user(user) = peer, user.botInfo == nil, !peer.isDeleted, peer.id != self.context.account.peerId {
            entries.append(.createGroup(theme: presentationData.theme, title: presentationData.strings.PeerInfo_GroupsInCommon_CreateGroup(peer.compactDisplayTitle).string))
        }
        var index = 0
        let peers = state.peers.compactMap { $0.peer }
        for peer in peers {
            entries.append(.peer(theme: presentationData.theme, index: index, peer: EnginePeer(peer), isLast: index == peers.count - 1))
            index += 1
        }
        let avatarTheme = self.baseTheme?()
        let listItems = entries.map { entry in
            // Their actions run from the list's selection (`rowSelected`); the closures are kept as today's.
            return entry.item(context: self.context, presentationData: presentationData, tintsText: self.animatesThemeChanges, avatarTheme: avatarTheme, createGroup: { [weak self] in
                self?.openCreateGroup()
            }, openPeer: { [weak self] peer in
                self?.chatControllerInteraction.openPeer(peer, .default, nil, .default)
            }, openPeerContextAction: { [weak self] peer, node, gesture in
                self?.openPeerContextAction(false, peer, node, gesture)
            })
        }
        let sideInset = params.sideInset + 16.0
        var items: [CoreListItem] = []
        for (index, entry) in entries.enumerated() {
            let neighbors = ListViewItemNeighbors(previous: index > 0 ? listItems[index - 1].neighborDescriptor : nil, next: index + 1 < listItems.count ? listItems[index + 1].neighborDescriptor : nil)
            items.append(ListViewItemCoreListItem(identity: AnyHashable(entry.stableId), content: AnyEquatable(entry), listItem: listItems[index], neighbors: neighbors, leftInset: sideInset, rightInset: sideInset))
        }
        self.currentEntries = entries
        self.listView.applyChanges(items: items, transition: .immediate)
        self.updateListBackground(transition: .immediate)
        if !self.didSetReady {
            self.didSetReady = true
            self.ready.set(.single(true))
        }
    }
    
    private func openCreateGroup() {
        let controller = self.context.sharedContext.makeCreateGroupController(context: self.context, peerIds: [self.peerId], initialTitle: nil, mode: .generic, completion: nil)
        self.parentController?.push(controller)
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
    
    /// No velocity hand-off: the list scrolls on CoreList's engine (today's profile screen loses it, as for the grids).
    public func transferVelocity(_ velocity: CGFloat) {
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
