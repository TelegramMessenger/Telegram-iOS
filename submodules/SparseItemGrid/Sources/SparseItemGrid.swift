import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import TelegramPresentationData
import ComponentFlow
import MultilineTextComponent
import CoreList

public protocol SparseItemGridLayer: CALayer {
    func update(size: CGSize, insets: UIEdgeInsets, displayItem: SparseItemGridDisplayItem, binding: SparseItemGridBinding, item: SparseItemGrid.Item?)
    func needsShimmer() -> Bool
    
    func getContents() -> Any?
    func setContents(_ contents: Any?)
}

public protocol SparseItemGridView: UIView {
    func update(size: CGSize, insets: UIEdgeInsets)
    func needsShimmer() -> Bool
}

public protocol SparseItemGridDisplayItem: AnyObject {
    var layer: SparseItemGridLayer? { get }
    var view: SparseItemGridView? { get }
    var blurLayer: SimpleLayer? { get }
}

public protocol SparseItemGridShimmerLayer: CALayer {
    func update(size: CGSize)
}

public protocol SparseItemGridBinding: AnyObject {
    func createLayer(item: SparseItemGrid.Item) -> SparseItemGridLayer?
    func createView() -> SparseItemGridView?
    func createShimmerLayer() -> SparseItemGridShimmerLayer?
    func bindLayers(items: [SparseItemGrid.Item], layers: [SparseItemGridDisplayItem], size: CGSize, insets: UIEdgeInsets, synchronous: SparseItemGrid.Synchronous)
    func unbindLayer(layer: SparseItemGridLayer)
    func scrollerTextForTag(tag: Int32) -> String?
    func loadHole(anchor: SparseItemGrid.HoleAnchor, at location: SparseItemGrid.HoleLocation) -> Signal<Never, NoError>
    func reorderIfPossible(item: SparseItemGrid.Item, toIndex: Int)
    func onTap(item: SparseItemGrid.Item, itemLayer: CALayer, point: CGPoint)
    func onTagTap()
    func didScroll()
    func coveringInsetOffsetUpdated(transition: ContainedViewLayoutTransition)
    func scrollingOffsetUpdated(transition: ContainedViewLayoutTransition)
    func onBeginFastScrolling()
    func getShimmerColors() -> SparseItemGrid.ShimmerColors
    /// VoiceOver: how an item reads, or nil to leave it out of the tree. Asked only while an accessibility client is
    /// active.
    func accessibilityItem(item: SparseItemGrid.Item) -> SparseItemGrid.AccessibilityItem?
    /// VoiceOver: the item's long-press menu, opened without a gesture (`AccessibilityItem.contextActionName`).
    func accessibilityPerformContextAction(item: SparseItemGrid.Item, itemLayer: CALayer) -> Bool
}

public extension SparseItemGridBinding {
    func accessibilityItem(item: SparseItemGrid.Item) -> SparseItemGrid.AccessibilityItem? {
        return nil
    }
    
    func accessibilityPerformContextAction(item: SparseItemGrid.Item, itemLayer: CALayer) -> Bool {
        return false
    }
}

private final class SparseItemGridAccessibilityElement: UIAccessibilityElement {
    var activate: (() -> Bool)?
    var focused: (() -> Void)?
    var contextActionName: String?
    var contextAction: (() -> Bool)?
    /// The item's frame in the container's coordinates, read when asked: the element follows a focus scroll at once.
    var frameInContainer: (() -> CGRect?)?

    override var accessibilityFrameInContainerSpace: CGRect {
        get {
            return self.frameInContainer?() ?? super.accessibilityFrameInContainerSpace
        } set(value) {
            super.accessibilityFrameInContainerSpace = value
        }
    }

    override var accessibilityFrame: CGRect {
        get {
            guard let frame = self.frameInContainer?(), let container = self.accessibilityContainer as? UIView else {
                return super.accessibilityFrame
            }
            return UIAccessibility.convertToScreenCoordinates(frame, in: container)
        } set(value) {
            super.accessibilityFrame = value
        }
    }
    
    override func accessibilityActivate() -> Bool {
        return self.activate?() ?? false
    }
    
    override func accessibilityElementDidBecomeFocused() {
        super.accessibilityElementDidBecomeFocused()
        self.focused?()
    }
    
    func updateContextAction(name: String?) {
        if self.contextActionName == name {
            return
        }
        self.contextActionName = name
        if let name {
            self.accessibilityCustomActions = [UIAccessibilityCustomAction(name: name, actionHandler: { [weak self] _ in
                return self?.contextAction?() ?? false
            })]
        } else {
            self.accessibilityCustomActions = nil
        }
    }
}

private func binarySearch(_ inputArr: [SparseItemGrid.Item], searchItem: Int) -> (index: Int?, lowerBound: Int?, upperBound: Int?) {
    var lowerIndex = 0
    var upperIndex = inputArr.count - 1

    if lowerIndex > upperIndex {
        return (nil, nil, nil)
    }

    while true {
        let currentIndex = (lowerIndex + upperIndex) / 2
        let value = inputArr[currentIndex].index

        if value == searchItem {
            return (currentIndex, nil, nil)
        } else if lowerIndex > upperIndex {
            return (nil, upperIndex >= 0 ? upperIndex : nil, lowerIndex < inputArr.count ? lowerIndex : nil)
        } else {
            if (value > searchItem) {
                upperIndex = currentIndex - 1
            } else {
                lowerIndex = currentIndex + 1
            }
        }
    }
}

private func binarySearch(_ inputArr: [SparseItemGrid.HoleAnchor], searchItem: Int) -> (index: Int?, lowerBound: Int?, upperBound: Int?) {
    var lowerIndex = 0
    var upperIndex = inputArr.count - 1

    if lowerIndex > upperIndex {
        return (nil, nil, nil)
    }

    while true {
        let currentIndex = (lowerIndex + upperIndex) / 2
        let value = inputArr[currentIndex].index

        if value == searchItem {
            return (currentIndex, nil, nil)
        } else if lowerIndex > upperIndex {
            return (nil, upperIndex >= 0 ? upperIndex : nil, lowerIndex < inputArr.count ? lowerIndex : nil)
        } else {
            if (value > searchItem) {
                upperIndex = currentIndex - 1
            } else {
                lowerIndex = currentIndex + 1
            }
        }
    }
}

private final class Shimmer {
    private var image: UIImage?
    private var colors: SparseItemGrid.ShimmerColors = SparseItemGrid.ShimmerColors(background: 0, foreground: 0)

    func update(colors: SparseItemGrid.ShimmerColors, layer: CALayer, containerSize: CGSize, frame: CGRect) {
        if self.colors != colors {
            self.colors = colors

            self.image = generateImage(CGSize(width: 1.0, height: 320.0), opaque: false, scale: 1.0, rotatedContext: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                context.setFillColor(UIColor(rgb: colors.background).cgColor)
                context.fill(CGRect(origin: CGPoint(), size: size))

                context.clip(to: CGRect(origin: CGPoint(), size: size))

                let transparentColor = UIColor(argb: colors.foreground).withAlphaComponent(0.0).cgColor
                let peakColor = UIColor(argb: colors.foreground).cgColor

                var locations: [CGFloat] = [0.0, 0.5, 1.0]
                let colors: [CGColor] = [transparentColor, peakColor, transparentColor]

                let colorSpace = CGColorSpaceCreateDeviceRGB()
                let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!

                context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
            })
        }

        if let image = self.image {
            layer.contents = image.cgImage

            let shiftedContentsRect = CGRect(origin: CGPoint(x: 0.0, y: frame.minY / containerSize.height), size: CGSize(width: 1.0, height: frame.height / containerSize.height))
            layer.contentsRect = shiftedContentsRect

            if layer.animation(forKey: "shimmer") == nil {
                let animation = CABasicAnimation(keyPath: "contentsRect.origin.y")
                animation.fromValue = 1.0 as NSNumber
                animation.toValue = -1.0 as NSNumber
                animation.isAdditive = true
                animation.repeatCount = .infinity
                animation.duration = 0.8
                animation.beginTime = layer.convertTime(1.0, from: nil)
                layer.add(animation, forKey: "shimmer")
            }
        }
    }

    final class Layer: CALayer, SparseItemGridShimmerLayer {
        override func action(forKey event: String) -> CAAction? {
            return nullAction
        }

        func update(size: CGSize) {
        }
    }
}

public final class SparseItemGrid: ASDisplayNode {
    /// VoiceOver description of one grid item (`SparseItemGridBinding.accessibilityItem`).
    public struct AccessibilityItem {
        public var label: String
        public var value: String?
        public var traits: UIAccessibilityTraits
        /// The name of the custom action that opens the item's long-press menu, or nil when it has none.
        public var contextActionName: String?
        
        public init(label: String, value: String? = nil, traits: UIAccessibilityTraits = .button, contextActionName: String? = nil) {
            self.label = label
            self.value = value
            self.traits = traits
            self.contextActionName = contextActionName
        }
    }
    
    public struct ShimmerColors: Equatable {
        public var background: UInt32
        public var foreground: UInt32

        public init(background: UInt32, foreground: UInt32) {
            self.background = background
            self.foreground = foreground
        }
    }

    public enum Synchronous {
        case semi
        case full
        case none
    }

    open class Item {
        open var id: AnyHashable {
            preconditionFailure()
        }

        open var index: Int {
            preconditionFailure()
        }

        open var tag: Int32 {
            preconditionFailure()
        }

        open var holeAnchor: HoleAnchor {
            preconditionFailure()
        }
        
        open var isReorderable: Bool {
            return false
        }

        public init() {
        }
    }

    public enum HoleLocation {
        case around
        case toLower
        case toUpper
    }

    open class HoleAnchor {
        open var id: AnyHashable {
            preconditionFailure()
        }

        open var index: Int {
            preconditionFailure()
        }

        open var tag: Int32 {
            preconditionFailure()
        }

        public init() {
        }
    }

    public final class Items {
        public let items: [Item]
        public let holeAnchors: [HoleAnchor]
        public let count: Int
        public let itemBinding: SparseItemGridBinding
        public let headerText: String?
        public let snapTopInset: Bool

        public init(items: [Item], holeAnchors: [HoleAnchor], count: Int, itemBinding: SparseItemGridBinding, headerText: String?, snapTopInset: Bool) {
            self.items = items
            self.holeAnchors = holeAnchors
            self.count = count
            self.itemBinding = itemBinding
            self.headerText = headerText
            self.snapTopInset = snapTopInset
        }

        func item(at index: Int) -> Item? {
            if let itemIndex = binarySearch(self.items, searchItem: index).index {
                return self.items[itemIndex]
            }
            return nil
        }

        func itemOrLower(at index: Int) -> Item? {
            let searchResult = binarySearch(self.items, searchItem: index)
            if let itemIndex = searchResult.index {
                return self.items[itemIndex]
            } else if let lowerBound = searchResult.lowerBound {
                return self.items[lowerBound]
            } else {
                return nil
            }
        }

        func tag(atIndexOrLower index: Int) -> Int32? {
            var item: Item?
            let itemsResult = binarySearch(self.items, searchItem: index)
            if let itemIndex = itemsResult.index {
                item = self.items[itemIndex]
            } else if let lowerBound = itemsResult.lowerBound {
                item = self.items[lowerBound]
            }

            var holeAnchor: HoleAnchor?
            let holeResult = binarySearch(self.holeAnchors, searchItem: index)
            if let itemIndex = holeResult.index {
                holeAnchor = self.holeAnchors[itemIndex]
            } else if let lowerBound = holeResult.lowerBound {
                holeAnchor = self.holeAnchors[lowerBound]
            }

            if let item = item, let holeAnchor = holeAnchor {
                if abs(index - item.index) < abs(index - holeAnchor.index) {
                    return item.tag
                } else {
                    return holeAnchor.tag
                }
            } else if let item = item {
                return item.tag
            } else if let holeAnchor = holeAnchor {
                return holeAnchor.tag
            } else {
                return nil
            }
        }

        func closestItem(at index: Int) -> Item? {
            let searchResult = binarySearch(self.items, searchItem: index)
            if let itemIndex = searchResult.index {
                return self.items[itemIndex]
            } else if let lowerBound = searchResult.lowerBound, let upperBound = searchResult.upperBound {
                let lowerBoundIndex = self.items[lowerBound].index
                let upperBoundIndex = self.items[upperBound].index
                if abs(index - lowerBoundIndex) < abs(index - upperBoundIndex) {
                    return self.items[lowerBound]
                } else {
                    return self.items[upperBound]
                }
            } else if let lowerBound = searchResult.lowerBound {
                return self.items[lowerBound]
            } else if let upperBound = searchResult.upperBound {
                return self.items[upperBound]
            } else {
                return nil
            }
        }

        func closestHole(to index: Int) -> HoleAnchor? {
            let searchResult = binarySearch(self.holeAnchors, searchItem: index)
            if let itemIndex = searchResult.index {
                return self.holeAnchors[itemIndex]
            } else if let lowerBound = searchResult.lowerBound, let upperBound = searchResult.upperBound {
                let lowerBoundIndex = self.holeAnchors[lowerBound].index
                let upperBoundIndex = self.holeAnchors[upperBound].index
                if abs(index - lowerBoundIndex) < abs(index - upperBoundIndex) {
                    return self.holeAnchors[lowerBound]
                } else {
                    return self.holeAnchors[upperBound]
                }
            } else if let lowerBound = searchResult.lowerBound {
                return self.holeAnchors[lowerBound]
            } else if let upperBound = searchResult.upperBound {
                return self.holeAnchors[upperBound]
            } else {
                return nil
            }
        }
    }

    public struct ZoomLevel: Equatable, Comparable {
        public var rawValue: Int

        public init(rawValue: Int) {
            self.rawValue = rawValue
        }

        public static func <(lhs: ZoomLevel, rhs: ZoomLevel) -> Bool {
            return lhs.rawValue < rhs.rawValue
        }
    }

    /// One grid's viewport. Its content scrolls on CoreList's engine (`engine.contentHost`, whose `bounds.origin.y` is the
    /// offset at rest): every position is read from `engine.offset`, never from the content host's bounds, which a
    /// render-server flight parks at its destination.
    private final class Viewport: ASDisplayNode {
        final class VisibleItem: SparseItemGridDisplayItem {
            let layer: SparseItemGridLayer?
            let view: SparseItemGridView?
            var shimmerLayer: SparseItemGridShimmerLayer?
            var blurLayer: SimpleLayer?

            init(layer: SparseItemGridLayer?, view: SparseItemGridView?) {
                self.layer = layer
                self.view = view
            }

            var displayLayer: CALayer {
                if let layer = self.layer {
                    return layer
                } else if let view = self.view {
                    return view.layer
                } else {
                    preconditionFailure()
                }
            }

            var frame: CGRect {
                get {
                    return self.displayLayer.frame
                } set(value) {
                    if let layer = self.layer {
                        layer.bounds = CGRect(origin: CGPoint(), size: value.size)
                        layer.position = value.center
                    } else if let view = self.view {
                        view.bounds = CGRect(origin: CGPoint(), size: value.size)
                        view.center = value.center
                    } else {
                        preconditionFailure()
                    }
                }
            }
            
            var position: CGPoint {
                get {
                    return self.displayLayer.position
                } set(value) {
                    if let layer = self.layer {
                        layer.position = value
                    } else if let view = self.view {
                        view.center = value
                    } else {
                        preconditionFailure()
                    }
                }
            }
            
            var bounds: CGRect {
                get {
                    return self.displayLayer.bounds
                } set(value) {
                    if let layer = self.layer {
                        layer.bounds = value
                    } else if let view = self.view {
                        view.bounds = value
                    } else {
                        preconditionFailure()
                    }
                }
            }
            
            var transform: CATransform3D {
                get {
                    return self.displayLayer.transform
                } set(value) {
                    if let layer = self.layer {
                        layer.transform = value
                    } else if let view = self.view {
                        view.layer.transform = value
                    } else {
                        preconditionFailure()
                    }
                }
            }

            var needsShimmer: Bool {
                if let layer = self.layer {
                    return layer.needsShimmer()
                } else if let view = self.view {
                    return view.needsShimmer()
                } else {
                    preconditionFailure()
                }
            }
        }

        final class Layout {
            let containerLayout: ContainerLayout
            let itemSize: CGSize
            let itemSpacing: CGFloat
            let lastItemSize: CGFloat
            let itemsPerRow: Int
            let centerItems: Bool

            init(containerLayout: ContainerLayout, zoomLevel: ZoomLevel, itemCount: Int) {
                self.containerLayout = containerLayout
                let width: CGFloat
                if containerLayout.useSideInsets {
                    width = containerLayout.size.width - containerLayout.insets.left - containerLayout.insets.right
                } else {
                    width = containerLayout.size.width
                }
                var centerItems = false
                if let fixedItemHeight = containerLayout.fixedItemHeight {
                    self.itemsPerRow = 1
                    self.itemSize = CGSize(width: width, height: fixedItemHeight)
                    self.lastItemSize = width
                    self.itemSpacing = 0.0
                    self.centerItems = false
                } else {
                    self.itemSpacing = 1.0

                    let itemsPerRow: CGFloat
                    if containerLayout.fixedItemAspect != nil && itemCount <= 2 && containerLayout.adjustForSmallCount {
                        itemsPerRow = 2.0
                        centerItems = itemCount == 1
                    } else {
                        itemsPerRow = CGFloat(zoomLevel.rawValue)
                    }
                    self.itemsPerRow = Int(itemsPerRow)
                    let itemSize = floorToScreenPixels((width - (self.itemSpacing * CGFloat(self.itemsPerRow - 1))) / itemsPerRow)
                    if let fixedItemAspect = containerLayout.fixedItemAspect {
                        self.itemSize = CGSize(width: itemSize, height: floor(itemSize / fixedItemAspect))
                    } else {
                        self.itemSize = CGSize(width: itemSize, height: itemSize)
                    }

                    if centerItems {
                        self.lastItemSize = self.itemSize.width
                    } else {
                        self.lastItemSize = width - (self.itemSize.width + self.itemSpacing) * CGFloat(self.itemsPerRow - 1)
                    }
                    self.centerItems = centerItems
                }
            }

            func frame(at index: Int) -> CGRect {
                let row = index / self.itemsPerRow
                let column = index % self.itemsPerRow
                
                var frame = CGRect(origin: CGPoint(x: (self.containerLayout.useSideInsets ? self.containerLayout.insets.left : 0.0) + CGFloat(column) * (self.itemSize.width + self.itemSpacing), y: self.containerLayout.insets.top + CGFloat(row) * (self.itemSize.height + self.itemSpacing)), size: CGSize(width: column == (self.itemsPerRow - 1) ? self.lastItemSize : itemSize.width, height: itemSize.height))
                if self.centerItems {
                    frame.origin.x = floor((self.containerLayout.size.width - frame.width) * 0.5)
                }
                return frame
            }

            func contentHeight(count: Int) -> CGFloat {
                return self.frame(at: count - 1).maxY
            }

            func visibleItemRange(for rect: CGRect, count: Int) -> (minIndex: Int, maxIndex: Int) {
                let offsetRect = rect.offsetBy(dx: 0.0, dy: -self.containerLayout.insets.top)
                var minVisibleRow = Int(floor((offsetRect.minY - self.itemSpacing) / (self.itemSize.height + self.itemSpacing)))
                minVisibleRow = max(0, minVisibleRow)
                let maxVisibleRow = Int(ceil((offsetRect.maxY - self.itemSpacing) / (self.itemSize.height + itemSpacing)))

                let minVisibleIndex = minVisibleRow * self.itemsPerRow
                let maxVisibleIndex = min(count - 1, (maxVisibleRow + 1) * self.itemsPerRow - 1)

                return (minVisibleIndex, maxVisibleIndex)
            }
        }

        private(set) var zoomLevel: ZoomLevel

        let engine: PhysicsScrollEngine
        var contentHost: UIView {
            return self.engine.contentHost
        }
        /// The content's height as the scroll range sees it: the items plus the bottom inset.
        private var contentSizeHeight: CGFloat = 0.0
        /// The host's `isScrollEnabled` (the lock comes on top of it).
        var hostScrollEnabled: Bool = true
        private(set) var isDragging: Bool = false
        /// The running flight's destination and begin time: the grid binds ahead of it.
        private(set) var flightTargetOffset: CGFloat?
        private(set) var flightBeginTime: CFTimeInterval?
        private let shimmer: Shimmer

        var theme: PresentationTheme

        var layout: Layout?
        var items: Items?
        var visibleItems: [AnyHashable: VisibleItem] = [:]
        var visiblePlaceholders: [SparseItemGridShimmerLayer] = []
        
        private var reorderingItem: (id: AnyHashable, initialPosition: CGPoint, position: CGPoint)?

        private var scrollingArea: SparseItemGridScrollingArea?
        private var currentScrollingTag: Int32?
        private let maybeLoadHoleAnchor: (HoleAnchor, HoleLocation) -> Void

        private var ignoreScrolling: Bool = false
        private var isFastScrolling: Bool = false
        
        private var isReordering: Bool = false

        private var previousScrollOffset: CGFloat = 0.0
        var coveringInsetOffset: CGFloat = 0.0
        
        var offset: CGFloat {
            return self.engine.offset
        }

        /// Where the content is on screen now (during a flight its live offset).
        private var presentedOffset: CGFloat {
            return self.engine.presentedOffset
        }

        var contentBottomOffset: CGFloat {
            let bottomInset = self.layout?.containerLayout.insets.bottom ?? 0.0
            return -self.engine.offset + self.contentSizeHeight - bottomInset
        }

        private var viewportHeight: CGFloat {
            return self.layout?.containerLayout.size.height ?? self.bounds.height
        }

        private var maxContentOffset: CGFloat {
            return max(0.0, self.contentSizeHeight - self.viewportHeight)
        }

        /// The viewport's rect in content coordinates.
        private var visibleContentBounds: CGRect {
            let size = self.layout?.containerLayout.size ?? self.bounds.size
            return CGRect(origin: CGPoint(x: 0.0, y: self.engine.offset), size: size)
        }

        /// A point of this node's view in content coordinates, where the content is on screen.
        private func contentPoint(_ point: CGPoint) -> CGPoint {
            return CGPoint(x: point.x, y: point.y + self.presentedOffset)
        }

        var scrollingTargetMaxContentOffset: CGFloat {
            return self.maxContentOffset
        }

        /// The viewport's own offset writes and halts are in progress: the flight's end they report is no motion's end.
        private var isSettingOffset = false
        /// A touch caught the running flight (`onFlightBraked`): the finger holds the content, and the drag that may
        /// follow snaps at its end.
        private var flightWasCaught = false

        let coveringOffsetUpdated: (Viewport, ContainedViewLayoutTransition) -> Void
        let offsetUpdated: (Viewport, ContainedViewLayoutTransition) -> Void

        init(theme: PresentationTheme, zoomLevel: ZoomLevel, engine: PhysicsScrollEngine, maybeLoadHoleAnchor: @escaping (HoleAnchor, HoleLocation) -> Void, coveringOffsetUpdated: @escaping (Viewport, ContainedViewLayoutTransition) -> Void, offsetUpdated: @escaping (Viewport, ContainedViewLayoutTransition) -> Void) {
            self.theme = theme
            self.zoomLevel = zoomLevel
            self.engine = engine
            self.maybeLoadHoleAnchor = maybeLoadHoleAnchor
            self.coveringOffsetUpdated = coveringOffsetUpdated
            self.offsetUpdated = offsetUpdated

            self.shimmer = Shimmer()

            super.init()

            self.anchorPoint = CGPoint()

            self.view.addSubview(engine.contentHost)

            engine.onScroll = { [weak self] _ in
                self?.engineDidScroll()
            }
            engine.onWillBeginDragging = { [weak self] in
                self?.engineWillBeginDragging()
            }
            engine.onDidEndDragging = { [weak self] in
                self?.engineDidEndDragging()
            }
            engine.onDidEndDecelerating = { [weak self] in
                self?.motionEnded()
            }
            engine.onFlightChanged = { [weak self] flight in
                self?.flightChanged(flight)
            }
            engine.onFlightBraked = { [weak self] _ in
                self?.flightWasCaught = true
            }
            engine.onChainMembershipChanged = { [weak self] in
                self?.updateScrollEnabled()
            }
            // A grid whose content fits does not drag, as a scroll view without `alwaysBounceVertical` did.
            engine.panShouldBegin = { [weak self] _ in
                guard let self else {
                    return true
                }
                return self.contentSizeHeight > self.viewportHeight + 0.5
            }
        }

        /// The column count, at once: the item at the top of the viewport keeps its place (no zoom transition).
        func setZoomLevel(_ zoomLevel: ZoomLevel, containerLayout: ContainerLayout, items: Items) {
            if self.zoomLevel == zoomLevel {
                return
            }
            var restoreScrollPosition: (y: CGFloat, index: Int)?
            if let anchorItem = self.anchorItem(at: CGPoint(x: 0.0, y: 10.0)), let anchorItemFrame = self.frameForItem(at: anchorItem.0.index) {
                restoreScrollPosition = (anchorItemFrame.minY, anchorItem.0.index)
            }
            self.zoomLevel = zoomLevel
            self.layout = Layout(containerLayout: containerLayout, zoomLevel: zoomLevel, itemCount: items.count)
            self.items = items
            self.updateVisibleItems(resetScrolling: true, synchronous: .semi, restoreScrollPosition: restoreScrollPosition, transition: .immediate)
        }

        /// The lock (`lockScrollingAtTop`, the profile's page below the pin) as the layout last applied it.
        private var appliedLock = false

        /// The lock turns the grid's scrolling off, except under a scroll chain (`ScrollFlightLink.sharesDrag`), which
        /// keeps the grid at its top while the page is below the pin by itself (MediaGrid's rule).
        private var lockBlocksScroll: Bool {
            return (self.layout?.containerLayout.lockScrollingAtTop ?? false) && !self.engine.isChainedTrailer
        }

        /// The grid's wish: the host's, off while an item is lifted for reordering (the grid's own gesture: under the chain
        /// the wish turning off ends the page's drag) and while the lock blocks it. Re-applied when the grid joins or leaves
        /// a chain (`onChainMembershipChanged`): the lock may have been set before the page linked it.
        func updateScrollEnabled() {
            // Written on a change only: every write of `false` halts the engine's motion, and this runs on every pass.
            let isEnabled = self.hostScrollEnabled && self.reorderingItem == nil && !self.lockBlocksScroll
            if self.engine.isScrollEnabled != isEnabled {
                self.engine.isScrollEnabled = isEnabled
            }
        }

        func scrollWithDelta(_ delta: CGFloat) {
            self.stopScrollToTop()
            self.setContentOffset(self.engine.offset + delta, notify: true)
        }

        /// A programmatic offset (no motion: it halts one), with the passes a scroll runs when `notify`.
        private func setContentOffset(_ offset: CGFloat, notify: Bool) {
            self.isSettingOffset = true
            self.engine.setOffset(offset)
            self.isSettingOffset = false
            if notify && !self.ignoreScrolling {
                self.engineDidScroll()
            }
        }

        func update(containerLayout: ContainerLayout, items: Items, restoreScrollPosition: (y: CGFloat, index: Int)?, synchronous: SparseItemGrid.Synchronous, transition: ComponentTransition) {
            if self.layout?.containerLayout != containerLayout || self.items !== items {
                self.layout = Layout(containerLayout: containerLayout, zoomLevel: self.zoomLevel, itemCount: items.count)
                self.items = items

                self.updateVisibleItems(resetScrolling: true, synchronous: synchronous, restoreScrollPosition: restoreScrollPosition, transition: transition)

                self.snapCoveringInsetOffset(animated: false)
            }
        }
        
        func setReordering(isReordering: Bool) {
            if self.isReordering != isReordering {
                self.isReordering = isReordering
                
                self.updateVisibleItems(resetScrolling: true, synchronous: .semi, restoreScrollPosition: nil, transition: .spring(duration: 0.4))
            }
        }
        
        func setReorderingItem(item: SparseItemGridDisplayItem?) {
            var mappedItem: (AnyHashable, VisibleItem)?
            if let item, let itemLayer = item.layer {
                for (id, visibleItem) in self.visibleItems {
                    if visibleItem.layer === itemLayer {
                        mappedItem = (id, visibleItem)
                        break
                    }
                }
            }
            
            if self.reorderingItem?.id != mappedItem?.0 {
                if let (id, visibleItem) = mappedItem, let itemLayer = visibleItem.layer {
                    self.contentHost.layer.addSublayer(itemLayer)
                    self.reorderingItem = (id, itemLayer.position, itemLayer.position)
                } else {
                    self.reorderingItem = nil
                }
                self.updateScrollEnabled()
                self.updateVisibleItems(resetScrolling: true, synchronous: .semi, restoreScrollPosition: nil, transition: .spring(duration: 0.4))
            }
        }
        
        func moveReorderingItem(distance: CGPoint) {
            if let (id, initialPosition, _) = self.reorderingItem {
                let targetPosition = CGPoint(x: initialPosition.x + distance.x, y: initialPosition.y + distance.y)
                self.reorderingItem = (id, initialPosition, targetPosition)
                self.updateVisibleItems(resetScrolling: true, synchronous: .semi, restoreScrollPosition: nil, transition: .immediate)
                
                if let items = self.items, let visibleReorderingItem = self.visibleItems[id] {
                    for (visibleId, visibleItem) in self.visibleItems {
                        if visibleItem === visibleReorderingItem {
                            continue
                        }
                        if visibleItem.frame.contains(targetPosition) {
                            if let item = items.items.first(where: { $0.id == id }), let targetItem = items.items.first(where: { $0.id == visibleId }) {
                                items.itemBinding.reorderIfPossible(item: item, toIndex: targetItem.index)
                            }
                            break
                        }
                    }
                }
            }
        }

        private func engineWillBeginDragging() {
            self.stopScrollToTop()
            self.isDragging = true
            self.items?.itemBinding.didScroll()
        }

        private func engineDidEndDragging() {
            self.isDragging = false
            if !self.engine.isMoving && !self.ignoreScrolling {
                // A drag that ends without moving on ends the motion.
                self.snapCoveringInsetOffset(animated: true)
            }
            self.updateScrollingArea()
        }

        private func flightChanged(_ flight: ScrollFlight?) {
            if let flight {
                self.flightTargetOffset = flight.timeline.finalState.first
                self.flightBeginTime = flight.timeline.beginTime
                // Bind the flight's destination now: the render server presents the content ahead of the main thread.
                self.updateVisibleItems(resetScrolling: false, synchronous: .none, restoreScrollPosition: nil, transition: .immediate)
            } else {
                // A flight that reached its end rests on its target; a halt (a catch, a write, the chain's or a host's
                // halt) stops it short, and reports this from inside the engine's halt, whose teardown goes on after it.
                let reachedItsEnd = self.flightTargetOffset.map { abs(self.engine.offset - $0) < 0.5 } ?? true
                self.flightTargetOffset = nil
                self.flightBeginTime = nil
                let wasCaught = self.flightWasCaught
                self.flightWasCaught = false
                if self.ignoreScrolling {
                    // Halted by the layout pass itself (the lock, a restored position): that pass binds.
                    return
                }
                if !reachedItsEnd || wasCaught || self.isSettingOffset || self.isFastScrolling {
                    // A halt, not the motion's end: nothing to snap (a scrub, a programmatic write, a finger or another
                    // engine holds the content; the motion that ends snaps).
                    self.updateVisibleItems(resetScrolling: false, synchronous: .none, restoreScrollPosition: nil, transition: .immediate)
                } else {
                    self.motionEnded()
                }
            }
        }

        /// A flight, a deceleration or a programmatic motion came to rest.
        private func motionEnded() {
            if !self.ignoreScrolling {
                self.snapCoveringInsetOffset(animated: true)
            }
            self.updateVisibleItems(resetScrolling: false, synchronous: .none, restoreScrollPosition: nil, transition: .immediate)
        }

        private func engineDidScroll() {
            if !self.ignoreScrolling {
                self.updateVisibleItems(resetScrolling: false, synchronous: .full, restoreScrollPosition: nil, transition: .immediate)

                if let layout = self.layout, let _ = self.items {
                    let offset = self.engine.offset
                    
                    self.offsetUpdated(self, .immediate)
                    
                    let delta = offset - self.previousScrollOffset
                    self.previousScrollOffset = offset

                    if self.isFastScrolling {
                        if offset <= layout.containerLayout.insets.top {
                            var coveringInsetOffset = self.coveringInsetOffset + delta
                            if coveringInsetOffset < 0.0 {
                                coveringInsetOffset = 0.0
                            }
                            if coveringInsetOffset > layout.containerLayout.insets.top {
                                coveringInsetOffset = layout.containerLayout.insets.top
                            }
                            if offset <= 0.0 {
                                coveringInsetOffset = 0.0
                            }
                            if coveringInsetOffset < self.coveringInsetOffset {
                                self.coveringInsetOffset = coveringInsetOffset
                                self.coveringOffsetUpdated(self, .immediate)
                            }
                        }
                    } else {
                        var coveringInsetOffset = self.coveringInsetOffset + delta
                        if coveringInsetOffset < 0.0 {
                            coveringInsetOffset = 0.0
                        }
                        if coveringInsetOffset > layout.containerLayout.insets.top {
                            coveringInsetOffset = layout.containerLayout.insets.top
                        }
                        if offset <= 0.0 {
                            coveringInsetOffset = 0.0
                        }
                        if coveringInsetOffset != self.coveringInsetOffset {
                            self.coveringInsetOffset = coveringInsetOffset
                            self.coveringOffsetUpdated(self, .immediate)
                        }
                    }
                }
            }
        }

        private func snapCoveringInsetOffset(animated: Bool) {
            if let layout = self.layout, let items = self.items, items.snapTopInset {
                let offset = self.engine.offset
                if offset < layout.containerLayout.insets.top {
                    // The top inset's short snap: UIKit's animated scroll, as a programmatic motion. Never while the grid
                    // cannot scroll, while the content moves or is dragged, and never on a chained grid: its drag, release
                    // and flight are the chain's (the page's rule decides where it rests, as for the Media tab), and a motion
                    // played on the grid would take the drag or halt the pair — the chain ends the grid's drag before it
                    // installs its flight, which would halt the snap, whose end would play it again.
                    let target: CGFloat = offset <= layout.containerLayout.insets.top / 2.0 ? 0.0 : layout.containerLayout.insets.top
                    let isHeld = !self.engine.isScrollEnabled || self.engine.isMoving || self.isDragging || self.engine.isChainedTrailer
                    if abs(target - offset) > 0.5 && !isHeld {
                        self.engine.play(.scroll(target: target))
                    }
                } else {
                    var coveringInsetOffset = self.coveringInsetOffset
                    if coveringInsetOffset > layout.containerLayout.insets.top / 2.0 {
                        coveringInsetOffset = layout.containerLayout.insets.top
                    } else {
                        coveringInsetOffset = 0.0
                    }
                    if offset <= 0.0 {
                        coveringInsetOffset = 0.0
                    }

                    if coveringInsetOffset != self.coveringInsetOffset {
                        self.coveringInsetOffset = coveringInsetOffset
                        self.coveringOffsetUpdated(self, animated ? .animated(duration: 0.2, curve: .easeInOut) : .immediate)
                    }
                }
            }
        }

        func visualItem(at point: CGPoint) -> SparseItemGridDisplayItem? {
            guard let items = self.items, !items.items.isEmpty else {
                return nil
            }

            let localPoint = self.contentPoint(point)

            for (_, visibleItem) in self.visibleItems {
                if visibleItem.frame.contains(localPoint) {
                    return visibleItem
                }
            }

            return nil
        }

        func visualItem(at index: Int) -> SparseItemGridDisplayItem? {
            guard let items = self.items, !items.items.isEmpty else {
                return nil
            }

            guard let item = items.item(at: index) else {
                return nil
            }
            for (id, visibleItem) in self.visibleItems {
                if id == item.id {
                    return visibleItem
                }
            }

            return nil
        }

        func item(at point: CGPoint) -> Item? {
            guard let items = self.items, !items.items.isEmpty else {
                return nil
            }

            let localPoint = self.contentPoint(point)

            for (id, visibleItem) in self.visibleItems {
                if visibleItem.frame.contains(localPoint) {
                    for item in items.items {
                        if item.id == id {
                            return item
                        }
                    }
                    return nil
                }
            }

            return nil
        }
        
        private var accessibilityItemElements: [AnyHashable: SparseItemGridAccessibilityElement] = [:]
        
        private var lastAccessibilityFocusedIndex: Int?

        /// The part of the viewport VoiceOver reads, in the viewport's coordinates: inside the insets the host covers (the
        /// profile's navigation bar and pane tabs above, a panel below), and on screen.
        private func accessibilityBand() -> CGRect? {
            guard let layout = self.layout, let window = self.view.window else {
                return nil
            }
            let size = layout.containerLayout.size
            let insets = layout.containerLayout.insets
            let uncovered = CGRect(x: 0.0, y: insets.top, width: size.width, height: size.height - insets.top - insets.bottom)
            let band = uncovered.intersection(self.view.convert(window.bounds, from: window))
            if band.isNull || band.isEmpty {
                return nil
            }
            return band
        }

        /// VoiceOver focused an item (MediaGrid's rule): its row comes fully into the band with part of the row after it,
        /// in the direction VoiceOver moves, showing at the edge, so the next swipe has an element on screen to move to.
        private func accessibilityItemDidBecomeFocused(index: Int) {
            guard let layout = self.layout, let band = self.accessibilityBand() else {
                return
            }
            let forward = self.lastAccessibilityFocusedIndex.flatMap({ index >= $0 }) ?? true
            self.lastAccessibilityFocusedIndex = index
            let frame = layout.frame(at: index).offsetBy(dx: 0.0, dy: -self.presentedOffset)
            let peek: CGFloat = 22.0
            let minY = band.minY + (forward ? 0.0 : peek)
            let maxY = band.maxY - (forward ? peek : 0.0)
            if frame.minY < minY {
                self.scrollWithDelta(frame.minY - (band.minY + peek))
            } else if frame.maxY > maxY {
                self.scrollWithDelta(frame.maxY - (band.maxY - peek))
            }
        }

        /// VoiceOver's three-finger swipe (ASDK forwards the view's `accessibilityScroll:`): a page of the band; focus moves
        /// to the first item now inside it.
        override func accessibilityScroll(_ direction: UIAccessibilityScrollDirection) -> Bool {
            guard let band = self.accessibilityBand(), self.engine.isScrollEnabled else {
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
            let previousOffset = self.engine.offset
            let target = max(0.0, min(self.maxContentOffset, previousOffset + distance))
            if abs(target - previousOffset) < 1.0 {
                return false
            }
            self.stopScrollToTop()
            self.setContentOffset(target, notify: true)
            let first = self.viewportAccessibilityElements().first(where: { element in
                guard let element = element as? SparseItemGridAccessibilityElement else {
                    return false
                }
                let frame = element.accessibilityFrameInContainerSpace
                return band.contains(CGPoint(x: frame.midX, y: frame.midY))
            })
            UIAccessibility.post(notification: .layoutChanged, argument: first)
            return true
        }

        /// VoiceOver: the grid's items, as elements of the viewport's view (ASDK asks the node). Listed: the items on
        /// screen plus the already-loaded row beyond each edge, as ListView's edge rows, so swiping reaches the next row;
        /// focusing one scrolls it in (`accessibilityItemDidBecomeFocused`) and tells the host where it is now
        /// (`accessibilityItemFocused`, for a host whose own scrolling must bring it on screen). Items are layers, so
        /// without this the grid is empty to VoiceOver. Built only when asked; elements are kept per item so focus
        /// survives the next query, and read their frames when asked.
        override var accessibilityElements: [Any]? {
            get {
                return self.viewportAccessibilityElements()
            } set(value) {
            }
        }
        
        private func viewportAccessibilityElements() -> [Any] {
            guard let items = self.items, let layout = self.layout, let window = self.view.window, items.count > 0 else {
                self.accessibilityItemElements.removeAll()
                return []
            }
            // The part of the scroll view on screen (the profile scrolls the grid's pane partly out of the window), in
            // content coordinates, widened by one row on each side.
            // The insets are the part the host covers (the profile's navigation bar and pane tabs above, a panel below).
            let uncovered = self.visibleContentBounds.inset(by: UIEdgeInsets(top: layout.containerLayout.insets.top, left: 0.0, bottom: layout.containerLayout.insets.bottom, right: 0.0))
            let onScreen = uncovered.intersection(self.view.convert(window.bounds, from: window).offsetBy(dx: 0.0, dy: self.presentedOffset))
            if onScreen.isNull || onScreen.isEmpty {
                self.accessibilityItemElements.removeAll()
                return []
            }
            let rowHeight = layout.itemSize.height + layout.itemSpacing
            let listed = onScreen.insetBy(dx: 0.0, dy: -rowHeight)
            var elements: [Any] = []
            var validIds = Set<AnyHashable>()
            // The index range of the listed rect, in index order; items are looked up by index (a binary search), so a
            // query costs the listed items only.
            var listedItems: [(index: Int, item: Item, visibleItem: VisibleItem)] = []
            let range = layout.visibleItemRange(for: listed, count: items.count)
            if range.maxIndex >= range.minIndex {
                for index in range.minIndex ... range.maxIndex {
                    guard let item = items.item(at: index), let visibleItem = self.visibleItems[item.id] else {
                        continue
                    }
                    let frame = visibleItem.frame
                    if frame.isEmpty || !frame.intersects(listed) {
                        continue
                    }
                    listedItems.append((index, item, visibleItem))
                }
            }
            for (_, item, visibleItem) in listedItems {
                if let view = visibleItem.view {
                    // A view-backed item (a list row) describes itself.
                    if !view.isHidden && view.alpha >= 0.01 {
                        elements.append(view)
                    }
                    continue
                }
                guard let description = items.itemBinding.accessibilityItem(item: item) else {
                    continue
                }
                let displayLayer = visibleItem.displayLayer
                validIds.insert(item.id)
                let element: SparseItemGridAccessibilityElement
                if let current = self.accessibilityItemElements[item.id] {
                    element = current
                } else {
                    element = SparseItemGridAccessibilityElement(accessibilityContainer: self.view)
                    self.accessibilityItemElements[item.id] = element
                }
                element.accessibilityLabel = description.label
                element.accessibilityValue = description.value
                element.accessibilityTraits = description.traits
                let index = item.index
                element.frameInContainer = { [weak self] in
                    guard let self, let layout = self.layout else {
                        return nil
                    }
                    return layout.frame(at: index).offsetBy(dx: 0.0, dy: -self.presentedOffset)
                }
                element.activate = { [weak items, weak displayLayer] in
                    guard let items, let displayLayer else {
                        return false
                    }
                    items.itemBinding.onTap(item: item, itemLayer: displayLayer, point: CGPoint(x: displayLayer.bounds.midX, y: displayLayer.bounds.midY))
                    return true
                }
                element.contextAction = { [weak items, weak displayLayer] in
                    guard let items, let displayLayer else {
                        return false
                    }
                    return items.itemBinding.accessibilityPerformContextAction(item: item, itemLayer: displayLayer)
                }
                element.focused = { [weak self] in
                    guard let self, let layout = self.layout else {
                        return
                    }
                    self.accessibilityItemDidBecomeFocused(index: index)
                    var grid: ASDisplayNode? = self.supernode
                    while let current = grid, !(current is SparseItemGrid) {
                        grid = current.supernode
                    }
                    if let grid = grid as? SparseItemGrid {
                        grid.accessibilityItemFocused?(self.view.convert(layout.frame(at: index).offsetBy(dx: 0.0, dy: -self.presentedOffset), to: grid.view))
                    }
                }
                element.updateContextAction(name: description.contextActionName)
                elements.append(element)
            }
            for id in Array(self.accessibilityItemElements.keys) where !validIds.contains(id) {
                self.accessibilityItemElements.removeValue(forKey: id)
            }
            return elements
        }
        
        func itemHitTest(at point: CGPoint) -> (Item, CALayer, CGPoint)? {
            guard let items = self.items, !items.items.isEmpty else {
                return nil
            }

            let localPoint = self.contentPoint(point)

            for (id, visibleItem) in self.visibleItems {
                if visibleItem.frame.contains(localPoint) {
                    for item in items.items {
                        if item.id == id {
                            return (item, visibleItem.displayLayer, self.contentHost.layer.convert(localPoint, to: visibleItem.displayLayer))
                        }
                    }
                    return nil
                }
            }

            return nil
        }

        func anchorItem(at point: CGPoint, orLower: Bool = false) -> (Item, Int)? {
            guard let items = self.items, !items.items.isEmpty, let layout = self.layout else {
                return nil
            }

            if layout.containerLayout.lockScrollingAtTop {
                if let item = items.item(at: 0) {
                    return (item, 0)
                }
            }

            let localPoint = self.contentPoint(point)

            var closestItem: (CGFloat, Int, AnyHashable)?
            for (id, visibleItem) in self.visibleItems {
                let itemCenter = visibleItem.frame.center
                if visibleItem.frame.minY >= localPoint.y || visibleItem.frame.maxY < localPoint.y {
                    continue
                }
                let columnIndex = Int(floor(visibleItem.frame.minX / layout.itemSize.width))
                let distanceX = itemCenter.x - localPoint.x
                if orLower {
                    if distanceX > 0.0 {
                        continue
                    }
                }
                let distanceY = itemCenter.y - localPoint.y
                let distance2 = distanceX * distanceX + distanceY * distanceY

                if let (currentDistance2, _, _) = closestItem {
                    if distance2 < currentDistance2 {
                        closestItem = (distance2, columnIndex, id)
                    }
                } else {
                    closestItem = (distance2, columnIndex, id)
                }
            }

            if closestItem == nil {
                for (id, visibleItem) in self.visibleItems {
                    let itemCenter = visibleItem.frame.center
                    let columnIndex = Int(floor(visibleItem.frame.minX / layout.itemSize.width))
                    let distanceX = itemCenter.x - localPoint.x
                    let distanceY = itemCenter.y - localPoint.y
                    let distance2 = distanceX * distanceX + distanceY * distanceY

                    if let (currentDistance2, _, _) = closestItem {
                        if distance2 < currentDistance2 {
                            closestItem = (distance2, columnIndex, id)
                        }
                    } else {
                        closestItem = (distance2, columnIndex, id)
                    }
                }
            }

            if let (_, columnIndex, id) = closestItem {
                for item in items.items {
                    if item.id == id {
                        return (item, columnIndex)
                    }
                }
                return nil
            } else {
                return nil
            }
        }

        func frameForItem(at index: Int) -> CGRect? {
            guard let layout = self.layout else {
                return nil
            }
            return layout.frame(at: index).offsetBy(dx: 0.0, dy: -self.presentedOffset)
        }

        func frameForItem(layer: SparseItemGridLayer) -> CGRect {
            return layer.frame.offsetBy(dx: 0.0, dy: -self.presentedOffset)
        }

        func scrollToItem(at index: Int, force: Bool) {
            guard let layout = self.layout, let _ = self.items else {
                return
            }
            if !force && layout.containerLayout.lockScrollingAtTop {
                return
            }
            let itemFrame = layout.frame(at: index)
            var contentOffset = floor(itemFrame.midY - self.viewportHeight / 2.0)
            if contentOffset > self.contentSizeHeight - self.viewportHeight {
                contentOffset = self.contentSizeHeight - self.viewportHeight
            }
            if contentOffset < 0.0 {
                contentOffset = 0.0
            }
            self.stopScrollToTop()
            self.setContentOffset(contentOffset, notify: true)
        }

        func ensureItemVisible(index: Int, anyAmount: Bool) {
            guard let layout = self.layout, let _ = self.items else {
                return
            }
            if layout.containerLayout.lockScrollingAtTop {
                return
            }

            let itemFrame = layout.frame(at: index)
            let visibleBounds = self.visibleContentBounds
            if anyAmount {
                if itemFrame.intersects(visibleBounds) {
                    return
                }
            } else {
                if visibleBounds.contains(itemFrame) {
                    return
                }
            }

            var contentOffset: CGFloat
            if itemFrame.midY >= visibleBounds.maxY {
                contentOffset = itemFrame.maxY - self.viewportHeight + layout.containerLayout.insets.bottom
            } else {
                contentOffset = itemFrame.minY - layout.containerLayout.insets.top
            }

            if contentOffset > self.contentSizeHeight - self.viewportHeight {
                contentOffset = self.contentSizeHeight - self.viewportHeight
            }
            if contentOffset < 0.0 {
                contentOffset = 0.0
            }
            self.stopScrollToTop()
            self.setContentOffset(contentOffset, notify: true)
        }

        static let scrollToTopMaxDistance: CGFloat = 2.0
        static let scrollToTopDuration: CFTimeInterval = 0.3

        var motionClock: () -> CFTimeInterval = {
            return CACurrentMediaTime()
        }
        private var scrollToTopAnimation: (from: CGFloat, start: CFTimeInterval)?
        private var scrollToTopLink: CADisplayLink?

        var isScrollingToTop: Bool {
            return self.scrollToTopAnimation != nil
        }

        /// The Media tab's scroll-to-top (`MediaGridView.scrollToTop(animated:)`, the user's decision): a jump to at most
        /// two screens from the top, then a cubic ease-out on the main thread, so every frame shows laid-out rows (a
        /// render-server scroll from deep in a long list would pass over rows the main thread never laid out).
        func scrollToTop() -> Bool {
            let offset = self.engine.offset
            if offset <= 0.0 {
                return false
            }
            self.stopScrollToTop()
            self.isSettingOffset = true
            self.engine.haltMotionInPlace()
            self.isSettingOffset = false
            // Off screen there is nothing to ease (MediaGrid's rule): the top at once.
            if offset <= 0.5 || !self.isNodeLoaded || self.view.window == nil {
                self.setContentOffset(0.0, notify: true)
                return true
            }
            var from = offset
            let limit = Viewport.scrollToTopMaxDistance * self.viewportHeight
            if from > limit {
                from = limit
                self.setContentOffset(from, notify: true)
            }
            self.scrollToTopAnimation = (from, self.motionClock())
            do {
                let link = CADisplayLink(target: SparseItemGridDisplayLinkTarget(self, step: { viewport in
                    viewport.stepScrollToTop()
                }), selector: #selector(SparseItemGridDisplayLinkTarget.tick))
                link.add(to: .main, forMode: .common)
                self.scrollToTopLink = link
            }
            return true
        }

        func stepScrollToTop() {
            guard let animation = self.scrollToTopAnimation else {
                self.stopScrollToTop()
                return
            }
            let t = min(1.0, max(0.0, (self.motionClock() - animation.start) / Viewport.scrollToTopDuration))
            let eased = 1.0 - pow(1.0 - CGFloat(t), 3.0)
            self.setContentOffset(animation.from * (1.0 - eased), notify: true)
            if t >= 1.0 {
                self.stopScrollToTop()
                self.motionEnded()
            }
        }

        func stopScrollToTop() {
            self.scrollToTopAnimation = nil
            self.scrollToTopLink?.invalidate()
            self.scrollToTopLink = nil
        }

        deinit {
            self.scrollToTopLink?.invalidate()
        }

        /// Off screen nothing moves: a flight (the chain's as well, which stops with it) and the scroll-to-top ease halt.
        override func didExitHierarchy() {
            super.didExitHierarchy()
            self.stopScrolling()
        }

        func stopScrolling() {
            self.stopScrollToTop()
            self.isSettingOffset = true
            self.engine.haltMotionInPlace()
            self.isSettingOffset = false
        }

        func updateShimmerColors() {
            self.updateVisibleItems(resetScrolling: false, synchronous: .none, restoreScrollPosition: nil, transition: .immediate)
        }

        private func updateVisibleItems(resetScrolling: Bool, synchronous: SparseItemGrid.Synchronous, restoreScrollPosition: (y: CGFloat, index: Int)?, transition: ComponentTransition) {
            guard let layout = self.layout, let items = self.items else {
                return
            }

            let contentHeight: CGFloat
            if items.items.isEmpty {
                contentHeight = 0.0
            } else {
                contentHeight = layout.contentHeight(count: items.count)
            }
            let shimmerColors = items.itemBinding.getShimmerColors()

            if resetScrolling {
                self.ignoreScrolling = true
                self.contentHost.frame = CGRect(origin: CGPoint(), size: layout.containerLayout.size)
                self.contentSizeHeight = contentHeight + layout.containerLayout.insets.bottom
                self.engine.setEdges(min: 0.0, max: self.maxContentOffset)
                self.ignoreScrolling = false
            }

            let isLocked = layout.containerLayout.lockScrollingAtTop
            let lockBegan = isLocked && !self.appliedLock
            self.appliedLock = isLocked
            self.updateScrollEnabled()
            if isLocked {
                // Unchained the lock keeps the grid at its top on every pass (its scrolling is off). Chained, the chain
                // keeps it there below the pin by itself, and the lock only returns a grid left scrolled at rest, as it
                // begins: the chain's motion may still read the frame before, and zeroing it would halt the pair.
                let isChained = self.engine.isChainedTrailer
                if self.engine.offset != 0.0 && (!isChained || (lockBegan && !self.engine.isMoving)) {
                    self.stopScrollToTop()
                    self.ignoreScrolling = true
                    self.engine.setOffset(0.0)
                    self.ignoreScrolling = false
                }
            } else {
                if let (y, index) = restoreScrollPosition {
                    let itemFrame = layout.frame(at: index)
                    var contentOffset = itemFrame.minY - y
                    if contentOffset > self.contentSizeHeight - self.viewportHeight {
                        contentOffset = self.contentSizeHeight - self.viewportHeight
                    }
                    if contentOffset < 0.0 {
                        contentOffset = 0.0
                    }

                    self.ignoreScrolling = true
                    self.engine.setOffset(contentOffset)
                    self.ignoreScrolling = false
                }
            }

            let visibleBounds = self.visibleContentBounds

            var validIds = Set<AnyHashable>()
            var usedPlaceholderCount = 0
            
            var bindItems: [Item] = []
            var bindLayers: [SparseItemGridDisplayItem] = []
            var updateLayers: [(SparseItemGridDisplayItem, Int)] = []
            
            let addBlur = layout.centerItems

            // While the content moves the grid binds a screen above and below and the flight's destination: a
            // render-server flight is presented ahead of the main thread, which a stall stops altogether.
            let isMoving = self.engine.isMoving || self.flightTargetOffset != nil
            // At rest a row above the viewport as well as the spare row below (`visibleItemRange`): VoiceOver lists the
            // bound row beyond each edge, so its swipe reaches the next row (a scroll view used to page itself in).
            let rowHeight = layout.itemSize.height + layout.itemSpacing
            let bindingBounds = isMoving ? visibleBounds.insetBy(dx: 0.0, dy: -visibleBounds.height) : CGRect(x: visibleBounds.minX, y: visibleBounds.minY - rowHeight, width: visibleBounds.width, height: visibleBounds.height + rowHeight)
            let visibleRange = layout.visibleItemRange(for: bindingBounds, count: items.count)
            var targetRange: (minIndex: Int, maxIndex: Int)?
            if let flightTargetOffset = self.flightTargetOffset, flightTargetOffset.isFinite {
                targetRange = layout.visibleItemRange(for: CGRect(origin: CGPoint(x: 0.0, y: flightTargetOffset), size: visibleBounds.size), count: items.count)
            }
            if visibleRange.maxIndex >= visibleRange.minIndex {
                let processItemAtIndex: (Int) -> Void = { index in
                    if let item = items.item(at: index) {
                        var itemFrame = layout.frame(at: index)
                        
                        let itemLayer: VisibleItem
                        var isNewlyAdded = false
                        if let current = self.visibleItems[item.id] {
                            itemLayer = current
                            updateLayers.append((itemLayer, index))
                        } else {
                            isNewlyAdded = true
                            itemLayer = VisibleItem(layer: items.itemBinding.createLayer(item: item), view: items.itemBinding.createView())
                            
                            itemLayer.layer?.masksToBounds = true
                            
                            self.visibleItems[item.id] = itemLayer
                            
                            bindItems.append(item)
                            bindLayers.append(itemLayer)
                            
                            if let layer = itemLayer.layer {
                                if let reorderingItem = self.reorderingItem, let visibleReorderingItem = self.visibleItems[reorderingItem.id] {
                                    self.contentHost.layer.insertSublayer(layer, below: visibleReorderingItem.layer)
                                } else {
                                    self.contentHost.layer.addSublayer(layer)
                                }
                            } else if let view = itemLayer.view {
                                self.contentHost.addSubview(view)
                            }
                        }
                        
                        if addBlur {
                            let blurLayer: SimpleLayer
                            if let current = itemLayer.blurLayer {
                                blurLayer = current
                            } else {
                                blurLayer = SimpleLayer()
                                blurLayer.masksToBounds = true
                                blurLayer.zPosition = -1.0
                                self.contentHost.layer.addSublayer(blurLayer)
                                itemLayer.blurLayer = blurLayer
                            }
                        } else if let blurLayer = itemLayer.blurLayer {
                            itemLayer.blurLayer = nil
                            blurLayer.removeFromSuperlayer()
                        }
                        
                        if itemLayer.needsShimmer {
                            let placeholderLayer: SparseItemGridShimmerLayer
                            if let current = itemLayer.shimmerLayer {
                                placeholderLayer = current
                            } else {
                                placeholderLayer = items.itemBinding.createShimmerLayer() ?? Shimmer.Layer()
                                self.contentHost.layer.insertSublayer(placeholderLayer, at: 0)
                                itemLayer.shimmerLayer = placeholderLayer
                            }
                            
                            placeholderLayer.frame = itemFrame
                            self.shimmer.update(colors: shimmerColors, layer: placeholderLayer, containerSize: layout.containerLayout.size, frame: itemFrame.offsetBy(dx: 0.0, dy: -visibleBounds.minY))
                            placeholderLayer.update(size: itemFrame.size)
                        } else if let placeholderLayer = itemLayer.shimmerLayer {
                            itemLayer.shimmerLayer = nil
                            placeholderLayer.removeFromSuperlayer()
                        }
                        
                        validIds.insert(item.id)
                        
                        var itemScale: CGFloat
                        let itemCornerRadius: CGFloat
                        if self.isReordering && item.isReorderable {
                            itemScale = (itemFrame.height - 6.0 * 2.0) / itemFrame.height
                            itemCornerRadius = 10.0
                        } else {
                            itemScale = 1.0
                            itemCornerRadius = 0.0
                        }
                        
                        let itemAlpha: CGFloat
                        if let reorderingItem = self.reorderingItem, item.id == reorderingItem.id {
                            itemAlpha = 0.8
                            itemScale = 0.9
                            itemFrame = itemFrame.size.centered(around: reorderingItem.position)
                        } else {
                            itemAlpha = 1.0
                        }
                        
                        if transition.animation.isImmediate || isNewlyAdded {
                            itemLayer.position = itemFrame.center
                            itemLayer.bounds = CGRect(origin: CGPoint(), size: itemFrame.size)
                            itemLayer.transform = CATransform3DMakeScale(itemScale, itemScale, 1.0)
                            itemLayer.layer?.cornerRadius = itemCornerRadius
                            itemLayer.layer?.opacity = Float(itemAlpha)
                            if let blurLayer = itemLayer.blurLayer {
                                blurLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: itemFrame.minY), size: CGSize(width: layout.containerLayout.size.width, height: itemFrame.height))
                            }
                        } else {
                            if let itemLayerValue = itemLayer.layer {
                                transition.setPosition(layer: itemLayerValue, position: itemFrame.center)
                                transition.setBounds(layer: itemLayerValue, bounds: CGRect(origin: CGPoint(), size: itemFrame.size))
                                transition.setTransform(layer: itemLayerValue, transform: CATransform3DMakeScale(itemScale, itemScale, 1.0))
                                transition.setCornerRadius(layer: itemLayerValue, cornerRadius: itemCornerRadius)
                                transition.setAlpha(layer: itemLayerValue, alpha: itemAlpha)
                                
                                if let blurLayer = itemLayer.blurLayer {
                                    blurLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: itemFrame.minY), size: CGSize(width: layout.containerLayout.size.width, height: itemFrame.height))
                                }
                            } else {
                                itemLayer.position = itemFrame.center
                                itemLayer.bounds = CGRect(origin: CGPoint(), size: itemFrame.size)
                                itemLayer.transform = CATransform3DMakeScale(itemScale, itemScale, 1.0)
                                itemLayer.layer?.cornerRadius = itemCornerRadius
                                itemLayer.layer?.opacity = Float(itemAlpha)
                                if let blurLayer = itemLayer.blurLayer {
                                    blurLayer.frame = CGRect(origin: CGPoint(x: 0.0, y: itemFrame.minY), size: CGSize(width: layout.containerLayout.size.width, height: itemFrame.height))
                                }
                            }
                        }
                    } else {
                        let placeholderLayer: SparseItemGridShimmerLayer
                        if self.visiblePlaceholders.count > usedPlaceholderCount {
                            placeholderLayer = self.visiblePlaceholders[usedPlaceholderCount]
                        } else {
                            placeholderLayer = items.itemBinding.createShimmerLayer() ?? Shimmer.Layer()
                            self.contentHost.layer.addSublayer(placeholderLayer)
                            self.visiblePlaceholders.append(placeholderLayer)
                        }
                        let itemFrame = layout.frame(at: index)
                        placeholderLayer.frame = itemFrame
                        self.shimmer.update(colors: shimmerColors, layer: placeholderLayer, containerSize: layout.containerLayout.size, frame: itemFrame.offsetBy(dx: 0.0, dy: -visibleBounds.minY))
                        placeholderLayer.update(size: itemFrame.size)
                        usedPlaceholderCount += 1
                    }
                }
                for index in visibleRange.minIndex ... visibleRange.maxIndex {
                    processItemAtIndex(index)
                }
                if let targetRange, targetRange.maxIndex >= targetRange.minIndex {
                    for index in targetRange.minIndex ... targetRange.maxIndex where index < visibleRange.minIndex || index > visibleRange.maxIndex {
                        processItemAtIndex(index)
                    }
                }
                if let reorderingItem = self.reorderingItem, let items = self.items {
                    var reorderingItemIndex: Int?
                    for item in items.items {
                        if item.id == reorderingItem.id {
                            reorderingItemIndex = item.index
                            break
                        }
                    }
                    
                    if let reorderingItemIndex, !(visibleRange.minIndex ... visibleRange.maxIndex).contains(reorderingItemIndex) {
                        processItemAtIndex(reorderingItemIndex)
                    }
                }
            }

            if !bindItems.isEmpty {
                items.itemBinding.bindLayers(items: bindItems, layers: bindLayers, size: layout.containerLayout.size, insets: layout.containerLayout.insets, synchronous: synchronous)
            }

            for (item, index) in updateLayers {
                let item = item as! VisibleItem
                let contentItem = items.item(at: index)
                if let layer = item.layer {
                    layer.update(size: layer.bounds.size, insets: layout.containerLayout.insets, displayItem: item, binding: items.itemBinding, item: contentItem)
                    
                    if self.isReordering, let contentItem, contentItem.isReorderable {
                        if layer.animation(forKey: "shaking_position") == nil {
                            layer.addReorderingShaking()
                        }
                    } else {
                        if layer.animation(forKey: "shaking_position") != nil {
                            layer.removeAnimation(forKey: "shaking_position")
                            layer.removeAnimation(forKey: "shaking_rotation")
                        }
                    }
                } else if let view = item.view {
                    view.update(size: view.layer.bounds.size, insets: layout.containerLayout.insets)
                }
            }

            var removeIds: [AnyHashable] = []
            for (id, _) in self.visibleItems {
                if !validIds.contains(id) {
                    removeIds.append(id)
                }
            }
            for id in removeIds {
                if let item = self.visibleItems.removeValue(forKey: id) {
                    if let blurLayer = item.blurLayer {
                        item.blurLayer = nil
                        blurLayer.removeFromSuperlayer()
                    }
                    if let layer = item.layer {
                        items.itemBinding.unbindLayer(layer: layer)
                        layer.removeFromSuperlayer()
                    } else if let view = item.view {
                        view.removeFromSuperview()
                    }
                    item.shimmerLayer?.removeFromSuperlayer()
                }
            }

            if self.visiblePlaceholders.count > usedPlaceholderCount {
                for i in usedPlaceholderCount ..< self.visiblePlaceholders.count {
                    self.visiblePlaceholders[i].removeFromSuperlayer()
                }
                self.visiblePlaceholders.removeSubrange(usedPlaceholderCount...)
            }

            self.updateScrollingArea()
            self.updateHoleToLoad()
        }

        func updateHoleToLoad() {
            guard let layout = self.layout, let items = self.items else {
                return
            }

            if !items.items.isEmpty {
                let visibleBounds = self.visibleContentBounds
                let visibleRange = layout.visibleItemRange(for: visibleBounds, count: items.count)
                // Empty when the viewport is wholly past the items (see `updateScrollingArea`).
                for index in stride(from: visibleRange.minIndex, through: visibleRange.maxIndex, by: 1) {
                    if items.item(at: index) == nil {
                        //let closestItem = items.closestItem(at: index)
                        let closestHole = items.closestHole(to: index)

                        var closestAnchor: HoleAnchor?
                        /*if let closestItem = closestItem, let closestHole = closestHole {
                            if abs(closestItem.index - index) < abs(closestHole.index - index) {
                                closestAnchor = closestItem.holeAnchor
                            } else {
                                closestAnchor = closestHole
                            }
                        } else if let closestItem = closestItem {
                            closestAnchor = closestItem.holeAnchor
                        } else if let closestHole = closestHole {*/
                            closestAnchor = closestHole
                        //}

                        if let closestAnchor = closestAnchor {
                            self.maybeLoadHoleAnchor(closestAnchor, .toLower)
                        }
                        break
                    }
                }
            }
        }

        func setScrollingArea(scrollingArea: SparseItemGridScrollingArea?, grid: SparseItemGrid) {
            if self.scrollingArea === scrollingArea {
                return
            }
            self.scrollingArea = scrollingArea

            if let scrollingArea = self.scrollingArea {
                // The scroller drives the engine through its target path, as MediaGrid's hosts do.
                scrollingArea.beginScrolling = {
                    return nil
                }
                scrollingArea.beginScrollingTarget = { [weak self, weak grid] in
                    guard let strongSelf = self, let grid else {
                        return nil
                    }
                    strongSelf.stopScrollToTop()
                    strongSelf.items?.itemBinding.onBeginFastScrolling()
                    return grid
                }
                scrollingArea.setContentOffset = { [weak self] offset in
                    guard let strongSelf = self else {
                        return
                    }
                    strongSelf.isFastScrolling = true
                    strongSelf.setContentOffset(offset.y, notify: true)
                    strongSelf.isFastScrolling = false
                }
                scrollingArea.finishedScrolling = { [weak self] in
                    self?.motionEnded()
                }
                self.updateScrollingArea()
            }
        }

        private var previousScrollingUpdate: (timestamp: Double, date: String?, tag: Int32?)?
        
        private func updateScrollingArea() {
            guard let layout = self.layout, let items = self.items, !items.items.isEmpty else {
                return
            }

            let contentHeight = layout.contentHeight(count: items.count)

            var tag: Int32?
            let visibleBounds = self.visibleContentBounds
            let visibleRange = layout.visibleItemRange(for: visibleBounds, count: items.count)
            // Empty when the viewport is wholly past the items (a bounce overshooting a short list's end on CoreList's
            // engine): a closed range of it traps.
            for index in stride(from: visibleRange.minIndex, through: visibleRange.maxIndex, by: 1) {
                if let tagValue = items.tag(atIndexOrLower: index) {
                    tag = tagValue
                    break
                }
            }

            if let scrollingArea = self.scrollingArea {
                let dateString = tag.flatMap { items.itemBinding.scrollerTextForTag(tag: $0) }
                if self.currentScrollingTag != tag {
                    self.currentScrollingTag = tag
                    if scrollingArea.isDragging {
                        scrollingArea.feedbackTap()
                    }
                }
                
                let currentTimestamp = CACurrentMediaTime()
                let update: (String?, Int32?) -> Void = { dateString, tag in
                    scrollingArea.update(
                        containerSize: layout.containerLayout.size,
                        containerInsets: layout.containerLayout.insets,
                        contentHeight: contentHeight,
                        contentOffset: self.engine.offset,
                        isScrolling: self.isDragging || self.engine.isMoving,
                        date: (dateString ?? "", tag ?? 0),
                        theme: self.theme,
                        transition: .immediate
                    )
                }
                if let (timestamp, previousDateString, previousTag) = self.previousScrollingUpdate {
                    let delta = currentTimestamp - timestamp
                    let delay = 0.1
                    if delta < delay {
                        update(previousDateString, previousTag)
                        Queue.mainQueue().after(max(0.0, min(delay, timestamp + delay - currentTimestamp)), {
                            if self.currentScrollingTag == tag {
                                self.previousScrollingUpdate = (CACurrentMediaTime(), dateString, tag)
                                update(dateString, tag)
                            }
                        })
                    } else {
                        self.previousScrollingUpdate = (currentTimestamp, dateString, tag)
                        update(dateString, tag)
                    }
                } else {
                    self.previousScrollingUpdate = (currentTimestamp, dateString, tag)
                    update(dateString, tag)
                }
            }
        }
    }

    private struct ContainerLayout: Equatable {
        var size: CGSize
        var insets: UIEdgeInsets
        var useSideInsets: Bool
        var scrollIndicatorInsets: UIEdgeInsets
        var lockScrollingAtTop: Bool
        var fixedItemHeight: CGFloat?
        var fixedItemAspect: CGFloat?
        var adjustForSmallCount: Bool
    }

    private var tapRecognizer: UITapGestureRecognizer?
    
    private var isReordering: Bool = false
    private var reorderRecognizer: ReorderGestureRecognizer?

    private var theme: PresentationTheme
    private var containerLayout: ContainerLayout?
    private var items: Items?

    private var currentViewport: Viewport?
    let scrollingArea: SparseItemGridScrollingArea
    
    private var headerText: ComponentView<Empty>?

    private var initialZoomLevel: ZoomLevel?

    private var isLoadingHole: Bool = false
    private let loadingHoleDisposable = MetaDisposable()

    public var coveringInsetOffset: CGFloat {
        return self.currentViewport?.coveringInsetOffset ?? 0.0
    }
    
    public var contentBottomOffset: CGFloat {
        return self.currentViewport?.contentBottomOffset ?? 0.0
    }
    
    public var scrollingOffset: CGFloat {
        return self.currentViewport?.offset ?? 0.0
    }

    /// VoiceOver focused an item: its frame in this node's view, for a host whose own scrolling must bring it on screen
    /// (a profile pane below the fold). The grid's scroll view scrolls by itself.
    public var accessibilityItemFocused: ((CGRect) -> Void)?
    
    /// The grid scrolls on CoreList's engine (`.keyframe`: a release plays as a render-server flight). A host may link it
    /// (`ScrollFlightLink`: the profile's page chains its tabs).
    public let scrollEngine: PhysicsScrollEngine

    /// The host's wish; the lock (`lockScrollingAtTop`) comes on top of it.
    public var isScrollEnabled: Bool = true {
        didSet {
            if let currentViewport = self.currentViewport {
                currentViewport.hostScrollEnabled = self.isScrollEnabled
                currentViewport.updateScrollEnabled()
            }
        }
    }
    
    public func scrollWithDelta(_ delta: CGFloat) {
        self.currentViewport?.scrollWithDelta(delta)
    }

    /// The viewport's node: VoiceOver's container (tests ask it as UIKit does, through ASDK's forwarding).
    var viewportNode: ASDisplayNode? {
        return self.currentViewport
    }

    /// The scroll-to-top ease's clock (tests set it).
    var motionClock: () -> CFTimeInterval = {
        return CACurrentMediaTime()
    }

    var isScrollingToTop: Bool {
        return self.currentViewport?.isScrollingToTop ?? false
    }

    /// One step of the scroll-to-top ease (a display-link tick).
    func _testStepScrollToTop() {
        self.currentViewport?.stepScrollToTop()
    }

    /// The running flight's destination and begin time (the grid binds ahead of it).
    var flightTargetOffset: CGFloat? {
        return self.currentViewport?.flightTargetOffset
    }

    var flightBeginTime: CFTimeInterval? {
        return self.currentViewport?.flightBeginTime
    }

    public init(theme: PresentationTheme, initialZoomLevel: ZoomLevel? = nil) {
        self.theme = theme
        self.initialZoomLevel = initialZoomLevel

        self.scrollEngine = PhysicsScrollEngine()
        self.scrollEngine.decelerationMode = .keyframe

        self.scrollingArea = SparseItemGridScrollingArea()

        super.init()

        self.clipsToBounds = true

        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapGesture(_:)))
        self.tapRecognizer = tapRecognizer
        self.view.addGestureRecognizer(tapRecognizer)

        
        let reorderRecognizer = ReorderGestureRecognizer(
            shouldBegin: { [weak self] point in
                guard let self, let item = self.item(at: point) else {
                    return (allowed: false, requiresLongPress: false, item: nil)
                }
                
                return (allowed: true, requiresLongPress: false, item: item)
            },
            willBegin: { point in
            },
            began: { [weak self] item in
                guard let self, let currentViewport = self.currentViewport else {
                    return
                }
                currentViewport.setReorderingItem(item: item)
            },
            ended: { [weak self] in
                guard let self, let currentViewport = self.currentViewport else {
                    return
                }
                currentViewport.setReorderingItem(item: nil)
            },
            moved: { [weak self] distance in
                guard let self, let currentViewport = self.currentViewport else {
                    return
                }
                currentViewport.moveReorderingItem(distance: distance)
            },
            isActiveUpdated: { _ in
            }
        )
        self.reorderRecognizer = reorderRecognizer
        self.view.addGestureRecognizer(reorderRecognizer)
        reorderRecognizer.isEnabled = false

        self.addSubnode(self.scrollingArea)
        self.scrollingArea.openCurrentDate = { [weak self] in
            guard let strongSelf = self, let items = strongSelf.items else {
                return
            }
            items.itemBinding.onTagTap()
        }
        self.scrollingArea.isDecelerating = { [weak self] in
            guard let self else {
                return false
            }
            return self.scrollEngine.isMoving
        }
    }

    @objc private func tapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            self.handleTap(at: recognizer.location(in: self.view))
        }
    }

    /// A tap at `location` (in the grid's view). One that landed on a flight or a deceleration stopped it and is the
    /// scroll's (as on a `UIScrollView`): this recognizer sits on the grid's view, above the engine's content host, whose
    /// hit test keeps such a touch from the items only.
    private func handleTap(at location: CGPoint) {
        guard !self.scrollEngine.lastTouchCaughtMovingContent, let currentViewport = self.currentViewport, let items = self.items else {
            return
        }
        if let (item, itemLayer, point) = currentViewport.itemHitTest(at: self.view.convert(location, to: currentViewport.view)) {
            items.itemBinding.onTap(item: item, itemLayer: itemLayer, point: point)
        }
    }

    /// Tests: a tap's lift at `location` (in the grid's view).
    func _testTap(at location: CGPoint) {
        self.handleTap(at: location)
    }

    public func update(size: CGSize, insets: UIEdgeInsets, useSideInsets: Bool, scrollIndicatorInsets: UIEdgeInsets, lockScrollingAtTop: Bool, fixedItemHeight: CGFloat?, fixedItemAspect: CGFloat?, adjustForSmallCount: Bool = true, items: Items, theme: PresentationTheme, synchronous: SparseItemGrid.Synchronous, transition: ComponentTransition = .immediate) {
        self.theme = theme
        self.currentViewport?.theme = theme
        
        var headerInset: CGFloat = 0.0
        if let headerTextValue = items.headerText {
            let headerText: ComponentView<Empty>
            if let current = self.headerText {
                headerText = current
            } else {
                headerText = ComponentView()
                self.headerText = headerText
            }
            let headerTextSize = headerText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: headerTextValue, font: Font.regular(15.0), textColor: theme.list.itemSecondaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: size.width - 16.0 * 2.0, height: 400.0)
            )
            // In the content host at its content position: it rides the content's motion, a flight's included.
            let headerTextFrame = CGRect(origin: CGPoint(x: floor((size.width - headerTextSize.width) * 0.5), y: insets.top + 18.0), size: headerTextSize)
            if let headerTextView = headerText.view {
                if headerTextView.superview !== self.scrollEngine.contentHost {
                    headerTextView.layer.anchorPoint = CGPoint()
                    self.scrollEngine.contentHost.insertSubview(headerTextView, at: 0)
                }
                headerTextView.center = headerTextFrame.origin
                headerTextView.bounds = CGRect(origin: CGPoint(), size: headerTextFrame.size)
            }
            
            headerInset += 18.0 + headerTextSize.height + 18.0
        } else if let headerText = self.headerText {
            self.headerText = nil
            headerText.view?.removeFromSuperview()
        }
        
        var insets = insets
        insets.top += headerInset
        
        let containerLayout = ContainerLayout(size: size, insets: insets, useSideInsets: useSideInsets, scrollIndicatorInsets: scrollIndicatorInsets, lockScrollingAtTop: lockScrollingAtTop, fixedItemHeight: fixedItemHeight, fixedItemAspect: fixedItemAspect, adjustForSmallCount: adjustForSmallCount)
        self.containerLayout = containerLayout
        self.items = items
        self.scrollingArea.isHidden = lockScrollingAtTop

        if self.isReordering {
            self.tapRecognizer?.isEnabled = false
            self.reorderRecognizer?.isEnabled = true
        } else {
            self.tapRecognizer?.isEnabled = fixedItemHeight == nil
            self.reorderRecognizer?.isEnabled = false
        }

        if self.currentViewport == nil {
            let currentViewport = Viewport(theme: self.theme, zoomLevel: self.initialZoomLevel ?? ZoomLevel(rawValue: 3), engine: self.scrollEngine, maybeLoadHoleAnchor: { [weak self] holeAnchor, location in
                guard let strongSelf = self else {
                    return
                }
                strongSelf.maybeLoadHoleAnchor(holeAnchor: holeAnchor, location: location)
            }, coveringOffsetUpdated: { [weak self] viewport, transition in
                self?.coveringOffsetUpdated(viewport: viewport, transition: transition)
            }, offsetUpdated: { [weak self] viewport, transition in
                self?.offsetUpdated(viewport: viewport, transition: transition)
            })
            currentViewport.hostScrollEnabled = self.isScrollEnabled
            currentViewport.motionClock = { [weak self] in
                return self?.motionClock() ?? CACurrentMediaTime()
            }
            self.currentViewport = currentViewport
            self.insertSubnode(currentViewport, belowSubnode: self.scrollingArea)

            currentViewport.setScrollingArea(scrollingArea: self.scrollingArea, grid: self)
        }

        if let currentViewport = self.currentViewport {
            self.scrollingArea.frame = CGRect(origin: CGPoint(), size: size)
            currentViewport.frame = CGRect(origin: CGPoint(), size: size)
            currentViewport.update(containerLayout: containerLayout, items: items, restoreScrollPosition: nil, synchronous: synchronous, transition: transition)
        }
    }

    private func maybeLoadHoleAnchor(holeAnchor: HoleAnchor, location: HoleLocation) {
        if self.isLoadingHole {
            return
        }
        guard let items = self.items else {
            return
        }

        self.isLoadingHole = true
        self.loadingHoleDisposable.set((items.itemBinding.loadHole(anchor: holeAnchor, at: location)
        |> deliverOnMainQueue).start(completed: { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf.isLoadingHole = false
            if let currentViewport = strongSelf.currentViewport {
                currentViewport.updateHoleToLoad()
            }
        }))
    }

    /// The column count, set at once (no zoom transition: the user's call, 2026-11-16): the item at the top of the
    /// viewport keeps its place. Before the first layout it is the level the grid starts at.
    /// The column count, set at once (no zoom transition: the user's call, 2026-11-16): the item at the top of the
    /// viewport keeps its place. Before the first layout it is the level the grid starts at.
    public func setZoomLevel(level: ZoomLevel) {
        guard let currentViewport = self.currentViewport, let containerLayout = self.containerLayout, let items = self.items else {
            self.initialZoomLevel = level
            return
        }
        currentViewport.setZoomLevel(level, containerLayout: containerLayout, items: items)
    }

    public func setReordering(isReordering: Bool) {
        self.isReordering = isReordering
        
        if let currentViewport = self.currentViewport {
            currentViewport.setReordering(isReordering: isReordering)
        }
        
        if self.isReordering {
            self.tapRecognizer?.isEnabled = false
            self.reorderRecognizer?.isEnabled = true
        } else {
            self.tapRecognizer?.isEnabled = self.containerLayout?.fixedItemHeight == nil
            self.reorderRecognizer?.isEnabled = false
        }
    }

    private func coveringOffsetUpdated(viewport: Viewport, transition: ContainedViewLayoutTransition) {
        guard let items = self.items else {
            return
        }
        items.itemBinding.coveringInsetOffsetUpdated(transition: transition)
    }

    private func offsetUpdated(viewport: Viewport, transition: ContainedViewLayoutTransition) {
        guard let items = self.items else {
            return
        }
        
        items.itemBinding.scrollingOffsetUpdated(transition: transition)
    }

    /// Lifts the item at `index` as the reorder gesture's begin does (tests): its layer, or nil when it is not bound.
    func _testBeginReordering(index: Int) -> CALayer? {
        guard let currentViewport = self.currentViewport, let item = self.item(at: index) else {
            return nil
        }
        currentViewport.setReorderingItem(item: item)
        return item.layer
    }

    /// Drops the lifted item as the reorder gesture's end does (tests).
    func _testEndReordering() {
        self.currentViewport?.setReorderingItem(item: nil)
    }

    /// The header text's view (tests).
    var headerTextView: UIView? {
        return self.headerText?.view
    }

    /// Makes `view` move exactly as the grid's content does (`PhysicsScrollEngine.addContentMotionMirror`), a
    /// render-server flight included: a host's view that follows the content (a folder tab, a footer, a list
    /// background) goes into such a mirror (`SparseItemGridContentMirrorView`), framed as the grid in a shared
    /// superview, at its position with the grid at offset 0.
    @discardableResult
    public func addContentMotionMirror(_ view: UIView) -> Bool {
        if let mirror = view as? SparseItemGridContentMirrorView {
            mirror.isContentMoving = { [weak engine = self.scrollEngine] in
                return engine?.isMoving ?? false
            }
        }
        return self.scrollEngine.addContentMotionMirror(view)
    }

    public func removeContentMotionMirror(_ view: UIView) {
        self.scrollEngine.removeContentMotionMirror(view)
    }

    /// The content's end (above the bottom inset) in content coordinates: `contentBottomOffset` with the grid at its top,
    /// where a follower of the content's end sits in a content motion mirror.
    public var contentBottomAtTop: CGFloat {
        return self.contentBottomOffset + self.scrollingOffset
    }

    public func forEachVisibleItem(_ f: (SparseItemGridDisplayItem) -> Void) {
        guard let currentViewport = self.currentViewport else {
            return
        }
        for (_, itemLayer) in currentViewport.visibleItems {
            f(itemLayer)
        }
    }

    /// The frame of the item at `index` in this node's view at the current layout, laid out or not (tests).
    func frameForItem(at index: Int) -> CGRect? {
        guard let currentViewport = self.currentViewport, let frame = currentViewport.frameForItem(at: index) else {
            return nil
        }
        return self.view.convert(frame, from: currentViewport.view)
    }

    public func frameForItem(layer: SparseItemGridLayer) -> CGRect {
        guard let currentViewport = self.currentViewport else {
            return layer.bounds
        }
        return self.view.convert(currentViewport.frameForItem(layer: layer), from: currentViewport.view)
    }

    public func item(at point: CGPoint) -> SparseItemGridDisplayItem? {
        guard let currentViewport = self.currentViewport else {
            return nil
        }
        return currentViewport.visualItem(at: point)
    }

    public func item(at index: Int) -> SparseItemGridDisplayItem? {
        guard let currentViewport = self.currentViewport else {
            return nil
        }
        return currentViewport.visualItem(at: index)
    }

    public func scrollToItem(at index: Int, force: Bool = false) {
        guard let currentViewport = self.currentViewport else {
            return
        }
        currentViewport.scrollToItem(at: index, force: force)
    }

    public func ensureItemVisible(index: Int, anyAmount: Bool = true) {
        guard let currentViewport = self.currentViewport else {
            return
        }
        currentViewport.ensureItemVisible(index: index, anyAmount: anyAmount)
    }

    public func scrollToTop() -> Bool {
        guard let currentViewport = self.currentViewport else {
            return false
        }
        return currentViewport.scrollToTop()
    }

    public func addToTransitionSurface(view: UIView) {
        self.view.insertSubview(view, belowSubview: self.scrollingArea.view)
    }

    public func updateScrollingAreaTooltip(tooltip: SparseItemGridScrollingArea.DisplayTooltip) {
        self.scrollingArea.displayTooltip = tooltip
    }

    public func cancelGestures() {
        self.tapRecognizer?.state = .cancelled
    }

    public func hideScrollingArea() {
        self.currentViewport?.stopScrolling()

        self.scrollingArea.hideScroller()
    }

    public func updateShimmerLayers(item: SparseItemGridDisplayItem) {
        guard let item = item as? Viewport.VisibleItem else {
            return
        }
        if let itemShimmerLayer = item.shimmerLayer, !item.needsShimmer {
            item.shimmerLayer = nil
            itemShimmerLayer.removeFromSuperlayer()
        }
    }

    public func hitTestResultForScrolling() -> UIView? {
        return self.currentViewport?.contentHost
    }

    private var brieflyDisabledTouchActions = false

    public func brieflyDisableTouchActions() {
        if self.brieflyDisabledTouchActions {
            return
        }
        self.brieflyDisabledTouchActions = true

        let tapEnabled = self.tapRecognizer?.isEnabled ?? true
        self.tapRecognizer?.isEnabled = false

        DispatchQueue.main.async { [weak self] in
            self?.tapRecognizer?.isEnabled = tapEnabled
            self?.brieflyDisabledTouchActions = false
        }
    }

    public func updatePresentationData(theme: PresentationTheme) {
        self.theme = theme

        if let currentViewport = self.currentViewport {
            // The viewport's scroller (the date bubble) reads its theme: it would keep the one it was made with.
            currentViewport.theme = theme
            currentViewport.updateShimmerColors()
        }
    }
}

private final class ReorderGestureRecognizer: UIGestureRecognizer {
    private let shouldBegin: (CGPoint) -> (allowed: Bool, requiresLongPress: Bool, item: SparseItemGridDisplayItem?)
    private let willBegin: (CGPoint) -> Void
    private let began: (SparseItemGridDisplayItem) -> Void
    private let ended: () -> Void
    private let moved: (CGPoint) -> Void
    private let isActiveUpdated: (Bool) -> Void
    
    private var initialLocation: CGPoint?
    private var longTapTimer: SwiftSignalKit.Timer?
    private var longPressTimer: SwiftSignalKit.Timer?
    
    private var itemView: SparseItemGridDisplayItem?
    
    public init(shouldBegin: @escaping (CGPoint) -> (allowed: Bool, requiresLongPress: Bool, item: SparseItemGridDisplayItem?), willBegin: @escaping (CGPoint) -> Void, began: @escaping (SparseItemGridDisplayItem) -> Void, ended: @escaping () -> Void, moved: @escaping (CGPoint) -> Void, isActiveUpdated: @escaping (Bool) -> Void) {
        self.shouldBegin = shouldBegin
        self.willBegin = willBegin
        self.began = began
        self.ended = ended
        self.moved = moved
        self.isActiveUpdated = isActiveUpdated
        
        super.init(target: nil, action: nil)
    }
    
    deinit {
        self.longTapTimer?.invalidate()
        self.longPressTimer?.invalidate()
    }
    
    private func startLongTapTimer() {
        self.longTapTimer?.invalidate()
        let longTapTimer = SwiftSignalKit.Timer(timeout: 0.25, repeat: false, completion: { [weak self] in
            self?.longTapTimerFired()
        }, queue: Queue.mainQueue())
        self.longTapTimer = longTapTimer
        longTapTimer.start()
    }
    
    private func stopLongTapTimer() {
        self.itemView = nil
        self.longTapTimer?.invalidate()
        self.longTapTimer = nil
    }
    
    private func startLongPressTimer() {
        self.longPressTimer?.invalidate()
        let longPressTimer = SwiftSignalKit.Timer(timeout: 0.6, repeat: false, completion: { [weak self] in
            self?.longPressTimerFired()
        }, queue: Queue.mainQueue())
        self.longPressTimer = longPressTimer
        longPressTimer.start()
    }
    
    private func stopLongPressTimer() {
        self.itemView = nil
        self.longPressTimer?.invalidate()
        self.longPressTimer = nil
    }
    
    override public func reset() {
        super.reset()
        
        self.itemView = nil
        self.stopLongTapTimer()
        self.stopLongPressTimer()
        self.initialLocation = nil
        
        self.isActiveUpdated(false)
    }
    
    private func longTapTimerFired() {
        guard let location = self.initialLocation else {
            return
        }
        
        self.longTapTimer?.invalidate()
        self.longTapTimer = nil
        
        self.willBegin(location)
    }
    
    private func longPressTimerFired() {
        guard let _ = self.initialLocation else {
            return
        }
        
        self.isActiveUpdated(true)
        self.state = .began
        self.longPressTimer?.invalidate()
        self.longPressTimer = nil
        self.longTapTimer?.invalidate()
        self.longTapTimer = nil
        if let itemView = self.itemView {
            self.began(itemView)
        }
        self.isActiveUpdated(true)
    }
    
    override public func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        
        if self.numberOfTouches > 1 {
            self.isActiveUpdated(false)
            self.state = .failed
            self.ended()
            return
        }
        
        if self.state == .possible {
            if let location = touches.first?.location(in: self.view) {
                let (allowed, requiresLongPress, itemView) = self.shouldBegin(location)
                if allowed {
                    self.isActiveUpdated(true)
                    
                    self.itemView = itemView
                    self.initialLocation = location
                    if requiresLongPress {
                        self.startLongTapTimer()
                        self.startLongPressTimer()
                    } else {
                        self.state = .began
                        if let itemView = self.itemView {
                            self.began(itemView)
                        }
                    }
                } else {
                    self.isActiveUpdated(false)
                    self.state = .failed
                }
            } else {
                self.isActiveUpdated(false)
                self.state = .failed
            }
        }
    }
    
    override public func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        
        self.initialLocation = nil
        
        self.stopLongTapTimer()
        if self.longPressTimer != nil {
            self.stopLongPressTimer()
            self.isActiveUpdated(false)
            self.state = .failed
        }
        if self.state == .began || self.state == .changed {
            self.isActiveUpdated(false)
            self.ended()
            self.state = .failed
        }
    }
    
    override public func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        
        self.initialLocation = nil
        
        self.stopLongTapTimer()
        if self.longPressTimer != nil {
            self.isActiveUpdated(false)
            self.stopLongPressTimer()
            self.state = .failed
        }
        if self.state == .began || self.state == .changed {
            self.isActiveUpdated(false)
            self.ended()
            self.state = .failed
        }
    }
    
    override public func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        
        if (self.state == .began || self.state == .changed), let initialLocation = self.initialLocation, let location = touches.first?.location(in: self.view) {
            self.state = .changed
            let offset = CGPoint(x: location.x - initialLocation.x, y: location.y - initialLocation.y)
            self.moved(offset)
        } else if let touch = touches.first, let initialTapLocation = self.initialLocation, self.longPressTimer != nil {
            let touchLocation = touch.location(in: self.view)
            let dX = touchLocation.x - initialTapLocation.x
            let dY = touchLocation.y - initialTapLocation.y
            
            if dX * dX + dY * dY > 3.0 * 3.0 {
                self.stopLongTapTimer()
                self.stopLongPressTimer()
                self.initialLocation = nil
                self.isActiveUpdated(false)
                self.state = .failed
            }
        }
    }
}

/// A display link's target that does not keep the grid's viewport alive (a link retains its target).
private final class SparseItemGridDisplayLinkTarget: NSObject {
    private weak var viewport: AnyObject?
    private let step: (AnyObject) -> Void

    init<T: AnyObject>(_ viewport: T, step: @escaping (T) -> Void) {
        self.viewport = viewport
        self.step = { object in
            if let object = object as? T {
                step(object)
            }
        }
    }

    @objc func tick() {
        if let viewport = self.viewport {
            self.step(viewport)
        }
    }
}

/// The fast scroller drives the grid's engine through its target path (`SparseItemGridScrollingArea.beginScrollingTarget`).
extension SparseItemGrid: SparseItemGridScrollingTarget {
    public var scrollingTargetContentOffset: CGFloat {
        return self.scrollEngine.offset
    }

    public var scrollingTargetMaxContentOffset: CGFloat {
        return self.currentViewport?.scrollingTargetMaxContentOffset ?? 0.0
    }
}

/// A content motion mirror for a host's followers (`SparseItemGrid.addContentMotionMirror`): it passes touches through
/// to what is under it (the grid) and keeps its followers' own. While the content moves it passes every touch: a flight
/// parks the mirror's model where it will end, so a follower would take a touch where it is not drawn, and the touch
/// is the grid's, whose engine catches the motion (as the profile page's moving content does).
public final class SparseItemGridContentMirrorView: UIView {
    /// Whether the content it mirrors is moving (set by `SparseItemGrid.addContentMotionMirror`).
    var isContentMoving: (() -> Bool)?

    override public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.isContentMoving?() == true {
            return nil
        }
        let result = super.hitTest(point, with: event)
        return result === self ? nil : result
    }
}
