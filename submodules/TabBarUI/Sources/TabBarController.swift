import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
import Display
import TelegramPresentationData

public final class TabBarItemInfo: NSObject {
    public let previewing: Bool
    
    public init(previewing: Bool) {
        self.previewing = previewing
        
        super.init()
    }
    
    override public func isEqual(_ object: Any?) -> Bool {
        if let object = object as? TabBarItemInfo {
            if self.previewing != object.previewing {
                return false
            }
            return true
        } else {
            return false
        }
    }
    
    public static func ==(lhs: TabBarItemInfo, rhs: TabBarItemInfo) -> Bool {
        if lhs.previewing != rhs.previewing {
            return false
        }
        return true
    }
}

public enum TabBarContainedControllerPresentationUpdate {
    case dismiss
    case present
    case progress(CGFloat)
}

public protocol TabBarContainedController {
    func presentTabBarPreviewingController(sourceNodes: [ASDisplayNode])
    func updateTabBarPreviewingControllerPresentation(_ update: TabBarContainedControllerPresentationUpdate)
}

private let tabSwipeAnimationKey = "tabSwipe"

/// The swipe between tabs yields to other recognizers the way the chat list's folder pager does: never along with
/// another one, ahead of the plain pans (a list's scroll and a row's swipe actions wait for it to fail), on equal terms
/// with the other interactive transitions.
private final class TabSwipeGestureRecognizerDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }
    
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        if let _ = otherGestureRecognizer as? InteractiveTransitionGestureRecognizer {
            return false
        }
        if let _ = otherGestureRecognizer as? UIPanGestureRecognizer {
            return true
        }
        return false
    }
}

/// A swipe between the current tab and one next to it: the neighbour's content beside the current tab's, the two
/// following the finger, then settling on the tab the swipe ends at.
private final class TabSwipe {
    /// The tab that was the current one when the swipe began.
    let origin: ViewController
    let originIndex: Int
    let directions: InteractiveTransitionGestureRecognizerDirections
    /// The tab brought in beside `origin`: on its left (`side` -1, the previous tab) or on its right (1, the next one).
    var neighbour: (controller: ViewController, index: Int, side: Int)?
    /// Where `origin`'s content is, from its place at rest; the neighbour's is one width further on its side.
    var offset: CGFloat = 0.0
    /// The finger is up: the two tabs move to their places at rest.
    var isSettling: Bool = false
    /// The swipe ended on the neighbour, which is the current tab since the release.
    var isCommitted: Bool = false
    /// The tabs' views cut at their own edges for the swipe (`clipTabSwipeView`), with what they were before.
    var clippedViews: [(view: UIView, clipsToBounds: Bool)] = []
    
    init(origin: ViewController, originIndex: Int, directions: InteractiveTransitionGestureRecognizerDirections) {
        self.origin = origin
        self.originIndex = originIndex
        self.directions = directions
    }
}

/// A tap's transition between tabs that is still on screen: the tab it left stays under the one fading in until
/// `complete`, which takes it out of the hierarchy once.
private final class TabSelectionTransition {
    let controller: ViewController
    private var commit: (() -> Void)?
    
    init(controller: ViewController, commit: @escaping () -> Void) {
        self.controller = controller
        self.commit = commit
    }
    
    func complete() {
        if let commit = self.commit {
            self.commit = nil
            commit()
        }
    }
}

/// Whether `view` keeps horizontal drags at `point` (in its coordinates) for itself, so that a swipe starting on it
/// does not switch tabs: a list turned on its side, a scroll view with content to its sides, and the controls a finger
/// drags along. Not `disablesInteractiveTransitionGestureRecognizer`: a list row with swipe actions sets it (every chat
/// row does), and a swipe from a row's middle is the pager's, as the chat list's folder pager takes it; the row's own
/// swipe starts in the screen's edge zones, which this swipe never takes, and an open row refuses it through
/// `disablesInteractiveTransitionGestureRecognizerNow`, which the recognizer asks itself.
private func tabSwipeIsRefused(by view: UIView, at point: CGPoint) -> Bool {
    if let test = view.interactiveTransitionGestureRecognizerTest, test(point) {
        return true
    }
    if view is UISlider || view is UISwitch || view is UITextField || view is UITextView {
        return true
    }
    if let scrollView = view as? UIScrollView, scrollView.isScrollEnabled, scrollView.contentSize.width > scrollView.bounds.width + 1.0 {
        return true
    }
    if view is ListViewBackingView {
        let angle = abs(atan2(view.transform.b, view.transform.a))
        if abs(angle - CGFloat.pi / 2.0) < 0.001 {
            return true
        }
    }
    return false
}

open class TabBarControllerImpl: ViewController, TabBarController {
    private var validLayout: ContainerViewLayout?
    
    private var tabBarControllerNode: TabBarControllerNode {
        get {
            return super.displayNode as! TabBarControllerNode
        }
    }
    
    open override func updateNavigationCustomData(_ data: Any?, progress: CGFloat, transition: ContainedViewLayoutTransition) {
        for controller in self.controllers {
            controller.updateNavigationCustomData(data, progress: progress, transition: transition)
        }
    }
    
    open override func narrowMasterRevealUpdated(_ isRevealed: Bool) {
        for controller in self.controllers {
            controller.narrowMasterRevealUpdated(isRevealed)
        }
    }
    
    public private(set) var controllers: [ViewController] = []
    
    private let _ready = Promise<Bool>()
    override open var ready: Promise<Bool> {
        return self._ready
    }
    
    private var _selectedIndex: Int?
    public var selectedIndex: Int {
        get {
            if let _selectedIndex = self._selectedIndex {
                return _selectedIndex
            } else {
                return 0
            }
        } set(value) {
            let index = max(0, min(self.controllers.count - 1, value))
            if self._selectedIndex != index {
                self._selectedIndex = index
                
                self.updateSelectedIndex(animated: true)
            }
        }
    }
    
    public var currentController: ViewController?
    
    override public var transitionNavigationBar: NavigationBar? {
        return self.currentController?.navigationBar
    }
    
    override public var navigationBarTransitionSource: NavigationBarTransitionSource? {
        return self.currentController?.navigationBarTransitionSource
    }

    override public func navigationExpansionSource(above controller: ViewController, operation: NavigationExpansionOperation) -> NavigationExpansionSource? {
        return self.currentController?.navigationExpansionSource(above: controller, operation: operation)
    }
    
    private let pendingControllerDisposable = MetaDisposable()
    
    private var tabSwipeRecognizer: InteractiveTransitionGestureRecognizer?
    private let tabSwipeRecognizerDelegate = TabSwipeGestureRecognizerDelegate()
    private var tabSwipe: TabSwipe?
    /// Taps' transitions between tabs that are still on screen.
    private var tabSelectionTransitions: [TabSelectionTransition] = []
    
    private var didAppear: Bool = false
    private var neighbourPreloadGeneration: Int = 0
    
    /// The server's killswitch for swipes between tabs (`ios_killswitch_disable_tab_swipe`, wired by
    /// `TelegramRootController`), asked again at every use. While it answers true the tab bar takes no swipe
    /// (`takesSwipesBetweenTabs` is false, so the chat lists' folder pagers keep their outward swipes and the story
    /// camera's, as before the swipe) and loads no tab ahead of time beside the selected one.
    public var swipesBetweenTabsDisabled: () -> Bool = { false }
    
    private var theme: PresentationTheme
    private var strings: PresentationStrings
    
    private let maxItemLength: CGFloat?
    public var hidesTabBar: Bool = false {
        didSet {
            if self.isNodeLoaded {
                self.tabBarControllerNode.hidesBarWithGlass = self.hidesTabBar
                self.tabBarControllerNode.tabBarHidden = self.hidesTabBar
            }
        }
    }
    public var hidesTabBarItems: Bool = false {
        didSet {
            if self.isNodeLoaded {
                self.tabBarControllerNode.hidesItems = self.hidesTabBarItems
            }
        }
    }

    public init(theme: PresentationTheme, strings: PresentationStrings, maxItemLength: CGFloat? = nil) {
        self.theme = theme
        self.strings = strings
        self.maxItemLength = maxItemLength
        
        super.init(navigationBarPresentationData: nil)
        
        self.scrollToTop = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            if let controller = strongSelf.currentController {
                controller.scrollToTop?()
            }
        }
    }

    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        self.pendingControllerDisposable.dispose()
    }
    
    public func updateTheme(theme: PresentationTheme) {
        if self.theme !== theme {
            self.theme = theme
            if self.isNodeLoaded {
                self.tabBarControllerNode.updateTheme(theme)
            }
        }
    }
    
    private var debugTapCounter: (Double, Int) = (0.0, 0)
    
    public func frameForControllerTab(controller: ViewController) -> CGRect? {
        if let index = self.controllers.firstIndex(of: controller) {
            return self.tabBarControllerNode.frameForControllerTab(at: index)
        } else {
            return nil
        }
    }
    
    public func isPointInsideContentArea(point: CGPoint) -> Bool {
        return self.tabBarControllerNode.isPointInsideContentArea(point: point)
    }
    
    public func verticalTabBarFrame(for layout: ContainerViewLayout) -> CGRect? {
        return self.tabBarControllerNode.sidePlacement(for: layout)?.frame
    }
    
    public func updateIsTabBarEnabled(_ value: Bool, transition: ContainedViewLayoutTransition) {
        self.tabBarControllerNode.updateIsTabBarEnabled(value, transition: transition)
    }
    
    public func updateIsTabBarHidden(_ value: Bool, transition: ContainedViewLayoutTransition) {
        self.tabBarControllerNode.tabBarHidden = value
        if let layout = self.validLayout {
            self.containerLayoutUpdated(layout, transition: .animated(duration: 0.4, curve: .slide))
        }
    }
    
    override open func loadDisplayNode() {
        self.displayNode = TabBarControllerNode(theme: self.theme, strings: self.strings, maxItemLength: self.maxItemLength, itemSelected: { [weak self] index, longTap, itemNodes in
            if let strongSelf = self {
                // A tap on the bar ends a swipe between tabs where it is.
                strongSelf.finishTabSwipeImmediately()
                
                if longTap, let controller = strongSelf.controllers[index] as? TabBarContainedController {
                    controller.presentTabBarPreviewingController(sourceNodes: itemNodes)
                    return
                }

                let timestamp = CACurrentMediaTime()
                if strongSelf.debugTapCounter.0 < timestamp - 0.4 {
                    strongSelf.debugTapCounter.0 = timestamp
                    strongSelf.debugTapCounter.1 = 0
                }
                    
                if strongSelf.debugTapCounter.0 >= timestamp - 0.4 {
                    strongSelf.debugTapCounter.0 = timestamp
                    strongSelf.debugTapCounter.1 += 1
                }
                
                if strongSelf.debugTapCounter.1 >= 10 {
                    strongSelf.debugTapCounter.1 = 0
                    
                    strongSelf.controllers[index].tabBarItemDebugTapAction?()
                }
                
                if let validLayout = strongSelf.validLayout {
                    var updatedLayout = validLayout
                    
                    if strongSelf.tabBarControllerNode.sidePlacement(for: validLayout) == nil {
                        var tabBarHeight: CGFloat
                        var options: ContainerViewLayoutInsetOptions = []
                        if validLayout.metrics.widthClass == .regular {
                            options.insert(.input)
                        }
                        let bottomInset: CGFloat = validLayout.insets(options: options).bottom
                        if !validLayout.safeInsets.left.isZero {
                            tabBarHeight = 34.0 + bottomInset
                        } else {
                            tabBarHeight = 49.0 + bottomInset
                        }
                        updatedLayout.intrinsicInsets.bottom = tabBarHeight
                    }
                    
                    strongSelf.controllers[index].containerLayoutUpdated(updatedLayout, transition: .immediate)
                }
                let startTime = CFAbsoluteTimeGetCurrent()
                strongSelf.pendingControllerDisposable.set((strongSelf.controllers[index].ready.get()
                |> deliverOnMainQueue).start(next: { _ in
                    if let strongSelf = self {
                        let readyTime = CFAbsoluteTimeGetCurrent() - startTime
                        if readyTime > 0.5 {
                            print("TabBarController: controller took \(readyTime) to become ready")
                        }
                        
                        if strongSelf.selectedIndex == index {
                            if let controller = strongSelf.currentController {
                                if longTap {
                                    controller.longTapWithTabBar?()
                                } else {
                                    controller.scrollToTopWithTabBar?()
                                }
                            }
                        } else {
                            strongSelf.selectedIndex = index
                        }
                    }
                }))
            }
        }, itemHasDoubleTapAction: { [weak self] index in
            guard let self else {
                return false
            }
            if index >= 0 && index < self.tabBarControllerNode.tabBarItems.count {
                return self.controllers[index].tabBarItemHasDoubleTapAction()
            }
            return false
        }, itemDoubleTapped: { [weak self] index in
            guard let self else {
                return
            }
            if index >= 0 && index < self.tabBarControllerNode.tabBarItems.count {
                self.controllers[index].tabBarItemPerformDoubleTapAction()
            }
        }, contextAction: { [weak self] index, view, gesture in
            guard let strongSelf = self else {
                return
            }
            if index >= 0 && index < strongSelf.tabBarControllerNode.tabBarItems.count {
                strongSelf.controllers[index].tabBarItemContextAction(sourceView: view, gesture: gesture)
            }
        }, swipeAction: { [weak self] index, direction in
            guard let strongSelf = self else {
                return
            }
            if index >= 0 && index < strongSelf.tabBarControllerNode.tabBarItems.count {
                strongSelf.controllers[index].tabBarItemSwipeAction(direction: direction)
            }
        }, toolbarActionSelected: { [weak self] action in
            self?.currentController?.toolbarActionSelected(action: action)
        }, disabledPressed: { [weak self] in
            self?.currentController?.tabBarDisabledAction()
        }, activateSearch: { [weak self] in
            guard let self else {
                return
            }
            self.currentController?.tabBarActivateSearch()
        }, deactivateSearch: { [weak self] in
            guard let self else {
                return
            }
            self.currentController?.tabBarDeactivateSearch()
        })
        
        let tabSwipeRecognizer = InteractiveTransitionGestureRecognizer(target: self, action: #selector(self.tabSwipeGesture(_:)), allowedDirections: { [weak self] point in
            guard let self else {
                return []
            }
            return self.tabSwipeAllowedDirections(at: point)
        }, edgeWidth: .widthMultiplier(factor: 1.0 / 6.0, min: 22.0, max: 80.0))
        tabSwipeRecognizer.delegate = self.tabSwipeRecognizerDelegate
        tabSwipeRecognizer.delaysTouchesBegan = false
        tabSwipeRecognizer.cancelsTouchesInView = true
        self.tabSwipeRecognizer = tabSwipeRecognizer
        self.displayNode.view.addGestureRecognizer(tabSwipeRecognizer)
        
        self.updateSelectedIndex()
        self.displayNodeDidLoad()
    }
    
    public func updateBackgroundAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition) {
    }
    
    private func updateSelectedIndex(animated: Bool = false) {
        if !self.isNodeLoaded {
            return
        }
        
        // A selection made any other way ends a swipe between tabs where it is.
        self.finishTabSwipeImmediately()
        
        var animated = animated
        if let layout = self.validLayout, case .regular = layout.metrics.widthClass {
            animated = false
        }
        
        let tabBarSelectedIndex = self.selectedIndex
        self.tabBarControllerNode.updateSelectedIndex(index: tabBarSelectedIndex)
        
        var transitionScale: CGFloat = 0.998
        if let currentView = self.currentController?.view {
            transitionScale = (currentView.frame.height - 3.0) / currentView.frame.height
        }
        if let currentController = self.currentController {
            currentController.willMove(toParent: nil)
            currentController.tabBarSearchStateUpdated = nil
            currentController.currentTabBarSearchNode = nil
            
            if animated {
                currentController.view.layer.animateScale(from: 1.0, to: transitionScale, duration: 0.12, timingFunction: kCAMediaTimingFunctionSpring, removeOnCompletion: false, completion: { completed in
                    if completed {
                        currentController.view.layer.removeAllAnimations()
                    }
                })
            }
            currentController.removeFromParent()
            currentController.didMove(toParent: nil)
            
            self.currentController = nil
        }
        
        if let _selectedIndex = self._selectedIndex, _selectedIndex < self.controllers.count {
            self.currentController = self.controllers[_selectedIndex]
        }
        // The tab shown takes the tab bar's focus (`inFocusUpdated`). The tab left is told nothing: it disappears, and
        // News must not read leaving it as a viewer over it.
        self.currentController?.inFocusUpdated(isInFocus: self.isInFocus)

        if let currentController = self.currentController {
            currentController.willMove(toParent: self)
            self.addChild(currentController)
            
            let commit = self.tabBarControllerNode.setCurrentController(currentController)
            if animated {
                // The tab left stays under this one until the fade ends, or until a swipe between tabs begins
                // (`completeTabSelectionTransitions`).
                let selectionTransition = TabSelectionTransition(controller: currentController, commit: commit)
                self.tabSelectionTransitions.append(selectionTransition)
                currentController.view.layer.animateScale(from: transitionScale, to: 1.0, duration: 0.15, delay: 0.1, timingFunction: kCAMediaTimingFunctionSpring)
                currentController.view.layer.allowsGroupOpacity = true
                currentController.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1, completion: { [weak self] completed in
                    if completed {
                        currentController.view.layer.allowsGroupOpacity = false
                    }
                    selectionTransition.complete()
                    self?.tabSelectionTransitions.removeAll(where: { $0 === selectionTransition })
                })
            } else {
                commit()
            }
            currentController.didMove(toParent: self)

            self.connectCurrentController(currentController)
        }
        
        if let layout = self.validLayout {
            self.containerLayoutUpdated(layout, transition: .immediate)
        }
        
        self.scheduleNeighbourPreload()
    }
    
    /// What the tab that became the current one gets however it was selected, by a tap or by a swipe: its content
    /// displayed, its status bar style, and its hold on the bar's search.
    private func connectCurrentController(_ currentController: ViewController) {
        currentController.displayNode.recursivelyEnsureDisplaySynchronously(true)
        self.statusBar.statusBarStyle = currentController.statusBar.statusBarStyle

        currentController.tabBarSearchStateUpdated = { [weak self] transition in
            guard let self else {
                return
            }
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout, transition: transition)
            }
        }

        currentController.currentTabBarSearchNode = { [weak self] in
            guard let self else {
                return nil
            }
            return self.tabBarControllerNode.currentSearchNode
        }
    }
    
    // MARK: - Swipe between tabs
    
    public var takesSwipesBetweenTabs: Bool {
        if self.swipesBetweenTabsDisabled() {
            return false
        }
        guard let layout = self.validLayout, layout.metrics.widthClass == .compact else {
            return false
        }
        if self.tabBarControllerNode.sidePlacement(for: layout) != nil || self.tabBarControllerNode.tabBarHidden {
            return false
        }
        return self.controllers.count > 1
    }
    
    /// The directions a horizontal swipe from `point` (in this controller's view) may switch tabs in: the finger moving
    /// right (`.rightCenter`) brings the previous tab in, moving left (`.leftCenter`) the next one. Only under the
    /// horizontal bar of a compact layout, between the tabs there are, where the current tab lets it
    /// (`tabBarSwipeAllowedDirections`), and not from a view with horizontal gestures of its own.
    private func tabSwipeAllowedDirections(at point: CGPoint) -> InteractiveTransitionGestureRecognizerDirections {
        // One swipe under the finger at a time: it keeps its directions. The recognizer asks again at every new touch,
        // and an empty answer fails it, which cancels a swipe that has begun (another finger on the screen sent the
        // tabs back). One that is still settling does not refuse the next: the tab it settles on is the current one
        // already, and the next swipe starts from it (`beginTabSwipe`).
        if let tabSwipe = self.tabSwipe, !tabSwipe.isSettling {
            return tabSwipe.directions
        }
        guard self.takesSwipesBetweenTabs else {
            return []
        }
        // Not while a screen closes back into the tab as a card (the QR code into Settings): the card and what the tab
        // lent it stay where they are and would end over the next tab. A slide's bar is handed over instead
        // (`beginTabSwipe`).
        if let navigationController = self.navigationController as? NavigationController, navigationController.isRunningExpansionTransition {
            return []
        }
        guard let currentController = self.currentController, currentController.isNodeLoaded, currentController.toolbar == nil else {
            return []
        }
        guard let selectedIndex = self.controllers.firstIndex(where: { $0 === currentController }) else {
            return []
        }
        if !self.tabBarControllerNode.isPointInsideContentArea(point: point) {
            return []
        }
        
        var directions: InteractiveTransitionGestureRecognizerDirections = [.leftCenter, .rightCenter]
        if selectedIndex == 0 {
            directions.remove(.rightCenter)
        }
        if selectedIndex == self.controllers.count - 1 {
            directions.remove(.leftCenter)
        }
        directions.formIntersection(currentController.tabBarSwipeAllowedDirections(at: self.view.convert(point, to: currentController.view)))
        if directions.isEmpty {
            return []
        }
        
        // Only from the tab's own content, and not from a view in it that keeps horizontal drags for itself.
        guard let hitView = self.view.hitTest(point, with: nil), hitView.isDescendant(of: currentController.view) else {
            return []
        }
        var nextView: UIView? = hitView
        while let view = nextView, view !== self.view {
            if tabSwipeIsRefused(by: view, at: self.view.convert(point, to: view)) {
                return []
            }
            nextView = view.superview
        }
        return directions
    }
    
    @objc private func tabSwipeGesture(_ recognizer: InteractiveTransitionGestureRecognizer) {
        switch recognizer.state {
        case .began:
            self.beginTabSwipe(recognizer)
        case .changed:
            self.updateTabSwipe(translation: recognizer.translation(in: self.view).x)
        case .ended:
            self.endTabSwipe(velocity: recognizer.velocity(in: self.view).x, cancelled: false)
        case .cancelled:
            self.endTabSwipe(velocity: 0.0, cancelled: true)
        default:
            break
        }
    }
    
    private func beginTabSwipe(_ recognizer: InteractiveTransitionGestureRecognizer) {
        // The last swipe may still be settling: it takes its final state, and this one starts from there. The content
        // jumps by what the settle had left, but the swipe is decided as any swipe from rest: starting where the settle
        // was instead (tried) needs the release rule, the neighbour's side and the settle redone around the carried
        // distance, or flicks are lost.
        self.finishTabSwipeImmediately()
        
        var directions = recognizer.currentAllowedDirections.intersection([.leftCenter, .rightCenter])
        guard self.validLayout != nil, let origin = self.currentController, let originIndex = self.controllers.firstIndex(where: { $0 === origin }) else {
            self.cancelTabSwipeRecognizer()
            return
        }
        // An expansion that began after the finger landed (the QR code opening as a card): refused as at touch-down.
        if let navigationController = self.navigationController as? NavigationController, navigationController.isRunningExpansionTransition {
            self.cancelTabSwipeRecognizer()
            return
        }
        // The tabs may have changed since the touch began.
        if originIndex == 0 {
            directions.remove(.rightCenter)
        }
        if originIndex == self.controllers.count - 1 {
            directions.remove(.leftCenter)
        }
        if directions.isEmpty {
            self.cancelTabSwipeRecognizer()
            return
        }
        
        // A tap on a tab that still waits for the tab to be ready does not switch after the swipe, and a tap's
        // transition still on screen ends now.
        self.pendingControllerDisposable.set(nil)
        self.completeTabSelectionTransitions()
        // A push or pop's bar part may still be on screen above the tab: its glass lingers over the tab's bar for up to
        // 1.5 s after a chat is popped. It does not follow the tab, so it stayed while the tab slid away and vanished
        // over the next tab when it ended. It hands over to the tab's own bar now, which moves with the tab.
        (self.navigationController as? NavigationController)?.endNavigationBarTransitionNow()
        
        let tabSwipe = TabSwipe(origin: origin, originIndex: originIndex, directions: directions)
        self.tabSwipe = tabSwipe
        self.clipTabSwipeView(tabSwipe, origin.view)
        self.updateTabSwipe(translation: recognizer.translation(in: self.view).x)
    }
    
    private func updateTabSwipe(translation: CGFloat) {
        guard let tabSwipe = self.tabSwipe, !tabSwipe.isSettling, let layout = self.validLayout else {
            return
        }
        
        var offset = translation
        if !tabSwipe.directions.contains(.rightCenter) {
            offset = min(0.0, offset)
        }
        if !tabSwipe.directions.contains(.leftCenter) {
            offset = max(0.0, offset)
        }
        offset = max(-layout.size.width, min(layout.size.width, offset))
        tabSwipe.offset = offset
        
        // The side of its start the finger is on picks the tab that comes in: the previous one from the left as the
        // finger moves right, the next one from the right as it moves left. Back across its start, the other one.
        var side = tabSwipe.neighbour?.side ?? 0
        if offset > 0.0 {
            side = -1
        } else if offset < 0.0 {
            side = 1
        }
        if side != 0 && side != tabSwipe.neighbour?.side {
            if let neighbour = tabSwipe.neighbour {
                tabSwipe.neighbour = nil
                self.removeTabSwipeController(neighbour.controller)
            }
            // What a tab does as it disappears or appears may have ended the swipe.
            if self.tabSwipe !== tabSwipe {
                return
            }
            self.addTabSwipeNeighbour(tabSwipe, side: side, layout: layout)
            if self.tabSwipe !== tabSwipe {
                return
            }
        }
        
        self.applyTabSwipeFrames(tabSwipe, layout: layout)
    }
    
    /// Brings the tab on `side` of the current one in: laid out as the current tab is, a child whose view enters the
    /// hierarchy beside the current tab's. It appears there (`viewWillAppear`, `viewDidAppear`), as a tab a tap
    /// selects does.
    private func addTabSwipeNeighbour(_ tabSwipe: TabSwipe, side: Int, layout: ContainerViewLayout) {
        let index = tabSwipe.originIndex + side
        if index < 0 || index >= self.controllers.count {
            return
        }
        let controller = self.controllers[index]
        tabSwipe.neighbour = (controller, index, side)
        
        controller.containerLayoutUpdated(self.layoutForNeighbouringTab(layout), transition: .immediate)
        self.clipTabSwipeView(tabSwipe, controller.view)
        if self.tabSwipe !== tabSwipe {
            return
        }
        // A tap that left this tab may have left its scale on it.
        controller.view.layer.removeAnimation(forKey: "transform.scale")
        controller.view.frame = CGRect(origin: CGPoint(x: tabSwipe.offset + CGFloat(side) * layout.size.width, y: 0.0), size: layout.size)
        
        self.addChild(controller)
        self.tabBarControllerNode.insertNeighbourController(controller)
        if self.tabSwipe !== tabSwipe {
            return
        }
        controller.didMove(toParent: self)
        
        controller.displayNode.recursivelyEnsureDisplaySynchronously(true)
    }
    
    /// A tab's content may reach past its view: the chat list keeps the folders next to the current one beside it, just
    /// off screen. While a swipe moves the tab its view is cut at its own edges, so that they do not show over the tab
    /// beside it; the swipe's end gives the view back as it was.
    private func clipTabSwipeView(_ tabSwipe: TabSwipe, _ view: UIView) {
        if tabSwipe.clippedViews.contains(where: { $0.view === view }) {
            return
        }
        tabSwipe.clippedViews.append((view, view.clipsToBounds))
        view.clipsToBounds = true
    }
    
    /// A tab of a swipe that is not the current one leaves as the tab a tap leaves does: out of the children, then out
    /// of the hierarchy, where it disappears (`viewWillDisappear`, `viewDidDisappear`). Its view is left at rest.
    private func removeTabSwipeController(_ controller: ViewController) {
        // A committed swipe's origin left the children at the commit already.
        if controller.parent === self {
            controller.willMove(toParent: nil)
            controller.removeFromParent()
            controller.didMove(toParent: nil)
        }
        
        controller.displayNode.removeFromSupernode()
        controller.view.layer.removeAnimation(forKey: tabSwipeAnimationKey)
        controller.view.frame = CGRect(origin: CGPoint(), size: controller.view.bounds.size)
    }
    
    private func applyTabSwipeFrames(_ tabSwipe: TabSwipe, layout: ContainerViewLayout) {
        tabSwipe.origin.view.frame = CGRect(origin: CGPoint(x: tabSwipe.offset, y: 0.0), size: layout.size)
        if let neighbour = tabSwipe.neighbour {
            neighbour.controller.view.frame = CGRect(origin: CGPoint(x: tabSwipe.offset + CGFloat(neighbour.side) * layout.size.width, y: 0.0), size: layout.size)
        }
    }
    
    private func endTabSwipe(velocity: CGFloat, cancelled: Bool) {
        guard let tabSwipe = self.tabSwipe, !tabSwipe.isSettling else {
            return
        }
        guard let layout = self.validLayout else {
            self.finishTabSwipeImmediately()
            return
        }
        
        // The folder pager's rule: a finger still moving at the release takes the swipe where it moves, a still one
        // leaves it on the nearer side.
        var isCommitted = false
        if !cancelled && !tabSwipe.offset.isZero {
            if abs(velocity) > 10.0 {
                isCommitted = (velocity > 0.0) == (tabSwipe.offset > 0.0)
            } else {
                isCommitted = abs(tabSwipe.offset) > layout.size.width / 2.0
            }
        }
        
        let previousOffset = tabSwipe.offset
        tabSwipe.isSettling = true
        if isCommitted, let neighbour = tabSwipe.neighbour {
            tabSwipe.offset = -CGFloat(neighbour.side) * layout.size.width
            self.commitTabSwipe(tabSwipe, neighbour: neighbour.controller, index: neighbour.index)
        } else {
            tabSwipe.offset = 0.0
            self.applyTabSwipeFrames(tabSwipe, layout: layout)
        }
        if self.tabSwipe !== tabSwipe {
            return
        }
        
        // The two views are at their places at rest already; they slide there from where the finger left them.
        let distance = previousOffset - tabSwipe.offset
        if abs(distance) < 0.5 {
            self.finishTabSwipe(tabSwipe)
            return
        }
        let fromValue = NSValue(cgPoint: CGPoint(x: distance, y: 0.0))
        let toValue = NSValue(cgPoint: CGPoint())
        tabSwipe.origin.view.layer.animate(from: fromValue, to: toValue, keyPath: "position", timingFunction: kCAMediaTimingFunctionSpring, duration: 0.4, additive: true, completion: { [weak self, weak tabSwipe] _ in
            guard let self, let tabSwipe else {
                return
            }
            self.finishTabSwipe(tabSwipe)
        }, key: tabSwipeAnimationKey)
        if let neighbour = tabSwipe.neighbour {
            neighbour.controller.view.layer.animate(from: fromValue, to: toValue, keyPath: "position", timingFunction: kCAMediaTimingFunctionSpring, duration: 0.4, additive: true, key: tabSwipeAnimationKey)
        }
    }
    
    /// A swipe released towards the neighbour: it becomes the current tab where it is, without a tap's transition, and
    /// the bar's selection moves to it. The tab left stays beside it until the two have settled (`finishTabSwipe`).
    private func commitTabSwipe(_ tabSwipe: TabSwipe, neighbour: ViewController, index: Int) {
        tabSwipe.isCommitted = true
        
        self._selectedIndex = index
        self.tabBarControllerNode.updateSelectedIndex(index: index)
        
        tabSwipe.origin.tabBarSearchStateUpdated = nil
        tabSwipe.origin.currentTabBarSearchNode = nil
        // The tab left leaves the children now, as after a tap: what it still has under way (a QR code it prepares to
        // push) finds no navigation controller and is dropped instead of opening over the new tab. Its view stays beside
        // the new tab until the settle ends (`finishTabSwipe`).
        tabSwipe.origin.willMove(toParent: nil)
        tabSwipe.origin.removeFromParent()
        tabSwipe.origin.didMove(toParent: nil)
        
        self.currentController = neighbour
        // As after a tap: the tab shown takes the tab bar's focus, the tab left is told nothing.
        neighbour.inFocusUpdated(isInFocus: self.isInFocus)
        let _ = self.tabBarControllerNode.setCurrentController(neighbour, isInPlace: true)
        self.connectCurrentController(neighbour)
        
        if let layout = self.validLayout {
            self.containerLayoutUpdated(layout, transition: .immediate)
        }
    }
    
    /// The end of a swipe between tabs, settled or cut short: the tab that is not the current one leaves, and the
    /// current one is at rest.
    private func finishTabSwipe(_ tabSwipe: TabSwipe) {
        guard self.tabSwipe === tabSwipe else {
            return
        }
        self.tabSwipe = nil
        
        for (view, clipsToBounds) in tabSwipe.clippedViews {
            view.clipsToBounds = clipsToBounds
        }
        tabSwipe.clippedViews = []
        
        tabSwipe.origin.view.layer.removeAnimation(forKey: tabSwipeAnimationKey)
        if let neighbour = tabSwipe.neighbour {
            neighbour.controller.view.layer.removeAnimation(forKey: tabSwipeAnimationKey)
        }
        
        if tabSwipe.isCommitted {
            if tabSwipe.origin !== self.currentController {
                self.removeTabSwipeController(tabSwipe.origin)
            }
        } else if let neighbour = tabSwipe.neighbour {
            tabSwipe.neighbour = nil
            if neighbour.controller !== self.currentController {
                self.removeTabSwipeController(neighbour.controller)
            }
        }
        if let currentController = self.currentController, currentController.isNodeLoaded {
            currentController.view.frame = CGRect(origin: CGPoint(), size: currentController.view.bounds.size)
        }
        
        self.scheduleNeighbourPreload()
    }
    
    /// Ends a swipe between tabs where it is, without animation: one still under the finger is cancelled (the current
    /// tab stays), one that is settling takes its final state.
    private func finishTabSwipeImmediately() {
        guard let tabSwipe = self.tabSwipe else {
            return
        }
        let isUnderFinger = !tabSwipe.isSettling
        tabSwipe.isSettling = true
        self.finishTabSwipe(tabSwipe)
        if isUnderFinger {
            // The gesture is still under way: what it reports from here on finds no swipe.
            self.cancelTabSwipeRecognizer()
        }
    }
    
    private func cancelTabSwipeRecognizer() {
        if let tabSwipeRecognizer = self.tabSwipeRecognizer, tabSwipeRecognizer.isEnabled {
            tabSwipeRecognizer.isEnabled = false
            tabSwipeRecognizer.isEnabled = true
        }
    }
    
    /// Ends the taps' transitions still on screen: the tabs they left go now, not from under a swipe, and the current
    /// tab is fully shown.
    private func completeTabSelectionTransitions() {
        let selectionTransitions = self.tabSelectionTransitions
        self.tabSelectionTransitions = []
        for selectionTransition in selectionTransitions {
            selectionTransition.complete()
            let layer = selectionTransition.controller.view.layer
            layer.removeAnimation(forKey: "opacity")
            layer.removeAnimation(forKey: "transform.scale")
            layer.allowsGroupOpacity = false
        }
    }
    
    /// The layout for a tab ahead of its being the current one (beside the current tab during a swipe, loaded in
    /// advance): with the bottom inset the current tab has under the horizontal bar, so that nothing in it moves when
    /// it becomes the current one; with the one a tap lays a tab out with while the bar is away.
    private func layoutForNeighbouringTab(_ layout: ContainerViewLayout) -> ContainerViewLayout {
        var updatedLayout = layout
        if self.tabBarControllerNode.sidePlacement(for: layout) == nil {
            if !self.tabBarControllerNode.tabBarHidden, let bottomInset = self.tabBarControllerNode.currentBottomInset {
                updatedLayout.intrinsicInsets.bottom = bottomInset
            } else {
                var options: ContainerViewLayoutInsetOptions = []
                if layout.metrics.widthClass == .regular {
                    options.insert(.input)
                }
                let bottomInset: CGFloat = layout.insets(options: options).bottom
                if !layout.safeInsets.left.isZero {
                    updatedLayout.intrinsicInsets.bottom = 34.0 + bottomInset
                } else {
                    updatedLayout.intrinsicInsets.bottom = 49.0 + bottomInset
                }
            }
        }
        return updatedLayout
    }
    
    /// A swipe brings a neighbouring tab in at once, without waiting for it to be ready as a tap does: the tabs next
    /// to the current one are loaded a little after it is shown, so that their content is there by then.
    private func scheduleNeighbourPreload() {
        self.neighbourPreloadGeneration += 1
        if !self.didAppear {
            return
        }
        let generation = self.neighbourPreloadGeneration
        Queue.mainQueue().after(0.6, { [weak self] in
            guard let self, self.neighbourPreloadGeneration == generation else {
                return
            }
            self.preloadNeighbour()
        })
    }
    
    private func preloadNeighbour() {
        guard self.isNodeLoaded, self.tabSwipe == nil, !self.swipesBetweenTabsDisabled(), let layout = self.validLayout, layout.metrics.widthClass == .compact, self.tabBarControllerNode.sidePlacement(for: layout) == nil else {
            return
        }
        guard let currentController = self.currentController, let selectedIndex = self.controllers.firstIndex(where: { $0 === currentController }) else {
            return
        }
        for index in [selectedIndex - 1, selectedIndex + 1] {
            if index < 0 || index >= self.controllers.count {
                continue
            }
            let controller = self.controllers[index]
            if controller.isNodeLoaded || !controller.preloadsAsTabNeighbour {
                continue
            }
            // Only its layout, which loads it. One tab per pass: loading takes a while on the main thread.
            controller.containerLayoutUpdated(self.layoutForNeighbouringTab(layout), transition: .immediate)
            self.scheduleNeighbourPreload()
            return
        }
    }
    
    public func updateLayout(transition: ContainedViewLayoutTransition = .immediate) {
        if let layout = self.validLayout {
            self.containerLayoutUpdated(layout, transition: transition)
        }
    }
    
    // Along the bottom unless its layout places it at a side. A bar hidden for a moment (search, selection) still counts,
    // so that what lines up with it does not move meanwhile.
    override open var showsBottomTabBar: Bool {
        guard let layout = self.validLayout else {
            return false
        }
        return self.tabBarControllerNode.sidePlacement(for: layout) == nil
    }
    
    override open func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        // A swipe between tabs is laid out for the size it began at: it ends where it is when the size changes.
        if self.tabSwipe != nil, let previousLayout = self.validLayout, previousLayout.size != layout.size {
            self.finishTabSwipeImmediately()
        }
        
        super.containerLayoutUpdated(layout, transition: transition)
        
        self.validLayout = layout
        
        let bottomInset = self.tabBarControllerNode.containerLayoutUpdated(layout, toolbar: self.currentController?.toolbar, transition: transition)
        
        if let currentController = self.currentController {
            currentController.view.frame = CGRect(origin: CGPoint(), size: layout.size)
            
            var updatedLayout = layout
            if !self.tabBarControllerNode.tabBarHidden, let bottomInset {
                updatedLayout.intrinsicInsets.bottom = bottomInset
            }
            
            currentController.containerLayoutUpdated(updatedLayout, transition: transition)
        }
        
        if let tabSwipe = self.tabSwipe {
            // The two tabs of a swipe stay beside each other, the one still coming in laid out like the current one.
            if !tabSwipe.isSettling, let neighbour = tabSwipe.neighbour {
                neighbour.controller.containerLayoutUpdated(self.layoutForNeighbouringTab(layout), transition: transition)
            }
            self.applyTabSwipeFrames(tabSwipe, layout: layout)
        }
    }
    
    public func updateControllerLayout(controller: ViewController) {
        guard let layout = self.validLayout else {
            return
        }
        if self.controllers.contains(where: { $0 === controller }) {
            let currentController = controller
            currentController.view.frame = CGRect(origin: CGPoint(), size: layout.size)
            
            var updatedLayout = layout
            
            var tabBarHeight: CGFloat
            var options: ContainerViewLayoutInsetOptions = []
            if updatedLayout.metrics.widthClass == .regular {
                options.insert(.input)
            }
            let bottomInset: CGFloat = updatedLayout.insets(options: options).bottom
            if !updatedLayout.safeInsets.left.isZero {
                tabBarHeight = 34.0 + bottomInset
            } else {
                tabBarHeight = 49.0 + bottomInset
            }
            if !self.tabBarControllerNode.tabBarHidden && self.tabBarControllerNode.sidePlacement(for: layout) == nil {
                updatedLayout.intrinsicInsets.bottom = tabBarHeight
            }
            
            currentController.containerLayoutUpdated(updatedLayout, transition: .immediate)
        }
    }
    
    override open func navigationStackConfigurationUpdated(next: [ViewController]) {
        super.navigationStackConfigurationUpdated(next: next)
        for controller in self.controllers {
            controller.navigationStackConfigurationUpdated(next: next)
        }
    }
    
    override open func viewWillDisappear(_ animated: Bool) {
        // A swipe between tabs does not outlast the tab bar's time on screen, nor begins once it is leaving (a finger
        // already down when a push starts).
        self.finishTabSwipeImmediately()
        self.cancelTabSwipeRecognizer()
        
        if let currentController = self.currentController {
            currentController.viewWillDisappear(animated)
        }
    }
    
    override open func viewWillAppear(_ animated: Bool) {
        if let currentController = self.currentController {
            currentController.viewWillAppear(animated)
        }
    }
    
    override open func viewDidAppear(_ animated: Bool) {
        if let currentController = self.currentController {
            currentController.viewDidAppear(animated)
        }
        
        self.didAppear = true
        self.scheduleNeighbourPreload()
    }
    
    override open func viewDidDisappear(_ animated: Bool) {
        if let currentController = self.currentController {
            currentController.viewDidDisappear(animated)
        }
    }

    // The tab on screen learns when another screen covers it (News ends its reads under the media viewer).
    override open func inFocusUpdated(isInFocus: Bool) {
        super.inFocusUpdated(isInFocus: isInFocus)
        if !isInFocus {
            // A sheet or a screen over the tab bar takes the focus (a modal sheet does before it slides up): no swipe
            // between tabs goes on, or begins with a finger already down, behind it.
            self.finishTabSwipeImmediately()
            self.cancelTabSwipeRecognizer()
        }
        self.currentController?.inFocusUpdated(isInFocus: isInFocus)
    }
        
    public func setControllers(_ controllers: [ViewController], selectedIndex: Int?) {
        // A swipe between tabs is between two of the tabs being replaced: it ends where it is.
        self.finishTabSwipeImmediately()
        
        var updatedSelectedIndex: Int? = selectedIndex
        if updatedSelectedIndex == nil, let selectedIndex = self._selectedIndex, selectedIndex < self.controllers.count {
            if let index = controllers.firstIndex(where: { $0 === self.controllers[selectedIndex] }) {
                updatedSelectedIndex = index
            } else {
                updatedSelectedIndex = 0
            }
        }
        self.controllers = controllers
        
        let tabBarItems = self.controllers.map({ TabBarNodeItem(item: $0.tabBarItem, contextActionType: $0.tabBarItemContextActionType) })
        
        self.tabBarControllerNode.updateTabBarItems(items: tabBarItems)
        
        let signals = combineLatest(self.controllers.map({ $0.tabBarItem }).map { tabBarItem -> Signal<Bool, NoError> in
            if let tabBarItem = tabBarItem, tabBarItem.image == nil {
                return Signal { [weak tabBarItem] subscriber in
                    let index = tabBarItem?.addSetImageListener({ image in
                        if image != nil {
                            subscriber.putNext(true)
                            subscriber.putCompletion()
                        }
                    })
                    return ActionDisposable {
                        Queue.mainQueue().async {
                            if let index = index {
                                tabBarItem?.removeSetImageListener(index)
                            }
                        }
                    }
                }
                |> runOn(.mainQueue())
            } else {
                return .single(true)
            }
        })
        |> map { items -> Bool in
            for item in items {
                if !item {
                    return false
                }
            }
            return true
        }
        |> filter { $0 }
        |> take(1)
        
        let allReady = signals
        |> deliverOnMainQueue
        |> mapToSignal { _ -> Signal<Bool, NoError> in
            // wait for tab bar items to be applied
            return .single(true)
            |> delay(0.0, queue: Queue.mainQueue())
        }
        
        self._ready.set(allReady)
        
        if let updatedSelectedIndex = updatedSelectedIndex {
            self.selectedIndex = updatedSelectedIndex
            self.updateSelectedIndex()
        }
    }
}
