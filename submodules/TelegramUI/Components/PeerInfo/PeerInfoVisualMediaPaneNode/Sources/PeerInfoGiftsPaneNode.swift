import AsyncDisplayKit
import UIKit
import Display
import ComponentFlow
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import PresentationDataUtils
import AccountContext
import ContextUI
import PhotoResources
import TelegramUIPreferences
import TelegramStringFormatting
import ItemListPeerItem
import ItemListPeerActionItem
import MergeLists
import ItemListUI
import ChatControllerInteraction
import MultilineTextComponent
import BalancedTextComponent
import Markdown
import PeerInfoPaneNode
import GiftItemComponent
import PlainButtonComponent
import GiftViewScreen
import GiftUnpinScreen
import ButtonComponent
import UndoUI
import CheckComponent
import LottieComponent
import ContextUI
import TabSelectorComponent
import BundleIconComponent
import EmojiTextAttachmentView
import TextFormat
import PromptUI
import CollectionTabItemComponent
import EdgeEffect
import AlertComponent
import CoreList

public final class PeerInfoGiftsPaneNode: ASDisplayNode, PeerInfoPaneNode, PeerInfoIslandPane {
    public enum GiftCollection: Equatable {
        case all
        case collection(Int32)
        case create
        
        init(rawValue: Int32) {
            switch rawValue {
            case 0:
                self = .all
            case -1:
                self = .create
            default:
                self = .collection(rawValue)
            }
        }
        
        public var rawValue: Int32 {
            switch self {
            case .all:
                return 0
            case .create:
                return -1
            case let .collection(id):
                return id
            }
        }
    }
    
    private let context: AccountContext
    private let peerId: EnginePeer.Id
    private let profileGiftsCollections: ProfileGiftsCollectionsContext
    private let profileGifts: ProfileGiftsContext
    private let canManage: Bool
    private let canGift: Bool
    private var peer: EnginePeer?
    private let initialGiftCollectionId: Int64?
    
    private var resultsAreEmpty = false
    public private(set) var isBottomPanelVisible = false
    
    private let chatControllerInteraction: ChatControllerInteraction
    
    public weak var parentController: ViewController? {
        didSet {
            self.giftsListView.parentController = self.parentController
        }
    }
    
    private let backgroundNode: ASDisplayNode
    /// v2: the page's colour (`PeerInfoIslandPane.updateIslandMaskColor`, the plain one while its tabs are pinned), which
    /// the pane's background and its bottom panel's edge take instead of the grouped one, so it has no background of its
    /// own on the page (the user, 2026-11-14: "fix the gifts section (it has its own background)"); nil: today's.
    private var pageColor: UIColor?
    /// Set once the pane container sends a page colour (`updateIslandMaskColor`: v2's, or the nil the container sends every
    /// new pane, today's screen included, whose only remaining use, Settings, has no tabs): the background then follows it
    /// through the layout's transition.
    private var receivesPageColor = false
    /// The gifts scroll on CoreList's engine (`.keyframe`), as the profile's other tabs: v2's page links it
    /// (`scrollEngine`), so a drag goes on from the page into the gifts and back, and a fling crosses the pin in one flight
    /// (the user, 2026-12-01: "The gifts profile v2 tab doesn't have the same global scroll as other tabs"). The content
    /// is in `engine.contentHost` (its bounds origin the offset at rest; a flight parks it at its destination): positions
    /// are read from `engine.presentedOffset`.
    private let engine: PhysicsScrollEngine
    /// Clips the content host to the pane, as the scroll view did.
    private let scrollContainerNode: ASDisplayNode
    /// The running flight's destination: its items are laid out ahead (`bindingBounds`).
    private var flightTargetOffset: CGFloat?
    /// Where the gifts were last laid out while the content moved on its own (`onScroll`).
    private var boundOffsetInMotion: CGFloat?
    /// The lock (`isScrollingLockedAtTop`, the page below the pin) as last applied (`applyScrollLock`).
    private var appliedLock = false
    /// The content's height and the viewport's, for the edges and the load-more check.
    private var contentHeight: CGFloat = 0.0

    public var scrollEngine: PhysicsScrollEngine? {
        return self.engine
    }
    private var giftsListView: GiftsListView
    
    private let tabSelector = ComponentView<Empty>()
    public private(set) var currentCollection: GiftCollection = .all
    
    private var panelEdgeEffectView: EdgeEffectView?
    private var panelContentContainer: UIView?
    private var panelButton: ComponentView<Empty>?
    private var panelCheck: ComponentView<Empty>?
        
    private var currentParams: (size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData)?
    
    private var theme: PresentationTheme?
    private let presentationDataPromise = Promise<PresentationData>()
    
    private var collectionsDisposable: Disposable?
    private var collections: [StarGiftCollection]?
    private var reorderedCollectionIds: [Int32]?
    private var isReordering = false
    
    private let ready = Promise<Bool>()
    private var didSetReady: Bool = false
    public var isReady: Signal<Bool, NoError> {
        return self.ready.get()
    }

    private let statusPromise = Promise<PeerInfoStatusData?>(nil)
    public var status: Signal<PeerInfoStatusData?, NoError> {
        self.statusPromise.get()
    }
    
    public var tabBarOffsetUpdated: ((ContainedViewLayoutTransition) -> Void)?
    public var tabBarOffset: CGFloat {
        return 0.0
    }
    
    public var giftsContext: ProfileGiftsContext {
        return self.giftsListView.profileGifts
    }
    
    public var openShareLink: ((String) -> Void)?
    
    private let collectionsMaxCount: Int
    
    public init(context: AccountContext, peerId: EnginePeer.Id, chatControllerInteraction: ChatControllerInteraction, profileGiftsCollections: ProfileGiftsCollectionsContext, profileGifts: ProfileGiftsContext, canManage: Bool, canGift: Bool, initialGiftCollectionId: Int64?) {
        self.context = context
        self.peerId = peerId
        self.chatControllerInteraction = chatControllerInteraction
        self.profileGiftsCollections = profileGiftsCollections
        self.profileGifts = profileGifts
        self.canManage = canManage
        self.canGift = canGift
        self.initialGiftCollectionId = initialGiftCollectionId
        
        if let value = context.currentAppConfiguration.with({ $0 }).data?["stargifts_collections_limit"] as? Double {
            self.collectionsMaxCount = Int(value)
        } else {
            self.collectionsMaxCount = 6
        }
        
        self.backgroundNode = ASDisplayNode()
        self.engine = PhysicsScrollEngine()
        self.engine.decelerationMode = .keyframe
        self.scrollContainerNode = ASDisplayNode()
        self.scrollContainerNode.clipsToBounds = true
        self.giftsListView = GiftsListView(context: context, peerId: peerId, profileGifts: profileGifts, giftsCollections: profileGiftsCollections, canSelect: false)
                
        super.init()
                
        self.addSubnode(self.backgroundNode)
        self.addSubnode(self.scrollContainerNode)
        
        self.statusPromise.set(self.giftsListView.status)
        self.ready.set(self.giftsListView.isReady)
        
        self.giftsListView.onContentUpdated = { [weak self] in
            guard let self else {
                return
            }
            if let params = self.currentParams {
                self.update(size: params.size, topInset: params.topInset, sideInset: params.sideInset, bottomInset: params.bottomInset, deviceMetrics: params.deviceMetrics, visibleHeight: params.visibleHeight, isScrollingLockedAtTop: params.isScrollingLockedAtTop, expandProgress: params.expandProgress, navigationHeight: params.navigationHeight, presentationData: params.presentationData, synchronous: true, transition: .immediate)
            }
        }
        self.giftsListView.contextAction = { [weak self] gift, view, gesture in
            guard let self else {
                return
            }
            self.contextAction(gift: gift, view: view, gesture: gesture)
        }
        self.giftsListView.displayUnpinScreen = { [weak self] gift, completion in
            guard let self else {
                return
            }
            self.displayUnpinScreen(gift: gift, completion: completion)
        }
        
        self.collectionsDisposable = (profileGiftsCollections.state
        |> deliverOnMainQueue).start(next: { [weak self] state in
            guard let self else {
                return
            }
            self.collections = state.collections
            self.updateScrolling(transition: .easeInOut(duration: 0.2))
        })
        
        if let initialGiftCollectionId {
            self.setCurrentCollection(collection: .collection(Int32(initialGiftCollectionId)))
        }
        
        let _ = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).start(next: { [weak self] peer in
            guard let self else {
                return
            }
            self.peer = peer
            self.updateScrolling(transition: .immediate)
        })
    }
    
    /// VoiceOver: the bottom panel ("Send Gift") sits at the pane's bottom edge, below the screen until the profile
    /// scrolls the pane up; it is read only while it is on screen.
    override public var accessibilityElements: [Any]? {
        get {
            guard var elements = super.accessibilityElements else {
                return nil
            }
            if let panelContentContainer = self.panelContentContainer, let window = self.view.window, !panelContentContainer.convert(panelContentContainer.bounds, to: window).intersects(window.bounds) {
                elements.removeAll(where: { ($0 as AnyObject) === panelContentContainer })
            }
            return elements
        } set(value) {
            super.accessibilityElements = value
        }
    }
    
    deinit {
        self.collectionsDisposable?.dispose()
        self.engine.tearDown()
    }

    /// Off screen nothing moves: a flight (the chain's as well, which stops with it).
    public override func didExitHierarchy() {
        super.didExitHierarchy()
        if self.engine.isMoving {
            self.engine.haltMotionInPlace()
        }
    }
        
    public override func didLoad() {
        super.didLoad()
        
        self.scrollContainerNode.view.addSubview(self.engine.contentHost)
        self.engine.onScroll = { [weak self] offset in
            guard let self else {
                return
            }
            // A flight reports every tick, and the list lays out every gift in its window on each pass: while the content
            // moves on its own the window reaches a screen either side (`bindingBounds`), so a pass every quarter screen
            // keeps ahead of it (every tick, the flights dropped to about 50 fps on the simulator).
            if self.engine.isMoving, let boundOffset = self.boundOffsetInMotion, let params = self.currentParams, abs(offset - boundOffset) < params.size.height * 0.25 {
                return
            }
            self.boundOffsetInMotion = self.engine.isMoving ? offset : nil
            self.updateScrolling(interactive: true, transition: .immediate)
        }
        self.engine.onWillBeginDragging = { [weak self] in
            guard let self else {
                return
            }
            cancelContextGestures(view: self.engine.contentHost)
        }
        self.engine.onFlightChanged = { [weak self] flight in
            guard let self else {
                return
            }
            self.flightTargetOffset = flight?.timeline.finalState.first
            self.boundOffsetInMotion = nil
            // The destination's gifts now: the render server presents the content ahead of the main thread.
            self.updateScrolling(transition: .immediate)
        }
        self.engine.onDidEndDecelerating = { [weak self] in
            self?.boundOffsetInMotion = nil
            self?.updateScrolling(transition: .immediate)
        }
        self.engine.onChainMembershipChanged = { [weak self] in
            // The lock may have been applied before the page linked the tab.
            guard let self, let params = self.currentParams else {
                return
            }
            self.applyScrollLock(isLocked: params.isScrollingLockedAtTop)
        }
        // The gift tiles are buttons, tracking from touch-down: a drag that starts on one scrolls the gifts, as it did
        // the scroll view the tab had until 2026-12-01 (and as profile v2's page lets its pan begin over controls).
        // Without this, a drag on a tile scrolled nothing in today's profile screen once the tab was pinned.
        self.engine.panBeginsOverControls = true
        // Content that fits does not drag, as the scroll view without `alwaysBounceVertical`.
        self.engine.panShouldBegin = { [weak self] _ in
            guard let self, let params = self.currentParams else {
                return true
            }
            return self.contentHeight > params.size.height + 0.5
        }
        
        if let tabSelectorView = self.tabSelector.view {
            self.engine.contentHost.insertSubview(self.giftsListView, aboveSubview: tabSelectorView)
        } else {
            self.engine.contentHost.insertSubview(self.giftsListView, at: 0)
        }
    }
    
    private func item(at point: CGPoint) -> (AnyHashable, ComponentView<Empty>)? {
        return self.giftsListView.item(at: self.giftsListView.convert(point, from: self.view))
    }
    
    public func createCollection(gifts: [ProfileGiftsContext.State.StarGift] = []) {
        guard let params = self.currentParams else {
            return
        }
        if let collections = self.collections, collections.count >= self.collectionsMaxCount {
            let alertController = textAlertController(context: self.context, title: params.presentationData.strings.PeerInfo_Gifts_CollectionLimitReached_Title, text: params.presentationData.strings.PeerInfo_Gifts_CollectionLimitReached_Text, actions: [TextAlertAction(type: .defaultAction, title: params.presentationData.strings.Common_OK, action: {})])
            self.parentController?.present(alertController, in: .window(.root))
            return
        }
        
        let promptController = promptController(context: self.context, updatedPresentationData: nil, text: params.presentationData.strings.PeerInfo_Gifts_CreateCollection_Title, titleFont: .bold, subtitle: params.presentationData.strings.PeerInfo_Gifts_CreateCollection_Text, value: "", placeholder: params.presentationData.strings.PeerInfo_Gifts_CreateCollection_Placeholder, characterLimit: 12, displayCharacterLimit: true, apply: { [weak self] value in
            guard let self, let value else {
                return
            }
            let _ = self.profileGiftsCollections.createCollection(title: value, starGifts: gifts).start(next: { [weak self] collection in
                guard let self else {
                    return
                }
                if let collection {
                    self.setCurrentCollection(collection: .collection(collection.id))
                    
                    if let tabSelectorView = self.tabSelector.view as? TabSelectorComponent.View {
                        tabSelectorView.scrollToEnd()
                    }
                }
            })
        })
        self.parentController?.present(promptController, in: .window(.root))
    }
    
    public func deleteCollection(id: Int32) {
        guard let params = self.currentParams else {
            return
        }
        let presentationData = params.presentationData
        let alertController = AlertScreen(
            text: presentationData.strings.PeerInfo_Gifts_RemoveCollectionConfirmation,
            actions: [
                .init(title: presentationData.strings.Common_Cancel),
                .init(title: presentationData.strings.PeerInfo_Gifts_RemoveCollectionAction, type: .defaultDestructive, action: { [weak self] in
                    self?.setCurrentCollection(collection: .all)
                    let _ = self?.profileGiftsCollections.deleteCollection(id: id).start()
                    
                    if let tabSelectorView = self?.tabSelector.view as? TabSelectorComponent.View {
                        tabSelectorView.scrollToStart()
                    }
                })
            ],
            updatedPresentationData: (initial: presentationData, signal: .single(presentationData))
        )
        self.parentController?.present(alertController, in: .window(.root))
    }
    
    public func addGiftsToCollection(id: Int32) {
        var collectionGiftsMaxCount: Int32 = 1000
        if let value = self.context.currentAppConfiguration.with({ $0 }).data?["stargifts_collection_gifts_limit"] as? Double {
            collectionGiftsMaxCount = Int32(value)
        }
        var remainingCount = collectionGiftsMaxCount
        if let currentCount = self.giftsListView.profileGifts.currentState?.count {
            remainingCount = max(0, collectionGiftsMaxCount - currentCount)
        }
        let screen = AddGiftsScreen(context: self.context, peerId: self.peerId, collectionId: id, remainingCount: remainingCount, completion: { [weak self] gifts in
            guard let self else {
                return
            }
            let _ = self.profileGiftsCollections.addGifts(id: id, gifts: gifts).start()
        })
        self.parentController?.push(screen)
    }
    
    public func renameCollection(id: Int32) {
        guard let params = self.currentParams, let collection = self.collections?.first(where: { $0.id == id }) else {
            return
        }
        
        let promptController = promptController(context: self.context, updatedPresentationData: nil, text: params.presentationData.strings.PeerInfo_Gifts_RenameCollection_Title, titleFont: .bold, value: collection.title, placeholder: params.presentationData.strings.PeerInfo_Gifts_CreateCollection_Placeholder, characterLimit: 12, displayCharacterLimit: true, apply: { [weak self] value in
            guard let self, let value else {
                return
            }
            let _ = self.profileGiftsCollections.renameCollection(id: id, title: value).start()
        })
        self.parentController?.present(promptController, in: .window(.root))
    }
    
    public func beginReordering() {
        self.giftsListView.beginReordering()
    }
    
    public func endReordering() {
        self.giftsListView.endReordering()
    }
    
    public func updateIsReordering(isReordering: Bool, animated: Bool) {
        if self.isReordering != isReordering {
            self.isReordering = isReordering
            
            if let collections = self.collections {
                if isReordering {
                    var collectionIds: [Int32] = []
                    for collection in collections {
                        collectionIds.append(collection.id)
                    }
                    self.reorderedCollectionIds = collectionIds
                } else if let reorderedCollectionIds = self.reorderedCollectionIds {
                    let _ = self.profileGiftsCollections.reorderCollections(order: reorderedCollectionIds).start()
                    Queue.mainQueue().after(1.0, {
                        self.reorderedCollectionIds = nil
                    })
                }
            }
         
            self.giftsListView.updateIsReordering(isReordering: isReordering, animated: animated)
            self.updateScrolling(transition: .easeInOut(duration: 0.2))
        }
    }
    
    public func ensureMessageIsVisible(id: EngineMessage.Id) {
    }
    
    /// False at the top, so the page's scroll to top goes on to unpin it (it returned true always, and the status bar's
    /// tap never brought a pinned Gifts tab down).
    public func scrollToTop() -> Bool {
        let offset = self.engine.presentedOffset
        if offset <= 0.5 && !self.engine.isMoving {
            return false
        }
        if self.view.window == nil {
            self.engine.haltMotionInPlace()
            self.engine.setOffset(0.0)
        } else {
            self.engine.play(.scroll(target: 0.0))
        }
        return true
    }

    /// Where the gifts are laid out: the viewport on screen, a screen either side while the content moves, and a flight's
    /// destination (`extra`).
    private func bindingBounds(size: CGSize) -> (visible: CGRect, extra: CGRect?) {
        let viewport = CGRect(origin: CGPoint(x: 0.0, y: self.engine.presentedOffset), size: size)
        if self.engine.isMoving || self.flightTargetOffset != nil {
            let extra = self.flightTargetOffset.flatMap { $0.isFinite ? CGRect(origin: CGPoint(x: 0.0, y: $0), size: size).insetBy(dx: 0.0, dy: -10.0) : nil }
            return (viewport.insetBy(dx: 0.0, dy: -size.height), extra)
        }
        return (viewport.insetBy(dx: 0.0, dy: -10.0), nil)
    }

    /// The pane container's lock by the chain's rule (`scrollChainLockDecision`, the other tabs'): unchained, the gifts
    /// back at their top with their scrolling off; chained, the chain keeps them at their top below the pin, and the lock
    /// returns gifts left scrolled only as it begins at rest.
    private func applyScrollLock(isLocked: Bool) {
        let lockBegan = isLocked && !self.appliedLock
        self.appliedLock = isLocked
        let isAtTop = self.engine.offset <= 0.5
        let decision = scrollChainLockDecision(isLocked: isLocked, lockBegan: lockBegan, isChained: self.engine.isChainedTrailer, isMoving: self.engine.isMoving, isAtTop: isAtTop)
        if decision.returnsToTop {
            self.engine.haltMotionInPlace()
            self.engine.setOffset(0.0)
        }
        let isEnabled = !decision.blocksScroll
        // Written on a change only: writing `false` halts the engine's motion.
        if self.engine.isScrollEnabled != isEnabled {
            self.engine.isScrollEnabled = isEnabled
        }
    }
    
    private func displayUnpinScreen(gift: ProfileGiftsContext.State.StarGift, completion: (() -> Void)? = nil) {
        guard let pinnedGifts = self.profileGifts.currentState?.gifts.filter({ $0.pinnedToTop }), let presentationData = self.currentParams?.presentationData else {
            return
        }
        let controller = GiftUnpinScreen(
            context: self.context,
            gift: gift,
            pinnedGifts: pinnedGifts,
            completion: { [weak self] unpinnedReference in
                guard let self else {
                    return
                }
                completion?()
                
                var replacingTitle = ""
                for gift in pinnedGifts {
                    if gift.reference == unpinnedReference, case let .unique(uniqueGift) = gift.gift {
                        replacingTitle = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"
                    }
                }
                
                var updatedPinnedGifts = self.giftsListView.pinnedReferences
                if let index = updatedPinnedGifts.firstIndex(of: unpinnedReference), let reference = gift.reference {
                    updatedPinnedGifts[index] = reference
                }
                self.profileGifts.updatePinnedToTopStarGifts(references: updatedPinnedGifts)
                
                var title = ""
                if case let .unique(uniqueGift) = gift.gift {
                    title = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"
                }
                                                       
                let _ = self.scrollToTop()
                Queue.mainQueue().after(0.35) {
                    let toastTitle = presentationData.strings.PeerInfo_Gifts_ToastPinned_TitleNew(title).string
                    let toastText = presentationData.strings.PeerInfo_Gifts_ToastPinned_ReplacingText(replacingTitle).string
                    self.parentController?.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: "anim_toastpin", scale: 0.06, colors: [:], title: toastTitle, text: toastText, customUndoText: nil, timeout: 5), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                }
            }
        )
        self.parentController?.push(controller)
    }
    
    func setCurrentCollection(collection: GiftCollection) {
        guard self.currentCollection != collection else {
            return
        }
        var animateRight = false
        if case let .collection(currentId) = self.currentCollection {
            if case let .collection(nextId) = collection {
                if let currentIndex = self.collections?.firstIndex(where: { $0.id == currentId }), let nextIndex = self.collections?.firstIndex(where: { $0.id == nextId }) {
                    animateRight = nextIndex > currentIndex
                }
            }
        } else {
            animateRight = true
        }

        let previousGiftsListView = self.giftsListView
        
        let profileGifts: ProfileGiftsContext
        switch collection {
        case let .collection(id):
            profileGifts = self.profileGiftsCollections.giftsContextForCollection(id: id)
        default:
            profileGifts = self.profileGifts
        }
        if case .ready = profileGifts.currentState?.dataState {
            profileGifts.reload()
        }

        self.giftsListView = GiftsListView(context: self.context, peerId: self.peerId, profileGifts: profileGifts, giftsCollections: self.profileGiftsCollections, canSelect: false)
        self.giftsListView.pageColor = self.pageColor
        self.giftsListView.tintsColors = self.followsLookSwitch
        self.giftsListView.baseTheme = self.baseTheme
        self.giftsListView.addToCollection = { [weak self] in
            guard let self else {
                return
            }
            if case let .collection(id) = collection {
                self.addGiftsToCollection(id: id)
            }
        }
        self.giftsListView.onContentUpdated = { [weak self] in
            guard let self else {
                return
            }
            if case .collection = collection {
                self.resultsAreEmpty = self.giftsListView.resultsAreEmpty
            } else {
                self.resultsAreEmpty = false
            }
            if let params = self.currentParams {
                self.update(size: params.size, topInset: params.topInset, sideInset: params.sideInset, bottomInset: params.bottomInset, deviceMetrics: params.deviceMetrics, visibleHeight: params.visibleHeight, isScrollingLockedAtTop: params.isScrollingLockedAtTop, expandProgress: params.expandProgress, navigationHeight: params.navigationHeight, presentationData: params.presentationData, synchronous: true, transition: .immediate)
            }
        }
        self.giftsListView.displayUnpinScreen = { [weak self] gift, completion in
            guard let self else {
                return
            }
            self.displayUnpinScreen(gift: gift, completion: completion)
        }
        self.giftsListView.contextAction = { [weak self] gift, view, gesture in
            guard let self else {
                return
            }
            self.contextAction(gift: gift, view: view, gesture: gesture)
        }
        self.giftsListView.parentController = self.parentController
        self.giftsListView.frame = previousGiftsListView.frame
                                        
        self.engine.contentHost.insertSubview(self.giftsListView, aboveSubview: previousGiftsListView)
        
        let multiplier = animateRight ? 1.0 : -1.0
        
        previousGiftsListView.layer.animatePosition(from: .zero, to: CGPoint(x: previousGiftsListView.frame.width * multiplier * -1.0, y: 0.0), duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, additive: true, completion: { _ in
            previousGiftsListView.removeFromSuperview()
        })
        self.giftsListView.layer.animatePosition(from: CGPoint(x: previousGiftsListView.frame.width * multiplier, y: 0.0), to: .zero, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring, additive: true)
        
        self.currentCollection = collection
        self.updateScrolling(transition: .spring(duration: 0.25))
        
        if let params = self.currentParams {
            let binding = self.bindingBounds(size: params.size)
            let _ = self.giftsListView.update(size: params.size, sideInset: params.sideInset, bottomInset: params.bottomInset, deviceMetrics: params.deviceMetrics, visibleHeight: params.visibleHeight - self.frame.minY, isScrollingLockedAtTop: params.isScrollingLockedAtTop, expandProgress: params.expandProgress, presentationData: params.presentationData, synchronous: true, visibleBounds: binding.visible, extraVisibleBounds: binding.extra, transition: .immediate)
        }
    }
    
    func openCollectionContextMenu(id: Int32, sourceNode: ASDisplayNode, gesture: ContextGesture?) {
        guard let params = self.currentParams, let sourceNode = sourceNode as? ContextExtractedContentContainingNode else {
            return
        }
        
        var canEditCollections = false
        if self.peerId == self.context.account.peerId || self.canManage {
            canEditCollections = true
        }
        
        var items: [ContextMenuItem] = []
        
        if canEditCollections {
            items.append(.action(ContextMenuActionItem(text: params.presentationData.strings.PeerInfo_Gifts_AddGifts, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Peer Info/Gifts/AddGift"), color: theme.actionSheet.primaryTextColor)
            }, action: { [weak self] _, f in
                guard let self else {
                    return
                }
                f(.default)
                
                self.setCurrentCollection(collection: .collection(id))
                self.addGiftsToCollection(id: id)
            })))
            
            items.append(.action(ContextMenuActionItem(text: params.presentationData.strings.PeerInfo_Gifts_RenameCollection, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Edit"), color: theme.actionSheet.primaryTextColor)
            }, action: { [weak self] _, f in
                guard let self else {
                    return
                }
                f(.default)
                
                Queue.mainQueue().after(0.15) {
                    self.renameCollection(id: id)
                }
            })))
        }

        if let peer = self.peer, let addressName = peer.addressName, !addressName.isEmpty {
            items.append(.action(ContextMenuActionItem(text: params.presentationData.strings.PeerInfo_Gifts_ShareCollection, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.actionSheet.primaryTextColor)
            }, action: { [weak self] _, f in
                guard let self else {
                    return
                }
                f(.default)
                
                self.openShareLink?("https://t.me/\(addressName)/c/\(id)")
            })))
        }
        
        if canEditCollections {
            items.append(.action(ContextMenuActionItem(text: params.presentationData.strings.PeerInfo_Gifts_Reorder, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReorderItems"), color: theme.actionSheet.primaryTextColor)
            }, action: { [weak self] c, f in
                c?.dismiss(completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.beginReordering()
                })
            })))
            
            items.append(.action(ContextMenuActionItem(text: params.presentationData.strings.PeerInfo_Gifts_DeleteCollection, textColor: .destructive, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Delete"), color: theme.contextMenu.destructiveColor)
            }, action: { [weak self] _, f in
                guard let self else {
                    return
                }
                f(.default)
                
                Queue.mainQueue().after(0.15) {
                    self.deleteCollection(id: id)
                }
            })))
        }
        
        let contextController = makeContextController(
            presentationData: params.presentationData,
            source: .extracted(GiftsExtractedContentSource(sourceNode: sourceNode)),
            items: .single(ContextController.Items(content: .list(items))),
            recognizer: nil,
            gesture: gesture
        )
        self.parentController?.presentInGlobalOverlay(contextController)
    }
    
    func updateScrolling(interactive: Bool = false, transition: ComponentTransition) {
        if let params = self.currentParams {
            let binding = self.bindingBounds(size: params.size)
                
            var topInset: CGFloat = params.topInset
            
            var canEditCollections = false
            if self.peerId == self.context.account.peerId || self.canManage {
                canEditCollections = true
            }
            var canShare = false
            if let peer = self.peer, let addressName = peer.addressName, !addressName.isEmpty {
                canShare = true
            }
            
            let hasNonEmptyCollections = self.collections?.contains(where: { $0.count > 0 }) ?? false
            if let collections = self.collections, !collections.isEmpty && (hasNonEmptyCollections || canEditCollections) {
                var tabSelectorItems: [TabSelectorComponent.Item] = []
                tabSelectorItems.append(TabSelectorComponent.Item(
                    id: AnyHashable(GiftCollection.all.rawValue),
                    title: params.presentationData.strings.PeerInfo_Gifts_Collections_All
                ))
                                
                var effectiveCollections: [StarGiftCollection] = collections
                if let reorderedCollectionIds = self.reorderedCollectionIds {
                    var collectionMap: [Int32: StarGiftCollection] = [:]
                    for collection in collections {
                        collectionMap[collection.id] = collection
                    }
                    var reorderedCollections: [StarGiftCollection] = []
                    for id in reorderedCollectionIds {
                        if let collection = collectionMap[id] {
                            reorderedCollections.append(collection)
                        }
                    }
                    effectiveCollections = reorderedCollections
                }
                
                for collection in effectiveCollections {
                    if !canEditCollections && collection.count == 0 {
                        continue
                    }
                    tabSelectorItems.append(TabSelectorComponent.Item(
                        id: AnyHashable(GiftCollection.collection(collection.id).rawValue),
                        content: .component(AnyComponent(
                            CollectionTabItemComponent(
                                context: self.context,
                                icon: collection.icon.flatMap { .collection($0) },
                                title: collection.title,
                                theme: params.presentationData.theme
                            )
                        )),
                        isReorderable: collections.count > 1,
                        contextAction: canEditCollections || canShare ? { [weak self] sourceNode, gesture in
                            guard let self else {
                                return
                            }
                            self.openCollectionContextMenu(id: collection.id, sourceNode: sourceNode, gesture: gesture)
                        } : nil,
                        contextAccessibilityLabel: params.presentationData.strings.Common_More
                    ))
                }
                        
                if canEditCollections {
                    tabSelectorItems.append(TabSelectorComponent.Item(
                        id: AnyHashable(GiftCollection.create.rawValue),
                        content: .component(AnyComponent(
                            CollectionTabItemComponent(
                                context: self.context,
                                icon: .add,
                                title: params.presentationData.strings.PeerInfo_Gifts_Collections_Add,
                                theme: params.presentationData.theme
                            )
                        )),
                        isReorderable: false
                    ))
                }
                
                let tabSelectorSize = self.tabSelector.update(
                    transition: transition,
                    component: AnyComponent(TabSelectorComponent(
                        context: self.context,
                        colors: TabSelectorComponent.Colors(
                            foreground: params.presentationData.theme.list.itemPrimaryTextColor,
                            selection: params.presentationData.theme.list.itemSecondaryTextColor.withMultipliedAlpha(0.15),
                            simple: true
                        ),
                        theme: params.presentationData.theme,
                        customLayout: TabSelectorComponent.CustomLayout(
                            font: Font.medium(15.0),
                            spacing: 2.0,
                            height: 44.0 - 5.0 * 2.0
                        ),
                        items: tabSelectorItems,
                        selectedId: AnyHashable(self.currentCollection.rawValue),
                        reorderItem: self.isReordering ? { [weak self] fromId, toId in
                            guard let self, var reorderedCollectionIds = self.reorderedCollectionIds else {
                                return
                            }
                            guard let sourceId = fromId.base as? Int32 else {
                                return
                            }
                            guard let targetId = toId.base as? Int32 else {
                                return
                            }
                            guard let sourceIndex = reorderedCollectionIds.firstIndex(of: sourceId), let targetIndex = reorderedCollectionIds.firstIndex(of: targetId) else {
                                return
                            }
                            reorderedCollectionIds[sourceIndex] = targetId
                            reorderedCollectionIds[targetIndex] = sourceId
                            self.reorderedCollectionIds = reorderedCollectionIds
                                
                            self.updateScrolling(transition: .easeInOut(duration: 0.2))
                        } : nil,
                        setSelectedId: { [weak self] id in
                            guard let self, let idValue = id.base as? Int32 else {
                                return
                            }
                            
                            let giftCollection = GiftCollection(rawValue: idValue)
                            if case .create = giftCollection {
                                self.createCollection()
                            } else {
                                self.setCurrentCollection(collection: giftCollection)
                            }
                        },
                        // v2's look switch: the chips' colours animate (no snap).
                        tintsColors: self.followsLookSwitch
                    )),
                    environment: {},
                    containerSize: CGSize(width: params.size.width - 14.0 * 2.0, height: 44.0)
                )
                if let tabSelectorView = self.tabSelector.view {
                    if tabSelectorView.superview == nil {
                        tabSelectorView.alpha = 1.0
                        self.engine.contentHost.insertSubview(tabSelectorView, at: 0)
                        
                        if !transition.animation.isImmediate {
                            tabSelectorView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                        }
                    }
                    transition.setFrame(view: tabSelectorView, frame: CGRect(origin: CGPoint(x: floor((params.size.width - tabSelectorSize.width) / 2.0), y: topInset), size: tabSelectorSize))
                    
                    topInset += tabSelectorSize.height + 15.0
                }
            } else if let tabSelectorView = self.tabSelector.view {
                tabSelectorView.alpha = 0.0
                tabSelectorView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, completion: { _ in
                    tabSelectorView.removeFromSuperview()
                })
            }
            
            var contentHeight = self.giftsListView.updateScrolling(topInset: topInset, visibleBounds: binding.visible, extraVisibleBounds: binding.extra, transition: transition)
            
            let size = params.size
            let sideInset = params.sideInset
            let bottomInset = params.bottomInset
            let presentationData = params.presentationData
          
            self.theme = presentationData.theme
            
            let panelEdgeEffectView: EdgeEffectView
            let panelContentContainer: UIView
            
            var panelVisibility = params.expandProgress < 1.0 ? 0.0 : 1.0
            if !self.canGift || self.resultsAreEmpty {
                panelVisibility = 0.0
            }
            self.isBottomPanelVisible = panelVisibility > 0.0
            
            if let current = self.panelContentContainer {
                panelContentContainer = current
            } else {
                panelContentContainer = UIView()
                self.view.addSubview(panelContentContainer)
                self.panelContentContainer = panelContentContainer
            }
            
            let panelTransition: ComponentTransition = .immediate
            if let current = self.panelEdgeEffectView {
                panelEdgeEffectView = current
            } else {
                panelEdgeEffectView = EdgeEffectView()
                panelContentContainer.addSubview(panelEdgeEffectView)
                self.panelEdgeEffectView = panelEdgeEffectView
            }
                    
            let panelButton: ComponentView<Empty>
            if let current = self.panelButton {
                panelButton = current
            } else {
                panelButton = ComponentView<Empty>()
                self.panelButton = panelButton
            }
            
            let buttonInsets = ContainerViewLayout.concentricInsets(bottomInset: params.bottomInset, innerDiameter: 52.0 * 0.5, sideInset: sideInset + 30.0)
            
            let buttonTitle: String
            var buttonIconName: String?
            if self.peerId == self.context.account.peerId {
                if case .all = self.currentCollection {
                    buttonTitle = params.presentationData.strings.PeerInfo_Gifts_Send
                } else {
                    buttonTitle = params.presentationData.strings.PeerInfo_Gifts_AddGiftsButton
                    buttonIconName = "Item List/AddItemIcon"
                }
            } else {
                buttonTitle = params.presentationData.strings.PeerInfo_Gifts_SendGift
            }
            
            let buttonAttributedString = NSAttributedString(string: buttonTitle, font: Font.semibold(17.0), textColor: presentationData.theme.list.itemCheckColors.foregroundColor, paragraphAlignment: .center)
            var buttonTitleContent: AnyComponent<Empty> = AnyComponent(MultilineTextComponent(text: .plain(buttonAttributedString)))
            if let buttonIconName {
                buttonTitleContent = AnyComponent(HStack([
                    AnyComponentWithIdentity(id: "_icon", component: AnyComponent(BundleIconComponent(
                        name: buttonIconName,
                        tintColor: presentationData.theme.list.itemCheckColors.foregroundColor,
                        maxSize: CGSize(width: 18.0, height: 18.0)
                    ))),
                    AnyComponentWithIdentity(id: "_title", component: buttonTitleContent)
                ], spacing: 7.0))
            }
            
            let panelButtonSize = panelButton.update(
                transition: transition,
                component: AnyComponent(
                    ButtonComponent(
                        background: ButtonComponent.Background(
                            style: .glass,
                            color: presentationData.theme.list.itemCheckColors.fillColor,
                            foreground: presentationData.theme.list.itemCheckColors.foregroundColor,
                            pressedColor: presentationData.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.8)
                        ),
                        content: AnyComponentWithIdentity(
                            id: AnyHashable(buttonTitle),
                            component: buttonTitleContent
                        ),
                        isEnabled: true,
                        action: { [weak self] in
                            self?.buttonPressed()
                        }
                    )
                ),
                environment: {},
                containerSize: CGSize(width: size.width - buttonInsets.left * 2.0, height: 52.0)
            )
            
            var scrollOffset: CGFloat = max(0.0, size.height - params.visibleHeight)
            
            let effectiveBottomInset = max(buttonInsets.bottom, bottomInset)
            let bottomPanelHeight = effectiveBottomInset + panelButtonSize.height + 8.0
            if params.visibleHeight < 110.0 {
                scrollOffset -= bottomPanelHeight
            }
            
            if let panelButtonView = panelButton.view {
                if panelButtonView.superview == nil {
                    panelContentContainer.addSubview(panelButtonView)
                }
                panelButtonView.frame = CGRect(origin: CGPoint(x: buttonInsets.left, y: 8.0), size: panelButtonSize)
            }
            
            panelTransition.setFrame(view: panelContentContainer, frame: CGRect(origin: CGPoint(x: 0.0, y: size.height - bottomPanelHeight), size: CGSize(width: size.width, height: bottomPanelHeight)))
            
            if self.canManage {
                let panelCheck: ComponentView<Empty>
                if let current = self.panelCheck {
                    panelCheck = current
                } else {
                    panelCheck = ComponentView<Empty>()
                    self.panelCheck = panelCheck
                }
                let checkTheme = CheckComponent.Theme(
                    backgroundColor: presentationData.theme.list.itemCheckColors.fillColor,
                    strokeColor: presentationData.theme.list.itemCheckColors.foregroundColor,
                    borderColor: presentationData.theme.list.itemCheckColors.strokeColor,
                    overlayBorder: false,
                    hasInset: false,
                    hasShadow: false
                )
                
                let panelCheckSize = panelCheck.update(
                    transition: .immediate,
                    component: AnyComponent(
                        PlainButtonComponent(
                            content: AnyComponent(HStack([
                                AnyComponentWithIdentity(id: AnyHashable(0), component: AnyComponent(CheckComponent(
                                    theme: checkTheme,
                                    size: CGSize(width: 22.0, height: 22.0),
                                    selected: self.profileGifts.currentState?.notificationsEnabled ?? false
                                ))),
                                AnyComponentWithIdentity(id: AnyHashable(1), component: AnyComponent(MultilineTextComponent(
                                    text: .plain(NSAttributedString(string: presentationData.strings.PeerInfo_Gifts_ChannelNotify, font: Font.regular(17.0), textColor: presentationData.theme.list.itemPrimaryTextColor))
                                )))
                            ],
                            spacing: 16.0
                            )),
                            effectAlignment: .center,
                            action: { [weak self] in
                                guard let self, let currentState = self.profileGifts.currentState else {
                                    return
                                }
                                let enabled = !(currentState.notificationsEnabled ?? false)
                                self.profileGifts.toggleStarGiftsNotifications(enabled: enabled)
                                
                                let animation = enabled ? "anim_profileunmute" : "anim_profilemute"
                                let text = enabled ? presentationData.strings.PeerInfo_Gifts_ChannelNotifyTooltip : presentationData.strings.PeerInfo_Gifts_ChannelNotifyDisabledTooltip
                                
                                let controller = UndoOverlayController(
                                    presentationData: presentationData,
                                    content: .universal(animation: animation, scale: 0.075, colors: ["__allcolors__": UIColor.white], title: nil, text: text, customUndoText: nil, timeout: nil),
                                    appearance: UndoOverlayController.Appearance(bottomInset: 53.0),
                                    action: { _ in return true }
                                )
                                self.chatControllerInteraction.presentController(controller, nil)
                              
                                self.updateScrolling(transition: .immediate)
                            },
                            animateAlpha: false,
                            animateScale: false
                        )
                    ),
                    environment: {},
                    containerSize: panelButtonSize
                )
                if let panelCheckView = panelCheck.view {
                    if panelCheckView.superview == nil {
                        panelContentContainer.addSubview(panelCheckView)
                    }
                    panelCheckView.frame = CGRect(origin: CGPoint(x: floor((size.width - panelCheckSize.width) / 2.0), y: 16.0 + 16.0), size: panelCheckSize)
                }
                if let panelButtonView = panelButton.view {
                    panelButtonView.isHidden = true
                }
            }
            
            let edgeEffectFrame = CGRect(x: 0.0, y: 0.0, width: size.width, height: bottomPanelHeight)
            panelTransition.setFrame(view: panelEdgeEffectView, frame: edgeEffectFrame)
            // v2's page colour reaches the edge in `update`, by the pane background's rule and with its transition (a look
            // switch set it at once here); this sets it only as the edge is made.
            let edgeContent: UIColor? = (self.receivesPageColor && panelEdgeEffectView.colorLayer.backgroundColor != nil) ? nil : (self.pageColor ?? presentationData.theme.list.blocksBackgroundColor)
            panelEdgeEffectView.update(content: edgeContent, blur: false, rect: edgeEffectFrame, edge: .bottom, edgeSize: 40.0, transition: panelTransition)
            
            ComponentTransition.spring(duration: 0.4).setSublayerTransform(view: panelContentContainer, transform: CATransform3DMakeTranslation(0.0, bottomPanelHeight * (1.0 - panelVisibility), 0.0))
            
            contentHeight += bottomPanelHeight
            contentHeight += params.bottomInset
            
            if self.contentHeight != contentHeight {
                self.contentHeight = contentHeight
                let maxOffset = max(0.0, contentHeight - params.size.height)
                self.engine.setEdges(min: 0.0, max: maxOffset)
                // Content that shrank (a collection switch) brings a resting offset back inside it, as the scroll view did.
                if !self.engine.isMoving && self.engine.offset > maxOffset + 0.5 {
                    self.engine.setOffset(maxOffset)
                }
            }
        }
        
        let viewportHeight = self.currentParams?.size.height ?? 0.0
        let leadingOffset = max(self.engine.presentedOffset, self.flightTargetOffset ?? -CGFloat.greatestFiniteMagnitude)
        let bottomContentOffset = max(0.0, self.contentHeight - leadingOffset - viewportHeight)
        if bottomContentOffset < 200.0 {
            Queue.mainQueue().justDispatch {
                self.giftsListView.loadMore()
            }
        }
    }
        
    @objc private func buttonPressed() {
        if self.peerId == self.context.account.peerId || self.canManage {
            if case let .collection(id) = self.currentCollection {
                self.addGiftsToCollection(id: id)
            } else {
                let _ = (self.context.account.stateManager.contactBirthdays
                         |> take(1)
                         |> deliverOnMainQueue).start(next: { [weak self] birthdays in
                    guard let self else {
                        return
                    }
                    let controller = self.context.sharedContext.makePremiumGiftController(context: self.context, source: .settings(birthdays), completion: nil)
                    controller.navigationPresentation = .modal
                    self.chatControllerInteraction.navigationController()?.pushViewController(controller)
                })
            }
        } else {
            self.chatControllerInteraction.sendGift(self.peerId)
        }
    }
    
    private func contextAction(gift: ProfileGiftsContext.State.StarGift, view: UIView, gesture: ContextGesture) {
        guard let currentParams = self.currentParams else {
            return
        }
        let presentationData = currentParams.presentationData
        let strings = presentationData.strings
        
        let canManage = self.peerId == self.context.account.peerId || self.canManage
        var canReorder = false
        if case .all = self.currentCollection, let currentState = self.profileGifts.currentState {
            if case .All = currentState.filter {
                for gift in currentState.gifts {
                    if gift.pinnedToTop {
                        canReorder = true
                        break
                    }
                }
            }
        } else {
            canReorder = true
        }
        
        let profileGifts: ProfileGiftsContext
        switch self.currentCollection {
        case let .collection(id):
            profileGifts = self.profileGiftsCollections.giftsContextForCollection(id: id)
        default:
            profileGifts = self.profileGifts
        }
        
        var items: [ContextMenuItem] = []
        if canManage {
            items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_AddToCollection, textLayout: .twoLinesMax, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Peer Info/Gifts/AddToCollection"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                var subItems: [ContextMenuItem] = []
                
                subItems.append(.action(ContextMenuActionItem(text: strings.Common_Back, textColor: .primary, icon: { theme in
                    return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Back"), color: theme.actionSheet.primaryTextColor)
                }, iconSource: nil, iconPosition: .left, action: { c, _ in
                    c?.popItems()
                })))
                
                subItems.append(.separator)
                
                subItems.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_NewCollection, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Peer Info/Gifts/AddCollection"), color: theme.contextMenu.primaryColor) }, iconPosition: .left, action: { [weak self] c, f in
                    f(.default)
                    
                    self?.createCollection(gifts: [gift])
                })))
                
                var entityFiles: [Int64: TelegramMediaFile] = [:]
                
                if let collections = self?.collections {
                    for collection in collections {
                        if let file = collection.icon {
                            entityFiles[file.fileId.id] = file
                        }
                    }
                    
                    for collection in collections {
                        let title: String
                        var entities: [MessageTextEntity] = []
                        if let icon = collection.icon {
                            title = "#   \(collection.title)"
                            entities = [
                                MessageTextEntity(
                                    range: 0..<1,
                                    type: .CustomEmoji(stickerPack: nil, fileId: icon.fileId.id)
                                )
                            ]
                        } else {
                            title = collection.title
                        }
                        
                        let isAdded = gift.collectionIds?.contains(collection.id) ?? false
                        
                        subItems.append(.action(ContextMenuActionItem(text: title, entities: entities, entityFiles: entityFiles, enableEntityAnimations: false, icon: { theme in
                            return entities.isEmpty ? generateTintedImage(image: UIImage(bundleImageName: "Peer Info/Gifts/Collection"), color: theme.contextMenu.primaryColor) : (isAdded ? generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Check"), color: theme.contextMenu.primaryColor) : UIImage())
                        }, iconPosition: collection.icon == nil ? .left : .right, action: { [weak self] _, f in
                            f(.default)
                            
                            guard let self else {
                                return
                            }
                            
                            if isAdded, let giftReference = gift.reference {
                                let _ = self.profileGiftsCollections.removeGifts(id: collection.id, gifts: [giftReference]).start()
                            } else {
                                let _ = self.profileGiftsCollections.addGifts(id: collection.id, gifts: [gift]).start()
                            }
                            
                            var giftFile: TelegramMediaFile?
                            var giftTitle: String?
                            switch gift.gift {
                            case let .generic(gift):
                                giftFile = gift.file
                            case let .unique(uniqueGift):
                                giftTitle = uniqueGift.title + " #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: currentParams.presentationData.dateTimeFormat))"
                                for attribute in uniqueGift.attributes {
                                    if case let .model(_, file, _, _) = attribute {
                                        giftFile = file
                                    }
                                }
                            }
                            
                            if let giftFile {
                                let text: String
                                if let giftTitle {
                                    if isAdded {
                                        text = currentParams.presentationData.strings.PeerInfo_Gifts_RemovedFromCollectionUnique(giftTitle, collection.title).string
                                    } else {
                                        text = currentParams.presentationData.strings.PeerInfo_Gifts_AddedToCollectionUnique(giftTitle, collection.title).string
                                    }
                                } else {
                                    if isAdded {
                                        text = currentParams.presentationData.strings.PeerInfo_Gifts_RemovedFromCollection(collection.title).string
                                    } else {
                                        text = currentParams.presentationData.strings.PeerInfo_Gifts_AddedToCollection(collection.title).string
                                    }
                                }
                                
                                let undoController = UndoOverlayController(
                                    presentationData: currentParams.presentationData,
                                    content: .sticker(context: self.context, file: giftFile, loop: false, title: nil, text: text, undoText: nil, customAction: nil),
                                    elevatedLayout: true,
                                    action: { _ in return true }
                                )
                                self.parentController?.present(undoController, in: .current)
                            }
                        })))
                    }
                }
                
                c?.pushItems(items: .single(ContextController.Items(content: .list(subItems))))
            })))
            items.append(.separator)
        }
        
        if canManage {
            if case .unique = gift.gift, case .all = self.currentCollection {
                items.append(.action(ContextMenuActionItem(text: gift.pinnedToTop ? strings.PeerInfo_Gifts_Context_Unpin : strings.PeerInfo_Gifts_Context_Pin, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: gift.pinnedToTop ? "Chat/Context Menu/Unpin" : "Chat/Context Menu/Pin"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                    c?.dismiss(completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        let pinnedToTop = !gift.pinnedToTop
                        guard let reference = gift.reference else {
                            return
                        }
                        
                        if pinnedToTop && self.giftsListView.pinnedReferences.count >= self.giftsListView.maxPinnedCount {
                            self.displayUnpinScreen(gift: gift)
                            return
                        }
                        
                        profileGifts.updateStarGiftPinnedToTop(reference: reference, pinnedToTop: pinnedToTop)
                        
                        let toastTitle: String?
                        let toastText: String
                        if !pinnedToTop {
                            toastTitle = nil
                            toastText = strings.PeerInfo_Gifts_ToastUnpinned_Text
                        } else {
                            var title = ""
                            if case let .unique(uniqueGift) = gift.gift {
                                title = "\(uniqueGift.title) #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: presentationData.dateTimeFormat))"
                            }
                            toastTitle = strings.PeerInfo_Gifts_ToastPinned_TitleNew(title).string
                            toastText = strings.PeerInfo_Gifts_ToastPinned_Text
                        }
                        self.parentController?.present(UndoOverlayController(presentationData: presentationData, content: .universal(animation: !pinnedToTop ? "anim_toastunpin" : "anim_toastpin", scale: 0.06, colors: [:], title: toastTitle, text: toastText, customUndoText: nil, timeout: 5), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                    })
                })))
            }
            
            var isReorderableGift = false
            if case .unique = gift.gift {
                isReorderableGift = true
            } else if case .collection = self.currentCollection {
                isReorderableGift = true
            }
            
            if isReorderableGift && canManage && canReorder {
                items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_Reorder, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReorderItems"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                    c?.dismiss(completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        self.beginReordering()
                    })
                })))
            }
            
            if case let .unique(uniqueGift) = gift.gift, self.peerId == self.context.account.peerId {
                items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_Wear, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Peer Info/WearIcon"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                    c?.dismiss(completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        if self.context.isPremium {
                            let _ = self.context.engine.accountData.setStarGiftStatus(starGift: uniqueGift, expirationDate: nil).startStandalone()
                        } else {
                            let text = strings.Gift_View_TooltipPremiumWearing
                            let tooltipController = UndoOverlayController(
                                presentationData: presentationData,
                                content: .premiumPaywall(title: nil, text: text, customUndoText: nil, timeout: nil, linkAction: nil),
                                position: .bottom,
                                animateInAsReplacement: false,
                                appearance: UndoOverlayController.Appearance(sideInset: 16.0, bottomInset: 62.0),
                                action: { [weak self] action in
                                    if let self, case .info = action {
                                        let premiumController = self.context.sharedContext.makePremiumIntroController(context: self.context, source: .messageEffects, forceDark: false, dismissed: nil)
                                        self.parentController?.push(premiumController)
                                    }
                                    return false
                                }
                            )
                            self.parentController?.present(tooltipController, in: .current)
                        }
                    })
                })))
            }
        }
        
        if case let .unique(gift) = gift.gift {
            let link = "https://t.me/nft/\(gift.slug)"
            
            items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_CopyLink, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Link"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                c?.dismiss(completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    UIPasteboard.general.string = link
                    
                    self.parentController?.present(UndoOverlayController(presentationData: currentParams.presentationData, content: .linkCopied(title: nil, text: currentParams.presentationData.strings.Conversation_LinkCopied), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                })
            })))
            
            items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_Share, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Forward"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                c?.dismiss(completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    let context = self.context
                    let shareController = context.sharedContext.makeShareScreen(
                        context: context,
                        params: ShareControllerParams(
                            subject: .url(link),
                            externalShare: false,
                            actionCompleted: { [weak self] in
                                self?.parentController?.present(UndoOverlayController(presentationData: presentationData, content: .linkCopied(title: nil, text: presentationData.strings.Conversation_LinkCopied), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .current)
                            },
                            enqueued: { [weak self] peerIds, _ in
                                let _ = (context.engine.data.get(
                                    EngineDataList(
                                        peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)
                                    )
                                )
                                |> deliverOnMainQueue).startStandalone(next: { [weak self] peerList in
                                    guard let self, let parentController = self.parentController else {
                                        return
                                    }

                                    let peers = peerList.compactMap { $0 }
                                    let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                                    let text: String
                                    var savedMessages = false
                                    if peerIds.count == 1, let peerId = peerIds.first, peerId == context.account.peerId {
                                        text = presentationData.strings.Conversation_ForwardTooltip_SavedMessages_One
                                        savedMessages = true
                                    } else {
                                        if peers.count == 1, let peer = peers.first {
                                            var peerName = peer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                            peerName = peerName.replacingOccurrences(of: "**", with: "")
                                            text = presentationData.strings.Conversation_ForwardTooltip_Chat_One(peerName).string
                                        } else if peers.count == 2, let firstPeer = peers.first, let secondPeer = peers.last {
                                            var firstPeerName = firstPeer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : firstPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                            firstPeerName = firstPeerName.replacingOccurrences(of: "**", with: "")
                                            var secondPeerName = secondPeer.id == context.account.peerId ? presentationData.strings.DialogList_SavedMessages : secondPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                            secondPeerName = secondPeerName.replacingOccurrences(of: "**", with: "")
                                            text = presentationData.strings.Conversation_ForwardTooltip_TwoChats_One(firstPeerName, secondPeerName).string
                                        } else if let peer = peers.first {
                                            var peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                            peerName = peerName.replacingOccurrences(of: "**", with: "")
                                            text = presentationData.strings.Conversation_ForwardTooltip_ManyChats_One(peerName, "\(peers.count - 1)").string
                                        } else {
                                            text = ""
                                        }
                                    }

                                    parentController.present(UndoOverlayController(presentationData: presentationData, content: .forward(savedMessages: savedMessages, text: text), elevatedLayout: true, animateInAsReplacement: false, action: { [weak self] action in
                                        if savedMessages, action == .info {
                                            let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                                            |> deliverOnMainQueue).start(next: { [weak self] peer in
                                                guard let peer, let navigationController = self?.parentController?.navigationController as? NavigationController else {
                                                    return
                                                }
                                                context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, chatController: nil, context: context, chatLocation: .peer(peer), subject: nil, botStart: nil, updateTextInputState: nil, keepStack: .always, useExisting: true, purposefulAction: nil, scrollToEndIfExists: false, activateMessageSearch: nil, animated: true))
                                            })
                                        }
                                        return false
                                    }, additionalView: nil), in: .current)
                                })
                            },
                            shareStory: { [weak self] in
                                guard let self, let parentController = self.parentController else {
                                    return
                                }
                                Queue.mainQueue().after(0.15) {
                                    let controller = self.context.sharedContext.makeStorySharingScreen(context: self.context, subject: .gift(gift), parentController: parentController)
                                    parentController.push(controller)
                                }
                            }
                        )
                    )
                    self.parentController?.present(shareController, in: .window(.root))
                })
            })))
        }
        
        if canManage {
            items.append(.action(ContextMenuActionItem(text: gift.savedToProfile ? strings.PeerInfo_Gifts_Context_Hide : strings.PeerInfo_Gifts_Context_Show, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: gift.savedToProfile ? "Peer Info/HideIcon" : "Peer Info/ShowIcon"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                c?.dismiss(completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    if let reference = gift.reference {
                        let added = !gift.savedToProfile
                        profileGifts.updateStarGiftAddedToProfile(reference: reference, added: added)
                        
                        var animationFile: TelegramMediaFile?
                        switch gift.gift {
                        case let .generic(gift):
                            animationFile = gift.file
                        case let .unique(gift):
                            for attribute in gift.attributes {
                                if case let .model(_, file, _, _) = attribute {
                                    animationFile = file
                                    break
                                }
                            }
                        }
                                                
                        let text: String
                        if self.peerId.namespace == Namespaces.Peer.CloudChannel {
                            text = added ? presentationData.strings.Gift_Displayed_ChannelText : presentationData.strings.Gift_Hidden_ChannelText
                        } else {
                            text = added ? presentationData.strings.Gift_Displayed_NewText : presentationData.strings.Gift_Hidden_NewText
                        }
                        
                        if let animationFile {
                            let resultController = UndoOverlayController(
                                presentationData: presentationData,
                                content: .sticker(context: context, file: animationFile, loop: false, title: nil, text: text, undoText: nil, customAction: nil),
                                elevatedLayout: true,
                                action: { _ in
                                    return true
                                }
                            )
                            self.parentController?.present(resultController, in: .window(.root))
                        }
                    }
                })
            })))
            
            if case let .unique(uniqueGift) = gift.gift {
                items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_Transfer, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Peer Info/TransferIcon"), color: theme.contextMenu.primaryColor) }, action: { [weak self] c, f in
                    c?.dismiss(completion: { [weak self] in
                        guard let self else {
                            return
                        }
                        let context = self.context
                        
                        guard uniqueGift.hostPeerId == nil else {
                            let presentationData = context.sharedContext.currentPresentationData.with { $0 }
                            if isUniqueGiftOwnedByMyWallet(context: context, gift: uniqueGift) {
                                let alertController = textAlertController(
                                    context: context,
                                    title: presentationData.strings.Gift_UnavailableAction_Title,
                                    text: presentationData.strings.Gift_UnavailableAction_MoveToProfileText,
                                    actions: [
                                        TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})
                                    ],
                                    actionLayout: .vertical
                                )
                                self.parentController?.present(alertController, in: .window(.root))
                                return
                            }
                            let alertController = textAlertController(
                                context: context,
                                title: presentationData.strings.Gift_UnavailableAction_Title,
                                text: presentationData.strings.Gift_UnavailableAction_Text,
                                actions: [
                                    TextAlertAction(type: .defaultAction, title: presentationData.strings.Gift_UnavailableAction_OpenFragment, action: {
                                        context.sharedContext.openExternalUrl(context: context, urlContext: .generic, url: "https://fragment.com/gift/\(uniqueGift.slug)", forceExternal: true, presentationData: presentationData, navigationController: nil, dismissInput: {})
                                    }),
                                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {})
                                ],
                                actionLayout: .vertical
                            )
                            self.parentController?.present(alertController, in: .window(.root))
                            return
                        }
                        
                        let _ = (context.account.stateManager.contactBirthdays
                        |> take(1)
                        |> deliverOnMainQueue).start(next: { [weak self] birthdays in
                            guard let self, let reference = gift.reference else {
                                return
                            }
                            var showSelf = false
                            if self.peerId.namespace == Namespaces.Peer.CloudChannel {
                                showSelf = true
                            }
                            let transferStars = gift.transferStars ?? 0
                            let controller = context.sharedContext.makePremiumGiftController(context: context, source: .starGiftTransfer(birthdays, reference, uniqueGift, transferStars, gift.canExportDate, showSelf, savedToProfile: gift.savedToProfile), completion: { peerIds in
                                guard let peerId = peerIds.first else {
                                    return .complete()
                                }
                                Queue.mainQueue().after(1.5, {
                                    if transferStars > 0 {
                                        context.starsContext?.load(force: true)
                                    }
                                })
                                return profileGifts.transferStarGift(prepaid: transferStars == 0, reference: reference, peerId: peerId)
                            }, withdraw: { reference, keepOnProfile, password in
                                return profileGifts.withdrawStarGift(reference: reference, keepOnProfile: keepOnProfile, password: password)
                            })
                            self.parentController?.push(controller)
                        })
                    })
                })))
            }
        }
        
        if canManage, case let .collection(id) = self.currentCollection {
            items.append(.action(ContextMenuActionItem(text: strings.PeerInfo_Gifts_Context_RemoveFromCollection, textColor: .destructive, textLayout: .twoLinesMax, icon: { theme in generateTintedImage(image: UIImage(bundleImageName: "Peer Info/Gifts/RemoveFromCollection"), color: theme.contextMenu.destructiveColor) }, action: { [weak self] c, f in
                f(.default)
                
                guard let self else {
                    return
                }
                
                if let reference = gift.reference {
                    let _ = self.profileGiftsCollections.removeGifts(id: id, gifts: [reference]).start()
                }
                
                var giftFile: TelegramMediaFile?
                var giftTitle: String?
                switch gift.gift {
                case let .generic(gift):
                    giftFile = gift.file
                case let .unique(uniqueGift):
                    giftTitle = uniqueGift.title + " #\(formatCollectibleNumber(uniqueGift.number, dateTimeFormat: currentParams.presentationData.dateTimeFormat))"
                    for attribute in uniqueGift.attributes {
                        if case let .model(_, file, _, _) = attribute {
                            giftFile = file
                        }
                    }
                }
                
                if let giftFile, let collection = self.collections?.first(where: { $0.id == id }) {
                    let text: String
                    if let giftTitle {
                        text = currentParams.presentationData.strings.PeerInfo_Gifts_RemovedFromCollectionUnique(giftTitle, collection.title).string
                    } else {
                        text = currentParams.presentationData.strings.PeerInfo_Gifts_RemovedFromCollection(collection.title).string
                    }
                    
                    let undoController = UndoOverlayController(
                        presentationData: currentParams.presentationData,
                        content: .sticker(context: self.context, file: giftFile, loop: false, title: nil, text: text, undoText: nil, customAction: nil),
                        elevatedLayout: true,
                        action: { _ in return true }
                    )
                    self.parentController?.present(undoController, in: .current)
                }
            })))
        }
        
        guard !items.isEmpty else {
            return
        }
        
        let previewController = GiftContextPreviewController(context: self.context, gift: gift)
        let contextController = makeContextController(
            context: self.context,
            presentationData: currentParams.presentationData,
            source: .controller(ContextControllerContentSourceImpl(controller: previewController, sourceView: view)),
            items: .single(ContextController.Items(content: .list(items))), gesture: gesture
        )
        self.parentController?.presentInGlobalOverlay(contextController)
    }
    
    /// The gifts lie on the page itself, with no islands to show a coloured profile through.
    public func updateIslandBackgroundSource(_ source: PortalSourceView?, transition: ContainedViewLayoutTransition) {
    }

    /// Only stored: the layout that follows in the same pass applies it with its transition and the new theme (resolved
    /// against the previous one, unpinning a coloured profile faded to the pinned theme's grey before the gradient; the
    /// review of 3035f543cb, I1).
    public func updateIslandMaskColor(_ color: UIColor?, transition: ContainedViewLayoutTransition) {
        self.receivesPageColor = true
        self.pageColor = color
        self.giftsListView.pageColor = color
    }

    /// v2's look switch (set by the pane container with its other v2 switches): the cells' and chips' colours animate
    /// (no cross-fade, no snap).
    public var followsLookSwitch = false {
        didSet {
            self.giftsListView.tintsColors = self.followsLookSwitch
        }
    }

    /// v2: the theme every look derives from (`PeerInfoPaneContainerNode.paneBaseTheme`), for the cells' avatars.
    public var baseTheme: (() -> PresentationTheme?)? {
        didSet {
            self.giftsListView.baseTheme = self.baseTheme
        }
    }

    public func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        self.currentParams = (size, topInset, sideInset, bottomInset, deviceMetrics, visibleHeight, isScrollingLockedAtTop, expandProgress, navigationHeight, presentationData)
        self.presentationDataPromise.set(.single(presentationData))
        
        let backgroundColor = self.pageColor ?? presentationData.theme.list.blocksBackgroundColor
        if self.receivesPageColor {
            peerInfoApplyPageColor(layer: self.backgroundNode.layer, keyPath: "backgroundColor", previous: self.backgroundNode.backgroundColor?.cgColor, color: backgroundColor, transition: transition, set: {
                self.backgroundNode.backgroundColor = backgroundColor
            })
        } else {
            self.backgroundNode.backgroundColor = backgroundColor
        }
        transition.updateFrame(node: self.backgroundNode, frame: CGRect(origin: CGPoint(x: 0.0, y: topInset), size: CGSize(width: size.width, height: size.height - topInset)))
        transition.updateFrame(node: self.scrollContainerNode, frame: CGRect(origin: CGPoint(), size: size))
        // The content host spans the pane; its bounds origin is the engine's (the offset).
        let hostFrame = CGRect(origin: CGPoint(), size: size)
        if self.engine.contentHost.frame.size != hostFrame.size {
            self.engine.contentHost.frame = hostFrame
        }
        
        let binding = self.bindingBounds(size: size)
        
        let contentHeight = self.giftsListView.update(size: size, sideInset: sideInset, bottomInset: bottomInset, deviceMetrics: deviceMetrics, visibleHeight: visibleHeight - self.frame.minY, isScrollingLockedAtTop: isScrollingLockedAtTop, expandProgress: expandProgress, presentationData: presentationData, synchronous: synchronous, visibleBounds: binding.visible, extraVisibleBounds: binding.extra, transition: transition)
        transition.updateFrame(view: self.giftsListView, frame: CGRect(origin: CGPoint(), size: CGSize(width: size.width, height: max(size.height, contentHeight))))
        
        self.applyScrollLock(isLocked: isScrollingLockedAtTop)

        self.updateScrolling(transition: ComponentTransition(transition))

        // The bottom panel's edge fades the pane's background over the gifts: its colour follows the background's, so a
        // look switch neither shows it at once over the fading page nor ahead of it.
        if self.receivesPageColor, let panelEdgeEffectView = self.panelEdgeEffectView {
            let colorLayer = panelEdgeEffectView.colorLayer
            peerInfoApplyPageColor(layer: colorLayer, keyPath: "backgroundColor", previous: colorLayer.backgroundColor, color: backgroundColor, transition: transition, set: {
                panelEdgeEffectView.updateColor(color: backgroundColor, transition: .immediate)
            })
        }
    }
    
    public func findLoadedMessage(id: EngineMessage.Id) -> EngineMessage? {
        return nil
    }
    
    public func updateHiddenMedia() {
    }
    
    public func transferVelocity(_ velocity: CGFloat) {
        if velocity > 0.0 {
//            self.scrollNode.transferVelocity(velocity)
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

private func cancelContextGestures(view: UIView) {
    if let gestureRecognizers = view.gestureRecognizers {
        for gesture in gestureRecognizers {
            if let gesture = gesture as? ContextGesture {
                gesture.cancel()
            }
        }
    }
    for subview in view.subviews {
        cancelContextGestures(view: subview)
    }
}

private final class ContextControllerContentSourceImpl: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceView: UIView?
    
    let navigationController: NavigationController? = nil
    
    let passthroughTouches: Bool = false
    
    init(controller: ViewController, sourceView: UIView?) {
        self.controller = controller
        self.sourceView = sourceView
    }
    
    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceView = self.sourceView
        
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceView] in
            if let sourceView {
                return (sourceView, sourceView.bounds)
            } else {
                return nil
            }
        })
    }
    
    func animatedIn() {
        self.controller.didAppearInContextPreview()
    }
}

private final class GiftsExtractedContentSource: ContextExtractedContentSource {
    let keepInPlace: Bool = false
    let ignoreContentTouches: Bool = false
    let blurBackground: Bool = true
    
    private let sourceNode: ContextExtractedContentContainingNode
    
    init(sourceNode: ContextExtractedContentContainingNode) {
        self.sourceNode = sourceNode
    }
    
    func takeView() -> ContextControllerTakeViewInfo? {
        return ContextControllerTakeViewInfo(containingItem: .node(self.sourceNode), contentAreaInScreenSpace: mainWindowScreenBounds)
    }
    
    func putBack() -> ContextControllerPutBackViewInfo? {
        return ContextControllerPutBackViewInfo(contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
