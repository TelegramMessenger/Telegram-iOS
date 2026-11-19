import XCTest
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import ChatMessageItemView
@testable import ChatHistoryListViewBackend

/// A message's node that counts the arrivals its list reports.
private final class ArrivalRecordingNode: ChatMessageItemView {
    var arrivals = 0

    override func animateArrival() {
        self.arrivals += 1
    }
}

/// A message row that builds and updates its node synchronously, as the chat's do on the CoreList backend.
private final class MessageItem: ListViewItem {
    let height: CGFloat
    private(set) var node: ArrivalRecordingNode?

    var neighborDescriptor: AnyEquatable {
        return .noNeighborInfluence
    }

    init(height: CGFloat = 50.0) {
        self.height = height
    }

    func nodeConfiguredForParams(async: @escaping (@escaping () -> Void) -> Void, params: ListViewItemLayoutParams, synchronousLoads: Bool, neighbors: ListViewItemNeighbors, completion: @escaping (ListViewItemNode, @escaping () -> (Signal<Void, NoError>?, (ListViewItemApply) -> Void)) -> Void) {
        let node = ArrivalRecordingNode(rotated: true)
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

/// A received dice rolls from `ChatMessageItemView.animateArrival` on the CoreList backend, where the slide of
/// `animateInsertion` is inert and the backend never calls it. These pin which rows the backend tells: those that came
/// in at the newest edge in a pass that animates its insertions (`.AnimateInsertion`), as `ListViewImpl` animates the
/// insertion of only those.
final class CoreListChatHistoryArrivalTests: XCTestCase {
    private let viewport = CGSize(width: 390.0, height: 800.0)

    private func makeBackend() -> CoreListChatHistoryBackend {
        let backend = CoreListChatHistoryBackend()
        backend.rotated = true
        backend.frame = CGRect(origin: CGPoint(), size: self.viewport)
        backend.view.layoutIfNeeded()
        return backend
    }

    private func transaction(_ backend: CoreListChatHistoryBackend, delete: [Int] = [], insert: [(index: Int, stableId: UInt64, item: MessageItem)], options: ListViewDeleteAndInsertOptions, scrollToItem: ListViewScrollToItem? = nil, setsSize: Bool = false) {
        backend.chatHistoryTransaction(
            deleteIndices: delete.map { ListViewDeleteItem(index: $0, directionHint: nil) },
            insertIndicesAndItems: insert.map { ChatHistoryListViewInsertItem(index: $0.index, previousIndex: nil, stableId: $0.stableId, item: $0.item, directionHint: nil) },
            updateIndicesAndItems: [],
            options: options,
            scrollToItem: scrollToItem,
            additionalScrollDistance: 0.0,
            updateSizeAndInsets: setsSize ? ListViewUpdateSizeAndInsets(size: self.viewport, insets: UIEdgeInsets(), duration: 0.0, curve: .Default(duration: nil)) : nil,
            stationaryItemRange: nil,
            customAnimationTransition: nil,
            maintainsUnreadItemAlignment: false,
            updateOpaqueState: nil,
            completion: { _ in }
        )
    }

    /// A chat opened on `count` messages, newest first (index 0 is the newest, as in the chat's history).
    private func populated(_ count: Int) -> (CoreListChatHistoryBackend, [MessageItem]) {
        let backend = self.makeBackend()
        let items = (0 ..< count).map { _ in MessageItem() }
        self.transaction(backend, insert: items.enumerated().map { (index: $0.offset, stableId: UInt64($0.offset + 1), item: $0.element) }, options: [], setsSize: true)
        return (backend, items)
    }

    func testAMessageArrivingAtTheNewestEdgeIsToldItArrived() throws {
        let (backend, items) = self.populated(5)
        let arriving = MessageItem()
        self.transaction(backend, insert: [(index: 0, stableId: 100, item: arriving)], options: [.AnimateInsertion])

        let node = try XCTUnwrap(arriving.node, "the arriving message built no node")
        XCTAssertEqual(node.arrivals, 1)
        XCTAssertEqual(items.map { $0.node?.arrivals ?? 0 }, [0, 0, 0, 0, 0], "a message already in the chat arrived again")
    }

    func testEveryMessageOfABlockArrivingTogetherIsToldOnce() throws {
        let (backend, _) = self.populated(5)
        let arriving = [MessageItem(), MessageItem()]
        self.transaction(backend, insert: [(index: 0, stableId: 100, item: arriving[0]), (index: 1, stableId: 101, item: arriving[1])], options: [.AnimateInsertion])

        XCTAssertEqual(arriving.map { $0.node?.arrivals }, [1, 1])
    }

    func testAnArrivalThatSlidesTheOldestMessageOutOfTheWindowIsStillAnArrival() throws {
        let (backend, _) = self.populated(5)
        let arriving = MessageItem()
        self.transaction(backend, delete: [4], insert: [(index: 0, stableId: 100, item: arriving)], options: [.AnimateInsertion])

        XCTAssertEqual(arriving.node?.arrivals, 1)
    }

    func testOpeningAChatIsNotAnArrival() {
        let (_, items) = self.populated(5)
        XCTAssertEqual(items.map { $0.node?.arrivals }, [0, 0, 0, 0, 0])
    }

    func testOlderHistoryLoadingInIsNotAnArrival() {
        let (backend, _) = self.populated(5)
        let older = MessageItem()
        self.transaction(backend, insert: [(index: 5, stableId: 100, item: older)], options: [.AnimateInsertion])

        XCTAssertNotNil(older.node, "the older message built no node")
        XCTAssertEqual(older.node?.arrivals ?? 0, 0)
    }

    func testAnUnanimatedArrivalIsNotAnimated() {
        let (backend, _) = self.populated(5)
        let arriving = MessageItem()
        self.transaction(backend, insert: [(index: 0, stableId: 100, item: arriving)], options: [])

        XCTAssertNotNil(arriving.node, "the arriving message built no node")
        XCTAssertEqual(arriving.node?.arrivals ?? 0, 0)
    }

    /// Going down to the newest messages from further up the chat brings them in at the newest edge on an animated
    /// scroll, without `.AnimateInsertion`: they were already in the chat, and a received dice among them keeps its
    /// final face.
    func testMessagesBroughtInByAnAnimatedScrollDidNotArrive() {
        let (backend, _) = self.populated(5)
        let newer = MessageItem()
        let scrollToItem = ListViewScrollToItem(index: 0, position: .bottom(0.0), animated: true, curve: .Default(duration: nil), directionHint: .Up)
        self.transaction(backend, delete: [4], insert: [(index: 0, stableId: 100, item: newer)], options: [], scrollToItem: scrollToItem)

        XCTAssertNotNil(newer.node, "the newer message built no node")
        XCTAssertEqual(newer.node?.arrivals ?? 0, 0)
    }

    /// The fast send: the send morph carries the message in, and it is not a received one.
    func testASentMessageIsNotAnArrival() {
        let (backend, _) = self.populated(5)
        let sent = MessageItem()
        self.transaction(backend, insert: [(index: 0, stableId: 100, item: sent)], options: [.AnimateInsertion, .RequestItemInsertionAnimations])

        XCTAssertNotNil(sent.node, "the sent message built no node")
        XCTAssertEqual(sent.node?.arrivals ?? 0, 0)
    }
}
