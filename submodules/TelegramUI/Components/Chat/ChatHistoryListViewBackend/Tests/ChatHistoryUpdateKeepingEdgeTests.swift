import XCTest
import UIKit
import SwiftSignalKit
import Display
@testable import ChatHistoryListViewBackend

private final class StubItem: ListViewItem {
    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        XCTFail("not laid out")
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        XCTFail("not laid out")
    }
}

/// An update of the chat's history (not one a message asked for) carries the edge its row asks to keep (a voice
/// message's transcription arriving keeps the bubble's top), only in a transition that just updates rows: there the
/// row is what changes height. A message arriving or leaving, or a scroll, places the rows itself.
final class ChatHistoryUpdateKeepingEdgeTests: XCTestCase {
    private func updates(_ count: Int) -> [ChatHistoryListViewUpdateItem] {
        return (0 ..< count).map { ChatHistoryListViewUpdateItem(index: $0, previousIndex: $0, stableId: UInt64(100 + $0), item: StubItem(), directionHint: nil) }
    }

    func testAnUpdateOfRowsOnlyCarriesTheEdgeItsRowAsksFor() {
        let result = ChatHistoryListViewUpdateItem.keepingEdges(self.updates(3), insertsOrDeletes: false, scrolls: false, anchor: { $0.stableId == 101 ? .top : nil })
        XCTAssertEqual(result.map(\.resizeAnchor), [nil, .top, nil])
        XCTAssertEqual(result.map(\.stableId), [100, 101, 102])
        XCTAssertEqual(result.map(\.index), [0, 1, 2])
    }

    /// The list keeps one row's edge per pass (`CoreListChatHistoryBackend.keepingEdge`): the first that asks.
    func testOnlyTheFirstRowThatAsksCarriesAnEdge() {
        var asked: [UInt64] = []
        let result = ChatHistoryListViewUpdateItem.keepingEdges(self.updates(3), insertsOrDeletes: false, scrolls: false, anchor: {
            asked.append($0.stableId)
            return .top
        })
        XCTAssertEqual(result.map(\.resizeAnchor), [.top, nil, nil])
        XCTAssertEqual(asked, [100])
    }

    /// A message arriving below an open transcription at the chat's bottom: keeping the transcription's bottom would put
    /// the new message under the input panel.
    func testATransitionThatInsertsOrDeletesKeepsTheListsPlacement() {
        let result = ChatHistoryListViewUpdateItem.keepingEdges(self.updates(2), insertsOrDeletes: true, scrolls: false, anchor: { _ in
            XCTFail("not asked")
            return .top
        })
        XCTAssertEqual(result.map(\.resizeAnchor), [nil, nil])
    }

    func testATransitionThatScrollsKeepsTheListsPlacement() {
        let result = ChatHistoryListViewUpdateItem.keepingEdges(self.updates(2), insertsOrDeletes: false, scrolls: true, anchor: { _ in
            XCTFail("not asked")
            return .top
        })
        XCTAssertEqual(result.map(\.resizeAnchor), [nil, nil])
    }
}
