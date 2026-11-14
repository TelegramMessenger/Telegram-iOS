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

private struct GroupsInCommonListTransaction {
    let deletions: [ListViewDeleteItem]
    let insertions: [ListViewInsertItem]
    let updates: [ListViewUpdateItem]
}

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

private func preparedTransition(from fromEntries: [GroupsInCommonListEntry], to toEntries: [GroupsInCommonListEntry], context: AccountContext, presentationData: PresentationData, tintsText: Bool, avatarTheme: PresentationTheme?, createGroup: @escaping () -> Void, openPeer: @escaping (EnginePeer) -> Void, openPeerContextAction: @escaping (EnginePeer, ASDisplayNode, ContextGesture?) -> Void) -> GroupsInCommonListTransaction {
    let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: fromEntries, rightList: toEntries)
    
    let deletions = deleteIndices.map { ListViewDeleteItem(index: $0, directionHint: nil) }
    let insertions = indicesAndItems.map { ListViewInsertItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(context: context, presentationData: presentationData, tintsText: tintsText, avatarTheme: avatarTheme, createGroup: createGroup, openPeer: openPeer, openPeerContextAction: openPeerContextAction), directionHint: nil) }
    let updates = updateIndices.map { ListViewUpdateItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(context: context, presentationData: presentationData, tintsText: tintsText, avatarTheme: avatarTheme, createGroup: createGroup, openPeer: openPeer, openPeerContextAction: openPeerContextAction), directionHint: nil) }
    
    return GroupsInCommonListTransaction(deletions: deletions, insertions: insertions, updates: updates)
}

public final class PeerInfoGroupsInCommonPaneNode: ASDisplayNode, PeerInfoPaneNode, PeerInfoIslandPane {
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
    private let listNode: ListView
    private var state: GroupsInCommonState?
    private var peer: EnginePeer?
    private var currentEntries: [GroupsInCommonListEntry] = []
    private var enqueuedTransactions: [GroupsInCommonListTransaction] = []
    
    private var currentParams: (size: CGSize, isScrollingLockedAtTop: Bool, presentationData: PresentationData)?

    private var ignoreListBackgroundUpdates: Bool = false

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
        
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.listNode = ListViewImpl()
        self.listNode.accessibilityPageScrolledString = { row, count in
            return presentationData.strings.VoiceOver_ScrollStatus(row, count).string
        }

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

        self.listNode.preloadPages = true
        self.view.addSubview(self.listBackgroundView)
        self.view.addSubview(self.islandView)
        self.addSubnode(self.listNode)
        self.view.addSubview(self.listMaskView)
        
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
            if let (_, _, presentationData) = strongSelf.currentParams {
                strongSelf.updatePeers(state: state, presentationData: presentationData)
            }
        })
        
        self.listNode.visibleBottomContentOffsetChanged = { [weak self] offset in
            guard let strongSelf = self, let state = strongSelf.state, case .ready(true) = state.dataState else {
                return
            }
            if case let .known(value) = offset, value < 100.0, case .ready(true) = state.dataState {
                strongSelf.groupsInCommonContext.loadMore()
            }
        }

        self.listNode.visibleContentOffsetChanged = { [weak self] _, transition in
            guard let self else {
                return
            }
            if !self.ignoreListBackgroundUpdates {
                self.updateListBackground(transition: transition)
            }
        }
        self.listNode.displayedItemRangeChanged = { [weak self] _, _ in
            guard let self else {
                return
            }
            if !self.ignoreListBackgroundUpdates {
                self.updateListBackground(transition: .immediate)
            }
        }
    }
    
    deinit {
        self.disposable?.dispose()
    }
    
    public func ensureMessageIsVisible(id: EngineMessage.Id) {    
    }
    
    public func scrollToTop() -> Bool {
        if !self.listNode.scrollToOffsetFromTop(0.0, animated: true) {
            self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Default(duration: nil), directionHint: .Up), updateSizeAndInsets: nil, stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
            return true
        } else {
            return false
        }
    }
    
    public func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        let isFirstLayout = self.currentParams == nil
        let themeUpdated = self.currentParams.flatMap { $0.presentationData.theme !== presentationData.theme } ?? false
        self.currentParams = (size, isScrollingLockedAtTop, presentationData)
        
        self.ignoreListBackgroundUpdates = true
        transition.updateFrame(node: self.listNode, frame: CGRect(origin: CGPoint(), size: size))
        let (duration, curve) = listViewAnimationDurationAndCurve(transition: transition)

        var scrollToItem: ListViewScrollToItem?
        if isScrollingLockedAtTop {
            switch self.listNode.visibleContentOffset() {
            case let .known(value) where value <= CGFloat.ulpOfOne:
                break
            default:
                scrollToItem = ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Spring(duration: duration), directionHint: .Up)
            }
        }

        self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: scrollToItem, updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: size, insets: UIEdgeInsets(top: topInset, left: sideInset + 16.0, bottom: bottomInset, right: sideInset + 16.0), duration: duration, curve: curve), stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })

        self.listNode.scrollEnabled = !isScrollingLockedAtTop

        self.ignoreListBackgroundUpdates = false
        self.updateListBackground(transition: transition)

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

        if isFirstLayout || themeUpdated, let state = self.state {
            if themeUpdated, self.animatesThemeChanges, transition.isAnimated {
                // The rows' colours animate as layer properties (their tint mode), with no cross-fade: the transition
                // reaches them through their nodes, as the list's update itself is immediate.
                let tintTransition = ComponentTransition(transition)
                self.listNode.forEachVisibleItemNode { itemNode in
                    (itemNode as? ItemListPeerItemNode)?.pendingTintTransition = tintTransition
                    (itemNode as? ItemListPeerActionItemNode)?.pendingTintTransition = tintTransition
                }
            }
            self.updatePeers(state: state, presentationData: presentationData)
        }
    }
    
    private func updatePeers(state: GroupsInCommonState, presentationData: PresentationData) {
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
        let transaction = preparedTransition(from: self.currentEntries, to: entries, context: self.context, presentationData: presentationData, tintsText: self.animatesThemeChanges, avatarTheme: self.baseTheme?(), createGroup: { [weak self] in
            self?.openCreateGroup()
        }, openPeer: { [weak self] peer in
            self?.chatControllerInteraction.openPeer(peer, .default, nil, .default)
        }, openPeerContextAction: { [weak self] peer, node, gesture in
            self?.openPeerContextAction(false, peer, node, gesture)
        })
        self.currentEntries = entries
        self.enqueuedTransactions.append(transaction)
        self.dequeueTransaction()
    }
    
    private func openCreateGroup() {
        let controller = self.context.sharedContext.makeCreateGroupController(context: self.context, peerIds: [self.peerId], initialTitle: nil, mode: .generic, completion: nil)
        self.parentController?.push(controller)
    }
    
    private func dequeueTransaction() {
        guard let _ = self.currentParams, let transaction = self.enqueuedTransactions.first else {
            return
        }
        
        self.enqueuedTransactions.remove(at: 0)
        
        var options = ListViewDeleteAndInsertOptions()
        options.insert(.Synchronous)
        
        self.listNode.transaction(deleteIndices: transaction.deletions, insertIndicesAndItems: transaction.insertions, updateIndicesAndItems: transaction.updates, options: options, updateSizeAndInsets: nil, updateOpaqueState: nil, completion: { [weak self] _ in
            guard let strongSelf = self else {
                return
            }
            if !strongSelf.didSetReady {
                strongSelf.didSetReady = true
                strongSelf.ready.set(.single(true))
            }
        })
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

    private func updateListBackground(transition: ContainedViewLayoutTransition) {
        guard self.listNode.visibleSize.width != 0.0 else {
            return
        }

        var distanceToTop: CGFloat = -100.0
        var distanceToBottom: CGFloat = -100.0
        switch self.listNode.visibleContentOffset() {
        case let .known(topOffset):
            distanceToTop = -topOffset + self.listNode.insets.top
        default:
            break
        }
        switch self.listNode.visibleBottomContentOffset() {
        case let .known(bottomOffset):
            distanceToBottom = -bottomOffset + self.listNode.insets.bottom
        default:
            break
        }

        distanceToTop = max(-100.0, distanceToTop)
        distanceToBottom = max(-100.0, distanceToBottom)

        let listBackgroundFrame = CGRect(origin: CGPoint(x: 16.0, y: distanceToTop), size: CGSize(width: max(1.0, self.listNode.visibleSize.width - 16.0 * 2.0), height: max(1.0, self.listNode.visibleSize.height - distanceToBottom - distanceToTop)))
        let listMaskFrame = CGRect(origin: CGPoint(x: 0.0, y: listBackgroundFrame.minY - 2.0), size: CGSize(width: listBackgroundFrame.width + 16.0 * 2.0, height: listBackgroundFrame.height + 2.0 * 2.0))
        transition.updateFrame(view: self.listBackgroundView, frame: listBackgroundFrame)
        transition.updateFrame(view: self.listMaskView, frame: listMaskFrame)
        transition.updateFrame(view: self.islandView, frame: listBackgroundFrame)
    }

    public func findLoadedMessage(id: EngineMessage.Id) -> EngineMessage? {
        return nil
    }
    
    public func updateHiddenMedia() {
    }
    
    public func transferVelocity(_ velocity: CGFloat) {
        if velocity > 0.0 {
            self.listNode.transferVelocity(velocity)
        }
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
