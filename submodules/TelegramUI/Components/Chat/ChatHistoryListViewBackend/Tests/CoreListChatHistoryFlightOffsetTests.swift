import XCTest
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import ChatMessageItemView
@testable import ChatHistoryListViewBackend

/// A message row of a top-down history that builds its node synchronously.
private final class FlightMessageItem: ListViewItem {
    let height: CGFloat

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    init(height: CGFloat) {
        self.height = height
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let node = ChatMessageItemView(rotated: false)
        let layout = self.layout(params)
        node.contentSize = layout.contentSize
        node.insets = layout.insets
        completion(node, {
            return (nil, { _ in })
        })
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        completion(self.layout(params), { _ in })
    }

    private func layout(_ params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: self.height), insets: UIEdgeInsets())
    }
}

/// A layout pass that lands while the engine moves the history on its own reports where the rows ARE, not where the
/// motion will leave them. The chat's go-to-newest button reads every report. A profile's chat tab (Saved, Polls) is
/// laid out on every step of the page's scroll, and a flick from the page into the chat is one flight whose chat half
/// waits at the chat's top until the page reaches the pin: each layout reported that flight's destination (past the
/// button's 40 pt) and the scroll path's frame after it "still at the top", so the button flickered before the pin and
/// went and came back at it (the user, 2026-11-18).
final class CoreListChatHistoryFlightOffsetTests: XCTestCase {
    private let viewport = CGSize(width: 400.0, height: 800.0)
    private let insets = UIEdgeInsets(top: 120.0, left: 0.0, bottom: 0.0, right: 0.0)

    private func layOut(_ backend: CoreListChatHistoryBackend, insert items: [FlightMessageItem]) {
        backend.chatHistoryTransaction(
            deleteIndices: [],
            insertIndicesAndItems: items.enumerated().map { ChatHistoryListViewInsertItem(index: $0.offset, previousIndex: nil, stableId: UInt64($0.offset + 1), item: $0.element, directionHint: nil) },
            updateIndicesAndItems: [],
            options: [],
            scrollToItem: nil,
            additionalScrollDistance: 0.0,
            updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: self.viewport, insets: self.insets, duration: 0.0, curve: .Default(duration: nil)),
            stationaryItemRange: nil,
            customAnimationTransition: nil,
            maintainsUnreadItemAlignment: false,
            updateOpaqueState: nil,
            completion: { _ in }
        )
    }

    func testALayoutPassDuringAFlightReportsWhereTheRowsAre() throws {
        let backend = CoreListChatHistoryBackend()
        backend.rotated = false
        backend.frame = CGRect(origin: CGPoint(), size: self.viewport)
        backend.view.layoutIfNeeded()
        self.layOut(backend, insert: (0 ..< 30).map { _ in FlightMessageItem(height: 60.0) })
        guard case let .known(rest) = backend.visibleContentOffset() else {
            return XCTFail("precondition: the history's top offset is not known")
        }
        XCTAssertEqual(rest, 0.0, accuracy: 0.5, "precondition: at rest at the history's top")

        let engine = try XCTUnwrap(backend.scrollEngine)
        engine.play(.scroll(target: engine.offset + 300.0))
        XCTAssertTrue(engine.isMoving, "non-vacuity: the engine moves the history")
        guard case let .known(destination) = backend.settledContentOffsets().top else {
            return XCTFail("non-vacuity: the destination's top offset is not known")
        }
        XCTAssertGreaterThan(destination, 200.0, "non-vacuity: the motion leaves the history far from its top")

        var reports: [ListViewVisibleContentOffset] = []
        backend.visibleContentOffsetChanged = { offset, _ in
            reports.append(offset)
        }
        // The same layout again, as the profile's pane gives it on each step of the page's scroll.
        self.layOut(backend, insert: [])

        guard case let .known(reported)? = reports.last else {
            return XCTFail("the pass reported no known offset: \(reports)")
        }
        XCTAssertLessThan(reported, 40.0, "the pass reported the motion's destination, not where the rows are")
    }

    /// With nothing moving, a pass still reports its own outcome: an animated jump's destination at once (the go-down
    /// tap, the keyboard opening at the bottom), as the backend's transaction end always has.
    func testALayoutPassAtRestReportsItsOutcome() throws {
        let backend = CoreListChatHistoryBackend()
        backend.rotated = false
        backend.frame = CGRect(origin: CGPoint(), size: self.viewport)
        backend.view.layoutIfNeeded()
        self.layOut(backend, insert: (0 ..< 30).map { _ in FlightMessageItem(height: 60.0) })
        let engine = try XCTUnwrap(backend.scrollEngine)
        XCTAssertFalse(engine.isMoving, "precondition: nothing moves")

        var reports: [ListViewVisibleContentOffset] = []
        backend.visibleContentOffsetChanged = { offset, _ in
            reports.append(offset)
        }
        self.layOut(backend, insert: [])
        guard case let .known(reported)? = reports.last else {
            return XCTFail("the pass reported no known offset: \(reports)")
        }
        XCTAssertEqual(reported, 0.0, accuracy: 0.5)
    }
}
