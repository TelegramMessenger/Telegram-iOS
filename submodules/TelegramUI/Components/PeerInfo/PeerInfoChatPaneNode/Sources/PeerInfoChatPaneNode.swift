import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import SwiftSignalKit
import TelegramPresentationData
import AccountContext
import TelegramStringFormatting
import ComponentFlow
import TelegramUIPreferences
import AppBundle
import PeerInfoPaneNode
import ContextUI
import CoreList

private final class SearchNavigationContentNode: ASDisplayNode, PeerInfoPanelNodeNavigationContentNode {
    private struct Params: Equatable {
        var width: CGFloat
        var defaultHeight: CGFloat
        var insets: UIEdgeInsets
        
        init(width: CGFloat, defaultHeight: CGFloat, insets: UIEdgeInsets) {
            self.width = width
            self.defaultHeight = defaultHeight
            self.insets = insets
        }
    }
    
    weak var chatController: ChatController?
    let contentNode: NavigationBarContentNode
    
    var panelNode: ChatControllerCustomNavigationPanelNode?
    private var appliedPanelNode: ChatControllerCustomNavigationPanelNode?
    
    private var params: Params?
    
    init(chatController: ChatController, contentNode: NavigationBarContentNode) {
        self.chatController = chatController
        self.contentNode = contentNode
        
        super.init()
        
        self.addSubnode(self.contentNode)
    }
    
    func update(transition: ContainedViewLayoutTransition) {
        if let params = self.params {
            let _ = self.update(width: params.width, defaultHeight: params.defaultHeight, insets: params.insets, transition: transition)
        }
    }
    
    func update(width: CGFloat, defaultHeight: CGFloat, insets: UIEdgeInsets, transition: ContainedViewLayoutTransition) -> CGFloat {
        self.params = Params(width: width, defaultHeight: defaultHeight, insets: insets)
        
        let size = CGSize(width: width, height: defaultHeight)
        transition.updateFrame(node: self.contentNode, frame: CGRect(origin: CGPoint(x: 0.0, y: 10.0), size: size))
        let _ = self.contentNode.updateLayout(size: size, leftInset: insets.left, rightInset: insets.right, transition: transition)
        
        var contentHeight: CGFloat = size.height + 10.0
        
        if self.appliedPanelNode !== self.panelNode {
            if let previous = self.appliedPanelNode {
                transition.updateAlpha(node: previous, alpha: 0.0, completion: { [weak previous] _ in
                    previous?.removeFromSupernode()
                })
            }
            
            self.appliedPanelNode = self.panelNode
            if let panelNode = self.panelNode, let chatController = self.chatController {
                self.addSubnode(panelNode)
                let panelLayout = panelNode.updateLayout(width: width, leftInset: insets.left, rightInset: insets.right, transition: .immediate, chatController: chatController)
                let panelHeight = panelLayout.backgroundHeight
                let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: CGSize(width: width, height: panelHeight))
                panelNode.frame = panelFrame
                panelNode.alpha = 0.0
                transition.updateAlpha(node: panelNode, alpha: 1.0)
                
                contentHeight += panelHeight - 1.0
            }
        } else if let panelNode = self.panelNode, let chatController = self.chatController {
            let panelLayout = panelNode.updateLayout(width: width, leftInset: insets.left, rightInset: insets.right, transition: transition, chatController: chatController)
            let panelHeight = panelLayout.backgroundHeight
            let panelFrame = CGRect(origin: CGPoint(x: 0.0, y: contentHeight), size: CGSize(width: width, height: panelHeight))
            transition.updateFrame(node: panelNode, frame: panelFrame)
            
            contentHeight += panelHeight - 1.0
        }
        
        return contentHeight
    }
}

public final class PeerInfoChatPaneNode: ASDisplayNode, PeerInfoPaneNode, ASScrollViewDelegate, ASGestureRecognizerDelegate {
    private let context: AccountContext
    private let navigationController: () -> NavigationController?
    
    private let chatController: ChatController
    /// The wallpaper Profile v2 owns for its chat tabs (`ProfileChatWallpaper`): with it,
    /// the chat spans the whole pane and its messages pass under the tab strip and the bar, as other tabs' content does.
    private let externalWallpaper: ChatExternalWallpaper?
    /// With it, the wallpaper shown in the chat's area below the strip: a portal of the profile's at that wallpaper's own
    /// position on the screen, clipped there (`peerInfoChatPaneLayout`).
    private let wallpaperClipView: UIView?
    private let wallpaperPortal: PortalView?
    /// The chat's layout is passed on only when it changes (`PeerInfoChatLayoutGate`).
    private var chatLayoutGate = PeerInfoChatLayoutGate()
    
    private let coveringView: UIView
    
    public weak var parentController: ViewController? {
        didSet {
            if self.parentController !== oldValue {
                self.detachChatController()
                if let parentController = self.parentController {
                    self.attachChatController(to: parentController)
                }
            }
        }
    }

    private func attachChatController(to parentController: ViewController) {
        if self.chatController.parent === parentController {
            return
        }
        self.chatController.willMove(toParent: parentController)
        parentController.addChild(self.chatController)
        self.chatController.didMove(toParent: parentController)
    }

    private func detachChatController() {
        guard self.chatController.parent != nil else {
            return
        }
        self.chatController.willMove(toParent: nil)
        self.chatController.removeFromParent()
        self.chatController.didMove(toParent: nil)
    }
    
    private var currentParams: (size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, presentationData: PresentationData)?
    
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
    
    private var searchNavigationContentNode: SearchNavigationContentNode?
    public var navigationContentNode: PeerInfoPanelNodeNavigationContentNode? {
        return self.searchNavigationContentNode
    }
    public var externalDataUpdated: ((ContainedViewLayoutTransition) -> Void)?

    /// The page pins its tabs (a jump in the history while the page is below the pin).
    public var expandIfNeeded: (() -> Void)?

    /// The history's engine, which the profile links under its page (the history on CoreList's backend); nil while the
    /// chat holds the history's scrolling (a poll's add-option field is focused), so the page unlinks it and scrolls alone.
    public var scrollEngine: PhysicsScrollEngine? {
        if self.chatController.historyScrollIsHeld {
            return nil
        }
        return self.chatController.historyScrollEngine
    }

    private var presentationData: PresentationData
    private var presentationDataDisposable: Disposable?
        
    public init(context: AccountContext, chatLocation: ChatLocation, tag: EngineMessage.Tags?, hideTopPanels: Bool = false, externalWallpaper: ChatExternalWallpaper? = nil, navigationController: @escaping () -> NavigationController?) {
        self.context = context
        self.navigationController = navigationController
        self.externalWallpaper = externalWallpaper
        if let externalWallpaper {
            let wallpaperClipView = UIView()
            wallpaperClipView.clipsToBounds = true
            wallpaperClipView.isUserInteractionEnabled = false
            self.wallpaperClipView = wallpaperClipView
            self.wallpaperPortal = externalWallpaper.makeContentPortal()
            if let wallpaperPortal = self.wallpaperPortal {
                wallpaperClipView.addSubview(wallpaperPortal.view)
            }
        } else {
            self.wallpaperClipView = nil
            self.wallpaperPortal = nil
        }
        self.presentationData = context.sharedContext.currentPresentationData.with { $0 }
        
        self.coveringView = UIView()
        
        self.chatController = context.sharedContext.makeChatController(context: context, chatLocation: chatLocation, subject: tag.flatMap { .tag($0) }, botStart: nil, mode: .standard(.embedded(invertDirection: true)), params: (hideTopPanels || externalWallpaper != nil) ? ChatControllerParams(hideTopPanels: hideTopPanels, externalWallpaper: externalWallpaper) : nil)
        self.chatController.navigation_setNavigationController(navigationController())
        
        super.init()
        
        self.clipsToBounds = true
        
        self.presentationDataDisposable = (self.context.sharedContext.presentationData
        |> deliverOnMainQueue).start(next: { [weak self] presentationData in
            guard let self else {
                return
            }
            self.presentationData = presentationData
        })
        
        var peerId: EnginePeer.Id
        var threadId: Int64?
        switch chatLocation {
        case let .peer(peerIdValue):
            peerId = peerIdValue
        case let .replyThread(message):
            peerId = self.context.account.peerId
            threadId = message.threadId
        default:
            fatalError()
        }
        
        let strings = self.presentationData.strings
        self.statusPromise.set(self.context.engine.data.subscribe(
            TelegramEngine.EngineData.Item.Messages.MessageCount(peerId: peerId, threadId: threadId, tag: tag ?? [])
        )
        |> map { count in
            if let count {
                if tag == .polls {
                    return PeerInfoStatusData(text: strings.SharedMedia_PollCount(Int32(count)), isActivity: false, key: .polls)
                } else {
                    return PeerInfoStatusData(text: strings.Conversation_Messages(Int32(count)), isActivity: false, key: .savedMessages)
                }
            } else {
                return nil
            }
        })
        
        self.ready.set(self.chatController.ready.get())
        
        if let wallpaperClipView = self.wallpaperClipView {
            self.view.addSubview(wallpaperClipView)
        }
        self.addSubnode(self.chatController.displayNode)
        self.chatController.displayNode.clipsToBounds = true
        
        self.chatController.embeddedHistoryWillJump = { [weak self] in
            self?.expandIfNeeded?()
        }
        self.chatController.historyScrollIsHeldUpdated = { [weak self] in
            // After the chat's state update: the page re-links (or unlinks) the history on its next update.
            DispatchQueue.main.async {
                self?.externalDataUpdated?(.immediate)
            }
        }

        self.chatController.stateUpdated = { [weak self] transition in
            guard let self else {
                return
            }
            if let contentNode = self.chatController.customNavigationBarContentNode {
                if self.searchNavigationContentNode?.contentNode !== contentNode {
                    self.searchNavigationContentNode = SearchNavigationContentNode(chatController: self.chatController, contentNode: contentNode)
                    self.searchNavigationContentNode?.panelNode = self.chatController.customNavigationPanelNode
                    self.externalDataUpdated?(transition)
                } else if self.searchNavigationContentNode?.panelNode !== self.chatController.customNavigationPanelNode {
                    self.searchNavigationContentNode?.panelNode = self.chatController.customNavigationPanelNode
                    self.externalDataUpdated?(transition.isAnimated ? transition : .animated(duration: 0.4, curve: .spring))
                } else {
                    self.searchNavigationContentNode?.update(transition: transition)
                }
            } else {
                if self.searchNavigationContentNode !== nil {
                    self.searchNavigationContentNode = nil
                    self.externalDataUpdated?(transition)
                }
            }
        }
    }
    
    deinit {
        self.detachChatController()
        self.presentationDataDisposable?.dispose()
    }

    public func ensureMessageIsVisible(id: EngineMessage.Id) {
    }
    
    public func scrollToTop() -> Bool {
        return self.chatController.performScrollToTop()
    }

    public func hitTestResultForScrolling() -> UIView? {
        return nil
    }

    public func brieflyDisableTouchActions() {
    }
    
    public func findLoadedMessage(id: EngineMessage.Id) -> EngineMessage? {
        return nil
    }
    
    public func updateHiddenMedia() {
    }
    
    /// No velocity hand-off: the history is on the page's scroll chain, whose motion carries over by itself.
    public func transferVelocity(_ velocity: CGFloat) {
    }
    
    public func cancelPreviewGestures() {
    }
    
    public func transitionNodeForGallery(messageId: EngineMessage.Id, media: EngineMedia) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        return nil
    }
    
    public func addToTransitionSurface(view: UIView) {
    }
    
    override public func didLoad() {
        super.didLoad()
    }
    
    public func activateSearch() {
        self.chatController.activateSearch(domain: .everything, query: "")
    }
    
    override public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
    
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer.state != .failed, let otherGestureRecognizer = otherGestureRecognizer as? UIPanGestureRecognizer {
            let _ = otherGestureRecognizer
            return true
        } else {
            return false
        }
    }
    
    public func updateSelectedMessages(animated: Bool) {
    }
    
    public func update(size: CGSize, topInset: CGFloat, sideInset: CGFloat, bottomInset: CGFloat, deviceMetrics: DeviceMetrics, visibleHeight: CGFloat, isScrollingLockedAtTop: Bool, expandProgress: CGFloat, navigationHeight: CGFloat, presentationData: PresentationData, synchronous: Bool, transition: ContainedViewLayoutTransition) {
        self.currentParams = (size, topInset, sideInset, bottomInset, visibleHeight, isScrollingLockedAtTop, expandProgress, presentationData)
        
        // With the profile's wallpaper the chat spans the pane, its history starting below the strip (and the Saved search's
        // field) over the wallpaper's portal, clipped below the strip; without it (today's screen) the chat starts there,
        // on its own wallpaper.
        let paneLayout = peerInfoChatPaneLayout(size: size, topInset: topInset, navigationHeight: navigationHeight, hasExternalWallpaper: self.externalWallpaper != nil)
        let chatTopInset = paneLayout.chatTopInset
        let chatFrame = paneLayout.chatFrame
        if let wallpaperClipView = self.wallpaperClipView, let clipFrame = paneLayout.wallpaperClipFrame, let portalFrame = paneLayout.wallpaperPortalFrame {
            transition.updateFrame(view: wallpaperClipView, frame: clipFrame)
            if let wallpaperPortal = self.wallpaperPortal {
                transition.updateFrame(view: wallpaperPortal.view, frame: portalFrame)
            }
        }
        
        if !self.chatController.displayNode.bounds.isEmpty {
            if let contextController = self.chatController.visibleContextController as? ContextController {
                let deltaY = chatFrame.minY - self.chatController.displayNode.frame.minY
                contextController.addRelativeContentOffset(CGPoint(x: 0.0, y: -deltaY * 0.0), transition: transition)
            }
        }
        
        self.coveringView.backgroundColor = presentationData.theme.list.itemBlocksBackgroundColor
        transition.updateFrame(view: self.coveringView, frame: CGRect(origin: CGPoint(x: 0.0, y: -1.0), size: CGSize(width: size.width, height: topInset + 1.0)))
        
        let combinedBottomInset = bottomInset
        transition.updateFrame(node: self.chatController.displayNode, frame: chatFrame)
        self.chatController.updateIsScrollingLockedAtTop(isScrollingLockedAtTop: isScrollingLockedAtTop)
        // The pane is laid out on every step of a profile's scroll; the chat only when its layout changes.
        let chatLayout = ContainerViewLayout(size: chatFrame.size, metrics: LayoutMetrics(widthClass: .compact, heightClass: .compact, orientation: nil), deviceMetrics: deviceMetrics, intrinsicInsets: UIEdgeInsets(top: chatTopInset, left: sideInset, bottom: combinedBottomInset, right: sideInset), safeInsets: UIEdgeInsets(top: chatTopInset + 4.0, left: sideInset, bottom: combinedBottomInset, right: sideInset), reservedCorners: .none, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: UIAccessibility.isVoiceOverRunning, presentedInFormSheet: false)
        if self.chatLayoutGate.admits(chatLayout) {
            self.chatController.containerLayoutUpdated(chatLayout, transition: transition)
        }
    }
    
    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard let result = super.hitTest(point, with: event) else {
            return nil
        }
        return result
    }
}
