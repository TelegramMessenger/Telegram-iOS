import XCTest
import UIKit
import Display
import SwiftSignalKit
import TelegramPresentationData
@testable import SparseItemGrid

final class TestHoleAnchor: SparseItemGrid.HoleAnchor {
    let indexValue: Int

    init(index: Int) {
        self.indexValue = index
        super.init()
    }

    override var id: AnyHashable { "hole-\(self.indexValue)" }
    override var index: Int { self.indexValue }
    override var tag: Int32 { 0 }
}

final class TestItem: SparseItemGrid.Item {
    let indexValue: Int
    let reorderable: Bool

    init(index: Int, reorderable: Bool = false) {
        self.indexValue = index
        self.reorderable = reorderable
        super.init()
    }

    override var id: AnyHashable { self.indexValue }
    override var index: Int { self.indexValue }
    override var tag: Int32 { 0 }
    override var holeAnchor: SparseItemGrid.HoleAnchor { TestHoleAnchor(index: self.indexValue) }
    override var isReorderable: Bool { self.reorderable }
}

final class TestItemLayer: CALayer, SparseItemGridLayer {
    func update(size: CGSize, insets: UIEdgeInsets, displayItem: SparseItemGridDisplayItem, binding: SparseItemGridBinding, item: SparseItemGrid.Item?) {
    }

    func needsShimmer() -> Bool {
        return false
    }

    func getContents() -> Any? {
        return self.contents
    }

    func setContents(_ contents: Any?) {
        self.contents = contents
    }
}

final class TestShimmerLayer: CALayer, SparseItemGridShimmerLayer {
    func update(size: CGSize) {
    }
}

/// Records what the grid asks of its host.
final class TestBinding: SparseItemGridBinding {
    var boundIndices = Set<Int>()
    var loadedHoles: [(index: Int, location: SparseItemGrid.HoleLocation)] = []
    var didScrollCount = 0
    var coveringUpdates: [ContainedViewLayoutTransition] = []
    var scrollingOffsetUpdates = 0
    var accessibilityLabels = false

    func createLayer(item: SparseItemGrid.Item) -> SparseItemGridLayer? {
        return TestItemLayer()
    }

    func createView() -> SparseItemGridView? {
        return nil
    }

    func createShimmerLayer() -> SparseItemGridShimmerLayer? {
        return TestShimmerLayer()
    }

    func bindLayers(items: [SparseItemGrid.Item], layers: [SparseItemGridDisplayItem], size: CGSize, insets: UIEdgeInsets, synchronous: SparseItemGrid.Synchronous) {
        for item in items {
            self.boundIndices.insert(item.index)
        }
    }

    func unbindLayer(layer: SparseItemGridLayer) {
    }

    func scrollerTextForTag(tag: Int32) -> String? {
        return nil
    }

    func loadHole(anchor: SparseItemGrid.HoleAnchor, at location: SparseItemGrid.HoleLocation) -> Signal<Never, NoError> {
        self.loadedHoles.append((anchor.index, location))
        // Never completes: a completed load would make the grid look for the next hole at once, every pass.
        return .never()
    }

    func reorderIfPossible(item: SparseItemGrid.Item, toIndex: Int) {
    }

    var taps: [Int] = []

    func onTap(item: SparseItemGrid.Item, itemLayer: CALayer, point: CGPoint) {
        self.taps.append(item.index)
    }

    func onTagTap() {
    }

    func didScroll() {
        self.didScrollCount += 1
    }

    func coveringInsetOffsetUpdated(transition: ContainedViewLayoutTransition) {
        self.coveringUpdates.append(transition)
    }

    func scrollingOffsetUpdated(transition: ContainedViewLayoutTransition) {
        self.scrollingOffsetUpdates += 1
    }

    func onBeginFastScrolling() {
    }

    func getShimmerColors() -> SparseItemGrid.ShimmerColors {
        return SparseItemGrid.ShimmerColors(background: 0xeeeeee, foreground: 0xffffff)
    }

    func accessibilityItem(item: SparseItemGrid.Item) -> SparseItemGrid.AccessibilityItem? {
        return self.accessibilityLabels ? SparseItemGrid.AccessibilityItem(label: "Item \(item.index)") : nil
    }
}

let defaultTestTheme: PresentationTheme = defaultPresentationTheme

/// Builds a grid of `count` items (`holes` left as holes) in a window of the test host, laid out once.
func makeGrid(count: Int, holes: Set<Int> = [], size: CGSize = CGSize(width: 390.0, height: 844.0), insets: UIEdgeInsets = .zero, headerText: String? = nil, snapTopInset: Bool = false, fixedItemHeight: CGFloat? = nil, lockScrollingAtTop: Bool = false, testCase: XCTestCase) -> (grid: SparseItemGrid, binding: TestBinding, items: SparseItemGrid.Items) {
    let binding = TestBinding()
    let grid = SparseItemGrid(theme: defaultPresentationTheme)
    let window = UIApplication.shared.windows.first ?? UIWindow(frame: CGRect(origin: .zero, size: size))
    grid.frame = CGRect(origin: .zero, size: size)
    window.addSubview(grid.view)
    testCase.addTeardownBlock {
        grid.view.removeFromSuperview()
    }
    let items = makeItems(count: count, holes: holes, binding: binding, headerText: headerText, snapTopInset: snapTopInset)
    grid.update(size: size, insets: insets, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: lockScrollingAtTop, fixedItemHeight: fixedItemHeight, fixedItemAspect: nil, items: items, theme: defaultPresentationTheme, synchronous: .full)
    return (grid, binding, items)
}

func makeItems(count: Int, holes: Set<Int> = [], binding: TestBinding, headerText: String? = nil, snapTopInset: Bool = false) -> SparseItemGrid.Items {
    let items = (0 ..< count).filter { !holes.contains($0) }.map { TestItem(index: $0) }
    let holeAnchors: [SparseItemGrid.HoleAnchor] = holes.sorted().map { TestHoleAnchor(index: $0) }
    return SparseItemGrid.Items(items: items, holeAnchors: holeAnchors, count: count, itemBinding: binding, headerText: headerText, snapTopInset: snapTopInset)
}
