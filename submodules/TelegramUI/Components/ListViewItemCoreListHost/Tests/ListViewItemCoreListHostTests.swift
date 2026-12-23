import XCTest
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import CoreList
@testable import ListViewItemCoreListHost

/// A row's node that records what its host gave it.
private final class RecordingNode: ListViewItemNode {
    var params: ListViewItemLayoutParams?
    var neighbors: ListViewItemNeighbors?
    var applyCount = 0
    /// Whether the last `updateNode` the host made was animated (`ListViewItemUpdateAnimation.isAnimated`).
    var lastUpdateAnimated: Bool?
    var selectsOnTap = true
    var tapCount = 0
    var selectCount = 0

    init() {
        super.init(layerBacked: false)
    }

    override var canBeSelected: Bool {
        return self.selectsOnTap
    }

    override func tapped() {
        self.tapCount += 1
    }

    override func selected() {
        self.selectCount += 1
    }

    /// The row's highlight as its host last set it.
    var highlighted = false

    override func setHighlighted(_ highlighted: Bool, at point: CGPoint, animated: Bool) {
        self.highlighted = highlighted
    }
}

/// An item that builds and updates its node synchronously, as the inline results' rows do on the main queue.
private final class RecordingItem: ListViewItem {
    let height: CGFloat
    let insets: UIEdgeInsets

    var selectable: Bool {
        return true
    }

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    init(height: CGFloat, insets: UIEdgeInsets = UIEdgeInsets()) {
        self.height = height
        self.insets = insets
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let node = RecordingNode()
        let layout = self.layout(params)
        node.contentSize = layout.contentSize
        node.insets = layout.insets
        completion(node, {
            return (nil, { _ in self.apply(node, params, neighbors) })
        })
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        guard let node = node() as? RecordingNode else {
            return XCTFail("not the item's node")
        }
        node.lastUpdateAnimated = animation.isAnimated
        completion(self.layout(params), { _ in self.apply(node, params, neighbors) })
    }

    private func layout(_ params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: self.height - self.insets.top - self.insets.bottom), insets: self.insets)
    }

    private func apply(_ node: RecordingNode, _ params: ListViewItemLayoutParams, _ neighbors: ListViewItemNeighbors) {
        node.params = params
        node.neighbors = neighbors
        node.applyCount += 1
    }
}

/// `ListViewItemCoreListItem`: a `ListViewItem` hosted as a CoreList row (the chat's inline bot results list).
final class ListViewItemCoreListHostTests: XCTestCase {
    private func row(_ listItem: ListViewItem, content: Int = 0, neighbors: ListViewItemNeighbors = .none, leftInset: CGFloat = 0.0, rightInset: CGFloat = 0.0) -> ListViewItemCoreListItem {
        return ListViewItemCoreListItem(identity: AnyHashable("row"), content: AnyEquatable(content), listItem: listItem, neighbors: neighbors, leftInset: leftInset, rightInset: rightInset)
    }

    private func node(_ view: UIView & CoreListItemView) throws -> RecordingNode {
        return try XCTUnwrap((view as? ListViewItemCoreListView)?.itemNode as? RecordingNode, "the row built no node")
    }

    func testTheRowIsTheItemsNodeAtItsHeight() throws {
        let view = self.row(RecordingItem(height: 75.0)).view()
        XCTAssertEqual(view.update(width: 300.0, transition: .immediate), 75.0)
        let node = try self.node(view)
        XCTAssertTrue(node.view.superview === view, "the node is not in the row")
        XCTAssertEqual(node.frame, CGRect(x: 0.0, y: 0.0, width: 300.0, height: 75.0))
        XCTAssertEqual(node.params?.width, 300.0)
        XCTAssertEqual(node.applyCount, 1)
    }

    /// As `ListViewImpl` passes them: the side insets as layout params (the row still spans the width), and the
    /// neighbours.
    func testTheSideInsetsAndTheNeighboursReachTheNode() throws {
        let neighbors = ListViewItemNeighbors(previous: .noNeighborInfluence, next: nil)
        let view = self.row(RecordingItem(height: 75.0), neighbors: neighbors, leftInset: 12.0, rightInset: 8.0).view()
        _ = view.update(width: 300.0, transition: .immediate)
        let node = try self.node(view)
        XCTAssertEqual(node.params?.leftInset, 12.0)
        XCTAssertEqual(node.params?.rightInset, 8.0)
        XCTAssertEqual(node.neighbors, neighbors)
        XCTAssertEqual(node.frame.width, 300.0)
    }

    /// A reused row given a changed item lays the same node out again from it (`updateNode`), at its new height.
    func testAChangedItemIsLaidOutAgainInTheSameNode() throws {
        let item = self.row(RecordingItem(height: 75.0))
        let view = item.view()
        _ = view.update(width: 300.0, transition: .immediate)
        let node = try self.node(view)

        let changed = self.row(RecordingItem(height: 120.0), content: 1)
        XCTAssertFalse(changed.isEqual(to: item))
        changed.apply(to: view, transition: .immediate)
        XCTAssertEqual(view.update(width: 300.0, transition: .immediate), 120.0)
        XCTAssertTrue(try self.node(view) === node, "the row built a new node")
        XCTAssertEqual(node.applyCount, 2)
        XCTAssertEqual(node.frame.height, 120.0)
    }

    /// `relayout` (the chat list's inline forum, state its rows read while they lay out): the same item laid out again in
    /// the same node at once, its transition the item's update animation, the height unchanged.
    func testRelayoutLaysTheSameItemOutAgainWithItsTransition() throws {
        let view = self.row(RecordingItem(height: 75.0)).view()
        _ = view.update(width: 300.0, transition: .immediate)
        let node = try self.node(view)
        let row = try XCTUnwrap(view as? ListViewItemCoreListView)

        row.relayout(transition: .immediate)
        XCTAssertEqual(node.applyCount, 2)
        XCTAssertEqual(node.lastUpdateAnimated, false)

        row.relayout(transition: CoreListTransition(animation: .curve(duration: 0.4, curve: .linear)))
        XCTAssertEqual(node.applyCount, 3)
        XCTAssertEqual(node.lastUpdateAnimated, true)
        XCTAssertTrue(try self.node(view) === node, "the row built a new node")
        XCTAssertEqual(node.frame, CGRect(x: 0.0, y: 0.0, width: 300.0, height: 75.0))
    }

    /// A row not laid out yet has nothing to lay out again; its first layout reads the state then.
    func testRelayoutBeforeTheFirstLayoutDoesNothing() throws {
        let view = self.row(RecordingItem(height: 75.0)).view()
        let row = try XCTUnwrap(view as? ListViewItemCoreListView)
        row.relayout(transition: .immediate)
        XCTAssertNil(row.itemNode)
    }

    func testEqualityFollowsContentNeighboursAndInsets() {
        let listItem = RecordingItem(height: 75.0)
        let row = self.row(listItem)
        XCTAssertTrue(row.isEqual(to: self.row(listItem)))
        XCTAssertTrue(row.isEqual(to: self.row(RecordingItem(height: 75.0))), "a new item for the same content is the same row")
        XCTAssertFalse(row.isEqual(to: self.row(listItem, content: 1)))
        XCTAssertFalse(row.isEqual(to: self.row(listItem, neighbors: ListViewItemNeighbors(previous: nil, next: .noNeighborInfluence))))
        XCTAssertFalse(row.isEqual(to: self.row(listItem, leftInset: 4.0)))
        XCTAssertFalse(row.isEqual(to: self.row(listItem, rightInset: 4.0)))
    }

    /// `ListViewImpl`'s visibility: the visible part's overlap with the content box (the row less its insets) over the
    /// box's height, with the visible rect; none when the row is not visible.
    func testTheVisibleRectIsTheNodesVisibility() throws {
        let view = self.row(RecordingItem(height: 75.0, insets: UIEdgeInsets(top: 5.0, left: 0.0, bottom: 5.0, right: 0.0))).view()
        _ = view.update(width: 300.0, transition: .immediate)
        let node = try self.node(view)
        XCTAssertEqual(node.visibility, .none)

        let rect = CGRect(x: 0.0, y: 0.0, width: 300.0, height: 30.0)
        view.visibleRectUpdated(rect)
        XCTAssertEqual(node.visibility, .visible(25.0 / 65.0, rect))
        view.visibleRectUpdated(nil)
        XCTAssertEqual(node.visibility, .none)
    }

    /// A rect that arrives before the node exists reaches it when it is built.
    func testARectBeforeTheNodeReachesIt() throws {
        let view = self.row(RecordingItem(height: 75.0)).view()
        let rect = CGRect(x: 0.0, y: 0.0, width: 300.0, height: 75.0)
        view.visibleRectUpdated(rect)
        _ = view.update(width: 300.0, transition: .immediate)
        XCTAssertEqual(try self.node(view).visibility, .visible(1.0, rect))
    }

    /// In a list whose visible band ends above its bottom (the inline results under the keyboard,
    /// `CoreVirtualListView.visibleRectInsets`): rows wholly past the band are not visible, a row under the list's bottom
    /// inset but inside the band is.
    func testInAListTheBandDecidesWhichNodesAreVisible() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        list.visibleRectInsets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 100.0, right: 0.0)
        let items: [CoreListItem] = (0 ..< 6).map { index in
            ListViewItemCoreListItem(identity: AnyHashable(index), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        // A bottom inset of 150 (the input panel and the keyboard together): row 3 (225...300) is under it, inside the
        // band; row 4 (300...375) is past the band.
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 150.0, right: 0.0), transition: .immediate)

        var visibilities: [Int: ListViewItemNodeVisibility] = [:]
        for (index, view) in list.loadedItemEntries {
            visibilities[index] = (view as? ListViewItemCoreListView)?.itemNode?.visibility
        }
        XCTAssertEqual(visibilities[3], .visible(1.0, CGRect(x: 0.0, y: 0.0, width: 300.0, height: 75.0)), "\(visibilities)")
        XCTAssertEqual(visibilities[4], ListViewItemNodeVisibility.none, "\(visibilities)")
    }

    /// A selecting lift reports the row's identity: `ListViewItem.selected(listView:)`, where `ItemListPeerItem` runs its
    /// action, is not called without a `ListView`, so the host maps the identity to its own action.
    func testASelectingLiftReportsTheRowsIdentity() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let recognizer = ListViewItemCoreListSelectionRecognizer(list: list)
        var selected: [AnyHashable] = []
        recognizer.onSelected = { identity in
            selected.append(identity)
        }
        let row = try XCTUnwrap(list.loadedItemView(at: 1) as? ListViewItemCoreListView)
        recognizer._testSelect(row)
        XCTAssertEqual(selected, [AnyHashable("row-1")])
    }

    /// ListView's lift on a selectable item whose node cannot be selected (a chat list row in edit mode): the node
    /// hears `tapped()`, nothing is selected and nothing is reported.
    func testALiftOnARowThatCannotBeSelectedTapsItsNode() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let recognizer = ListViewItemCoreListSelectionRecognizer(list: list)
        var selected: [AnyHashable] = []
        recognizer.onSelected = { identity in
            selected.append(identity)
        }
        let node = try self.node(try XCTUnwrap(list.loadedItemView(at: 1)))
        node.selectsOnTap = false
        recognizer._testLift(at: CGPoint(x: 150.0, y: 110.0))
        XCTAssertEqual(node.tapCount, 1)
        XCTAssertEqual(node.selectCount, 0)
        XCTAssertEqual(selected, [])
    }

    /// The same lift on a row that can be selected selects it, as before.
    func testALiftOnASelectableRowSelectsIt() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let recognizer = ListViewItemCoreListSelectionRecognizer(list: list)
        var selected: [AnyHashable] = []
        recognizer.onSelected = { identity in
            selected.append(identity)
        }
        let node = try self.node(try XCTUnwrap(list.loadedItemView(at: 1)))
        recognizer._testLift(at: CGPoint(x: 150.0, y: 110.0))
        XCTAssertEqual(node.tapCount, 0)
        XCTAssertEqual(node.selectCount, 1)
        XCTAssertEqual(selected, [AnyHashable("row-1")])
    }

    /// A long press that opens a row's preview fails every recognizer above the row (`ContextGesture`'s
    /// `cancelParentGestures`), which for a ListView also clears its highlight (`cancelSelection`). The highlight the
    /// selection set goes with it: it stayed on the row through the preview.
    func testFailingTheSelectionFromOutside_clearsTheHighlight() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let recognizer = ListViewItemCoreListSelectionRecognizer(list: list)
        let node = try self.node(try XCTUnwrap(list.loadedItemView(at: 1)))
        recognizer._testHighlight(at: CGPoint(x: 150.0, y: 110.0))
        XCTAssertTrue(node.highlighted, "precondition: the held touch highlighted the row")
        recognizer.state = .failed
        XCTAssertFalse(node.highlighted, "the row stayed highlighted after the selection was failed from outside")
    }

    /// A chat list row's avatar opens its stories with a single tap, which cancelled ListView's touches as it
    /// recognized: the row's selection waits for such a tap inside a row to fail. Not a double tap, not one that leaves
    /// the touches alone, not one outside the rows.
    func testTheLiftWaitsForASingleTapInsideARow() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let recognizer = ListViewItemCoreListSelectionRecognizer(list: list)
        let node = try self.node(try XCTUnwrap(list.loadedItemView(at: 1)))
        let avatar = UIView(frame: CGRect(x: 10.0, y: 10.0, width: 60.0, height: 60.0))
        node.view.addSubview(avatar)
        let tap = UITapGestureRecognizer()
        avatar.addGestureRecognizer(tap)
        XCTAssertTrue(recognizer.waitsForFailure(of: tap))

        let doubleTap = UITapGestureRecognizer()
        doubleTap.numberOfTapsRequired = 2
        avatar.addGestureRecognizer(doubleTap)
        XCTAssertFalse(recognizer.waitsForFailure(of: doubleTap), "a double tap's first lift did not cancel ListView's touches")

        let passingTap = UITapGestureRecognizer()
        passingTap.cancelsTouchesInView = false
        avatar.addGestureRecognizer(passingTap)
        XCTAssertFalse(recognizer.waitsForFailure(of: passingTap), "a tap that leaves the touches alone let ListView select too")

        let outsideTap = UITapGestureRecognizer()
        list.addGestureRecognizer(outsideTap)
        XCTAssertFalse(recognizer.waitsForFailure(of: outsideTap), "only a row's own taps are waited for")
        XCTAssertFalse(recognizer.waitsForFailure(of: recognizer))
    }

    /// A chat list row's unread forum topic is a button (`ASControlNode`): a touch on a control in the row is the
    /// control's, as ListView never heard it; a touch on the row's plain content is the row's.
    func testAControlInARowOwnsTheTouch() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let row = try XCTUnwrap(list.loadedItemView(at: 1) as? ListViewItemCoreListView)
        let node = try self.node(row)

        let topicButton = HighlightTrackingButtonNode()
        node.addSubnode(topicButton)
        let label = UIView()
        topicButton.view.addSubview(label)
        XCTAssertTrue(ListViewItemCoreListSelectionRecognizer.controlOwnsTouch(hitView: topicButton.view, row: row))
        XCTAssertTrue(ListViewItemCoreListSelectionRecognizer.controlOwnsTouch(hitView: label, row: row), "a view inside the button is the button's")

        let control = UIButton()
        node.view.addSubview(control)
        XCTAssertTrue(ListViewItemCoreListSelectionRecognizer.controlOwnsTouch(hitView: control, row: row))

        let text = UIView()
        node.view.addSubview(text)
        XCTAssertFalse(ListViewItemCoreListSelectionRecognizer.controlOwnsTouch(hitView: text, row: row))
        XCTAssertFalse(ListViewItemCoreListSelectionRecognizer.controlOwnsTouch(hitView: node.view, row: row))
        XCTAssertFalse(ListViewItemCoreListSelectionRecognizer.controlOwnsTouch(hitView: UIButton(), row: row), "a view outside the row is no part of it")
    }

    /// A lift that a tap in the row won (UIKit fails the selection and resets it without its action) selects nothing,
    /// and its highlight goes; recognized, the same lift selects.
    func testALiftLostToATapInTheRow_selectsNothing() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let recognizer = ListViewItemCoreListSelectionRecognizer(list: list)
        var selected: [AnyHashable] = []
        recognizer.onSelected = { identity in
            selected.append(identity)
        }
        let node = try self.node(try XCTUnwrap(list.loadedItemView(at: 1)))

        recognizer._testPendLift(at: CGPoint(x: 150.0, y: 110.0))
        XCTAssertTrue(node.highlighted, "precondition: the lift highlighted the row")
        XCTAssertEqual(node.selectCount, 0, "the lift selects only once it is recognized")
        recognizer.reset()
        XCTAssertEqual(node.selectCount, 0)
        XCTAssertEqual(selected, [])
        XCTAssertFalse(node.highlighted, "the lost lift's highlight stayed on the row")

        recognizer._testPendLift(at: CGPoint(x: 150.0, y: 110.0))
        recognizer._testPerformLift()
        XCTAssertEqual(node.selectCount, 1)
        XCTAssertEqual(selected, [AnyHashable("row-1")])
        XCTAssertTrue(node.highlighted, "a selecting lift keeps its highlight")
    }

    /// A selecting lift keeps the highlight, as ListView does: the screen clears it as the chat opens.
    func testASelectingLift_keepsTheHighlight() throws {
        let list = CoreVirtualListView(forEmbedding: CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0))
        let items: [CoreListItem] = (0 ..< 2).map { index in
            ListViewItemCoreListItem(identity: AnyHashable("row-\(index)"), content: AnyEquatable(index), listItem: RecordingItem(height: 75.0), neighbors: .none, leftInset: 0.0, rightInset: 0.0)
        }
        list.applyChanges(items: items, newSize: CGSize(width: 300.0, height: 400.0), newInsets: .zero, transition: .immediate)
        let recognizer = ListViewItemCoreListSelectionRecognizer(list: list)
        let node = try self.node(try XCTUnwrap(list.loadedItemView(at: 1)))
        recognizer._testHighlight(at: CGPoint(x: 150.0, y: 110.0))
        recognizer.state = .ended
        XCTAssertTrue(node.highlighted)
    }

    /// VoiceOver focus (MediaGrid's rule): a row below the band comes in with the peek of the next row showing below it.
    func testARevealBringsARowBelowTheBandInWithThePeek() {
        XCTAssertEqual(coreListAccessibilityReveal(rowMinY: 900.0, rowMaxY: 960.0, bandMinY: 100.0, bandMaxY: 844.0, forward: true) ?? .nan, 138.0, accuracy: 1e-9)
    }

    func testARevealBringsARowAboveTheBandInBackward() {
        XCTAssertEqual(coreListAccessibilityReveal(rowMinY: 40.0, rowMaxY: 100.0, bandMinY: 100.0, bandMaxY: 844.0, forward: false) ?? .nan, -82.0, accuracy: 1e-9)
    }

    func testARevealLeavesARowInsideTheBand() {
        XCTAssertNil(coreListAccessibilityReveal(rowMinY: 300.0, rowMaxY: 360.0, bandMinY: 100.0, bandMaxY: 844.0, forward: true))
    }
}
