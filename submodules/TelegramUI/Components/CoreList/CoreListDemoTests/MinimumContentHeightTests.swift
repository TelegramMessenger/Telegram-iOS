import XCTest
import UIKit
@testable import CoreListDemo

/// `minimumContentHeight` (`ListViewImpl.keepMinimalScrollHeightWithTopInset`; the chat list, whose search field folds
/// on a folder shorter than the screen): with the first row loaded, the content from its top is treated as at least
/// that tall, so a short list can scroll by the rest and rest anywhere in that range.
///
/// Viewport 400, insets 100 / 50: the area between them is 250, 50 pt rows.
final class MinimumContentHeightTests: XCTestCase {
    private let viewport = CGSize(width: 390, height: 400)
    private let insets = UIEdgeInsets(top: 100, left: 0, bottom: 50, right: 0)

    private func items(_ ids: [UUID]) -> [CoreListItem] {
        return ids.map { IdentifiableFixedHeightItem(id: $0, height: 50) }
    }

    /// Built empty, the minimum set, then the rows and insets in one pass (`StackFromBottomTests.fixture`).
    private func fixture(count: Int, minimum: CGFloat) -> (VirtualListFixture, [UUID]) {
        let ids = (0..<count).map { _ in UUID() }
        let fixture = VirtualListFixture(viewport: viewport, items: [])
        fixture.listView.minimumContentHeight = minimum
        fixture.listView.applyChanges(items: self.items(ids), newInsets: insets, transition: .easeInOut(duration: 0))
        return (fixture, ids)
    }

    private func range(_ fixture: VirtualListFixture) throws -> CGFloat {
        let minimum = try XCTUnwrap(fixture.declaredEdges.min)
        let maximum = try XCTUnwrap(fixture.declaredEdges.max)
        return max(0, maximum - minimum)
    }

    func test_shortList_maxEdgeHonoursMinimum() throws {
        let (fixture, ids) = self.fixture(count: 3, minimum: 250 + 200)
        XCTAssertEqual(try self.range(fixture), 200, accuracy: 1e-6, "\(fixture.declaredEdges)")
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: ids[0])), 100, accuracy: 1e-6, "it opens at its top")
    }

    func test_tallList_unaffected() throws {
        let (with, _) = self.fixture(count: 20, minimum: 450)
        let (without, _) = self.fixture(count: 20, minimum: 0)
        XCTAssertEqual(with.declaredEdges.min, without.declaredEdges.min)
        XCTAssertEqual(with.declaredEdges.max, without.declaredEdges.max)
    }

    func test_zeroIsTodaysBehaviour() throws {
        let (fixture, _) = self.fixture(count: 3, minimum: 0)
        XCTAssertEqual(try self.range(fixture), 0, accuracy: 1e-6, "\(fixture.declaredEdges)")
    }

    /// A short list scrolled into its extended range is not pulled back to its top by a data pass (the whole-collection
    /// underfill placement reads the extended bottom).
    func test_aShortListKeepsItsOffsetAcrossADataPass() throws {
        let (fixture, ids) = self.fixture(count: 3, minimum: 450)
        fixture.listView.applyChanges(scrollTo: CoreListScrollTarget(index: 0, pointOffset: -54), transition: .easeInOut(duration: 0))
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: ids[0])), 46, accuracy: 1e-6, "the scroll did not land")
        fixture.listView.applyChanges(items: self.items(ids + [UUID()]), transition: .easeInOut(duration: 0))
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: ids[0])), 46, accuracy: 1e-6, "the pass moved the list")
    }

    /// Past the extended range a pass brings the extended bottom to the bottom inset edge, as it brings a real one.
    func test_aShortListPastItsRangeComesBackToItsEnd() throws {
        let (fixture, ids) = self.fixture(count: 3, minimum: 450)
        fixture.listView.applyChanges(scrollTo: CoreListScrollTarget(index: 0, pointOffset: -300), transition: .easeInOut(duration: 0))
        XCTAssertEqual(try XCTUnwrap(fixture.settledScreenY(identity: ids[0])), 100 - 200, accuracy: 1e-6)
    }

    func test_changingTheMinimumRedeclaresTheEdges() throws {
        let (fixture, _) = self.fixture(count: 3, minimum: 0)
        XCTAssertEqual(try self.range(fixture), 0, accuracy: 1e-6)
        fixture.listView.minimumContentHeight = 450
        XCTAssertEqual(try self.range(fixture), 200, accuracy: 1e-6, "\(fixture.declaredEdges)")
    }
}
