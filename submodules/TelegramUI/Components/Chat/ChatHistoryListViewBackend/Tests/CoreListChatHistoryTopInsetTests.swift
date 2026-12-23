import XCTest
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import ChatMessageItemView
@testable import ChatHistoryListViewBackend

/// A message row of a top-down history that builds its node synchronously.
private final class TopDownMessageItem: ListViewItem {
    let height: CGFloat
    private(set) var node: ChatMessageItemView?

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    init(height: CGFloat) {
        self.height = height
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let node = ChatMessageItemView(rotated: false)
        self.node = node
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

/// A profile's chat tab (Saved, Polls) spans its whole pane once the profile owns its wallpaper, and its history starts
/// below the pane's top inset (the bar and the tab strip), as the Media grid's does. At rest at its top, the first
/// message sits at the inset and the
/// history reads as at its top, which the chat's lock rule asks (`ChatControllerNode.updateHistoryScrollLock`).
final class CoreListChatHistoryTopInsetTests: XCTestCase {
    private let viewport = CGSize(width: 400.0, height: 800.0)

    func testATopDownHistoryRestsAtItsTopBelowItsInset() throws {
        let backend = CoreListChatHistoryBackend()
        backend.rotated = false
        backend.frame = CGRect(origin: CGPoint(), size: self.viewport)
        backend.view.layoutIfNeeded()
        let items = (0 ..< 20).map { _ in TopDownMessageItem(height: 60.0) }
        backend.chatHistoryTransaction(
            deleteIndices: [],
            insertIndicesAndItems: items.enumerated().map { ChatHistoryListViewInsertItem(index: $0.offset, previousIndex: nil, stableId: UInt64($0.offset + 1), item: $0.element, directionHint: nil) },
            updateIndicesAndItems: [],
            options: [],
            scrollToItem: nil,
            additionalScrollDistance: 0.0,
            updateSizeAndInsets: ListViewUpdateSizeAndInsets(size: self.viewport, insets: UIEdgeInsets(top: 120.0, left: 0.0, bottom: 0.0, right: 0.0), duration: 0.0, curve: .Default(duration: nil)),
            stationaryItemRange: nil,
            customAnimationTransition: nil,
            maintainsUnreadItemAlignment: false,
            updateOpaqueState: nil,
            completion: { _ in }
        )

        let first = try XCTUnwrap(items[0].node, "the first message was not loaded")
        let frame = try XCTUnwrap(backend.itemNodeFrame(first))
        XCTAssertEqual(frame.minY, 120.0, accuracy: 0.5)
        guard case let .known(offset) = backend.visibleContentOffset() else {
            return XCTFail("the history's top offset is not known: \(backend.visibleContentOffset())")
        }
        XCTAssertEqual(offset, 0.0, accuracy: 0.5)
    }
}
