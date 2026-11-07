import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import UIKitRuntimeUtils
import Display
import DirectionalPanGesture
import TelegramPresentationData
import MapKit
import WebKit
import ComponentFlow
import EdgeEffect

private let overflowInset: CGFloat = 0.0

public func attachmentDefaultTopInset(layout: ContainerViewLayout?) -> CGFloat {
    guard let layout = layout else {
        return 210.0
    }
    if case .compact = layout.metrics.widthClass {
        var factor: CGFloat = 0.2488
        if layout.size.width <= 320.0 {
            factor = 0.15
        }
        return floor(max(layout.size.width, layout.size.height) * factor)
    } else {
        return 210.0
    }
}

/// `updateCornerRadius(layer:)` where the OS has no per-corner radii, from the radius on screen when it interrupts
/// a running animation (a drag released while its corners still round, a close as they square).
private func updateCornerRadiusFromPresentation(layer: CALayer, cornerRadius: CGFloat, transition: ContainedViewLayoutTransition) {
    if layer.animation(forKey: "cornerRadius") != nil, let presentation = layer.presentation() {
        layer.removeAnimation(forKey: "cornerRadius")
        layer.cornerRadius = presentation.cornerRadius
    }
    transition.updateCornerRadius(layer: layer, cornerRadius: cornerRadius)
}

final class AttachmentContainer: ASDisplayNode, ASGestureRecognizerDelegate {
    private let glass: Bool
    private let hasPill: Bool
    private let roundsTopCornersInRegularLayout: Bool
    
    let wrappingNode: ASDisplayNode
    let clipNode: ASDisplayNode
    let bottomClipNode: ASDisplayNode
    let container: NavigationContainer

    /// The sheet's corner radii in the current layout, each corner independent. The top pair is
    /// drawn by `clipNode`, the bottom pair by `bottomClipNode` (it hangs 100pt above the sheet, so only
    /// its bottom corners show), with per-corner `cornerRadii` where the OS has them. The attach-button
    /// morph starts and ends on this shape. A full-screen child at rest squares them (`isSquaringCorners`).
    private(set) var sheetCornerRadii = CornerRadii(uniform: 0.0)

    /// Off while the attach-button morph clips the sheet with its own shape.
    var suppressesBottomCorners = false {
        didSet {
            if self.suppressesBottomCorners != oldValue {
                self.applyBottomCornerRadii(transition: .immediate)
            }
        }
    }

    /// A full-screen child at rest covers the whole screen, so the sheet's corners are square there: the display's own
    /// corners round it on a device, and a screenshot, which has no display mask, shows nothing of what is behind the
    /// sheet in them (#194). A drag that moves the sheet rounds them to `sheetCornerRadii`, and so does
    /// `holdsCornersRounded`. Regular width has only the bottom pair to square (its full-screen top is square).
    private var isSquaringCorners = false

    /// A full-screen child in its place: expanded, not collapsed into a card below the top (a drag can collapse it).
    private var isFullscreenInPlace = false

    /// Set by the controller while the sheet leaves its place for a reason the container does not see: opening,
    /// closing, minimized, the attach-button morph. A full-screen child's corners stay rounded until it is clear.
    private var holdsCornersRounded = false

    /// The radii the sheet shows now: `sheetCornerRadii`, square at rest in full screen, without the bottom pair while
    /// the morph clips the sheet. The close's morph starts from it.
    var presentedCornerRadii: CornerRadii {
        // Mid-animation too.
        if CALayer.cornerRadiiSupported {
            if let top = self.clipNode.layer.presentation()?.cornerRadii, let bottom = self.bottomClipNode.layer.presentation()?.cornerRadii {
                return CornerRadii(topLeft: top.topLeft, topRight: top.topRight, bottomLeft: bottom.bottomLeft, bottomRight: bottom.bottomRight)
            }
        } else if let top = self.clipNode.layer.presentation()?.cornerRadius, let bottom = self.bottomClipNode.layer.presentation()?.cornerRadius {
            return CornerRadii(topLeft: top, topRight: top, bottomLeft: max(top, bottom), bottomRight: max(top, bottom))
        }
        let top = self.isSquaringCorners ? 0.0 : self.sheetCornerRadii.topLeft
        let isBottomSquare = self.suppressesBottomCorners || self.isSquaringCorners
        return CornerRadii(topLeft: top, topRight: top, bottomLeft: isBottomSquare ? 0.0 : self.sheetCornerRadii.bottomLeft, bottomRight: isBottomSquare ? 0.0 : self.sheetCornerRadii.bottomRight)
    }

    func setHoldsCornersRounded(_ holdsCornersRounded: Bool, transition: ContainedViewLayoutTransition) {
        guard self.holdsCornersRounded != holdsCornersRounded else {
            return
        }
        self.holdsCornersRounded = holdsCornersRounded
        guard let (layout, _, _) = self.validLayout else {
            return
        }
        self.isSquaringCorners = self.squaresCorners()
        if case .compact = layout.metrics.widthClass {
            self.applyTopCornerRadius(transition: transition)
        }
        self.applyBottomCornerRadii(transition: transition)
    }

    /// What `clipNode` and `bottomClipNode` were last given, so a layout that leaves them unchanged does not cut short
    /// a running corner animation. Nil until a compact layout sets the top pair.
    private var appliedTopCornerRadius: CGFloat?
    private var appliedBottomCornerRadii: CornerRadii?
    private let pillView: UIImageView
    
    private(set) var isReady: Bool = false
    private(set) var dismissProgress: CGFloat = 0.0
    var isReadyUpdated: (() -> Void)?
    var updateDismissProgress: ((CGFloat, ContainedViewLayoutTransition) -> Void)?
    var interactivelyDismissed: ((CGFloat) -> Bool)?
    var controllerRemoved: ((ViewController) -> Void)?
    
    var shouldCancelPanGesture: (() -> Bool)?
    var requestDismiss: (() -> Void)?
    
    var updateModalProgress: ((CGFloat, CGFloat, CGRect, ContainedViewLayoutTransition) -> Void)?
    
    private var isUpdatingState = false
    private var isDismissed = false
    private var isInteractiveDimissEnabled = true
    
    private let isFullSize: Bool
    public private(set) var isExpanded = false
    
    private var validLayout: (layout: ContainerViewLayout, controllers: [AttachmentContainable], coveredByModalTransition: CGFloat)?
    
    var keyboardViewManager: KeyboardViewManager? {
        didSet {
            if self.keyboardViewManager !== oldValue {
                self.container.keyboardViewManager = self.keyboardViewManager
            }
        }
    }
    
    var canHaveKeyboardFocus: Bool = false {
        didSet {
            self.container.canHaveKeyboardFocus = self.canHaveKeyboardFocus
        }
    }
    
    var presentationData: PresentationData {
        didSet {
            self.pillView.tintColor = self.pillColor
        }
    }

    private var pillIsLight = false
    private weak var pillIsLightOwner: AnyObject?

    private var pillColor: UIColor {
        if self.pillIsLight {
            return UIColor(white: 1.0, alpha: 0.45)
        }
        return self.presentationData.theme.list.itemPrimaryTextColor.withMultipliedAlpha(self.presentationData.theme.overallDarkAppearance ? 0.2 : 0.07)
    }

    func updatePillIsLight(_ isLight: Bool, owner: AnyObject, transition: ContainedViewLayoutTransition) {
        self.pillIsLightOwner = isLight ? owner : nil
        self.setPillIsLight(isLight, transition: transition)
    }

    private func setPillIsLight(_ isLight: Bool, transition: ContainedViewLayoutTransition) {
        guard self.pillIsLight != isLight else {
            return
        }
        self.pillIsLight = isLight
        let color = self.pillColor
        if case let .animated(duration, _) = transition {
            UIView.animate(withDuration: duration, animations: {
                self.pillView.tintColor = color
            })
        } else {
            self.pillView.tintColor = color
        }
    }
    
    private var panGestureRecognizer: UIPanGestureRecognizer?
    
    var isPanningUpdated: (Bool) -> Void = { _ in }
    var isExpandedUpdated: (Bool) -> Void = { _ in }
    var isPanGestureEnabled: (() -> Bool)?
    var isInnerPanGestureEnabled: (() -> Bool)?
    var onExpandAnimationCompleted: () -> Void = {}
    
    init(presentationData: PresentationData, isFullSize: Bool, glass: Bool, hasPill: Bool, roundsTopCornersInRegularLayout: Bool = false) {
        self.presentationData = presentationData
        self.isFullSize = isFullSize
        if isFullSize {
            self.isExpanded = true
        }
        self.glass = glass
        self.hasPill = hasPill
        self.roundsTopCornersInRegularLayout = roundsTopCornersInRegularLayout
        
        self.wrappingNode = ASDisplayNode()
        self.clipNode = ASDisplayNode()
        self.bottomClipNode = ASDisplayNode()
        self.bottomClipNode.clipsToBounds = true
        
        var controllerRemovedImpl: ((ViewController) -> Void)?
        self.container = NavigationContainer(isFlat: false, controllerRemoved: { c in
            controllerRemovedImpl?(c)
        })
        self.container.clipsToBounds = true
        self.container.overflowInset = overflowInset
        self.container.shouldAnimateDisappearance = true
                
        self.pillView = UIImageView()
        self.pillView.image = generateStretchableFilledCircleImage(diameter: 5.0, color: .white)?.withRenderingMode(.alwaysTemplate)
        self.pillView.tintColor = self.presentationData.theme.list.itemPrimaryTextColor.withMultipliedAlpha(self.presentationData.theme.overallDarkAppearance ? 0.2 : 0.07)
        
        super.init()
        
        self.addSubnode(self.wrappingNode)
        self.wrappingNode.addSubnode(self.clipNode)
        self.clipNode.addSubnode(self.bottomClipNode)
        self.bottomClipNode.addSubnode(self.container)
        
        self.isReady = self.container.isReady
        self.container.isReadyUpdated = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            if !strongSelf.isReady {
                strongSelf.isReady = true
                if !strongSelf.isUpdatingState {
                    strongSelf.isReadyUpdated?()
                }
            }
        }
        
        //applySmoothRoundedCorners(self.container.layer)
        
        controllerRemovedImpl = { [weak self] c in
            self?.controllerRemoved?(c)
        }
    }
    
    override func didLoad() {
        super.didLoad()
        
        let panRecognizer = UIPanGestureRecognizer(target: self, action: #selector(self.panGesture(_:)))
        panRecognizer.delegate = self.wrappedGestureRecognizerDelegate
        panRecognizer.delaysTouchesBegan = false
        panRecognizer.cancelsTouchesInView = true
        self.panGestureRecognizer = panRecognizer
        self.wrappingNode.view.addGestureRecognizer(panRecognizer)
                
        if self.hasPill {
            self.clipNode.view.addSubview(self.pillView)
        }
        
        self.clipNode.layer.cornerCurve = .continuous
        self.bottomClipNode.layer.cornerCurve = .continuous
    }
    
    func cancelPanGesture() {
        if let panGestureRecognizer = self.panGestureRecognizer, panGestureRecognizer.isEnabled {
            self.panGestureArguments?.content?.attachmentSetContentBounces(true)
            if self.contentHeld {
                self.contentHeld = false
                self.panGestureArguments?.content?.attachmentSetContentHeldAtTop(false)
            }
            self.panGestureArguments = nil
            panGestureRecognizer.isEnabled = false
            panGestureRecognizer.isEnabled = true
        }
    }
    
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if let (layout, _, _) = self.validLayout {
            if case .regular = layout.metrics.widthClass {
                return false
            }
            
            if let isPanGestureEnabled = self.isPanGestureEnabled {
                if !isPanGestureEnabled() {
                    return false
                }
            }
            if let isInnerPanGestureEnabled = self.isInnerPanGestureEnabled, !isInnerPanGestureEnabled() {
                func findWebViewAncestor(view: UIView?) -> WKWebView? {
                    guard let view else {
                        return nil
                    }
                    if let view = view as? WKWebView {
                        return view
                    } else if view != self.view {
                        return findWebViewAncestor(view: view.superview)
                    } else {
                        return nil
                    }
                }
                if let otherView = self.hitTest(gestureRecognizer.location(in: self.view), with: nil), let _ = findWebViewAncestor(view: otherView) {
                    return false
                }
            }
        }
        if let panGestureRecognizer = self.panGestureRecognizer, gestureRecognizer === panGestureRecognizer {
            let hitView = self.hitTest(gestureRecognizer.location(in: self.view), with: nil)
            if let content = self.findScrollableContent(view: hitView) {
                if content.attachmentBlocksContainerPan || panGestureRecognizer.numberOfTouches > 1 {
                    return false
                }
            }
        }
        return true
    }
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard gestureRecognizer === self.panGestureRecognizer else {
            return true
        }

        var currentView = touch.view
        while let view = currentView, view !== self.wrappingNode.view {
            if view.disablesInteractiveModalDismiss {
                return false
            }
            currentView = view.superview
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if let _ = gestureRecognizer as? UIPanGestureRecognizer, otherGestureRecognizer is UIPanGestureRecognizer {
            if let _ = otherGestureRecognizer.view?.superview as? MKMapView {
                return false
            }
            if let view = otherGestureRecognizer.view, view.description.contains("WKChildScroll") {
                return false
            }
            if let _ = otherGestureRecognizer.view?.asyncdisplaykit_node as? CollectionIndexNode {
                return false
            }
            return true
        }
        if gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer is UILongPressGestureRecognizer {
            return true
        }
        if gestureRecognizer === self.panGestureRecognizer, otherGestureRecognizer is UIPinchGestureRecognizer, self.findScrollableContent(view: otherGestureRecognizer.view) != nil {
            return true
        }
        return false
    }
    
    var isTracking: Bool {
        return self.panGestureArguments != nil
    }
    
    private var isAnimating = false
    var isPanning: Bool {
        return self.panGestureArguments != nil || self.isAnimating
    }
    
    private var panGestureArguments: (topInset: CGFloat, offset: CGFloat, scrollView: UIScrollView?, listNode: ListView?, content: AttachmentScrollableContent?, isFullSize: Bool)?
    private var contentHeld = false
    private var contentLastTranslation: CGFloat = 0.0
    @objc func panGesture(_ recognizer: UIPanGestureRecognizer) {
        guard let (layout, controllers, coveredByModalTransition) = self.validLayout, let lastController = controllers.last else {
            return
        }
        
        // A child that fills the screen beside a status island (iPhone Duo, unfolded portrait) opens like landscape.
        let isLandscape = layout.orientation == .landscape || (layout.topBarStatusIsland != nil && lastController.fillsScreenBesideStatusIsland)
        let edgeTopInset = isLandscape ? 0.0 : attachmentDefaultTopInset(layout: layout)
    
        let completion = {
            self.isAnimating = false
            guard self.panGestureArguments == nil else {
                return
            }
            self.isPanningUpdated(false)
        }
        
        switch recognizer.state {
            case .began:
                // Keep the gesture mode stable even if input focus changes during the drag.
                let isFullSize = self.isFullSize || !lastController.allowsCollapsing
                if isFullSize {
                    self.isExpanded = true
                }

                let point = recognizer.location(in: self.view)
                let currentHitView = self.hitTest(point, with: nil)
                
                let content = self.findScrollableContent(view: currentHitView)
                var scrollViewAndListNode = content == nil ? self.findScrollView(view: currentHitView) : nil
                if scrollViewAndListNode?.0.frame.height == self.frame.width || scrollViewAndListNode?.0.isDescendant(of: self.view) == false {
                    scrollViewAndListNode = nil
                }
                let scrollView = scrollViewAndListNode?.0
                let listNode = scrollViewAndListNode?.1
            
                let topInset: CGFloat
                if self.isExpanded {
                    topInset = 0.0
                } else {
                    topInset = edgeTopInset
                }
                
                self.contentHeld = false
                self.contentLastTranslation = 0.0
                if let content, content.attachmentContentOffset <= 1.0 {
                    self.contentHeld = true
                    content.attachmentSetContentHeldAtTop(true)
                }
                self.panGestureArguments = (topInset, 0.0, scrollView, listNode, content, isFullSize)
            case .changed:
                guard let (topInset, panOffset, scrollView, listNode, content, isFullSize) = self.panGestureArguments else {
                    return
                }
                if let content, content.attachmentBlocksContainerPan || recognizer.numberOfTouches > 1 {
                    self.cancelPanGesture()
                    return
                }
                let visibleContentOffset = listNode?.visibleContentOffset()
                let contentOffset = scrollView?.contentOffset.y ?? 0.0
            
                var translation = recognizer.translation(in: self.view).y

                var currentOffset = topInset + translation
            
                let epsilon = 1.0
                if case let .known(value) = visibleContentOffset, value <= epsilon {
                    if let scrollView = scrollView {
                        scrollView.bounces = false
                        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: 0.0), animated: false)
                    }
                } else if let scrollView = scrollView, contentOffset <= -scrollView.contentInset.top + epsilon {
                    scrollView.bounces = false
                    scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.contentInset.top), animated: false)
                } else if let scrollView = scrollView {
                    translation = panOffset
                    currentOffset = topInset + translation
                    if self.isExpanded {
                        recognizer.setTranslation(CGPoint(), in: self.view)
                    } else if currentOffset > 0.0 {
                        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.contentInset.top), animated: false)
                    }
                } else if let content {
                    let rawTranslation = translation
                    let delta = rawTranslation - self.contentLastTranslation
                    self.contentLastTranslation = rawTranslation
                    var sheetTranslation = panOffset
                    if self.contentHeld {
                        sheetTranslation += delta
                        if sheetTranslation < -topInset {
                            sheetTranslation = -topInset
                            self.contentHeld = false
                            content.attachmentSetContentHeldAtTop(false)
                        }
                    } else if delta > 0.0, content.attachmentContentOffset <= epsilon {
                        self.contentHeld = true
                        content.attachmentSetContentHeldAtTop(true)
                        sheetTranslation += delta
                    }
                    translation = sheetTranslation
                    currentOffset = topInset + translation
                }
                
                self.panGestureArguments = (topInset, translation, scrollView, listNode, content, isFullSize)
                
                if !self.isExpanded {
                    if currentOffset > 0.0, let scrollView = scrollView {
                        scrollView.panGestureRecognizer.setTranslation(CGPoint(), in: scrollView)
                    }
                }
            
                if !self.isExpanded || isFullSize, translation > 40.0, let shouldCancelPanGesture = self.shouldCancelPanGesture, shouldCancelPanGesture() {
                    if lastController.isMinimizable {
                        
                    } else {
                        self.cancelPanGesture()
                        self.requestDismiss?()
                        return
                    }
                }
            
                var bounds = self.bounds
                if self.isExpanded && !isFullSize {
                    bounds.origin.y = -max(0.0, translation - edgeTopInset)
                } else {
                    bounds.origin.y = -translation
                }
                bounds.origin.y = min(0.0, bounds.origin.y)
                self.bounds = bounds
            
                self.update(layout: layout, controllers: controllers, coveredByModalTransition: coveredByModalTransition, transition: .immediate)
            case .ended:
                guard let (currentTopInset, panOffset, scrollView, listNode, content, isFullSize) = self.panGestureArguments else {
                    return
                }
                self.panGestureArguments = nil
            
                let visibleContentOffset = listNode?.visibleContentOffset()
                let contentOffset = scrollView?.contentOffset.y ?? 0.0
            
                let translation = content != nil && scrollView == nil && listNode == nil ? panOffset : recognizer.translation(in: self.view).y
                var velocity = recognizer.velocity(in: self.view)
                if let content, self.contentHeld {
                    self.contentHeld = false
                    content.attachmentEndContentHold()
                }
                
                if self.isExpanded {
                    if case let .known(value) = visibleContentOffset, value > 0.1 {
                        velocity = CGPoint()
                    } else if case .unknown = visibleContentOffset {
                        velocity = CGPoint()
                    } else if contentOffset > 0.1 {
                        velocity = CGPoint()
                    } else if let content, content.attachmentContentOffset > 0.1 {
                        velocity = CGPoint()
                    }
                }
            
                var bounds = self.bounds
                if self.isExpanded && !isFullSize {
                    bounds.origin.y = -max(0.0, translation - edgeTopInset)
                } else {
                    bounds.origin.y = -translation
                }
                bounds.origin.y = min(0.0, bounds.origin.y)
            
                scrollView?.bounces = true
                content?.attachmentSetContentBounces(true)
            
                let offset = currentTopInset + panOffset
                let topInset: CGFloat = edgeTopInset
            
                var ignoreDismiss = false
                if let shouldCancelPanGesture = self.shouldCancelPanGesture, shouldCancelPanGesture() {
                    if lastController.isMinimizable {
                        
                    } else {
                        ignoreDismiss = true
                    }
                }
            
                var minimizing = false
                var dismissing = false
            
                let thresholdOffset: CGFloat
                if isFullSize {
                    thresholdOffset = -180.0
                } else {
                    thresholdOffset = -60.0
                }
            
                if (bounds.minY < thresholdOffset || (bounds.minY < 0.0 && velocity.y > 300.0) || (self.isExpanded && bounds.minY.isZero && velocity.y > 1800.0)) && !ignoreDismiss {
                    if self.interactivelyDismissed?(velocity.y) == true {
                        dismissing = true
                    } else {
                        minimizing = true
                    }
                } else if self.isExpanded {
                    if (velocity.y > 300.0 || offset > topInset / 2.0) && !isFullSize {
                        self.isExpanded = false
                        if let listNode = listNode {
                            listNode.scroller.setContentOffset(CGPoint(), animated: false)
                        } else if let scrollView = scrollView {
                            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.contentInset.top), animated: false)
                        } else if let content {
                            content.attachmentScrollContentToTop()
                        }
                    
                        let distance = topInset - offset
                        let initialVelocity: CGFloat = distance.isZero ? 0.0 : abs(velocity.y / distance)
                        let transition = ContainedViewLayoutTransition.animated(duration: 0.45, curve: .customSpring(damping: 124.0, initialVelocity: initialVelocity))
                        
                        self.isAnimating = true
                        self.update(layout: layout, controllers: controllers, coveredByModalTransition: coveredByModalTransition, transition: transition, completion: completion)
                    } else {
                        self.isExpanded = true
                        
                        self.isAnimating = true
                        self.update(layout: layout, controllers: controllers, coveredByModalTransition: coveredByModalTransition, transition: .animated(duration: 0.3, curve: .easeInOut), completion: completion)
                    }
                } else if (velocity.y < -300.0 || offset < topInset / 2.0) {
                    if velocity.y > -2200.0 && velocity.y < -300.0, let listNode = listNode {
                        DispatchQueue.main.async {
                            listNode.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], scrollToItem: ListViewScrollToItem(index: 0, position: .top(0.0), animated: true, curve: .Default(duration: nil), directionHint: .Up), updateSizeAndInsets: nil, stationaryItemRange: nil, updateOpaqueState: nil, completion: { _ in })
                        }
                    }
                                                
                    self.isExpanded = true
                   
                    let initialVelocity: CGFloat = offset.isZero ? 0.0 : abs(velocity.y / offset)
                    self.isAnimating = true
                    self.update(layout: layout, controllers: controllers, coveredByModalTransition: coveredByModalTransition, transition: .animated(duration: 0.45, curve: .customSpring(damping: 124.0, initialVelocity: initialVelocity)), completion: completion)
                } else {
                    if let listNode = listNode {
                        listNode.scroller.setContentOffset(CGPoint(), animated: false)
                    } else if let scrollView = scrollView {
                        scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.contentInset.top), animated: false)
                        Queue.mainQueue().after(0.01, {
                            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: -scrollView.contentInset.top), animated: false)
                        })
                    } else if let content {
                        content.attachmentScrollContentToTop()
                    }
                    
                    self.isAnimating = true
                    self.update(layout: layout, controllers: controllers, coveredByModalTransition: coveredByModalTransition, transition: .animated(duration: 0.3, curve: .easeInOut), completion: completion)
                }
                
                if !dismissing {
                    var bounds = self.bounds
                    let previousBounds = bounds
                    bounds.origin.y = 0.0
                    self.bounds = bounds
                    if !minimizing {
                        self.layer.animateBounds(from: previousBounds, to: self.bounds, duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue)
                    }
                }
            case .cancelled:
                self.panGestureArguments = nil
                
                self.isAnimating = true
                self.update(layout: layout, controllers: controllers, coveredByModalTransition: coveredByModalTransition, transition: .animated(duration: 0.3, curve: .easeInOut), completion: completion)
              
                var bounds = self.bounds
                let previousBounds = bounds
                bounds.origin.y = 0.0
                self.bounds = bounds
                self.layer.animateBounds(from: previousBounds, to: self.bounds, duration: 0.3, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue)
            default:
                break
        }
    }
    
    private func checkInteractiveDismissWithControllers() -> Bool {
        if let controller = self.container.controllers.last {
            if !controller.attemptNavigation({
            }) {
                return false
            }
        }
        return true
    }
    
    func update(isExpanded: Bool, force: Bool = false, transition: ContainedViewLayoutTransition) {
        guard isExpanded != self.isExpanded || force else {
            return
        }
        self.isExpanded = isExpanded
        
        guard let (layout, controllers, coveredByModalTransition) = self.validLayout else {
            return
        }
        self.update(layout: layout, controllers: controllers, coveredByModalTransition: coveredByModalTransition, transition: transition)
    }
                
    private func squaresCorners() -> Bool {
        guard self.isFullscreenInPlace, !self.holdsCornersRounded else {
            return false
        }
        // A pan that scrolls the page, or pushes up at its top, leaves the sheet in place; one that began on the
        // collapsed card holds it until the finger lets go.
        if let panGestureArguments = self.panGestureArguments, panGestureArguments.offset > 0.0 || panGestureArguments.topInset > 0.0 {
            return false
        }
        return true
    }

    /// The sheet's top corners in compact width (`clipNode`, which rounds its bottom pair too where the OS has no
    /// per-corner radii).
    private func applyTopCornerRadius(transition: ContainedViewLayoutTransition) {
        let radius = self.isSquaringCorners ? 0.0 : self.sheetCornerRadii.topLeft
        guard self.appliedTopCornerRadius != radius else {
            return
        }
        let transition = self.appliedTopCornerRadius == nil ? .immediate : transition
        self.appliedTopCornerRadius = radius
        if CALayer.cornerRadiiSupported {
            transition.updateCornerRadii(layer: self.clipNode.layer, cornerRadii: CornerRadii(topLeft: radius, topRight: radius, bottomLeft: 0.0, bottomRight: 0.0))
        } else {
            updateCornerRadiusFromPresentation(layer: self.clipNode.layer, cornerRadius: radius, transition: transition)
        }
    }

    /// The sheet's bottom corners, each independent where the OS has per-corner radii; otherwise one
    /// radius for both (the larger).
    private func applyBottomCornerRadii(transition: ContainedViewLayoutTransition) {
        let isSquare = self.suppressesBottomCorners || self.isSquaringCorners
        let radii = CornerRadii(topLeft: 0.0, topRight: 0.0, bottomLeft: isSquare ? 0.0 : self.sheetCornerRadii.bottomLeft, bottomRight: isSquare ? 0.0 : self.sheetCornerRadii.bottomRight)
        guard self.appliedBottomCornerRadii != radii else {
            return
        }
        let transition = self.appliedBottomCornerRadii == nil ? .immediate : transition
        self.appliedBottomCornerRadii = radii
        if CALayer.cornerRadiiSupported {
            transition.updateCornerRadii(layer: self.bottomClipNode.layer, cornerRadii: radii)
        } else {
            updateCornerRadiusFromPresentation(layer: self.bottomClipNode.layer, cornerRadius: max(radii.bottomLeft, radii.bottomRight), transition: transition)
        }
    }

    func update(layout: ContainerViewLayout, controllers: [AttachmentContainable], coveredByModalTransition: CGFloat, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void = {}) {
        if self.isDismissed {
            return
        }
        if self.pillIsLight, let owner = self.pillIsLightOwner, controllers.last !== owner {
            self.pillIsLightOwner = nil
            self.setPillIsLight(false, transition: transition)
        } else if self.pillIsLight, self.pillIsLightOwner == nil {
            self.setPillIsLight(false, transition: transition)
        }
        
        // The sheet's bottom corners follow the screen's.
        let screenBottomRadius = max(24.0, layout.deviceMetrics.screenCornerRadius) - 2.0
        let screenCornerRadii = layout.screenCornerRadii

        self.isUpdatingState = true
        
        let isFirstTime = self.validLayout == nil
        self.validLayout = (layout, controllers, coveredByModalTransition)
                
        self.panGestureRecognizer?.isEnabled = (layout.inputHeight == nil || layout.inputHeight == 0.0)

        let defaultTopInset = attachmentDefaultTopInset(layout: layout)
        // A child that fills the screen beside a status island (iPhone Duo, unfolded portrait; a mini app) opens to
        // the whole screen like landscape, its own bar beside the island, instead of a card below the island.
        let fillsScreenBesideStatusIsland = layout.topBarStatusIsland != nil && (controllers.last?.fillsScreenBesideStatusIsland ?? false)
        let isLandscape = layout.orientation == .landscape || fillsScreenBesideStatusIsland
        let edgeTopInset = isLandscape ? 0.0 : defaultTopInset
        let isFullSize = self.panGestureArguments?.isFullSize ?? self.isFullSize
        
        var effectiveExpanded = self.isExpanded
        if case .regular = layout.metrics.widthClass {
            effectiveExpanded = true
        }
        
        let topInset: CGFloat
        if !isFullSize, let (panInitialTopInset, panOffset, _, _, _, _) = self.panGestureArguments {
            if effectiveExpanded {
                topInset = min(edgeTopInset, panInitialTopInset + max(0.0, panOffset))
            } else {
                topInset = max(0.0, panInitialTopInset + min(0.0, panOffset))
            }
        } else {
            topInset = effectiveExpanded ? 0.0 : edgeTopInset
        }
        self.isFullscreenInPlace = controllers.last?.isFullscreen == true && topInset.isZero
        transition.updateFrame(node: self.wrappingNode, frame: CGRect(origin: CGPoint(x: 0.0, y: topInset), size: layout.size), completion: { _ in
            completion()
        })
        
        let modalProgress: CGFloat
        let scaleProgress: CGFloat
        if isLandscape {
            modalProgress = 0.0
            // Filling the screen beside a status island, the sheet's clip is not drawn in as a landscape sheet's is.
            scaleProgress = fillsScreenBesideStatusIsland ? 0.0 : 1.0
        } else {
            if isFullSize, self.panGestureArguments != nil {
                modalProgress = 1.0 - min(1.0, max(0.0, -1.0 * self.bounds.minY / defaultTopInset))
                scaleProgress = min(1.0, max(0.0, -1.0 * self.bounds.minY / defaultTopInset))
            } else {
                modalProgress = 1.0 - topInset / defaultTopInset
                scaleProgress = topInset / defaultTopInset
            }
        }
        
        if isFirstTime {
            Queue.mainQueue().justDispatch {
                var transition = transition
                if modalProgress == 1.0 {
                    transition = .animated(duration: 0.4, curve: .spring)
                }
                self.updateModalProgress?(modalProgress, topInset, self.bounds, transition)
            }
        } else {
            self.updateModalProgress?(modalProgress, topInset, self.bounds, transition)
        }
        
        let containerLayout: ContainerViewLayout
        let containerFrame: CGRect
        let clipFrame: CGRect
        let containerScale: CGFloat
        
        let isFullscreen = controllers.last?.isFullscreen == true
        var cornersTransition: ContainedViewLayoutTransition = .immediate
        if case .compact = layout.metrics.widthClass {
            self.clipNode.clipsToBounds = true
            let topRadius: CGFloat = isLandscape ? 0.0 : (self.glass ? 38.0 : 10.0)
            let bottomLeft: CGFloat
            let bottomRight: CGFloat
            if !screenCornerRadii.isUniform {
                // A screen whose corners differ (iPhone Duo's cover screen, 8pt on the hinge side): each
                // bottom corner follows its own screen corner.
                bottomLeft = max(0.0, screenCornerRadii.bottomLeft - 2.0)
                bottomRight = max(0.0, screenCornerRadii.bottomRight - 2.0)
            } else {
                // clipNode has always rounded all four corners here, so a visible bottom corner is the
                // larger of its radius and the screen-following one.
                bottomLeft = max(topRadius, screenBottomRadius)
                bottomRight = bottomLeft
            }
            self.sheetCornerRadii = CornerRadii(topLeft: topRadius, topRight: topRadius, bottomLeft: bottomLeft, bottomRight: bottomRight)
            if CALayer.cornerRadiiSupported || self.roundsTopCornersInRegularLayout {
                self.clipNode.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            }
            let squaresCorners = self.squaresCorners()
            if squaresCorners != self.isSquaringCorners {
                // Squared and rounded go into each other with the layout, or over a moment where it is immediate (a
                // drag moves the sheet with immediate layouts).
                cornersTransition = transition.isAnimated ? transition : .animated(duration: 0.3, curve: .easeInOut)
            }
            self.isSquaringCorners = squaresCorners
            self.applyTopCornerRadius(transition: cornersTransition)

            if #available(iOS 11.0, *) {
                if layout.safeInsets.bottom.isZero {
                    self.wrappingNode.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                } else {
                    self.wrappingNode.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                }
            }
            
            var containerTopInset: CGFloat
            if isLandscape || isFullscreen {
                containerTopInset = 0.0
                
                var safeInsets = layout.safeInsets
                safeInsets.top = isFullscreen ? 0.000001 : 0.0
                containerLayout = layout.withUpdatedSafeInsets(safeInsets)
                
                let unscaledFrame = CGRect(origin: CGPoint(), size: containerLayout.size)
                containerScale = 1.0
                containerFrame = unscaledFrame
                clipFrame = unscaledFrame
            } else {
                containerTopInset = 10.0
                if let statusBarHeight = layout.statusBarHeight {
                    containerTopInset += statusBarHeight
                }
                                
                var safeInsets = layout.safeInsets
                safeInsets.left += overflowInset
                safeInsets.right += overflowInset
                
                var intrinsicInsets = layout.intrinsicInsets
                intrinsicInsets.left += overflowInset
                intrinsicInsets.right += overflowInset
                
                var additionalInsets = layout.additionalInsets
                additionalInsets.bottom = topInset
                                
                containerLayout = ContainerViewLayout(size: CGSize(width: layout.size.width + overflowInset * 2.0, height: layout.size.height - containerTopInset), metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, intrinsicInsets: UIEdgeInsets(top: 0.0, left: intrinsicInsets.left, bottom: intrinsicInsets.bottom, right: intrinsicInsets.right), safeInsets: UIEdgeInsets(top: 0.0, left: safeInsets.left, bottom: safeInsets.bottom, right: safeInsets.right), reservedCorners: layout.reservedCorners.offsettingTop(by: containerTopInset), division: nil, additionalInsets: additionalInsets, statusBarHeight: nil, inputHeight: layout.inputHeight, inputHeightIsInteractivellyChanging: layout.inputHeightIsInteractivellyChanging, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: layout.presentedInFormSheet)
                let unscaledFrame = CGRect(origin: CGPoint(x: 0.0, y: containerTopInset - coveredByModalTransition * 10.0), size: containerLayout.size)
                let maxScale: CGFloat = (containerLayout.size.width - 16.0 * 2.0) / containerLayout.size.width
                containerScale = 1.0 * (1.0 - coveredByModalTransition) + maxScale * coveredByModalTransition
                let maxScaledTopInset: CGFloat = containerTopInset - 10.0
                let scaledTopInset: CGFloat = containerTopInset * (1.0 - coveredByModalTransition) + maxScaledTopInset * coveredByModalTransition
                containerFrame = unscaledFrame.offsetBy(dx: -overflowInset, dy: scaledTopInset - (unscaledFrame.midY - containerScale * unscaledFrame.height / 2.0))
                
                let topPortion = self.wrappingNode.frame.minY
                let clipTopOffset: CGFloat = 2.0 * scaleProgress + UIScreenPixel
                
                clipFrame = CGRect(x: containerFrame.minX + overflowInset, y: containerFrame.minY + clipTopOffset, width: containerFrame.width - overflowInset * 2.0, height: containerFrame.height - topPortion)
            }
        } else {
            let topRadius: CGFloat = self.roundsTopCornersInRegularLayout && !isFullscreen ? screenBottomRadius : 0.0
            self.sheetCornerRadii = CornerRadii(topLeft: topRadius, topRight: topRadius, bottomLeft: screenBottomRadius, bottomRight: screenBottomRadius)
            // The top pair is set here, not by `applyTopCornerRadius` (a full-screen child's is square already).
            let squaresCorners = self.squaresCorners()
            if squaresCorners != self.isSquaringCorners {
                cornersTransition = transition.isAnimated ? transition : .animated(duration: 0.3, curve: .easeInOut)
            }
            self.isSquaringCorners = squaresCorners
            self.appliedTopCornerRadius = nil
            if self.roundsTopCornersInRegularLayout {
                self.clipNode.clipsToBounds = !isFullscreen
                if CALayer.cornerRadiiSupported {
                    self.clipNode.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                    self.clipNode.layer.setCornerRadii(CornerRadii(topLeft: self.sheetCornerRadii.topLeft, topRight: self.sheetCornerRadii.topRight, bottomLeft: 0.0, bottomRight: 0.0))
                } else {
                    // The layer's, as compact width's `applyTopCornerRadius` writes it: the node caches its own value.
                    self.clipNode.layer.cornerRadius = topRadius
                    self.clipNode.layer.maskedCorners = isFullscreen
                        ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
                        : [.layerMinXMinYCorner, .layerMaxXMinYCorner]
                }
            }
            containerLayout = ContainerViewLayout(size: layout.size, metrics: layout.metrics, deviceMetrics: layout.deviceMetrics, intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: layout.intrinsicInsets.bottom, right: 0.0), safeInsets: .zero, reservedCorners: .none, division: nil, additionalInsets: .zero, statusBarHeight: isFullscreen ? layout.statusBarHeight : nil, inputHeight: isFullscreen ? layout.inputHeight : nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: layout.presentedInFormSheet)
            
            let unscaledFrame = CGRect(origin: CGPoint(), size: containerLayout.size)
            containerScale = 1.0
            containerFrame = unscaledFrame
            clipFrame = unscaledFrame
        }
        self.applyBottomCornerRadii(transition: cornersTransition)
        transition.updateFrameAsPositionAndBounds(node: self.clipNode, frame: clipFrame)
        
        let clipDeltaScale: CGFloat = 1.0 - (clipFrame.width - 10.0) / clipFrame.width
        let clipScale = 1.0 - clipDeltaScale + clipDeltaScale * (1.0 - scaleProgress)
        transition.updateTransformScale(node: self.clipNode, scale: CGPoint(x: clipScale, y: clipScale))
        
        transition.updateFrameAsPositionAndBounds(node: self.bottomClipNode, frame: CGRect(origin: CGPoint(x: 0.0, y: -100.0), size: CGSize(width: clipFrame.size.width, height: self.clipNode.bounds.height + 100.0)))
        transition.updateFrameAsPositionAndBounds(node: self.container, frame: CGRect(origin: CGPoint(x: containerFrame.minX, y: 100.0), size: containerFrame.size))
        transition.updateTransformScale(node: self.container, scale: containerScale)
        self.container.update(layout: containerLayout, canBeClosed: true, controllers: controllers, transition: transition)
        
        let pillSize = CGSize(width: 36.0, height: 5.0)
        transition.updateFrame(view: self.pillView, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((clipFrame.width - pillSize.width) / 2.0), y: 5.0), size: pillSize))
        self.pillView.isHidden = layout.metrics.isTablet
        
        self.isUpdatingState = false
    }
        
    func dismiss(transition: ContainedViewLayoutTransition, completion: @escaping () -> Void) -> ContainedViewLayoutTransition {
        for controller in self.container.controllers {
            controller.viewWillDisappear(transition.isAnimated)
        }
        
        if let firstController = self.container.controllers.first, case .standaloneModal = firstController.navigationPresentation {
            for controller in self.container.controllers {
                controller.setIgnoreAppearanceMethodInvocations(true)
                controller.displayNode.removeFromSupernode()
                controller.setIgnoreAppearanceMethodInvocations(false)
                controller.viewDidDisappear(transition.isAnimated)
            }
            completion()
            return transition
        } else {
            if transition.isAnimated {
                let positionTransition: ContainedViewLayoutTransition = .animated(duration: 0.25, curve: .easeInOut)
                positionTransition.updatePosition(node: self.container, position: CGPoint(x: self.container.position.x, y: self.bounds.height + self.container.bounds.height / 2.0 + self.bounds.height), beginWithCurrentState: true, completion: { [weak self] _ in
                    guard let strongSelf = self else {
                        return
                    }
                    for controller in strongSelf.container.controllers {
                        controller.viewDidDisappear(transition.isAnimated)
                    }
                    completion()
                })
                return positionTransition
            } else {
                for controller in self.container.controllers {
                    controller.setIgnoreAppearanceMethodInvocations(true)
                    controller.displayNode.removeFromSupernode()
                    controller.setIgnoreAppearanceMethodInvocations(false)
                    controller.viewDidDisappear(transition.isAnimated)
                }
                if let (layout, _, coveredByModalTransition) = self.validLayout {
                    self.update(layout: layout, controllers: [], coveredByModalTransition: coveredByModalTransition, transition: .immediate)
                }
                completion()
                
                var bounds = self.bounds
                bounds.origin.y = 0.0
                self.bounds = bounds
                
                return transition
            }
        }
    }
    
    private func findScrollableContent(view: UIView?) -> AttachmentScrollableContent? {
        guard let view, view !== self.view else {
            return nil
        }
        if let content = view as? AttachmentScrollableContent {
            return content
        }
        if let scrollView = view as? UIScrollView {
            if scrollView.description.contains("WKChildScroll") {
                return nil
            } else if scrollView is UITextView {
            } else if scrollView.frame.height > 0.0 && scrollView.frame.width / scrollView.frame.height > 2.5 {
            } else {
                return nil
            }
        }
        if view.asyncdisplaykit_node is ListView {
            return nil
        }
        return self.findScrollableContent(view: view.superview)
    }

    private func findScrollView(view: UIView?) -> (UIScrollView, ListView?)? {
        if let view = view {
            if let view = view as? UIScrollView {
                if view.description.contains("WKChildScroll") {
                    return nil
                } else if view is UITextView {
                } else if view.frame.height > 0.0 && view.frame.width / view.frame.height > 2.5 {
                }  else {
                    return (view, nil)
                }
            }
            if let node = view.asyncdisplaykit_node as? ListView {
                return (node.scroller, node)
            }
            return findScrollView(view: view.superview)
        } else {
            return nil
        }
    }
    
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let convertedPoint = self.view.convert(point, to: self.bottomClipNode.view)
        if !self.container.frame.contains(convertedPoint) {
            return false
        }
        return super.point(inside: point, with: event)
    }
}
