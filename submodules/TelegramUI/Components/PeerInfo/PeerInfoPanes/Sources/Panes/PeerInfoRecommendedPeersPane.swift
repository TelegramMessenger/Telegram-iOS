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
import ChatControllerInteraction
import MultilineTextComponent
import Markdown
import ButtonComponent
import EdgeEffect
import ComponentDisplayAdapters
import LottieComponent
import PeerInfoPaneNode

private struct RecommendedPeersListTransaction {
    let deletions: [ListViewDeleteItem]
    let insertions: [ListViewInsertItem]
    let updates: [ListViewUpdateItem]
    let animated: Bool
    let entries: [RecommendedPeersListEntry]
}

private func recommendedPeersAccessibilityElementIsFocused(in view: UIView) -> Bool {
    if view.isAccessibilityElement && view.accessibilityElementIsFocused() {
        return true
    }
    return view.subviews.contains(where: { recommendedPeersAccessibilityElementIsFocused(in: $0) })
}

private enum RecommendedPeersListEntryStableId: Hashable {
    case addMember
    case peer(EnginePeer.Id)
}

private enum RecommendedPeersListEntry: Comparable, Identifiable {
    case peer(theme: PresentationTheme, index: Int, peer: EnginePeer, subscribers: Int32)
        
    var stableId: RecommendedPeersListEntryStableId {
        switch self {
        case let .peer(_, _, peer, _):
            return .peer(peer.id)
        }
    }
    
    static func ==(lhs: RecommendedPeersListEntry, rhs: RecommendedPeersListEntry) -> Bool {
        switch lhs {
        case let .peer(lhsTheme, lhsIndex, lhsPeer, lhsSubscribers):
            if case let .peer(rhsTheme, rhsIndex, rhsPeer, rhsSubscribers) = rhs, lhsTheme === rhsTheme, lhsIndex == rhsIndex, lhsPeer == rhsPeer, lhsSubscribers == rhsSubscribers {
                return true
            } else {
                return false
            }
        }
    }
    
    static func <(lhs: RecommendedPeersListEntry, rhs: RecommendedPeersListEntry) -> Bool {
        switch lhs {
        case let .peer(_, lhsIndex, _, _):
            switch rhs {
            case let .peer(_, rhsIndex, _, _):
                return lhsIndex < rhsIndex
            }
        }
    }
    
    func item(context: AccountContext, presentationData: PresentationData, action: @escaping (EnginePeer) -> Void, openPeerContextAction: @escaping (EnginePeer, ASDisplayNode, ContextGesture?) -> Void) -> ListViewItem {
        switch self {
        case let .peer(_, _, peer, subscribers):
            let text: ItemListPeerItemText
            if subscribers > 0 {
                if peer.id.namespace == Namespaces.Peer.CloudChannel {
                    text = .text(presentationData.strings.SharedMedia_SimilarChannel_Subscribers(subscribers), .secondary)
                } else {
                    text = .text(presentationData.strings.SharedMedia_SimilarBot_Users(subscribers), .secondary)
                }
            } else if let addressName = peer.addressName {
                text = .text("@\(addressName)", .secondary)
            } else {
                text = .none
            }
            return ItemListPeerItem(presentationData: ItemListPresentationData(presentationData), dateTimeFormat: presentationData.dateTimeFormat, nameDisplayOrder: presentationData.nameDisplayOrder, context: context, peer: peer, presence: nil, text: text, label: .none, editing: ItemListPeerItemEditing(editable: false, editing: false, revealed: false), switchValue: nil, enabled: true, selectable: true, sectionId: 0, action: {
                action(peer)
            }, setPeerIdWithRevealedOptions: { _, _ in
            }, removePeer: { _ in
            }, contextAction: { node, gesture in
                openPeerContextAction(peer, node, gesture)
            }, hasTopStripe: false, noInsets: true, noCorners: true, style: .plain, disableInteractiveTransitionIfNecessary: true)
        }
    }
}

private func preparedTransition(from fromEntries: [RecommendedPeersListEntry], to toEntries: [RecommendedPeersListEntry], context: AccountContext, presentationData: PresentationData, action: @escaping (EnginePeer) -> Void, openPeerContextAction: @escaping (EnginePeer, ASDisplayNode, ContextGesture?) -> Void) -> RecommendedPeersListTransaction {
    let (deleteIndices, indicesAndItems, updateIndices) = mergeListsStableWithUpdates(leftList: fromEntries, rightList: toEntries)
    
    let deletions = deleteIndices.map { ListViewDeleteItem(index: $0, directionHint: nil) }
    let insertions = indicesAndItems.map { ListViewInsertItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(context: context, presentationData: presentationData, action: action, openPeerContextAction: openPeerContextAction), directionHint: nil) }
    let updates = updateIndices.map { ListViewUpdateItem(index: $0.0, previousIndex: $0.2, item: $0.1.item(context: context, presentationData: presentationData, action: action, openPeerContextAction: openPeerContextAction), directionHint: nil) }
    
    return RecommendedPeersListTransaction(deletions: deletions, insertions: insertions, updates: updates, animated: toEntries.count < fromEntries.count, entries: toEntries)
}

private protocol RecommendedPeers {
    
}

extension RecommendedChannels: RecommendedPeers {
    
}

extension RecommendedBots: RecommendedPeers {
    
}

public final class PeerInfoRecommendedPeersPaneNode: ASDisplayNode, PeerInfoPaneNode {
    private let context: AccountContext
    private let chatControllerInteraction: ChatControllerInteraction
    private let openPeerContextAction: (Bool, EnginePeer, ASDisplayNode, ContextGesture?) -> Void
    
    public weak var parentController: ViewController?
    
    private let listNode: ListView
    private var currentEntries: [RecommendedPeersListEntry] = []
    private var displayedEntries: [RecommendedPeersListEntry] = []
    private var enqueuedTransactions: [RecommendedPeersListTransaction] = []
    private var currentState: (RecommendedPeers?, Bool)?
    
    private var unlockBackground: EdgeEffectView?
    private var unlockText: ComponentView<Empty>?
    private var unlockButton: ComponentView<Empty>?
    // What the list keeps clear under the unlock panel, home indicator included; nil without the panel.
    private var unlockListBottomInset: CGFloat?
    
    private var currentParams: (size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, presentationData: PresentationData)?
    
    private let presentationDataPromise = Promise<PresentationData>()
    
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
        
    private var disposable: Disposable?
    
    public init(context: AccountContext, peerId: EnginePeer.Id, chatControllerInteraction: ChatControllerInteraction, openPeerContextAction: @escaping (Bool, EnginePeer, ASDisplayNode, ContextGesture?) -> Void) {
        self.context = context
        self.chatControllerInteraction = chatControllerInteraction
        self.openPeerContextAction = openPeerContextAction
        
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }
        self.listNode = ListViewImpl()
        self.listNode.accessibilityPageScrolledString = { row, count in
            return presentationData.strings.VoiceOver_ScrollStatus(row, count).string
        }
        
        super.init()
        
        self.listNode.preloadPages = true
        self.addSubnode(self.listNode)
        
        let signal: Signal<RecommendedPeers?, NoError>
        if peerId.namespace == Namespaces.Peer.CloudUser {
            signal = context.engine.peers.recommendedBots(peerId: peerId)
            |> map {
                $0 as RecommendedPeers?
            }
        } else {
            signal = context.engine.peers.recommendedChannels(peerId: peerId)
            |> map {
                $0 as RecommendedPeers?
            }
        }
            
        self.disposable = (combineLatest(queue: .mainQueue(),
            self.presentationDataPromise.get(),
            signal,
            context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
            |> map { peer -> Bool in
                return peer?.isPremium ?? false
            }
        )
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData, recommendedPeers, isPremium in
            guard let self else {
                return
            }
            self.currentState = (recommendedPeers, isPremium)
            self.updateState(recommendedPeers: recommendedPeers, isPremium: isPremium, presentationData: presentationData)
        })
                
        self.listNode.visibleBottomContentOffsetChanged = { [weak self] offset in
            if let self {
                self.layoutUnlockPanel(transition: .animated(duration: 0.4, curve: .spring))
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
        let previousVisibleHeight = self.currentParams?.visibleHeight
        self.currentParams = (size, topInset, sideInset, bottomInset, visibleHeight, isScrollingLockedAtTop, presentationData)
        self.presentationDataPromise.set(.single(presentationData))
        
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
        self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: scrollToItem, updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: size, insets: UIEdgeInsets(top: topInset, left: sideInset, bottom: self.unlockListBottomInset ?? bottomInset, right: sideInset), duration: duration, curve: curve), stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
        
        self.listNode.scrollEnabled = !isScrollingLockedAtTop
        
        if isFirstLayout, let (recommendedPeers, isPremium) = self.currentState {
            self.updateState(recommendedPeers: recommendedPeers, isPremium: isPremium, presentationData: presentationData)
        } else if !isFirstLayout {
            // The unlock panel keeps to the bottom of the screen, which moves within the pane as the profile scrolls.
            self.layoutUnlockPanel(transition: previousVisibleHeight == visibleHeight ? transition : .immediate)
        }
    }
    
    @objc private func unlockPressed() {
        let controller = self.context.sharedContext.makePremiumIntroController(context: self.context, source: .ads, forceDark: false, dismissed: nil)
        self.chatControllerInteraction.navigationController()?.pushViewController(controller)
    }
    
    private func updateState(recommendedPeers: RecommendedPeers?, isPremium: Bool, presentationData: PresentationData) {
        if let recommendedChannels = recommendedPeers as? RecommendedChannels {
            self.updateState(recommendedChannels: recommendedChannels, isPremium: isPremium, presentationData: presentationData)
        } else if let recommendedBots = recommendedPeers as? RecommendedBots {
            self.updateState(recommendedBots: recommendedBots, isPremium: isPremium, presentationData: presentationData)
        }
    }
    
    private func updateState(recommendedChannels: RecommendedChannels?, isPremium: Bool, presentationData: PresentationData) {
        var entries: [RecommendedPeersListEntry] = []
                                
        if let channels = recommendedChannels?.channels {
            for channel in channels {
                entries.append(.peer(theme: presentationData.theme, index: entries.count, peer: channel.peer, subscribers: channel.subscribers))
            }
        }
        
        let transaction = preparedTransition(from: self.currentEntries, to: entries, context: self.context, presentationData: presentationData, action: { [weak self] peer in
            self?.chatControllerInteraction.openPeer(peer, .default, nil, .default)
        }, openPeerContextAction: { [weak self] peer, node, gesture in
            self?.openPeerContextAction(true, peer, node, gesture)
        })
        
        self.currentEntries = entries
        self.enqueuedTransactions.append(transaction)
        self.dequeueTransaction()
        
        if let recommendedChannels {
            self.statusPromise.set(.single(
                PeerInfoStatusData(text: presentationData.strings.SharedMedia_SimilarChannelCount(recommendedChannels.count), isActivity: true, key: .similarChannels)
            ))
        }
    }
    
    private func updateState(recommendedBots: RecommendedBots?, isPremium: Bool, presentationData: PresentationData) {
        var entries: [RecommendedPeersListEntry] = []
                                
        if let bots = recommendedBots?.bots {
            for bot in bots {
                var subscriberCount: Int32 = 0
                if case let .user(user) = bot {
                    subscriberCount = user.subscriberCount ?? 0
                }
                entries.append(.peer(theme: presentationData.theme, index: entries.count, peer: bot, subscribers: subscriberCount))
            }
        }
        
        let transaction = preparedTransition(from: self.currentEntries, to: entries, context: self.context, presentationData: presentationData, action: { [weak self] peer in
            self?.chatControllerInteraction.openPeer(peer, .info(nil), nil, .default)
        }, openPeerContextAction: { [weak self] peer, node, gesture in
            self?.openPeerContextAction(true, peer, node, gesture)
        })
        
        self.currentEntries = entries
        self.enqueuedTransactions.append(transaction)
        self.dequeueTransaction()
        
        if let recommendedBots {
            self.statusPromise.set(.single(
                PeerInfoStatusData(text: presentationData.strings.SharedMedia_SimilarBotCount(recommendedBots.count), isActivity: true, key: .similarBots)
            ))
        }
    }
    
    private func layoutUnlockPanel(transition: ContainedViewLayoutTransition) {
        guard let (_, isPremium) = self.currentState, let currentParams = self.currentParams else {
            return
        }
        if !isPremium {
            var transition = transition
            let size = currentParams.size
            let sideInset = currentParams.sideInset
            let bottomInset = currentParams.bottomInset
            let presentationData = currentParams.presentationData
          
            let unlockText: ComponentView<Empty>
            let unlockBackground: EdgeEffectView
            let unlockButton: ComponentView<Empty>
            if let current = self.unlockText {
                unlockText = current
            } else {
                unlockText = ComponentView<Empty>()
                self.unlockText = unlockText
                transition = .immediate
            }
            
            if let current = self.unlockBackground {
                unlockBackground = current
            } else {
                unlockBackground = EdgeEffectView()
                self.view.addSubview(unlockBackground)
                self.unlockBackground = unlockBackground
            }
            
            var isBots = false
            if let (state, _) = self.currentState, state is RecommendedBots {
                isBots = true
            }
                                    
            if let current = self.unlockButton {
                unlockButton = current
            } else {
                unlockButton = ComponentView<Empty>()
                self.unlockButton = unlockButton

                unlockButton.animationLoopTime = 2.5
                unlockButton.animation = "premium_unlock"
                unlockButton.iconPosition = .right

                unlockButton.pressed = { [weak self] in
                    self?.unlockPressed()
                }
            }
            let unlockTitle = isBots ? presentationData.strings.PeerInfo_SimilarBots_ShowMore : presentationData.strings.Channel_SimilarChannels_ShowMore
            unlockButton.title = unlockTitle
            unlockButton.isAccessibilityElement = true
            unlockButton.accessibilityLabel = unlockTitle
            unlockButton.accessibilityTraits = [.button]

            if themeUpdated {
                let topColor = presentationData.theme.list.plainBackgroundColor.withAlphaComponent(0.0)
                let bottomColor = presentationData.theme.list.plainBackgroundColor
                unlockBackground.image = generateGradientImage(size: CGSize(width: 1.0, height: 170.0), colors: [topColor, bottomColor, bottomColor], locations: [0.0, 0.3, 1.0])
                unlockButton.updateTheme(SolidRoundedButtonTheme(theme: presentationData.theme))
            }
            
            let textFont = Font.regular(15.0)
            let boldTextFont = Font.semibold(15.0)
            let textColor = presentationData.theme.list.itemSecondaryTextColor
            let linkColor = presentationData.theme.list.itemAccentColor
            let markdownAttributes = MarkdownAttributes(body: MarkdownAttributeSet(font: textFont, textColor: textColor), bold: MarkdownAttributeSet(font: boldTextFont, textColor: textColor), link: MarkdownAttributeSet(font: boldTextFont, textColor: linkColor), linkAttribute: { _ in
                return nil
            })
            
            let unlockSize = unlockText.update(
                transition: .immediate,
                component: AnyComponent(
                    MultilineTextComponent(
                        text: .markdown(text: isBots ? presentationData.strings.PeerInfo_SimilarBots_ShowMoreInfo : presentationData.strings.Channel_SimilarChannels_ShowMoreInfo, attributes: markdownAttributes),
                        horizontalAlignment: .center,
                        maximumNumberOfLines: 0,
                        lineSpacing: 0.2
                    )
                ),
                environment: {},
                containerSize: CGSize(width: size.width - 32.0, height: 200.0)
            )
            let buttonForegroundColor = presentationData.theme.list.itemCheckColors.foregroundColor
            let buttonSideInset = sideInset + 30.0
            let buttonSize = unlockButton.update(
                transition: ComponentTransition(transition),
                component: AnyComponent(ButtonComponent(
                    background: ButtonComponent.Background(
                        style: .glass,
                        color: presentationData.theme.list.itemCheckColors.fillColor,
                        foreground: buttonForegroundColor,
                        pressedColor: presentationData.theme.list.itemCheckColors.fillColor.withMultipliedAlpha(0.9)
                    ),
                    content: AnyComponentWithIdentity(id: AnyHashable(0 as Int), component: AnyComponent(
                        HStack([
                            AnyComponentWithIdentity(id: AnyHashable(1 as Int), component: AnyComponent(Text(text: isBots ? presentationData.strings.PeerInfo_SimilarBots_ShowMore : presentationData.strings.Channel_SimilarChannels_ShowMore, font: Font.semibold(17.0), color: buttonForegroundColor))),
                            AnyComponentWithIdentity(id: AnyHashable(0 as Int), component: AnyComponent(LottieComponent(
                                content: LottieComponent.AppBundleContent(name: "premium_unlock"),
                                color: buttonForegroundColor,
                                startingPosition: .begin,
                                size: CGSize(width: 30.0, height: 30.0),
                                loop: true
                            )))
                        ], spacing: 4.0)
                    )),
                    action: { [weak self] in
                        self?.unlockPressed()
                    }
                )),
                environment: {},
                containerSize: CGSize(width: size.width - buttonSideInset * 2.0, height: 52.0)
            )
            
            // Pinned to the bottom of the screen (the pane may extend below it), not to the end of a short list.
            let panelLayout = peerInfoUnlockPanelLayout(size: size, paneMinY: self.frame.minY, contentTopInset: currentParams.topInset, visibleHeight: currentParams.visibleHeight, bottomInset: bottomInset, sideInset: sideInset, buttonSize: buttonSize, textSize: unlockSize)
            
            if let view = unlockText.view {
                if view.superview == nil {
                    view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.unlockPressed)))
                    self.view.addSubview(view)
                }
                transition.updateFrame(view: view, frame: panelLayout.textFrame)
            }
            
            let edgeEffectInset = panelLayout.edgeEffectInset
            let edgeEffectFrame = panelLayout.backgroundFrame
            transition.updateFrame(view: unlockBackground, frame: edgeEffectFrame)
            unlockBackground.update(
                content: presentationData.theme.list.plainBackgroundColor,
                blur: true,
                alpha: 1.0,
                rect: edgeEffectFrame,
                edge: .bottom,
                edgeSize: edgeEffectInset + floor(buttonSize.height * 0.5),
                transition: ComponentTransition(transition)
            )
            
            if let buttonView = unlockButton.view {
                if buttonView.superview == nil {
                    self.view.addSubview(buttonView)
                }
                transition.updateFrame(view: buttonView, frame: panelLayout.buttonFrame)
            }
            
            self.updateUnlockListBottomInset(panelLayout.listBottomInset)
        } else {
            self.unlockBackground?.removeFromSuperview()
            self.unlockBackground = nil
            
            self.unlockButton?.view?.removeFromSuperview()
            self.unlockButton = nil
                        
            self.unlockText?.view?.removeFromSuperview()
            self.unlockText = nil
            
            self.updateUnlockListBottomInset(nil)
        }
    }
    
    private func updateUnlockListBottomInset(_ value: CGFloat?) {
        guard self.unlockListBottomInset != value else {
            return
        }
        self.unlockListBottomInset = value
        guard let currentParams = self.currentParams else {
            return
        }
        self.listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: nil, updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: currentParams.size, insets: UIEdgeInsets(top: currentParams.topInset, left: currentParams.sideInset, bottom: value ?? currentParams.bottomInset, right: currentParams.sideInset), duration: 0.0, curve: .Default(duration: nil)), stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
    }
    
    private func dequeueTransaction() {
        guard let _ = self.currentParams, let transaction = self.enqueuedTransactions.first else {
            return
        }
        
        self.enqueuedTransactions.remove(at: 0)
        
        var options = ListViewDeleteAndInsertOptions()
        if transaction.animated {
            options.insert(.AnimateInsertion)
        } else {
            options.insert(.Synchronous)
        }

        var focusedEntryId: RecommendedPeersListEntryStableId?
        if UIAccessibility.isVoiceOverRunning {
            self.listNode.forEachVisibleItemNode { node in
                guard let itemNode = node as? ListViewItemNode else { return }
                guard let index = itemNode.index, self.displayedEntries.indices.contains(index) else {
                    return
                }
                if recommendedPeersAccessibilityElementIsFocused(in: itemNode.view) {
                    focusedEntryId = self.displayedEntries[index].stableId
                }
            }
        }
        
        self.listNode.transaction(deleteIndices: transaction.deletions, insertIndicesAndItems: transaction.insertions, updateIndicesAndItems: transaction.updates, options: options, updateSizeAndInsets: nil, updateOpaqueState: nil, completion: { [weak self] _ in
            guard let strongSelf = self else {
                return
            }
            strongSelf.displayedEntries = transaction.entries
            if let focusedEntryId, let index = transaction.entries.firstIndex(where: { $0.stableId == focusedEntryId }) {
                strongSelf.listNode.forEachVisibleItemNode { node in
                    guard let itemNode = node as? ListViewItemNode, itemNode.index == index else { return }
                    if !recommendedPeersAccessibilityElementIsFocused(in: itemNode.view) {
                        UIAccessibility.post(notification: .layoutChanged, argument: firstAccessibilityElement(in: itemNode.view) ?? itemNode.view)
                    }
                }
            }
            if !strongSelf.didSetReady {
                strongSelf.didSetReady = true
                strongSelf.ready.set(.single(true))
            }
        })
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
