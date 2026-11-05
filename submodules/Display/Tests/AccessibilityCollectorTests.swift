import XCTest
import UIKit
import AsyncDisplayKit
import SwiftSignalKit
@testable import Display

/// The ASDK accessibility collector behind `-[_ASDisplayView accessibilityElements]`: node overrides forwarded as-is,
/// invisible subtrees skipped, ListView rows limited to the visible ones, one walk per run loop turn, and the
/// `accessibilityUsesViewElements` opt-out.
final class AccessibilityCollectorTests: XCTestCase {
    private var window: UIWindow!

    override func setUp() {
        super.setUp()
        self.window = UIWindow(frame: CGRect(x: 0.0, y: 0.0, width: 1000.0, height: 1000.0))
        self.window.isHidden = false
    }

    override func tearDown() {
        self.window.isHidden = true
        self.window = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeRoot(frame: CGRect = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 400.0)) -> ASDisplayNode {
        let root = ASDisplayNode()
        root.frame = frame
        self.window.addSubview(root.view)
        return root
    }

    private func labelledNode(_ label: String, frame: CGRect, layerBacked: Bool = false) -> ASDisplayNode {
        let node = ASDisplayNode()
        node.isLayerBacked = layerBacked
        node.frame = frame
        node.isAccessibilityElement = true
        node.accessibilityLabel = label
        return node
    }

    /// The labels VoiceOver would reach from `container`, depth first, following non-element containers.
    private func labels(of container: Any) -> [String] {
        guard let elements = (container as? NSObject)?.accessibilityElements else {
            return []
        }
        var result: [String] = []
        for element in elements {
            guard let object = element as? NSObject else {
                continue
            }
            if object.isAccessibilityElement {
                result.append(object.accessibilityLabel ?? "")
            } else {
                result.append(contentsOf: self.labels(of: object))
            }
        }
        return result
    }

    private func spinRunLoop(_ duration: Double = 0.05) {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: duration))
    }

    private func makeListView(rowCount: Int) -> ListViewImpl {
        let listView = ListViewImpl()
        listView.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 300.0)
        self.window.addSubview(listView.view)

        var items: [ListViewInsertItem] = []
        for i in 0 ..< rowCount {
            items.append(ListViewInsertItem(index: i, previousIndex: nil, item: TestRowItem(label: "row \(i)"), directionHint: nil))
        }
        listView.transaction(deleteIndices: [], insertIndicesAndItems: items, updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: CGSize(width: 400.0, height: 300.0), insets: UIEdgeInsets(), duration: 0.0, curve: .Default(duration: nil)), updateOpaqueState: nil)

        let deadline = Date(timeIntervalSinceNow: 5.0)
        while Date() < deadline {
            var count = 0
            listView.forEachItemNode { _ in count += 1 }
            if count > 0 {
                break
            }
            self.spinRunLoop(0.01)
        }
        self.spinRunLoop()
        return listView
    }

    /// Row labels whose frames intersect the list's bounds, in index order.
    private func visibleRowLabels(_ listView: ListViewImpl) -> [String] {
        var rows: [(Int, String)] = []
        listView.forEachItemNode { node in
            guard let itemNode = node as? ListViewItemNode, let index = itemNode.index else {
                return
            }
            if !itemNode.frame.intersection(listView.bounds).isEmpty {
                rows.append((index, itemNode.accessibilityLabel ?? ""))
            }
        }
        return rows.sorted(by: { $0.0 < $1.0 }).map(\.1)
    }

    /// The visible rows plus the nearest loaded row above and below the list's bounds, in index order.
    private func visibleAndEdgeRowLabels(_ listView: ListViewImpl) -> [String] {
        var visible: [(Int, String)] = []
        var above: (Int, String, CGFloat)?
        var below: (Int, String, CGFloat)?
        listView.forEachItemNode { node in
            guard let itemNode = node as? ListViewItemNode, let index = itemNode.index else {
                return
            }
            let frame = itemNode.frame
            let label = itemNode.accessibilityLabel ?? ""
            if !frame.intersection(listView.bounds).isEmpty {
                visible.append((index, label))
            } else if frame.maxY <= listView.bounds.minY {
                if above == nil || frame.maxY > above!.2 {
                    above = (index, label, frame.maxY)
                }
            } else if frame.minY >= listView.bounds.maxY {
                if below == nil || frame.minY < below!.2 {
                    below = (index, label, frame.minY)
                }
            }
        }
        var rows = visible
        if let above {
            rows.append((above.0, above.1))
        }
        if let below {
            rows.append((below.0, below.1))
        }
        return rows.sorted(by: { $0.0 < $1.0 }).map(\.1)
    }

    private func rowNode(_ listView: ListViewImpl, label: String) -> ListViewItemNode? {
        var result: ListViewItemNode?
        listView.forEachItemNode { node in
            if let itemNode = node as? ListViewItemNode, itemNode.accessibilityLabel == label {
                result = itemNode
            }
        }
        return result
    }

    /// The rows VoiceOver's swipe visits from `start`: each step takes the next (or previous) element in the list's
    /// reading order whose frame is on screen (intersects the list's bounds), and focuses it, until there is none.
    private func voiceOverWalk(_ listView: ListViewImpl, from start: String, forward: Bool, maxSteps: Int = 100) -> [String] {
        guard let startNode = self.rowNode(listView, label: start) else {
            return []
        }
        startNode.view.accessibilityElementDidBecomeFocused()
        self.spinRunLoop()
        var visited: [String] = [start]
        var current = start
        for _ in 0 ..< maxSteps {
            let elements = (listView.view.accessibilityElements ?? []).compactMap { $0 as? UIView }
            guard let currentIndex = elements.firstIndex(where: { $0.accessibilityLabel == current }) else {
                break
            }
            let candidates = forward ? Array(elements[(currentIndex + 1)...]) : Array(elements[..<currentIndex].reversed())
            guard let next = candidates.first(where: { !$0.convert($0.bounds, to: listView.view).intersection(listView.bounds).isEmpty }) else {
                break
            }
            next.accessibilityElementDidBecomeFocused()
            self.spinRunLoop()
            current = next.accessibilityLabel ?? ""
            visited.append(current)
        }
        return visited
    }

    // MARK: - Tests

    func testNodeOverrideIsForwarded() {
        let a = UIAccessibilityElement(accessibilityContainer: self)
        a.accessibilityLabel = "a"
        let b = UIAccessibilityElement(accessibilityContainer: self)
        b.accessibilityLabel = "b"

        let node = OverridingNode(elements: [b, a])
        node.frame = CGRect(x: 0.0, y: 0.0, width: 100.0, height: 100.0)
        self.window.addSubview(node.view)

        let elements = node.view.accessibilityElements
        XCTAssertEqual(elements?.count, 2)
        XCTAssertTrue(elements?.first as AnyObject === b)
        XCTAssertTrue(elements?.last as AnyObject === a)
    }

    func testHiddenAndTransparentSubnodesExcluded() {
        let root = self.makeRoot()
        root.addSubnode(self.labelledNode("visible", frame: CGRect(x: 0.0, y: 0.0, width: 100.0, height: 40.0)))

        let hidden = self.labelledNode("hidden", frame: CGRect(x: 0.0, y: 50.0, width: 100.0, height: 40.0))
        hidden.isHidden = true
        root.addSubnode(hidden)

        let transparent = self.labelledNode("transparent", frame: CGRect(x: 0.0, y: 100.0, width: 100.0, height: 40.0))
        transparent.alpha = 0.0
        root.addSubnode(transparent)

        root.addSubnode(self.labelledNode("zero", frame: CGRect(x: 0.0, y: 150.0, width: 0.0, height: 0.0)))

        let hiddenLayerBacked = self.labelledNode("hiddenLayer", frame: CGRect(x: 0.0, y: 200.0, width: 100.0, height: 40.0), layerBacked: true)
        hiddenLayerBacked.isHidden = true
        root.addSubnode(hiddenLayerBacked)

        XCTAssertEqual(self.labels(of: root.view), ["visible"])
    }

    func testOffscreenPagerPageIsExcluded() {
        let root = self.makeRoot(frame: CGRect(x: 0.0, y: 0.0, width: 900.0, height: 400.0))

        let pager = ASDisplayNode()
        pager.frame = CGRect(x: 0.0, y: 0.0, width: 400.0, height: 300.0)
        pager.clipsToBounds = true
        root.addSubnode(pager)

        for i in 0 ..< 2 {
            let page = ASDisplayNode()
            page.frame = CGRect(x: CGFloat(i) * 400.0, y: 0.0, width: 400.0, height: 300.0)
            page.addSubnode(self.labelledNode("page \(i)", frame: CGRect(x: 10.0, y: 10.0, width: 200.0, height: 40.0)))
            pager.addSubnode(page)
        }

        XCTAssertEqual(self.labels(of: root.view), ["page 0"])
    }

    /// ListView's exception to the visibility rule: the visible rows plus the nearest loaded row beyond each edge, so
    /// VoiceOver's swipe reaches row N+1 (as with UITableView). Rows further out stay out of the tree.
    func testListViewExposesVisibleRowsPlusOneLoadedRowPerEdge() {
        let listView = self.makeListView(rowCount: 20)

        XCTAssertEqual(self.visibleRowLabels(listView), ["row 0", "row 1", "row 2", "row 3"])
        XCTAssertEqual(self.labels(of: listView.view), ["row 0", "row 1", "row 2", "row 3", "row 4"])
        XCTAssertEqual(self.labels(of: listView.view), self.visibleAndEdgeRowLabels(listView))
    }

    /// Focusing the exposed row below the bottom edge scrolls it into view (`ensureItemNodeVisibleForAccessibilityFocus`), and the row after
    /// it becomes the new edge row in the tree.
    func testFocusingEdgeRowScrollsItIntoView() {
        let listView = self.makeListView(rowCount: 20)
        XCTAssertTrue(self.labels(of: listView.view).contains("row 4"))
        guard let edgeRow = self.rowNode(listView, label: "row 4") else {
            XCTFail("row 4 is not loaded")
            return
        }
        XCTAssertTrue(edgeRow.frame.intersection(listView.bounds).isEmpty)

        edgeRow.view.accessibilityElementDidBecomeFocused()
        self.spinRunLoop()

        XCTAssertFalse(edgeRow.frame.intersection(listView.bounds).isEmpty, "the focused edge row is scrolled into view")
        let after = self.labels(of: listView.view)
        XCTAssertTrue(after.contains("row 4"))
        XCTAssertTrue(after.contains("row 5"))
        XCTAssertEqual(after, self.visibleAndEdgeRowLabels(listView))
    }

    /// VoiceOver's one-finger swipe through the list: each step focuses the next (or previous) row in reading order that
    /// is on screen. VoiceOver does not move to an element outside the screen when no scroll view can bring it in, so
    /// focusing a row has to leave the row after it (in the direction of travel) partly on screen.
    func testVoiceOverSwipeReadsThroughWholeList() {
        let listView = self.makeListView(rowCount: 20)

        let forward = self.voiceOverWalk(listView, from: "row 0", forward: true)
        XCTAssertEqual(forward, (0 ..< 20).map { "row \($0)" })

        let backward = self.voiceOverWalk(listView, from: "row 19", forward: false)
        XCTAssertEqual(backward, (0 ..< 20).reversed().map { "row \($0)" })
    }

    /// The same under a tab bar and a navigation bar: rows drawn under the insets are on screen, focusing one scrolls it
    /// out from under the bar.
    func testVoiceOverSwipeReadsThroughWholeListWithInsets() {
        let listView = self.makeListView(rowCount: 20)
        listView.transaction(deleteIndices: [], insertIndicesAndItems: [], updateIndicesAndItems: [], options: [.Synchronous, .LowLatency], updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: CGSize(width: 400.0, height: 300.0), insets: UIEdgeInsets(top: 40.0, left: 0.0, bottom: 50.0, right: 0.0), duration: 0.0, curve: .Default(duration: nil)), updateOpaqueState: nil)
        self.spinRunLoop()

        let forward = self.voiceOverWalk(listView, from: "row 0", forward: true)
        XCTAssertEqual(forward, (0 ..< 20).map { "row \($0)" })
        guard let last = self.rowNode(listView, label: "row 19") else {
            XCTFail("row 19 is not loaded")
            return
        }
        XCTAssertLessThanOrEqual(last.frame.maxY, 300.0 - 50.0 + 0.5, "the focused row is scrolled out from under the bottom inset")

        let backward = self.voiceOverWalk(listView, from: "row 19", forward: false)
        XCTAssertEqual(backward, (0 ..< 20).reversed().map { "row \($0)" })
        XCTAssertEqual(self.rowNode(listView, label: "row 0")?.frame.minY, 40.0, "the first row is not pulled below the top inset")
    }

    /// The pure decision: nothing to do while the row and the edge of its neighbour in the direction of travel are on
    /// screen; otherwise the row's edge in that direction goes `peek` inside the visible band. A row taller than the band
    /// shows its far edge, so the swipe can go on past it.
    func testAccessibilityFocusScrollPosition() {
        let band: (CGFloat, CGFloat) = (0.0, 300.0)
        XCTAssertNil(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: 76.0, width: 400.0, height: 76.0), visibleMinY: band.0, visibleMaxY: band.1, forward: true))
        XCTAssertEqual(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: 228.0, width: 400.0, height: 76.0), visibleMinY: band.0, visibleMaxY: band.1, forward: true), .bottom(-22.0))
        XCTAssertEqual(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: 10.0, width: 400.0, height: 76.0), visibleMinY: band.0, visibleMaxY: band.1, forward: false), .top(22.0))
        // Moving forward onto a row whose top is cut: it comes fully into view.
        XCTAssertEqual(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: -30.0, width: 400.0, height: 76.0), visibleMinY: band.0, visibleMaxY: band.1, forward: true), .top(22.0))
        // Taller than the band: its far edge in the direction of travel.
        XCTAssertEqual(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: 100.0, width: 400.0, height: 500.0), visibleMinY: band.0, visibleMaxY: band.1, forward: true), .bottom(-22.0))
        XCTAssertEqual(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: -400.0, width: 400.0, height: 500.0), visibleMinY: band.0, visibleMaxY: band.1, forward: false), .top(22.0))
        XCTAssertNil(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: -300.0, width: 400.0, height: 500.0), visibleMinY: band.0, visibleMaxY: band.1, forward: true))
        // An element inside a row taller than the band (a button under a long post): that element comes in with what
        // follows it, and the position names the row (its bottom 38 pt below the band puts the button's bottom at 278).
        let tallRow = CGRect(x: 0.0, y: -400.0, width: 400.0, height: 1000.0)
        XCTAssertEqual(listViewAccessibilityFocusScrollPosition(itemFrame: tallRow, focusedFrame: CGRect(x: 0.0, y: 500.0, width: 400.0, height: 40.0), visibleMinY: band.0, visibleMaxY: band.1, forward: false), .bottom(38.0))
        XCTAssertEqual(listViewAccessibilityFocusScrollPosition(itemFrame: tallRow, focusedFrame: CGRect(x: 0.0, y: -300.0, width: 400.0, height: 40.0), visibleMinY: band.0, visibleMaxY: band.1, forward: true), .top(-78.0))
        XCTAssertNil(listViewAccessibilityFocusScrollPosition(itemFrame: tallRow, focusedFrame: CGRect(x: 0.0, y: 100.0, width: 400.0, height: 40.0), visibleMinY: band.0, visibleMaxY: band.1, forward: true))
        // No row before the first one: nothing to show above it.
        XCTAssertNil(listViewAccessibilityFocusScrollPosition(itemFrame: CGRect(x: 0.0, y: 0.0, width: 400.0, height: 76.0), visibleMinY: band.0, visibleMaxY: band.1, forward: false, peekBefore: 0.0))
    }

    func testLayerBackedLabelledNodeBecomesElement() {
        let root = self.makeRoot(frame: CGRect(x: 10.0, y: 20.0, width: 300.0, height: 300.0))
        root.addSubnode(self.labelledNode("layer", frame: CGRect(x: 5.0, y: 6.0, width: 50.0, height: 40.0), layerBacked: true))

        let elements = root.view.accessibilityElements ?? []
        XCTAssertEqual(elements.count, 1)
        guard let element = elements.first as? UIAccessibilityElement else {
            XCTFail("expected a UIAccessibilityElement, got \(String(describing: elements.first))")
            return
        }
        XCTAssertEqual(element.accessibilityLabel, "layer")
        let expectedFrame = UIAccessibility.convertToScreenCoordinates(CGRect(x: 5.0, y: 6.0, width: 50.0, height: 40.0), in: root.view)
        XCTAssertEqual(element.accessibilityFrame, expectedFrame)
    }

    func testCacheInvalidatesNextRunLoopTurn() {
        let root = self.makeRoot()
        root.addSubnode(self.labelledNode("first", frame: CGRect(x: 0.0, y: 0.0, width: 100.0, height: 40.0)))
        XCTAssertEqual(self.labels(of: root.view), ["first"])

        root.addSubnode(self.labelledNode("second", frame: CGRect(x: 0.0, y: 50.0, width: 100.0, height: 40.0)))
        XCTAssertEqual(self.labels(of: root.view), ["first"], "same run loop turn reuses the cached walk")
        XCTAssertEqual(root.view.accessibilityElementCount(), 1)

        self.spinRunLoop()
        XCTAssertEqual(self.labels(of: root.view), ["first", "second"])
        XCTAssertEqual(root.view.accessibilityElementCount(), 2)
    }

    func testOptOutKeepsViewElements() {
        let root = self.makeRoot()
        let child = ASDisplayNode()
        child.frame = CGRect(x: 0.0, y: 0.0, width: 200.0, height: 200.0)
        child.addSubnode(self.labelledNode("inner", frame: CGRect(x: 0.0, y: 0.0, width: 100.0, height: 40.0)))
        root.addSubnode(child)
        root.accessibilityUsesViewElements = true

        let plain = UIView(frame: root.frame)
        let plainChild = UIView(frame: child.frame)
        plain.addSubview(plainChild)
        self.window.addSubview(plain)

        XCTAssertEqual(root.view.accessibilityElements?.count, plain.accessibilityElements?.count)
        XCTAssertNil(root.view.accessibilityElements)
        // The opt-out covers the subtree, not only the node it is set on.
        XCTAssertEqual(child.view.accessibilityElements?.count, plainChild.accessibilityElements?.count)
        XCTAssertNil(child.view.accessibilityElements)

        root.accessibilityUsesViewElements = false
        self.spinRunLoop()
        XCTAssertEqual(self.labels(of: root.view), ["inner"])
    }

    func testListViewAccessibilityScrollStillForwarded() {
        let listView = self.makeListView(rowCount: 20)
        XCTAssertEqual(self.labels(of: listView.view), ["row 0", "row 1", "row 2", "row 3", "row 4"])

        XCTAssertTrue(listView.view.accessibilityScroll(.down))
        self.spinRunLoop()

        let after = self.labels(of: listView.view)
        XCTAssertEqual(after, self.visibleAndEdgeRowLabels(listView))
        XCTAssertFalse(after.contains("row 0"))
        XCTAssertTrue(after.contains("row 5"))
    }

    func testPlainUIViewChildrenKept() {
        let root = self.makeRoot()
        let button = UIButton(type: .system)
        button.frame = CGRect(x: 10.0, y: 10.0, width: 100.0, height: 44.0)
        button.isAccessibilityElement = true
        button.accessibilityLabel = "Plain"
        root.view.addSubview(button)

        XCTAssertTrue(self.labels(of: root.view).contains("Plain"))
    }

    func testExplicitlySetElementsAreReturned() {
        let root = self.makeRoot()
        root.addSubnode(self.labelledNode("auto", frame: CGRect(x: 0.0, y: 0.0, width: 100.0, height: 40.0)))
        let element = UIAccessibilityElement(accessibilityContainer: root.view)
        element.accessibilityLabel = "explicit"
        root.view.accessibilityElements = [element]
        XCTAssertEqual(self.labels(of: root.view), ["explicit"])
        root.view.accessibilityElements = nil
        self.spinRunLoop()
        XCTAssertEqual(self.labels(of: root.view), ["auto"])
    }

    /// A section header drawn in the top inset of its first row is read before the row, although the row's frame
    /// (which includes the inset) starts above the header.
    func testListRowReadsFromBelowItsTopInset() {
        let root = self.makeRoot()
        let row = ListViewItemNode(layerBacked: false)
        row.frame = CGRect(x: 0.0, y: 100.0, width: 400.0, height: 80.0)
        row.insets = UIEdgeInsets(top: 30.0, left: 0.0, bottom: 0.0, right: 0.0)
        row.isAccessibilityElement = true
        row.accessibilityLabel = "row"
        root.addSubnode(row)
        let header = UIView(frame: CGRect(x: 16.0, y: 106.0, width: 200.0, height: 15.0))
        header.isAccessibilityElement = true
        header.accessibilityLabel = "header"
        root.view.addSubview(header)
        let next = UIView(frame: CGRect(x: 0.0, y: 180.0, width: 400.0, height: 50.0))
        next.isAccessibilityElement = true
        next.accessibilityLabel = "next"
        root.view.addSubview(next)

        let ordered = listViewAccessibilityReadingOrder([row.view, next, header])
        XCTAssertEqual(ordered.compactMap { ($0 as? UIView)?.accessibilityLabel }, ["header", "row", "next"])
    }
}

private final class OverridingNode: ASDisplayNode {
    private let elements: [Any]

    init(elements: [Any]) {
        self.elements = elements
        super.init()
    }

    override var accessibilityElements: [Any]? {
        get {
            return self.elements
        }
        set {
        }
    }
}

private final class TestRowItem: ListViewItem {
    let label: String

    init(label: String) {
        self.label = label
    }

    var neighborDescriptor: AnyEquatable {
        return AnyEquatable.noNeighborInfluence
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let node = ListViewItemNode(layerBacked: false)
        node.isAccessibilityElement = true
        node.accessibilityLabel = self.label
        node.contentSize = CGSize(width: params.width, height: 76.0)
        node.insets = UIEdgeInsets()
        completion(node, {
            return (nil, { _ in })
        })
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        completion(ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: 76.0), insets: UIEdgeInsets()), { _ in })
    }

    var approximateHeight: CGFloat {
        return 76.0
    }
}
