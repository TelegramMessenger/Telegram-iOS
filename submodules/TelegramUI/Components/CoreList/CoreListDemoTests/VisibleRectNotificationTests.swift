import XCTest
@testable import CoreListDemo

/// 60pt rows in a 390x800 viewport with the default 160pt preload margin. The initial window is
/// rows 0...15 (the load band is -160...960): rows 0...12 are fully visible (0...780), row 13
/// straddles the bottom edge (780...840), rows 14 and 15 are loaded by the preload margin but sit
/// entirely below the viewport.
final class VisibleRectNotificationTests: XCTestCase {
    private let rowHeight: CGFloat = 60
    private let viewport = CGSize(width: 390, height: 800)

    private func makeFixture(count: Int = 60) -> (VirtualListFixture, [VisibleRectRecordingItem]) {
        let items = (0..<count).map { _ in VisibleRectRecordingItem(id: UUID(), height: rowHeight) }
        let fixture = VirtualListFixture(viewport: viewport, items: items)
        return (fixture, items)
    }

    private func view(_ fixture: VirtualListFixture,
                      _ items: [VisibleRectRecordingItem],
                      _ index: Int) throws -> VisibleRectRecordingItemView {
        try XCTUnwrap(fixture.view(identity: items[index].identity) as? VisibleRectRecordingItemView)
    }

    func testFullyVisibleRowIsNotifiedItsWholeRect() throws {
        let (fixture, items) = makeFixture()
        let row = try view(fixture, items, 0)
        XCTAssertEqual(row.lastRect, CGRect(x: 0, y: 0, width: 390, height: rowHeight))
    }

    func testLoadedRowBelowTheViewportIsNotifiedNil() throws {
        let (fixture, items) = makeFixture()
        XCTAssertTrue(fixture.loadedIndices.contains(14), "row 14 must be loaded by the preload margin")
        let row = try view(fixture, items, 14)
        XCTAssertTrue(row.wasNotifiedNil, "a loaded but off-viewport row must be notified nil")
    }

    /// `visibleRectInsets` ends visibility before the viewport does (a host whose list runs on under the keyboard): with a
    /// 230pt bottom band, the line is at 570. Row 9 (540...600) straddles it, row 10 (600...660) is wholly past it.
    func testTheVisibleRectInsetsEndVisibilityAtTheirLine() throws {
        let (fixture, items) = makeFixture()
        fixture.listView.visibleRectInsets = UIEdgeInsets(top: 0, left: 0, bottom: 230, right: 0)
        XCTAssertEqual(try view(fixture, items, 9).lastRect, CGRect(x: 0, y: 0, width: 390, height: 30))
        XCTAssertTrue(try view(fixture, items, 10).wasNotifiedNil, "a row past the line is still visible")
        XCTAssertEqual(try view(fixture, items, 0).lastRect, CGRect(x: 0, y: 0, width: 390, height: rowHeight))

        // The band holds through a scroll.
        fixture.scroll(to: fixture.boundsOriginY + 30)
        XCTAssertEqual(try view(fixture, items, 9).lastRect, CGRect(x: 0, y: 0, width: 390, height: 60),
                       "row 9 (510...570) is wholly inside the band")
        XCTAssertTrue(try view(fixture, items, 10).wasNotifiedNil, "row 10 (570...630) only touches the line")
    }

    /// The top inset of the band clips the same way from above.
    func testTheVisibleRectInsetsClipFromTheTop() throws {
        let (fixture, items) = makeFixture()
        fixture.listView.visibleRectInsets = UIEdgeInsets(top: 90, left: 0, bottom: 0, right: 0)
        XCTAssertTrue(try view(fixture, items, 0).wasNotifiedNil, "row 0 (0...60) is above the band")
        XCTAssertEqual(try view(fixture, items, 1).lastRect, CGRect(x: 0, y: 30, width: 390, height: 30))
    }

    func testRowStraddlingTheBottomEdgeIsClippedAndItemLocal() throws {
        let (fixture, items) = makeFixture()
        // 780...840 clipped to 800 -> 20pt tall, expressed from the row's own origin.
        let row = try view(fixture, items, 13)
        XCTAssertEqual(row.lastRect, CGRect(x: 0, y: 0, width: 390, height: 20))
    }

    // Proves the `handleUserScroll` hook specifically: with the whole 16-row collection loaded
    // (960pt of content in an 800pt viewport), a small scroll cannot append, prepend or trim
    // anything — so no render() runs, and the only path left to report the new rects is the
    // scroll hook.
    func testScrollingUpdatesRectsWithoutAWindowChange() throws {
        let (fixture, items) = makeFixture(count: 16)
        let before = fixture.loadedIndices
        XCTAssertEqual(before, Array(0...15), "the whole collection must be loaded")

        fixture.scroll(to: fixture.boundsOriginY + 30)

        XCTAssertEqual(fixture.loadedIndices, before, "a 30pt scroll must not change the window")
        // Row 0 now has its top 30pt above the viewport; only its bottom half remains.
        let row = try view(fixture, items, 0)
        XCTAssertEqual(row.lastRect, CGRect(x: 0, y: 30, width: 390, height: 30))
    }

    func testRowLeavingTheLoadedWindowIsNotifiedNil() throws {
        let (fixture, items) = makeFixture()
        // Resolve the view BEFORE the scroll: once the row unloads it is no longer in the window,
        // and the local reference is also what keeps it alive past the weak notified-view table.
        let row = try view(fixture, items, 0)

        // handleUserScroll clamps a jump to one viewport height, so this lands at +800 and the
        // window moves to rows 10 and beyond.
        fixture.scroll(to: fixture.boundsOriginY + 2000)

        XCTAssertFalse(fixture.loadedIndices.contains(0), "row 0 must have left the window")
        XCTAssertTrue(row.wasNotifiedNil, "an unloaded row must be notified nil")
    }

    func testDepartingRowIsNotifiedNil() throws {
        let (fixture, items) = makeFixture()
        let row = try view(fixture, items, 0)
        XCTAssertEqual(row.lastRect, CGRect(x: 0, y: 0, width: 390, height: rowHeight))

        fixture.apply(Array(items.dropFirst()), duration: 0)

        XCTAssertTrue(row.wasNotifiedNil,
                      "a row transferred to the exit overlay must be notified nil so it stops playing")
    }

    /// Counts a row's `nil` reports on an object the test holds, so the test needs no reference to the row's view (the
    /// list is then its only owner).
    private final class NilCounter {
        var nils = 0
    }

    private final class NilCountingItem: CoreListItem {
        let id = UUID()
        var identity: AnyHashable { id }
        let counter: NilCounter
        init(counter: NilCounter) { self.counter = counter }
        func view() -> UIView & CoreListItemView { NilCountingItemView(counter: self.counter) }
        func isEqual(to other: CoreListItem) -> Bool { (other as? NilCountingItem)?.id == self.id }
    }

    private final class NilCountingItemView: UIView, CoreListItemView {
        let counter: NilCounter
        var onContentDidChange: ((Bool) -> Void)?
        init(counter: NilCounter) {
            self.counter = counter
            super.init(frame: .zero)
        }
        required init?(coder: NSCoder) { fatalError() }
        nonisolated func update(width: CGFloat, transition: CoreListTransition) -> CGFloat { 60 }
        nonisolated func visibleRectUpdated(_ visibleRect: CGRect?) {
            if visibleRect == nil {
                self.counter.nils += 1
            }
        }
    }

    /// A full rebuild (the `items` setter) drops the overlays at once: a row still fading out on screen, which only the
    /// list holds, is reported invisible before the list lets it go.
    func testARebuildReportsADepartingRowInvisibleBeforeLettingItGo() {
        let counter = NilCounter()
        let departing = NilCountingItem(counter: counter)
        let others = (0..<20).map { _ in VisibleRectRecordingItem(id: UUID(), height: rowHeight) }
        let fixture = VirtualListFixture(viewport: viewport, items: [departing] + others)
        fixture.apply(others, duration: 0.3)
        XCTAssertEqual(counter.nils, 0, "precondition: the row fades out on screen")

        fixture.listView.items = others
        XCTAssertEqual(counter.nils, 1, "a row dropped by a rebuild was never reported invisible")
    }

    /// A rebuild drops the live window too: a visible row that is not in the new collection, which only the list held,
    /// is reported invisible before it is let go.
    func testARebuildReportsADroppedLiveRowInvisible() {
        let counter = NilCounter()
        let dropped = NilCountingItem(counter: counter)
        let others = (0..<20).map { _ in VisibleRectRecordingItem(id: UUID(), height: rowHeight) }
        let fixture = VirtualListFixture(viewport: viewport, items: [dropped] + others)
        XCTAssertEqual(counter.nils, 0, "precondition: the row is visible")

        fixture.listView.items = others
        XCTAssertEqual(counter.nils, 1, "a live row dropped by a rebuild was never reported invisible")
    }

    /// A list let go while a row fades out reports the row invisible too.
    func testAListLetGoMidExitReportsItsDepartingRowsInvisible() {
        let counter = NilCounter()
        weak var weakList: CoreVirtualListView?
        autoreleasepool {
            let departing = NilCountingItem(counter: counter)
            let others = (0..<20).map { _ in VisibleRectRecordingItem(id: UUID(), height: rowHeight) }
            let fixture = VirtualListFixture(viewport: viewport, items: [departing] + others)
            weakList = fixture.listView
            fixture.apply(others, duration: 0.3)
            XCTAssertEqual(counter.nils, 0, "precondition: the row fades out on screen")
        }
        XCTAssertNil(weakList, "precondition: the list was let go")
        XCTAssertEqual(counter.nils, 1, "a row fading out when its list went was never reported invisible")
    }

    /// A deleted row that fades out is still on screen: it keeps its last report until its exit ends, as `ListViewImpl`
    /// keeps a removed node's visibility through its removal animation (a widget in it must not go blank while it
    /// fades), and it is reported invisible when the list removes it.
    func testAnAnimatedDepartureKeepsItsLastRectUntilItsExitEnds() throws {
        let (fixture, items) = makeFixture()
        let row = try view(fixture, items, 0)
        XCTAssertEqual(row.lastRect, CGRect(x: 0, y: 0, width: 390, height: rowHeight))

        fixture.apply(Array(items.dropFirst()), duration: 0.3)
        XCTAssertNotNil(row.superview, "precondition: the departing row is still on screen, fading")
        XCTAssertFalse(row.wasNotifiedNil, "a row fading out on screen was reported invisible")

        fixture.advance(by: 0.5)
        XCTAssertNil(row.superview, "precondition: the exit ended")
        XCTAssertTrue(row.wasNotifiedNil, "a departed row was never reported invisible")
    }
}
