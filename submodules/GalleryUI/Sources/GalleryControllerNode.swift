import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwipeToDismissGesture
import AccountContext
import UndoUI
import EdgeEffect
import ComponentFlow
import ComponentDisplayAdapters

private final class GalleryControllerNodeView: UITracingLayerView {
    override var accessibilityElements: [Any]? {
        get {
            guard let node = self.asyncdisplaykit_node as? GalleryControllerNode else {
                return super.accessibilityElements
            }
            return node.accessibilityOrderedSubviews(self.subviews)
        } set(value) {
            super.accessibilityElements = value
        }
    }
}

open class GalleryControllerNode: ASDisplayNode, ASScrollViewDelegate, ASGestureRecognizerDelegate {
    public enum CustomDismissType {
        case `default`
        case simpleAnimation
        case pip
    }
    
    private let context: AccountContext
    
    public var statusBar: StatusBar?
    public var navigationBar: NavigationBar?
    private let titleView: GalleryTitleView?
    
    private let headerEdgeEffectView: EdgeEffectView
    
    public let footerNode: GalleryFooterNode
    public var currentThumbnailContainerNode: GalleryThumbnailContainerNode?
    public var overlayNode: ASDisplayNode?
    public var transitionDataForCentralItem: (() -> ((ASDisplayNode, CGRect, () -> (UIView?, UIView?))?, (UIView) -> Void)?)?
    public var dismiss: (() -> Void)?
    
    public var containerLayout: (CGFloat, ContainerViewLayout)?
    public var backgroundNode: ASDisplayNode
    public var scrollView: UIScrollView
    public var pager: GalleryPagerNode
    
    public var beginCustomDismiss: (GalleryControllerNode.CustomDismissType) -> Void = { _ in }
    public var completeCustomDismiss: (Bool) -> Void = { _ in }
    public var baseNavigationController: () -> NavigationController? = { return nil }
    public var galleryController: () -> ViewController? = { return nil }
    
    private var presentationState = GalleryControllerPresentationState()
    
    private var isDismissed = false
    
    private var didAnimateIn: Bool = false
    public var areControlsHidden = true
    public var controlsVisibilityChanged: ((Bool) -> Void)?
    
    public var animateAlpha = true
    
    public var updateOrientation: ((UIInterfaceOrientation) -> Void)?
    
    public var isBackgroundExtendedOverNavigationBar = true {
        didSet {
            if let (navigationBarHeight, layout) = self.containerLayout {
                self.backgroundNode.frame = CGRect(origin: CGPoint(x: 0.0, y: self.isBackgroundExtendedOverNavigationBar ? 0.0 : navigationBarHeight), size: CGSize(width: layout.size.width, height: layout.size.height - (self.isBackgroundExtendedOverNavigationBar ? 0.0 : navigationBarHeight)))
            }
        }
    }
    
    /// VoiceOver: the navigation bar, then the title (author, date), then the page and its controls, then the footer.
    /// The page is added first and the title after the footer, so UIKit's order would read the page before the bar and
    /// the title last.
    fileprivate func accessibilityOrderedSubviews(_ subviews: [UIView]) -> [Any] {
        var elements: [UIView] = subviews.filter { !$0.isHidden && $0.alpha >= 0.01 && !$0.accessibilityElementsHidden }
        var leading: [UIView] = []
        if let navigationBarView = self.navigationBar?.view, let barIndex = elements.firstIndex(where: { $0 === navigationBarView }) {
            leading.append(elements.remove(at: barIndex))
        }
        if let titleView = self.titleView, let titleIndex = elements.firstIndex(where: { $0 === titleView }) {
            leading.append(elements.remove(at: titleIndex))
        }
        return leading + elements
    }
    
    public init(context: AccountContext, controllerInteraction: GalleryControllerInteraction, titleView: GalleryTitleView?, pageGap: CGFloat = 20.0, disableTapNavigation: Bool = false) {
        self.context = context
        self.backgroundNode = ASDisplayNode()
        self.backgroundNode.backgroundColor = UIColor.black
        self.scrollView = UIScrollView()
        self.scrollView.delaysContentTouches = false
        self.titleView = titleView

        if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
            self.scrollView.contentInsetAdjustmentBehavior = .never
        }
        if #available(iOS 26.0, *) {
            // This scroll view only carries the swipe that dismisses: UIKit's automatic edge effects would blur what lies
            // under it. Closing onto a profile's expanded photo showed its top one as a haze over the status bar and the
            // photo's corners, which went crisp only once the gallery was gone. The gallery draws its own
            // (`headerEdgeEffectView`).
            self.scrollView.topEdgeEffect.isHidden = true
            self.scrollView.bottomEdgeEffect.isHidden = true
            self.scrollView.leftEdgeEffect.isHidden = true
            self.scrollView.rightEdgeEffect.isHidden = true
        }
        
        self.headerEdgeEffectView = EdgeEffectView()
        self.headerEdgeEffectView.isUserInteractionEnabled = false

        self.pager = GalleryPagerNode(pageGap: pageGap, disableTapNavigation: disableTapNavigation)
        let accessibilityStrings = context.sharedContext.currentPresentationData.with { $0 }.strings
        self.pager.accessibilityPageLabel = accessibilityStrings.VoiceOver_Common_Page
        // No "N of M" value: the pager holds a window of the loaded items, not the whole album, so its count would mislead.
        // The title above reads the item's author and date.
        self.footerNode = GalleryFooterNode(controllerInteraction: controllerInteraction)
        
        super.init()
        
        self.setViewBlock({
            return GalleryControllerNodeView()
        })
        
        self.pager.toggleControlsVisibility = { [weak self] in
            if let strongSelf = self {
                strongSelf.setControlsHidden(!strongSelf.areControlsHidden, animated: true)
            }
        }
        
        self.pager.updateControlsVisibility = { [weak self] visible in
            if let strongSelf = self {
                strongSelf.setControlsHidden(!visible, animated: true)
            }
        }
        
        self.pager.controlsVisibility = { [weak self] in
            guard let self else {
                return true
            }
            return !self.areControlsHidden && self.footerNode.alpha != 0.0
        }
        
        self.pager.updateOrientation = { [weak self] orientation in
            if let strongSelf = self {
                strongSelf.updateOrientation?(orientation)
            }
        }
        
        self.pager.dismiss = { [weak self] in
            if let strongSelf = self {
                if let galleryController = strongSelf.galleryController(), galleryController.navigationController != nil {
                    galleryController.dismiss(animated: true)
                    return
                }
                var interfaceAnimationCompleted = false
                var contentAnimationCompleted = true
                
                strongSelf.scrollView.isScrollEnabled = false
                let completion = { [weak self] in
                    if interfaceAnimationCompleted && contentAnimationCompleted {
                        if let dismiss = self?.dismiss {
                            dismiss()
                        }
                    }
                }
                
                if let centralItemNode = strongSelf.pager.centralItemNode(), let (transitionNodeForCentralItem, addToTransitionSurface) = strongSelf.transitionDataForCentralItem?(), let node = transitionNodeForCentralItem {
                    contentAnimationCompleted = false
                    centralItemNode.animateOut(to: node, addToTransitionSurface: addToTransitionSurface, completion: {
                        contentAnimationCompleted = true
                        completion()
                    })
                }
                strongSelf.animateOut(animateContent: false, completion: {
                    interfaceAnimationCompleted = true
                    completion()
                })
            }
        }
                
        self.pager.beginCustomDismiss = { [weak self] animationType in
            if let strongSelf = self {
                strongSelf.beginCustomDismiss(animationType)
            }
        }
        
        self.pager.completeCustomDismiss = { [weak self] isPictureInPicture in
            if let strongSelf = self {
                strongSelf.completeCustomDismiss(isPictureInPicture)
            }
        }
        
        self.pager.baseNavigationController = { [weak self] in
            return self?.baseNavigationController()
        }
        self.pager.galleryController = { [weak self] in
            return self?.galleryController()
        }
        
        self.addSubnode(self.backgroundNode)
        
        self.scrollView.showsVerticalScrollIndicator = false
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.alwaysBounceHorizontal = false
        self.scrollView.alwaysBounceVertical = false
        self.scrollView.clipsToBounds = false
        self.scrollView.delegate = self.wrappedScrollViewDelegate
        self.scrollView.scrollsToTop = false
        self.view.addSubview(self.scrollView)
        
        self.scrollView.addSubview(self.pager.view)
        
        var previousIndex: Int?
        self.pager.centralItemIndexOffsetUpdated = { [weak self] itemsIndexAndProgress in
            if let strongSelf = self {
                if abs(strongSelf.scrollView.contentOffset.y - strongSelf.scrollView.contentSize.height / 3.0) > 0.1 {
                    strongSelf.scrollView.setContentOffset(CGPoint(x: 0.0, y: strongSelf.scrollView.contentSize.height / 3.0), animated: true)
                }
                
                var node: GalleryThumbnailContainerNode?
                var thumbnailContainerVisible = false
                if let layout = strongSelf.containerLayout?.1, layout.size.width < layout.size.height {
                    thumbnailContainerVisible = !strongSelf.areControlsHidden
                }
                if let (updatedItems, index, progress) = itemsIndexAndProgress {
                    if let (centralId, centralItem) = strongSelf.pager.items[index].thumbnailItem() {
                        var items: [GalleryThumbnailItem]
                        var indexes: [Int]
                        
                        if updatedItems != nil || strongSelf.currentThumbnailContainerNode == nil {
                            items = [centralItem]
                            indexes = [index]
                            for i in (0 ..< index).reversed() {
                                if let (id, item) = strongSelf.pager.items[i].thumbnailItem(), id == centralId {
                                    items.insert(item, at: 0)
                                    indexes.insert(i, at: 0)
                                } else {
                                    break
                                }
                            }
                            for i in (index + 1) ..< strongSelf.pager.items.count {
                                if let (id, item) = strongSelf.pager.items[i].thumbnailItem(), id == centralId {
                                    items.append(item)
                                    indexes.append(i)
                                } else {
                                    break
                                }
                            }
                        } else if let currentThumbnailContainerNode = strongSelf.currentThumbnailContainerNode {
                            items = currentThumbnailContainerNode.items
                            indexes = currentThumbnailContainerNode.indexes
                        } else {
                            items = []
                            indexes = []
                            assertionFailure()
                        }
                        
                        var convertedIndex: Int?
                        if let firstIndex = indexes.first {
                            convertedIndex = index - firstIndex
                        }
                        
                        if let convertedIndex = convertedIndex {
                            if strongSelf.currentThumbnailContainerNode?.groupId != centralId {
                                if items.count > 1 {
                                    node = GalleryThumbnailContainerNode(groupId: centralId)
                                }
                            } else {
                                node = strongSelf.currentThumbnailContainerNode
                            }
                            node?.alpha = thumbnailContainerVisible ? 1.0 : 0.0
                            node?.updateItems(items, indexes: indexes, centralIndex: convertedIndex, progress: progress)
                            node?.itemChanged = { [weak self] index in
                                if let strongSelf = self {
                                    let pagerIndex = indexes[index]
                                    strongSelf.pager.transaction(GalleryPagerTransaction(deleteItems: [], insertItems: [], updateItems: [], focusOnItem: pagerIndex, synchronous: false))
                                }
                            }
                        }
                    }
                }
                let previous = previousIndex
                previousIndex = itemsIndexAndProgress?.1
                if node !== strongSelf.currentThumbnailContainerNode {
                    let fromLeft: Bool
                    if let previous = previous, let index = itemsIndexAndProgress?.1 {
                        fromLeft = index > previous
                    } else {
                        fromLeft = true
                    }
                    if let current = strongSelf.currentThumbnailContainerNode {
                        strongSelf.currentThumbnailContainerNode = nil
                        if thumbnailContainerVisible {
                            current.animateOut(toRight: fromLeft)
                            current.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak current] _ in
                                current?.removeFromSupernode()
                            })
                            if let (navigationHeight, layout) = strongSelf.containerLayout, node == nil {
                                strongSelf.containerLayoutUpdated(layout, navigationBarHeight: navigationHeight, transition: .immediate)
                            }
                        }
                    }
                    if let node = node {
                        strongSelf.currentThumbnailContainerNode = node
                        strongSelf.insertSubnode(node, aboveSubnode: strongSelf.footerNode)
                        if let (navigationHeight, layout) = strongSelf.containerLayout, thumbnailContainerVisible {
                            strongSelf.containerLayoutUpdated(layout, navigationBarHeight: navigationHeight, transition: .immediate)
                            node.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                            node.animateIn(fromLeft: fromLeft)
                        }
                    }
                }
            }
        }
        
        self.pager.isInteractingUpdated = { [weak self] isInteracting in
            guard let self else {
                return
            }
            self.titleView?.updateIsInteracting(isInteracting: isInteracting)
        }
    }
    
    override open func didLoad() {
        super.didLoad()
        
        self.view.accessibilityIgnoresInvertColors = true
        self.view.disablesInteractiveTransitionGestureRecognizer = true
    }
    
    /// The title view this gallery hosts (the media gallery's: its bar never takes it), at the size it reports, centred in
    /// its band under the status bar.
    private func layoutHostedTitleView(layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        guard let titleView = self.titleView, titleView.superview === self.view else {
            return
        }
        // The navigation bar's own status height (compact beside iPhone Duo's status island, where the
        // centered title also narrows on both sides so it stays clear of the island).
        let titleStatusBarHeight: CGFloat = layout.navigationBarStatusBarHeight ?? 0.0
        let titleHeight: CGFloat = navigationBarHeight - titleStatusBarHeight - 3.0
        // Centered in the band between the side insets (iPhone Duo's side strip); with equal insets this
        // is the full width's center.
        let bandSize = CGSize(width: layout.size.width - layout.safeInsets.left - layout.safeInsets.right - (44.0 + 16.0 + 8.0) * 2.0 - layout.navigationBarTrailingButtonsInset * 2.0, height: titleHeight)
        var band = CGRect(origin: CGPoint(x: floorToScreenPixels(layout.safeInsets.left + (layout.size.width - layout.safeInsets.left - layout.safeInsets.right - bandSize.width) * 0.5), y: titleStatusBarHeight + 4.0), size: bandSize)
        if self.areControlsHidden {
            band.origin.y -= navigationBarHeight
        }
        let titleSize = titleView.updateLayout(availableSize: band.size, transition: .immediate)
        transition.updateFrame(view: titleView, frame: galleryHostedTitleFrame(band: band, titleSize: titleSize))
    }

    open func containerLayoutUpdated(_ layout: ContainerViewLayout, navigationBarHeight: CGFloat, transition: ContainedViewLayoutTransition) {
        self.containerLayout = (navigationBarHeight, layout)
        
        transition.updateFrame(node: self.backgroundNode, frame: CGRect(origin: CGPoint(x: 0.0, y: self.isBackgroundExtendedOverNavigationBar ? 0.0 : navigationBarHeight), size: CGSize(width: layout.size.width, height: layout.size.height - (self.isBackgroundExtendedOverNavigationBar ? 0.0 : navigationBarHeight))))
        
        transition.updateFrame(node: self.footerNode, frame: CGRect(origin: CGPoint(), size: layout.size))
        
        var edgeEffectFrame = CGRect(origin: CGPoint(), size: CGSize(width: layout.size.width, height: navigationBarHeight))
        let edgeEffectHeight: CGFloat = 120.0
        let edgeEffectOffset: CGFloat = 70.0
        edgeEffectFrame.size.height += edgeEffectOffset
        if self.areControlsHidden {
            edgeEffectFrame.origin.y -= navigationBarHeight
        }
        transition.updateFrame(view: self.headerEdgeEffectView, frame: edgeEffectFrame)
        self.headerEdgeEffectView.update(content: .black, alpha: 0.65, rect: edgeEffectFrame, edge: .top, edgeSize: min(edgeEffectHeight, edgeEffectFrame.height), transition: ComponentTransition(transition))
        transition.updateAlpha(layer: self.headerEdgeEffectView.layer, alpha: self.areControlsHidden ? 0.0 : 0.5)
        
        if let navigationBar = self.navigationBar {
            transition.updateFrame(node: navigationBar, frame: CGRect(origin: CGPoint(x: 0.0, y: self.areControlsHidden ? -navigationBarHeight : 0.0), size: CGSize(width: layout.size.width, height: navigationBarHeight)))
            
            if self.headerEdgeEffectView.superview == nil {
                self.view.insertSubview(self.headerEdgeEffectView, belowSubview: navigationBar.view)
            }
            
            if self.footerNode.supernode == nil {
                self.addSubnode(self.footerNode)
            }
            
            if let titleView = self.titleView {
                if titleView.superview == nil {
                    self.view.addSubview(titleView)
                }
                ComponentTransition(transition).animateView {
                    titleView.alpha = self.areControlsHidden ? 0.0 : 1.0
                }
            }
            // A title view the navigation bar has taken (the avatar gallery's, its item title view) is the bar's to place:
            // placed here as well, it went back to the screen's centre on every layout and the bar slid it to its own
            // place again.
            if let titleView = self.titleView, titleView.superview === self.view {
                if titleView.requestUpdate == nil {
                    // Its size follows its content: a change places it again here (the bar sets its own when it takes
                    // the view).
                    titleView.requestUpdate = { [weak self] transition in
                        guard let self, let (navigationBarHeight, layout) = self.containerLayout else {
                            return
                        }
                        self.layoutHostedTitleView(layout: layout, navigationBarHeight: navigationBarHeight, transition: transition)
                    }
                }
                self.layoutHostedTitleView(layout: layout, navigationBarHeight: navigationBarHeight, transition: transition)
            }
        }
            
        var thumbnailPanelHeight: CGFloat = 0.0
        if let currentThumbnailContainerNode = self.currentThumbnailContainerNode {
            let panelHeight: CGFloat = 30.0
            thumbnailPanelHeight = panelHeight + 22.0
            
            var buttonPanelInsets = UIEdgeInsets()
            buttonPanelInsets.left = 8.0
            buttonPanelInsets.right = 8.0
            buttonPanelInsets.bottom = layout.intrinsicInsets.bottom + 8.0
            if buttonPanelInsets.bottom <= 32.0 {
                buttonPanelInsets.left += 18.0
                buttonPanelInsets.right += 18.0
            }
            
            // Beside a side strip (iPhone Duo) the ribbon keeps to the footer buttons' band, so its selected thumbnail
            // centers above them: near the bottom it spans the strip, keeping clear only of a corner block at the bottom.
            // Equal insets keep the screen-wide ribbon.
            let bottomInsets = layout.bottomEdgeSideInsets()
            let thumbnailsBandMinX: CGFloat = layout.safeInsets.left != layout.safeInsets.right ? bottomInsets.left : 0.0
            let thumbnailsBandWidth: CGFloat = layout.safeInsets.left != layout.safeInsets.right ? layout.size.width - bottomInsets.left - bottomInsets.right : layout.size.width
            let thumbnailsFrame = CGRect(origin: CGPoint(x: thumbnailsBandMinX, y: layout.size.height - 60.0 - panelHeight - buttonPanelInsets.bottom + (self.areControlsHidden ? 106.0 : 0.0)), size: CGSize(width: thumbnailsBandWidth, height: panelHeight))
            transition.updateFrame(node: currentThumbnailContainerNode, frame: thumbnailsFrame)
            currentThumbnailContainerNode.updateLayout(size: thumbnailsFrame.size, transition: transition)
            
            self.updateThumbnailContainerNodeAlpha(transition)
        }
        
        self.footerNode.updateLayout(layout, navigationBarHeight: navigationBarHeight, footerContentNode: self.presentationState.footerContentNode, overlayContentNode: self.presentationState.overlayContentNode, thumbnailPanelHeight: thumbnailPanelHeight, isHidden: self.areControlsHidden, transition: transition)
    
        let previousContentHeight = self.scrollView.contentSize.height
        let previousVerticalOffset = self.scrollView.contentOffset.y
        
        self.scrollView.frame = CGRect(origin: CGPoint(), size: layout.size)
        self.scrollView.contentSize = CGSize(width: 0.0, height: layout.size.height * 3.0)
        
        if previousContentHeight.isEqual(to: 0.0) {
            self.scrollView.contentOffset = CGPoint(x: 0.0, y: self.scrollView.contentSize.height / 3.0)
        } else {
            self.scrollView.contentOffset = CGPoint(x: 0.0, y: previousVerticalOffset * self.scrollView.contentSize.height / previousContentHeight)
        }
        
        self.pager.frame = CGRect(origin: CGPoint(x: 0.0, y: layout.size.height), size: layout.size)

        self.pager.containerLayoutUpdated(layout, navigationBarHeight: self.areControlsHidden ? 0.0 : navigationBarHeight, transition: transition)
    }
    
    open func setControlsHidden(_ hidden: Bool, animated: Bool) {
        guard self.areControlsHidden != hidden && (!self.isDismissed || hidden) else {
            return
        }
        if hidden && !self.isDismissed && isVoiceOverRunningForLayout {
            // VoiceOver: hidden controls are out of reach (Share, Edit, Delete, More, the title), and a double tap on the
            // picture, a video starting to play or turning to landscape would hide them with nothing telling the user
            // how to bring them back.
            return
        }
        self.areControlsHidden = hidden
        self.controlsVisibilityChanged?(!hidden)
        if animated {
            let alpha: CGFloat = self.areControlsHidden ? 0.0 : 1.0
            UIView.animate(withDuration: 0.3, animations: {
                self.navigationBar?.alpha = alpha
                self.statusBar?.updateAlpha(alpha, transition: .animated(duration: 0.3, curve: .easeInOut))
            })
            self.footerNode.setVisibilityAlpha(alpha, animated: animated)
            self.updateThumbnailContainerNodeAlpha(animated ? .animated(duration: 0.3, curve: .easeInOut) : .immediate)
            
            if let (navigationBarHeight, layout) = self.containerLayout {
                self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .animated(duration: 0.4, curve: .spring))
            }
        } else {
            let alpha: CGFloat = self.areControlsHidden ? 0.0 : 1.0
            self.navigationBar?.alpha = alpha
            self.statusBar?.updateAlpha(alpha, transition: .immediate)
            self.footerNode.setVisibilityAlpha(alpha, animated: animated)
            self.updateThumbnailContainerNodeAlpha(.immediate)
            
            if let (navigationBarHeight, layout) = self.containerLayout {
                self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: .immediate)
            }
        }
    }

    open func updateThumbnailContainerNodeAlpha(_ transition: ContainedViewLayoutTransition) {
        if let currentThumbnailContainerNode = self.currentThumbnailContainerNode, let layout = self.containerLayout?.1 {
            let visible = layout.size.width < layout.size.height && !self.areControlsHidden
            transition.updateAlpha(node: currentThumbnailContainerNode, alpha: visible ? 1.0 : 0.0)
        }
    }
    
    open func animateIn(animateContent: Bool, useSimpleAnimation: Bool) {
        self.didAnimateIn = true
        
        let duration: Double = animateContent ? 0.2 : 0.3
        
        let backgroundColor = self.backgroundNode.backgroundColor ?? .black
        
        self.statusBar?.alpha = 0.0
        self.navigationBar?.alpha = 0.0
        self.headerEdgeEffectView.alpha = 0.0
        self.titleView?.alpha = 0.0
        self.currentThumbnailContainerNode?.alpha = 0.0
        
        self.backgroundNode.layer.animate(from: backgroundColor.withAlphaComponent(0.0).cgColor, to: backgroundColor.cgColor, keyPath: "backgroundColor", timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: 0.15)
        
        UIView.animate(withDuration: 0.15, delay: 0.0, options: [.curveLinear], animations: {
            if !self.areControlsHidden {
                self.statusBar?.alpha = 1.0
                self.navigationBar?.alpha = 1.0
                self.updateThumbnailContainerNodeAlpha(.immediate)
            }
        })
        
        if !self.areControlsHidden {
            self.footerNode.animateIn(transition: .animated(duration: 0.15, curve: .linear))
            
            ComponentTransition.easeInOut(duration: 0.15).animateView {
                self.headerEdgeEffectView.alpha = 0.5
                self.titleView?.alpha = 1.0
            }
        } else {
            self.footerNode.animateIn(transition: .immediate)
            self.footerNode.setVisibilityAlpha(0.0, animated: false)
        }
        
        if animateContent {
            self.scrollView.layer.animateBounds(from: self.scrollView.layer.bounds.offsetBy(dx: 0.0, dy: -self.scrollView.layer.bounds.size.height), to: self.scrollView.layer.bounds, duration: 0.4, timingFunction: kCAMediaTimingFunctionSpring)
        } else if useSimpleAnimation {
            self.scrollView.layer.animateAlpha(from: 0.0, to: 1.0, duration: duration)
        }
        
        if let chatController = self.baseNavigationController()?.topViewController as? ChatController {
            chatController.updatePushedTransition(1.0, transition: .animated(duration: 0.45, curve: .customSpring(damping: 180.0, initialVelocity: 0.0)))
        }
    }
    
    open func animateOut(animateContent: Bool, completion: @escaping () -> Void) {        
        self.isDismissed = true
        
        self.pager.isScrollEnabled = false
        
        var contentAnimationCompleted = true
        var interfaceAnimationCompleted = false
        
        let intermediateCompletion = {
            if contentAnimationCompleted && interfaceAnimationCompleted {
                completion()
            }
        }
        
        if let backgroundColor = self.backgroundNode.backgroundColor {
            let updatedColor = backgroundColor.withAlphaComponent(0.0)
            self.backgroundNode.backgroundColor = updatedColor
            self.backgroundNode.layer.animate(from: backgroundColor.cgColor, to: updatedColor.cgColor, keyPath: "backgroundColor", timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: 0.1)
        }
        UIView.animate(withDuration: 0.1, animations: {
            self.statusBar?.alpha = 0.0
            self.navigationBar?.alpha = 0.0
            self.currentThumbnailContainerNode?.alpha = 0.0
        }, completion: { _ in
            interfaceAnimationCompleted = true
            intermediateCompletion()
        })
        ComponentTransition.easeInOut(duration: 0.1).animateView {
            self.headerEdgeEffectView.alpha = 0.0
            self.titleView?.alpha = 0.0
        }
        
        self.footerNode.animateOut(transition: .animated(duration: 0.1, curve: .easeInOut))
        
        if animateContent {
            contentAnimationCompleted = false
            self.scrollView.layer.animateBounds(from: self.scrollView.layer.bounds, to: self.scrollView.layer.bounds.offsetBy(dx: 0.0, dy: -self.scrollView.layer.bounds.size.height), duration: 0.25, timingFunction: CAMediaTimingFunctionName.linear.rawValue, removeOnCompletion: false, completion: { _ in
                contentAnimationCompleted = true
                intermediateCompletion()
            })
        } else if self.animateAlpha {
            self.scrollView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                contentAnimationCompleted = true
                intermediateCompletion()
            })
        }
    }
    
    open func updateDismissTransition(_ value: CGFloat) {
    }
    
    open func updateDistanceFromEquilibrium(_ value: CGFloat) {
    }
    
    open func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard !self.isDismissed else {
            return
        }
        let distanceFromEquilibrium = scrollView.contentOffset.y - scrollView.contentSize.height / 3.0
        
        let transition = 1.0 - min(1.0, max(0.0, abs(distanceFromEquilibrium) / 50.0))
        let backgroundTransition = 1.0 - min(1.0, max(0.0, abs(distanceFromEquilibrium) / 80.0))
        self.backgroundNode.backgroundColor = self.backgroundNode.backgroundColor?.withAlphaComponent(backgroundTransition)
        
        self.updateThumbnailContainerNodeAlpha(.immediate)
        
        if !self.areControlsHidden {
            if transition < 0.5 {
                self.statusBar?.statusBarStyle = .Ignore
            } else {
                self.statusBar?.statusBarStyle = .White
            }
            self.navigationBar?.alpha = transition
            
            if let currentThumbnailContainerNode = self.currentThumbnailContainerNode, let layout = self.containerLayout?.1, layout.size.width < layout.size.height {
                currentThumbnailContainerNode.alpha = transition
            }
        }
        self.footerNode.alpha = transition
        
        self.updateDismissTransition(transition)
        self.updateDistanceFromEquilibrium(distanceFromEquilibrium)
        
        if scrollView.isDragging, let chatController = self.baseNavigationController()?.topViewController as? ChatController {
            let transition = 1.0 - min(1.0, max(0.0, abs(distanceFromEquilibrium) / 150.0))
            chatController.updatePushedTransition(transition, transition: .immediate)
        }
        
        if let overlayNode = self.overlayNode {
            overlayNode.alpha = transition
        }
        self.headerEdgeEffectView.alpha = transition * 0.5
        self.titleView?.alpha = transition
    }
    
    open func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        targetContentOffset.pointee = scrollView.contentOffset
        
        let distanceFromEquilibrium = scrollView.contentOffset.y - scrollView.contentSize.height / 3.0
        let minimalDismissDistance = scrollView.contentSize.height / 12.0
        if abs(velocity.y) > 1.0 || abs(distanceFromEquilibrium) > minimalDismissDistance {
            if distanceFromEquilibrium > 1.0, let centralItemNode = self.pager.centralItemNode(), centralItemNode.maybePerformActionForSwipeDismiss() {
                if let chatController = self.baseNavigationController()?.topViewController as? ChatController {
                    let presentationData = self.context.sharedContext.currentPresentationData.with({ $0 })
                    chatController.present(UndoOverlayController(
                        presentationData: presentationData,
                        content: .hidArchive(title: presentationData.strings.MediaGallery_ToastVideoPip_Title, text: presentationData.strings.MediaGallery_ToastVideoPip_Text, undo: false),
                        elevatedLayout: false, action: { _ in true }
                    ), in: .current)
                }
                
                return
            }
            
            if distanceFromEquilibrium < -1.0, let centralItemNode = self.pager.centralItemNode(), centralItemNode.maybePerformActionForSwipeDownDismiss() {
            }
            
            if let backgroundColor = self.backgroundNode.backgroundColor {
                self.backgroundNode.layer.animate(from: backgroundColor, to: UIColor(white: 0.0, alpha: 0.0).cgColor, keyPath: "backgroundColor", timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: 0.2, removeOnCompletion: false)
            }
            
            var interfaceAnimationCompleted = false
            var contentAnimationCompleted = true
            
            self.scrollView.isScrollEnabled = false
            let completion = { [weak self] in
                if interfaceAnimationCompleted && contentAnimationCompleted {
                    if let dismiss = self?.dismiss {
                        dismiss()
                    }
                }
            }
            
            if let chatController = self.baseNavigationController()?.topViewController as? ChatController {
                chatController.updatePushedTransition(0.0, transition: .animated(duration: 0.45, curve: .customSpring(damping: 180.0, initialVelocity: 0.0)))
            }
            
            if let centralItemNode = self.pager.centralItemNode(), let (transitionNodeForCentralItem, addToTransitionSurface) = self.transitionDataForCentralItem?(), let node = transitionNodeForCentralItem {
                contentAnimationCompleted = false
                centralItemNode.animateOut(to: node, addToTransitionSurface: addToTransitionSurface, completion: {
                    contentAnimationCompleted = true
                    completion()
                })
            }
            
            self.animateOut(animateContent: false, completion: {
                interfaceAnimationCompleted = true
                completion()
            })
            
            if contentAnimationCompleted {
                contentAnimationCompleted = false
                self.scrollView.layer.animateBounds(from: self.scrollView.layer.bounds, to: self.scrollView.layer.bounds.offsetBy(dx: 0.0, dy: self.scrollView.layer.bounds.size.height * (velocity.y < 0.0 ? -1.0 : 1.0)), duration: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue, removeOnCompletion: false, completion: { _ in
                    contentAnimationCompleted = true
                    completion()
                })
            }
        } else {
            self.scrollView.setContentOffset(CGPoint(x: 0.0, y: self.scrollView.contentSize.height / 3.0), animated: true)
            
            if let chatController = self.baseNavigationController()?.topViewController as? ChatController {
                chatController.updatePushedTransition(1.0, transition: .animated(duration: 0.45, curve: .customSpring(damping: 180.0, initialVelocity: 0.0)))
            }
        }
    }
    
    open func updatePresentationState(_ f: (GalleryControllerPresentationState) -> GalleryControllerPresentationState, transition: ContainedViewLayoutTransition) {
        var transition = transition
        if !self.didAnimateIn {
            transition = .immediate
        }
        self.presentationState = f(self.presentationState)
        if let (navigationBarHeight, layout) = self.containerLayout {
            self.containerLayoutUpdated(layout, navigationBarHeight: navigationBarHeight, transition: transition)
        }
    }
    
    @objc private func panGesture(_ recognizer: SwipeToDismissGestureRecognizer) {
        switch recognizer.state {
            case .began:
                break
            case .changed:
                break
            case .ended:
                break
            case .cancelled:
                break
            default:
                break
        }
    }
    
    open override func accessibilityPerformEscape() -> Bool {
        if let controller = self.galleryController() {
            controller.dismiss(animated: true)
            return true
        }
        return false
    }
}
