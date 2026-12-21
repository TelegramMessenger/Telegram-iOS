import XCTest
@testable import NewsFeedSupport

/// For you's pill coming back with the rows (a fresh feed kept, offline) fades in with the first row of their cascade,
/// not ahead of it (the review of 2026-12-16: it showed about 150 ms before the rows).
final class NewsPillAppearTests: XCTestCase {
    func testThePillAppearsWithTheCascadesFirstRow() {
        XCTAssertEqual(newsPillAppearDelay(cascadeElapsed: 0.0), NewsCascade.delay(position: 0))
        XCTAssertEqual(newsPillAppearDelay(cascadeElapsed: 0.05) ?? -1.0, NewsCascade.delay(position: 0) - 0.05, accuracy: 1e-9)
        XCTAssertEqual(newsPillAppearDelay(cascadeElapsed: 0.3), 0.0)
    }

    func testWithoutACascadeThePillAppearsAtOnce() {
        XCTAssertNil(newsPillAppearDelay(cascadeElapsed: nil))
        XCTAssertNil(newsPillAppearDelay(cascadeElapsed: NewsCascade.window + 0.1))
    }
}
