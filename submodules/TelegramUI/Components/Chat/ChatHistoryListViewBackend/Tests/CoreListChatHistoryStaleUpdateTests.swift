import XCTest
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import ChatMessageItemView
@testable import ChatHistoryListViewBackend

/// A message row that builds and updates its node synchronously, as the chat's do on the CoreList backend, and runs
/// `onApply` from its update's apply, where a poll clears its add-option input (#275).
private final class ApplyingItem: ListViewItem {
    private(set) var node: ChatMessageItemView?
    private(set) var appliedUpdates = 0
    var onApply: (() -> Void)?

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let node = ChatMessageItemView(rotated: true)
        self.node = node
        let layout = self.layout(params)
        node.contentSize = layout.contentSize
        node.insets = layout.insets
        completion(node, {
            return (nil, { _ in })
        })
    }

    func updateNode(async: @escaping (@escaping () -> Void) -> Void, node: @escaping () -> ListViewItemNode, params: ListViewItemLayoutParams, neighbors: ListViewItemNeighbors, animation: ListViewItemUpdateAnimation, completion: @escaping (ListViewItemNodeLayout, @escaping (ListViewItemApply) -> Void) -> Void) {
        self.node = node() as? ChatMessageItemView
        completion(self.layout(params), { [self] _ in
            self.appliedUpdates += 1
            self.onApply?()
        })
    }

    private func layout(_ params: ListViewItemLayoutParams) -> ListViewItemNodeLayout {
        return ListViewItemNodeLayout(contentSize: CGSize(width: params.width, height: 50.0), insets: UIEdgeInsets())
    }
}

/// An update whose index was computed from an older view than the one the backend holds: the chat's
/// `requestMessageUpdate` sent from inside a row's apply, while the transaction that inserted a newer message is still
/// being applied (#275: a poll's added option and its "You added an option" service message arrive together, and the
/// poll clears its add-option input from its apply). The backend places it by its stable id, never writing that id
/// over another row.
final class CoreListChatHistoryStaleUpdateTests: XCTestCase {
    private let viewport = CGSize(width: 390.0, height: 800.0)

    private func makeBackend() -> CoreListChatHistoryBackend {
        let backend = CoreListChatHistoryBackend()
        backend.rotated = true
        backend.frame = CGRect(origin: CGPoint(), size: self.viewport)
        backend.view.layoutIfNeeded()
        return backend
    }

    private func transaction(_ backend: CoreListChatHistoryBackend, insert: [(index: Int, stableId: UInt64, item: ApplyingItem)] = [], update: [(index: Int, stableId: UInt64, item: ApplyingItem)] = [], setsSize: Bool = false) {
        backend.chatHistoryTransaction(
            deleteIndices: [],
            insertIndicesAndItems: insert.map { ChatHistoryListViewInsertItem(index: $0.index, previousIndex: nil, stableId: $0.stableId, item: $0.item, directionHint: nil) },
            updateIndicesAndItems: update.map { ChatHistoryListViewUpdateItem(index: $0.index, previousIndex: $0.index, stableId: $0.stableId, item: $0.item, directionHint: nil) },
            options: [.AnimateInsertion, .Synchronous],
            scrollToItem: nil,
            additionalScrollDistance: 0.0,
            updateSizeAndInsets: setsSize ? ListViewUpdateSizeAndInsets(size: self.viewport, insets: UIEdgeInsets(), duration: 0.0, curve: .Default(duration: nil)) : nil,
            stationaryItemRange: nil,
            customAnimationTransition: nil,
            maintainsUnreadItemAlignment: false,
            updateOpaqueState: nil,
            completion: { _ in }
        )
    }

    private func displayedNodes(_ backend: CoreListChatHistoryBackend) -> [ASDisplayNode] {
        var nodes: [ASDisplayNode] = []
        backend.forEachItemNode { node in
            nodes.append(node)
        }
        return nodes
    }

    func testAnUpdateSentWithAStaleIndexFromARowsApplyUpdatesThatRow() throws {
        let backend = self.makeBackend()
        // The chat, newest first: the poll (stable id 1) is the newest message.
        let rows = (0 ..< 5).map { _ in ApplyingItem() }
        self.transaction(backend, insert: rows.enumerated().map { (index: $0.offset, stableId: UInt64($0.offset + 1), item: $0.element) }, setsSize: true)

        // One transaction brings the service message in at the newest edge and the poll's new option, so the poll moves
        // to index 1. From its apply the poll asks for its own update at index 0, where it was before.
        let serviceMessage = ApplyingItem()
        let updatedPoll = ApplyingItem()
        let pollAfterClearingInput = ApplyingItem()
        var nestedUpdates = 0
        updatedPoll.onApply = { [self] in
            guard nestedUpdates == 0 else {
                return
            }
            nestedUpdates += 1
            self.transaction(backend, update: [(index: 0, stableId: 1, item: pollAfterClearingInput)])
        }
        self.transaction(backend, insert: [(index: 0, stableId: 100, item: serviceMessage)], update: [(index: 1, stableId: 1, item: updatedPoll)])
        // CoreList runs a pass asked for during another on the main queue after it (`MainQueueScheduler`).
        let drained = self.expectation(description: "the deferred pass ran")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        self.wait(for: [drained], timeout: 1.0)
        backend.view.layoutIfNeeded()

        XCTAssertEqual(nestedUpdates, 1, "the poll's apply did not ask for its update")
        XCTAssertEqual(pollAfterClearingInput.appliedUpdates, 1, "the poll's own update did not reach the poll")
        XCTAssertEqual(updatedPoll.appliedUpdates, 1)
        XCTAssertEqual(serviceMessage.appliedUpdates, 0, "the poll's update was applied to the service message")
        let displayed = self.displayedNodes(backend)
        let serviceNode = try XCTUnwrap(serviceMessage.node, "the service message built no node")
        XCTAssertTrue(displayed.contains(where: { $0 === serviceNode }), "the service message's row was replaced")
    }

    /// An update for a row the list no longer holds (its message deleted meanwhile) updates nothing, rather than the
    /// row now at its index.
    func testAnUpdateForARowNoLongerListedIsSkipped() throws {
        let backend = self.makeBackend()
        let rows = (0 ..< 5).map { _ in ApplyingItem() }
        self.transaction(backend, insert: rows.enumerated().map { (index: $0.offset, stableId: UInt64($0.offset + 1), item: $0.element) }, setsSize: true)

        let gone = ApplyingItem()
        self.transaction(backend, update: [(index: 0, stableId: 42, item: gone)])
        backend.view.layoutIfNeeded()

        XCTAssertNil(gone.node, "an update for an unlisted row built a node")
        XCTAssertEqual(rows.map { $0.appliedUpdates }, [0, 0, 0, 0, 0], "an update for an unlisted row reached a listed one")
        let displayed = self.displayedNodes(backend)
        let newest = try XCTUnwrap(rows[0].node, "the newest row built no node")
        XCTAssertTrue(displayed.contains(where: { $0 === newest }), "the row at the update's index was replaced")
    }
}
