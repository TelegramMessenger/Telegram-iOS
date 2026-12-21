import Foundation
import UIKit
import Display
import ComponentFlow
import PagerComponent
import TelegramPresentationData
import TelegramCore
import MultiAnimationRenderer
import AnimationCache
import AccountContext
import LottieAnimationCache
import AnimatedStickerNode
import TelegramAnimatedStickerNode
import SwiftSignalKit
import ShimmerEffect
import PagerComponent
import SoftwareVideo
import AVFoundation
import PhotoResources
import ShimmerEffect
import BatchVideoRendering
import GifVideoLayer
import TelegramUIPreferences
import GridPinchZoom

public final class GifPagerContentComponent: Component {
    public typealias EnvironmentType = (EntityKeyboardChildEnvironment, PagerComponentChildEnvironment)
    
    public enum Subject: Equatable {
        case recent
        case trending
        case emojiSearch([String])
    }
    
    public final class InputInteraction {
        public let performItemAction: (Item, UIView, CGRect) -> Void
        public let openGifContextMenu: (Item, UIView, CGRect, ContextGesture, Bool) -> Void
        public let loadMore: (String) -> Void
        public let openSearch: () -> Void
        public let updateSearchQuery: ([String]?) -> Void
        public let hideBackground: Bool
        public let hasSearch: Bool
        /// The chat media panel's pinch zoom (`MediaPanelZoomLevels`): off unless a host turns it on.
        public var allowsPinchZoom: Bool = false
        
        public init(
            performItemAction: @escaping (Item, UIView, CGRect) -> Void,
            openGifContextMenu: @escaping (Item, UIView, CGRect, ContextGesture, Bool) -> Void,
            loadMore: @escaping (String) -> Void,
            openSearch: @escaping () -> Void,
            updateSearchQuery: @escaping ([String]?) -> Void,
            hideBackground: Bool,
            hasSearch: Bool
        ) {
            self.performItemAction = performItemAction
            self.openGifContextMenu = openGifContextMenu
            self.loadMore = loadMore
            self.openSearch = openSearch
            self.updateSearchQuery = updateSearchQuery
            self.hideBackground = hideBackground
            self.hasSearch = hasSearch
        }
    }
    
    public final class Item: Equatable {
        public let file: FileMediaReference
        public let contextResult: (ChatContextResultCollection, ChatContextResult)?
        
        public init(file: FileMediaReference, contextResult: (ChatContextResultCollection, ChatContextResult)?) {
            self.file = file
            self.contextResult = contextResult
        }
        
        public static func ==(lhs: Item, rhs: Item) -> Bool {
            if lhs === rhs {
                return true
            }
            if lhs.file.media.fileId != rhs.file.media.fileId {
                return false
            }
            if (lhs.contextResult == nil) != (rhs.contextResult != nil) {
                return false
            }
            
            return true
        }
    }
    
    public let context: AccountContext
    public let inputInteraction: InputInteraction
    public let subject: Subject
    public let items: [Item]
    public let isLoading: Bool
    public let loadMoreToken: String?
    public let displaySearchWithPlaceholder: String?
    public let searchCategories: EmojiSearchCategories?
    public let searchInitiallyHidden: Bool
    public let searchState: EmojiPagerContentComponent.SearchState
    public let hideBackground: Bool
    
    public init(
        context: AccountContext,
        inputInteraction: InputInteraction,
        subject: Subject,
        items: [Item],
        isLoading: Bool,
        loadMoreToken: String?,
        displaySearchWithPlaceholder: String?,
        searchCategories: EmojiSearchCategories?,
        searchInitiallyHidden: Bool,
        searchState: EmojiPagerContentComponent.SearchState,
        hideBackground: Bool
    ) {
        self.context = context
        self.inputInteraction = inputInteraction
        self.subject = subject
        self.items = items
        self.isLoading = isLoading
        self.loadMoreToken = loadMoreToken
        self.displaySearchWithPlaceholder = displaySearchWithPlaceholder
        self.searchCategories = searchCategories
        self.searchInitiallyHidden = searchInitiallyHidden
        self.searchState = searchState
        self.hideBackground = hideBackground
    }
    
    public static func ==(lhs: GifPagerContentComponent, rhs: GifPagerContentComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.inputInteraction !== rhs.inputInteraction {
            return false
        }
        if lhs.subject != rhs.subject {
            return false
        }
        if lhs.items != rhs.items {
            return false
        }
        if lhs.isLoading != rhs.isLoading {
            return false
        }
        if lhs.loadMoreToken != rhs.loadMoreToken {
            return false
        }
        if lhs.displaySearchWithPlaceholder != rhs.displaySearchWithPlaceholder {
            return false
        }
        if lhs.searchCategories != rhs.searchCategories {
            return false
        }
        if lhs.searchInitiallyHidden != rhs.searchInitiallyHidden {
            return false
        }
        if lhs.searchState != rhs.searchState {
            return false
        }
        if lhs.hideBackground != rhs.hideBackground {
            return false
        }
        return true
    }
    
    
    public final class View: ContextControllerSourceView, PagerContentViewWithBackground, UIScrollViewDelegate {
        private struct ItemGroupDescription: Equatable {
            let hasTitle: Bool
            let itemCount: Int
        }
        
        private struct ItemGroupLayout: Equatable {
            let frame: CGRect
            let itemTopOffset: CGFloat
            let itemCount: Int
        }
        
        fileprivate struct ItemLayout: Equatable {
            let width: CGFloat
            let containerInsets: UIEdgeInsets
            let itemCount: Int
            let itemSize: CGFloat
            let horizontalSpacing: CGFloat
            let verticalSpacing: CGFloat
            let itemsPerRow: Int
            let contentSize: CGSize
            
            var searchInsets: UIEdgeInsets
            var searchHeight: CGFloat
            
            init(width: CGFloat, containerInsets: UIEdgeInsets, itemCount: Int, columns: Int?) {
                self.width = width
                self.containerInsets = containerInsets
                self.itemCount = itemCount
                self.horizontalSpacing = 1.0
                self.verticalSpacing = 1.0
                
                self.searchHeight = 54.0
                self.searchInsets = UIEdgeInsets(top: max(0.0, containerInsets.top + 1.0), left: containerInsets.left, bottom: 0.0, right: containerInsets.right)
                
                let itemHorizontalSpace = width - self.containerInsets.left - self.containerInsets.right
                let itemsPerRow = EntityKeyboardGridMetrics.gifItemsPerRow(width: width, containerInsets: self.containerInsets, columns: columns)
                
                self.itemsPerRow = itemsPerRow
                
                self.itemSize = floor((itemHorizontalSpace - self.horizontalSpacing * CGFloat(itemsPerRow - 1)) / CGFloat(itemsPerRow))
                
                let numRowsInGroup = (itemCount + (self.itemsPerRow - 1)) / self.itemsPerRow
                self.contentSize = CGSize(width: width, height: self.searchInsets.top + self.searchHeight + self.containerInsets.top + self.containerInsets.bottom + CGFloat(numRowsInGroup) * self.itemSize + CGFloat(max(0, numRowsInGroup - 1)) * self.verticalSpacing)
            }
            
            func frame(at index: Int) -> CGRect {
                let row = index / self.itemsPerRow
                let column = index % self.itemsPerRow
                
                var rect = CGRect(
                    origin: CGPoint(
                        x: self.containerInsets.left + CGFloat(column) * (self.itemSize + self.horizontalSpacing),
                        y: self.containerInsets.top + CGFloat(row) * (self.itemSize + self.verticalSpacing)
                    ),
                    size: CGSize(
                        width: self.itemSize,
                        height: self.itemSize
                    )
                )
                
                if column == self.itemsPerRow - 1 && index < self.itemCount - 1 {
                    rect.size.width = self.width - self.containerInsets.right - rect.minX
                }
                
                return rect
            }
            
            func visibleItems(for rect: CGRect) -> Range<Int>? {
                if self.itemSize <= 0.0 {
                    return nil
                }
                let offsetRect = rect.offsetBy(dx: -self.containerInsets.left, dy: -containerInsets.top)
                var minVisibleRow = Int(floor((offsetRect.minY - self.searchHeight - self.verticalSpacing) / (self.itemSize + self.verticalSpacing)))
                minVisibleRow = max(0, minVisibleRow)
                let maxVisibleRow = Int(ceil((offsetRect.maxY - self.verticalSpacing) / (self.itemSize + self.verticalSpacing)))
                
                let minVisibleIndex = minVisibleRow * self.itemsPerRow
                let maxVisibleIndex = (maxVisibleRow + 1) * self.itemsPerRow - 1
                
                if maxVisibleIndex >= minVisibleIndex {
                    return minVisibleIndex ..< (maxVisibleIndex + 1)
                } else {
                    return nil
                }
            }
        }
        
        fileprivate enum ItemKey: Hashable {
            case media(EngineMedia.Id)
            case placeholder(Int)
        }
        
        fileprivate final class ItemLayer: GifVideoLayer {
            let item: Item?
            
            private var disposable: Disposable?
            private var fetchDisposable: Disposable?
            
            private var isInHierarchyValue: Bool = false
            public var isVisibleForAnimations: Bool = false {
                didSet {
                    if self.isVisibleForAnimations != oldValue {
                        self.updatePlayback()
                    }
                }
            }
            private(set) var displayPlaceholder: Bool = false
            let onUpdateDisplayPlaceholder: (Bool, Double) -> Void
            
            init(
                item: Item?,
                context: AccountContext,
                batchVideoContext: BatchVideoRenderingContext,
                groupId: String,
                attemptSynchronousLoad: Bool,
                onUpdateDisplayPlaceholder: @escaping (Bool, Double) -> Void
            ) {
                self.item = item
                self.onUpdateDisplayPlaceholder = onUpdateDisplayPlaceholder
                
                super.init(context: context, batchVideoContext: batchVideoContext, userLocation: .other, file: item?.file, synchronousLoad: attemptSynchronousLoad)
                
                if item == nil {
                    self.updateDisplayPlaceholder(displayPlaceholder: true, duration: 0.0)
                }
                
                self.started = { [weak self] in
                    let _ = self
                    //self?.updateDisplayPlaceholder(displayPlaceholder: false, duration: 0.2)
                }
            }
            
            override init(layer: Any) {
                self.item = nil
                self.onUpdateDisplayPlaceholder = { _, _ in }
                
                super.init(layer: layer)
            }
            
            required init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            deinit {
                self.disposable?.dispose()
                self.fetchDisposable?.dispose()
            }
            
            override func action(forKey event: String) -> CAAction? {
                if event == kCAOnOrderIn {
                    self.isInHierarchyValue = true
                } else if event == kCAOnOrderOut {
                    self.isInHierarchyValue = false
                }
                self.updatePlayback()
                return nullAction
            }
            
            /// For an owner that adds or removes the layer inside a transaction with actions disabled (a pinch zoom's
            /// layout), where Core Animation sends no `kCAOnOrderIn`/`kCAOnOrderOut` and the layer would never play.
            func setIsInHierarchy(_ value: Bool) {
                if self.isInHierarchyValue != value {
                    self.isInHierarchyValue = value
                    self.updatePlayback()
                }
            }
            
            private func updatePlayback() {
                let shouldBePlaying = self.isInHierarchyValue && self.isVisibleForAnimations
                
                self.shouldBeAnimating = shouldBePlaying
            }
            
            func updateDisplayPlaceholder(displayPlaceholder: Bool, duration: Double) {
                if self.displayPlaceholder == displayPlaceholder {
                    return
                }
                self.displayPlaceholder = displayPlaceholder
                self.onUpdateDisplayPlaceholder(displayPlaceholder, duration)
            }
        }
        
        final class ItemPlaceholderView: UIView {
            private let shimmerView: PortalSourceView?
            private var placeholderView: PortalView?
            
            init(shimmerView: PortalSourceView?) {
                self.shimmerView = shimmerView
                self.placeholderView = PortalView()
                
                super.init(frame: CGRect())
                
                self.clipsToBounds = true
                
                if let placeholderView = self.placeholderView, let shimmerView = self.shimmerView {
                    placeholderView.view.clipsToBounds = true
                    self.addSubview(placeholderView.view)
                    shimmerView.addPortal(view: placeholderView)
                }
            }
            
            required init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            func update(size: CGSize) {
                if let placeholderView = self.placeholderView {
                    placeholderView.view.frame = CGRect(origin: CGPoint(), size: size)
                }
            }
        }
        
        private final class SearchHeaderContainer: UIView {
            override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
                var result: UIView?
                for subview in self.subviews.reversed() {
                    if let value = subview.hitTest(self.convert(point, to: subview), with: event) {
                        result = value
                        break
                    }
                }
                return result
            }
        }
        
        public final class ContentScrollLayer: CALayer {
            public var mirrorLayer: CALayer?
            
            override public init() {
                super.init()
            }
            
            override public init(layer: Any) {
                super.init(layer: layer)
            }
            
            required public init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            override public var position: CGPoint {
                get {
                    return super.position
                } set(value) {
                    if let mirrorLayer = self.mirrorLayer {
                        mirrorLayer.position = value
                    }
                    super.position = value
                }
            }
            
            override public var bounds: CGRect {
                get {
                    return super.bounds
                } set(value) {
                    if let mirrorLayer = self.mirrorLayer {
                        mirrorLayer.bounds = value
                    }
                    super.bounds = value
                }
            }
            
            override public func add(_ animation: CAAnimation, forKey key: String?) {
                if let mirrorLayer = self.mirrorLayer {
                    mirrorLayer.add(animation, forKey: key)
                }
                
                super.add(animation, forKey: key)
            }
            
            override public func removeAllAnimations() {
                if let mirrorLayer = self.mirrorLayer {
                    mirrorLayer.removeAllAnimations()
                }
                
                super.removeAllAnimations()
            }
            
            override public func removeAnimation(forKey: String) {
                if let mirrorLayer = self.mirrorLayer {
                    mirrorLayer.removeAnimation(forKey: forKey)
                }
                
                super.removeAnimation(forKey: forKey)
            }
        }
        
        private final class ContentScrollView: UIScrollView, PagerExpandableScrollView {
            override static var layerClass: AnyClass {
                return ContentScrollLayer.self
            }
            
            private let mirrorView: UIView
            
            init(mirrorView: UIView) {
                self.mirrorView = mirrorView
                
                super.init(frame: CGRect())
                
                (self.layer as? ContentScrollLayer)?.mirrorLayer = mirrorView.layer
                self.canCancelContentTouches = true
            }
            
            required init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            override func touchesShouldCancel(in view: UIView) -> Bool {
                return true
            }
        }
        
        private let clippingView: UIView
        
        private let shimmerHostView: PortalSourceView
        private let standaloneShimmerEffect: StandaloneShimmerEffect
        
        private let mirrorContentScrollView: UIView
        private let scrollView: ContentScrollView
        private let scrollClippingView: UIView
        
        private let placeholdersContainerView: UIView
        /// The resting grid's placement: its containers are the view's own (`scrollView`, `placeholdersContainerView`),
        /// or with pinch zoom a container of its own inside the scroll view (`installZoomContainersIfNeeded`).
        private(set) var restingPass: GifPagerGridPass
        /// Pinch zoom (`GifPagerZoomController`), where the host allows it (`InputInteraction.allowsPinchZoom`).
        private var zoomController: GifPagerZoomController<GifPagerContentComponent.View>?
        private var hasZoomContainers: Bool = false
        /// The second pass during a pinch zoom.
        private var zoomPass: GifPagerGridPass?
        /// The resting pass that `adopt` is replacing, kept until the landed pass is laid out so new cells there can
        /// join its live decodes (twins).
        private var adoptOutgoingPass: GifPagerGridPass?
        private var zoomLadderValue = MediaPanelZoomLadder(columns: [1], stockIndex: 0)
        /// The resting layout's parameters at another column count (the last `update`'s).
        private var zoomItemLayoutFactory: ((Int) -> ItemLayout)?
        /// What the passes of a running zoom were laid out for (the last `update`'s).
        private var zoomContent: GifPagerZoomContent?
        private var isZoomInteractionSuspended: Bool = false
        /// Whether the pinch took over a drag or a deceleration (recorded when it halts the scroll): only then does
        /// resuming snap the offset, as the end of that drag or deceleration would have.
        private var zoomInterruptedScrolling: Bool = false
        private var zoomSuspendedPagerRecognizers: [UIGestureRecognizer] = []
        private var tapRecognizer: UITapGestureRecognizer?
        private var visibleSearchHeader: EmojiSearchHeaderView?
        private let searchHeaderContainer: SearchHeaderContainer
        private let mirrorSearchHeaderContainer: UIView
        private var ignoreScrolling: Bool = false
        
        private var component: GifPagerContentComponent?
        private var pagerEnvironment: PagerComponentChildEnvironment?
        private var theme: PresentationTheme?
        private var batchVideoContext: BatchVideoRenderingContext?
        
        private var currentLoadMoreToken: String?
        
        override init(frame: CGRect) {
            self.clippingView = UIView()
            self.clippingView.clipsToBounds = true
            
            self.shimmerHostView = PortalSourceView()
            self.standaloneShimmerEffect = StandaloneShimmerEffect()
            
            self.placeholdersContainerView = UIView()
            
            self.mirrorContentScrollView = UIView()
            self.mirrorContentScrollView.layer.anchorPoint = CGPoint()
            self.mirrorContentScrollView.clipsToBounds = true
            self.scrollView = ContentScrollView(mirrorView: self.mirrorContentScrollView)
            self.scrollView.layer.anchorPoint = CGPoint()
            
            self.restingPass = GifPagerGridPass(
                containerLayer: self.scrollView.layer,
                containerView: nil,
                placeholdersContainerView: self.placeholdersContainerView,
                itemLayout: ItemLayout(width: 0.0, containerInsets: UIEdgeInsets(), itemCount: 0, columns: nil)
            )
            
            self.searchHeaderContainer = SearchHeaderContainer()
            self.searchHeaderContainer.layer.anchorPoint = CGPoint()
            self.mirrorSearchHeaderContainer = UIView()
            self.mirrorSearchHeaderContainer.layer.anchorPoint = CGPoint()
            
            self.scrollClippingView = UIView()
            self.scrollClippingView.clipsToBounds = true
            
            super.init(frame: frame)
            
            self.addSubview(self.clippingView)
            
            self.shimmerHostView.alpha = 0.0
            self.clippingView.addSubview(self.shimmerHostView)
            
            self.scrollView.delaysContentTouches = false
            if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
                self.scrollView.contentInsetAdjustmentBehavior = .never
            }
            if #available(iOS 13.0, *) {
                self.scrollView.automaticallyAdjustsScrollIndicatorInsets = false
            }
            self.scrollView.showsVerticalScrollIndicator = true
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.scrollsToTop = false
            self.scrollView.delegate = self
            
            self.scrollClippingView.addSubview(self.scrollView)
            self.clippingView.addSubview(self.scrollClippingView)
            
            self.scrollView.addSubview(self.placeholdersContainerView)
            self.clippingView.addSubview(self.searchHeaderContainer)
            
            let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
            self.tapRecognizer = tapRecognizer
            self.addGestureRecognizer(tapRecognizer)
            
            // Multiple touches only while pinch zoom is on (`updateZoomController`): a view that never zooms (the
            // story editor's GIF tab, the kill switch) keeps single-touch presses, as before.
            self.isMultipleTouchEnabled = false
            
            self.useSublayerTransformForActivation = false
            self.shouldBegin = { [weak self] point in
                guard let strongSelf = self else {
                    return false
                }
                if strongSelf.zoomController != nil {
                    if strongSelf.isZoomInteractionSuspended {
                        return false
                    }
                    if let contextGesture = strongSelf.contextGesture, contextGesture.numberOfTouches > 1 {
                        // A second finger is a pinch: the first finger's press fails (its item scales back), and the
                        // press does not move to the item under the second finger.
                        return false
                    }
                }
                strongSelf.targetLayerForActivationProgress = nil
                if let (_, itemLayer) = strongSelf.itemLayer(atPoint: point) {
                    strongSelf.targetLayerForActivationProgress = itemLayer
                    return true
                }
                return false
            }
            self.activated = { [weak self] gesture, location in
                guard let strongSelf = self, let component = strongSelf.component else {
                    gesture.cancel()
                    return
                }
                guard let (item, itemLayer) = strongSelf.itemLayer(atPoint: location) else {
                    gesture.cancel()
                    return
                }
                let rect = strongSelf.scrollView.convert(itemLayer.frame, to: strongSelf)
                component.inputInteraction.openGifContextMenu(item, strongSelf, rect, gesture, component.subject == .recent)
            }
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        override public func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if newWindow == nil {
                self.zoomController?.finish()
            }
        }
        
        private func openGifContextMenu(item: Item, sourceView: UIView, sourceRect: CGRect, gesture: ContextGesture, isSaved: Bool) {
            guard let component = self.component else {
                return
            }
            component.inputInteraction.openGifContextMenu(item, sourceView, sourceRect, gesture, isSaved)
        }
        
        @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
            if case .ended = recognizer.state {
                if let component = self.component, let item = self.item(atPoint: recognizer.location(in: self)), let itemView = self.restingPass.visibleItemLayers[.media(item.file.media.fileId)] {
                    component.inputInteraction.performItemAction(item, self, self.scrollView.convert(itemView.frame, to: self))
                }
            }
        }
        
        private func item(atPoint point: CGPoint) -> Item? {
            let localPoint = self.convert(point, to: self.scrollView)
            
            for (_, itemLayer) in self.restingPass.visibleItemLayers {
                if itemLayer.frame.contains(localPoint) {
                    return itemLayer.item
                }
            }
            
            return nil
        }
        
        private func itemLayer(atPoint point: CGPoint) -> (Item, ItemLayer)? {
            let localPoint = self.convert(point, to: self.scrollView)
            
            for (_, itemLayer) in self.restingPass.visibleItemLayers {
                if itemLayer.frame.contains(localPoint) {
                    if let item = itemLayer.item {
                        return (item, itemLayer)
                    } else {
                        return nil
                    }
                }
            }
            
            return nil
        }
        
        private var previousScrollingOffset: CGFloat?
        
        public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
            if let presentation = scrollView.layer.presentation() {
                scrollView.bounds = presentation.bounds
                scrollView.layer.removeAllAnimations()
            }
        }
        
        public func scrollViewDidScroll(_ scrollView: UIScrollView) {
            if self.ignoreScrolling {
                return
            }
            
            self.updateVisibleItems(pass: self.restingPass, visibleRect: self.scrollView.bounds, drivesSharedState: true, attemptSynchronousLoads: false, transition: .immediate, fromScrolling: true)
            
            self.updateScrollingOffset(transition: .immediate)
            
            self.requestLoadMoreIfNeeded()
        }
        
        /// Asks for the next page when the offset is within 100 pt of the end.
        fileprivate func requestLoadMoreIfNeeded() {
            if self.scrollView.contentOffset.y >= self.scrollView.contentSize.height - self.scrollView.bounds.height - 100.0 {
                if let component = self.component, let loadMoreToken = component.loadMoreToken, self.currentLoadMoreToken != loadMoreToken {
                    self.currentLoadMoreToken = loadMoreToken
                    component.inputInteraction.loadMore(loadMoreToken)
                }
            }
        }
        
        public func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
            if velocity.y != 0.0 {
                targetContentOffset.pointee.y = self.snappedContentOffset(proposedOffset: targetContentOffset.pointee.y)
            }
        }
        
        public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if self.isZoomInteractionSuspended {
                // A pinch took over the drag: the zoom keeps the offset; scrolling resumes when it lands.
                return
            }
            if !decelerate {
                self.snapScrollingOffsetToInsets()
            }
        }
        
        public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            if self.isZoomInteractionSuspended {
                return
            }
            self.snapScrollingOffsetToInsets()
        }
        
        private func updateScrollingOffset(isReset: Bool = false, transition: ComponentTransition) {
            let isInteracting = self.scrollView.isDragging || self.scrollView.isDecelerating
            if let previousScrollingOffsetValue = self.previousScrollingOffset {
                let currentBounds = self.scrollView.bounds
                var offsetToTopEdge = max(0.0, currentBounds.minY - 0.0)
                var offsetToBottomEdge = max(0.0, self.scrollView.contentSize.height - currentBounds.maxY)
                
                if self.scrollView.contentSize.height < self.scrollView.bounds.height * 2.0 {
                    offsetToTopEdge = 0.0
                    offsetToBottomEdge = self.scrollView.contentSize.height
                }
                
                let relativeOffset = self.scrollView.contentOffset.y - previousScrollingOffsetValue
                self.pagerEnvironment?.onChildScrollingUpdate(PagerComponentChildEnvironment.ContentScrollingUpdate(
                    relativeOffset: relativeOffset,
                    absoluteOffsetToTopEdge: offsetToTopEdge,
                    absoluteOffsetToBottomEdge: offsetToBottomEdge,
                    isReset: isReset,
                    isInteracting: isInteracting,
                    transition: transition
                ))
                self.previousScrollingOffset = self.scrollView.contentOffset.y
            }
            self.previousScrollingOffset = self.scrollView.contentOffset.y
        }
        
        private func snappedContentOffset(proposedOffset: CGFloat) -> CGFloat {
            guard let pagerEnvironment = self.pagerEnvironment else {
                return proposedOffset
            }
            
            let itemLayout = self.restingPass.itemLayout
            var proposedOffset = proposedOffset
            let bounds = self.bounds
            if proposedOffset <= itemLayout.searchInsets.top + itemLayout.searchHeight * 0.5 {
                proposedOffset = 0.0
            } else if proposedOffset + bounds.height > self.scrollView.contentSize.height - pagerEnvironment.containerInsets.bottom {
                proposedOffset = self.scrollView.contentSize.height - bounds.height
            }
            if proposedOffset < pagerEnvironment.containerInsets.top {
                proposedOffset = 0.0
            }
            
            return proposedOffset
        }
        
        private func snapScrollingOffsetToInsets() {
            self.setZoomRestingOffset(self.snappedContentOffset(proposedOffset: self.scrollView.bounds.minY))
        }
        
        /// Springs the offset to `offset`, as the end of a drag snaps it.
        fileprivate func setZoomRestingOffset(_ offset: CGFloat) {
            let transition = ComponentTransition(animation: .curve(duration: 0.4, curve: .spring))
            
            var currentBounds = self.scrollView.bounds
            currentBounds.origin.y = offset
            transition.setBounds(view: self.scrollView, bounds: currentBounds)
            
            self.updateScrollingOffset(transition: transition)
            self.updateVisibleItems(pass: self.restingPass, visibleRect: self.scrollView.bounds, drivesSharedState: true, attemptSynchronousLoads: false, transition: transition, fromScrolling: true)
        }
        
        /// The bottom of the search header in content coordinates (0 without one).
        fileprivate var zoomHeaderBandEnd: CGFloat {
            guard self.visibleSearchHeader != nil else {
                return 0.0
            }
            let itemLayout = self.restingPass.itemLayout
            return itemLayout.searchInsets.top + itemLayout.searchHeight
        }
        
        /// Places the items of `pass` that intersect `visibleRect` (in content coordinates) into the pass's containers.
        /// Only the pass with `drivesSharedState` (the resting one) positions the search header container.
        private func updateVisibleItems(pass: GifPagerGridPass, visibleRect: CGRect, drivesSharedState: Bool, attemptSynchronousLoads: Bool, transition: ComponentTransition, fromScrolling: Bool) {
            guard let component = self.component else {
                return
            }
            let itemLayout = pass.itemLayout
            // No thumbnail reads on the main thread while a pinch zoom runs, whatever asked for this layout.
            let attemptSynchronousLoads = attemptSynchronousLoads && !(self.zoomController?.isZooming ?? false)
            // During a pinch zoom a pass also shows what lies beside its viewport while scaled down.
            let effectiveVisibleRect = pass.zoomBoundRect.map { visibleRect.union($0) } ?? visibleRect
            
            var validIds = Set<ItemKey>()
            
            let searchInset = self.searchInset(itemLayout: itemLayout)
            
            let batchVideoContext: BatchVideoRenderingContext
            if let current = self.batchVideoContext {
                batchVideoContext = current
            } else {
                batchVideoContext = BatchVideoRenderingContext(context: component.context)
                self.batchVideoContext = batchVideoContext
            }
            
            if let itemRange = itemLayout.visibleItems(for: effectiveVisibleRect) {
                for index in itemRange.lowerBound ..< itemRange.upperBound {
                    var item: Item?
                    let itemId: ItemKey
                    if index < component.items.count {
                        item = component.items[index]
                        itemId = .media(component.items[index].file.media.fileId)
                    } else if component.isLoading || component.loadMoreToken != nil {
                        itemId = .placeholder(index)
                    } else {
                        continue
                    }
                    
                    if !component.isLoading {
                        if let placeholderView = pass.visibleItemPlaceholderViews.removeValue(forKey: .placeholder(index)) {
                            pass.visibleItemPlaceholderViews[itemId] = placeholderView
                        }
                    }
                        
                    validIds.insert(itemId)
                    
                    let itemFrame = itemLayout.frame(at: index).offsetBy(dx: 0.0, dy: searchInset)
                    
                    var itemTransition: ComponentTransition = transition
                    var updateItemLayerPlaceholder = false
                    
                    let itemLayer: ItemLayer
                    if let current = pass.visibleItemLayers[itemId] {
                        itemLayer = current
                    } else {
                        updateItemLayerPlaceholder = true
                        itemTransition = .immediate
                        
                        itemLayer = ItemLayer(
                            item: item,
                            context: component.context,
                            batchVideoContext: batchVideoContext,
                            groupId: "savedGif",
                            attemptSynchronousLoad: attemptSynchronousLoads,
                            onUpdateDisplayPlaceholder: { [weak self, weak pass] displayPlaceholder, duration in
                                guard let strongSelf = self, let pass else {
                                    return
                                }
                                if displayPlaceholder {
                                    if let itemLayer = pass.visibleItemLayers[itemId] {
                                        let placeholderView: ItemPlaceholderView
                                        if let current = pass.visibleItemPlaceholderViews[itemId] {
                                            placeholderView = current
                                        } else {
                                            placeholderView = ItemPlaceholderView(shimmerView: strongSelf.shimmerHostView)
                                            pass.visibleItemPlaceholderViews[itemId] = placeholderView
                                            pass.placeholdersContainerView.addSubview(placeholderView)
                                        }
                                        placeholderView.frame = itemLayer.frame
                                        placeholderView.update(size: placeholderView.bounds.size)
                                        
                                        strongSelf.updateShimmerIfNeeded()
                                    }
                                } else {
                                    if let placeholderView = pass.visibleItemPlaceholderViews[itemId] {
                                        pass.visibleItemPlaceholderViews.removeValue(forKey: itemId)
                                        if duration > 0.0 {
                                            if let itemLayer = pass.visibleItemLayers[itemId] {
                                                itemLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.18)
                                            }
                                            
                                            placeholderView.alpha = 0.0
                                            placeholderView.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, completion: { [weak self, weak placeholderView] _ in
                                                placeholderView?.removeFromSuperview()
                                                self?.updateShimmerIfNeeded()
                                            })
                                        } else {
                                            placeholderView.removeFromSuperview()
                                            strongSelf.updateShimmerIfNeeded()
                                        }
                                    }
                                }
                            }
                        )
                        // During a pinch zoom (or its adoption), a cell whose file another pass is already rendering
                        // joins that decode at once: it shows the decode's last frame instead of waiting for its
                        // thumbnail, which now loads asynchronously.
                        if self.zoomController?.isZooming == true || self.adoptOutgoingPass != nil {
                            let otherPass: GifPagerGridPass? = pass === self.restingPass ? self.zoomPass : self.restingPass
                            if otherPass?.visibleItemLayers[itemId]?.isRenderingVideo == true || self.adoptOutgoingPass?.visibleItemLayers[itemId]?.isRenderingVideo == true {
                                itemLayer.setupVideoWithoutThumbnail()
                            }
                        }
                        pass.containerLayer.addSublayer(itemLayer)
                        // A zoom lays passes out with actions disabled: the layer is told it is on screen.
                        itemLayer.setIsInHierarchy(true)
                        pass.visibleItemLayers[itemId] = itemLayer
                    }
                    
                    let itemPosition = CGPoint(x: itemFrame.midX, y: itemFrame.midY)
                    let itemBounds = CGRect(origin: CGPoint(), size: itemFrame.size)
                    
                    //itemTransition.setFrame(layer: itemLayer, frame: itemFrame)
                    itemLayer.bounds = CGRect(origin: CGPoint(), size: itemFrame.size)
                    itemTransition.setPosition(layer: itemLayer, position: itemFrame.center)
                    
                    itemLayer.isVisibleForAnimations = true
                    
                    if let placeholderView = pass.visibleItemPlaceholderViews[itemId] {
                        if placeholderView.layer.position != itemPosition || placeholderView.layer.bounds != itemBounds {
                            itemTransition.setFrame(view: placeholderView, frame: itemFrame)
                            placeholderView.update(size: itemFrame.size)
                        }
                    }
                    
                    if updateItemLayerPlaceholder {
                        if itemLayer.displayPlaceholder {
                            itemLayer.onUpdateDisplayPlaceholder(true, 0.0)
                        } else {
                            itemLayer.onUpdateDisplayPlaceholder(false, 0.2)
                        }
                    }
                }
            }

            var removedIds: [ItemKey] = []
            for (id, itemLayer) in pass.visibleItemLayers {
                if !validIds.contains(id) {
                    removedIds.append(id)
                    itemLayer.setIsInHierarchy(false)
                    itemLayer.removeFromSuperlayer()
                    
                    if let view = pass.visibleItemPlaceholderViews.removeValue(forKey: id) {
                        view.removeFromSuperview()
                    }
                }
            }
            for id in removedIds {
                pass.visibleItemLayers.removeValue(forKey: id)
            }
            
            if !drivesSharedState {
                return
            }
            
            transition.setPosition(view: self.searchHeaderContainer, position: self.scrollView.center)
            var searchContainerBounds = self.scrollView.bounds
            if case .emojiSearch = component.subject {
                searchContainerBounds.origin.y = 0.0
            }
            transition.setBounds(view: self.searchHeaderContainer, bounds: searchContainerBounds)
            
            transition.setPosition(view: self.mirrorSearchHeaderContainer, position: self.scrollView.center)
            transition.setBounds(view: self.mirrorSearchHeaderContainer, bounds: searchContainerBounds)
        }
        
        /// Item frames sit below the search field when the grid shows one.
        private func searchInset(itemLayout: ItemLayout) -> CGFloat {
            if let _ = self.component?.displaySearchWithPlaceholder {
                return itemLayout.searchHeight
            }
            return 0.0
        }
        
        private func updateShimmerIfNeeded() {
            // The resting pass's placeholders, and during a pinch zoom the other pass's too.
            if self.restingPass.placeholdersContainerView.subviews.isEmpty && (self.zoomPass?.placeholdersContainerView.subviews.isEmpty ?? true) {
                self.standaloneShimmerEffect.layer = nil
            } else {
                self.standaloneShimmerEffect.layer = self.shimmerHostView.layer
            }
        }
        
        public func pagerUpdateBackground(backgroundFrame: CGRect, topPanelHeight: CGFloat, bottomPanelHeight: CGFloat, externalTintMaskContainer: UIView?, transition: ComponentTransition) {
            if let externalTintMaskContainer {
                if self.mirrorSearchHeaderContainer.superview !== externalTintMaskContainer {
                    externalTintMaskContainer.addSubview(self.mirrorSearchHeaderContainer)
                }
            }
            
            transition.setFrame(view: self.clippingView, frame: CGRect(origin: CGPoint(), size: CGSize(width: backgroundFrame.width, height: max(0.0, backgroundFrame.height - bottomPanelHeight))))
        }
        
        func update(component: GifPagerContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<EnvironmentType>, transition: ComponentTransition) -> CGSize {
            var contentReset = false
            if let previousComponent = self.component, previousComponent.subject != component.subject {
                contentReset = true
                self.currentLoadMoreToken = nil
            }
            
            let keyboardChildEnvironment = environment[EntityKeyboardChildEnvironment.self].value
            
            let zoomContent = GifPagerZoomContent(
                itemIds: component.items.map { $0.file.media.fileId },
                isLoading: component.isLoading,
                loadMoreToken: component.loadMoreToken,
                isSearch: GifPagerContentComponent.View.isSearch(subject: component.subject),
                size: availableSize,
                insets: environment[PagerComponentChildEnvironment.self].value.containerInsets
            )
            if let zoomController = self.zoomController, zoomController.isZooming {
                // New content (items, a loaded page, search, size) or a tab switch: the zoom lands first, against the
                // content its passes were laid out for, then the update applies.
                if contentReset || !keyboardChildEnvironment.isContentInFocus {
                    zoomController.finish()
                } else {
                    zoomController.prepareForUpdate(from: self.zoomContent, to: zoomContent)
                }
            }
            self.zoomContent = zoomContent
            
            self.component = component
            self.theme = keyboardChildEnvironment.theme
            
            let pagerEnvironment = environment[PagerComponentChildEnvironment.self].value
            self.pagerEnvironment = pagerEnvironment

            pagerEnvironment.scrollToTop.connect { [weak self] in
                guard let self else {
                    return
                }

                self.zoomController?.finish()
                self.scrollView.setContentOffset(CGPoint(), animated: true)
            }

            transition.setFrame(view: self.shimmerHostView, frame: CGRect(origin: CGPoint(), size: availableSize))
            
            let shimmerBackgroundColor = keyboardChildEnvironment.theme.chat.inputPanel.primaryTextColor.withMultipliedAlpha(0.08)
            let shimmerForegroundColor = keyboardChildEnvironment.theme.list.itemBlocksBackgroundColor.withMultipliedAlpha(0.15)
            self.standaloneShimmerEffect.update(background: shimmerBackgroundColor, foreground: shimmerForegroundColor)
            
            let itemContainerInsets = UIEdgeInsets(top: pagerEnvironment.containerInsets.top, left: pagerEnvironment.containerInsets.left, bottom: pagerEnvironment.containerInsets.bottom, right: pagerEnvironment.containerInsets.right)
            var zoomColumns: Int?
            let pinchZoomKillSwitch = component.context.sharedContext.immediateExperimentalUISettings.mediaPanelPinchZoomDisabled
            let isZoomEnabled = MediaPanelZoomLevels.isEnabled(allowsPinchZoom: component.inputInteraction.allowsPinchZoom, killSwitch: pinchZoomKillSwitch)
            if isZoomEnabled {
                let stockColumns = EntityKeyboardGridMetrics.gifItemsPerRow(width: availableSize.width, containerInsets: itemContainerInsets, columns: nil)
                zoomColumns = max(1, MediaPanelZoomLevels.restingColumns(kind: .gifs, stockColumns: stockColumns, allowsPinchZoom: component.inputInteraction.allowsPinchZoom, killSwitch: pinchZoomKillSwitch))
                self.zoomLadderValue = MediaPanelZoomLevels.ladder(kind: .gifs, stockColumns: stockColumns)
                let width = availableSize.width
                let itemCount = component.items.count
                self.zoomItemLayoutFactory = { columns in
                    return ItemLayout(width: width, containerInsets: itemContainerInsets, itemCount: itemCount, columns: columns)
                }
            } else {
                self.zoomItemLayoutFactory = nil
            }
            self.updateZoomController(isEnabled: isZoomEnabled)
            if let zoomController = self.zoomController, zoomController.isZooming {
                // An update that did not end the zoom keeps the level the zoom has the resting pass at.
                zoomColumns = self.restingPass.itemLayout.itemsPerRow
            }
            let itemLayout = ItemLayout(
                width: availableSize.width,
                containerInsets: itemContainerInsets,
                itemCount: component.items.count,
                columns: zoomColumns
            )
            self.restingPass.itemLayout = itemLayout
            
            self.ignoreScrolling = true
            let scrollOriginY: CGFloat = 0.0
            let scrollSize = CGSize(width: availableSize.width, height: availableSize.height)
            
            transition.setPosition(view: self.scrollView, position: CGPoint(x: 0.0, y: scrollOriginY))
            self.scrollView.bounds = CGRect(origin: self.scrollView.bounds.origin, size: scrollSize)
            
            if self.scrollView.contentSize != itemLayout.contentSize {
                self.scrollView.contentSize = itemLayout.contentSize
            }
            if self.scrollView.verticalScrollIndicatorInsets != pagerEnvironment.containerInsets {
                self.scrollView.verticalScrollIndicatorInsets = pagerEnvironment.containerInsets
            }
            
            if contentReset {
                self.scrollView.setContentOffset(CGPoint(), animated: false)
            }
            
            self.previousScrollingOffset = self.scrollView.contentOffset.y
            self.ignoreScrolling = false
            
            if let displaySearchWithPlaceholder = component.displaySearchWithPlaceholder {
                let visibleSearchHeader: EmojiSearchHeaderView
                if let current = self.visibleSearchHeader {
                    visibleSearchHeader = current
                } else {
                    visibleSearchHeader = EmojiSearchHeaderView(activated: { [weak self] isTextInput in
                        guard let strongSelf = self else {
                            return
                        }
                        if isTextInput {
                            strongSelf.component?.inputInteraction.openSearch()
                        }
                    }, deactivated: { _ in
                    }, updateQuery: { [weak self] query in
                        guard let self, let component = self.component else {
                            return
                        }
                        switch query {
                        case .none:
                            component.inputInteraction.updateSearchQuery(nil)
                        case .text:
                            break
                        case let .category(value):
                            component.inputInteraction.updateSearchQuery(value.identifiers)
                        }
                    })
                    self.visibleSearchHeader = visibleSearchHeader
                    self.searchHeaderContainer.addSubview(visibleSearchHeader)
                    self.mirrorSearchHeaderContainer.addSubview(visibleSearchHeader.tintContainerView)
                }
                
                let searchHeaderFrame = CGRect(origin: CGPoint(x: itemLayout.searchInsets.left, y: itemLayout.searchInsets.top), size: CGSize(width: itemLayout.width - itemLayout.searchInsets.left - itemLayout.searchInsets.right, height: itemLayout.searchHeight))
                visibleSearchHeader.update(context: component.context, theme: keyboardChildEnvironment.theme, forceNeedsVibrancy: false, strings: keyboardChildEnvironment.strings, text: displaySearchWithPlaceholder, useOpaqueTheme: false, isActive: false, size: searchHeaderFrame.size, canFocus: false, searchCategories: component.searchCategories, searchState: component.searchState, transition: transition)
                transition.setFrame(view: visibleSearchHeader, frame: searchHeaderFrame, completion: { [weak self] completed in
                    let _ = self
                    let _ = completed
                    /*guard let strongSelf = self, completed, let visibleSearchHeader = strongSelf.visibleSearchHeader else {
                        return
                    }
                    
                    if visibleSearchHeader.superview != strongSelf.scrollView {
                        strongSelf.scrollView.addSubview(visibleSearchHeader)
                        strongSelf.mirrorSearchHeaderContainer.addSubview(visibleSearchHeader.tintContainerView)
                    }*/
                })
            } else {
                if let visibleSearchHeader = self.visibleSearchHeader {
                    self.visibleSearchHeader = nil
                    visibleSearchHeader.removeFromSuperview()
                    visibleSearchHeader.tintContainerView.removeFromSuperview()
                }
            }
            
            self.updateVisibleItems(pass: self.restingPass, visibleRect: self.scrollView.bounds, drivesSharedState: true, attemptSynchronousLoads: true, transition: transition, fromScrolling: false)
            
            var clippingInset: CGFloat = 0.0
            if case .emojiSearch = component.subject {
                clippingInset = itemLayout.searchInsets.top + itemLayout.searchHeight - 1.0
            }
            let clippingFrame = CGRect(origin: CGPoint(x: 0.0, y: clippingInset), size: CGSize(width: availableSize.width, height: availableSize.height - clippingInset))
            transition.setPosition(view: self.scrollClippingView, position: clippingFrame.center)
            transition.setBounds(view: self.scrollClippingView, bounds: clippingFrame)
            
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

/// One placement of the GIF grid: an `ItemLayout` and the item layers and placeholder views placed for it.
///
/// `GifPagerContentComponent.View.updateVisibleItems(pass:…)` places items into a pass's containers. The resting grid
/// is one pass (`View.restingPass`). Without pinch zoom its containers are the view's own: the scroll view's layer
/// (content coordinates) and the placeholders container. With pinch zoom every pass has a container view of its own
/// inside the scroll view (`containerView`, its placeholders container first inside it, its item layers above), so a
/// zoom can scale and fade it as a whole; a second pass for the neighbouring level lives beside the resting one.
///
/// Shared state (search header, shimmer, empty state, load-more, scroll callbacks) is not here: only the resting pass
/// drives it.
final class GifPagerGridPass: MediaPanelZoomPass {
    /// Item layers; content coordinates.
    let containerLayer: CALayer
    /// The view whose layer is `containerLayer`, for a pass with a container of its own (pinch zoom); nil when the
    /// container is the scroll view itself.
    let containerView: UIView?
    /// Item placeholders.
    let placeholdersContainerView: UIView
    /// During a pinch zoom: content (in this pass's coordinates) placed besides its viewport, what the pass shows
    /// while scaled down (the zoom controller's bind). Nil at rest.
    var zoomBoundRect: CGRect?
    
    fileprivate var itemLayout: GifPagerContentComponent.View.ItemLayout
    fileprivate var visibleItemLayers: [GifPagerContentComponent.View.ItemKey: GifPagerContentComponent.View.ItemLayer] = [:]
    fileprivate var visibleItemPlaceholderViews: [GifPagerContentComponent.View.ItemKey: GifPagerContentComponent.View.ItemPlaceholderView] = [:]
    
    /// The GIF grid has no tint tree: the tint twin is the container itself.
    var tintContainerLayer: CALayer {
        return self.containerLayer
    }
    
    /// No pixel-size rule: a GIF layer decodes at the file's size, and two layers of one file share one decode
    /// (`BatchVideoRenderingContext`).
    var itemPixelSize: CGFloat? {
        get {
            return nil
        }
        set {
        }
    }
    
    fileprivate init(containerLayer: CALayer, containerView: UIView?, placeholdersContainerView: UIView, itemLayout: GifPagerContentComponent.View.ItemLayout) {
        self.containerLayer = containerLayer
        self.containerView = containerView
        self.placeholdersContainerView = placeholdersContainerView
        self.itemLayout = itemLayout
    }
    
    /// A pass with a container of its own (pinch zoom), at rest in its parent's content coordinates, with an empty
    /// layout until one is set.
    convenience init(containerView: UIView, placeholdersContainerView: UIView) {
        if placeholdersContainerView.superview !== containerView {
            containerView.insertSubview(placeholdersContainerView, at: 0)
        }
        self.init(containerLayer: containerView.layer, containerView: containerView, placeholdersContainerView: placeholdersContainerView, itemLayout: GifPagerContentComponent.View.ItemLayout(width: 0.0, containerInsets: UIEdgeInsets(), itemCount: 0, columns: nil))
    }
    
    /// Removes every layer and view this pass placed, at once. The containers stay.
    func removeAll() {
        for (_, itemLayer) in self.visibleItemLayers {
            itemLayer.setIsInHierarchy(false)
            itemLayer.removeFromSuperlayer()
        }
        self.visibleItemLayers.removeAll()
        
        for (_, view) in self.visibleItemPlaceholderViews {
            view.removeFromSuperview()
        }
        self.visibleItemPlaceholderViews.removeAll()
    }
}

/// The GIF grid as `GifPagerZoomController` drives it. With zoom on, the resting pass has a container view of its own
/// at the bottom of the scroll view, and a zoom's second pass gets one beside it (the denser below), so both scroll and
/// clip as the grid does; when a pass lands, its container becomes the resting one (`adopt`), with no layer moved. The
/// search header is outside the scroll view and does not zoom. The anchor key is the item's index.
extension GifPagerContentComponent.View: GifPagerZoomHost {
    fileprivate static func isSearch(subject: GifPagerContentComponent.Subject) -> Bool {
        if case .emojiSearch = subject {
            return true
        }
        return false
    }
    
    fileprivate func updateZoomController(isEnabled: Bool) {
        // The pinch needs a second touch delivered to this view; without zoom the view stays single-touch.
        if self.isMultipleTouchEnabled != isEnabled {
            self.isMultipleTouchEnabled = isEnabled
        }
        if isEnabled {
            if self.zoomController != nil {
                return
            }
            self.installZoomContainersIfNeeded()
            let zoomController = GifPagerZoomController(host: self, kind: .gifs)
            self.zoomController = zoomController
            self.addGestureRecognizer(zoomController.recognizer)
        } else if let zoomController = self.zoomController {
            zoomController.finish()
            self.removeGestureRecognizer(zoomController.recognizer)
            self.zoomController = nil
        }
    }
    
    /// Gives the resting pass a container view of its own inside the scroll view, once: a zoom scales and fades it as
    /// a whole, and a landed pass's container takes its place (`adopt`).
    private func installZoomContainersIfNeeded() {
        if self.hasZoomContainers {
            return
        }
        self.hasZoomContainers = true
        let previous = self.restingPass
        previous.removeAll()
        let pass = self.makeZoomContainerPass()
        pass.itemLayout = previous.itemLayout
        if let containerView = pass.containerView {
            self.scrollView.insertSubview(containerView, at: 0)
        }
        self.placeholdersContainerView.removeFromSuperview()
        self.restingPass = pass
    }
    
    private func makeZoomContainerPass() -> GifPagerGridPass {
        let containerView = UIView()
        // Taps and presses are the grid view's recognizers' (they hit-test the resting pass's item frames).
        containerView.isUserInteractionEnabled = false
        return GifPagerGridPass(containerView: containerView, placeholdersContainerView: UIView())
    }
    
    private func itemFrame(at index: Int, in pass: GifPagerGridPass) -> CGRect {
        return pass.itemLayout.frame(at: index).offsetBy(dx: 0.0, dy: self.searchInset(itemLayout: pass.itemLayout))
    }
    
    var restingContentOffset: CGFloat {
        return self.scrollView.bounds.minY
    }
    
    var zoomViewport: CGRect {
        return CGRect(origin: CGPoint(), size: self.scrollView.bounds.size)
    }
    
    var ladder: MediaPanelZoomLadder {
        return self.zoomLadderValue
    }
    
    var itemCount: Int {
        return self.component?.items.count ?? 0
    }
    
    var isSearch: Bool {
        guard let component = self.component else {
            return false
        }
        return GifPagerContentComponent.View.isSearch(subject: component.subject)
    }
    
    var isContentAnimating: Bool {
        return false
    }
    
    var isVoiceOverRunning: Bool {
        return UIAccessibility.isVoiceOverRunning
    }
    
    /// GIF cells are opaque and hide the grid beneath: the standard dense-under-sparse crossfade.
    var zoomFade: GridZoomFade {
        return .standard
    }
    
    func zoomLocation(of recognizer: UIGestureRecognizer) -> CGPoint {
        let location = recognizer.location(in: self.scrollView)
        return CGPoint(x: location.x, y: location.y - self.scrollView.bounds.minY)
    }
    
    func haltScrollMotion() {
        self.zoomInterruptedScrolling = self.scrollView.isDragging || self.scrollView.isDecelerating
        let layer = self.scrollView.layer
        if let keys = layer.animationKeys(), !keys.isEmpty, let presentation = layer.presentation() {
            let presentedOffset = presentation.bounds.minY
            layer.removeAllAnimations()
            if presentedOffset.isFinite {
                self.scrollView.bounds = CGRect(origin: CGPoint(x: 0.0, y: presentedOffset), size: self.scrollView.bounds.size)
            }
        }
        // Stops a fling where it is.
        self.scrollView.setContentOffset(self.scrollView.contentOffset, animated: false)
    }
    
    func columns(of pass: GifPagerGridPass) -> Int {
        return pass.itemLayout.itemsPerRow
    }
    
    func contentHeight(of pass: GifPagerGridPass) -> CGFloat {
        return pass.itemLayout.contentSize.height
    }
    
    func playbackItemSize(of pass: GifPagerGridPass) -> CGFloat {
        return 0.0
    }
    
    func makePass(columns: Int, itemPixelSize: CGFloat) -> GifPagerGridPass {
        if let previous = self.zoomPass {
            self.discard(previous)
        }
        let pass = self.makeZoomContainerPass()
        if let itemLayout = self.zoomItemLayoutFactory?(columns) {
            pass.itemLayout = itemLayout
        }
        if let containerView = pass.containerView, let restingContainerView = self.restingPass.containerView {
            // The denser grid under the sparser one (`GridZoomTransition`'s crossfade).
            if columns > self.restingPass.itemLayout.itemsPerRow {
                self.scrollView.insertSubview(containerView, belowSubview: restingContainerView)
            } else {
                self.scrollView.insertSubview(containerView, aboveSubview: restingContainerView)
            }
        }
        self.zoomPass = pass
        return pass
    }
    
    func layoutPass(_ pass: GifPagerGridPass, contentOffset: CGFloat, boundRect: CGRect?) {
        #if DEBUG
        let debugStartTime = CACurrentMediaTime()
        let debugPreviousKeys = Set(pass.visibleItemLayers.keys)
        #endif
        pass.zoomBoundRect = boundRect
        // A zoom's layouts never read a thumbnail on the main thread (`synchronousLoad`): new cells load as on a scroll.
        if pass === self.restingPass {
            self.updateVisibleItems(pass: pass, visibleRect: self.scrollView.bounds, drivesSharedState: true, attemptSynchronousLoads: false, transition: .immediate, fromScrolling: false)
        } else {
            let visibleRect = CGRect(x: 0.0, y: contentOffset, width: self.scrollView.bounds.width, height: self.scrollView.bounds.height)
            self.updateVisibleItems(pass: pass, visibleRect: visibleRect, drivesSharedState: false, attemptSynchronousLoads: false, transition: .immediate, fromScrolling: false)
        }
        self.updateShimmerIfNeeded()
        #if DEBUG
        MediaPanelZoomDebugTiming.log(grid: "gifs", what: pass === self.restingPass ? "layout resting" : "layout incoming", startTime: debugStartTime, createdLayers: pass.visibleItemLayers.keys.filter { !debugPreviousKeys.contains($0) }.count, totalLayers: pass.visibleItemLayers.count)
        #endif
    }
    
    func anchor(at point: CGPoint, in pass: GifPagerGridPass) -> GridZoomAnchor? {
        guard let component = self.component else {
            return nil
        }
        let offset = pass === self.restingPass ? self.scrollView.bounds.minY : 0.0
        let contentPoint = CGPoint(x: point.x, y: point.y + offset)
        let viewport = CGRect(x: 0.0, y: offset, width: self.scrollView.bounds.width, height: self.scrollView.bounds.height)
        guard let range = pass.itemLayout.visibleItems(for: viewport) else {
            return nil
        }
        // The item under the fingers, else the nearest visible one.
        var best: (index: Int, frame: CGRect, distance: CGFloat)?
        for index in range where index < component.items.count {
            let frame = self.itemFrame(at: index, in: pass)
            let dx = max(0.0, max(frame.minX - contentPoint.x, contentPoint.x - frame.maxX))
            let dy = max(0.0, max(frame.minY - contentPoint.y, contentPoint.y - frame.maxY))
            let distance = dx * dx + dy * dy
            if best == nil || distance < best!.distance {
                best = (index, frame, distance)
                if distance == 0.0 {
                    break
                }
            }
        }
        guard let best else {
            return nil
        }
        return GridZoomAnchor(key: AnyHashable(best.index), pointInView: point, relativePosition: GridZoomMath.relativePosition(of: contentPoint, in: best.frame))
    }
    
    func frame(of key: AnyHashable, in pass: GifPagerGridPass) -> CGRect? {
        guard let component = self.component, let index = key.base as? Int, index >= 0, index < component.items.count, pass.itemLayout.itemSize > 0.0 else {
            return nil
        }
        return self.itemFrame(at: index, in: pass)
    }
    
    func adopt(_ pass: GifPagerGridPass, contentOffset: CGFloat) {
        // The outgoing pass is torn down only after the landed one is laid out (below), so the landed pass's new cells
        // can join its live decodes; all of it runs in the controller's transaction with actions disabled.
        var outgoing: GifPagerGridPass?
        if pass !== self.restingPass {
            outgoing = self.restingPass
            // The placeholder callbacks hold their pass weakly: the landed pass object itself becomes the resting one.
            self.restingPass = pass
            if self.zoomPass === pass {
                self.zoomPass = nil
            }
        }
        self.adoptOutgoingPass = outgoing
        defer {
            self.adoptOutgoingPass = nil
            if let outgoing {
                outgoing.removeAll()
                outgoing.containerView?.removeFromSuperview()
                self.updateShimmerIfNeeded()
            }
        }
        pass.zoomBoundRect = nil
        if self.scrollView.contentSize != pass.itemLayout.contentSize {
            self.scrollView.contentSize = pass.itemLayout.contentSize
        }
        let wasIgnoringScrolling = self.ignoreScrolling
        self.ignoreScrolling = true
        self.scrollView.bounds = CGRect(origin: CGPoint(x: 0.0, y: contentOffset), size: self.scrollView.bounds.size)
        self.ignoreScrolling = wasIgnoringScrolling
        // The offset jump is the zoom's, not a scroll: the pager takes the new offset as a reset (no delta), so the
        // next scroll does not read the jump as one and hide the top and bottom panels.
        self.updateScrollingOffset(isReset: true, transition: .immediate)
        #if DEBUG
        let debugStartTime = CACurrentMediaTime()
        let debugPreviousKeys = Set(pass.visibleItemLayers.keys)
        #endif
        self.updateVisibleItems(pass: pass, visibleRect: self.scrollView.bounds, drivesSharedState: true, attemptSynchronousLoads: false, transition: .immediate, fromScrolling: false)
        #if DEBUG
        MediaPanelZoomDebugTiming.log(grid: "gifs", what: "adopt", startTime: debugStartTime, createdLayers: pass.visibleItemLayers.keys.filter { !debugPreviousKeys.contains($0) }.count, totalLayers: pass.visibleItemLayers.count)
        #endif
        self.updateShimmerIfNeeded()
        // The bounds moved under `ignoreScrolling`, so `scrollViewDidScroll` did not run its load-more check: a landing
        // near the end (or on content that no longer scrolls) would otherwise not ask for the next page.
        self.requestLoadMoreIfNeeded()
    }
    
    func discard(_ pass: GifPagerGridPass) {
        guard pass !== self.restingPass else {
            return
        }
        pass.removeAll()
        pass.containerView?.removeFromSuperview()
        if self.zoomPass === pass {
            self.zoomPass = nil
        }
        self.updateShimmerIfNeeded()
    }
    
    func setInteractionSuspended(_ suspended: Bool) {
        if self.isZoomInteractionSuspended == suspended {
            return
        }
        self.isZoomInteractionSuspended = suspended
        if suspended {
            // A second finger means a pinch: the press and its context menu end, taps and scrolling stop, the pager
            // does not page.
            self.contextGesture?.cancel()
            self.contextGesture?.isEnabled = false
            self.tapRecognizer?.isEnabled = false
            self.scrollView.isScrollEnabled = false
            var recognizers: [UIGestureRecognizer] = []
            var view = self.superview
            while let current = view {
                for recognizer in current.gestureRecognizers ?? [] where recognizer is PagerPanGestureRecognizer && recognizer.isEnabled {
                    recognizer.isEnabled = false
                    recognizers.append(recognizer)
                }
                view = current.superview
            }
            self.zoomSuspendedPagerRecognizers = recognizers
        } else {
            self.contextGesture?.isEnabled = self.isGestureEnabled
            self.tapRecognizer?.isEnabled = true
            self.scrollView.isScrollEnabled = true
            for recognizer in self.zoomSuspendedPagerRecognizers {
                recognizer.isEnabled = true
            }
            self.zoomSuspendedPagerRecognizers = []
            if self.zoomInterruptedScrolling {
                // What the end of the drag or deceleration the pinch took over would have done (both were skipped
                // while suspended): the offset snaps to the insets, and the pager hears the scroll end.
                self.snapScrollingOffsetToInsets()
            } else {
                // A landed or restored offset stays where the zoom put it (the anchor under the fingers); only an
                // offset outside the content (a pinch begun during a bounce) springs back.
                let maxOffset = max(0.0, self.scrollView.contentSize.height - self.scrollView.bounds.height)
                let offset = self.scrollView.bounds.minY
                let clamped = min(max(0.0, offset), maxOffset)
                if let target = MediaPanelZoomHeaderSnap.restingOffset(offset: clamped, headerBandEnd: self.zoomHeaderBandEnd, maxOffset: maxOffset) {
                    // Not inside the search header's band, which would leave it half visible: to the nearer end.
                    self.setZoomRestingOffset(target)
                } else if abs(clamped - offset) > 0.5 {
                    let transition = ComponentTransition(animation: .curve(duration: 0.4, curve: .spring))
                    transition.setBounds(view: self.scrollView, bounds: CGRect(origin: CGPoint(x: 0.0, y: clamped), size: self.scrollView.bounds.size))
                }
            }
            self.zoomInterruptedScrolling = false
        }
    }
}
