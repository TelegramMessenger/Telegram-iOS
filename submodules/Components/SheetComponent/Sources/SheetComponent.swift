import Foundation
import UIKit
import Display
import ComponentFlow
import ViewControllerComponent
import SwiftSignalKit
import DynamicCornerRadiusView

public final class SheetComponentEnvironment: Equatable {
    public let metrics: LayoutMetrics
    public let deviceMetrics: DeviceMetrics
    public let isDisplaying: Bool
    public let isCentered: Bool
    public let hasInputHeight: Bool
    public let regularMetricsSize: CGSize?
    public let dismiss: (Bool) -> Void
    
    public init(metrics: LayoutMetrics, deviceMetrics: DeviceMetrics, isDisplaying: Bool, isCentered: Bool, hasInputHeight: Bool, regularMetricsSize: CGSize?, dismiss: @escaping (Bool) -> Void) {
        self.metrics = metrics
        self.deviceMetrics = deviceMetrics
        self.isDisplaying = isDisplaying
        self.isCentered = isCentered
        self.hasInputHeight = hasInputHeight
        self.regularMetricsSize = regularMetricsSize
        self.dismiss = dismiss
    }
    
    public static func ==(lhs: SheetComponentEnvironment, rhs: SheetComponentEnvironment) -> Bool {
        if lhs.metrics != rhs.metrics {
            return false
        }
        if lhs.deviceMetrics != rhs.deviceMetrics {
            return false
        }
        if lhs.isDisplaying != rhs.isDisplaying {
            return false
        }
        if lhs.isCentered != rhs.isCentered {
            return false
        }
        if lhs.hasInputHeight != rhs.hasInputHeight {
            return false
        }
        if lhs.regularMetricsSize != rhs.regularMetricsSize {
            return false
        }
        return true
    }
}

public final class SheetComponent<ChildEnvironmentType: Sendable & Equatable>: Component {
    public typealias EnvironmentType = (ChildEnvironmentType, SheetComponentEnvironment)
    
    public class ExternalState {
        public fileprivate(set) var contentHeight: CGFloat
        
        public init() {
            self.contentHeight = 0.0
        }
    }
    
    public enum BackgroundColor: Equatable {
        public enum BlurStyle: Equatable {
            case light
            case dark
        }
        
        case color(UIColor)
        case blur(BlurStyle)
    }
    
    public enum Style: Equatable {
        case glass
        case legacy
    }
    
    public let content: AnyComponent<ChildEnvironmentType>
    public let headerContent: AnyComponent<Empty>?
    public let style: Style
    public let backgroundColor: BackgroundColor
    public let followContentSizeChanges: Bool
    public let clipsContent: Bool
    public let isScrollEnabled: Bool
    public let hasDimView: Bool
    public let autoAnimateOut: Bool
    public let externalState: ExternalState?
    public let animateOut: ActionSlot<Action<()>>
    public let onPan: () -> Void
    public let willDismiss: () -> Void
    public let didAppear: () -> Void
    
    public init(
        content: AnyComponent<ChildEnvironmentType>,
        headerContent: AnyComponent<Empty>? = nil,
        style: Style = .legacy,
        backgroundColor: BackgroundColor,
        followContentSizeChanges: Bool = false,
        clipsContent: Bool = false,
        isScrollEnabled: Bool = true,
        hasDimView: Bool = true,
        autoAnimateOut: Bool = true,
        externalState: ExternalState? = nil,
        animateOut: ActionSlot<Action<()>>,
        didAppear: @escaping () -> Void = {},
        onPan: @escaping () -> Void = {},
        willDismiss: @escaping () -> Void = {}
    ) {
        self.content = content
        self.headerContent = headerContent
        self.style = style
        self.backgroundColor = backgroundColor
        self.followContentSizeChanges = followContentSizeChanges
        self.clipsContent = clipsContent
        self.isScrollEnabled = isScrollEnabled
        self.hasDimView = hasDimView
        self.autoAnimateOut = autoAnimateOut
        self.externalState = externalState
        self.animateOut = animateOut
        self.onPan = onPan
        self.willDismiss = willDismiss
        self.didAppear = didAppear
    }
    
    public static func ==(lhs: SheetComponent, rhs: SheetComponent) -> Bool {
        if lhs.content != rhs.content {
            return false
        }
        if lhs.headerContent != rhs.headerContent {
            return false
        }
        if lhs.style != rhs.style {
            return false
        }
        if lhs.backgroundColor != rhs.backgroundColor {
            return false
        }
        if lhs.followContentSizeChanges != rhs.followContentSizeChanges {
            return false
        }
        if lhs.isScrollEnabled != rhs.isScrollEnabled {
            return false
        }
        if lhs.hasDimView != rhs.hasDimView {
            return false
        }
        if lhs.autoAnimateOut != rhs.autoAnimateOut {
            return false
        }
        if lhs.animateOut != rhs.animateOut {
            return false
        }
        return true
    }
    
    private class ScrollView: UIScrollView {
        var ignoreScroll = false
        override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
            guard !self.ignoreScroll else {
                return
            }
            if animated && abs(contentOffset.y - self.contentOffset.y) > 200.0 {
                return
            }
            super.setContentOffset(contentOffset, animated: animated)
        }
        
        override func touchesShouldCancel(in view: UIView) -> Bool {
            return true
        }
    }
    
    public final class View: UIView, UIScrollViewDelegate, ComponentTaggedView {
        public final class Tag {
            public init() {
            }
        }
        
        public func matches(tag: Any) -> Bool {
            if let _ = tag as? Tag {
                return true
            }
            return false
        }
        
        private var component: SheetComponent<ChildEnvironmentType>?
        
        private let dimView: UIView
        private let scrollView: ScrollView
        private let backgroundView: SheetBackgroundView
        private var effectView: SheetBackgroundBlurView?
        private let clipView: SheetBackgroundView
        private let contentView: ComponentView<ChildEnvironmentType>
        private var headerView: ComponentView<Empty>?
        
        private var isDimHidden: Bool = false
        private var isAnimatingOut: Bool = false
        private var previousIsDisplaying: Bool = false
        private var dismiss: ((Bool) -> Void)?
        
        private var keyboardWillShowObserver: AnyObject?
        
        override init(frame: CGRect) {
            self.dimView = UIView()
            self.dimView.backgroundColor = UIColor(white: 0.0, alpha: 0.4)
            
            self.scrollView = ScrollView()
            self.scrollView.delaysContentTouches = false
            self.scrollView.contentInsetAdjustmentBehavior = .never
            self.scrollView.showsVerticalScrollIndicator = false
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.alwaysBounceVertical = true
            
            self.backgroundView = SheetBackgroundView()
            self.clipView = SheetBackgroundView()
            
            self.contentView = ComponentView<ChildEnvironmentType>()
            
            super.init(frame: frame)
            
            self.scrollView.delegate = self
            
            self.addSubview(self.dimView)
            self.scrollView.addSubview(self.backgroundView)
            self.addSubview(self.scrollView)
            
            self.dimView.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimViewTapGesture(_:))))
                        
            self.keyboardWillShowObserver = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillShowNotification, object: nil, queue: nil, using: { [weak self] _ in
                if let strongSelf = self {
                    strongSelf.scrollView.ignoreScroll = true
                    Queue.mainQueue().after(0.1, {
                        strongSelf.scrollView.ignoreScroll = false
                    })
                }
            })
        }
                                                                                              
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            if let keyboardFrameChangeObserver = self.keyboardWillShowObserver {
                NotificationCenter.default.removeObserver(keyboardFrameChangeObserver)
            }
        }
        
        @objc private func dimViewTapGesture(_ recognizer: UITapGestureRecognizer) {
            if case .ended = recognizer.state {
                self.dismiss?(true)
            }
        }
        
        public func dismissAnimated() {
            self.dismiss?(true)
        }

        public func setDimHidden(_ hidden: Bool, animated: Bool) {
            self.isDimHidden = hidden
            let transition: ComponentTransition
            if animated {
                transition = ComponentTransition(animation: .curve(duration: 0.3, curve: .linear))
            } else {
                transition = .immediate
            }
            transition.setAlpha(view: self.dimView, alpha: hidden ? 0.0 : 1.0)
        }
        
        public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            self.component?.onPan()
        }
        
        private var scrollingOut = false
        public func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            let contentOffset = (scrollView.contentOffset.y + scrollView.contentInset.top - scrollView.contentSize.height) * -1.0

            // UIKit reports the release velocity in points per millisecond, positive while the content moves up. The
            // dismissal reads it as a pan gesture's (points per second, positive down), as AttachmentContainer's does:
            // a fling down dismisses, and the dismissal starts at the finger's speed. `animateOut` turns it into the
            // spring's velocity over the distance it actually animates.
            let downwardVelocity = -velocity.y * 1000.0
            let initialVelocity = max(0.0, downwardVelocity)

            let currentContentOffset = scrollView.contentOffset
            // Scrolled within a sheet taller than the screen, resting on its top: it decelerates, no further down than
            // that rest.
            let scrollsWithinSheet = self.currentRestsOnTop && currentContentOffset.y > 0.0
            let proposedContentOffset = targetContentOffset.pointee
            targetContentOffset.pointee = currentContentOffset
            if scrollsWithinSheet {
                targetContentOffset.pointee = CGPoint(x: proposedContentOffset.x, y: max(0.0, proposedContentOffset.y))
            } else if downwardVelocity > 300.0 && contentOffset > 0.0 {
                self.component?.willDismiss()
                self.animateOut(initialVelocity: initialVelocity, completion: {
                    self.dismiss?(false)
                })
            } else {
                if contentOffset < scrollView.contentSize.height * 0.1 {
                    if contentOffset < 0.0 {
                        
                    } else {
                        scrollView.setContentOffset(CGPoint(x: 0.0, y: scrollView.contentSize.height - scrollView.contentInset.top), animated: true)
                    }
                } else {
                    self.component?.willDismiss()
                    self.animateOut(initialVelocity: initialVelocity, completion: {
                        self.dismiss?(false)
                    })
                }
            }
        }
               
        private var ignoreScrolling: Bool = false
        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            guard !self.ignoreScrolling else {
                return
            }
            let contentOffset = (scrollView.contentOffset.y + scrollView.contentInset.top - scrollView.contentSize.height) * -1.0
            if contentOffset >= scrollView.contentSize.height {
                self.dismiss?(false)
            }
        }
        
        override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let headerView = self.headerView?.view, headerView.bounds.contains(self.convert(point, to: headerView)) {
                return super.hitTest(point, with: event)
            }
            if !self.backgroundView.bounds.contains(self.convert(point, to: self.backgroundView)) {
                return self.dimView
            }
            return super.hitTest(point, with: event)
        }
        
        private func animateIn() {
            self.dimView.alpha = self.isDimHidden ? 0.0 : 1.0
            if !self.isDimHidden {
                self.dimView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.3)
            }
            
            let transition = ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring)
            let targetPosition = self.scrollView.center
            var offset: CGFloat = self.scrollView.contentSize.height
            if self.isCentered {
                offset = self.frame.height + self.scrollView.frame.height * 0.5
            }
            self.scrollView.center = targetPosition.offsetBy(dx: 0.0, dy: offset)
            transition.animateView(allowUserInteraction: true, {
                self.scrollView.center = targetPosition
            }, completion: { [weak self] completed in
                guard completed, let self, !self.isAnimatingOut else {
                    return
                }
                self.component?.didAppear()
            })
            
            if let headerContent = self.headerView {
                headerContent.view?.layer.animateAlpha(from: 0.1, to: 0.0, duration: 0.15)
            }
        }
        
        /// `initialVelocity`: the release velocity of a drag, in points per second, positive down.
        private func animateOut(initialVelocity: CGFloat? = nil, completion: @escaping () -> Void) {
            if self.isAnimatingOut {
                completion()
                return
            }
            self.isAnimatingOut = true
            
            self.isUserInteractionEnabled = false
            ComponentTransition.easeInOut(duration: 0.3).setAlpha(view: self.dimView, alpha: 0.0)
            
            if let headerContent = self.headerView {
                headerContent.view?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, removeOnCompletion: false)
            }
            
            guard let contentView = self.contentView.view else {
                return
            }
            if let initialVelocity = initialVelocity {
                let contentOffset = (self.scrollView.contentOffset.y + self.scrollView.contentInset.top - self.scrollView.contentSize.height) * -1.0
                let dismissalOffset = self.scrollView.contentSize.height + abs(contentView.frame.minY)
                let delta = dismissalOffset - contentOffset
                var targetPosition = self.scrollView.center.y + delta + 6.0
                if self.isCentered {
                    targetPosition = self.frame.height + self.scrollView.frame.height * 0.5
                }
                // The spring's velocity is in units of the distance it animates. Normalizing by any other distance
                // (as the release handler once did, by `2 * contentHeight - containerHeight`, which a long drag passes)
                // made it huge, or negative: the sheet then vanished above the screen and came back down through it.
                let distance = targetPosition - self.scrollView.center.y
                let normalizedVelocity = distance > 1.0 ? initialVelocity / distance : 0.0
                let transition = ContainedViewLayoutTransition.animated(duration: 0.35, curve: .customSpring(damping: 124.0, initialVelocity: normalizedVelocity))

                transition.updatePosition(layer: self.scrollView.layer, position: CGPoint(x: self.scrollView.center.x, y: targetPosition), completion: { _ in
                    completion()
                })
            } else {
                var targetOffset: CGFloat = self.scrollView.contentSize.height + abs(contentView.frame.minY) + 6.0
                if self.currentHasInputHeight {
                    targetOffset += 330.0
                }
                if self.isCentered {
                    targetOffset = self.frame.height + self.scrollView.frame.height * 0.5
                }
                self.scrollView.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: targetOffset), duration: 0.25, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, removeOnCompletion: false, additive: true, completion: { _ in
                    completion()
                })
            }
        }
        
        private var currentHasInputHeight = false
        private var currentRestsOnTop = false
        private var isCentered = false
        private var currentAvailableSize: CGSize?
        func update(component: SheetComponent<ChildEnvironmentType>, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            let previousHasInputHeight = self.currentHasInputHeight
            let sheetEnvironment = environment[SheetComponentEnvironment.self].value
            component.animateOut.connect { [weak self] completion in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.animateOut {
                    completion(Void())
                }
            }
            
            self.component = component
            self.isCentered = sheetEnvironment.isCentered
            self.currentHasInputHeight = sheetEnvironment.hasInputHeight
            
            if self.isAnimatingOut {
                return availableSize
            }
            
            var glassInset: CGFloat = 0.0
            var topCornerRadius: CGFloat
            var bottomCornerRadius: CGFloat
            switch component.style {
            case .glass:
                topCornerRadius = 38.0
                if availableSize.width < availableSize.height {
                    glassInset = 6.0
                }
                let containerCornerRadius = max(24.0, sheetEnvironment.deviceMetrics.screenCornerRadius)
                bottomCornerRadius = containerCornerRadius - 2.0
            case .legacy:
                topCornerRadius = 12.0
                bottomCornerRadius = 12.0
            }
            // iPhone Duo's cover screen: a glass sheet at the bottom edge rounds each bottom corner by its own screen
            // corner (8pt on the hinge side, 59pt outside), 2pt inside it like the single radius above. Nil wherever the
            // screen's corners are uniform, which keeps that radius.
            var bottomCornerRadii: (left: CGFloat, right: CGFloat)?
            if case .glass = component.style, !sheetEnvironment.isCentered, let controllerEnvironment = environment[ChildEnvironmentType.self].value as? ViewControllerComponentContainer.Environment {
                bottomCornerRadii = controllerEnvironment.screenCornerRadii.sheetBottomCornerRadii(inset: 2.0)
            }
            
            var backgroundColor: UIColor = .clear
            var blurEffectStyle: UIBlurEffect.Style?
            switch component.backgroundColor {
            case let .blur(style):
                blurEffectStyle = style == .dark ? .dark : .light
                self.backgroundView.isHidden = true
                if self.effectView == nil {
                    let effectView = SheetBackgroundBlurView()
                    self.backgroundView.superview?.insertSubview(effectView, aboveSubview: self.backgroundView)
                    self.effectView = effectView
                }
            case let .color(color):
                backgroundColor = color
                self.backgroundView.isHidden = false
                self.effectView?.removeFromSuperview()
                self.effectView = nil
            }
                        
            transition.setFrame(view: self.dimView, frame: CGRect(origin: CGPoint(), size: availableSize), completion: nil)
            
            // Beside iPhone Duo's side strip in landscape the sheet keeps clear of the strip and its corner block, and
            // as far from the other edge, centred on the screen; its content's environment has no side insets to keep.
            var sheetMinX: CGFloat = 0.0
            var sheetWidth = availableSize.width
            let contentEnvironment: ChildEnvironmentType
            if !sheetEnvironment.isCentered, let controllerEnvironment = environment[ChildEnvironmentType.self].value as? ViewControllerComponentContainer.Environment, let placement = sheetBandPlacement(containerSize: availableSize, safeInsets: controllerEnvironment.safeInsets), let adjusted = controllerEnvironment.withSideSafeInsets(left: placement.contentSideInsets.left, right: placement.contentSideInsets.right) as? ChildEnvironmentType {
                sheetMinX = placement.minX
                sheetWidth = placement.width
                contentEnvironment = adjusted
            } else {
                contentEnvironment = environment[ChildEnvironmentType.self].value
            }

            var containerSize: CGSize
            if sheetEnvironment.isCentered {
                let verticalInset: CGFloat = 44.0
                let maxSide = max(availableSize.width, availableSize.height)
                let minSide = min(availableSize.width, availableSize.height)
                containerSize = CGSize(width: min(availableSize.width - 20.0, floor(maxSide / 2.0)), height: min(availableSize.height, minSide) - verticalInset * 2.0)
                if let regularMetricsSize = sheetEnvironment.regularMetricsSize {
                    containerSize = regularMetricsSize
                }
            } else {
                containerSize = CGSize(width: sheetWidth - glassInset * 2.0, height: .greatestFiniteMagnitude)
            }
            
            self.contentView.parentState = state
            let contentSize = self.contentView.update(
                transition: transition,
                component: component.content,
                environment: {
                    contentEnvironment
                },
                containerSize: containerSize
            )
            component.externalState?.contentHeight = contentSize.height
            
            self.ignoreScrolling = true
            if let contentView = self.contentView.view {
                if contentView.superview == nil {
                    self.scrollView.addSubview(self.clipView)
                    self.clipView.bottomCornersView.addSubview(contentView)
                }
                contentView.clipsToBounds = component.clipsContent
                contentView.layer.cornerRadius = topCornerRadius
                // Its bottom corners stay within the sheet's where those follow the screen's (iPhone Duo's cover screen).
                let _ = contentView.layer.applyCornerRadiiIfNeeded(bottomCornerRadii.map { CornerRadii(topLeft: topCornerRadius, topRight: topCornerRadius, bottomLeft: min(topCornerRadius, $0.left), bottomRight: min(topCornerRadius, $0.right)) })
                
                if sheetEnvironment.isCentered {
                    let y: CGFloat = floorToScreenPixels((availableSize.height - contentSize.height) / 2.0)
                    
                    let clipFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - contentSize.width) / 2.0), y: -y), size: contentSize)
                    self.clipView.update(size: clipFrame.size, color: .clear, topCornerRadius: topCornerRadius, bottomCornerRadius: topCornerRadius, transition: transition)
                    transition.setFrame(view: self.clipView, frame: clipFrame, completion: nil)
                    transition.setFrame(view: contentView, frame: CGRect(origin: .zero, size: clipFrame.size), completion: nil)
                    transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - contentSize.width) / 2.0), y: -y), size: contentSize), completion: nil)
                    if let effectView = self.effectView, let blurEffectStyle = blurEffectStyle {
                        transition.setFrame(view: effectView, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - contentSize.width) / 2.0), y: -y), size: contentSize), completion: nil)
                        effectView.update(style: blurEffectStyle, size: contentSize, topCornerRadius: topCornerRadius, bottomCornerRadius: topCornerRadius, transition: transition)
                    }
                    self.backgroundView.update(size: contentSize, color: backgroundColor, topCornerRadius: topCornerRadius, bottomCornerRadius: topCornerRadius, transition: transition)
                } else {
                    switch component.style {
                    case .glass:
                        let clipFrame = CGRect(origin: CGPoint(x: sheetMinX + glassInset, y: -glassInset), size: contentSize)
                        self.clipView.update(size: clipFrame.size, color: .clear, topCornerRadius: topCornerRadius - 1.5, bottomCornerRadius: bottomCornerRadius, bottomCornerRadii: bottomCornerRadii, transition: transition)
                        transition.setFrame(view: self.clipView, frame: clipFrame)
                        transition.setFrame(view: contentView, frame: CGRect(origin: .zero, size: CGSize(width: contentSize.width, height: contentSize.height)), completion: nil)
                        transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(x: sheetMinX + glassInset, y: -glassInset), size: contentSize), completion: nil)
                        if let effectView = self.effectView, let blurEffectStyle = blurEffectStyle {
                            transition.setFrame(view: effectView, frame: CGRect(origin: CGPoint(x: sheetMinX + glassInset, y: -glassInset), size: contentSize), completion: nil)
                            effectView.update(style: blurEffectStyle, size: contentSize, topCornerRadius: topCornerRadius + 1.5, bottomCornerRadius: bottomCornerRadius, bottomCornerRadii: bottomCornerRadii, transition: transition)
                        }
                    case .legacy:
                        let clipFrame = CGRect(origin: CGPoint(x: sheetMinX, y: 0.0), size: CGSize(width: contentSize.width, height: contentSize.height + 100.0))
                        self.clipView.update(size: clipFrame.size, color: .clear, topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius, transition: transition)
                        transition.setFrame(view: self.clipView, frame: clipFrame)
                        transition.setFrame(view: contentView, frame: CGRect(origin: .zero, size: clipFrame.size), completion: nil)
                        transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(x: sheetMinX, y: 0.0), size: CGSize(width: contentSize.width, height: contentSize.height + 1000.0)), completion: nil)
                        if let effectView = self.effectView, let blurEffectStyle = blurEffectStyle {
                            transition.setFrame(view: effectView, frame: CGRect(origin: CGPoint(x: sheetMinX, y: 0.0), size: CGSize(width: contentSize.width, height: contentSize.height + 1000.0)), completion: nil)
                            effectView.update(style: blurEffectStyle, size: CGSize(width: contentSize.width, height: contentSize.height + 1000.0), topCornerRadius: topCornerRadius + 1.5, bottomCornerRadius: bottomCornerRadius, transition: transition)
                        }
                    }
                    self.backgroundView.update(size: contentSize, color: backgroundColor, topCornerRadius: topCornerRadius + 1.5, bottomCornerRadius: bottomCornerRadius, bottomCornerRadii: bottomCornerRadii, transition: transition)
                }
            }
            transition.setFrame(view: self.scrollView, frame: CGRect(origin: CGPoint(), size: availableSize), completion: nil)
            
            if let headerContent = component.headerContent {
                let headerView: ComponentView<Empty>
                if let current = self.headerView {
                    headerView = current
                } else {
                    headerView = ComponentView()
                    self.headerView = headerView
                }
                
                let headerSize = headerView.update(
                    transition: transition,
                    component: headerContent,
                    environment: {},
                    containerSize: CGSize(width: contentSize.width, height: 44.0)
                )
                let headerFrame = CGRect(origin: CGPoint(x: sheetMinX + floorToScreenPixels((sheetWidth - headerSize.width) / 2.0), y: self.backgroundView.frame.minY - headerSize.height - 10.0), size: headerSize)
                if let headerView = headerView.view {
                    if headerView.superview == nil {
                        self.scrollView.addSubview(headerView)
                    }
                    transition.setFrame(view: headerView, frame: headerFrame)
                }
            } else if let headerView = self.headerView {
                self.headerView = nil
                headerView.view?.removeFromSuperview()
            }
            
            let previousContentSize = self.scrollView.contentSize
            let updateContentSize = {
                self.scrollView.contentSize = contentSize
                self.scrollView.contentInset = UIEdgeInsets(top: max(0.0, availableSize.height - contentSize.height) + contentSize.height, left: 0.0, bottom: 0.0, right: 0.0)
            }
            if previousContentSize.height.isZero {
                updateContentSize()
            }
            
            self.scrollView.isScrollEnabled = component.isScrollEnabled
            
            self.ignoreScrolling = false
            // A sheet taller than the screen rests with its top in view and scrolls up to its bottom.
            let restingOffset = sheetRestingScrollOffset(contentHeight: contentSize.height, containerHeight: availableSize.height, keepsBottomVisible: sheetEnvironment.isCentered || sheetEnvironment.hasInputHeight || !component.isScrollEnabled)
            self.currentRestsOnTop = restingOffset < contentSize.height - availableSize.height
            if let currentAvailableSize = self.currentAvailableSize, currentAvailableSize.height != availableSize.height {
                // The scroll extents depend on the container's height (a rotation, a fold): without them the drag to
                // dismiss kept measuring against the previous height, and after portrait to landscape a sheet could
                // hardly be dragged away. Nothing here is a drag, so the dismissal check sits out.
                self.ignoreScrolling = true
                updateContentSize()
                self.scrollView.contentOffset = CGPoint(x: 0.0, y: restingOffset)
                self.ignoreScrolling = false
            } else if component.followContentSizeChanges, !previousContentSize.height.isZero, previousContentSize != contentSize {
                transition.setBounds(view: self.scrollView, bounds: CGRect(origin: CGPoint(x: 0.0, y: restingOffset), size: availableSize), completion: { _ in
                    updateContentSize()
                })
            }
            if self.currentHasInputHeight != previousHasInputHeight {
                // When the keyboard goes down, a sheet taller than the screen stays where it was, down to its new bottom,
                // so what sat just above the keyboard (a comment field's Send) stays in view instead of the sheet
                // jumping to its top.
                var targetOffset = restingOffset
                if previousHasInputHeight, !self.currentHasInputHeight, self.currentRestsOnTop {
                    targetOffset = max(restingOffset, min(self.scrollView.bounds.minY, contentSize.height - availableSize.height))
                }
                transition.setBounds(view: self.scrollView, bounds: CGRect(origin: CGPoint(x: 0.0, y: targetOffset), size: self.scrollView.bounds.size))
            }
            
            self.currentAvailableSize = availableSize
            
            if !component.hasDimView {
                self.dimView.backgroundColor = .clear
            }
            
            if environment[SheetComponentEnvironment.self].value.isDisplaying, !self.previousIsDisplaying, let _ = transition.userData(ViewControllerComponentContainer.AnimateInTransition.self) {
                self.animateIn()
            } else if !environment[SheetComponentEnvironment.self].value.isDisplaying, self.previousIsDisplaying, let _ = transition.userData(ViewControllerComponentContainer.AnimateOutTransition.self) {
                if component.autoAnimateOut {
                    self.animateOut(completion: {})
                }
            }
            if !sheetEnvironment.isDisplaying && !component.autoAnimateOut {
                
            } else {
                self.previousIsDisplaying = sheetEnvironment.isDisplaying
            }
            self.dismiss = sheetEnvironment.dismiss
            
            return availableSize
        }
    }
    
    public func makeView() -> View {
        return View(frame: CGRect())
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public final class SheetBackgroundView: UIView {
    let topCornersView = UIView()
    let bottomCornersView = UIView()
    private var usesBottomCornerRadii = false
    
    public override init(frame: CGRect) {
        super.init(frame: frame)
        
        self.topCornersView.clipsToBounds = true
        self.topCornersView.layer.cornerCurve = .continuous
        self.topCornersView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        
        self.bottomCornersView.clipsToBounds = true
        self.bottomCornersView.layer.cornerCurve = .continuous
        self.bottomCornersView.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        
        self.addSubview(self.topCornersView)
        self.topCornersView.addSubview(self.bottomCornersView)
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure()
    }
    
    /// `bottomCornerRadii`, where given (iPhone Duo's cover screen, see `CornerRadii.sheetBottomCornerRadii`), rounds
    /// each bottom corner by its own radius where the OS has per-corner radii, and by the larger of the two otherwise.
    public func update(size: CGSize, color: UIColor, topCornerRadius: CGFloat, bottomCornerRadius: CGFloat, bottomCornerRadii: (left: CGFloat, right: CGFloat)? = nil, transition: ComponentTransition) {
        transition.setCornerRadius(layer: self.topCornersView.layer, cornerRadius: topCornerRadius)
        if let bottomCornerRadii, CALayer.cornerRadiiSupported {
            self.usesBottomCornerRadii = true
            self.bottomCornersView.layer.setCornerRadii(CornerRadii(topLeft: 0.0, topRight: 0.0, bottomLeft: bottomCornerRadii.left, bottomRight: bottomCornerRadii.right))
        } else {
            let radius = bottomCornerRadii.map { max($0.left, $0.right) } ?? bottomCornerRadius
            if self.usesBottomCornerRadii {
                self.usesBottomCornerRadii = false
                self.bottomCornersView.layer.setCornerRadii(CornerRadii(uniform: radius))
            }
            transition.setCornerRadius(layer: self.bottomCornersView.layer, cornerRadius: radius)
        }
        
        transition.setFrame(view: self.topCornersView, frame: CGRect(origin: .zero, size: size))
        transition.setFrame(view: self.bottomCornersView, frame: CGRect(origin: .zero, size: size))
        
        transition.setBackgroundColor(view: self.bottomCornersView, color: color)
    }
}

private final class SheetBackgroundBlurView: UIView {
    private let clipView = SheetBackgroundView()
    private let effectView = UIVisualEffectView()
    private var currentStyle: UIBlurEffect.Style?
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        
        self.addSubview(self.clipView)
        self.clipView.bottomCornersView.addSubview(self.effectView)
    }
    
    required init?(coder: NSCoder) {
        preconditionFailure()
    }
    
    func update(style: UIBlurEffect.Style, size: CGSize, topCornerRadius: CGFloat, bottomCornerRadius: CGFloat, bottomCornerRadii: (left: CGFloat, right: CGFloat)? = nil, transition: ComponentTransition) {
        if self.currentStyle != style {
            self.currentStyle = style
            self.effectView.effect = UIBlurEffect(style: style)
        }
        
        self.clipView.update(size: size, color: .clear, topCornerRadius: topCornerRadius, bottomCornerRadius: bottomCornerRadius, bottomCornerRadii: bottomCornerRadii, transition: transition)
        transition.setFrame(view: self.clipView, frame: CGRect(origin: .zero, size: size))
        transition.setFrame(view: self.effectView, frame: CGRect(origin: .zero, size: size))
    }
}
