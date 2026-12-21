import XCTest
import GridPinchZoom
@testable import EntityKeyboard

final class MediaPanelZoomSessionTests: XCTestCase {
    private let anchor = GridZoomAnchor(key: "a", pointInView: .zero, relativePosition: CGPoint(x: 0.5, y: 0.5))

    private func make(_ columns: [Int], resting: Int, items: Int = 100, search: Bool = false, animating: Bool = false, voiceOver: Bool = false) -> MediaPanelZoomSession? {
        let stock = columns.count > 1 ? 1 : 0
        return MediaPanelZoomSession(ladder: MediaPanelZoomLadder(columns: columns, stockIndex: stock), restingColumns: resting, itemCount: items, anchor: self.anchor, isSearch: search, isContentAnimating: animating, isVoiceOverRunning: voiceOver)
    }

    func testCannotBeginWithFewerItemsThanNextRow() {
        XCTAssertNil(self.make([3, 5, 8], resting: 5, items: 4))
        XCTAssertNotNil(self.make([3, 5, 8], resting: 5, items: 8))
        XCTAssertNil(self.make([3, 5, 8], resting: 5, search: true))
        XCTAssertNil(self.make([3, 5, 8], resting: 5, animating: true))
        XCTAssertNil(self.make([3, 5, 8], resting: 5, voiceOver: true))
        // Top of the ladder: the next sparser level's count.
        XCTAssertNil(self.make([3, 5, 8], resting: 8, items: 4))
        XCTAssertNotNil(self.make([3, 5, 8], resting: 8, items: 5))
    }

    func testRefusesAColumnCountOutsideTheLadder() {
        XCTAssertNil(self.make([3, 5, 8], resting: 6))
    }

    func testZeroColumnEntriesAreDropped() {
        XCTAssertNil(self.make([0, 1, 2], resting: 0))
        var session = self.make([0, 1, 2], resting: 1)!
        _ = session.update(scale: 100.0)
        XCTAssertEqual(session.end(velocity: 0.0).landingColumns, 1)
        XCTAssertGreaterThanOrEqual(session.targetColumns, 1)
    }

    func testIdleAtStart() {
        var session = self.make([5, 8, 12], resting: 8)!
        XCTAssertEqual(session.targetColumns, 8)
        XCTAssertEqual(session.update(scale: 1.0), .idle)
    }

    func testDrivesAcrossTwoLevels() {
        var session = self.make([5, 8, 12], resting: 12)!
        guard case let .drive(from, to, progress, overshoot) = session.update(scale: 12.0 / 5.0) else {
            return XCTFail("expected drive")
        }
        XCTAssertEqual(from, 8)
        XCTAssertEqual(to, 5)
        XCTAssertEqual(progress, 1.0, accuracy: 1e-6)
        XCTAssertEqual(overshoot, 0.0, accuracy: 1e-9)
        XCTAssertEqual(session.targetColumns, 5)
    }

    func testEndSettlesByVelocity() {
        var fast = self.make([3, 5, 8], resting: 5)!
        guard case let .drive(from, to, progress, _) = fast.update(scale: 1.2) else {
            return XCTFail("expected drive")
        }
        XCTAssertEqual(from, 5)
        XCTAssertEqual(to, 3)
        XCTAssertLessThan(progress, 0.5)
        let fastEnd = fast.end(velocity: 3.0)
        XCTAssertEqual(fastEnd.landingColumns, 3)
        XCTAssertGreaterThan(fastEnd.progressVelocity, 0.5)

        var slow = self.make([3, 5, 8], resting: 5)!
        _ = slow.update(scale: 1.2)
        XCTAssertEqual(slow.end(velocity: 0.0).landingColumns, 5)

        var back = self.make([3, 5, 8], resting: 5)!
        _ = back.update(scale: 1.2)
        XCTAssertEqual(back.end(velocity: -3.0).landingColumns, 5)
    }

    func testLandingStepIsSaved() {
        let ladders = [
            MediaPanelZoomLevels.ladder(kind: .emoji, stockColumns: 8),
            MediaPanelZoomLevels.ladder(kind: .stickers, stockColumns: 5),
            MediaPanelZoomLevels.ladder(kind: .gifs, stockColumns: 3)
        ]
        for ladder in ladders {
            for (index, columns) in ladder.columns.enumerated() {
                XCTAssertEqual(ladder.step(forColumns: columns), index - ladder.stockIndex)
                var session = MediaPanelZoomSession(ladder: ladder, restingColumns: ladder.columns[ladder.stockIndex], itemCount: 1000, anchor: self.anchor, isSearch: false, isContentAnimating: false, isVoiceOverRunning: false)!
                _ = session.update(scale: index < ladder.stockIndex ? 100.0 : (index > ladder.stockIndex ? 0.01 : 1.0))
                let end = session.end(velocity: 0.0)
                XCTAssertEqual(end.landingColumns, columns)
                XCTAssertEqual(ladder.step(forColumns: end.landingColumns), index - ladder.stockIndex)
            }
        }
    }
}
