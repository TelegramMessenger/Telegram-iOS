import XCTest
@testable import CoreListDemo

/// A row whose view reports `growsTowardTopEdge` (a streamed message in the chat, whose top edge is the newest edge)
/// grows past the top edge when it is taller than before: what is on screen stays where it is, unless the whole
/// content fits between the insets.
final class GrowsTowardTopEdgeTests: XCTestCase {
    private final class StreamingRowView: UIView, CoreListItemView {
        var height: CGFloat
        var streaming: Bool
        var onContentDidChange: ((Bool) -> Void)?

        init(height: CGFloat, streaming: Bool) {
            self.height = height
            self.streaming = streaming
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) {
            fatalError()
        }

        func update(width: CGFloat, transition: CoreListTransition) -> CGFloat {
            return self.height
        }

        var growsTowardTopEdge: Bool {
            return self.streaming
        }
    }

    private final class StreamingItem: CoreListItem {
        let id: Int
        let height: CGFloat
        let streaming: Bool
        let pinned: Bool

        var pinsToBottomEdge: Bool { self.pinned }

        var identity: AnyHashable { self.id }

        init(id: Int, height: CGFloat, streaming: Bool, pinned: Bool = false) {
            self.id = id
            self.height = height
            self.streaming = streaming
            self.pinned = pinned
        }

        func view() -> UIView & CoreListItemView {
            return StreamingRowView(height: self.height, streaming: self.streaming)
        }

        func isEqual(to other: CoreListItem) -> Bool {
            guard let other = other as? StreamingItem else {
                return false
            }
            return self.id == other.id && self.height == other.height && self.streaming == other.streaming && self.pinned == other.pinned
        }

        func apply(to view: UIView & CoreListItemView, transition: CoreListTransition) {
            guard let view = view as? StreamingRowView else {
                return
            }
            view.height = self.height
            view.streaming = self.streaming
        }
    }

    /// A 600 pt list with a top inset, as the chat has under its composer.
    private func fixture(items: [CoreListItem]) -> VirtualListFixture {
        let fixture = VirtualListFixture(viewport: CGSize(width: 390, height: 600), items: items)
        fixture.listView.applyChanges(newInsets: UIEdgeInsets(top: 79, left: 0, bottom: 0, right: 0), transition: .immediate)
        return fixture
    }

    /// Row 0 at `firstHeight` (streaming or not), then `count - 1` rows of 50.
    private func items(count: Int, firstHeight: CGFloat, streaming: Bool) -> [CoreListItem] {
        return (0 ..< count).map { id in
            StreamingItem(id: id, height: id == 0 ? firstHeight : 50.0, streaming: id == 0 && streaming)
        }
    }

    func testAStreamingRowAtTheTopEdgeGrowsPastItAndNothingOnScreenMoves() throws {
        let fixture = self.fixture(items: self.items(count: 40, firstHeight: 100, streaming: true))
        let before = try XCTUnwrap(fixture.settledScreenY(identity: 1))

        fixture.apply(self.items(count: 40, firstHeight: 400, streaming: true), duration: 0)

        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), before, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), before - 400, accuracy: 1e-6)

        // Off the top edge now, it keeps growing past it.
        fixture.apply(self.items(count: 40, firstHeight: 700, streaming: true), duration: 0)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), before, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), before - 700, accuracy: 1e-6)
    }

    func testAnOrdinaryRowAtTheTopEdgeStillPushesTheRest() throws {
        let fixture = self.fixture(items: self.items(count: 40, firstHeight: 100, streaming: false))
        let top = try XCTUnwrap(fixture.settledScreenY(identity: 0))

        fixture.apply(self.items(count: 40, firstHeight: 400, streaming: false), duration: 0)

        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), top, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), top + 400, accuracy: 1e-6)
    }

    func testContentThatFitsStaysOnTheTopEdge() throws {
        let fixture = self.fixture(items: self.items(count: 3, firstHeight: 100, streaming: true))
        let top = try XCTUnwrap(fixture.settledScreenY(identity: 0))

        fixture.apply(self.items(count: 3, firstHeight: 300, streaming: true), duration: 0)

        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), top, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), top + 300, accuracy: 1e-6)
    }

    func testAStreamingRowPastTheTopEdgeThatShrinksMovesNothingOnScreen() throws {
        let fixture = self.fixture(items: self.items(count: 40, firstHeight: 100, streaming: true))
        let before = try XCTUnwrap(fixture.settledScreenY(identity: 1))
        fixture.apply(self.items(count: 40, firstHeight: 400, streaming: true), duration: 0)

        // The next part's layout measures a few points shorter before the reveal grows it again.
        fixture.apply(self.items(count: 40, firstHeight: 395, streaming: true), duration: 0)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), before, accuracy: 1e-6)
        fixture.apply(self.items(count: 40, firstHeight: 500, streaming: true), duration: 0)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), before, accuracy: 1e-6)
    }

    func testAStreamingRowOnTheTopEdgeThatShrinksLeavesNoGapAboveIt() throws {
        let fixture = self.fixture(items: self.items(count: 40, firstHeight: 100, streaming: true))
        let edge = try XCTUnwrap(fixture.settledScreenY(identity: 0))

        fixture.apply(self.items(count: 40, firstHeight: 80, streaming: true), duration: 0)

        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), edge, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), edge + 80, accuracy: 1e-6)
    }

    /// The reply streaming under a pinned prompt whose latch the user released, with the slack still positive: a shrink
    /// (the next part's layout) gives the slack back and the reply stays on the newest edge, so the prompt holds still.
    func testAShrinkUnderAReleasedPinLeavesThePromptAndTheEdgeInPlace() throws {
        func items(replyHeight: CGFloat) -> [CoreListItem] {
            var items: [CoreListItem] = [
                StreamingItem(id: 0, height: replyHeight, streaming: true),
                StreamingItem(id: 1, height: 60, streaming: false, pinned: true)
            ]
            items.append(contentsOf: (2 ..< 22).map { StreamingItem(id: $0, height: 50, streaming: false) })
            return items
        }
        let fixture = VirtualListFixture(viewport: CGSize(width: 390, height: 400), items: items(replyHeight: 100))
        fixture.listView.applyChanges(
            scrollTo: CoreListScrollTarget(index: 1) { height, _ in 400 - height },
            transition: .immediate
        )
        fixture.beginUserDrag()
        let prompt = try XCTUnwrap(fixture.settledScreenY(identity: 1))
        let reply = try XCTUnwrap(fixture.settledScreenY(identity: 0))

        fixture.apply(items(replyHeight: 95), duration: 0)

        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), prompt, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), reply + 5, accuracy: 1e-6)
    }

    /// A drag moving the keyboard declines inset compensation; on the newest edge the streaming row still follows the
    /// edge, as the loaded-top pin it stands in for does, and its growth goes past it.
    func testOnTheNewestEdgeAnUncompensatedInsetChangeStillLiftsTheContent() throws {
        let fixture = self.fixture(items: self.items(count: 40, firstHeight: 100, streaming: true))
        let before = try XCTUnwrap(fixture.settledScreenY(identity: 1))

        fixture.listView.applyChanges(
            items: self.items(count: 40, firstHeight: 120, streaming: true),
            newInsets: UIEdgeInsets(top: 179, left: 0, bottom: 0, right: 0),
            compensatesInsetChange: false,
            transition: .immediate
        )

        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), before + 100, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), before + 100 - 120, accuracy: 1e-6)
    }

    func testThePassThatEndsTheStreamStillGrowsPastTheTopEdge() throws {
        let fixture = self.fixture(items: self.items(count: 40, firstHeight: 100, streaming: true))
        let before = try XCTUnwrap(fixture.settledScreenY(identity: 1))
        fixture.apply(self.items(count: 40, firstHeight: 400, streaming: true), duration: 0)

        // The last growth (the date coming in) arrives with the flag already off.
        fixture.apply(self.items(count: 40, firstHeight: 420, streaming: false), duration: 0)

        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 1)), before, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: 0)), before - 420, accuracy: 1e-6)
    }
}
